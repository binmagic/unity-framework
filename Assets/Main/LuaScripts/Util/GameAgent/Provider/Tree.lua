--[[
 * [INPUT]: 依赖 Unity Transform/GameObject、UnityEngine.UI（Button/Toggle/Slider/InputField/ScrollRect/Dropdown/Text）、
 *          TMPro（TMP_Text/TMP_InputField/TMP_Dropdown）、UnityEngine.EventSystems.IPointerClickHandler
 * [OUTPUT]: 对外提供 GameAgentTree（单次遍历窗口 UGUI 层级，产出节点表、原生交互组件探测、文本探测、父子索引、label 查找）
 * [POS]: game-mcp M2 provider 的结构真源。一次遍历同时服务：UGUI 补扫、label 查找、tree 视图
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 为什么放在 Lua 而不是 C#：nodeId 路径算法（Provider/NodeId.lua）只有一份实现，
 * 补扫命中的节点必须与 Lua 组件表命中的节点用同一套路径规则，否则同一控件会出现两种 id。
 *
 * 为什么不算 rect：Common/Tools/UnityEngine/Vector3.lua:699 把 CS.UnityEngine.Vector3 覆盖成纯 Lua 表，
 * Lua 侧 typeof(CS.UnityEngine.Vector3) 会失败，GetWorldCorners 的 Vector3[] 也无法构造。
 * 归一化 rect、射线命中与遮挡判定一律由桥侧 C# 按 instanceId 取对象计算。
--]]

local GameAgentTree = {}

local MAX_DEPTH = 64
local MAX_NODES = 4096

--------------------------------------------------------------------------------
-- 基础工具
--------------------------------------------------------------------------------

local function isNull(obj)
    if obj == nil then
        return true
    end
    if type(obj) == "userdata" and obj.IsNull ~= nil then
        local ok, res = pcall(function() return obj:IsNull() end)
        if ok then
            return res == true
        end
    end
    return false
end

local function tryCall(fn, ...)
    local ok, res = pcall(fn, ...)
    if ok then
        return res
    end
    return nil
end

--- typeof 的安全包装：类型在当前 XLua 环境不可用时返回 nil，不抛错。
-- CS 表按「整名索引」（CS["UnityEngine.UI.Button"]）在部分 XLua 版本上取不到类型，
-- 所以先按点分路径逐级取字段，再退回整名索引；typeof 不可用时直接把类型对象给 GetComponent。
local function typeOf(path)
    local function resolveBySegments()
        local obj = CS
        for seg in string.gmatch(path, "[^%.]+") do
            obj = obj[seg]
            if obj == nil then
                return nil
            end
        end
        return obj
    end

    local ok, t = pcall(resolveBySegments)
    if not ok or t == nil then
        local okWhole, whole = pcall(function() return CS[path] end)
        if not okWhole then
            return nil
        end
        t = whole
    end

    if t == nil then
        return nil
    end

    if typeof ~= nil then
        local okType, tt = pcall(function() return typeof(t) end)
        if okType and tt ~= nil then
            return tt
        end
    end

    return t
end

GameAgentTree.IsNull = isNull

--------------------------------------------------------------------------------
-- 原生类型表（懒初始化，避免模块加载期就要求 XLua 环境就绪）
--------------------------------------------------------------------------------

local nativeTypes = nil

local function ensureTypes()
    if nativeTypes ~= nil then
        return nativeTypes
    end

    nativeTypes = {
        button = typeOf("UnityEngine.UI.Button"),
        toggle = typeOf("UnityEngine.UI.Toggle"),
        slider = typeOf("UnityEngine.UI.Slider"),
        input = typeOf("UnityEngine.UI.InputField"),
        scroll = typeOf("UnityEngine.UI.ScrollRect"),
        dropdown = typeOf("UnityEngine.UI.Dropdown"),
        text = typeOf("UnityEngine.UI.Text"),
        tmpText = typeOf("TMPro.TMP_Text"),
        tmpInput = typeOf("TMPro.TMP_InputField"),
        tmpDropdown = typeOf("TMPro.TMP_Dropdown"),
        pointerClick = typeOf("UnityEngine.EventSystems.IPointerClickHandler"),
    }

    return nativeTypes
end

GameAgentTree.EnsureTypes = ensureTypes

--------------------------------------------------------------------------------
-- 节点探测
--------------------------------------------------------------------------------

--- 取 gameObject 上的指定类型组件（无则 nil）。
local function getComponent(go, t)
    if t == nil or isNull(go) then
        return nil
    end
    return tryCall(function() return go:GetComponent(t) end)
end

--- 探测节点上的原生交互组件与文本组件。
-- @return table  { kinds = { button|toggle|... }, pointerClick = bool, text = string|nil, hasText = bool }
local function probeNode(go, types)
    local info = { kinds = {}, pointerClick = false, text = nil, hasText = false }

    if isNull(go) then
        return info
    end

    -- 交互组件：按语义优先级探测，全部记录（一个节点可能同时是 Button 和 IPointerClickHandler）
    local probes = {
        { "button", types.button },
        { "toggle", types.toggle },
        { "slider", types.slider },
        { "input", types.input },
        { "tmpInput", types.tmpInput },
        { "dropdown", types.dropdown },
        { "tmpDropdown", types.tmpDropdown },
        { "scroll", types.scroll },
    }

    for i = 1, #probes do
        local kind = probes[i][1]
        local t = probes[i][2]
        local cmp = getComponent(go, t)
        if not isNull(cmp) then
            info.kinds[kind] = cmp
        end
    end

    if types.pointerClick ~= nil then
        local handlers = tryCall(function() return go:GetComponents(types.pointerClick) end)
        if handlers ~= nil then
            local len = tryCall(function() return handlers.Length end)
            if type(len) == "number" and len > 0 then
                info.pointerClick = true
            end
        end
    end

    -- 文本：TMP 优先（工程主力），退回 UGUI Text
    local tmp = getComponent(go, types.tmpText)
    if not isNull(tmp) then
        local text = tryCall(function() return tmp.text end)
        if type(text) == "string" then
            info.text = text
            info.hasText = true
        end
    else
        local uguiText = getComponent(go, types.text)
        if not isNull(uguiText) then
            local text = tryCall(function() return uguiText.text end)
            if type(text) == "string" then
                info.text = text
                info.hasText = true
            end
        end
    end

    return info
end

GameAgentTree.ProbeNode = probeNode

--------------------------------------------------------------------------------
-- 层级遍历
--------------------------------------------------------------------------------

--- 遍历窗口根下的整棵 UGUI 树（含未激活节点）。
-- @param rootTransform Transform
-- @return table tree  { root = node, byId = { [transformInstanceId] = node },
--                       byGoId = { [gameObjectInstanceId] = node }, count = number, truncated = bool }
--   node = { transform, gameObject, instanceId, goInstanceId, name, depth, parent, children = {node},
--            activeSelf, activeInHierarchy, probe }
--   注意：UI 框架的组件表以 gameObject:GetInstanceID() 为键，而 transform 与 gameObject 的 InstanceID 不同，
--   所以必须同时给两份索引，否则组件表永远匹配不到树节点。
function GameAgentTree.Walk(rootTransform)
    local tree = { root = nil, byId = {}, byGoId = {}, count = 0, truncated = false }

    if isNull(rootTransform) then
        return tree
    end

    local types = ensureTypes()

    local function visit(transform, parentNode, depth)
        if tree.count >= MAX_NODES then
            tree.truncated = true
            return nil
        end
        if depth > MAX_DEPTH then
            tree.truncated = true
            return nil
        end

        local go = tryCall(function() return transform.gameObject end)
        local instanceId = tryCall(function() return transform:GetInstanceID() end)
        local goInstanceId = tryCall(function() return go:GetInstanceID() end)
        local name = tryCall(function() return transform.name end)

        local node = {
            transform = transform,
            gameObject = go,
            instanceId = instanceId,
            goInstanceId = goInstanceId,
            name = type(name) == "string" and name or "?",
            depth = depth,
            parent = parentNode,
            children = {},
            activeSelf = tryCall(function() return go.activeSelf end) == true,
            activeInHierarchy = tryCall(function() return go.activeInHierarchy end) == true,
            probe = probeNode(go, types),
        }

        tree.count = tree.count + 1
        if type(instanceId) == "number" then
            tree.byId[instanceId] = node
        end
        if type(goInstanceId) == "number" then
            tree.byGoId[goInstanceId] = node
        end

        local childCount = tryCall(function() return transform.childCount end)
        if type(childCount) == "number" then
            for i = 0, childCount - 1 do
                local child = tryCall(function() return transform:GetChild(i) end)
                if not isNull(child) then
                    local childNode = visit(child, node, depth + 1)
                    if childNode ~= nil then
                        table.insert(node.children, childNode)
                    end
                end
            end
        end

        return node
    end

    tree.root = visit(rootTransform, nil, 0)
    return tree
end

--------------------------------------------------------------------------------
-- label 查找
--------------------------------------------------------------------------------

--- 在 node 子树里找第一个带文本的节点（深度优先，最多 maxDepth 层）。
-- 遇到本身也是交互控件的子节点就停，避免把嵌套按钮的文字当成外层按钮的 label。
-- @return string|nil text, number|nil instanceId
function GameAgentTree.FindLabel(node, maxDepth)
    if node == nil then
        return nil, nil
    end

    local limit = maxDepth or 3

    if node.probe ~= nil and node.probe.hasText then
        local text = node.probe.text
        if type(text) == "string" and text ~= "" then
            return text, node.instanceId
        end
    end

    if node.depth ~= nil and limit <= 0 then
        return nil, nil
    end

    for i = 1, #node.children do
        local child = node.children[i]
        -- 子节点自身是交互控件时不算外层 label
        local childIsControl = false
        if child.probe ~= nil then
            for _ in pairs(child.probe.kinds) do
                childIsControl = true
                break
            end
            if child.probe.pointerClick then
                childIsControl = true
            end
        end

        if not childIsControl then
            local text, id = GameAgentTree.FindLabel(child, limit - 1)
            if text ~= nil then
                return text, id
            end
        end
    end

    return nil, nil
end

return GameAgentTree
