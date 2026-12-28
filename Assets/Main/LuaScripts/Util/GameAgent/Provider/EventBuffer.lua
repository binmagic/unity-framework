--[[
 * [INPUT]: 依赖 Provider/WindowProvider（窗口枚举与就绪判定）、Provider/NodeId（路径解析）、
 *          Provider/Tree（原生文本探测）、Provider/ControlProvider（富文本清洗）、Provider/Json
 * [OUTPUT]: 对外提供 GameAgentEventBuffer（512 条环形缓冲、窗口开关 / toast / Lua 报错三路来源、
 *           PushEvent 自定义事件、Drain 增量拉取、Reset、Stats）
 * [POS]: game-mcp M4 事件环的 Lua 半边。桥每帧调 GameAgent.DrainEvents(lastLseq) 拉增量，
 *        全局 seq 由桥统一分配（契约 Event.seq「与快照同源」）
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 为什么窗口开关用轮询 diff 而不是订阅 EventId.OpenUI / CloseUI：
 *   1) EventManager:Broadcast 在「CS 侧持有该 eventId 引用」时只走 EventNotify.Fire*，
 *      **不会**派发到 Lua 的 messenger（EventManager.lua:44-50）——Lua 监听会静默收不到；
 *   2) Messenger 的监听表是弱键表（Messenger.lua:57 `setmetatable({}, {__mode = "k"})`），
 *      回调若没有别的强引用会被 GC 掉，同样是静默丢事件；
 *   3) 窗口栈本来每帧就要读（WindowProvider.Collect），diff 零侵入、零丢事件，
 *      语义还更准：以「是否 Open 且 View 已绑节点」为准，而不是「广播有没有发」。
 * toast 同理：UIUtil.ShowTips 会 OpenWindow(UICommonMessageBar) 再 AddNewMsg；
 *   不改 UIUtil，改为读 Panel/msgItem{1,2}/doTween/Text 的当前文本，文本变化即产出一条 toast。
 *
 * Lua 报错走 Logger.LogError 的透传包装：先原样调用原函数（绝不吞日志、异常照旧抛），
 * 再把消息写进缓冲。包装只在首次 Drain 时安装，Reset 时原样还原。
 * 同一条报错连续刷时只记前 3 条，其余累加 suppressed 计数随下一条带出——
 * 否则一个每帧报错的脚本就能把整环挤满，Agent 看到满屏报错而不是「发生了什么」。
--]]

local WindowProvider = require "Util.GameAgent.Provider.WindowProvider"
local NodeId = require "Util.GameAgent.Provider.NodeId"
local Tree = require "Util.GameAgent.Provider.Tree"
local ControlProvider = require "Util.GameAgent.Provider.ControlProvider"
local Json = require "Util.GameAgent.Provider.Json"

local GameAgentEventBuffer = {}

--- 环形缓冲容量（契约 eventTypes.buffer.luaRing）。
GameAgentEventBuffer.CAPACITY = 512

--- 单条 data 的编码后字节上限（契约 eventTypes.buffer.maxItemBytes）。
GameAgentEventBuffer.MAX_ITEM_BYTES = 4096

--- 超限时保留的预览字节数。
local PREVIEW_BYTES = 512

--- toast 来源窗口与文本路径（本工程只有 UICommonMessageBar 一个提示条）。
local TOAST_SOURCES = {
    {
        window = "UICommonMessageBar",
        paths = {
            "Panel/msgItem1/doTween/Text",
            "Panel/msgItem2/doTween/Text",
        },
    },
}

--------------------------------------------------------------------------------
-- 环形缓冲
--------------------------------------------------------------------------------

local ring = {}
local ringStart = 1
local ringCount = 0
local nextLseq = 0
local evicted = 0

--- 写入一条事件。data 为 nil 时补空对象，保证 JSON 侧字段恒定存在。
-- @return number lseq
local function pushRaw(eventType, data)
    nextLseq = nextLseq + 1

    local payload = data
    if payload == nil then
        payload = Json.Object({})
    end

    -- 单条上限：超限不丢事件，改为标记 truncated + 预览，避免一条超长日志把整环挤掉。
    local okEncode, encoded = pcall(Json.Encode, payload)
    if okEncode and type(encoded) == "string" and #encoded > GameAgentEventBuffer.MAX_ITEM_BYTES then
        payload = Json.Object({
            truncated = true,
            originalBytes = #encoded,
            preview = string.sub(encoded, 1, PREVIEW_BYTES),
        })
    end

    local entry = { lseq = nextLseq, type = eventType, data = payload }

    if ringCount < GameAgentEventBuffer.CAPACITY then
        local idx = ((ringStart - 1 + ringCount) % GameAgentEventBuffer.CAPACITY) + 1
        ring[idx] = entry
        ringCount = ringCount + 1
    else
        -- 满环：覆盖最旧的一条
        ring[ringStart] = entry
        ringStart = (ringStart % GameAgentEventBuffer.CAPACITY) + 1
        evicted = evicted + 1
    end

    return nextLseq
end

--- 对外写入（Pack 自定义事件 / 测试钩子）。
function GameAgentEventBuffer.Push(eventType, data)
    if type(eventType) ~= "string" or eventType == "" then
        return nil, "type 不能为空"
    end
    return pushRaw(eventType, data), nil
end

--------------------------------------------------------------------------------
-- 来源一：窗口开关（轮询 diff）
--------------------------------------------------------------------------------

local windowBaselineReady = false
local lastReady = {}

local function pollWindows()
    local entries = WindowProvider.Collect()

    local current = {}
    for i = 1, #entries do
        local e = entries[i]
        if e.ready then
            current[e.name] = e
        end
    end

    if not windowBaselineReady then
        -- 首次轮询只记基线：桥可能是窗口都开好之后才连上来的，
        -- 把既有窗口当成「刚打开」会把事件环灌满噪音。
        windowBaselineReady = true
        lastReady = current
        return
    end

    for name, e in pairs(current) do
        if lastReady[name] == nil then
            pushRaw("window.opened", {
                window = name,
                layer = e.layer or Json.Null(),
                state = e.stateName or Json.Null(),
            })
        end
    end

    for name in pairs(lastReady) do
        if current[name] == nil then
            pushRaw("window.closed", { window = name })
        end
    end

    lastReady = current
end

--------------------------------------------------------------------------------
-- 来源二：toast（读提示条当前文本）
--------------------------------------------------------------------------------

local toastBaselineReady = false
local toastSeen = {}

--- 最近一次轮询为什么没产出 toast（诊断用，Stats 里带出）。
--- 静默放弃的话，Agent 只会看到「没有 toast 事件」，无从判断是提示没弹还是桥没抓到。
local toastBlocked = nil

local function pollToast()
    local types = Tree.EnsureTypes()

    for i = 1, #TOAST_SOURCES do
        local source = TOAST_SOURCES[i]
        local entry = WindowProvider.Find(source.window)

        if entry == nil then
            toastSeen[source.window] = nil
            toastBlocked = "window-not-found:" .. source.window
        elseif not entry.ready then
            -- 窗口在但没就绪：rootTransform 为 nil，路径全部解析不了。
            -- 本工程 UICommonMessageBar 的预制体缺 doTween/Text 节点，OnCreate 抛错，
            -- 窗口会永远卡在 Loading——这不是桥的问题，但桥必须如实说出来。
            toastSeen[source.window] = nil
            toastBlocked = "window-not-ready:" .. source.window .. ":" .. tostring(entry.stateName)
        else
            local current = {}
            local missing = nil

            for j = 1, #source.paths do
                local path = source.paths[j]
                local transform, reason = NodeId.ResolvePath(entry.rootTransform, path)
                if transform == nil then
                    missing = path .. "(" .. tostring(reason) .. ")"
                else
                    local okGo, go = pcall(function() return transform.gameObject end)
                    if okGo and go ~= nil then
                        local probe = Tree.ProbeNode(go, types)
                        if probe ~= nil and probe.hasText and type(probe.text) == "string" and probe.text ~= "" then
                            current[path] = probe.text
                        end
                    end
                end
            end

            toastBlocked = missing and ("path-missing:" .. missing) or nil

            if not toastBaselineReady then
                toastSeen[source.window] = current
            else
                local seen = toastSeen[source.window] or {}
                for path, text in pairs(current) do
                    if seen[path] ~= text then
                        pushRaw("toast", {
                            window = source.window,
                            path = path,
                            text = ControlProvider.StripRichText(text) or text,
                        })
                    end
                end
                toastSeen[source.window] = current
            end
        end
    end

    toastBaselineReady = true
end

--------------------------------------------------------------------------------
-- 来源三：Lua Logger.LogError（透传包装）
--------------------------------------------------------------------------------

local loggerHooked = false
local originalLogError = nil
local originalLogErrorFormat = nil
local pushing = false

--- 同一条 Lua 报错连续出现时，前 MAX_ERROR_REPEAT 条照记，之后只累加抑制计数。
--- 一个每帧报错的脚本就能把 512 条环刷满，把 window.opened / toast 挤掉。
local MAX_ERROR_REPEAT = 3
local lastErrorKey = nil
local errorRepeat = 0
local suppressedErrors = 0

--- 把可变参数拼成一条消息（与 Logger 内部 MakeErrorMsg 同口径）。
local function concatArgs(...)
    local count = select('#', ...)
    if count == 0 then
        return ""
    end
    if count == 1 then
        return tostring(select(1, ...))
    end

    local parts = {}
    for i = 1, count do
        parts[i] = tostring((select(i, ...)))
    end
    return table.concat(parts, "")
end

local function recordLuaError(message)
    if pushing then
        return
    end

    pushing = true
    pcall(function()
        if message == lastErrorKey then
            errorRepeat = errorRepeat + 1
            if errorRepeat > MAX_ERROR_REPEAT then
                -- 连续重复：只累加计数，随下一条真正入环的 error 带出
                suppressedErrors = suppressedErrors + 1
                return
            end
        else
            lastErrorKey = message
            errorRepeat = 0
        end

        local data = {
            source = "lua",
            message = message,
        }

        if suppressedErrors > 0 then
            data.suppressed = suppressedErrors
            suppressedErrors = 0
        end

        pushRaw("error", data)
    end)
    pushing = false
end

local function hookLogger()
    if loggerHooked then
        return
    end

    if type(Logger) ~= "table" then
        return
    end

    if type(Logger.LogError) == "function" then
        originalLogError = Logger.LogError
        Logger.LogError = function(...)
            local message = concatArgs(...)
            -- 先原样透传：包装绝不吞日志，原函数抛错也照旧抛。
            local ok, err = pcall(originalLogError, ...)
            recordLuaError(message)
            if not ok then
                error(err, 0)
            end
        end
    end

    if type(Logger.LogErrorFormat) == "function" then
        originalLogErrorFormat = Logger.LogErrorFormat
        Logger.LogErrorFormat = function(fmt, ...)
            local ok, err = pcall(originalLogErrorFormat, fmt, ...)
            local okFmt, message = pcall(string.format, fmt, ...)
            if okFmt then
                recordLuaError(tostring(message))
            end
            if not ok then
                error(err, 0)
            end
        end
    end

    loggerHooked = true
end

local function unhookLogger()
    if not loggerHooked then
        return
    end

    if type(Logger) == "table" then
        if originalLogError ~= nil then
            Logger.LogError = originalLogError
        end
        if originalLogErrorFormat ~= nil then
            Logger.LogErrorFormat = originalLogErrorFormat
        end
    end

    originalLogError = nil
    originalLogErrorFormat = nil
    loggerHooked = false
end

GameAgentEventBuffer.IsLoggerHooked = function()
    return loggerHooked
end

--------------------------------------------------------------------------------
-- 拉取
--------------------------------------------------------------------------------

--- 轮询所有来源并返回 lseq > lastLseq 的增量。
-- @param lastLseq number|nil  桥上次已消费到的 lseq；nil / 非数字按 0（取全量）
-- @return table  { events = Json.Array, lastLseq, oldestLseq, evicted, capacity, dropped }
function GameAgentEventBuffer.Drain(lastLseq)
    local cursor = 0
    if type(lastLseq) == "number" and lastLseq > 0 then
        cursor = math.floor(lastLseq)
    end

    -- 先轮询再取增量：这样本帧新产生的事件不会晚一帧才可见
    local okPoll, pollErr = pcall(function()
        hookLogger()
        pollWindows()
        pollToast()
    end)

    if not okPoll then
        -- 轮询本身出错不能影响桥：记一条 error 事件（不递归打日志）
        recordLuaError("EventBuffer 轮询失败: " .. tostring(pollErr))
    end

    local oldest = nil
    if ringCount > 0 then
        oldest = ring[ringStart].lseq
    end

    -- 桥的游标比 Lua 环里最旧的一条还老 → 中间有事件已被淘汰
    local dropped = 0
    if oldest ~= nil and cursor > 0 and cursor + 1 < oldest then
        dropped = oldest - cursor - 1
    end

    local list = {}
    for i = 0, ringCount - 1 do
        local idx = ((ringStart - 1 + i) % GameAgentEventBuffer.CAPACITY) + 1
        local entry = ring[idx]
        if entry ~= nil and entry.lseq > cursor then
            list[#list + 1] = Json.Object({
                lseq = entry.lseq,
                type = entry.type,
                data = entry.data,
            })
        end
    end

    return {
        events = Json.Array(list),
        lastLseq = nextLseq,
        oldestLseq = oldest or Json.Null(),
        evicted = evicted,
        capacity = GameAgentEventBuffer.CAPACITY,
        dropped = dropped,
    }
end

--------------------------------------------------------------------------------
-- 诊断 / 复位
--------------------------------------------------------------------------------

--- 缓冲统计（诊断用）。
function GameAgentEventBuffer.Stats()
    return {
        capacity = GameAgentEventBuffer.CAPACITY,
        count = ringCount,
        nextLseq = nextLseq,
        evicted = evicted,
        loggerHooked = loggerHooked,
        windowBaselineReady = windowBaselineReady,
        toastBaselineReady = toastBaselineReady,
        toastBlocked = toastBlocked,
        suppressedErrors = suppressedErrors,
    }
end

--- 只读快照：取环内最近的条目（core.errors / core.logs 用）。
-- 不推进任何游标、不触发轮询——查询必须是纯读，不能因为「看了一眼」就改变事件语义。
-- @param filterType string|nil  只取该类型；nil 取全部
-- @param limit number|nil  条数上限，默认 20
-- @return table  { entries = Json.Array, total = number, capacity, evicted }
function GameAgentEventBuffer.Snapshot(filterType, limit)
    local max = limit
    if type(max) ~= "number" or max <= 0 then
        max = 20
    end
    max = math.floor(max)

    -- 从最新往回扫，命中够数就停；环满时最旧的条目可能已被覆盖，这没关系——
    -- 快照要的是「最近发生了什么」，不是完整历史（完整历史走 events 游标）。
    local entries = {}
    local matched = 0
    for i = ringCount - 1, 0, -1 do
        local idx = ((ringStart - 1 + i) % GameAgentEventBuffer.CAPACITY) + 1
        local entry = ring[idx]
        if entry ~= nil then
            local hit = filterType == nil or entry.type == filterType
            if hit then
                matched = matched + 1
                if #entries < max then
                    entries[#entries + 1] = Json.Object({
                        lseq = entry.lseq,
                        type = entry.type,
                        data = entry.data,
                    })
                end
            end
        end
    end

    -- 倒序扫出来的是「新→旧」，翻回「旧→新」：读日志的人预期是时间正序。
    local ordered = {}
    for i = #entries, 1, -1 do
        ordered[#ordered + 1] = entries[i]
    end

    return {
        entries = Json.Array(ordered),
        total = matched,
        capacity = GameAgentEventBuffer.CAPACITY,
        evicted = evicted,
    }
end

--- 清空缓冲与基线，并还原 Logger（退出播放态 / 域重载后桥侧调用）。
function GameAgentEventBuffer.Reset()
    unhookLogger()

    ring = {}
    ringStart = 1
    ringCount = 0
    nextLseq = 0
    evicted = 0

    windowBaselineReady = false
    lastReady = {}
    toastBaselineReady = false
    toastSeen = {}
    toastBlocked = nil
    pushing = false

    lastErrorKey = nil
    errorRepeat = 0
    suppressedErrors = 0
end

return GameAgentEventBuffer
