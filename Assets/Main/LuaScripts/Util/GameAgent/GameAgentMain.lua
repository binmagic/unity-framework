--[[
 * [INPUT]: 依赖 Provider/Json、Provider/Snapshot、Provider/WindowProvider、Provider/ControlProvider、
 *          Provider/NodeId、Provider/Tree、Provider/KindMap、Provider/Digest、Provider/EventBuffer
 * [OUTPUT]: 对外提供全局表 GameAgent（Hello / Observe / Resolve / Manifest / Describe / Query /
 *          DrainEvents / PushEvent / Plan / Evaluate / Policy），每个入口 xpcall 包裹，错误统一 Logger.LogError 并回 GAME_ERROR
 * [POS]: game-mcp M2 的 Lua provider 入口。桥通过 Env.Global.GetInPath<LuaFunction>("GameAgent.Observe") 调用
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 约定（契约 luaProvider）：参数与返回值一律 JSON 字符串；nil 表示无结果。
 * M2 范围：Observe / Resolve / Hello 已实现；Manifest / Describe / Query / Plan / Evaluate / Policy
 * 返回 UNSUPPORTED 占位（M6 Pack 落地后补齐）。
 * M3 新增：NodeIdOfInstance（遮挡者回执）、DirectClick（无指针 handler 时的 direct 兜底）。
 * M4 新增：DrainEvents 真实实现（事件环 Lua 半边）、PushEvent（Pack / 测试写入事件）。
 * TestOpenWindow / TestCloseWindow / TestSetStopClicking / TestSetInteractable / TestSetRectSize /
 * TestRaiseError / TestShowTips / TestEventStats / TestDebugToast / SelfCheck / Reset
 * 仅供验收 harness 使用，不进协议、不进 manifest。
 * TestDebugToast 是诊断钩子：toast 轮询抓不到时，用它看窗口在不在 / 就绪否 / 路径解析到哪一步断的。
--]]

local Json = require "Util.GameAgent.Provider.Json"
local Snapshot = require "Util.GameAgent.Provider.Snapshot"
local WindowProvider = require "Util.GameAgent.Provider.WindowProvider"
local ControlProvider = require "Util.GameAgent.Provider.ControlProvider"
local NodeId = require "Util.GameAgent.Provider.NodeId"
local Tree = require "Util.GameAgent.Provider.Tree"
local KindMap = require "Util.GameAgent.Provider.KindMap"
local Digest = require "Util.GameAgent.Provider.Digest"
local EventBuffer = require "Util.GameAgent.Provider.EventBuffer"

local GameAgent = {}

GameAgent.GAP_VERSION = "1.0.0"

--- 上一次 observe 的快照（供 diff 视图做基线）。
local lastSnapshot = nil

--------------------------------------------------------------------------------
-- 错误封装
--------------------------------------------------------------------------------

--- 统一错误响应：{ ok = false, code, message, hint }
local function errorJson(code, message, hint)
    return Json.Encode(Json.Object({
        ok = false,
        code = code,
        message = message,
        hint = hint or Json.Null(),
    }))
end

--- 成功响应：{ ok = true, data = <payload> }
local function okJson(payload)
    return Json.Encode(Json.Object({
        ok = true,
        data = payload,
    }))
end

--- traceback 截断（≤ 1KB，契约 luaProvider 加载与容错）。
local function truncateTraceback(text)
    if type(text) ~= "string" then
        return tostring(text)
    end
    if #text <= 1024 then
        return text
    end
    return string.sub(text, 1, 1024) .. " …[已截断]"
end

--- xpcall 包裹：出错时 Logger.LogError 并回 GAME_ERROR。
local function guard(name, fn)
    local ok, result = xpcall(fn, function(err)
        return debug.traceback(tostring(err), 2)
    end)

    if not ok then
        local traceback = truncateTraceback(result)
        if Logger ~= nil then
            pcall(function() Logger.LogError("[GameAgent] " .. name .. " 失败: " .. traceback) end)
        end
        return errorJson("GAME_ERROR", name .. " 执行失败", traceback)
    end

    if type(result) ~= "string" then
        return errorJson("GAME_ERROR", name .. " 未返回字符串", "provider 入口必须返回 JSON 字符串")
    end

    return result
end

--------------------------------------------------------------------------------
-- 环境判定
--------------------------------------------------------------------------------

--- Lua 侧 UI 环境是否就绪（UIManager 单例存在且已建层）。
local function isUiReady()
    local mgr = WindowProvider.GetManager()
    if mgr == nil then
        return false
    end
    local layers = nil
    local ok = pcall(function() layers = mgr.layers end)
    if not ok or type(layers) ~= "table" then
        return false
    end
    return true
end

GameAgent.IsUiReady = isUiReady

--------------------------------------------------------------------------------
-- Hello
--------------------------------------------------------------------------------

--- game 元信息、capabilities、Pack 概览。
function GameAgent.Hello()
    return guard("Hello", function()
        local capabilities = Json.Array({
            "observe", "query", "events", "act", "invoke", "wait", "manifest", "describe", "screenshot",
        })

        local pack = Json.Object({
            registered = false,
            note = "M2 阶段 Pack 未接入（M6 落地）；flow / gameplay / hints 均为空",
        })

        return okJson(Json.Object({
            gapVersion = GameAgent.GAP_VERSION,
            capabilities = capabilities,
            uiReady = isUiReady(),
            pack = pack,
            provider = Json.Object({
                module = "Util.GameAgent.GameAgentMain",
                kindMapClasses = #KindMap.AllClassNames,
            }),
        }))
    end)
end

--------------------------------------------------------------------------------
-- Observe
--------------------------------------------------------------------------------

--- 快照。view / argsJson 由桥侧传入。
-- @param view string  screen | window | node | tree | diff
-- @param argsJson string|nil  { window, node, sinceSeq, detail }
function GameAgent.Observe(view, argsJson)
    return guard("Observe", function()
        if not isUiReady() then
            return errorJson("BRIDGE_UNREACHABLE", "UI 环境未就绪（未进 Play 或 UIManager 未起）",
                "提示用户进入 Play 模式")
        end

        local args = {}
        if type(argsJson) == "string" and argsJson ~= "" then
            local decoded, err = Json.Decode(argsJson)
            if decoded == nil then
                return errorJson("INVALID_ARGS", "argsJson 解析失败: " .. tostring(err), nil)
            end
            if type(decoded) == "table" then
                args = decoded
            end
        end

        local v = view
        if v == nil or v == "" then
            v = "screen"
        end

        if v == "diff" then
            args.previous = lastSnapshot
        end

        local snapshot, reason = Snapshot.Observe(v, args)

        if snapshot == nil then
            local code = "INVALID_ARGS"
            local hint = "用 game_observe(view=screen) 重新观察"
            if reason == "window-not-found" or reason == "node-not-found" then
                code = "NODE_NOT_FOUND"
                hint = "重新 game_observe，用 filter 找"
            elseif reason == "window-not-ready" then
                code = "BRIDGE_UNREACHABLE"
                hint = "窗口尚未 Open，稍后重试"
            end
            return errorJson(code, "observe(" .. tostring(v) .. ") 失败: " .. tostring(reason), hint)
        end

        -- 记下基线（只记 screen/window，node/tree 不作为 diff 基线）
        if v == "screen" or v == "window" then
            lastSnapshot = {
                digest = snapshot.digest,
                windows = snapshot.windows,
                controls = snapshot.controls,
                flags = snapshot.flags,
                flow = snapshot.flow,
            }
        end

        return okJson(snapshot)
    end)
end

--------------------------------------------------------------------------------
-- Resolve
--------------------------------------------------------------------------------

--- nodeId → { window, transformPath, kind, rect, state, component }。
-- rect 由桥侧按 instanceId 计算后回填，这里给 null。
-- @param nodeIdOrAlias string
function GameAgent.Resolve(nodeIdOrAlias)
    return guard("Resolve", function()
        if type(nodeIdOrAlias) ~= "string" or nodeIdOrAlias == "" then
            return errorJson("INVALID_ARGS", "nodeId 不能为空", nil)
        end

        if not isUiReady() then
            return errorJson("BRIDGE_UNREACHABLE", "UI 环境未就绪", "提示用户进入 Play 模式")
        end

        -- M2 无 alias 表（M6 Pack 落地），@alias 一律 NODE_NOT_FOUND
        if string.sub(nodeIdOrAlias, 1, 1) == "@" then
            return errorJson("NODE_NOT_FOUND", "别名未注册: " .. nodeIdOrAlias,
                "M2 阶段无 alias 表；用 observe 拿 nodeId")
        end

        local windowName, path, cellKey, parseErr = NodeId.Parse(nodeIdOrAlias)
        if windowName == nil then
            return errorJson("NODE_NOT_FOUND", "nodeId 格式非法: " .. tostring(parseErr),
                "nodeId 形如 <窗口名>#<节点路径>")
        end

        local windowEntry = WindowProvider.Find(windowName)
        if windowEntry == nil then
            return errorJson("NODE_NOT_FOUND", "窗口不存在: " .. windowName, "重新 game_observe")
        end
        if not windowEntry.ready then
            return errorJson("NODE_NOT_FOUND", "窗口未就绪: " .. windowName .. "（state=" ..
                tostring(windowEntry.stateName) .. "）", "等窗口 Open 后重试")
        end

        -- 先按路径反查（快路径）
        local transform, resolveErr = NodeId.ResolvePath(windowEntry.rootTransform, path)
        local foundBy = "path"

        -- 回退：扫描窗口组件表匹配缓存路径（技术实现 §4.1）
        if transform == nil then
            local collected = ControlProvider.CollectWindow(windowEntry, { includeLabels = true })
            local all = {}
            for i = 1, #collected.controls do
                all[#all + 1] = collected.controls[i]
            end
            for i = 1, #collected.supplemental do
                all[#all + 1] = collected.supplemental[i]
            end

            local matched = nil
            for i = 1, #all do
                if all[i].id == nodeIdOrAlias then
                    matched = all[i]
                    break
                end
            end

            if matched == nil then
                return errorJson("NODE_NOT_FOUND",
                    "路径解析失败: " .. tostring(resolveErr), "重新 game_observe，用 filter 找")
            end

            foundBy = "componentTable"
            return okJson(Json.Object({
                window = windowName,
                transformPath = path,
                kind = matched.kind,
                rect = Json.Null(),
                state = Json.Object({
                    visible = matched.state.visible,
                    enabled = matched.state.enabled,
                    selected = matched.state.selected,
                    checked = matched.state.checked,
                    editable = matched.state.editable,
                    focus = matched.state.focus,
                }),
                component = Json.Object({
                    source = matched.source,
                    className = matched.className or Json.Null(),
                    instanceId = matched.instanceId,
                    nodeName = matched.nodeName,
                }),
                label = matched.label or Json.Null(),
                value = matched.value or Json.Null(),
                actions = Json.Array(matched.actions or {}),
                hint = matched.hint or Json.Null(),
                cellKey = cellKey or Json.Null(),
                resolvedBy = foundBy,
            }))
        end

        -- 路径反查命中：补齐语义信息（找对应控件条目）
        -- 注意口径：组件表的键是 gameObject:GetInstanceID()，与 transform:GetInstanceID() 不同，
        -- 这里必须取 gameObject 的 id，否则匹配不到控件条目（M2 实测踩坑）。
        local instanceId = nil
        local okGo, goObj = pcall(function() return transform.gameObject end)
        if okGo and goObj ~= nil then
            local okId, id = pcall(function() return goObj:GetInstanceID() end)
            if okId and type(id) == "number" then
                instanceId = id
            end
        end

        local collected = ControlProvider.CollectWindow(windowEntry, { includeLabels = true })
        local matched = nil
        local all = {}
        for i = 1, #collected.controls do
            all[#all + 1] = collected.controls[i]
        end
        for i = 1, #collected.supplemental do
            all[#all + 1] = collected.supplemental[i]
        end
        for i = 1, #all do
            if all[i].instanceId == instanceId then
                matched = all[i]
                break
            end
        end

        if matched == nil then
            -- 节点存在但没有任何 Lua 组件 / 原生交互组件：仍算可解析，kind 记 custom
            return okJson(Json.Object({
                window = windowName,
                transformPath = path,
                kind = "custom:node",
                rect = Json.Null(),
                state = Json.Object({
                    visible = true,
                    enabled = false,
                    selected = false,
                    checked = false,
                    editable = false,
                    focus = false,
                }),
                component = Json.Object({
                    source = "none",
                    className = Json.Null(),
                    instanceId = instanceId or Json.Null(),
                    nodeName = path,
                }),
                label = Json.Null(),
                value = Json.Null(),
                actions = Json.Array({}),
                hint = "该节点没有 Lua 组件也没有原生交互组件",
                cellKey = cellKey or Json.Null(),
                resolvedBy = foundBy,
            }))
        end

        return okJson(Json.Object({
            window = windowName,
            transformPath = path,
            kind = matched.kind,
            rect = Json.Null(),
            state = Json.Object({
                visible = matched.state.visible,
                enabled = matched.state.enabled,
                selected = matched.state.selected,
                checked = matched.state.checked,
                editable = matched.state.editable,
                focus = matched.state.focus,
            }),
            component = Json.Object({
                source = matched.source,
                className = matched.className or Json.Null(),
                instanceId = matched.instanceId,
                nodeName = matched.nodeName,
            }),
            label = matched.label or Json.Null(),
            value = matched.value or Json.Null(),
            actions = Json.Array(matched.actions or {}),
            hint = matched.hint or Json.Null(),
            cellKey = cellKey or Json.Null(),
            resolvedBy = foundBy,
        }))
    end)
end

--------------------------------------------------------------------------------
-- 占位入口（M6 落地）
--------------------------------------------------------------------------------

local function unsupported(name, milestone)
    return errorJson("UNSUPPORTED", name .. " 尚未实现",
        "当前里程碑（M4 事件与等待）不提供该能力；" .. milestone)
end

--- 能力目录。
function GameAgent.Manifest(section)
    return guard("Manifest", function()
        return unsupported("Manifest", "M6 Pack 落地后提供")
    end)
end

--- 单项详情。
function GameAgent.Describe(kind, id)
    return guard("Describe", function()
        return unsupported("Describe", "M6 Pack 落地后提供")
    end)
end

--- 只读查询。
function GameAgent.Query(id, argsJson)
    return guard("Query", function()
        return unsupported("Query", "M6 Pack 落地后提供")
    end)
end

--- 拉取 Lua 侧事件缓冲新增条目（M4 事件环）。
-- 桥每帧调用一次；lastLseq 为桥上次已消费到的本地序号，nil / 非数字按全量。
-- 返回 { events = [{ lseq, type, data }], lastLseq, oldestLseq, evicted, capacity, dropped }
function GameAgent.DrainEvents(lastLseq)
    return guard("DrainEvents", function()
        return okJson(EventBuffer.Drain(lastLseq))
    end)
end

--- 写入一条自定义事件（Pack 的 gameplay.* / 测试钩子）。data 为 JSON 字符串或 nil。
function GameAgent.PushEvent(eventType, dataJson)
    return guard("PushEvent", function()
        if type(eventType) ~= "string" or eventType == "" then
            return errorJson("INVALID_ARGS", "type 不能为空", "事件类型形如 gameplay.<name>")
        end

        local data = nil
        if type(dataJson) == "string" and dataJson ~= "" then
            local decoded, err = Json.Decode(dataJson)
            if decoded == nil then
                return errorJson("INVALID_ARGS", "dataJson 解析失败: " .. tostring(err), nil)
            end
            data = decoded
        end

        local lseq, reason = EventBuffer.Push(eventType, data)
        if lseq == nil then
            return errorJson("INVALID_ARGS", tostring(reason), nil)
        end

        return okJson(Json.Object({ lseq = lseq, type = eventType }))
    end)
end

--- 自定义动作计划。
function GameAgent.Plan(id, argsJson, dryRun)
    return guard("Plan", function()
        return unsupported("Plan", "M6 Pack 落地后提供")
    end)
end

--- macro 非注入步骤判定。
function GameAgent.Evaluate(stepJson, stateJson)
    return guard("Evaluate", function()
        return unsupported("Evaluate", "M6 Pack 落地后提供")
    end)
end

--- Pack 声明的策略段。
function GameAgent.Policy()
    return guard("Policy", function()
        return okJson(Json.Object({
            denyActions = Json.Array({}),
            denyRisk = Json.Array({}),
            denyNodes = Json.Array({}),
            allowGm = false,
            requireConfirmRisk = Json.Array({}),
            maxStepsPerMinute = 120,
        }))
    end)
end

--------------------------------------------------------------------------------
-- 动作辅助（M3）
--------------------------------------------------------------------------------

--- 定位 nodeId 对应的窗口条目与节点。
-- @return table|nil, string|nil  { entry, transform, gameObject, goId, path, cellKey }, reason
local function locateNode(nodeId)
    local windowName, path, cellKey, parseErr = NodeId.Parse(nodeId)
    if windowName == nil then
        return nil, "nodeId 格式非法: " .. tostring(parseErr)
    end

    local entry = WindowProvider.Find(windowName)
    if entry == nil then
        return nil, "窗口不存在: " .. windowName
    end
    if not entry.ready then
        return nil, "窗口未就绪: " .. windowName .. "（state=" .. tostring(entry.stateName) .. "）"
    end

    local transform, resolveErr = NodeId.ResolvePath(entry.rootTransform, path)
    if transform == nil then
        return nil, "路径解析失败: " .. tostring(resolveErr)
    end

    local go = nil
    local okGo, goObj = pcall(function() return transform.gameObject end)
    if okGo then
        go = goObj
    end

    local goId = nil
    if go ~= nil then
        local okId, id = pcall(function() return go:GetInstanceID() end)
        if okId and type(id) == "number" then
            goId = id
        end
    end

    return {
        entry = entry,
        transform = transform,
        gameObject = go,
        goId = goId,
        path = path,
        cellKey = cellKey,
    }, nil
end

--- 取节点上满足条件的 Lua 组件（按 view.components[gameObjectId]）。
-- @return component|nil, string|nil  component, className
local function findLuaComponent(located, predicate)
    if located == nil or located.goId == nil then
        return nil, nil
    end

    local view = located.entry.window.View
    if view == nil or type(view.components) ~= "table" then
        return nil, nil
    end

    local classMap = view.components[located.goId]
    if type(classMap) ~= "table" then
        return nil, nil
    end

    for cls, cmp in pairs(classMap) do
        if cmp ~= nil then
            local cname = nil
            pcall(function() cname = cls.__cname end)
            if predicate == nil or predicate(cname, cmp) then
                return cmp, cname
            end
        end
    end

    return nil, nil
end

--- 按 gameObject instanceId 反查 nodeId（遮挡者回执用）。
-- 遮挡者可能不在任何窗口的 UI 树里（全局 Canvas），此时回 NODE_NOT_FOUND，由桥侧降级为只报名字与 instanceId。
function GameAgent.NodeIdOfInstance(instanceId)
    return guard("NodeIdOfInstance", function()
        if type(instanceId) ~= "number" then
            return errorJson("INVALID_ARGS", "instanceId 必须是数字", nil)
        end

        if not isUiReady() then
            return errorJson("BRIDGE_UNREACHABLE", "UI 环境未就绪", "提示用户进入 Play 模式")
        end

        local windowEntries = WindowProvider.Collect()
        for i = 1, #windowEntries do
            local entry = windowEntries[i]
            if entry.ready and entry.rootTransform ~= nil then
                local tree = Tree.Walk(entry.rootTransform)
                local node = tree.byGoId[instanceId]
                if node ~= nil then
                    local nodeId = NodeId.Of(entry.name, node.transform, entry.rootTransform, nil)
                    return okJson(Json.Object({
                        nodeId = nodeId or Json.Null(),
                        window = entry.name,
                        name = node.name,
                        instanceId = instanceId,
                    }))
                end
            end
        end

        return errorJson("NODE_NOT_FOUND", "该 instanceId 不在任何就绪窗口的 UI 树里", nil)
    end)
end

--- direct 兜底：绕过射线与事件，直接调 Lua 组件的 Click()。
-- 仅在目标没有任何指针 handler 时由桥侧调用，回执必须标 bypassUi = true。
function GameAgent.DirectClick(nodeId)
    return guard("DirectClick", function()
        if type(nodeId) ~= "string" or nodeId == "" then
            return errorJson("INVALID_ARGS", "nodeId 不能为空", nil)
        end

        if not isUiReady() then
            return errorJson("BRIDGE_UNREACHABLE", "UI 环境未就绪", "提示用户进入 Play 模式")
        end

        local located, reason = locateNode(nodeId)
        if located == nil then
            return errorJson("NODE_NOT_FOUND", reason, "重新 game_observe，用 filter 找")
        end

        local cmp, cname = findLuaComponent(located, function(_, c)
            return type(c.Click) == "function"
        end)

        if cmp == nil then
            return errorJson("UNSUPPORTED", "该节点没有可直调的 Lua 点击入口（无 Click 方法）",
                "该控件只能走射线注入；确认它实现了 IPointerClickHandler")
        end

        local ok, err = pcall(function() cmp:Click() end)
        if not ok then
            return errorJson("GAME_ERROR", "direct 点击执行失败: " .. tostring(err), nil)
        end

        return okJson(Json.Object({
            invoked = true,
            className = cname or Json.Null(),
            nodeId = nodeId,
        }))
    end)
end

--- 仅供验收 harness 使用：置/清 UIButton 的连点保护（验证 NODE_DISABLED）。
function GameAgent.TestSetStopClicking(nodeId, value)
    return guard("TestSetStopClicking", function()
        if type(nodeId) ~= "string" or nodeId == "" then
            return errorJson("INVALID_ARGS", "nodeId 不能为空", nil)
        end

        local located, reason = locateNode(nodeId)
        if located == nil then
            return errorJson("NODE_NOT_FOUND", reason, nil)
        end

        local cmp, cname = findLuaComponent(located, function(name)
            return name == "UIButton"
        end)

        if cmp == nil then
            return errorJson("NODE_NOT_FOUND", "该节点上没有 UIButton 组件", nil)
        end

        cmp.stopClicking = value == true
        return okJson(Json.Object({ nodeId = nodeId, className = cname, stopClicking = cmp.stopClicking }))
    end)
end

--- 仅供验收 harness 使用：置/清原生 Button 的 interactable（验证置灰 NODE_DISABLED）。
function GameAgent.TestSetInteractable(nodeId, value)
    return guard("TestSetInteractable", function()
        if type(nodeId) ~= "string" or nodeId == "" then
            return errorJson("INVALID_ARGS", "nodeId 不能为空", nil)
        end

        local located, reason = locateNode(nodeId)
        if located == nil then
            return errorJson("NODE_NOT_FOUND", reason, nil)
        end

        local cmp = findLuaComponent(located, function(_, c)
            local okBtn, btn = pcall(function() return c.unity_uibutton end)
            return okBtn and btn ~= nil
        end)

        if cmp == nil or cmp.unity_uibutton == nil then
            return errorJson("NODE_NOT_FOUND", "该节点上没有原生 Button", nil)
        end

        local ok, err = pcall(function() cmp.unity_uibutton.interactable = value == true end)
        if not ok then
            return errorJson("GAME_ERROR", "设置 interactable 失败: " .. tostring(err), nil)
        end

        return okJson(Json.Object({ nodeId = nodeId, interactable = value == true }))
    end)
end

--- 仅供验收 harness 使用：改目标 RectTransform 的尺寸（验证「部分遮挡」下的选点）。
-- batchmode 固定 640x480，DemoQuick 里 620x640 的居中 Panel 会盖满全屏，
-- 全屏遮罩 Mask 物理上无处可点；缩小 Panel 让遮罩露出可点区域，
-- 才能验证「中心被挡 → rect 内采样命中」与「显式 point 被挡即 NODE_OCCLUDED」。
function GameAgent.TestSetRectSize(nodeId, width, height)
    return guard("TestSetRectSize", function()
        if type(nodeId) ~= "string" or nodeId == "" then
            return errorJson("INVALID_ARGS", "nodeId 不能为空", nil)
        end

        if type(width) ~= "number" or type(height) ~= "number" then
            return errorJson("INVALID_ARGS", "width / height 必须是数字", nil)
        end

        local located, reason = locateNode(nodeId)
        if located == nil then
            return errorJson("NODE_NOT_FOUND", reason, nil)
        end

        local rt = nil
        local okRt, res = pcall(function()
            return located.transform:GetComponent(typeof(CS.UnityEngine.RectTransform))
        end)
        if okRt then
            rt = res
        end

        if rt == nil then
            return errorJson("NODE_NOT_FOUND", "该节点没有 RectTransform", nil)
        end

        -- Vector2 被 Lua 侧覆盖成纯 Lua 表（Common/Tools/UnityEngine/Vector2.lua:327），
        -- 不能构造后赋给 sizeDelta；SetSizeWithCurrentAnchors(axis, float) 不需要构造向量。
        local okSet, err = pcall(function()
            rt:SetSizeWithCurrentAnchors(CS.UnityEngine.RectTransform.Axis.Horizontal, width)
            rt:SetSizeWithCurrentAnchors(CS.UnityEngine.RectTransform.Axis.Vertical, height)
        end)

        if not okSet then
            return errorJson("GAME_ERROR", "设置尺寸失败: " .. tostring(err), nil)
        end

        return okJson(Json.Object({ nodeId = nodeId, width = width, height = height }))
    end)
end

--------------------------------------------------------------------------------
-- 诊断
--------------------------------------------------------------------------------

--- provider 自检：映射表完备性、补扫命中、缓存状态。
function GameAgent.SelfCheck()
    return guard("SelfCheck", function()
        local windowEntries = WindowProvider.Collect()
        local collected = ControlProvider.CollectAll(windowEntries, { includeLabels = true })

        return okJson(Json.Object({
            uiReady = isUiReady(),
            windows = #windowEntries,
            readyWindows = collected.stats.windows,
            luaComponents = collected.stats.luaComponents,
            luaControls = collected.stats.luaControls,
            supplementalHits = collected.stats.supplementalHits,
            skippedInactive = collected.stats.skippedInactive,
            unknownClasses = Json.Array(collected.unknownClasses),
            kindMapClasses = Json.Array(KindMap.AllClassNames),
            nodeIdCacheSize = NodeId.CacheSize(),
        }))
    end)
end

--- 仅供验收 harness 使用：打开窗口。
-- M2 是只读里程碑，Agent 不能开窗；harness 需要自己开关窗口来验证「重开后 nodeId 不变」。
-- M3 的 act 能力落地后，此入口应只保留给测试用（不进协议、不进 manifest）。
function GameAgent.TestOpenWindow(windowName)
    return guard("TestOpenWindow", function()
        if type(windowName) ~= "string" or windowName == "" then
            return errorJson("INVALID_ARGS", "windowName 不能为空", nil)
        end
        local mgr = WindowProvider.GetManager()
        if mgr == nil then
            return errorJson("BRIDGE_UNREACHABLE", "UIManager 未就绪", nil)
        end
        mgr:OpenWindow(windowName)
        return okJson(Json.Object({ opened = windowName }))
    end)
end

--- 仅供验收 harness 使用：关闭窗口。
function GameAgent.TestCloseWindow(windowName)
    return guard("TestCloseWindow", function()
        if type(windowName) ~= "string" or windowName == "" then
            return errorJson("INVALID_ARGS", "windowName 不能为空", nil)
        end
        local mgr = WindowProvider.GetManager()
        if mgr == nil then
            return errorJson("BRIDGE_UNREACHABLE", "UIManager 未就绪", nil)
        end
        mgr:DestroyWindow(windowName)
        return okJson(Json.Object({ closed = windowName }))
    end)
end

--- 仅供验收 harness 使用：主动打一条 Lua 错误日志（验证 Logger 透传包装能进事件环）。
function GameAgent.TestRaiseError(message)
    return guard("TestRaiseError", function()
        if type(message) ~= "string" or message == "" then
            message = "M4 验收用错误"
        end
        Logger.LogError(message)
        return okJson(Json.Object({ raised = true, message = message }))
    end)
end

--- 仅供验收 harness 使用：走真实 UIUtil.ShowTips（验证 toast 轮询能抓到提示文本）。
function GameAgent.TestShowTips(message)
    return guard("TestShowTips", function()
        if type(message) ~= "string" or message == "" then
            message = "M4 验收用提示"
        end
        if UIUtil == nil or type(UIUtil.ShowTips) ~= "function" then
            return errorJson("UNSUPPORTED", "UIUtil.ShowTips 不可用", nil)
        end
        UIUtil.ShowTips(message)
        return okJson(Json.Object({ shown = true, message = message }))
    end)
end

--- 仅供验收 harness 使用：事件缓冲统计。
function GameAgent.TestEventStats()
    return guard("TestEventStats", function()
        return okJson(Json.Object(EventBuffer.Stats()))
    end)
end

--- 仅供诊断使用：为什么 pollToast 没产出事件（窗口在不在 / 就绪否 / 路径解析到哪一步）。
function GameAgent.TestDebugToast()
    return guard("TestDebugToast", function()
        local entry = WindowProvider.Find("UICommonMessageBar")
        local out = {
            windowFound = entry ~= nil,
            ready = entry ~= nil and entry.ready or false,
            stateName = entry ~= nil and entry.stateName or nil,
            rootName = nil,
            children = {},
            paths = {},
        }

        if entry ~= nil and entry.rootTransform ~= nil then
            out.rootName = tostring(entry.rootTransform.name)
            local count = entry.rootTransform.childCount
            for i = 0, count - 1 do
                out.children[#out.children + 1] = tostring(entry.rootTransform:GetChild(i).name)
            end
        end

        local probePaths = {
            "Panel",
            "Panel/msgItem1",
            "Panel/msgItem1/doTween",
            "Panel/msgItem1/doTween/Text",
            "Panel/msgItem2/doTween/Text",
        }
        for i = 1, #probePaths do
            local node, reason = NodeId.ResolvePath(entry and entry.rootTransform or nil, probePaths[i])
            local item = { path = probePaths[i], resolved = node ~= nil, reason = reason }
            if node ~= nil then
                item.name = tostring(node.name)
                local okGo, go = pcall(function() return node.gameObject end)
                if okGo and go ~= nil then
                    local probe = Tree.ProbeNode(go, Tree.EnsureTypes())
                    item.hasText = probe ~= nil and probe.hasText or false
                    item.text = probe ~= nil and probe.text or nil
                end
            end
            out.paths[#out.paths + 1] = item
        end

        return okJson(Json.Object(out))
    end)
end

--- 清空 provider 缓存（退出播放态 / 域重载后桥侧调用）。
function GameAgent.Reset()
    NodeId.ClearCache()
    EventBuffer.Reset()
    lastSnapshot = nil
    return okJson(Json.Object({ reset = true }))
end

--------------------------------------------------------------------------------
-- 挂到全局
--------------------------------------------------------------------------------

_G.GameAgent = GameAgent

return GameAgent
