--[[
 * [INPUT]: 依赖 Provider/NodeId、Provider/Tree、Provider/KindMap、Provider/WindowProvider、
 *          窗口 View 的组件表（view.components，键为 InstanceID）
 * [OUTPUT]: 对外提供 GameAgentControlProvider（单窗口控件采集：Lua 组件表高优先级 + UGUI 补扫低优先级、
 *           nodeId 生成、kind/label/state/value/actions 组装、补扫命中清单）
 * [POS]: game-mcp M2 provider 的控件真源。Snapshot 的 controls 段来自此处
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * rect 与遮挡不在这里算：见 Provider/Tree.lua 头部说明（Lua 侧无法构造 Vector3[]），
 * 由桥侧 C# 按本模块返回的 instanceId 计算。
--]]

local NodeId = require "Util.GameAgent.Provider.NodeId"
local Tree = require "Util.GameAgent.Provider.Tree"
local KindMap = require "Util.GameAgent.Provider.KindMap"

local GameAgentControlProvider = {}

--- label 截断上限（契约 Control.label：默认截断 40 字符）。
GameAgentControlProvider.LABEL_MAX = 40

--------------------------------------------------------------------------------
-- 文本清洗
--------------------------------------------------------------------------------

--- 去富文本标签（<color=...> / <size=...> / <sprite=...> / <b> 等），压缩空白。
function GameAgentControlProvider.StripRichText(text)
    if type(text) ~= "string" then
        return nil
    end
    local cleaned = string.gsub(text, "<[^>]->", "")
    cleaned = string.gsub(cleaned, "%s+", " ")
    cleaned = string.gsub(cleaned, "^%s+", "")
    cleaned = string.gsub(cleaned, "%s+$", "")
    return cleaned
end

--- 截断到 max 字符（按 UTF-8 字符计，不切断多字节序列）。
function GameAgentControlProvider.Truncate(text, max)
    if type(text) ~= "string" then
        return nil
    end
    local limit = max or GameAgentControlProvider.LABEL_MAX
    local len = utf8 and utf8.len and utf8.len(text) or #text
    if len == nil then
        len = #text
    end
    if len <= limit then
        return text
    end

    local count = 0
    local i = 1
    local n = #text
    while i <= n do
        local byte = string.byte(text, i)
        local step = 1
        if byte >= 240 then
            step = 4
        elseif byte >= 224 then
            step = 3
        elseif byte >= 192 then
            step = 2
        end
        count = count + 1
        if count > limit then
            return string.sub(text, 1, i - 1) .. "…"
        end
        i = i + step
    end

    return text
end

--- 清洗 + 截断，供 Control.label 使用。
function GameAgentControlProvider.MakeLabel(text)
    local cleaned = GameAgentControlProvider.StripRichText(text)
    if cleaned == nil or cleaned == "" then
        return nil
    end
    return GameAgentControlProvider.Truncate(cleaned, GameAgentControlProvider.LABEL_MAX)
end

--------------------------------------------------------------------------------
-- 组件表遍历
--------------------------------------------------------------------------------

--- 遍历 view.components，产出「按 InstanceID 聚合」的 Lua 组件条目。
-- 组件表的键是 gameObject:GetInstanceID()，树索引里 transform 与 gameObject 各有一份，都要查。
-- @return table  { [instanceId] = { classes = { { cls, cmp } }, node = treeNode } }
local function collectLuaComponents(view, tree)
    local byId = {}
    if view == nil or type(view.components) ~= "table" then
        return byId
    end

    local byGoId = tree ~= nil and tree.byGoId or nil

    for id, classMap in pairs(view.components) do
        if type(classMap) == "table" then
            local entry = byId[id]
            if entry == nil then
                local node = tree ~= nil and tree.byId[id] or nil
                if node == nil and byGoId ~= nil then
                    node = byGoId[id]
                end
                entry = { instanceId = id, classes = {}, node = node }
                byId[id] = entry
            end
            for cls, cmp in pairs(classMap) do
                if cmp ~= nil then
                    table.insert(entry.classes, { cls = cls, cmp = cmp })
                end
            end
        end
    end

    return byId
end

--------------------------------------------------------------------------------
-- 单控件组装
--------------------------------------------------------------------------------

local function newState()
    return {
        visible = false,
        enabled = false,
        selected = false,
        checked = false,
        editable = false,
        focus = false,
    }
end

--- 从 Lua 组件条目挑一个「主组件」：交互类优先于 label 类。
-- @return table|nil cls, table|nil cmp, table|nil mapEntry
local function pickPrimary(classes)
    local bestCls, bestCmp, bestEntry = nil, nil, nil
    local bestRank = -1

    for i = 1, #classes do
        local cls = classes[i].cls
        local cmp = classes[i].cmp
        local cname = nil
        local ok, name = pcall(function() return cls.__cname end)
        if ok and type(name) == "string" then
            cname = name
        end

        local entry = KindMap.Of(cname)
        if entry ~= nil then
            local rank = 0
            if entry.kind ~= nil and entry.kind ~= "label" then
                rank = 2
            elseif entry.kind == "label" then
                rank = 1
            end
            if rank > bestRank then
                bestRank = rank
                bestCls, bestCmp, bestEntry = cls, cmp, entry
            end
        elseif cname ~= nil and not KindMap.IsKnown(cname) then
            -- 未登记的组件类：记下来供映射表完备性检查，不猜 kind
            if bestRank < 0 then
                bestCls, bestCmp, bestEntry = cls, cmp, nil
            end
        end
    end

    return bestCls, bestCmp, bestEntry
end

--- 读组件的文本（组件自带 GetText 或原生文本）。
local function readComponentText(cmp, node)
    if cmp ~= nil then
        local ok, text = pcall(function() return cmp:GetText() end)
        if ok and type(text) == "string" and text ~= "" then
            return text
        end
    end
    if node ~= nil and node.probe ~= nil and node.probe.hasText then
        return node.probe.text
    end
    return nil
end

--- 取控件文本：自身文本 → 树节点子树 → 组件 transform 重建子树（防止组件表与树索引失配）。
local function resolveLabel(cmp, node)
    local own = GameAgentControlProvider.MakeLabel(readComponentText(cmp, node))
    if own ~= nil then
        return own
    end

    local found = Tree.FindLabel(node, 5)
    if found ~= nil then
        local cleaned = GameAgentControlProvider.MakeLabel(found)
        if cleaned ~= nil then
            return cleaned
        end
    end

    local t = nil
    if cmp ~= nil then
        t = cmp.transform
    end
    if Tree.IsNull(t) and node ~= nil then
        t = node.transform
    end
    if not Tree.IsNull(t) then
        local sub = Tree.Walk(t)
        if sub ~= nil and sub.root ~= nil then
            found = Tree.FindLabel(sub.root, 5)
            if found ~= nil then
                return GameAgentControlProvider.MakeLabel(found)
            end
        end
    end

    return nil
end

--- 仅靠 IPointerClickHandler 命中、且祖先已被 Lua 组件表认领的节点，不单独成控件。
-- 按钮里的文字 / 图标节点常带转发点击的处理器，单列出来会与父按钮重复（同一控件两个 id），
-- Agent 会不知道该点哪个。祖先被认领但自身有原生交互组件（真按钮嵌在 cell 里）的照常保留。
local function isRedundantPointerClick(node, nativeKey, luaById)
    if nativeKey ~= "pointerClick" then
        return false
    end

    local cursor = node.parent
    while cursor ~= nil do
        if luaById[cursor.instanceId] ~= nil then
            return true
        end
        local goId = cursor.goInstanceId
        if goId ~= nil and luaById[goId] ~= nil then
            return true
        end
        cursor = cursor.parent
    end

    return false
end

--------------------------------------------------------------------------------
-- 采集入口
--------------------------------------------------------------------------------

--- 采集单个窗口的控件。
-- @param windowEntry table  WindowProvider.Collect 的条目
-- @param opts table|nil  { includeLabels = bool, includeDisabled = bool }
-- @return table  { controls = {Control}, supplemental = {Control}, unknownClasses = {string}, stats = table }
function GameAgentControlProvider.CollectWindow(windowEntry, opts)
    local result = {
        controls = {},
        supplemental = {},
        unknownClasses = {},
        stats = {
            luaComponents = 0,
            luaControls = 0,
            supplementalHits = 0,
            skippedInactive = 0,
            skippedRedundant = 0,
        },
    }

    if windowEntry == nil or not windowEntry.ready then
        return result
    end

    local options = opts or {}
    local window = windowEntry.window
    local view = window.View
    local root = windowEntry.rootTransform or (view ~= nil and view.transform or nil)
    if Tree.IsNull(root) then
        return result
    end

    local tree = Tree.Walk(root)
    local luaById = collectLuaComponents(view, tree)

    local unknownSeen = {}

    -- 一路：Lua 组件表（高优先级）
    for id, entry in pairs(luaById) do
        result.stats.luaComponents = result.stats.luaComponents + #entry.classes

        local node = entry.node
        if node == nil then
            -- 组件表里有、但树里找不到（组件绑定在已销毁节点上，或绑定在窗口根自身）
            local cmpTransform = nil
            for i = 1, #entry.classes do
                local t = entry.classes[i].cmp
                if t ~= nil then
                    cmpTransform = t.transform
                    break
                end
            end
            if Tree.IsNull(cmpTransform) then
                result.stats.skippedInactive = result.stats.skippedInactive + 1
            else
                -- 组件表键是 gameObject InstanceID，可能与树索引失配。
                -- 此时不能造 children / probe 全空的最小节点：按钮子节点上的 Text/TMP 文本
                -- 会因此完全取不到（而自身带 GetText 的标题组件不受影响）。
                -- 先用组件自带 transform 反查真实树节点，查不到就重走该子树。
                local okId, transformId = pcall(function() return cmpTransform:GetInstanceID() end)
                if okId and tree ~= nil then
                    node = tree.byId[transformId]
                end
                if node == nil and not Tree.IsNull(cmpTransform) then
                    local subTree = Tree.Walk(cmpTransform)
                    node = subTree ~= nil and subTree.root or nil
                end
                if node == nil then
                    node = {
                        transform = cmpTransform,
                        gameObject = nil,
                        instanceId = id,
                        name = "?",
                        depth = 0,
                        parent = nil,
                        children = {},
                        activeSelf = true,
                        activeInHierarchy = true,
                        probe = { kinds = {}, pointerClick = false, text = nil, hasText = false },
                    }
                end
            end
        end

        if node ~= nil then
            local cls, cmp, mapEntry = pickPrimary(entry.classes)
            local cname = nil
            if cls ~= nil then
                local ok, name = pcall(function() return cls.__cname end)
                if ok and type(name) == "string" then
                    cname = name
                end
            end

            for i = 1, #entry.classes do
                local other = entry.classes[i].cls
                local okN, otherName = pcall(function() return other.__cname end)
                if okN and type(otherName) == "string" and not KindMap.IsKnown(otherName) then
                    if not unknownSeen[otherName] then
                        unknownSeen[otherName] = true
                        table.insert(result.unknownClasses, otherName)
                    end
                end
            end

            if mapEntry == nil or mapEntry.kind == nil then
                -- 不进 controls（纯装饰 / 未登记）
                if cname ~= nil and mapEntry == nil then
                    -- 未登记组件类：仍尝试按节点原生组件补扫（下方二路会覆盖）
                end
            else
                local kind = mapEntry.kind
                local isLabelOnly = (kind == "label")

                if not isLabelOnly or options.includeLabels then
                    local nodeId = NodeId.Of(windowEntry.name, node.transform, root, nil)
                    if nodeId ~= nil then
                        local state = newState()
                        state.visible = node.activeInHierarchy == true

                        -- 状态读取器只调一次（可能读原生组件，重复调浪费）
                        local rawState = nil
                        if mapEntry.readState ~= nil and cmp ~= nil then
                            local okS, st = pcall(mapEntry.readState, cmp)
                            if okS and type(st) == "table" then
                                rawState = st
                            end
                        end

                        if rawState ~= nil then
                            if rawState.enabled ~= nil then
                                state.enabled = rawState.enabled == true
                            end
                            if rawState.selected ~= nil then
                                state.selected = rawState.selected == true
                            end
                            if rawState.checked ~= nil then
                                state.checked = rawState.checked == true
                            end
                            if rawState.editable ~= nil then
                                state.editable = rawState.editable == true
                            end
                        elseif not isLabelOnly then
                            -- 无状态读取器：默认按可见即可用
                            state.enabled = state.visible
                        end

                        local tags = {}
                        if type(mapEntry.tags) == "table" then
                            for i = 1, #mapEntry.tags do
                                table.insert(tags, mapEntry.tags[i])
                            end
                        end
                        if rawState ~= nil and type(rawState.tags) == "table" then
                            for i = 1, #rawState.tags do
                                table.insert(tags, rawState.tags[i])
                            end
                        end

                        -- 自身文本清洗后为空（如空白 / 纯富文本标签）时，继续下探子节点文本，
                        -- 组件表与树索引失配时还会从组件 transform 重建子树兜底。
                        local label = resolveLabel(cmp, node)

                        local value = nil
                        if mapEntry.readValue ~= nil and cmp ~= nil then
                            local okV, v = pcall(mapEntry.readValue, cmp)
                            if okV then
                                value = v
                            end
                        end

                        local control = {
                            id = nodeId,
                            kind = kind,
                            label = label,
                            state = state,
                            actions = mapEntry.actions or {},
                            window = windowEntry.name,
                            layer = windowEntry.layer,
                            tags = tags,
                            instanceId = id,
                            source = "lua",
                            className = cname,
                            nodeName = node.name,
                            depth = node.depth,
                            activeInHierarchy = node.activeInHierarchy == true,
                        }

                        if value ~= nil then
                            control.value = value
                        end

                        -- 阻断原因进 hint：连点保护 / 密码框
                        if rawState ~= nil and rawState.blocked == "stopClicking" then
                            control.hint = "连点保护中（UIButton.stopClicking）"
                        elseif rawState ~= nil and rawState.password == true then
                            control.hint = "密码框：写入一律 POLICY_DENIED"
                        end

                        table.insert(result.controls, control)
                        result.stats.luaControls = result.stats.luaControls + 1
                    end
                end
            end
        end
    end

    -- 二路：UGUI 补扫（低优先级，仅补 Lua 未认领的节点）
    for id, node in pairs(tree.byId) do
        -- 组件表按 gameObject id 认领，transform id 与 gameObject id 不同，两边都要查
        local claimed = luaById[id] ~= nil
        if not claimed and node.goInstanceId ~= nil then
            claimed = luaById[node.goInstanceId] ~= nil
        end

        if not claimed and node.probe ~= nil then
            local entry, nativeKey = KindMap.OfNative(node.probe)
            if entry ~= nil and isRedundantPointerClick(node, nativeKey, luaById) then
                result.stats.skippedRedundant = result.stats.skippedRedundant + 1
            elseif entry ~= nil then
                local nodeId = NodeId.Of(windowEntry.name, node.transform, root, nil)
                if nodeId ~= nil then
                    local state = newState()
                    state.visible = node.activeInHierarchy == true

                    -- 原生组件的可用态
                    local unity = node.probe.kinds[nativeKey]
                    if unity ~= nil then
                        -- interactable 只有 Selectable 系才有；ScrollRect / Scrollbar 上取它
                        -- 要么抛错、要么悄悄返回 nil——nil 必须继续退到 enabled，
                        -- 否则会把「没有 interactable 属性」误判成「置灰」（M5 拖滚动列表就是这么挂的）。
                        local okI, interactable = pcall(function() return unity.interactable end)
                        if okI and type(interactable) == "boolean" then
                            state.enabled = interactable
                        else
                            local okE, enabled = pcall(function() return unity.enabled end)
                            if okE and type(enabled) == "boolean" then
                                state.enabled = enabled
                            end
                        end
                        if nativeKey == "toggle" then
                            local okO, isOn = pcall(function() return unity.isOn end)
                            if okO then
                                state.checked = isOn == true
                                state.selected = isOn == true
                            end
                        end
                    else
                        -- 仅 IPointerClickHandler
                        state.enabled = state.visible
                    end

                    -- 值 / 可编辑 / 密码框：补扫分支原先只给可用态。
                    -- 没有 value 就没法验收 input / set / drag 的「写入后回读」，
                    -- 没有密码标记桥侧也无从判断该不该 POLICY_DENIED。
                    local value = nil
                    local tags = {}
                    if type(entry.tags) == "table" then
                        for i = 1, #entry.tags do
                            table.insert(tags, entry.tags[i])
                        end
                    end

                    local hint = nil

                    if unity ~= nil then
                        if nativeKey == "input" or nativeKey == "tmpInput" then
                            local okT, text = pcall(function() return unity.text end)
                            if okT and type(text) == "string" then
                                value = text
                            end

                            local okR, readOnly = pcall(function() return unity.readOnly end)
                            if okR then
                                state.editable = (state.enabled ~= false) and (readOnly ~= true)
                            end

                            if KindMap.IsPassword(unity) then
                                table.insert(tags, "password")
                                hint = "密码框：写入一律 POLICY_DENIED"
                            end
                        elseif nativeKey == "toggle" then
                            local okO, isOn = pcall(function() return unity.isOn end)
                            if okO then
                                value = isOn == true
                            end
                        elseif nativeKey == "slider" then
                            local okV, v = pcall(function() return unity.value end)
                            if okV and type(v) == "number" then
                                value = v
                            end
                        elseif nativeKey == "dropdown" or nativeKey == "tmpDropdown" then
                            local okV, v = pcall(function() return unity.value end)
                            if okV and type(v) == "number" then
                                value = v
                            end
                        elseif nativeKey == "scroll" then
                            local okP, pos = pcall(function() return unity.normalizedPosition end)
                            if okP and pos ~= nil then
                                local okX, x = pcall(function() return pos.x end)
                                local okY, y = pcall(function() return pos.y end)
                                if okX and okY then
                                    value = { x = x, y = y }
                                end
                            end
                        end
                    end

                    local labelText = GameAgentControlProvider.MakeLabel(
                        node.probe.hasText and node.probe.text or nil
                    )
                    if labelText == nil then
                        local found = Tree.FindLabel(node, 3)
                        if found ~= nil then
                            labelText = GameAgentControlProvider.MakeLabel(found)
                        end
                    end

                    local control = {
                        id = nodeId,
                        kind = entry.kind,
                        label = labelText,
                        state = state,
                        actions = entry.actions or {},
                        window = windowEntry.name,
                        layer = windowEntry.layer,
                        tags = tags,
                        -- 桥侧按 InstanceID 取 GameObject 算 rect，必须给 gameObject 的 id（transform 的 id 取不到 GameObject）
                        instanceId = node.goInstanceId or id,
                        source = "ugui",
                        className = nativeKey,
                        nodeName = node.name,
                        depth = node.depth,
                        activeInHierarchy = node.activeInHierarchy == true,
                    }

                    if value ~= nil then
                        control.value = value
                    end

                    if hint ~= nil then
                        control.hint = hint
                    end

                    table.insert(result.supplemental, control)
                    result.stats.supplementalHits = result.stats.supplementalHits + 1
                end
            end
        end
    end

    table.sort(result.unknownClasses)

    return result
end

--- 采集所有就绪窗口的控件（按窗口栈序，即 WindowProvider.Collect 的顺序）。
-- @return table  { controls = {Control}, supplemental = {Control}, unknownClasses = {string}, stats = table, perWindow = { [name] = result } }
function GameAgentControlProvider.CollectAll(windowEntries, opts)
    local merged = {
        controls = {},
        supplemental = {},
        unknownClasses = {},
        stats = {
            luaComponents = 0,
            luaControls = 0,
            supplementalHits = 0,
            skippedInactive = 0,
            skippedRedundant = 0,
            windows = 0,
        },
        perWindow = {},
    }

    local unknownSeen = {}

    for i = 1, #windowEntries do
        local entry = windowEntries[i]
        if entry.ready then
            merged.stats.windows = merged.stats.windows + 1
            local one = GameAgentControlProvider.CollectWindow(entry, opts)
            merged.perWindow[entry.name] = one

            for j = 1, #one.controls do
                table.insert(merged.controls, one.controls[j])
            end
            for j = 1, #one.supplemental do
                table.insert(merged.supplemental, one.supplemental[j])
            end
            for j = 1, #one.unknownClasses do
                local name = one.unknownClasses[j]
                if not unknownSeen[name] then
                    unknownSeen[name] = true
                    table.insert(merged.unknownClasses, name)
                end
            end

            merged.stats.luaComponents = merged.stats.luaComponents + one.stats.luaComponents
            merged.stats.luaControls = merged.stats.luaControls + one.stats.luaControls
            merged.stats.supplementalHits = merged.stats.supplementalHits + one.stats.supplementalHits
            merged.stats.skippedInactive = merged.stats.skippedInactive + one.stats.skippedInactive
            merged.stats.skippedRedundant = merged.stats.skippedRedundant + (one.stats.skippedRedundant or 0)
        end
    end

    table.sort(merged.unknownClasses)
    return merged
end

return GameAgentControlProvider
