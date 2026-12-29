--[[
 * [INPUT]: 依赖 Unity Transform/GameObject（GetInstanceID / parent / childCount / GetChild / name）
 * [OUTPUT]: 对外提供 GameAgentNodeId（路径回溯、同名兄弟消歧、路径解析、nodeId 拼接与拆分、缓存与失效）
 * [POS]: game-mcp M2 provider 的 nodeId 单一真源。Lua 侧生成、C# 侧只做反查与几何，不重复实现算法
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * nodeId 格式（契约 Control.id）：<窗口名>#<prefab 节点路径>[键]
 *   - 窗口段取 UIWindow.Name（技术实现 §0.1：窗口根节点名等价，但语义以 Lua 数据为准）
 *   - 路径段从组件 transform 回溯到窗口根拼接，**不含根名**
 *   - 同名兄弟按 sibling 顺序加 [n]（n 从 2 起，仅冲突时加）
 *   - 列表 cell 追加 [key] 或 [#index]
 * 反查一律走「按父逐级比对 name + 同名序号」，**不用 _ToID 驻留**（避免污染驻留表，技术实现 §4.1）。
--]]

local GameAgentNodeId = {}

-- 缓存：key = rootInstanceId .. "|" .. instanceId，value = { path = ..., stamp = ... }
local pathCache = {}

-- 缓存条目上限，超出即整体清空（窗口数量有限，简单策略足够）
local CACHE_LIMIT = 4096
local cacheCount = 0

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

--- 取 Transform 的 InstanceID，失败返回 nil。
local function instanceIdOf(transform)
    if isNull(transform) then
        return nil
    end
    local ok, id = pcall(function() return transform:GetInstanceID() end)
    if ok and type(id) == "number" then
        return id
    end
    return nil
end

--- 两个 Transform 是否同一节点（InstanceID 比较，退回 rawequal）。
local function sameTransform(a, b)
    if isNull(a) or isNull(b) then
        return false
    end
    local idA = instanceIdOf(a)
    local idB = instanceIdOf(b)
    if idA ~= nil and idB ~= nil then
        return idA == idB
    end
    return rawequal(a, b)
end

GameAgentNodeId.SameTransform = sameTransform
GameAgentNodeId.InstanceIdOf = instanceIdOf

--------------------------------------------------------------------------------
-- 路径生成
--------------------------------------------------------------------------------

--- 计算 transform 在父节点下的同名序号（1 起）与同名总数。
-- @return number order, number sameNameTotal
local function siblingOrder(transform)
    local parent = transform.parent
    if isNull(parent) then
        return 1, 1
    end

    local okCount, count = pcall(function() return parent.childCount end)
    if not okCount or type(count) ~= "number" then
        return 1, 1
    end

    local name = transform.name
    local order = 0
    local sameTotal = 0
    for i = 0, count - 1 do
        local okChild, child = pcall(function() return parent:GetChild(i) end)
        if okChild and not isNull(child) then
            local okName, childName = pcall(function() return child.name end)
            if okName and childName == name then
                sameTotal = sameTotal + 1
                if order == 0 and sameTransform(child, transform) then
                    order = sameTotal
                end
            end
        end
    end

    if order == 0 then
        order = 1
    end
    if sameTotal == 0 then
        sameTotal = 1
    end
    return order, sameTotal
end

--- 单段名字：同名冲突时加 [n]（n 从 2 起，第 1 个不加后缀）。
local function segmentName(transform)
    local name = transform.name
    local order, sameTotal = siblingOrder(transform)
    if sameTotal > 1 and order > 1 then
        return name .. "[" .. tostring(order) .. "]"
    end
    return name
end

--- 从 transform 回溯到 rootTransform，拼出不含根名的路径。
-- @return string|nil path, string|nil reason
local function backtrackPath(transform, rootTransform)
    if isNull(transform) then
        return nil, "nil-transform"
    end
    if isNull(rootTransform) then
        return nil, "nil-root"
    end

    local segments = {}
    local node = transform
    local depth = 0
    while not isNull(node) do
        if sameTransform(node, rootTransform) then
            return table.concat(segments, "/"), nil
        end

        local parent = node.parent
        if isNull(parent) then
            return nil, "not-descendant"
        end

        table.insert(segments, 1, segmentName(node))
        node = parent
        depth = depth + 1
        if depth > 64 then
            return nil, "too-deep"
        end
    end

    return nil, "not-descendant"
end

GameAgentNodeId.BacktrackPath = backtrackPath

--------------------------------------------------------------------------------
-- nodeId 拼接与拆分
--------------------------------------------------------------------------------

--- 拼 nodeId。
-- @param windowName string
-- @param path string|nil  不含根名的路径；为 nil 时返回 nil
-- @param cellKey string|nil  列表 cell 键（已含语义，调用方决定用 key 还是 #index）
function GameAgentNodeId.Compose(windowName, path, cellKey)
    if windowName == nil or path == nil or path == "" then
        return nil
    end

    local id = tostring(windowName) .. "#" .. path
    if cellKey ~= nil and cellKey ~= "" then
        id = id .. "[" .. tostring(cellKey) .. "]"
    end
    return id
end

--- 拆 nodeId。
-- @return string|nil windowName, string|nil path, string|nil cellKey, string|nil reason
function GameAgentNodeId.Parse(nodeId)
    if type(nodeId) ~= "string" or nodeId == "" then
        return nil, nil, nil, "empty"
    end

    local hashPos = string.find(nodeId, "#", 1, true)
    if hashPos == nil then
        return nil, nil, nil, "no-window-separator"
    end

    local windowName = string.sub(nodeId, 1, hashPos - 1)
    local rest = string.sub(nodeId, hashPos + 1)
    if windowName == "" or rest == "" then
        return nil, nil, nil, "malformed"
    end

    -- 尾部 [key] 或 [#index]：只在最后一段，且必须出现在末尾
    local cellKey = nil
    local path = rest
    local tailStart = string.find(rest, "%[[^%]]*%]$")
    if tailStart ~= nil then
        local tail = string.sub(rest, tailStart)
        -- 排除同名兄弟消歧（形如 Name[2]，且该段是路径的最后一段且前面还有 '/' 或整体是单段）
        -- 消歧与 cell 键的区分：cell 键由调用方显式传入，反查时两种都要能解析。
        -- 这里统一把尾部中括号当作「段内后缀」交给 ResolvePath 处理；
        -- 只有形如 [#N] 才确定是 cell 索引键。
        if string.sub(tail, 2, 2) == "#" then
            cellKey = string.sub(tail, 2, string.len(tail) - 1)
            path = string.sub(rest, 1, tailStart - 1)
        end
    end

    return windowName, path, cellKey, nil
end

--------------------------------------------------------------------------------
-- 路径解析（反查）
--------------------------------------------------------------------------------

--- 在 parent 下按段名找子节点。段名可带 [n] 同名序号后缀。
-- @return Transform|nil
local function findChildBySegment(parent, segment)
    if isNull(parent) then
        return nil
    end

    local name = segment
    local wantOrder = 1

    local suffixStart = string.find(segment, "%[%d+%]$")
    if suffixStart ~= nil then
        name = string.sub(segment, 1, suffixStart - 1)
        local numText = string.sub(segment, suffixStart + 1, string.len(segment) - 1)
        local n = tonumber(numText)
        if n ~= nil and n >= 1 then
            wantOrder = n
        end
    end

    local okCount, count = pcall(function() return parent.childCount end)
    if not okCount or type(count) ~= "number" then
        return nil
    end

    local seen = 0
    for i = 0, count - 1 do
        local okChild, child = pcall(function() return parent:GetChild(i) end)
        if okChild and not isNull(child) then
            local okName, childName = pcall(function() return child.name end)
            if okName and childName == name then
                seen = seen + 1
                if seen == wantOrder then
                    return child
                end
            end
        end
    end

    return nil
end

--- 按路径（不含根名）在 rootTransform 下找节点。
-- @return Transform|nil, string|nil reason
function GameAgentNodeId.ResolvePath(rootTransform, path)
    if isNull(rootTransform) then
        return nil, "nil-root"
    end
    if type(path) ~= "string" or path == "" then
        return nil, "empty-path"
    end

    local node = rootTransform
    for segment in string.gmatch(path, "[^/]+") do
        if segment ~= "" then
            local child = findChildBySegment(node, segment)
            if child == nil then
                return nil, "segment-not-found:" .. segment
            end
            node = child
        end
    end

    if sameTransform(node, rootTransform) then
        -- 空路径已在上方拦掉，这里只可能是解析回根，视为失败
        return nil, "resolved-to-root"
    end

    return node, nil
end

--------------------------------------------------------------------------------
-- 缓存
--------------------------------------------------------------------------------

--- 取（或生成）某节点相对窗口根的路径。
-- @return string|nil path, string|nil reason
function GameAgentNodeId.PathOf(transform, rootTransform)
    local rootId = instanceIdOf(rootTransform)
    local id = instanceIdOf(transform)
    if rootId == nil or id == nil then
        return backtrackPath(transform, rootTransform)
    end

    local key = tostring(rootId) .. "|" .. tostring(id)
    local hit = pathCache[key]
    if hit ~= nil then
        return hit, nil
    end

    local path, reason = backtrackPath(transform, rootTransform)
    if path == nil then
        return nil, reason
    end

    if cacheCount >= CACHE_LIMIT then
        pathCache = {}
        cacheCount = 0
    end
    pathCache[key] = path
    cacheCount = cacheCount + 1
    return path, nil
end

--- 生成 nodeId（带缓存）。
-- @return string|nil nodeId, string|nil reason
function GameAgentNodeId.Of(windowName, transform, rootTransform, cellKey)
    local path, reason = GameAgentNodeId.PathOf(transform, rootTransform)
    if path == nil then
        return nil, reason
    end
    return GameAgentNodeId.Compose(windowName, path, cellKey), nil
end

--- 清空缓存（窗口销毁 / 退出播放态时调用）。
function GameAgentNodeId.ClearCache()
    pathCache = {}
    cacheCount = 0
end

--- 缓存条目数（诊断用）。
function GameAgentNodeId.CacheSize()
    return cacheCount
end

return GameAgentNodeId
