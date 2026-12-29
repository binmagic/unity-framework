--[[
 * [INPUT]: 依赖 Provider/WindowProvider、Provider/ControlProvider、Provider/NodeId、Provider/Digest、Provider/Json
 * [OUTPUT]: 对外提供 GameAgentSnapshot（screen / window / node / tree / diff 五视图组装、排序、裁剪、digest）
 * [POS]: game-mcp M2 provider 的快照组装。契约 Snapshot 模型落地（技术实现 §4.3）
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * rect 与遮挡不在这里算：桥侧 C# 按 instanceId 计算后回填（见 Provider/Tree.lua 头部说明）。
 * 本模块只出语义与结构，rect 字段留空由桥侧填。
--]]

local WindowProvider = require "Util.GameAgent.Provider.WindowProvider"
local ControlProvider = require "Util.GameAgent.Provider.ControlProvider"
local NodeId = require "Util.GameAgent.Provider.NodeId"
local Digest = require "Util.GameAgent.Provider.Digest"
local Json = require "Util.GameAgent.Provider.Json"
local Registry = require "Util.GameAgent.Registry"

local GameAgentSnapshot = {}

--- screen 视图控件上限（契约 Snapshot.controls；技术实现 §4.3）。
GameAgentSnapshot.SCREEN_CONTROL_LIMIT = 40

--- window 视图控件上限（window 视图要全量，但也要有硬上限兜底）。
GameAgentSnapshot.WINDOW_CONTROL_LIMIT = 400

--- tree 视图深度与节点上限。
GameAgentSnapshot.TREE_MAX_DEPTH = 12
GameAgentSnapshot.TREE_MAX_NODES = 400

--- node 视图父子链层数。
GameAgentSnapshot.NODE_CHAIN_DEPTH = 3

--------------------------------------------------------------------------------
-- Pack 提供的三段（flow / gameplay / hints）
--------------------------------------------------------------------------------

--- 取 flow。Pack 未注册状态机时 state / machine 为 nil——这是合法状态，不是错误。
-- 每次取快照都重新问一遍：状态机可能在两帧之间变过，缓存会让 digest 对 flow 变化失敏。
local function packFlow()
    local provider = Registry.StateProvider
    if provider == nil then
        return { state = nil, machine = nil }
    end

    local ok, result = pcall(provider)
    if not ok or type(result) ~= "table" then
        -- 提供者抛错不能拖垮整份快照：flow 留空，错误由 core.flow 查询暴露。
        return { state = nil, machine = nil }
    end

    return {
        state = result.state,
        machine = result.machine,
        sinceSeq = result.sinceSeq,
    }
end

--- 取 gameplay 摘要（契约 Snapshot.gameplay）。未注册返回 nil（字段缺失）。
local function packGameplay()
    local provider = Registry.SummaryProvider
    if provider == nil then
        return nil
    end

    local ok, result = pcall(provider)
    if not ok or type(result) ~= "table" then
        return nil
    end
    return result
end

--- 取 hints（契约 Snapshot.hints）。未注册返回空数组。
local function packHints()
    local provider = Registry.HintsProvider
    if provider == nil then
        return Json.Array({})
    end

    local ok, result = pcall(provider)
    if not ok or type(result) ~= "table" then
        return Json.Array({})
    end

    local out = {}
    for i = 1, #result do
        local h = result[i]
        if type(h) == "table" and type(h.text) == "string" and h.text ~= "" then
            out[#out + 1] = {
                kind = h.kind or "notice",
                text = h.text,
                target = h.target,
            }
        end
    end
    return Json.Array(out)
end

--------------------------------------------------------------------------------
-- 窗口描述
--------------------------------------------------------------------------------

--- 组装契约 Window 模型。
local function describeWindow(entry, index)
    local window = entry.window
    local modal = false
    local closable = true

    -- modal：本工程没有显式模态标记，按「是否压在栈顶且同层无更高窗口」推断不可靠，
    -- 因此只认层名（Dialog / Guide / TopMost 视为模态），其余交由桥侧射线遮挡判定。
    local layer = entry.layer or ""
    if string.find(layer, "Dialog", 1, true) ~= nil
        or string.find(layer, "Guide", 1, true) ~= nil
        or string.find(layer, "TopMost", 1, true) ~= nil then
        modal = true
    end

    -- closable：View 是否有 CloseSelf（UIBaseView 提供）
    local view = window and window.View or nil
    if view ~= nil then
        local ok, closeSelf = pcall(function() return view.CloseSelf end)
        if not ok or closeSelf == nil then
            closable = false
        end
    else
        closable = false
    end

    return {
        id = entry.name,
        title = nil,
        layer = entry.layer,
        modal = modal,
        focus = (index == 1),
        closable = closable,
        -- 以下为桥侧用的扩展字段（契约只增不改）
        state = entry.stateName,
        sortingOrder = entry.sortingOrder,
        rootInstanceId = entry.rootInstanceId,
        transitioning = entry.transitioning == true,
        inOtherStack = entry.inOtherStack == true,
    }
end

--------------------------------------------------------------------------------
-- 控件排序
--------------------------------------------------------------------------------

--- 排序键：层级 sortingOrder 降序 → 窗口栈序 → 视觉从上到下 → 从左到右。
-- rect 由桥侧填，Lua 侧排序时 rect 尚未就绪，因此先按「窗口序 + 节点深度 + 节点名」给稳定序，
-- 桥侧拿到 rect 后再做最终几何排序（见 GameAgentObserve）。
local function sortControls(controls, windowOrder)
    table.sort(controls, function(a, b)
        local wa = windowOrder[a.window] or 9999
        local wb = windowOrder[b.window] or 9999
        if wa ~= wb then
            return wa < wb
        end
        if a.depth ~= b.depth then
            return (a.depth or 0) < (b.depth or 0)
        end
        return tostring(a.id) < tostring(b.id)
    end)
end

--------------------------------------------------------------------------------
-- flags
--------------------------------------------------------------------------------

--- 由窗口状态推出 flags。
local function computeFlags(windowEntries, extra)
    local flags = {
        busy = false,
        inTransition = false,
        needsLogin = false,
        offline = false,
        paused = false,
    }

    for i = 1, #windowEntries do
        local e = windowEntries[i]
        if e.transitioning then
            flags.busy = true
            flags.inTransition = true
        end
        if e.stateName == "Loading" then
            flags.busy = true
        end
    end

    if type(extra) == "table" then
        for k, v in pairs(extra) do
            flags[k] = v
        end
    end

    return flags
end

--------------------------------------------------------------------------------
-- 控件裁剪与输出
--------------------------------------------------------------------------------

--- 把内部控件条目转成契约 Control（去掉桥侧专用字段的输出副本，保留 instanceId 供桥侧用）。
local function toContractControl(c)
    local out = {
        id = c.id,
        kind = c.kind,
        state = {
            visible = c.state.visible == true,
            enabled = c.state.enabled == true,
            selected = c.state.selected == true,
            checked = c.state.checked == true,
            editable = c.state.editable == true,
            focus = c.state.focus == true,
        },
        actions = Json.Array(c.actions or {}),
        window = c.window,
        layer = c.layer,
    }

    if c.label ~= nil then
        out.label = c.label
    end
    -- alias 由 Pack 的别名表反查（契约 Control.alias）。nodeId 会随预制体改版变化，
    -- Agent 记 @名字 比记 nodeId 稳。
    local alias = Registry.AliasOf(c.id)
    if alias ~= nil then
        out.alias = alias
    end
    if c.value ~= nil then
        out.value = c.value
    end
    if c.tags ~= nil and #c.tags > 0 then
        out.tags = Json.Array(c.tags)
    end
    if c.hint ~= nil then
        out.hint = c.hint
    end
    if c.cell ~= nil then
        out.cell = c.cell
    end

    -- 桥侧专用（契约外，桥侧消费后不回传给 Agent）
    out._instanceId = c.instanceId
    out._source = c.source
    out._className = c.className
    out._nodeName = c.nodeName
    out._depth = c.depth
    out._activeInHierarchy = c.activeInHierarchy

    return out
end

--- 裁剪并生成 truncated。
local function clipControls(controls, limit)
    local total = #controls
    if total <= limit then
        return controls, nil
    end

    local shown = {}
    for i = 1, limit do
        shown[i] = controls[i]
    end

    return shown, {
        more = "用 observe(window=<窗口名>) 或 observe(node=<nodeId>) 看全量",
        shown = limit,
        total = total,
    }
end

--------------------------------------------------------------------------------
-- digest
--------------------------------------------------------------------------------

--- 由当前状态算 digest。
local function computeDigest(flow, windows, controls, flags)
    local windowInput = {}
    for i = 1, #windows do
        local w = windows[i]
        windowInput[i] = {
            id = w.id,
            state = w.state,
            layer = w.layer,
            modal = w.modal,
            focus = w.focus,
        }
    end

    local controlInput = {}
    for i = 1, #controls do
        local c = controls[i]
        controlInput[i] = {
            id = c.id,
            visible = c.state.visible,
            enabled = c.state.enabled,
            selected = c.state.selected,
            checked = c.state.checked,
            editable = c.state.editable,
            focus = c.state.focus,
            value = c.value,
        }
    end

    return Digest.Of({
        flow = flow,
        windows = windowInput,
        controls = controlInput,
        flags = flags,
    })
end

GameAgentSnapshot.ComputeDigest = computeDigest

--------------------------------------------------------------------------------
-- 公共骨架
--------------------------------------------------------------------------------

--- 采集一次全量状态（供五个视图共用）。
-- @return table  { windowEntries, windows, allControls, supplemental, unknownClasses, flags, stats }
local function collectBase(opts)
    local options = opts or {}
    local windowEntries = WindowProvider.Collect()

    local windows = {}
    local windowOrder = {}
    for i = 1, #windowEntries do
        windows[i] = describeWindow(windowEntries[i], i)
        windowOrder[windowEntries[i].name] = i
    end

    local collected = ControlProvider.CollectAll(windowEntries, {
        includeLabels = options.includeLabels == true,
    })

    local allControls = {}
    for i = 1, #collected.controls do
        allControls[#allControls + 1] = collected.controls[i]
    end
    for i = 1, #collected.supplemental do
        allControls[#allControls + 1] = collected.supplemental[i]
    end

    sortControls(allControls, windowOrder)

    local flags = computeFlags(windowEntries, options.extraFlags)

    return {
        windowEntries = windowEntries,
        windows = windows,
        windowOrder = windowOrder,
        allControls = allControls,
        supplemental = collected.supplemental,
        unknownClasses = collected.unknownClasses,
        flags = flags,
        stats = collected.stats,
    }
end

--------------------------------------------------------------------------------
-- 视图：screen
--------------------------------------------------------------------------------

--- screen 视图：flow + windows + 可操作控件（上限 40）+ hints + flags。
-- 「可操作」= visible 且 enabled；遮挡由桥侧射线判定后二次过滤。
function GameAgentSnapshot.Screen(opts)
    local base = collectBase(opts)

    local actionable = {}
    for i = 1, #base.allControls do
        local c = base.allControls[i]
        if c.state.visible and c.state.enabled and c.kind ~= "label" then
            actionable[#actionable + 1] = c
        end
    end

    local clipped, truncated = clipControls(actionable, GameAgentSnapshot.SCREEN_CONTROL_LIMIT)

    local controls = {}
    for i = 1, #clipped do
        controls[i] = toContractControl(clipped[i])
    end

    local flow = packFlow()

    return {
        schema = "gap/1",
        flow = flow,
        windows = Json.Array(base.windows),
        controls = Json.Array(controls),
        hints = packHints(),
        gameplay = packGameplay(),
        flags = base.flags,
        truncated = truncated or Json.Null(),
        digest = computeDigest(flow, base.windows, base.allControls, base.flags),
        -- 桥侧专用
        _supplementalCount = #base.supplemental,
        _unknownClasses = Json.Array(base.unknownClasses),
        _stats = base.stats,
        _totalControls = #base.allControls,
        _actionableControls = #actionable,
    }
end

--------------------------------------------------------------------------------
-- 视图：window
--------------------------------------------------------------------------------

--- window 视图：指定窗口全量控件（含 label、禁用项 + 禁用原因、value）。
function GameAgentSnapshot.Window(windowName, opts)
    local base = collectBase(opts)

    local target = nil
    for i = 1, #base.windowEntries do
        if base.windowEntries[i].name == windowName then
            target = base.windowEntries[i]
            break
        end
    end

    if target == nil then
        return nil, "window-not-found"
    end

    local inWindow = {}
    for i = 1, #base.allControls do
        local c = base.allControls[i]
        if c.window == windowName then
            -- 禁用原因进 hint
            if not c.state.enabled and c.hint == nil then
                if not c.state.visible then
                    c.hint = "不可见（节点或祖先未激活）"
                else
                    c.hint = "已置灰（interactable=false）"
                end
            end
            inWindow[#inWindow + 1] = c
        end
    end

    local clipped, truncated = clipControls(inWindow, GameAgentSnapshot.WINDOW_CONTROL_LIMIT)

    local controls = {}
    for i = 1, #clipped do
        controls[i] = toContractControl(clipped[i])
    end

    local flow = packFlow()

    return {
        schema = "gap/1",
        flow = flow,
        windows = Json.Array(base.windows),
        controls = Json.Array(controls),
        hints = packHints(),
        gameplay = packGameplay(),
        flags = base.flags,
        truncated = truncated or Json.Null(),
        digest = computeDigest(flow, base.windows, base.allControls, base.flags),
        _window = windowName,
        _windowReady = target.ready,
        _windowState = target.stateName,
        _windowLayer = target.layer,
        _supplementalCount = #base.supplemental,
        _unknownClasses = Json.Array(base.unknownClasses),
        _stats = base.stats,
        _totalControls = #base.allControls,
    }, nil
end

--------------------------------------------------------------------------------
-- 视图：node
--------------------------------------------------------------------------------

--- node 视图：单控件全字段 + 所属窗口 + 父子链（最多 3 层）。
function GameAgentSnapshot.Node(nodeId, opts)
    local base = collectBase({ includeLabels = true })

    local target = nil
    for i = 1, #base.allControls do
        if base.allControls[i].id == nodeId then
            target = base.allControls[i]
            break
        end
    end

    if target == nil then
        return nil, "node-not-found"
    end

    local control = toContractControl(target)

    -- 父子链：从控件节点向上最多 3 层（用树节点信息）
    local chain = {}
    local windowEntry = nil
    for i = 1, #base.windowEntries do
        if base.windowEntries[i].name == target.window then
            windowEntry = base.windowEntries[i]
            break
        end
    end

    if windowEntry ~= nil and windowEntry.ready then
        local Tree = require "Util.GameAgent.Provider.Tree"
        local tree = Tree.Walk(windowEntry.rootTransform)
        -- 控件条目的 instanceId 是 gameObject 的 id，优先按 gameObject 索引找节点
        local node = tree.byGoId ~= nil and tree.byGoId[target.instanceId] or nil
        if node == nil then
            node = tree.byId[target.instanceId]
        end
        local cursor = node
        local depth = 0
        while cursor ~= nil and depth < GameAgentSnapshot.NODE_CHAIN_DEPTH do
            chain[#chain + 1] = {
                name = cursor.name,
                instanceId = cursor.goInstanceId or cursor.instanceId,
                activeInHierarchy = cursor.activeInHierarchy == true,
                isControl = cursor == node,
            }
            cursor = cursor.parent
            depth = depth + 1
        end
    end

    local flow = packFlow()

    return {
        schema = "gap/1",
        flow = flow,
        windows = Json.Array(base.windows),
        controls = Json.Array({ control }),
        hints = packHints(),
        flags = base.flags,
        truncated = Json.Null(),
        digest = computeDigest(flow, base.windows, base.allControls, base.flags),
        _nodeId = nodeId,
        _chain = Json.Array(chain),
        _window = target.window,
        _stats = base.stats,
    }, nil
end

--------------------------------------------------------------------------------
-- 视图：tree
--------------------------------------------------------------------------------

--- tree 视图：窗口原始 UGUI 层级（深度与节点数上限裁剪）。
function GameAgentSnapshot.Tree(windowName, opts)
    local Tree = require "Util.GameAgent.Provider.Tree"

    local windowEntry = WindowProvider.Find(windowName)
    if windowEntry == nil then
        return nil, "window-not-found"
    end
    if not windowEntry.ready then
        return nil, "window-not-ready"
    end

    local tree = Tree.Walk(windowEntry.rootTransform)

    local nodeCount = 0
    local truncated = false

    local function serialize(node, depth)
        if node == nil then
            return nil
        end
        if nodeCount >= GameAgentSnapshot.TREE_MAX_NODES then
            truncated = true
            return nil
        end
        if depth > GameAgentSnapshot.TREE_MAX_DEPTH then
            truncated = true
            return nil
        end

        nodeCount = nodeCount + 1

        local item = {
            name = node.name,
            instanceId = node.goInstanceId or node.instanceId,
            active = node.activeInHierarchy == true,
            depth = depth,
        }

        local nativeKinds = Json.Array({})
        if node.probe ~= nil then
            for k in pairs(node.probe.kinds) do
                nativeKinds[#nativeKinds + 1] = k
            end
            table.sort(nativeKinds)
        end
        if #nativeKinds > 0 then
            item.native = nativeKinds
        end
        if node.probe ~= nil and node.probe.pointerClick then
            item.pointerClick = true
        end
        if node.probe ~= nil and node.probe.hasText then
            item.text = ControlProvider.MakeLabel(node.probe.text)
        end

        if #node.children > 0 then
            local children = {}
            for i = 1, #node.children do
                local c = serialize(node.children[i], depth + 1)
                if c ~= nil then
                    children[#children + 1] = c
                end
            end
            if #children > 0 then
                item.children = Json.Array(children)
            end
        end

        return item
    end

    local root = serialize(tree.root, 0)

    return {
        schema = "gap/1",
        window = windowName,
        layer = windowEntry.layer,
        state = windowEntry.stateName,
        root = root,
        nodeCount = nodeCount,
        truncated = truncated and {
            more = "tree 视图有深度/节点上限；用 observe(window=<名>) 看控件语义",
            shown = nodeCount,
            total = tree.count,
        } or Json.Null(),
    }, nil
end

--------------------------------------------------------------------------------
-- 视图：diff
--------------------------------------------------------------------------------

--- diff 视图：与上一份快照比较。
-- M2 阶段桥侧还没有事件环，diff 只能与「上一次 observe 的快照」比；
-- sinceSeq 的严格语义在 M4 事件环落地后补齐（技术实现 §4.5）。
function GameAgentSnapshot.Diff(previous, opts)
    local base = collectBase(opts)

    local flow = packFlow()
    local current = {
        flow = flow,
        windows = Json.Array(base.windows),
        controls = base.allControls,
        flags = base.flags,
        digest = computeDigest(flow, base.windows, base.allControls, base.flags),
    }

    if type(previous) ~= "table" then
        return {
            schema = "gap/1",
            flow = current.flow,
            windows = Json.Array(base.windows),
            controls = Json.Array({}),
            hints = packHints(),
            flags = base.flags,
            truncated = Json.Null(),
            digest = current.digest,
            _diff = {
                baseline = false,
                added = Json.Array({}),
                removed = Json.Array({}),
                changed = Json.Array({}),
                windowsAdded = Json.Array({}),
                windowsRemoved = Json.Array({}),
                flagsChanged = Json.Array({}),
            },
        }, nil
    end

    local prevControls = {}
    if type(previous.controls) == "table" then
        for i = 1, #previous.controls do
            local c = previous.controls[i]
            prevControls[c.id] = c
        end
    end

    local added, removed, changed = {}, {}, {}

    for i = 1, #base.allControls do
        local c = base.allControls[i]
        local p = prevControls[c.id]
        if p == nil then
            added[#added + 1] = c.id
        else
            local nowKey = Digest.ValueDigest({
                c.state.visible, c.state.enabled, c.state.selected,
                c.state.checked, c.state.editable, c.state.focus, c.value,
            }, 0)
            local prevKey = Digest.ValueDigest({
                p.state and p.state.visible, p.state and p.state.enabled,
                p.state and p.state.selected, p.state and p.state.checked,
                p.state and p.state.editable, p.state and p.state.focus, p.value,
            }, 0)
            if nowKey ~= prevKey then
                changed[#changed + 1] = c.id
            end
        end
    end

    local currentIds = {}
    for i = 1, #base.allControls do
        currentIds[base.allControls[i].id] = true
    end
    for id in pairs(prevControls) do
        if not currentIds[id] then
            removed[#removed + 1] = id
        end
    end
    table.sort(removed)

    local prevWindows = {}
    if type(previous.windows) == "table" then
        for i = 1, #previous.windows do
            prevWindows[previous.windows[i].id] = previous.windows[i]
        end
    end
    local windowsAdded, windowsRemoved = {}, {}
    local currentWindowIds = {}
    for i = 1, #base.windows do
        local w = base.windows[i]
        currentWindowIds[w.id] = true
        if prevWindows[w.id] == nil then
            windowsAdded[#windowsAdded + 1] = w.id
        end
    end
    for id in pairs(prevWindows) do
        if not currentWindowIds[id] then
            windowsRemoved[#windowsRemoved + 1] = id
        end
    end
    table.sort(windowsRemoved)

    local flagsChanged = {}
    if type(previous.flags) == "table" then
        for k, v in pairs(base.flags) do
            if previous.flags[k] ~= v then
                flagsChanged[#flagsChanged + 1] = k
            end
        end
        table.sort(flagsChanged)
    end

    return {
        schema = "gap/1",
        flow = current.flow,
        windows = Json.Array(base.windows),
        controls = Json.Array({}),
        hints = packHints(),
        flags = base.flags,
        truncated = Json.Null(),
        digest = current.digest,
        _diff = {
            baseline = true,
            added = Json.Array(added),
            removed = Json.Array(removed),
            changed = Json.Array(changed),
            windowsAdded = Json.Array(windowsAdded),
            windowsRemoved = Json.Array(windowsRemoved),
            flagsChanged = Json.Array(flagsChanged),
            digestBefore = previous.digest,
            digestAfter = current.digest,
        },
    }, nil
end

--------------------------------------------------------------------------------
-- 入口
--------------------------------------------------------------------------------

--- 按 view 分发。
-- @param view string  screen | window | node | tree | diff
-- @param args table  { window, node, sinceSeq, detail, previous }
-- @return table|nil snapshot, string|nil reason
function GameAgentSnapshot.Observe(view, args)
    local a = args or {}
    local v = view or "screen"

    if v == "screen" then
        return GameAgentSnapshot.Screen({ includeLabels = a.detail == true }), nil
    end

    if v == "window" then
        if a.window == nil then
            return nil, "window-required"
        end
        return GameAgentSnapshot.Window(a.window, { includeLabels = true })
    end

    if v == "node" then
        if a.node == nil then
            return nil, "node-required"
        end
        return GameAgentSnapshot.Node(a.node, {})
    end

    if v == "tree" then
        if a.window == nil then
            return nil, "window-required"
        end
        return GameAgentSnapshot.Tree(a.window, {})
    end

    if v == "diff" then
        return GameAgentSnapshot.Diff(a.previous, {})
    end

    return nil, "unknown-view"
end

return GameAgentSnapshot
