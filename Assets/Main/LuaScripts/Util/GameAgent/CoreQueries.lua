--[[
 * [INPUT]: 依赖 Util.GameAgent.Registry（注册）、Provider/EventBuffer（事件环只读快照）、
 *          Provider/WindowProvider（窗口枚举）、Provider/Json
 * [OUTPUT]: 对外提供 GameAgentCoreQueries（注册 core.session / core.flow / core.logs /
 *          core.errors / core.config 五条内建查询）
 * [POS]: game-mcp M6 的内建查询。契约 methods.query.builtinIds 声明了这五个 id，
 *        它们不属于任何 Pack——换游戏时 Pack 全部重写，这五条照旧
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 全部判空：登录前 LuaEntry.Player 可能是 nil，Pack 可能没注册 flow，
 * 引导管理器在本工程是存根。查询返回 null 字段是合法结果，不是错误——
 * 「没有 flow」和「flow 报错」必须能区分开。
--]]

local Registry = require "Util.GameAgent.Registry"
local EventBuffer = require "Util.GameAgent.Provider.EventBuffer"
local WindowProvider = require "Util.GameAgent.Provider.WindowProvider"
local Json = require "Util.GameAgent.Provider.Json"

local GameAgentCoreQueries = {}

--------------------------------------------------------------------------------
-- 内部工具
--------------------------------------------------------------------------------

--- 安全读取 table 字段（顶层是 userdata / 跨语言对象时用 pcall 包一层）。
local function tryGet(obj, key)
    if obj == nil then
        return nil
    end
    local ok, value = pcall(function() return obj[key] end)
    if ok then
        return value
    end
    return nil
end

--- 把 nil 转成 JSON null，其余原样。
local function orNull(v)
    if v == nil then
        return Json.Null()
    end
    return v
end

--------------------------------------------------------------------------------
-- core.session
--------------------------------------------------------------------------------

local function querySession()
    local mgr = WindowProvider.GetManager()

    local windows = {}
    local readyCount = 0
    if mgr ~= nil then
        local entries = WindowProvider.Collect()
        for i = 1, #entries do
            local e = entries[i]
            windows[#windows + 1] = {
                id = e.name,
                layer = orNull(e.layer),
                state = orNull(e.stateName),
                ready = e.ready == true,
                transitioning = e.transitioning == true,
            }
            if e.ready then
                readyCount = readyCount + 1
            end
        end
    end

    -- 登录态：LuaEntry.Player 为 nil 说明还没登录（见 Assets/CLAUDE.md）。
    local player = tryGet(LuaEntry, "Player")
    local loggedIn = player ~= nil

    return {
        uiReady = mgr ~= nil,
        loggedIn = loggedIn,
        player = loggedIn and Json.Object({
            uid = orNull(tryGet(player, "uid")),
            name = orNull(tryGet(player, "name")),
            level = orNull(tryGet(player, "level")),
        }) or Json.Null(),
        windows = Json.Array(windows),
        windowCount = #windows,
        readyWindowCount = readyCount,
    }
end

--------------------------------------------------------------------------------
-- core.flow
--------------------------------------------------------------------------------

local function queryFlow()
    local provider = Registry.StateProvider
    if provider == nil then
        -- Pack 没注册状态机：flow 恒为空是合法状态，观察仍可用（技术实现 §6 加载与容错）。
        return {
            registered = false,
            state = Json.Null(),
            machine = Json.Null(),
            note = "Pack 未注册状态机提供者（RegisterStateProvider）",
        }
    end

    local ok, result = pcall(provider)
    if not ok then
        return {
            registered = true,
            state = Json.Null(),
            machine = Json.Null(),
            error = tostring(result),
        }
    end

    if type(result) ~= "table" then
        return {
            registered = true,
            state = Json.Null(),
            machine = Json.Null(),
            note = "状态机提供者未返回表",
        }
    end

    return {
        registered = true,
        state = orNull(result.state),
        machine = orNull(result.machine),
        since = orNull(result.since),
    }
end

--------------------------------------------------------------------------------
-- core.logs / core.errors
--------------------------------------------------------------------------------

local function queryLogs(params)
    local limit = params.limit
    local snapshot = EventBuffer.Snapshot(params.type, limit)
    return {
        entries = snapshot.entries,
        total = snapshot.total,
        capacity = snapshot.capacity,
        evicted = snapshot.evicted,
        note = "Lua 侧事件环的最近条目（旧→新）；完整历史用 game_events 的 since 游标",
    }
end

local function queryErrors(params)
    local limit = params.limit
    if limit == nil then
        limit = 1
    end

    local snapshot = EventBuffer.Snapshot("error", limit)
    local entries = snapshot.entries
    local latest = entries[#entries]

    return {
        latest = latest or Json.Null(),
        entries = entries,
        total = snapshot.total,
        evicted = snapshot.evicted,
        stats = Json.Object(EventBuffer.Stats()),
    }
end

--------------------------------------------------------------------------------
-- core.config
--------------------------------------------------------------------------------

local function queryConfig()
    local dataConfig = tryGet(LuaEntry, "DataConfig")

    local out = {
        available = dataConfig ~= nil,
        itemMd5 = Json.Null(),
        functionOnConfig = Json.Null(),
    }

    if dataConfig ~= nil then
        local md5 = tryGet(dataConfig, "itemMd5")
        if type(md5) == "string" then
            out.itemMd5 = md5
        end

        local fnCfg = tryGet(dataConfig, "functionOnConfig")
        if type(fnCfg) == "table" then
            -- 只回键名：配置值可能很大，且 Agent 关心的是「有哪些开关」而不是每个开关的全文。
            local keys = {}
            for k in pairs(fnCfg) do
                if type(k) == "string" then
                    keys[#keys + 1] = k
                end
            end
            table.sort(keys)
            out.functionOnConfig = Json.Array(keys)
        end
    end

    return out
end

--------------------------------------------------------------------------------
-- 注册
--------------------------------------------------------------------------------

--- 注册全部内建查询。可重复调用（Registry.Reset 之后要重新注册）。
function GameAgentCoreQueries.Register()
    Registry.RegisterBuiltinQuery({
        id = "core.session",
        title = "会话与窗口概况",
        summary = "UI 是否就绪、是否已登录、当前窗口栈与各窗口状态",
        params = nil,
        result = "{ uiReady, loggedIn, player, windows[], windowCount, readyWindowCount }",
        cost = "cheap",
        fn = querySession,
    })

    Registry.RegisterBuiltinQuery({
        id = "core.flow",
        title = "流程状态",
        summary = "Pack 注册的状态机当前状态；未注册时 registered=false",
        params = nil,
        result = "{ registered, state, machine, since? }",
        cost = "cheap",
        fn = queryFlow,
    })

    Registry.RegisterBuiltinQuery({
        id = "core.logs",
        title = "最近事件条目",
        summary = "Lua 事件环最近 N 条（可按 type 过滤），旧→新",
        params = {
            type = { type = "string", required = false, desc = "事件类型过滤，如 window.opened / toast / error" },
            limit = { type = "int", required = false, min = 1, max = 512, default = 20, desc = "条数上限" },
        },
        result = "{ entries[], total, capacity, evicted }",
        cost = "cheap",
        fn = queryLogs,
    })

    Registry.RegisterBuiltinQuery({
        id = "core.errors",
        title = "最近错误",
        summary = "最近一条 error 事件（默认 1 条）；GAME_ERROR 回执的 hint 指向这里",
        params = {
            limit = { type = "int", required = false, min = 1, max = 100, default = 1, desc = "条数上限" },
        },
        result = "{ latest, entries[], total, evicted, stats }",
        cost = "cheap",
        fn = queryErrors,
    })

    Registry.RegisterBuiltinQuery({
        id = "core.config",
        title = "全局配置概况",
        summary = "DataConfig 是否可用、itemMd5、功能开关键名列表",
        params = nil,
        result = "{ available, itemMd5, functionOnConfig[] }",
        cost = "cheap",
        fn = queryConfig,
    })
end

return GameAgentCoreQueries
