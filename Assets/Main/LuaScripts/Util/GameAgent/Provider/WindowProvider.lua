--[[
 * [INPUT]: 依赖 UIManager 单例（windows / windowStack / otherWindowStack / layers）、UIWindow 数据、UILayer 配置、UILayerComponent
 * [OUTPUT]: 对外提供 GameAgentWindowProvider（窗口枚举、栈序、层名、状态、就绪判定、根节点与排序键）
 * [POS]: game-mcp M2 provider 的窗口侧真源。Snapshot 的 windows 段与 Control.window/layer 均来自此处
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 排序键：优先取 view.canvas.sortingOrder（ResortOrder 实算值，含同层 sibling 偏移），
 * 退化到 layer 的 OrderInLayer 基准（World 层 cfg 为 nil 时基准为 0，故一律以 canvas 为准）。
--]]

local GameAgentWindowProvider = {}

-- WindowState 枚举（UIManager.lua:32）
local STATE_NAMES = {
    [0] = "Create",
    [1] = "Loading",
    [2] = "Open",
    [3] = "Close",
    [4] = "Destroying",
}

local STATE_OPEN = 2
local STATE_LOADING = 1
local STATE_CLOSE = 3
local STATE_DESTROYING = 4

GameAgentWindowProvider.STATE_OPEN = STATE_OPEN
GameAgentWindowProvider.STATE_LOADING = STATE_LOADING
GameAgentWindowProvider.STATE_NAMES = STATE_NAMES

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

GameAgentWindowProvider.IsNull = isNull

--------------------------------------------------------------------------------
-- UIManager 访问
--------------------------------------------------------------------------------

--- 取 UIManager 单例；未起返回 nil。
function GameAgentWindowProvider.GetManager()
    if UIManager == nil then
        return nil
    end
    local ok, mgr = pcall(function() return UIManager:GetInstance() end)
    if not ok or mgr == nil then
        return nil
    end
    return mgr
end

--------------------------------------------------------------------------------
-- 层信息
--------------------------------------------------------------------------------

--- 取层名。
-- 注意：UILayerComponent:GetName() 返回 self.__name，而 World 层是用 GameObject 构造的，
-- __name 会是 userdata；因此这里做类型校验并逐级回退。
local function layerNameOf(layer)
    if isNull(layer) then
        return nil
    end

    local name = tryCall(function() return layer:GetName() end)
    if type(name) == "string" and name ~= "" then
        return name
    end

    local cfg = tryCall(function() return layer:GetConfig() end)
    if type(cfg) == "table" and type(cfg.Name) == "string" then
        return cfg.Name
    end

    local go = tryCall(function() return layer.gameObject end)
    if not isNull(go) then
        local goName = tryCall(function() return go.name end)
        if type(goName) == "string" and goName ~= "" then
            return goName
        end
    end

    return nil
end

--- 取层排序基准。
local function layerOrderOf(layer)
    if isNull(layer) then
        return 0
    end
    local order = tryCall(function() return layer:GetOrderInLayer() end)
    if type(order) == "number" then
        return order
    end
    return 0
end

--- 取窗口实际 sortingOrder（view.canvas 优先）。
local function sortingOrderOf(window, layer)
    local view = window.View
    if view ~= nil then
        local canvas = tryCall(function() return view.canvas end)
        if not isNull(canvas) then
            local order = tryCall(function() return canvas.sortingOrder end)
            if type(order) == "number" then
                return order
            end
        end
    end
    return layerOrderOf(layer)
end

GameAgentWindowProvider.LayerNameOf = layerNameOf
GameAgentWindowProvider.SortingOrderOf = sortingOrderOf

--------------------------------------------------------------------------------
-- 窗口就绪与描述
--------------------------------------------------------------------------------

--- 窗口是否已 Open 且 View 已绑定节点（可安全遍历组件表）。
function GameAgentWindowProvider.IsReady(window)
    if window == nil then
        return false
    end
    if window.State ~= STATE_OPEN then
        return false
    end
    local view = window.View
    if view == nil then
        return false
    end
    if isNull(view.transform) or isNull(view.gameObject) then
        return false
    end
    return true
end

--- 窗口根 Transform（未就绪返回 nil）。
function GameAgentWindowProvider.RootTransform(window)
    if not GameAgentWindowProvider.IsReady(window) then
        return nil
    end
    return window.View.transform
end

--- 窗口根 InstanceID（未就绪返回 nil）。
function GameAgentWindowProvider.RootInstanceId(window)
    local root = GameAgentWindowProvider.RootTransform(window)
    if isNull(root) then
        return nil
    end
    local id = tryCall(function() return root:GetInstanceID() end)
    if type(id) == "number" then
        return id
    end
    return nil
end

--- 窗口是否正在播开关动画 / 有关闭计时器（用于 flags.busy / inTransition）。
local function isTransitioning(window)
    if window == nil then
        return false
    end
    if window.State == STATE_LOADING or window.State == STATE_DESTROYING then
        return true
    end
    if window.State == STATE_CLOSE then
        return true
    end
    if window.CloseTimer ~= nil then
        return true
    end
    if window.InstanceRequest ~= nil then
        local ok, done = pcall(function() return window.InstanceRequest.isDone end)
        if ok and done == false then
            return true
        end
    end
    return false
end

GameAgentWindowProvider.IsTransitioning = isTransitioning

--------------------------------------------------------------------------------
-- 枚举
--------------------------------------------------------------------------------

--- 收集所有存活窗口（含未在栈中的），按「自顶向下」排序。
-- 排序：sortingOrder 降序 → otherWindowStack 优先于 windowStack → 栈内靠后优先 → Name 升序兜底。
-- @return table[]  每项 { window, name, state, stateName, layer, sortingOrder, ready, stackIndex, otherStackIndex, inOtherStack, transitioning, rootTransform, rootInstanceId }
function GameAgentWindowProvider.Collect()
    local result = {}
    local mgr = GameAgentWindowProvider.GetManager()
    if mgr == nil then
        return result
    end

    local windows = tryCall(function() return mgr.windows end)
    if type(windows) ~= "table" then
        return result
    end

    -- 栈内位置：值越大越靠顶
    local stackPos = {}
    local otherPos = {}

    local function indexStack(list, store)
        if list == nil then
            return
        end
        local i = 0
        for _, w in ilist(list) do
            if w ~= nil then
                store[w] = i
                i = i + 1
            end
        end
    end

    indexStack(tryCall(function() return mgr.windowStack end), stackPos)
    indexStack(tryCall(function() return mgr.otherWindowStack end), otherPos)

    for name, window in pairs(windows) do
        if window ~= nil then
            local layer = window.Layer
            local ready = GameAgentWindowProvider.IsReady(window)
            local entry = {
                window = window,
                name = tostring(window.Name or name),
                state = window.State,
                stateName = STATE_NAMES[window.State] or "Unknown",
                layer = layerNameOf(layer),
                sortingOrder = sortingOrderOf(window, layer),
                ready = ready,
                stackIndex = stackPos[window],
                otherStackIndex = otherPos[window],
                inOtherStack = otherPos[window] ~= nil,
                transitioning = isTransitioning(window),
                rootTransform = ready and GameAgentWindowProvider.RootTransform(window) or nil,
                rootInstanceId = ready and GameAgentWindowProvider.RootInstanceId(window) or nil,
            }
            table.insert(result, entry)
        end
    end

    table.sort(result, function(a, b)
        if a.sortingOrder ~= b.sortingOrder then
            return a.sortingOrder > b.sortingOrder
        end
        if a.inOtherStack ~= b.inOtherStack then
            return a.inOtherStack
        end
        local ai = a.otherStackIndex or a.stackIndex
        local bi = b.otherStackIndex or b.stackIndex
        if ai ~= nil and bi ~= nil and ai ~= bi then
            return ai > bi
        end
        if ai ~= nil and bi == nil then
            return true
        end
        if ai == nil and bi ~= nil then
            return false
        end
        return a.name < b.name
    end)

    return result
end

--- 按窗口名取窗口（未起返回 nil）。
function GameAgentWindowProvider.Get(name)
    local mgr = GameAgentWindowProvider.GetManager()
    if mgr == nil or name == nil then
        return nil
    end
    local window = tryCall(function() return mgr:GetWindow(name) end)
    if window == nil then
        return nil
    end
    return window
end

--- 取窗口的 Collect 条目（未找到返回 nil）。
function GameAgentWindowProvider.Find(name)
    local list = GameAgentWindowProvider.Collect()
    for i = 1, #list do
        if list[i].name == name then
            return list[i], i
        end
    end
    return nil, nil
end

return GameAgentWindowProvider
