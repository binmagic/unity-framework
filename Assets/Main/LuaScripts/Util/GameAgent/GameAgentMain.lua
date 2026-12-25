--[[
 * [INPUT]: 依赖 Provider/Json、Provider/Snapshot、Provider/WindowProvider、Provider/ControlProvider、
 *          Provider/NodeId、Provider/Tree、Provider/KindMap、Provider/Digest
 * [OUTPUT]: 对外提供全局表 GameAgent（Hello / Observe / Resolve / Manifest / Describe / Query /
 *          DrainEvents / Plan / Evaluate / Policy），每个入口 xpcall 包裹，错误统一 Logger.LogError 并回 GAME_ERROR
 * [POS]: game-mcp M2 的 Lua provider 入口。桥通过 Env.Global.GetInPath<LuaFunction>("GameAgent.Observe") 调用
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 约定（契约 luaProvider）：参数与返回值一律 JSON 字符串；nil 表示无结果。
 * M2 范围：Observe / Resolve / Hello 已实现；Manifest / Describe / Query / Plan / Evaluate /
 * DrainEvents / Policy 返回 UNSUPPORTED 占位（M4 事件环、M6 Pack 落地后补齐）。
 * TestOpenWindow / TestCloseWindow / SelfCheck / Reset 仅供验收 harness 使用，不进协议、不进 manifest。
--]]

local Json = require "Util.GameAgent.Provider.Json"
local Snapshot = require "Util.GameAgent.Provider.Snapshot"
local WindowProvider = require "Util.GameAgent.Provider.WindowProvider"
local ControlProvider = require "Util.GameAgent.Provider.ControlProvider"
local NodeId = require "Util.GameAgent.Provider.NodeId"
local Tree = require "Util.GameAgent.Provider.Tree"
local KindMap = require "Util.GameAgent.Provider.KindMap"
local Digest = require "Util.GameAgent.Provider.Digest"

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
        local instanceId = nil
        local okId, id = pcall(function() return transform:GetInstanceID() end)
        if okId and type(id) == "number" then
            instanceId = id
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
-- 占位入口（M4 / M6 落地）
--------------------------------------------------------------------------------

local function unsupported(name, milestone)
    return errorJson("UNSUPPORTED", name .. " 尚未实现",
        "当前里程碑（M2 观察）不提供该能力；" .. milestone)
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

--- 拉取 Lua 侧事件缓冲新增条目。
function GameAgent.DrainEvents(lastLseq)
    return guard("DrainEvents", function()
        -- M2 无事件缓冲：返回空增量，桥侧 seq 分配不受影响
        return okJson(Json.Object({
            events = Json.Array({}),
            lastLseq = 0,
        }))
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

--- 清空 provider 缓存（退出播放态 / 域重载后桥侧调用）。
function GameAgent.Reset()
    NodeId.ClearCache()
    lastSnapshot = nil
    return okJson(Json.Object({ reset = true }))
end

--------------------------------------------------------------------------------
-- 挂到全局
--------------------------------------------------------------------------------

_G.GameAgent = GameAgent

return GameAgent
