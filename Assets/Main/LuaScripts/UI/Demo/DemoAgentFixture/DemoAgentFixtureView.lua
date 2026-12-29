--[[
 * [INPUT]: 依赖 UIBaseView 基类、CS 侧 UnityEngine.UI 原生控件（InputField/Toggle/Slider/Dropdown/ScrollRect/Text）
 *          与工程原生 Button_LongPress
 * [OUTPUT]: 对外提供 DemoAgentFixtureView（把夹具各控件的回调触发次数写进 Echo 文本）
 * [POS]: M5 动词验收夹具的视图层。**故意不绑定业务 Lua 组件**：控件保持原生 UGUI，
 *        observe 走 UGUI 补扫路径；View 只做一件事——统计各回调触发次数并回显，
 *        用来证明桥的写入真的派发了事件（只看值变没变证明不了回调派发）。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
--]]

local DemoAgentFixtureView = BaseClass("DemoAgentFixtureView", UIBaseView)
local base = UIBaseView

local UnityInputField = typeof(CS.UnityEngine.UI.InputField)
local UnityToggle = typeof(CS.UnityEngine.UI.Toggle)
local UnitySlider = typeof(CS.UnityEngine.UI.Slider)
local UnityDropdown = typeof(CS.UnityEngine.UI.Dropdown)
local UnityScrollRect = typeof(CS.UnityEngine.UI.ScrollRect)
local UnityText = typeof(CS.UnityEngine.UI.Text)
local UnityButtonLongPress = typeof(CS.UnityEngine.UI.Button_LongPress)

local function findNode(self, path)
    local ok, tf = pcall(function() return self.transform:Find(_ToID(path)) end)
    if not ok or tf == nil then
        return nil
    end
    return tf
end

function DemoAgentFixtureView:OnCreate()
    base.OnCreate(self)

    self.counts = {
        input = 0,
        endEdit = 0,
        toggle = 0,
        slider = 0,
        dropdown = 0,
        scroll = 0,
        click = 0,
    }
    self.last = "-"
    self.echoText = nil

    self:BindNative()
    self:RefreshEcho()
end

--- 给某个节点上的原生组件注册回调；任何一步失败都只记日志，不让窗口开不起来。
function DemoAgentFixtureView:Bind(node, unityType, register)
    if node == nil then
        Logger.LogError("DemoAgentFixture: 节点不存在")
        return
    end

    local ok, cmp = pcall(function() return node:GetComponent(unityType) end)
    if not ok or cmp == nil then
        Logger.LogError("DemoAgentFixture: 节点缺少组件 " .. tostring(unityType))
        return
    end

    local okReg, err = pcall(register, cmp)
    if not okReg then
        Logger.LogError("DemoAgentFixture: 注册回调失败 " .. tostring(err))
    end
end

function DemoAgentFixtureView:BindNative()
    local echoNode = findNode(self, "FixtureContent/Echo")
    if echoNode ~= nil then
        local ok, text = pcall(function() return echoNode:GetComponent(UnityText) end)
        if ok then
            self.echoText = text
        end
    end

    self:Bind(findNode(self, "FixtureContent/Input"), UnityInputField, function(cmp)
        cmp.onValueChanged:AddListener(function(text) self:Hit("input", text) end)
        cmp.onEndEdit:AddListener(function(text) self:Hit("endEdit", text) end)
    end)

    self:Bind(findNode(self, "FixtureContent/Toggle"), UnityToggle, function(cmp)
        cmp.onValueChanged:AddListener(function(isOn) self:Hit("toggle", isOn) end)
    end)

    self:Bind(findNode(self, "FixtureContent/Slider"), UnitySlider, function(cmp)
        cmp.onValueChanged:AddListener(function(value) self:Hit("slider", value) end)
    end)

    self:Bind(findNode(self, "FixtureContent/Dropdown"), UnityDropdown, function(cmp)
        cmp.onValueChanged:AddListener(function(index) self:Hit("dropdown", index) end)
    end)

    self:Bind(findNode(self, "FixtureContent/Scroll"), UnityScrollRect, function(cmp)
        cmp.onValueChanged:AddListener(function(pos)
            local ok, y = pcall(function() return pos.y end)
            self:Hit("scroll", ok and y or "?")
        end)
    end)

    self:Bind(findNode(self, "FixtureContent/LongPressBtn"), UnityButtonLongPress, function(cmp)
        cmp:SetClickAction(function() self:Hit("click", "longpress") end)
    end)
end

function DemoAgentFixtureView:Hit(kind, payload)
    if self.counts == nil then
        return
    end

    self.counts[kind] = (self.counts[kind] or 0) + 1
    self.last = kind .. "=" .. tostring(payload)
    self:RefreshEcho()

    -- 原生 Text 节点不进 observe 的 controls（补扫只认交互组件），
    -- 所以回调证据不能只靠 Echo 文本——再推一条自定义事件进事件环，验收客户端按 kind 计数。
    local text = tostring(payload)
    text = string.gsub(text, "[^%w%._%-]", "_")
    local data = string.format('{"kind":"%s","value":"%s"}', kind, text)
    pcall(function() GameAgent.PushEvent("gameplay.fixture", data) end)
end

function DemoAgentFixtureView:RefreshEcho()
    if self.echoText == nil or self.counts == nil then
        return
    end

    local c = self.counts
    local text = string.format(
        "input=%d endEdit=%d toggle=%d slider=%d dropdown=%d scroll=%d click=%d last=%s",
        c.input, c.endEdit, c.toggle, c.slider, c.dropdown, c.scroll, c.click, self.last)

    pcall(function() self.echoText.text = text end)
end

function DemoAgentFixtureView:OnDestroy()
    self.echoText = nil
    self.counts = nil
    base.OnDestroy(self)
end

return DemoAgentFixtureView
