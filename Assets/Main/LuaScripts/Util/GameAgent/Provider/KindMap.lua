--[[
 * [INPUT]: 依赖 Framework/UI/Component 与 ComponentExt 的 Lua 组件类名（__cname）
 * [OUTPUT]: 对外提供 GameAgentKindMap（组件类名 → kind / actions / tags / 状态与值读取器；原生组件类型 → kind）
 * [POS]: game-mcp M2 provider 的语义映射单一真源。ControlProvider 与 Snapshot 都从这里取 kind
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 覆盖范围：Framework/UI/Component/ 全部 39 个类 + ComponentExt/ 4 个类（技术实现 §4.2 映射表的落地）。
 * 每个已存在组件类都有归属：进 controls / 只作 label / 不进 controls。
--]]

local GameAgentKindMap = {}

--------------------------------------------------------------------------------
-- Lua 组件类 → kind
--------------------------------------------------------------------------------

--- 每个条目：kind / actions / tags / readState(cmp) / readValue(cmp)
-- readState 返回 { enabled, selected, checked, editable, focus } 的部分位（缺省由采集器补 false）。
local function stateOfUnity(unityField)
    return function(cmp)
        local unity = cmp[unityField]
        if unity == nil then
            return nil
        end
        local ok, interactable = pcall(function() return unity.interactable end)
        if not ok then
            return nil
        end
        return { enabled = interactable == true }
    end
end

--- 判定输入框是否为密码框。
-- contentType 在 XLua 下可能是 number 也可能是 userdata（枚举），两种都比一遍。
-- InputField.ContentType.Password == 1，TMP_InputField.ContentType.Password 同值。
local function isPassword(unity)
    local ok, contentType = pcall(function() return unity.contentType end)
    if not ok or contentType == nil then
        return false
    end
    if type(contentType) == "number" then
        return contentType == 1
    end
    local okName, name = pcall(function() return tostring(contentType) end)
    if okName and type(name) == "string" then
        return string.find(name, "Password", 1, true) ~= nil
    end
    return false
end

local MAP = {
    -- 交互：按钮族
    UIButton = {
        kind = "button",
        actions = { "ui.click" },
        readState = function(cmp)
            local st = { enabled = true }
            local unity = cmp.unity_uibutton
            if unity ~= nil then
                local ok, interactable = pcall(function() return unity.interactable end)
                if ok then
                    st.enabled = interactable == true
                end
            end
            -- 连点保护：UIButton.lua:56-57，命中时 Click 会被吞掉并弹提示
            if cmp.stopClicking == true then
                st.enabled = false
                st.blocked = "stopClicking"
            end
            if cmp.safeClickMode == true then
                st.tags = { "safeClick" }
            end
            return st
        end,
    },
    UIButton_LongPress = {
        kind = "button",
        actions = { "ui.click", "ui.longPress" },
        tags = { "longPress" },
        readState = stateOfUnity("unity_uibutton"),
    },
    UIEventTrigger = {
        kind = "button",
        actions = { "ui.click" },
        tags = { "eventTrigger" },
        readState = function(cmp)
            local unity = cmp.unity_event_trigger
            if unity == nil then
                return nil
            end
            local ok, enabled = pcall(function() return unity.enabled end)
            if not ok then
                return nil
            end
            return { enabled = enabled == true }
        end,
    },

    -- 交互：开关
    UIToggle = {
        kind = "toggle",
        actions = { "ui.set" },
        readState = function(cmp)
            local unity = cmp.unity_uitoggle
            if unity == nil then
                return nil
            end
            local st = {}
            local okI, interactable = pcall(function() return unity.interactable end)
            if okI then
                st.enabled = interactable == true
            end
            local okO, isOn = pcall(function() return unity.isOn end)
            if okO then
                st.checked = isOn == true
                st.selected = isOn == true
            end
            return st
        end,
        readValue = function(cmp)
            local unity = cmp.unity_uitoggle
            if unity == nil then
                return nil
            end
            local ok, isOn = pcall(function() return unity.isOn end)
            if ok then
                return isOn == true
            end
            return nil
        end,
    },

    -- 交互：输入
    UIInput = {
        kind = "input",
        actions = { "ui.input", "ui.clear" },
        readState = function(cmp)
            local unity = cmp.unity_uiinput
            if unity == nil then
                return nil
            end
            local st = {}
            local okI, interactable = pcall(function() return unity.interactable end)
            if okI then
                st.enabled = interactable == true
            end
            local okR, readOnly = pcall(function() return unity.readOnly end)
            if okR then
                st.editable = (st.enabled ~= false) and (readOnly ~= true)
            end
            if isPassword(unity) then
                st.password = true
                st.tags = { "password" }
            end
            return st
        end,
        readValue = function(cmp)
            local unity = cmp.unity_uiinput
            if unity == nil then
                return nil
            end
            local ok, text = pcall(function() return unity.text end)
            if ok and type(text) == "string" then
                return text
            end
            return nil
        end,
    },
    UITMPInput = {
        kind = "input",
        actions = { "ui.input", "ui.clear" },
        readState = function(cmp)
            local unity = cmp.unity_UITMPInput
            if unity == nil then
                return nil
            end
            local st = {}
            local okI, interactable = pcall(function() return unity.interactable end)
            if okI then
                st.enabled = interactable == true
            end
            local okR, readOnly = pcall(function() return unity.readOnly end)
            if okR then
                st.editable = (st.enabled ~= false) and (readOnly ~= true)
            end
            if isPassword(unity) then
                st.password = true
                st.tags = { "password" }
            end
            return st
        end,
        readValue = function(cmp)
            local unity = cmp.unity_UITMPInput
            if unity == nil then
                return nil
            end
            local ok, text = pcall(function() return unity.text end)
            if ok and type(text) == "string" then
                return text
            end
            return nil
        end,
    },

    -- 交互：滑条
    UISlider = {
        kind = "slider",
        actions = { "ui.set", "ui.drag" },
        readState = stateOfUnity("unity_uislider"),
        readValue = function(cmp)
            local unity = cmp.unity_uislider
            if unity == nil then
                return nil
            end
            local ok, value = pcall(function() return unity.value end)
            if ok and type(value) == "number" then
                return value
            end
            return nil
        end,
    },

    -- 交互：下拉
    UIDropdown = {
        kind = "select",
        actions = { "ui.set" },
        readState = stateOfUnity("unity_dropdown"),
        readValue = function(cmp)
            local unity = cmp.unity_dropdown
            if unity == nil then
                return nil
            end
            local ok, value = pcall(function() return unity.value end)
            if ok and type(value) == "number" then
                return value
            end
            return nil
        end,
    },
    UITMPDropdown = {
        kind = "select",
        actions = { "ui.set" },
        readState = stateOfUnity("unity_dropdown"),
        readValue = function(cmp)
            local unity = cmp.unity_dropdown
            if unity == nil then
                return nil
            end
            local ok, value = pcall(function() return unity.value end)
            if ok and type(value) == "number" then
                return value
            end
            return nil
        end,
    },

    -- 交互：页签（分页滚动）
    UIScrollPage = {
        kind = "tab",
        actions = { "ui.set", "ui.drag" },
        -- PageViewComponent.currentPageIndex 是 private（PageViewComponent.cs:19），Lua 读不到；
        -- 退而读其内部 ScrollRect 的水平归一化位置作为页位摘要。
        readValue = function(cmp)
            local unity = cmp.scroll_view
            if unity == nil then
                return nil
            end
            local ok, rect = pcall(function() return unity:GetComponent(typeof(CS.UnityEngine.UI.ScrollRect)) end)
            if not ok or rect == nil then
                return nil
            end
            local okP, pos = pcall(function() return rect.horizontalNormalizedPosition end)
            if okP and type(pos) == "number" then
                return pos
            end
            return nil
        end,
    },

    -- 交互：滚动 / 列表
    UIScrollRect = {
        kind = "scroll",
        actions = { "ui.drag", "ui.scroll" },
        readState = function(cmp)
            local unity = cmp.unity_uiscrollRect
            if unity == nil then
                return nil
            end
            local ok, enabled = pcall(function() return unity.enabled end)
            if not ok then
                return nil
            end
            return { enabled = enabled == true }
        end,
        readValue = function(cmp)
            local unity = cmp.unity_uiscrollRect
            if unity == nil then
                return nil
            end
            local ok, pos = pcall(function() return unity.normalizedPosition end)
            if not ok or pos == nil then
                return nil
            end
            local okX, x = pcall(function() return pos.x end)
            local okY, y = pcall(function() return pos.y end)
            if not okX or not okY then
                return nil
            end
            return { x = x, y = y }
        end,
    },
    UIScrollView = {
        kind = "list",
        actions = { "ui.drag", "ui.scroll" },
        tags = { "loop" },
    },
    UIScrollViewEx = {
        kind = "list",
        actions = { "ui.drag", "ui.scroll" },
        tags = { "loop", "dataDriven" },
    },
    UnlimitedScrollView = {
        kind = "list",
        actions = { "ui.drag", "ui.scroll" },
        tags = { "loop", "unlimited" },
    },
    UILoopListView2 = {
        kind = "list",
        actions = { "ui.drag", "ui.scroll" },
        tags = { "loop", "virtual" },
    },
    GridInfinityScrollView = {
        kind = "list",
        actions = { "ui.drag", "ui.scroll" },
        tags = { "loop", "virtual", "grid" },
    },
    HorizontalInfinityScrollView = {
        kind = "list",
        actions = { "ui.drag", "ui.scroll" },
        tags = { "loop", "virtual", "horizontal" },
    },
    UIScrollViewExclusive = {
        kind = "scroll",
        actions = { "ui.drag" },
        tags = { "exclusive" },
    },

    -- 只读文本：作 label，不进 controls（除非同一节点另有交互组件）
    UIText = { kind = "label" },
    UINewText = { kind = "label" },
    UITextMeshProUGUI = { kind = "label" },
    UITextMeshProUGUIEx = { kind = "label" },
    NewTMPText = { kind = "label" },
    UITweenNumberText = { kind = "label" },

    -- 明确不进 controls
    UIImage = { kind = nil },
    UIRawImage = { kind = nil },
    UICanvas = { kind = nil },
    UICanvasGroup = { kind = nil },
    UIShadow = { kind = nil },
    UIOutline = { kind = nil },
    UILayoutElement = { kind = nil },
    UIHorizontalOrVerticalLayoutGroup = { kind = nil },
    UIAnimator = { kind = nil },
    UISimpleAnimation = { kind = nil },
    UISpine = { kind = nil },
    CircleImage = { kind = nil },
    UIPlayerHead = { kind = nil },
    UIPlayerHeadNew = { kind = nil },
    UICommonHead = { kind = nil },
    UIBoxCollider2D = { kind = nil },
    UILayerComponent = { kind = nil },
    UIEmpty4Raycast = { kind = nil },
    GetHDRIntensity = { kind = nil },
}

--- 全部已登记的组件类名（诊断与映射表完备性校验用）。
GameAgentKindMap.AllClassNames = {}
for name in pairs(MAP) do
    table.insert(GameAgentKindMap.AllClassNames, name)
end
table.sort(GameAgentKindMap.AllClassNames)

--- 取组件类的映射条目；未登记返回 nil。
function GameAgentKindMap.Of(className)
    if type(className) ~= "string" then
        return nil
    end
    return MAP[className]
end

--- 原生输入框是否为密码框（补扫分支用，避免在 ControlProvider 里再实现一遍）。
GameAgentKindMap.IsPassword = isPassword

--- 组件类名是否已登记。
function GameAgentKindMap.IsKnown(className)
    return GameAgentKindMap.Of(className) ~= nil
end

--------------------------------------------------------------------------------
-- 原生组件（UGUI 补扫）→ kind
--------------------------------------------------------------------------------

--- 补扫命中时的 kind 推断。key 与 Tree.lua probeNode 的 kinds 键一致。
local NATIVE_KIND = {
    button = { kind = "button", actions = { "ui.click" } },
    toggle = { kind = "toggle", actions = { "ui.set" } },
    -- 滑条除了赋值也能拖：拖手柄是玩家最常见的用法，drag 必须被认领。
    slider = { kind = "slider", actions = { "ui.set", "ui.drag" } },
    input = { kind = "input", actions = { "ui.input", "ui.clear" } },
    tmpInput = { kind = "input", actions = { "ui.input", "ui.clear" } },
    dropdown = { kind = "select", actions = { "ui.set" } },
    tmpDropdown = { kind = "select", actions = { "ui.set" } },
    scroll = { kind = "scroll", actions = { "ui.drag", "ui.scroll" } },
}

--- 补扫命中时的 kind 优先级（同一节点挂多个原生组件时取最"具体"的）。
GameAgentKindMap.NativePriority = {
    "input", "tmpInput", "dropdown", "tmpDropdown", "toggle", "slider", "button", "scroll",
}

--- 取原生组件探测结果的 kind 条目。
-- @param probe table  Tree.probeNode 的结果
-- @return table|nil entry, string|nil nativeKey
function GameAgentKindMap.OfNative(probe)
    if type(probe) ~= "table" or type(probe.kinds) ~= "table" then
        return nil, nil
    end

    for i = 1, #GameAgentKindMap.NativePriority do
        local key = GameAgentKindMap.NativePriority[i]
        if probe.kinds[key] ~= nil then
            return NATIVE_KIND[key], key
        end
    end

    if probe.pointerClick then
        return { kind = "button", actions = { "ui.click" }, tags = { "pointerClick" } }, "pointerClick"
    end

    return nil, nil
end

return GameAgentKindMap
