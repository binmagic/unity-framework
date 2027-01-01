--[[
 * [INPUT]: 依赖 Util.GameAgent.Schema（声明校验）
 * [OUTPUT]: 对外提供 GameAgentRegistry（RegisterQuery / RegisterAction / RegisterAlias /
 *          RegisterSummary / RegisterStateProvider / RegisterHintsProvider / RegisterIntroProvider /
 *          RegisterWidgetMap / RegisterPolicy / RegisterPlaybook / RegisterEventType；能力目录查询、别名解析、注册期错误收集）
 * [POS]: game-mcp M6 的 Pack 注册 API。Pack 只调本模块，桥与网关零改动
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 命名空间（技术实现 §6）：`ui.` / `core.` / `gm.` 是保留前缀，Pack 不许占。
 *   - `ui.*`   桥内建动作（ui.click / ui.input / ui.set / ui.drag），占了会与桥的动词撞 id；
 *   - `core.*` 桥内建查询（core.session / core.flow / core.logs / core.errors / core.config）；
 *   - `gm.*`   调试能力，只有桥 allowGm 打开时才允许注册（Registry.AllowGm，默认 false）。
 * 内建项走 RegisterBuiltin*，绕过命名空间检查——它们本身就是这些前缀的合法使用者。
 *
 * 注册期校验：必填字段缺失、id 命名空间违规、params schema 非法，都在注册时 error()。
 * 「等到调用才报错」是 M6 最容易踩的坑：Pack 写错一个字段，Agent 会在半小时后
 * 拿到一个 NODE_NOT_FOUND 或空数据，完全无从判断是 Pack 没注册上还是 id 写错了。
 *
 * 风险缺省按 state_changing（宁可高估）。
--]]

local Schema = require "Util.GameAgent.Schema"

local GameAgentRegistry = {}

--- 保留前缀。
local RESERVED_PREFIXES = { "ui.", "core.", "gm." }

--- 桥是否放行 gm.*（由桥通过 GameAgent.SetAllowGm 设置；默认关）。
GameAgentRegistry.AllowGm = false

--- 注册期错误（Pack 加载失败时逐条留痕，供 manifest / SelfCheck 诊断）。
GameAgentRegistry.Errors = {}

--------------------------------------------------------------------------------
-- 内部工具
--------------------------------------------------------------------------------

local function recordError(kind, id, reason)
    local text = "[" .. tostring(kind) .. "] " .. tostring(id) .. ": " .. tostring(reason)
    GameAgentRegistry.Errors[#GameAgentRegistry.Errors + 1] = text
    if Logger ~= nil then
        pcall(function() Logger.LogError("[GameAgent] 注册失败 " .. text) end)
    end
    return text
end

--- 注册失败：留痕 + 抛错（抛错是为了让 Pack 加载立刻失败，而不是带病上线）。
local function reject(kind, id, reason)
    error(recordError(kind, id, reason), 2)
end

local function isReserved(id)
    for i = 1, #RESERVED_PREFIXES do
        local prefix = RESERVED_PREFIXES[i]
        if string.sub(id, 1, #prefix) == prefix then
            return prefix
        end
    end
    return nil
end

--- 校验 id：非空字符串 + 命名空间。
local function checkId(kind, id, opts)
    if type(id) ~= "string" or id == "" then
        reject(kind, id, "id 必须是非空字符串")
    end

    if opts ~= nil and opts.builtin then
        return
    end

    local prefix = isReserved(id)
    if prefix ~= nil then
        if prefix == "gm." then
            if not GameAgentRegistry.AllowGm then
                reject(kind, id, "gm.* 需要桥开启 allowGm（Tools/Game Agent 菜单）才能注册")
            end
            return
        end
        reject(kind, id, prefix .. " 是保留前缀，Pack 不能占用（内建能力走 RegisterBuiltin*）")
    end
end

local function checkTitle(kind, id, decl)
    if type(decl.title) ~= "string" or decl.title == "" then
        reject(kind, id, "缺少 title（manifest 要靠它给 Agent 一句话说明）")
    end
end

local function checkParams(kind, id, decl)
    local ok, reason = Schema.CheckDeclaration(decl.params)
    if not ok then
        reject(kind, id, "params schema 非法: " .. tostring(reason))
    end
end

--- 风险等级白名单。
local RISKS = {
    safe = true,
    state_changing = true,
    irreversible = true,
    external = true,
    debug = true,
}

local function normalizeRisk(kind, id, decl)
    local risk = decl.risk
    if risk == nil then
        -- 缺省按 state_changing：宁可高估。声明成 safe 是「我认为它不改状态」，
        -- 声明成 state_changing 只是「我没把握」，后者更安全。
        return "state_changing"
    end
    if not RISKS[risk] then
        reject(kind, id, "risk 非法: " .. tostring(risk) ..
            "（取 safe / state_changing / irreversible / external / debug）")
    end
    return risk
end

--------------------------------------------------------------------------------
-- 存储
--------------------------------------------------------------------------------

GameAgentRegistry.Queries = {}
GameAgentRegistry.Actions = {}
GameAgentRegistry.Aliases = {}
GameAgentRegistry.AliasByNodeId = {}
GameAgentRegistry.Playbooks = {}
GameAgentRegistry.States = {}
GameAgentRegistry.EventTypes = {}

--- 单例型 provider（全局只有一个）。
GameAgentRegistry.SummaryProvider = nil
GameAgentRegistry.StateProvider = nil
GameAgentRegistry.HintsProvider = nil
GameAgentRegistry.IntroProvider = nil
GameAgentRegistry.WidgetMapProvider = nil

--- Pack 声明的策略段。
GameAgentRegistry.Policy = {
    denyActions = {},
    denyRisk = {},
    denyNodes = {},
    requireConfirmRisk = {},
}

--------------------------------------------------------------------------------
-- 注册：query
--------------------------------------------------------------------------------

--- 注册一条只读查询。
-- @param decl table { id, title, summary, params, result, cost, fn }
function GameAgentRegistry.RegisterQuery(decl)
    if type(decl) ~= "table" then
        reject("query", "?", "声明必须是表")
    end

    local id = decl.id
    checkId("query", id)
    checkTitle("query", id, decl)
    checkParams("query", id, decl)

    if type(decl.fn) ~= "function" then
        reject("query", id, "缺少 fn（签名 (params) -> data）")
    end
    if GameAgentRegistry.Queries[id] ~= nil then
        reject("query", id, "id 重复注册")
    end

    GameAgentRegistry.Queries[id] = {
        id = id,
        title = decl.title,
        summary = decl.summary,
        params = decl.params,
        result = decl.result,
        cost = decl.cost,
        fn = decl.fn,
        builtin = false,
    }
end

--- 注册内建查询（core.*）。绕过命名空间检查，但仍校验必填字段与 schema。
function GameAgentRegistry.RegisterBuiltinQuery(decl)
    if type(decl) ~= "table" then
        reject("query", "?", "声明必须是表")
    end

    local id = decl.id
    checkId("query", id, { builtin = true })
    checkTitle("query", id, decl)
    checkParams("query", id, decl)

    if type(decl.fn) ~= "function" then
        reject("query", id, "缺少 fn")
    end
    if GameAgentRegistry.Queries[id] ~= nil then
        reject("query", id, "id 重复注册")
    end

    GameAgentRegistry.Queries[id] = {
        id = id,
        title = decl.title,
        summary = decl.summary,
        params = decl.params,
        result = decl.result,
        cost = decl.cost,
        fn = decl.fn,
        builtin = true,
    }
end

--------------------------------------------------------------------------------
-- 注册：action
--------------------------------------------------------------------------------

--- 注册一条自定义动作。
-- @param decl table { id, title, summary, params, result, risk, availableIn,
--                    kind = "macro"|"handler", steps | fn, bypassUi, examples }
function GameAgentRegistry.RegisterAction(decl)
    if type(decl) ~= "table" then
        reject("action", "?", "声明必须是表")
    end

    local id = decl.id
    checkId("action", id)
    checkTitle("action", id, decl)
    checkParams("action", id, decl)

    local kind = decl.kind
    if kind == nil then
        -- 有 steps 就是 macro，有 fn 就是 handler；两个都给算歧义。
        if decl.steps ~= nil and decl.fn ~= nil then
            reject("action", id, "steps 与 fn 只能给一个（macro 用 steps，handler 用 fn）")
        end
        kind = decl.steps ~= nil and "macro" or "handler"
    end

    if kind ~= "macro" and kind ~= "handler" then
        reject("action", id, "kind 必须是 macro 或 handler，实际收到 " .. tostring(kind))
    end

    if kind == "macro" then
        if type(decl.steps) ~= "table" or #decl.steps == 0 then
            reject("action", id, "macro 必须给非空 steps 数组")
        end
        for i = 1, #decl.steps do
            local step = decl.steps[i]
            if type(step) ~= "table" or type(step.kind) ~= "string" then
                reject("action", id, "steps[" .. i .. "] 缺少 kind")
            end
        end
    else
        if type(decl.fn) ~= "function" then
            reject("action", id, "handler 必须给 fn（签名 (params) -> result）")
        end
    end

    if GameAgentRegistry.Actions[id] ~= nil then
        reject("action", id, "id 重复注册")
    end

    -- handler 在 Lua 内执行完才返回，桥无法保证它没绕过 UI，默认按 true 回；
    -- macro 的注入步骤由桥执行，桥能保证没绕过 UI，默认 false。
    -- Plan.Build 对 macro 恒回 bypassUi = false——这里必须与之一致，
    -- 否则 describe 会告诉 Agent「这条 macro 绕过了 UI」，与实际回执相反。
    local bypassUi
    if decl.bypassUi ~= nil then
        bypassUi = decl.bypassUi == true
    else
        bypassUi = kind == "handler"
    end

    GameAgentRegistry.Actions[id] = {
        id = id,
        title = decl.title,
        summary = decl.summary,
        params = decl.params,
        result = decl.result,
        risk = normalizeRisk("action", id, decl),
        availableIn = decl.availableIn,
        kind = kind,
        steps = decl.steps,
        fn = decl.fn,
        bypassUi = bypassUi,
        examples = decl.examples,
        builtin = false,
    }
end

--------------------------------------------------------------------------------
-- 注册：alias
--------------------------------------------------------------------------------

--- 注册别名。别名把易变的 nodeId 挡在 Pack 侧，Agent 只记 @名字。
-- @param alias string  必须以 @ 开头
-- @param nodeId string  <窗口名>#<节点路径>
-- @param title string|nil  一句话说明
function GameAgentRegistry.RegisterAlias(alias, nodeId, title)
    if type(alias) ~= "string" or string.sub(alias, 1, 1) ~= "@" or #alias < 2 then
        reject("alias", alias, "别名必须以 @ 开头且非空")
    end
    if type(nodeId) ~= "string" or nodeId == "" then
        reject("alias", alias, "nodeId 必须是非空字符串（形如 <窗口名>#<节点路径>）")
    end
    if string.find(nodeId, "#", 1, true) == nil then
        reject("alias", alias, "nodeId 缺少 # 分隔符: " .. nodeId)
    end
    if GameAgentRegistry.Aliases[alias] ~= nil then
        reject("alias", alias, "别名重复注册")
    end

    GameAgentRegistry.Aliases[alias] = {
        alias = alias,
        nodeId = nodeId,
        title = title,
    }
    GameAgentRegistry.AliasByNodeId[nodeId] = alias
end

--- 别名 → nodeId。未注册返回 nil。
function GameAgentRegistry.ResolveAlias(alias)
    if type(alias) ~= "string" then
        return nil
    end
    local entry = GameAgentRegistry.Aliases[alias]
    return entry ~= nil and entry.nodeId or nil
end

--- nodeId → 别名（observe 的 Control.alias 用）。未注册返回 nil。
function GameAgentRegistry.AliasOf(nodeId)
    if type(nodeId) ~= "string" then
        return nil
    end
    return GameAgentRegistry.AliasByNodeId[nodeId]
end

--------------------------------------------------------------------------------
-- 注册：summary / state / hints / policy / playbook / event
--------------------------------------------------------------------------------

--- 注册 gameplay 摘要提供者：fn() -> table|nil（契约 Snapshot.gameplay）。
function GameAgentRegistry.RegisterSummary(fn)
    if type(fn) ~= "function" then
        reject("summary", "summary", "必须给函数")
    end
    GameAgentRegistry.SummaryProvider = fn
end

--- 注册状态机提供者。两种写法：
--   RegisterStateProvider(fn)                    —— 单一全局提供者，fn() -> { state, machine }
--   RegisterStateProvider{ id, title, fn }       —— 具名状态，manifest 的 states 段可枚举
function GameAgentRegistry.RegisterStateProvider(decl)
    if type(decl) == "function" then
        GameAgentRegistry.StateProvider = decl
        return
    end

    if type(decl) ~= "table" then
        reject("state", "?", "声明必须是函数或表")
    end

    local id = decl.id
    checkId("state", id)
    checkTitle("state", id, decl)
    if type(decl.fn) ~= "function" then
        reject("state", id, "缺少 fn")
    end
    if GameAgentRegistry.States[id] ~= nil then
        reject("state", id, "id 重复注册")
    end

    GameAgentRegistry.States[id] = {
        id = id,
        title = decl.title,
        summary = decl.summary,
        fn = decl.fn,
    }
end

--- 注册 hints 提供者：fn() -> { { kind, text, target } }。
function GameAgentRegistry.RegisterHintsProvider(fn)
    if type(fn) ~= "function" then
        reject("hints", "hints", "必须给函数")
    end
    GameAgentRegistry.HintsProvider = fn
end

--- 注册玩法介绍提供者：fn(detail?) -> string | { title?, summary?, text, highlights?, steps?, note? } | nil。
-- 与 Summary / Hints / StateProvider 同级的可选单例 provider：Pack 只提供内容，
-- 桥与网关完全通用；未注册时由 GameAgent.Intro 基于 manifest 降级生成通用介绍。
function GameAgentRegistry.RegisterIntroProvider(fn)
    if type(fn) ~= "function" then
        reject("intro", "intro", "必须给函数")
    end
    GameAgentRegistry.IntroProvider = fn
end

--- 注册 Widget Map（控件地图）：fn(detail?) -> WidgetMapEntry[] | nil，或直接给条目数组。
-- 条目 `{ id, window?, title, kind?, target?, when? }` 以控件为中心描述界面与功能拓扑；
-- 也可由 IntroProvider 返回的 widgets 字段提供，两者等价，前者便于与玩法文本分开维护。
-- 未注册时由 GameAgent.Intro 基于 Registry 别名表降级派生，框架不写死任何游戏内容。
function GameAgentRegistry.RegisterWidgetMap(provider)
    local kind = type(provider)
    if kind ~= "function" and kind ~= "table" then
        reject("widgets", "widgets", "必须给函数或条目数组")
    end
    GameAgentRegistry.WidgetMapProvider = provider
end

--- 注册策略段（deny 列表、需确认的风险等级）。只能收紧，不能放宽桥侧硬闸。
function GameAgentRegistry.RegisterPolicy(decl)
    if type(decl) ~= "table" then
        reject("policy", "policy", "声明必须是表")
    end

    local function copyList(key)
        local src = decl[key]
        if src == nil then
            return
        end
        if type(src) ~= "table" then
            reject("policy", key, "必须是字符串数组")
        end
        local out = {}
        for i = 1, #src do
            if type(src[i]) ~= "string" then
                reject("policy", key, "第 " .. i .. " 项不是字符串")
            end
            out[i] = src[i]
        end
        GameAgentRegistry.Policy[key] = out
    end

    copyList("denyActions")
    copyList("denyRisk")
    copyList("denyNodes")
    copyList("requireConfirmRisk")
end

--- 注册剧本（一串建议步骤，供 manifest 的 playbooks 段枚举）。
function GameAgentRegistry.RegisterPlaybook(decl)
    if type(decl) ~= "table" then
        reject("playbook", "?", "声明必须是表")
    end

    local id = decl.id
    checkId("playbook", id)
    checkTitle("playbook", id, decl)

    if type(decl.steps) ~= "table" or #decl.steps == 0 then
        reject("playbook", id, "必须给非空 steps 数组")
    end
    if GameAgentRegistry.Playbooks[id] ~= nil then
        reject("playbook", id, "id 重复注册")
    end

    GameAgentRegistry.Playbooks[id] = {
        id = id,
        title = decl.title,
        summary = decl.summary,
        steps = decl.steps,
    }
end

--- 声明一个自定义事件类型（manifest 的 events 段用；实际写入仍走 PushEvent）。
function GameAgentRegistry.RegisterEventType(decl)
    if type(decl) ~= "table" then
        reject("event", "?", "声明必须是表")
    end

    local id = decl.id
    if type(id) ~= "string" or id == "" then
        reject("event", id, "id 必须是非空字符串")
    end
    -- 自定义事件必须走 gameplay. 前缀（契约 eventTypes.customPrefix）：
    -- 否则 Pack 就能伪造 window.opened / toast 这类桥内建事件。
    if string.sub(id, 1, 9) ~= "gameplay." then
        reject("event", id, "自定义事件类型必须以 gameplay. 开头")
    end
    if GameAgentRegistry.EventTypes[id] ~= nil then
        reject("event", id, "id 重复注册")
    end

    GameAgentRegistry.EventTypes[id] = {
        id = id,
        title = decl.title or id,
        summary = decl.summary,
        data = decl.data,
    }
end

--------------------------------------------------------------------------------
-- 目录查询
--------------------------------------------------------------------------------

--- 取某一类能力的 id 列表（顺序稳定）。
-- @param section string  all | queries | actions | playbooks | states | events | aliases
function GameAgentRegistry.Ids(section)
    local out = {}
    local function collect(tbl)
        local ids = {}
        for id in pairs(tbl) do
            ids[#ids + 1] = id
        end
        table.sort(ids)
        for i = 1, #ids do
            out[#out + 1] = ids[i]
        end
    end

    if section == "queries" then
        collect(GameAgentRegistry.Queries)
    elseif section == "actions" then
        collect(GameAgentRegistry.Actions)
    elseif section == "playbooks" then
        collect(GameAgentRegistry.Playbooks)
    elseif section == "states" then
        collect(GameAgentRegistry.States)
    elseif section == "events" then
        collect(GameAgentRegistry.EventTypes)
    elseif section == "aliases" then
        collect(GameAgentRegistry.Aliases)
    else
        collect(GameAgentRegistry.Queries)
        collect(GameAgentRegistry.Actions)
        collect(GameAgentRegistry.Playbooks)
        collect(GameAgentRegistry.States)
        collect(GameAgentRegistry.EventTypes)
        collect(GameAgentRegistry.Aliases)
    end

    return out
end

--- 取一项声明（describe 用）。kind 取 query / action / alias / playbook / state / event。
function GameAgentRegistry.Get(kind, id)
    if type(kind) ~= "string" or type(id) ~= "string" then
        return nil
    end

    if kind == "query" then
        return GameAgentRegistry.Queries[id]
    elseif kind == "action" then
        return GameAgentRegistry.Actions[id]
    elseif kind == "alias" then
        return GameAgentRegistry.Aliases[id]
    elseif kind == "playbook" then
        return GameAgentRegistry.Playbooks[id]
    elseif kind == "state" then
        return GameAgentRegistry.States[id]
    elseif kind == "event" then
        return GameAgentRegistry.EventTypes[id]
    end

    return nil
end

--- 清空全部注册（退出播放态 / 域重载）。
-- 内建 core.* 由桥侧重新注册，Pack 由 GameAgentMain 重新加载。
function GameAgentRegistry.Reset()
    GameAgentRegistry.Queries = {}
    GameAgentRegistry.Actions = {}
    GameAgentRegistry.Aliases = {}
    GameAgentRegistry.AliasByNodeId = {}
    GameAgentRegistry.Playbooks = {}
    GameAgentRegistry.States = {}
    GameAgentRegistry.EventTypes = {}
    GameAgentRegistry.SummaryProvider = nil
    GameAgentRegistry.StateProvider = nil
    GameAgentRegistry.HintsProvider = nil
    GameAgentRegistry.IntroProvider = nil
    GameAgentRegistry.WidgetMapProvider = nil
    GameAgentRegistry.Policy = {
        denyActions = {},
        denyRisk = {},
        denyNodes = {},
        requireConfirmRisk = {},
    }
    GameAgentRegistry.Errors = {}
    GameAgentRegistry.AllowGm = false
end

return GameAgentRegistry
