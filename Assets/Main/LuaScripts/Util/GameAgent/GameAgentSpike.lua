--[[
 * [INPUT]: 依赖 rapidjson、UIManager 单例、窗口 View 的组件表（view.components）与 Unity Transform
 * [OUTPUT]: 对外提供 GameAgentSpike 临时探针模块：Echo/NoReturn/TwoReturns/NumberReturn/BoolReturn/RaiseError/UnicodeEcho/RequireCheck/IsWindowOpen/DumpWindow/Info
 * [POS]: game-mcp 实施计划 M0 探针专用临时模块，验证 C#→Lua 调用语义（S2）、require 懒加载（S3）与组件 transform 回溯 nodeId 路径（S4）；M2 的 GameAgentMain 落地后删除
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
--]]

local rapidjson = require "rapidjson"

local GameAgentSpike = {}

--------------------------------------------------------------------------------
-- S2：Call<T> 语义探针
--------------------------------------------------------------------------------

function GameAgentSpike.Echo(s)
    return s
end

function GameAgentSpike.UnicodeEcho()
    return "中文·测试✓"
end

function GameAgentSpike.NoReturn(s)
    local _ = s
end

function GameAgentSpike.TwoReturns()
    return "first", "second"
end

function GameAgentSpike.NumberReturn()
    return 42
end

function GameAgentSpike.BoolReturn()
    return true
end

function GameAgentSpike.RaiseError()
    error("spike: lua error on purpose")
end

--------------------------------------------------------------------------------
-- S3：require 懒加载探针
--------------------------------------------------------------------------------

function GameAgentSpike.RequireCheck()
    local moduleName = "Util.GameAgent.GameAgentSpike"
    local a = require(moduleName)
    local b = require(moduleName)
    local ok, err = pcall(function() return require("Util.GameAgent.NotExistModule") end)
    return rapidjson.encode({
        sameTable = rawequal(a, b),
        loadedKey = package.loaded[moduleName] ~= nil,
        missingRequireOk = ok,
        missingRequireError = tostring(err),
    })
end

--------------------------------------------------------------------------------
-- 通用信息
--------------------------------------------------------------------------------

function GameAgentSpike.Info()
    return rapidjson.encode({
        luaVersion = tostring(_VERSION),
        hasUIManager = UIManager ~= nil,
        hasUIWindowNames = UIWindowNames ~= nil,
        hasDataCenter = DataCenter ~= nil,
    })
end

-- WindowState 枚举（UIManager.lua:32）：Create=0 Loading=1 Open=2 Close=3 Destroying=4
local WINDOW_STATE_OPEN = 2
local WINDOW_STATE_NAMES = { [0] = "Create", [1] = "Loading", [2] = "Open", [3] = "Close", [4] = "Destroying" }

function GameAgentSpike.IsWindowOpen(windowName)
    if UIManager == nil then
        return false
    end
    local uiMgr = UIManager:GetInstance()
    if uiMgr == nil then
        return false
    end
    local window = uiMgr:GetWindow(windowName)
    if window == nil or window.View == nil then
        return false
    end
    -- 必须已经 Open 且 View 已绑定 transform，否则组件表/节点都还没就绪
    if window.State ~= WINDOW_STATE_OPEN then
        return false
    end
    local view = window.View
    if view.transform == nil or view.gameObject == nil then
        return false
    end
    return true
end

--------------------------------------------------------------------------------
-- S4：组件 transform 回溯 nodeId 路径
--------------------------------------------------------------------------------

-- 统一比较方式：优先 InstanceID，失败退回 rawequal
local function sameTransform(a, b)
    if a == nil or b == nil then
        return false, "nil"
    end
    local okA, idA = pcall(function() return a:GetInstanceID() end)
    if okA then
        local okB, idB = pcall(function() return b:GetInstanceID() end)
        if okB then
            return idA == idB, "instanceId"
        end
    end
    return rawequal(a, b), "rawequal"
end

-- 从组件 transform 回溯到窗口根，拼出不含根名的路径
local function backtrackPath(transform, rootTransform)
    if transform == nil or rootTransform == nil then
        return nil, false, "nil-transform"
    end
    local names = {}
    local t = transform
    local depth = 0
    while t ~= nil do
        local same, method = sameTransform(t, rootTransform)
        if same then
            return table.concat(names, "/"), true, method
        end
        table.insert(names, 1, t.name)
        t = t.parent
        depth = depth + 1
        if depth > 64 then
            return nil, false, "too-deep"
        end
    end
    return nil, false, "not-descendant"
end

-- 统计同名兄弟数量（>1 说明 nodeId 需要 [n] 消歧）
local function countSameNameSiblings(t)
    local parent = t.parent
    if parent == nil then
        return 0
    end
    local n = 0
    local count = parent.childCount
    for i = 0, count - 1 do
        local child = parent:GetChild(i)
        if child ~= nil and child.name == t.name then
            n = n + 1
        end
    end
    return n
end

function GameAgentSpike.DumpWindow(windowName)
    local result = {
        windowName = tostring(windowName),
        found = false,
        ready = false,
        componentCount = 0,
        notDescendant = 0,
        findMismatch = 0,
        duplicateSiblingNames = 0,
        components = {},
    }

    if UIManager == nil then
        return rapidjson.encode(result)
    end
    local uiMgr = UIManager:GetInstance()
    if uiMgr == nil then
        return rapidjson.encode(result)
    end
    local window = uiMgr:GetWindow(windowName)
    if window == nil or window.View == nil then
        return rapidjson.encode(result)
    end

    result.found = true
    result.state = tostring(window.State)
    result.stateName = tostring(WINDOW_STATE_NAMES[window.State] or "Unknown")
    result.windowNameField = tostring(window.Name)

    local okLayer, layerName = pcall(function() return window.Layer:GetName() end)
    result.layer = okLayer and tostring(layerName) or "<error>"

    local view = window.View
    local rootTransform = view.transform
    if rootTransform == nil or view.gameObject == nil then
        -- 窗口还没创建完（View 未绑定节点），交给调用方继续等
        return rapidjson.encode(result)
    end

    result.ready = true
    result.rootName = tostring(view.gameObject.name)

    local components = {}
    if view.components ~= nil then
        for id, classMap in pairs(view.components) do
            for cls, cmp in pairs(classMap) do
                local item = {}
                item.instanceId = tostring(id)
                item.cls = tostring(cls.__cname or "?")
                item.name = tostring(cmp.__name or (cmp.transform and cmp.transform.name) or "?")
                item.activeSelf = cmp.activeSelf == true

                local path, isDescendant, method = backtrackPath(cmp.transform, rootTransform)
                item.path = path or ""
                item.descendant = isDescendant == true
                item.compareMethod = tostring(method or "")

                if not item.descendant then
                    result.notDescendant = result.notDescendant + 1
                end

                -- 反查：用字符串 Find 找同一节点，验证 nodeId → transform 可解析
                item.findMatches = false
                if item.descendant and path ~= nil and path ~= "" then
                    local okFind, found = pcall(function() return rootTransform:Find(path) end)
                    if okFind and found ~= nil then
                        local same = sameTransform(found, cmp.transform)
                        item.findMatches = same
                        if not same then
                            result.findMismatch = result.findMismatch + 1
                        end
                    else
                        result.findMismatch = result.findMismatch + 1
                    end
                end

                local siblingCount = 0
                if cmp.transform ~= nil then
                    local okSib, n = pcall(function() return countSameNameSiblings(cmp.transform) end)
                    if okSib then
                        siblingCount = n
                    end
                end
                item.sameNameSiblings = siblingCount
                if siblingCount > 1 then
                    result.duplicateSiblingNames = result.duplicateSiblingNames + 1
                end

                table.insert(components, item)
            end
        end
    end

    result.components = components
    result.componentCount = #components
    return rapidjson.encode(result)
end

return GameAgentSpike
