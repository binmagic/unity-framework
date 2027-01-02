--[[
 * [INPUT]: 依赖 Provider/Json、Provider/Snapshot、Provider/WindowProvider、Provider/ControlProvider、
 *          Provider/NodeId、Provider/Tree、Provider/KindMap、Provider/Digest、Provider/EventBuffer、
 *          Schema、Registry、Plan、CoreQueries
 * [OUTPUT]: 对外提供全局表 GameAgent（Hello / Observe / Resolve / Manifest / Describe / Intro / Query /
 *          DrainEvents / PushEvent / Plan / Evaluate / Policy），每个入口 xpcall 包裹，错误统一 Logger.LogError 并回 GAME_ERROR
 * [POS]: game-mcp 的 Lua provider 入口。桥通过 Env.Global.GetInPath<LuaFunction>("GameAgent.Observe") 调用
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 约定（契约 luaProvider）：参数与返回值一律 JSON 字符串；nil 表示无结果。
 * M6 起 Manifest / Describe / Query / Plan / Evaluate 全部真实实现（不再是 UNSUPPORTED 占位）：
 *   - 内建 core.* 查询由 CoreQueries 注册；
 *   - Pack 能力由 Registry 承载，Pack 文件在首次需要时懒加载（ensurePack）；
 *   - @alias 经 Registry 别名表解析，observe / act / wait 都能用。
 *
 * 加载顺序有讲究：core.* 必须先于 Pack 注册（Pack 不许占 core. 前缀，但重复 id 要能报出来），
 * 且 Pack 加载失败不能拖垮只读路径——observe 在 Pack 坏掉时仍要能用。
 *
 * TestOpenWindow / TestCloseWindow / TestSetStopClicking / TestSetInteractable / TestSetRectSize /
 * TestRaiseError / TestShowTips / TestEventStats / TestDebugToast / TestRegister / TestRegisterFixture /
 * TestUnregister / TestSwapHints / SelfCheck / Reset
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
local Schema = require "Util.GameAgent.Schema"
local Registry = require "Util.GameAgent.Registry"
local Plan = require "Util.GameAgent.Plan"
local CoreQueries = require "Util.GameAgent.CoreQueries"

local GameAgent = {}

GameAgent.GAP_VERSION = "1.0.0"

--- 上一次 observe 的快照（供 diff 视图做基线）。
local lastSnapshot = nil

--- 内建 core.* 是否已注册。
local coreRegistered = false

--- Pack 加载状态：nil 未尝试 / true 成功 / false 失败。
local packLoadState = nil
local packLoadError = nil

--- Pack 模块路径（契约未规定；Pack 是可选的，缺失不算错误）。
--- 换游戏时只改这一行，桥与网关零改动；LianLianPack 保留供 Demo 夹具回归。
local PACK_MODULE = "Util.GameAgent.Pack.MahjongPack"

--- TestSwapHints 的还原现场（只在验收窗口期内非 nil）。
local originalHintsProvider = nil
local hintsSwapped = false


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
-- 启动：内建 core.* 与 Pack
--------------------------------------------------------------------------------

--- 注册内建 core.* 查询（幂等）。
local function ensureCore()
    if coreRegistered then
        return
    end
    CoreQueries.Register()
    coreRegistered = true
end

--- 懒加载 Pack。失败只记错、不抛——只读路径（observe / query）不能被坏 Pack 拖垮。
-- @return boolean ok, string|nil error
local function ensurePack()
    if packLoadState ~= nil then
        return packLoadState, packLoadError
    end

    ensureCore()

    -- Pack 是可选的：模块不存在不算错误（换游戏时可能还没写 Pack）。
    local okRequire, module = pcall(require, PACK_MODULE)
    if not okRequire then
        local message = tostring(module)
        if string.find(message, "module '" .. PACK_MODULE .. "' not found", 1, true) ~= nil then
            packLoadState = true
            packLoadError = nil
            return true, nil
        end

        packLoadState = false
        packLoadError = message
        if Logger ~= nil then
            pcall(function() Logger.LogError("[GameAgent] Pack 加载失败: " .. message) end)
        end
        return false, message
    end

    -- Pack 模块可以只 return 一个注册函数，也可以直接在 require 时注册完。
    if type(module) == "function" then
        local okCall, err = pcall(module, Registry)
        if not okCall then
            packLoadState = false
            packLoadError = tostring(err)
            if Logger ~= nil then
                pcall(function() Logger.LogError("[GameAgent] Pack 注册失败: " .. tostring(err)) end)
            end
            return false, packLoadError
        end
    end

    packLoadState = true
    packLoadError = nil
    return true, nil
end

GameAgent.EnsurePack = ensurePack

--------------------------------------------------------------------------------
-- Hello
--------------------------------------------------------------------------------

--- game 元信息、capabilities、Pack 概览。
function GameAgent.Hello()
    return guard("Hello", function()
        ensureCore()
        local packOk, packErr = ensurePack()

        local capabilities = Json.Array({
            "observe", "query", "events", "act", "invoke", "wait", "manifest", "describe", "intro", "screenshot",
        })

        local pack = Json.Object({
            registered = packOk == true,
            module = PACK_MODULE,
            queries = #Registry.Ids("queries"),
            actions = #Registry.Ids("actions"),
            aliases = #Registry.Ids("aliases"),
            playbooks = #Registry.Ids("playbooks"),
            states = #Registry.Ids("states"),
            events = #Registry.Ids("events"),
            errors = Json.Array(Registry.Errors),
            loadError = packErr or Json.Null(),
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

        ensureCore()
        ensurePack()

        -- @alias 在这里统一换成 nodeId：observe / act / wait 的 node 视图都走本入口，
        -- 在这一处解析，下游（Snapshot / 桥侧前置管线）就都只认 nodeId。
        if type(args.node) == "string" and string.sub(args.node, 1, 1) == "@" then
            local resolved = Registry.ResolveAlias(args.node)
            if resolved == nil then
                return errorJson("NODE_NOT_FOUND", "别名未注册: " .. tostring(args.node),
                    "用 game_manifest(section=aliases) 看已注册别名，或用 observe 拿 nodeId")
            end
            args.node = resolved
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

        ensureCore()
        ensurePack()

        -- @alias：经 Registry 别名表换成 nodeId。后续流程只认 nodeId，
        -- 这样别名改动不需要桥侧知道（技术实现 §4.1「由 Pack 的 alias 屏蔽」）。
        local aliasUsed = nil
        if string.sub(nodeIdOrAlias, 1, 1) == "@" then
            local resolved = Registry.ResolveAlias(nodeIdOrAlias)
            if resolved == nil then
                return errorJson("NODE_NOT_FOUND", "别名未注册: " .. nodeIdOrAlias,
                    "用 game_manifest(section=aliases) 看已注册别名，或用 observe 拿 nodeId")
            end
            aliasUsed = nodeIdOrAlias
            nodeIdOrAlias = resolved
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
-- Manifest / Describe（T6.6）
--------------------------------------------------------------------------------

--- 声明的 id。别名表用 alias 字段存名字（RegisterAlias(alias, nodeId, title)），
-- 直接读 decl.id 会让 manifest 的 aliases 段整段没有 id——Agent 拿到一串没有名字的条目。
local function entryId(decl)
    return decl.id or decl.alias
end

--- 把一条声明转成 manifest 条目（默认只回 id + 一句话）。
local function manifestEntry(kind, decl)
    return {
        id = entryId(decl),
        kind = kind,
        title = decl.title,
        summary = decl.summary or Json.Null(),
    }
end

--- 把一条声明转成 describe 详情（含 params schema、risk、availableIn、examples）。
local function describeEntry(kind, decl)
    local out = {
        id = entryId(decl),
        kind = kind,
        title = decl.title,
        summary = decl.summary or Json.Null(),
    }

    if decl.params ~= nil then
        out.params = Json.Array(Schema.Describe(decl.params))
    else
        out.params = Json.Array({})
    end

    if decl.result ~= nil then
        out.result = decl.result
    end
    if decl.cost ~= nil then
        out.cost = decl.cost
    end
    if decl.risk ~= nil then
        out.risk = decl.risk
    end
    if decl.availableIn ~= nil then
        out.availableIn = decl.availableIn
    end
    if decl.bypassUi ~= nil then
        out.bypassUi = decl.bypassUi
    end
    if decl.examples ~= nil then
        out.examples = Json.Array(decl.examples)
    end
    if decl.steps ~= nil then
        out.steps = Json.Array(decl.steps)
    end
    if decl.nodeId ~= nil then
        out.nodeId = decl.nodeId
    end
    if decl.data ~= nil then
        out.data = decl.data
    end

    -- action 的执行形态（macro / handler）。out.kind 是 describe 的种类名（"action"），
    -- 不补这一段，Agent 分不清 steps 是「待执行的声明」还是「已经在 Lua 里跑完了」。
    if kind == "action" and type(decl.kind) == "string" then
        out.execKind = decl.kind
    end

    return out
end

--- 能力目录。
-- @param section string  all | queries | actions | playbooks | states | events | aliases
-- @param detail boolean|nil  true 才带 schema
function GameAgent.Manifest(section, detail)
    return guard("Manifest", function()
        ensureCore()
        ensurePack()

        local sec = section
        if sec == nil or sec == "" then
            sec = "all"
        end

        local known = {
            all = true, queries = true, actions = true, playbooks = true,
            states = true, events = true, aliases = true,
        }
        if not known[sec] then
            return errorJson("INVALID_ARGS", "未知 section: " .. tostring(sec),
                "section 取 all | queries | actions | playbooks | states | events | aliases")
        end

        local wantDetail = detail == true
        local function collect(sectionName, kind, tbl)
            if sec ~= "all" and sec ~= sectionName then
                return {}
            end
            local ids = {}
            for id in pairs(tbl) do
                ids[#ids + 1] = id
            end
            table.sort(ids)

            local out = {}
            for i = 1, #ids do
                local decl = tbl[ids[i]]
                out[i] = wantDetail and describeEntry(kind, decl) or manifestEntry(kind, decl)
            end
            return out
        end

        return okJson(Json.Object({
            section = sec,
            detail = wantDetail,
            queries = Json.Array(collect("queries", "query", Registry.Queries)),
            actions = Json.Array(collect("actions", "action", Registry.Actions)),
            playbooks = Json.Array(collect("playbooks", "playbook", Registry.Playbooks)),
            states = Json.Array(collect("states", "state", Registry.States)),
            events = Json.Array(collect("events", "event", Registry.EventTypes)),
            aliases = Json.Array(collect("aliases", "alias", Registry.Aliases)),
            -- gm 未开启时，gm.* 不进 manifest（也不可调）：T8.1 的「不可见也不可调」。
            allowGm = Registry.AllowGm,
            errors = Json.Array(Registry.Errors),
        }))
    end)
end

--- 单项详情。
-- @param kind string  query | action | alias | playbook | state | event
-- @param id string
function GameAgent.Describe(kind, id)
    return guard("Describe", function()
        ensureCore()
        ensurePack()

        if type(kind) ~= "string" or kind == "" then
            return errorJson("INVALID_ARGS", "缺少 kind",
                "kind 取 query | action | alias | playbook | state | event")
        end
        if type(id) ~= "string" or id == "" then
            return errorJson("INVALID_ARGS", "缺少 id", "用 game_manifest 枚举可用 id")
        end

        local decl = Registry.Get(kind, id)
        if decl == nil then
            local sectionOf = {
                query = "queries",
                action = "actions",
                alias = "aliases",
                playbook = "playbooks",
                state = "states",
                event = "events",
            }
            return errorJson("NODE_NOT_FOUND", "未注册: " .. kind .. " " .. id,
                "用 game_manifest(section=" .. tostring(sectionOf[kind] or "all") .. ") 枚举")
        end

        -- gm 未开启时不可见也不可调（与 manifest 一致）。
        if string.sub(id, 1, 3) == "gm." and not Registry.AllowGm then
            return errorJson("POLICY_DENIED", "gm 能力未开启: " .. id,
                "gm 只能由用户在菜单 Tools/Game Agent 里打开；报告用户，不绕过")
        end

        return okJson(Json.Object(describeEntry(kind, decl)))
    end)
end

--------------------------------------------------------------------------------
-- Intro（框架级玩法介绍入口）
--------------------------------------------------------------------------------

--- 把 id 列表拼成可读短语；空列表回「无」，不写死任何游戏内容。
local function joinIds(ids)
    if #ids == 0 then
        return "无"
    end
    return table.concat(ids, "、")
end

--- 规范化 Widget Map 条目：{ id, window?, title, kind?, target?, when? }。
-- 非法条目静默跳过，保证坏数据不会让 game_intro 整体失败；恒回 Json.Array。
local function normalizeWidgets(raw)
    local out = {}
    if type(raw) == "table" then
        for i = 1, #raw do
            local item = raw[i]
            if type(item) == "table" and type(item.id) == "string" and item.id ~= "" then
                out[#out + 1] = Json.Object({
                    id = item.id,
                    window = type(item.window) == "string" and item.window or Json.Null(),
                    title = type(item.title) == "string" and item.title or item.id,
                    kind = type(item.kind) == "string" and item.kind or Json.Null(),
                    target = type(item.target) == "string" and item.target or Json.Null(),
                    when = type(item.when) == "string" and item.when or Json.Null(),
                })
            end
        end
    end
    return Json.Array(out)
end

--- Pack 未注册 Widget Map 时的降级：从别名表派生控件地图。
-- nodeId 形如 <窗口名>#<节点路径>，取 # 前的窗口名作为所属界面；
-- 不写死任何游戏内容，Pack 只要注册了 @alias 就能得到一份可用的控件地图。
local function buildFrameworkWidgets()
    local aliases = Registry.Ids("aliases")
    local out = {}
    for i = 1, #aliases do
        local alias = aliases[i]
        local entry = Registry.Aliases[alias]
        local window = Json.Null()
        local hash = string.find(entry.nodeId, "#", 1, true)
        if hash ~= nil and hash > 1 then
            window = string.sub(entry.nodeId, 1, hash - 1)
        end
        out[#out + 1] = {
            id = alias,
            window = window,
            title = entry.title or alias,
        }
    end
    return normalizeWidgets(out)
end

--- 取 Pack 通过 RegisterWidgetMap 声明的控件地图。
local function resolvePackWidgets(detail)
    local provider = Registry.WidgetMapProvider
    if provider == nil then
        return nil
    end
    local raw
    if type(provider) == "function" then
        local ok, result = pcall(provider, detail)
        if not ok then
            return nil
        end
        raw = result
    else
        raw = provider
    end
    local normalized = normalizeWidgets(raw)
    return #normalized > 0 and normalized or nil
end

--- 确定 Widget Map 及其来源：IntroProvider.widgets > RegisterWidgetMap > 别名表降级。
local function resolveWidgets(packData, detail)
    if packData ~= nil and packData.widgets ~= nil then
        local normalized = normalizeWidgets(packData.widgets)
        if #normalized > 0 then
            return normalized, "pack"
        end
    end
    local packWidgets = resolvePackWidgets(detail)
    if packWidgets ~= nil and #packWidgets > 0 then
        return packWidgets, "pack"
    end
    return buildFrameworkWidgets(), "framework"
end

--- Pack 未注册 IntroProvider 时的降级介绍：仅由能力目录推导，保证任何游戏都能用。
local function buildFrameworkIntro(detail)
    local queries = Registry.Ids("queries")
    local actions = Registry.Ids("actions")
    local playbooks = Registry.Ids("playbooks")
    local aliases = Registry.Ids("aliases")

    local lines = {
        "本游戏尚未注册专属玩法介绍，以下是框架根据当前暴露的能力自动生成的说明。",
        string.format("当前暴露 %d 项只读查询、%d 项可调用动作、%d 个操作剧本、%d 个控件别名。",
            #queries, #actions, #playbooks, #aliases),
        "只读查询：" .. joinIds(queries) .. "。",
        "自定义动作：" .. joinIds(actions) .. "（先 game_describe 看参数，再 game_invoke 调用）。",
    }
    if #playbooks > 0 then
        lines[#lines + 1] = "推荐操作剧本：" .. joinIds(playbooks) .. "（用 game_describe(kind=playbook, id=…) 看步骤）。"
    end
    lines[#lines + 1] = "先看后动：用 game_observe 观察当前界面，用返回的 nodeId 或 @alias 指定控件。"

    local widgets, widgetsSource = resolveWidgets(nil, detail)
    local out = {
        title = "玩法介绍（框架生成）",
        summary = "Pack 未注册专属介绍；内容由能力目录推导",
        text = table.concat(lines, "\n"),
        highlights = Json.Array({
            "只读查询：" .. joinIds(queries),
            "自定义动作：" .. joinIds(actions),
            "操作剧本：" .. joinIds(playbooks),
        }),
        note = "游戏 Pack 可通过 Registry.RegisterIntroProvider(fn) 提供专属玩法说明，" ..
            "通过 Registry.RegisterWidgetMap(fn) 提供控件地图",
        widgets = widgets,
        widgetsSource = widgetsSource,
        available = false,
        source = "framework",
    }

    if detail then
        local steps = Json.Array({
            "game_help() 读操作守则与能力目录",
            "game_intro(detail=true) 读玩法说明与 Widget Map",
            "game_observe(view=screen) 确认当前界面与可操作控件",
            "game_manifest(section=all) 查看本游戏暴露的查询、动作与剧本",
            "需要执行自定义能力时：game_describe(kind=action|query, id=…) → game_invoke / game_query",
        })
        out.steps = steps
        local detailLines = {
            out.text,
            "",
            "上手步骤：",
        }
        for i = 1, #steps do
            detailLines[#detailLines + 1] = string.format("%d. %s", i, steps[i])
        end
        detailLines[#detailLines + 1] = ""
        detailLines[#detailLines + 1] = "控件别名：" .. joinIds(aliases)
        out.text = table.concat(detailLines, "\n")
    end

    return out
end

--- 只读玩法介绍与 Widget Map。Pack 可选提供 IntroProvider / WidgetMapProvider；
-- 未提供时框架降级，不写死任何游戏内容。
-- IntroProvider 签名 fn(detail?) -> string | table | nil；返回 nil 或非法类型时同样降级。
-- @param detail boolean|nil
function GameAgent.Intro(detail)
    return guard("Intro", function()
        ensureCore()
        ensurePack()

        local wantDetail = detail == true
        local provider = Registry.IntroProvider
        local packData = nil
        if provider ~= nil then
            local ok, result = pcall(provider, wantDetail)
            if ok and result ~= nil then
                if type(result) == "string" then
                    packData = { text = result }
                elseif type(result) == "table" then
                    packData = result
                end
            end
        end

        if packData ~= nil then
            local widgets, widgetsSource = resolveWidgets(packData, wantDetail)
            return okJson(Json.Object({
                available = true,
                source = "pack",
                title = packData.title or "玩法介绍",
                summary = packData.summary or Json.Null(),
                text = type(packData.text) == "string" and packData.text or "",
                highlights = packData.highlights or Json.Null(),
                steps = packData.steps or Json.Null(),
                widgets = widgets,
                widgetsSource = widgetsSource,
                note = packData.note or Json.Null(),
            }))
        end

        return okJson(Json.Object(buildFrameworkIntro(wantDetail)))
    end)
end

--------------------------------------------------------------------------------
-- Query（T6.3）
--------------------------------------------------------------------------------

--- 执行一次查询（内部用：Query 入口与 Plan 的 query.check 共用同一套校验与执行）。
-- @return table|nil data, string|nil code, string|nil message
-- 错误用 code 返回而不是靠消息前缀反推：中文前缀按字节切会切错
-- （"参数不符" 是 12 字节，string.sub(err,1,9) 只拿到 "参数不"，永远匹配不上）。
local function runQuery(id, args)
    if type(id) ~= "string" or id == "" then
        return nil, "INVALID_ARGS", "缺少 id"
    end

    local decl = Registry.Queries[id]
    if decl == nil then
        -- 未注册 id 必须回明确错误，不能回空数据：空数据会让 Agent 以为「查到了，就是没有」。
        return nil, "NODE_NOT_FOUND", "查询未注册: " .. id
    end

    local normalized, fault = Schema.Validate(decl.params, args)
    if fault ~= nil then
        return nil, "INVALID_ARGS", "参数不符: " .. tostring(fault.message) ..
            (fault.hint ~= nil and ("（" .. tostring(fault.hint) .. "）") or "")
    end

    local ok, result = pcall(decl.fn, normalized or {})
    if not ok then
        return nil, "GAME_ERROR", "查询执行失败: " .. tostring(result)
    end

    return result, nil, nil
end

--- 只读查询。
-- @param id string
-- @param argsJson string|nil
function GameAgent.Query(id, argsJson)
    return guard("Query", function()
        ensureCore()
        ensurePack()

        if type(id) ~= "string" or id == "" then
            return errorJson("INVALID_ARGS", "缺少 id", "id 形如 core.session / <pack>.<name>")
        end

        -- gm 未开启时不可调。
        if string.sub(id, 1, 3) == "gm." and not Registry.AllowGm then
            return errorJson("POLICY_DENIED", "gm 能力未开启: " .. id,
                "gm 只能由用户在菜单 Tools/Game Agent 里打开；报告用户，不绕过")
        end

        local args = nil
        if type(argsJson) == "string" and argsJson ~= "" then
            local decoded, err = Json.Decode(argsJson)
            if decoded == nil then
                return errorJson("INVALID_ARGS", "argsJson 解析失败: " .. tostring(err), nil)
            end
            args = decoded
        end

        -- 契约 query.params 分三层：id / params（查询自己的参数）/ cursor + limit（桥侧分页）。
        -- 只有 params 参与 schema 校验：把 cursor / limit 一起塞进校验输入，
        -- core.logs 这种自己声明了 limit 的查询就会把桥侧分页参数当成自己的参数，
        -- 传 limit=10 想分页，结果被当成「只要 10 条日志」。
        local queryArgs = nil
        if type(args) == "table" and args.params ~= nil and not Json.IsNull(args.params) then
            if type(args.params) ~= "table" then
                return errorJson("INVALID_ARGS", "params 必须是对象",
                    "查询自己的参数放 params；分页用顶层的 cursor / limit")
            end
            queryArgs = args.params
        end

        local data, errCode, errMessage = runQuery(id, queryArgs)
        if data == nil then
            return errorJson(errCode or "GAME_ERROR", tostring(errMessage),
                "用 game_manifest(section=queries) 看已注册查询；用 game_describe 看参数")
        end

        -- atSeq 由桥侧补（Lua 不知道桥的全局 seq），这里只出 data。
        return okJson(Json.Object({
            data = data,
            truncated = Json.Null(),
        }))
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

--------------------------------------------------------------------------------
-- Plan / Evaluate（T6.4）
--------------------------------------------------------------------------------

--- 自定义动作计划。Lua 出计划，桥逐步执行（技术实现 §5.5）。
-- @param id string  action id
-- @param argsJson string|nil  动作参数
-- @param dryRun boolean|nil
function GameAgent.Plan(id, argsJson, dryRun)
    return guard("Plan", function()
        ensureCore()
        ensurePack()

        if type(id) ~= "string" or id == "" then
            return errorJson("INVALID_ARGS", "缺少 id", "id 形如 <命名空间>.<名字>")
        end

        -- gm 未开启时不可调（与 manifest / describe / query 一致）。
        if string.sub(id, 1, 3) == "gm." and not Registry.AllowGm then
            return errorJson("POLICY_DENIED", "gm 能力未开启: " .. id,
                "gm 只能由用户在菜单 Tools/Game Agent 里打开；报告用户，不绕过")
        end

        local action = Registry.Actions[id]
        if action == nil then
            return errorJson("NODE_NOT_FOUND", "动作未注册: " .. id,
                "用 game_manifest(section=actions) 看已注册的动作")
        end

        local args = nil
        if type(argsJson) == "string" and argsJson ~= "" then
            local decoded, err = Json.Decode(argsJson)
            if decoded == nil then
                return errorJson("INVALID_ARGS", "argsJson 解析失败: " .. tostring(err), nil)
            end
            args = decoded
        end

        -- 参数按 action 声明的 schema 校验：缺参 / 类型错 / 越界都在这里回 INVALID_ARGS，
        -- 不留到桥执行某一步时才炸（那时错误信息已经混在「第 N 步失败」里，很难定位）。
        local normalized, fault = Schema.Validate(action.params, args)
        if fault ~= nil then
            return errorJson("INVALID_ARGS", tostring(fault.message),
                fault.hint or "用 game_describe(kind=action, id=" .. id .. ") 看参数")
        end

        local plan, code, message, hint = Plan.Build(id, normalized, dryRun == true)
        if plan == nil then
            return errorJson(code or "GAME_ERROR", message or "生成计划失败", hint)
        end

        return okJson(Json.Object(plan))
    end)
end

--- macro 非注入步骤判定 / 执行（flow.expect / query.check / emit）。
-- @param stepJson string  已代入参数的步骤
-- @param stateJson string|nil  桥侧给的状态摘要
function GameAgent.Evaluate(stepJson, stateJson)
    return guard("Evaluate", function()
        ensureCore()
        ensurePack()

        if type(stepJson) ~= "string" or stepJson == "" then
            return errorJson("INVALID_ARGS", "stepJson 不能为空", nil)
        end

        local step, err = Json.Decode(stepJson)
        if step == nil then
            return errorJson("INVALID_ARGS", "stepJson 解析失败: " .. tostring(err), nil)
        end

        local state = nil
        if type(stateJson) == "string" and stateJson ~= "" then
            local decoded, stateErr = Json.Decode(stateJson)
            if decoded == nil then
                return errorJson("INVALID_ARGS", "stateJson 解析失败: " .. tostring(stateErr), nil)
            end
            state = decoded
        end

        local outcome = Plan.Evaluate(step, state, runQuery, function(eventType, data)
            return EventBuffer.Push(eventType, data)
        end)

        return okJson(Json.Object({
            ok = outcome.ok == true,
            code = outcome.code or Json.Null(),
            message = outcome.message or Json.Null(),
            hint = outcome.hint or Json.Null(),
            data = outcome.data or Json.Null(),
        }))
    end)
end

--------------------------------------------------------------------------------
-- Policy / gm 闸
--------------------------------------------------------------------------------

--- 桥侧告知 allowGm 状态（菜单 Tools/Game Agent 的开关）。只影响 gm.* 的注册与可见性。
function GameAgent.SetAllowGm(allow)
    Registry.AllowGm = allow == true
    return okJson(Json.Object({ allowGm = Registry.AllowGm }))
end

--- 查询当前是否允许 gm.*（供业务侧 GM 闸读取；默认 false）
function GameAgent.IsAllowGm()
    return Registry.AllowGm == true
end

--- Pack 声明的策略段。
function GameAgent.Policy()
    return guard("Policy", function()
        ensureCore()
        ensurePack()

        local policy = Registry.Policy
        return okJson(Json.Object({
            denyActions = Json.Array(policy.denyActions or {}),
            denyRisk = Json.Array(policy.denyRisk or {}),
            denyNodes = Json.Array(policy.denyNodes or {}),
            allowGm = Registry.AllowGm,
            requireConfirmRisk = Json.Array(policy.requireConfirmRisk or {}),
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

--- provider 自检：映射表完备性、补扫命中、缓存状态、注册表状态。
function GameAgent.SelfCheck()
    return guard("SelfCheck", function()
        ensureCore()
        local packOk, packErr = ensurePack()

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
            pack = Json.Object({
                loaded = packOk == true,
                loadError = packErr or Json.Null(),
                queries = #Registry.Ids("queries"),
                actions = #Registry.Ids("actions"),
                aliases = #Registry.Ids("aliases"),
                playbooks = #Registry.Ids("playbooks"),
                states = #Registry.Ids("states"),
                events = #Registry.Ids("events"),
                registryErrors = Json.Array(Registry.Errors),
                allowGm = Registry.AllowGm,
            }),
        }))
    end)
end

--- 仅供验收 harness 使用：试注册一条 query / action / alias，回注册期是否报错。
-- 非法注册必须「在注册时就报错」，不能等到调用才失败（T6.1 验收点）。
-- 注册失败会往 Registry.Errors 追加一条，这里跑完还原，避免污染 manifest 的 errors 段。
-- @param kind string  query | action | alias
-- @param declJson string  声明（alias 传 { alias, nodeId, title }）
function GameAgent.TestRegister(kind, declJson)
    return guard("TestRegister", function()
        ensureCore()
        ensurePack()

        if type(declJson) ~= "string" or declJson == "" then
            return errorJson("INVALID_ARGS", "declJson 不能为空", nil)
        end

        local decl, err = Json.Decode(declJson)
        if decl == nil then
            return errorJson("INVALID_ARGS", "declJson 解析失败: " .. tostring(err), nil)
        end

        local before = #Registry.Errors
        local ok, regErr = pcall(function()
            if kind == "query" then
                Registry.RegisterQuery(decl)
            elseif kind == "action" then
                Registry.RegisterAction(decl)
            elseif kind == "alias" then
                Registry.RegisterAlias(decl.alias, decl.nodeId, decl.title)
            else
                error("未知 kind: " .. tostring(kind))
            end
        end)

        -- 还原错误列表：验收不该在 manifest 里留下痕迹。
        for i = #Registry.Errors, before + 1, -1 do
            Registry.Errors[i] = nil
        end

        return okJson(Json.Object({
            accepted = ok,
            error = ok and Json.Null() or tostring(regErr),
        }))
    end)
end

--- 仅供验收 harness 使用：注册一条验收专用能力（跑完用 TestUnregister 清掉）。
-- 这些能力只存在于验收窗口期，不进 Pack、不进文档，也不该被 manifest 当成正式能力。
-- @param kind string  arrayQuery | placeholderAction | failMacro
-- @param id string
function GameAgent.TestRegisterFixture(kind, id)
    return guard("TestRegisterFixture", function()
        ensureCore()
        ensurePack()

        if type(id) ~= "string" or id == "" then
            return errorJson("INVALID_ARGS", "id 不能为空", nil)
        end

        if kind == "arrayQuery" then
            -- 返回纯数组：桥侧只对「data 是数组」的查询做 cursor / limit 分页，
            -- 内建的 core.* 全都回对象，不给夹具就永远验不到分页那一段。
            Registry.RegisterQuery({
                id = id,
                title = "验收用：定长数组",
                summary = "返回 500 个整数，用于验证桥侧数组分页与 truncated",
                fn = function()
                    local out = {}
                    for i = 1, 500 do
                        out[i] = i
                    end
                    return Json.Array(out)
                end,
            })
        elseif kind == "placeholderAction" then
            -- steps 引用了 params 里没有的占位：必须在 Plan 阶段就回 INVALID_ARGS，
            -- 而不是把 "{{missingNode}}" 当成 nodeId 丢给桥（那会变成一个莫名其妙的 NODE_NOT_FOUND）。
            Registry.RegisterAction({
                id = id,
                title = "验收用：占位缺参数",
                summary = "steps 引用未声明的占位，用于验证 Plan 阶段报错",
                risk = "safe",
                steps = {
                    { kind = "ui.click", node = "{{missingNode}}" },
                },
            })
        elseif kind == "failMacro" then
            -- 第 0 步点一个未注册别名必然失败；第 1 步的 emit 绝不能被执行（失败即停）。
            Registry.RegisterAction({
                id = id,
                title = "验收用：首步必失败",
                summary = "第 0 步必然失败，用于验证失败即停与 steps[] 回执",
                risk = "state_changing",
                steps = {
                    { kind = "ui.click", node = "@nav.__not_registered__" },
                    { kind = "emit", type = "gameplay.demo", data = { tag = "should-not-run" } },
                },
            })
        else
            return errorJson("INVALID_ARGS", "未知 fixture: " .. tostring(kind),
                "kind 取 arrayQuery | placeholderAction | failMacro")
        end

        return okJson(Json.Object({ registered = id, kind = kind }))
    end)
end

--- 仅供验收 harness 使用：注销一条能力（把 TestRegisterFixture 注册的夹具清掉）。
function GameAgent.TestUnregister(kind, id)
    return guard("TestUnregister", function()
        if type(id) ~= "string" or id == "" then
            return errorJson("INVALID_ARGS", "id 不能为空", nil)
        end

        local removed = false
        if kind == "query" then
            removed = Registry.Queries[id] ~= nil
            Registry.Queries[id] = nil
        elseif kind == "action" then
            removed = Registry.Actions[id] ~= nil
            Registry.Actions[id] = nil
        else
            return errorJson("INVALID_ARGS", "未知 kind: " .. tostring(kind), "kind 取 query | action")
        end

        return okJson(Json.Object({ removed = removed, id = id }))
    end)
end

--- 仅供验收 harness 使用：临时把 hints 提供者换成探针（marker 为空则还原）。
-- Pack 的 hints 提供者在本工程恒返回空数组（引导是存根），
-- 「空数组」和「没接上提供者」在快照里长得一模一样——不换探针就没法证明
-- 快照的 hints 段真的走的是 Pack 的提供者。
function GameAgent.TestSwapHints(marker)
    return guard("TestSwapHints", function()
        ensureCore()
        ensurePack()

        if marker == nil or marker == "" then
            if hintsSwapped then
                Registry.HintsProvider = originalHintsProvider
                originalHintsProvider = nil
                hintsSwapped = false
            end
            return okJson(Json.Object({ swapped = false }))
        end

        if not hintsSwapped then
            originalHintsProvider = Registry.HintsProvider
            hintsSwapped = true
        end

        Registry.HintsProvider = function()
            return { { kind = "blocking", text = marker, target = "probe" } }
        end

        return okJson(Json.Object({ swapped = true, marker = marker }))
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
    Registry.Reset()
    lastSnapshot = nil
    -- 注册表清了，core.* 与 Pack 都要重新注册；下次入口调用时由 ensure* 重新拉起。
    coreRegistered = false
    packLoadState = nil
    packLoadError = nil
    originalHintsProvider = nil
    hintsSwapped = false
    return okJson(Json.Object({ reset = true }))
end

--------------------------------------------------------------------------------
-- 挂到全局
--------------------------------------------------------------------------------

_G.GameAgent = GameAgent

return GameAgent
