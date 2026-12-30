--[[
-- [INPUT]: 依赖 PangMen 配置/档案/剧情/引导/坊市/储物袋/图鉴/挂机服务、PangMenStorage、UIManager/UIWindowNames/TimerManager
-- [OUTPUT]: P3/P4 运行期服务单例：建档、启动分流（序章/大厅）、打开关卡/准备/挂机/师父/图鉴/设置/坊市/储物袋界面、装配引导提示、将引导/错误提示转发到当前 PangMen 窗口自带 Toast
-- [POS]: Unity 侧 PangMen 启动与窗口编排入口，对应 H5 src/main.js 的 boot/showStory/showLobby/showReady 骨架
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenConfig = require "Game.PangMen.Config.PangMenConfig"
local PangMenProfile = require "Game.PangMen.DataCenter.PangMenProfile"
local PangMenMarket = require "Game.PangMen.DataCenter.PangMenMarket"
local PangMenStorageBag = require "Game.PangMen.DataCenter.PangMenStorageBag"
local PangMenCodex = require "Game.PangMen.DataCenter.PangMenCodex"
local PangMenPlot = require "Game.PangMen.Services.PangMenPlot"
local PangMenGuide = require "Game.PangMen.Services.PangMenGuide"
local PangMenIdle = require "Game.PangMen.Services.PangMenIdle"
local PangMenStorage = require "Game.PangMen.Services.PangMenStorage"

local PangMenGame = BaseClass("PangMenGame", Singleton)

function PangMenGame:__init()
    self.cfg = PangMenConfig:GetInstance()
    self.storage = PangMenStorage.New()
    self.profile = PangMenProfile.New(self.cfg, self.storage)
    self.plot = PangMenPlot.New(self.cfg, self.profile)
    self.guide = PangMenGuide.New(self.cfg, self.profile, self.plot)
    self.market = PangMenMarket.New(self.cfg, self.profile)
    self.bag = PangMenStorageBag.New(self.cfg, self.profile)
    self.codex = PangMenCodex.New(self.cfg, self.profile)
    self.idle = PangMenIdle.New(self.cfg, self.profile)
    self.guideHighlight = ''
    self.pendingToast = nil
    self.pendingToastDuration = nil
    self:_SetupGuide()
end

function PangMenGame:__delete()
    self.cfg = nil
    self.storage = nil
    self.profile = nil
    self.plot = nil
    self.guide = nil
    self.market = nil
    self.bag = nil
    self.codex = nil
    self.idle = nil
    self.guideHost = nil
    self.guideHighlight = nil
    self.pendingToast = nil
    self.pendingToastDuration = nil
end

function PangMenGame:_SetupGuide()
    local host = {}
    function host:clear() end
    function host:hide() end
    function host:setHighlight(key)
        self.highlight = key
    end
    self.guideHost = host
    self.guide:mount(host)
    self.guide.onShow = function(row)
        local speaker = row and row.speaker or ''
        local text = row and row.text or ''
        local line = speaker ~= '' and (speaker .. '：' .. text) or text
        if line ~= '' then
            self:ShowToast(line, 6)
        end
    end
    self.guide.onTimer = function(seconds, callback)
        if TimerManager and TimerManager.GetInstance then
            return TimerManager:GetInstance():DelayInvoke(callback, seconds)
        end
        return nil
    end
    self.guide.onCancelTimer = function(timer)
        if timer and timer.Stop then
            timer:Stop()
        end
    end
    self.guide.onHighlight = function(key)
        self.guideHighlight = key or ''
    end
end

-- 旧 UICommonMessageBar prefab 缺少嵌套 Prefab，占位 Graphic 会让 GraphicRaycaster 抛异常；
-- 该窗口一旦打开，场景里所有按钮都会收不到点击。PangMen 统一改用各窗口自带 Toast。
function PangMenGame:ShowToast(text, duration)
    if not text or text == '' then return false end
    local target = nil
    local manager = UIManager:GetInstance()
    if manager and manager.EnumWindows then
        manager:EnumWindows(function(window)
            local view = window and window.View
            if view and view.gameObject and view.gameObject.activeInHierarchy then
                if view.ShowToast then
                    target = view
                elseif view.Toast then
                    target = view
                end
            end
        end)
    end
    if target then
        if target.ShowToast then
            target:ShowToast(text, duration)
        else
            target:Toast(text, duration)
        end
        return true
    end
    self:QueueToast(text, duration)
    return false
end

function PangMenGame:QueueToast(text, duration)
    if not text or text == '' then return end
    self.pendingToast = text
    self.pendingToastDuration = duration
end

function PangMenGame:FlushPendingToast()
    if not self.pendingToast then return false end
    local text = self.pendingToast
    local duration = self.pendingToastDuration
    self.pendingToast = nil
    self.pendingToastDuration = nil
    return self:ShowToast(text, duration)
end

function PangMenGame:Start()
    if not self.profile:storyDone() then
        UIManager:GetInstance():OpenWindow(UIWindowNames.PangMenStory)
    else
        self:OpenLobby()
    end
end

function PangMenGame:OpenStory()
    UIManager:GetInstance():OpenWindow(UIWindowNames.PangMenStory, true)
end

function PangMenGame:OpenLobby()
    UIManager:GetInstance():OpenWindow(UIWindowNames.PangMenLobby, true)
    -- 隐藏期间大厅不跑 Update，重返大厅时补一次刷新（战斗结算后的灵石/道行、职业栏要立刻更新）
    local manager = UIManager:GetInstance()
    local window = manager and manager.windows and manager.windows[UIWindowNames.PangMenLobby]
    if window and window.InstanceRequest and window.InstanceRequest.isDone
            and window.View and window.View.RefreshView then
        window.View:RefreshView()
    end
    self.guide:sayPlot('First_1')
end

function PangMenGame:OpenLevels()
    UIManager:GetInstance():OpenWindow(UIWindowNames.PangMenLevels)
end

-- 整屏界面（准备/战斗）盖住大厅时只隐藏大厅视图，不销毁窗口：
-- 大厅窗口销毁后重建要重新异步加载 prefab，返回大厅时会出现空屏，因此这里复用同一个窗口，
-- 返回大厅时 OpenLobby 的 OpenWindow 命中"已存在窗口"分支，会重新 SetActive(true)
function PangMenGame:SetLobbyVisible(visible)
    local manager = UIManager:GetInstance()
    local window = manager and manager.windows and manager.windows[UIWindowNames.PangMenLobby]
    local view = window and window.View
    if not view or not view.gameObject then
        return
    end
    view:SetActive(visible and true or false)
end

function PangMenGame:OpenReady(levelId)
    self:SetLobbyVisible(false)
    UIManager:GetInstance():CloseWindow(UIWindowNames.PangMenLevels)
    UIManager:GetInstance():OpenWindow(UIWindowNames.PangMenReady, levelId)
end

function PangMenGame:BackToLevels()
    UIManager:GetInstance():CloseWindow(UIWindowNames.PangMenReady)
    UIManager:GetInstance():OpenWindow(UIWindowNames.PangMenLevels)
end

function PangMenGame:StartBattle(levelId)
    if not self.cfg:levelDef(levelId) then
        self:ShowToast('关卡不存在')
        return
    end
    local ok, err = pcall(function()
        -- 战斗整屏，同样只隐藏大厅（返回大厅由 OpenLobby 重新激活）
        self:SetLobbyVisible(false)
        UIManager:GetInstance():CloseWindow(UIWindowNames.PangMenReady)
        UIManager:GetInstance():OpenWindow(UIWindowNames.PangMenBattle, levelId)
    end)
    if not ok then
        Logger.Error('[PangMen] StartBattle 打开战斗失败:', tostring(err))
    end
end

function PangMenGame:RestartBattle(levelId)
    UIManager:GetInstance():CloseWindow(UIWindowNames.PangMenBattle)
    self:StartBattle(levelId)
end

function PangMenGame:BackToLobby()
    UIManager:GetInstance():CloseWindow(UIWindowNames.PangMenBattle)
    UIManager:GetInstance():CloseWindow(UIWindowNames.PangMenLevels)
    UIManager:GetInstance():CloseWindow(UIWindowNames.PangMenReady)
    self:OpenLobby()
end

function PangMenGame:OpenIdle()
    UIManager:GetInstance():OpenWindow(UIWindowNames.PangMenIdle)
end

function PangMenGame:CloseIdle()
    UIManager:GetInstance():CloseWindow(UIWindowNames.PangMenIdle)
end

function PangMenGame:OpenMaster()
    UIManager:GetInstance():OpenWindow(UIWindowNames.PangMenMaster)
end

function PangMenGame:CloseMaster()
    UIManager:GetInstance():CloseWindow(UIWindowNames.PangMenMaster)
end

function PangMenGame:OpenCodex()
    UIManager:GetInstance():OpenWindow(UIWindowNames.PangMenCodex)
end

function PangMenGame:CloseCodex()
    UIManager:GetInstance():CloseWindow(UIWindowNames.PangMenCodex)
end

function PangMenGame:OpenSettings()
    UIManager:GetInstance():OpenWindow(UIWindowNames.PangMenSettings)
end

function PangMenGame:CloseSettings()
    UIManager:GetInstance():CloseWindow(UIWindowNames.PangMenSettings)
end

function PangMenGame:OpenMarket(tab)
    UIManager:GetInstance():OpenWindow(UIWindowNames.PangMenMarket, tab or '')
end

function PangMenGame:OpenBag()
    UIManager:GetInstance():OpenWindow(UIWindowNames.PangMenMarket, 'bag')
end

function PangMenGame:CloseMarket()
    UIManager:GetInstance():CloseWindow(UIWindowNames.PangMenMarket)
end

function PangMenGame:CompleteStory(jobId)
    local res = self.profile:chooseFirstJob(jobId)
    if not res.ok then
        return res
    end
    UIManager:GetInstance():CloseWindow(UIWindowNames.PangMenStory)
    self:OpenLobby()
    return res
end

function PangMenGame:ResetProfile()
    UIManager:GetInstance():CloseWindow(UIWindowNames.PangMenSettings)
    UIManager:GetInstance():CloseWindow(UIWindowNames.PangMenLobby)
    self.profile:reset()
    self.guide:newSession()
    self:OpenStory()
end

function PangMenGame:ReloadAfterImport()
    UIManager:GetInstance():CloseWindow(UIWindowNames.PangMenSettings)
    UIManager:GetInstance():CloseWindow(UIWindowNames.PangMenLobby)
    self.guide:newSession()
    self:Start()
end

return PangMenGame
