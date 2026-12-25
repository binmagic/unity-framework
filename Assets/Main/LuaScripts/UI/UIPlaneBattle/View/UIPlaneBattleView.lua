---
--- 探险玩法 战斗 — View
--- 主机在战斗区四向拖动或键盘移动，编队跟随；射击、数字门与受击使用同一战场坐标。
--- 战斗内容（主机/僚机/门/桶/敌机/子弹）全部运行时动态创建，不预置在 prefab 上，
--- 参照 UIShipBackgroundView.lua 里 _CreateDebugBtn 的纯 Lua 建节点手法。
---@class UIPlaneBattleView : UIBaseView
---@field ctrl UIPlaneBattleCtrl
local UIPlaneBattleView = BaseClass("UIPlaneBattleView", UIBaseView)
local base = UIBaseView

local FormationLayout      = require "UI.UIPlaneBattle.Logic.FormationLayout"
local BattleHeroProfile    = require "UI.UIPlaneBattle.Logic.BattleHeroProfile"
local BattleFormationPanel = require "UI.UIPlaneBattle.Component.BattleFormationPanel"
local BattleResultPanel = require "UI.UIPlaneBattle.Component.BattleResultPanel"
local HeroCombatController = require "UI.UIPlaneBattle.Component.HeroCombatController"
local TriggerEventManager  = require "UI.UIPlaneBattle.Logic.TriggerEventManager"
local BulletPool           = require "UI.UIPlaneBattle.Component.BulletPool"
local SecondaryWeapon      = require "UI.UIPlaneBattle.Component.SecondaryWeapon"
local PlaneUnit            = require "UI.UIPlaneBattle.Component.PlaneUnit"
local EnemyRolePresentation = require "UI.UIPlaneBattle.Logic.EnemyRolePresentation"
local EnemyAttackPattern   = require "UI.UIPlaneBattle.Logic.EnemyAttackPattern"
local BossPresentation     = require "UI.UIPlaneBattle.Logic.BossPresentation"
local BossAudio            = require "UI.UIPlaneBattle.Component.BossAudio"
local FlightVisual         = require "UI.UIPlaneBattle.Component.FlightVisual"
local GateFeedback         = require "UI.UIPlaneBattle.Component.GateFeedback"
local GateChoicePanel      = require "UI.UIPlaneBattle.Component.GateChoicePanel"
local GateRewardPreview    = require "UI.UIPlaneBattle.Logic.GateRewardPreview"
local GateBattleReport     = require "UI.UIPlaneBattle.Logic.GateBattleReport"
local GateComponent        = require "UI.UIPlaneBattle.Component.GateComponent"
local BucketComponent      = require "UI.UIPlaneBattle.Component.BucketComponent"
local LaserObstacle        = require "UI.UIPlaneBattle.Component.LaserObstacle"
-- STG 运行时：时间轴/波次/门/结算由 StgBattleLogic 驱动，View 只做表现
local StgBattleLogic       = require "Game.STG.Logic.StgBattleLogic"
local StgGateFactory       = require "Game.STG.Entity.Gate.StgGateFactory"
local StgBackgroundRenderer= require "Game.STG.Render.StgBackgroundRenderer"

local GameObject     = CS.UnityEngine.GameObject
local RectTransform  = typeof(CS.UnityEngine.RectTransform)
local Image          = typeof(CS.UnityEngine.UI.Image)
local Button         = typeof(CS.UnityEngine.UI.Button)
local Text           = typeof(CS.UnityEngine.UI.Text)
local Mask           = typeof(CS.UnityEngine.UI.Mask)
local ScrollRect     = typeof(CS.UnityEngine.UI.ScrollRect)
local TMPText        = typeof(CS.TMPro.TextMeshProUGUI)
local TMPAlign       = CS.TMPro.TextAlignmentOptions
local Vector2        = CS.UnityEngine.Vector2
local Vector3        = CS.UnityEngine.Vector3
local Color          = CS.UnityEngine.Color
local UIEventTrigger = typeof(CS.UIEventTrigger)
local Resource       = CS.GameEntry.Resource

--- 美术资源目录（从 D:\UnityProject\UiSource\雷霆战机 / 冒险号 迁入，命名前缀 PlaneBattle_）
local RES_DIR = "Assets/Main/Sprites/PlaneBattle/"

--- 中文字体（HUD/引导/结算面板用），LiberationSans SDF（TMP默认）没有中文字形，
--- 动态创建的TMP文本必须手动挂这个字体。模块级缓存，跨窗口实例复用，避免重复加载。
-- 正文使用 Medium 字重；只有少数标题/数值显式加粗，避免整页中文糊成一团。
local CHINESE_FONT_PATH = "Assets/Main/Fonts/NotoSansSC-Medium SDF.asset"
local ChineseFontAsset   = nil
local ChineseFontPending = {}
local ChineseFontLoading = false

-- 可选 onReady 用于需要在首帧就展示中文的整页界面：等字体可用后再显示，
-- 避免 TMP 先用 LiberationSans 渲染成方块并留下缺字告警。
local function _RequestChineseFont(tmpComp, onReady)
    if ChineseFontAsset ~= nil then
        if tmpComp ~= nil and not IsNull(tmpComp) then
            tmpComp.font = ChineseFontAsset
        end
        if onReady ~= nil then onReady() end
        return
    end
    table.insert(ChineseFontPending, { text = tmpComp, onReady = onReady })
    if ChineseFontLoading then
        return
    end
    ChineseFontLoading = true

    local req = Resource:LoadAssetAsync(CHINESE_FONT_PATH, typeof(CS.TMPro.TMP_FontAsset))
    if req == nil then
        ChineseFontLoading = false
        return
    end
    req:completed('+', function(r)
        ChineseFontLoading = false
        if r ~= nil and r.asset ~= nil then
            local font = r.asset
            cast(font, typeof(CS.TMPro.TMP_FontAsset))
            ChineseFontAsset = font
            for _, pending in ipairs(ChineseFontPending) do
                local t = pending.text
                if t ~= nil and not IsNull(t) then
                    t.font = font
                end
                if pending.onReady ~= nil then pending.onReady() end
            end
        end
        ChineseFontPending = {}
    end)
end

--- 操作引导只在本局游戏会话里第一次进入战斗时显示一次，模块级变量跨窗口实例保留状态
local guideShownInSession = false

--- 参考画布参考分辨率 750x1625（GameFramework.prefab 里 UIContainer 的 CanvasScaler 设定）
local SAFE_HALF_WIDTH  = 300  -- 主机左右可移动范围：屏幕中心 ±300
local PLANE_SIZE       = Vector2(86, 104)
local PLANE_BOTTOM_Y   = 270  -- 底栏上方留出武器摘要与血条的间距
local PLAYER_MIN_Y     = 250  -- 机身与装甲条始终留在底部技能栏/武器摘要上方
local KEYBOARD_MOVE_SPEED = 480 -- 参考画布单位/秒，斜向输入归一化。
local KEYBOARD_FOCUS_SPEED = 0.45 -- 按住任一 Shift 时精细走位，松开立即恢复。
local WINGMAN_MAX      = 12   -- 画面最多呈现 12 架，多余数量仍保存在逻辑层
local SCREEN_HALF_W    = 375  -- 参考分辨率宽 750 的一半，出生点 x 用这个换算成像素
local SPAWN_TOP_Y      = 900  -- 内容按时间轴从这个高度开始下落
local BOTTOM_RECYCLE_Y = -900 -- 低于这个高度回收（飞出屏幕底部）
local WINGMAN_FIRE_INTERVAL = 0.5
local WINGMAN_BULLET_DAMAGE = 10
local PRIMARY_FIRE_INTERVAL = 0.22
local PRIMARY_BULLET_DAMAGE = 3 -- 主炮提供稳定基础输出，增援仍是主要火力来源。
local WEAPON_NAMES = { [0] = "单发", "双发", "扇形散射" }
local BUCKET_COLLIDE_EXTRA  = 25 -- 子弹与油桶/敌机的命中判定半径（子弹半径+目标半径的简化值）
local PLAYER_HULL_MAX       = 3
local FX_DIR                = "Assets/Main/Sprites/STG/CombatFx/"
local GATE_SOUNDS = { hit = "STGGate/hit", upgrade = "STGGate/upgrade", positive = "STGGate/positive",
    gain = "STGGate/gain", loss = "STGGate/loss" }
local FX_LIFETIME           = 0.42
local MAX_COMBAT_FX         = 36
local MAX_FREE_COMBAT_FX    = 24
local BOSS_SHOT_WARNING     = 0.5
local BOSS_DEFEAT_DURATION  = 0.9

function UIPlaneBattleView:OnCreate()
    base.OnCreate(self)

    self.wingmanCount = 0
    self.wingmen = {}      -- PlaneUnit[]（kind=wingman）
    self.retiringWingmen = {} -- 已从编队移除、正在播放离场表现的僚机
    self.enemies = {}      -- PlaneUnit[]（kind=enemy/boss）
    self.gates = {}        -- GateComponent[]
    self.buckets = {}      -- BucketComponent[]
    self.laserObstacles = {} -- LaserObstacle[]
    self.isBattleOver = false
    self.isInLevelSelect = false
    self.battleTime = 0
    self.battleDuration = 0
    self.battleLevelName = nil
    self.lastHudSecond = -1
    self.wingmanFireTimer = 0
    self.primaryFireTimer = 0
    self.playerHull = PLAYER_HULL_MAX
    self.playerHullMax = PLAYER_HULL_MAX
    self.playerHitInvincible = 0
    self.combatFx = {}
    self.combatFxFree = {}
    self.bossDefeat = nil
    self.boss = nil
    self.bossWarningTimer = 0
    self.bossAimGo = nil
    self.bossAimLines = {}
    self.bossAttackGuide = nil
    self.spawnCursor = 1   -- 时间轴下一个待生成的索引（legacy 路径用）
    self.logic = nil       -- StgBattleLogic 实例（STG 路径）
    self.stgGates = {}     -- StgGate 实例列表（STG 路径的门）
    self.heroEscorts = {}
    self.isChoicePaused = false
    self.gateChoicePanel = nil

    self:_CreateBattleContentRoot()
    self.bgRenderer = StgBackgroundRenderer.New(self.backgroundRootTf)
    self:_CreatePlayerPlane()
    self.bulletPool = BulletPool.New(self:_GetUnitParent())
    self.secondaryWeapon = SecondaryWeapon.New(self:_GetUnitParent())
    -- BindCallback discards return values; this callback must stop the missile
    -- loop when a kill resets secondary weapons for the boss defeat sequence.
    self.secondaryHitCallback = function(...) return self:_OnSecondaryHit(...) end
    self.lastHudEnemyCount = -1

    self:_CreateHud()
    self.gateFeedback = GateFeedback.New(self.hudContentTf, function(t) self:_RequestHudFont(t) end)
    self.gateChoicePanel = GateChoicePanel.New(self.transform, function(t) self:_RequestHudFont(t) end, function(effectId)
        return self:_ApplyGateChoice(effectId)
    end, function()
        return self:_SkipGateChoice()
    end)
    self:_CreateGuide()
    self:_CreateBackButton()
    self:_BuildLevelSelectPanel()
end

function UIPlaneBattleView:OnEnable()
    base.OnEnable(self)
    self:ApplyUserData()
end

function UIPlaneBattleView:OnDestroy()
    self:_ClearBattleObjects()
    if self.formationPanel ~= nil then self.formationPanel:Delete() end
    if self.resultView ~= nil then self.resultView:Delete() end
    self.levelSelectGo, self.resultPanelGo = nil, nil
    self.resultView, self.battleStats = nil, nil
    self.formationPanel, self.battleTeam, self.heroEscorts = nil, nil, nil
    if self.secondaryWeapon ~= nil then self.secondaryWeapon:Delete() end
    self.secondaryWeapon, self.secondaryHitCallback = nil, nil
    if self.gateFeedback ~= nil then
        self.gateFeedback:Destroy()
        self.gateFeedback = nil
    end
    if self.gateChoicePanel ~= nil then
        self.gateChoicePanel:Destroy()
        self.gateChoicePanel = nil
    end
    if self.logic ~= nil then
        self.logic:Destroy()
        self.logic = nil
    end
    if self.bulletPool ~= nil then
        self.bulletPool:Clear()
        self.bulletPool = nil
    end
    if self.bgRenderer ~= nil then
        self.bgRenderer:Destroy()
        self.bgRenderer = nil
    end

    -- 关键：窗口关闭走的是对象池 SetActive(false)（GameObject 会被复用），不是真正 Destroy。
    -- 本模块的主机/HUD/引导/返回按钮/结算面板全部是 OnCreate 时运行时动态建的节点，
    -- 不在这里显式 Destroy 掉，下次 OnCreate 会在这些残留节点之上再叠一套新的——
    -- 尤其是 ResultPanel 挂着 raycastTarget=true 的全屏遮罩，残留在树里会挡住之后所有点击
    -- （表现就是"点跳过弹出结算面板后不管怎么点都没反应"，其实是上一局的旧遮罩挡在最上层）。
    if self.playerPlaneGo ~= nil and not IsNull(self.playerPlaneGo) then
        self.playerPlaneGo:Destroy()
    end
    if self.dragSurfaceGo ~= nil and not IsNull(self.dragSurfaceGo) then
        self.dragSurfaceGo:Destroy()
    end
    self.dragSurfaceGo = nil
    self.inputCanvas = nil
    if self.hudContentTf ~= nil and not IsNull(self.hudContentTf) then
        -- HudContent 本身是 prefab 节点要保留，只清空它下面运行时新增的子节点
        -- （关卡名/金币/跳过/敌方兵力/引导/返回按钮，全部是 OnCreate 时新建的）
        for i = self.hudContentTf.childCount - 1, 0, -1 do
            local child = self.hudContentTf:GetChild(i)
            if child ~= nil and not IsNull(child) then
                child.gameObject:Destroy()
            end
        end
    end
    if self.resultPanelGo ~= nil and not IsNull(self.resultPanelGo) then
        self.resultPanelGo:Destroy()
    end
    if self.levelSelectGo ~= nil and not IsNull(self.levelSelectGo) then
        self.levelSelectGo:Destroy()
    end
    -- BackgroundRoot 同样是 OnCreate 时建在 BattleContent（prefab 节点，会被池化复用）下的，
    -- 不显式销毁的话，下次 OnCreate 会再建一个，背景层就会一局叠一层
    if self.backgroundRootGo ~= nil and not IsNull(self.backgroundRootGo) then
        self.backgroundRootGo:Destroy()
    end

    self.playerPlaneGo = nil
    self.playerPlaneRt = nil
    self.playerPlaneImg = nil
    self.playerFlightVisual = nil
    self.primaryFireTimer = nil
    self.backgroundRootGo = nil
    self.backgroundRootTf = nil
    self.battleContentTf = nil
    self.hudContentTf = nil
    if self.hudTextMaterial ~= nil and not IsNull(self.hudTextMaterial) then
        CS.UnityEngine.Object.Destroy(self.hudTextMaterial)
    end
    self.hudTextMaterial = nil
    self.hudLevelNameText = nil
    self.hudGoldText = nil
    self.hudEnemyText = nil
    self.hudHullText = nil
    self.hudProgressRt = nil
    self.hudTimeText = nil
    self.hudTimedBuffText = nil
    self.hudTimedBuffKey = nil
    self.hudRouteText,self.hasRouteChoices = nil,nil
    self.battleDuration = nil
    self.battleLevelName = nil
    self.lastHudSecond = nil
    self.playerHull = nil
    self.playerHitInvincible = nil
    self.combatFx = nil
    self.combatFxFree = nil
    self.bossDefeat = nil
    self.boss = nil
    self.bossWarningTimer = nil
    self.bossAimGo = nil
    self.bossAimLines = nil
    self.bossAttackGuide = nil
    self.hudBossRoot = nil
    self.hudBossFillRt = nil
    self.hudBossFill = nil
    self.hudBossText = nil
    self.hudBossStatusText = nil
    self.hudBossShieldGo = nil
    self.hudBossShieldFillRt = nil
    self.hudBossShieldText = nil
    self.bossWarningGo = nil
    self.bossWarningText = nil
    self.bossWarningBg = nil
    self.guideGroupGo = nil
    self.resultPanelGo = nil
    self.resultTitleText = nil
    self.resultTimeText = nil
    self.resultWingmanText = nil
    self.resultBannerImg = nil
    self.resultNextBtnGo = nil
    self.levelSelectGo = nil
    self.levelListTf = nil
    self.selectGoldText = nil
    self.selectHeroNameText = nil
    self.selectHeroPassiveText = nil
    self.selectHeroAvatarImg = nil
    self.hudHeroNameText = nil
    self.hudHeroPassiveText = nil
    self.hudHeroAvatarImg = nil
    self.battleHero = nil
    self.playerHullMax = nil
    base.OnDestroy(self)
end

function UIPlaneBattleView:OnAddListener()
    base.OnAddListener(self)
    self:AddUIListener(EventId.PlaneGoldChanged, self._OnGoldChanged)
    self:AddUIListener(EventId.HeroDeployedChanged, self._OnHeroDeployedChanged)
end

function UIPlaneBattleView:OnRemoveListener()
    base.OnRemoveListener(self)
    self:RemoveUIListener(EventId.PlaneGoldChanged, self._OnGoldChanged)
    self:RemoveUIListener(EventId.HeroDeployedChanged, self._OnHeroDeployedChanged)
end

function UIPlaneBattleView:_OnHeroDeployedChanged()
    if self.isInLevelSelect then self:_RefreshHeroSelect() end
end

function UIPlaneBattleView:_OnGoldChanged(totalGold)
    if self.hudGoldText ~= nil and not IsNull(self.hudGoldText) then
        self.hudGoldText.text = tostring(totalGold)
    end
    if self.isInLevelSelect and self.formationPanel ~= nil then self.formationPanel:Refresh() end
end

function UIPlaneBattleView:_RefreshRouteHud(route)
    if self.hudRouteText == nil or IsNull(self.hudRouteText) then return end
    route = route or (self.logic and self.logic:GetRouteChoice()) or "balanced"
    self.hudRouteText.text = route=="balanced" and "路线：待选择"
        or ("路线："..GateBattleReport.RouteName(route).." · 已锁定")
    self.hudRouteText.color = route=="pierce" and Color(.78,.65,1,1) or Color(.5,1,.86,1)
    self.hudRouteText.gameObject:SetActive(self.hasRouteChoices==true)
end

function UIPlaneBattleView:_RefreshTimedBuffHud(buffId, remaining)
    if self.hudTimedBuffText == nil or IsNull(self.hudTimedBuffText) then return end
    local haste = self.logic ~= nil and self.logic:GetBuffRemaining("haste") or 0
    local freeze = self.logic ~= nil and self.logic:GetBuffRemaining("freeze") or 0
    local parts = {}
    if haste > 0 then table.insert(parts, string.format("速射 +60%%  %d秒", math.ceil(haste))) end
    if freeze > 0 then table.insert(parts, string.format("敌机冻结  %d秒", math.ceil(freeze))) end
    local text = table.concat(parts, "   ·   ")
    local colorKey = freeze > 0 and "freeze" or "haste"
    local active = #parts > 0
    local key = text .. "|" .. colorKey .. "|" .. tostring(active)
    if self.hudTimedBuffKey == key then return end
    self.hudTimedBuffKey = key
    self.hudTimedBuffText.text = text
    self.hudTimedBuffText.color = freeze > 0 and Color(0.75, 0.82, 1, 1) or Color(0.55, 0.92, 1, 1)
    self.hudTimedBuffText.gameObject:SetActive(active)
end

function UIPlaneBattleView:_LockBattleHero()
    local mgr = DataCenter.HeroDataManager
    local playerRules = nil
    if self.levelId ~= nil and CS.UnityEngine.Resources.Load("DataTables/" .. tostring(self.levelId), typeof(CS.UnityEngine.TextAsset)) ~= nil then
        local StgLevelConfig = require "Game.STG.DataCenter.StgLevelConfig"
        -- 编辑器保存后下一次进关重新读JSON，当前局使用锁定快照。
        StgLevelConfig.ClearCache(self.levelId)
        local cfg = StgLevelConfig.Load(self.levelId)
        playerRules = cfg and cfg.playerRules or nil
    end
    self.playerRules = playerRules or {}
    self.battleTeam = BattleHeroProfile.BuildFormation(DataCenter.PlaneBattleDataManager:GetFormation(), mgr, self.playerRules)
    self.battleHero = self.battleTeam.leader
    if self.playerFlightVisual ~= nil and self.battleHero.aircraft ~= nil then
        self.playerFlightVisual:SetAircraft(self.battleHero.aircraft.sprite)
    end
    self.playerHullMax = self.battleTeam.hullMax
    self.battleStats = { damage = {}, taken = {}, absorbed = {}, supplies = GateBattleReport.New() }
    self:_CreateHeroAircraft()
    self.heroCombat = HeroCombatController.New(self, function(t) self:_RequestHudFont(t) end)
    -- 武器摘要显示在技能栏背板之上；两者都不拦截战场拖动。
    if self.gateFeedback ~= nil then self.gateFeedback.go.transform:SetAsLastSibling() end
    self.playerPlaneGo:SetActive(true)
end

function UIPlaneBattleView:_RefreshBattleHeroHud()
    local hero = self.battleHero
    if hero == nil then return end
    if self.hudHeroNameText ~= nil and not IsNull(self.hudHeroNameText) then
        local alive = 0
        for _, s in ipairs(self.heroCombat and self.heroCombat.state.members or {}) do
            if not s.dead then alive = alive + 1 end
        end
        self.hudHeroNameText.text = hero.name .. " · 存活 " .. tostring(alive) .. "/" .. tostring(#self.battleTeam.members)
    end
    if self.hudHeroPassiveText ~= nil and not IsNull(self.hudHeroPassiveText) then
        self.hudHeroPassiveText.text = string.format("独立装甲 · 额外僚机 +%d", self.battleTeam.wingmanBonus)
    end
    if self.hudHeroAvatarImg ~= nil and not IsNull(self.hudHeroAvatarImg) and hero.avatar ~= "" then
        self.hudHeroAvatarImg:LoadSprite(hero.avatar)
    end
end

function UIPlaneBattleView:_RefreshHeroSelect()
    if self.formationPanel ~= nil then self.formationPanel:Refresh() end
end

--- 每次窗口打开（含首次创建）都会走这里，重新读取关卡数据、复位战斗状态。
--- 抽成独立方法的原因同 UIShipCabinDetailView：窗口已存在时重复 OpenWindow 只会
--- SetActive(true) 不会重新触发 OnCreate/OnEnable 的完整链路时，Ctrl 侧要能显式重调。
---
--- userdata 约定：
---   nil          → 打开选关界面（探险页签默认入口）
---   number       → 直接进入该关卡战斗
---   {levelId=N}  → 同上
function UIPlaneBattleView:ApplyUserData()
    local userData = self:GetUserData()
    local levelId = nil
    if type(userData) == "number" then
        levelId = userData
    elseif type(userData) == "table" then
        levelId = userData.levelId
    end

    self:_ClearBattleObjects()
    self.isBattleOver = false
    self.battleTime = 0
    self.wingmanFireTimer = 0
    self.playerHull = PLAYER_HULL_MAX
    self.playerHitInvincible = 0
    self.boss = nil
    self.bossWarningTimer = 0
    if self.bossWarningGo ~= nil and not IsNull(self.bossWarningGo) then
        self.bossWarningGo:SetActive(false)
    end
    self.spawnCursor = 1
    self.isChoicePaused = false
    if self.gateChoicePanel ~= nil then self.gateChoicePanel:Hide() end

    if levelId == nil then
        self:_ShowLevelSelect()
        return
    end

    self:_EnterLevel(levelId)
end

--- 进入指定关卡战斗（从选关界面点按钮 / ApplyUserData 直传关卡号 都走这里）
--- 选关传入的 id 是 aps_pve_level_old.id，与 LastZ JumpLevel 一致。
function UIPlaneBattleView:_EnterLevel(levelId)
    -- 重试/下一关等入口同样不能绕过主位校验。
    if DataCenter.PlaneBattleDataManager:GetFormation()[1] == 0 then
        self:_ShowLevelSelect()
        return
    end
    self.levelId = levelId
    self.levelMeta = self.ctrl:GetLevelMeta(levelId)
    self.battleLevelName = nil
    self.battleDuration = tonumber(self.levelMeta and self.levelMeta.duration) or 0
    self.lastHudSecond = -1
    self:_HideLevelSelect()

    -- 从选关再进关时，这里必须完整复位战斗状态
    self:_ClearBattleObjects()
    self.isBattleOver = false
    self.battleTime = 0
    self.wingmanFireTimer = 0
    self.playerPlaneRt.anchoredPosition = Vector2(0, PLANE_BOTTOM_Y)
    self:_LockBattleHero()
    self.playerHull = self.playerHullMax or PLAYER_HULL_MAX
    self.playerHitInvincible = 0
    self.spawnCursor = 1
    self._lastStgBattleGold = 0

    self:_HideResultPanel()
    self:_SetBattleHudVisible(true)
    self:_RefreshHudLevelName()
    self:_RefreshHudGold()
    self.lastHudEnemyCount = -1
    self:_RefreshHudEnemyCount()
    self:_RefreshHudHull()
    self.playerPlaneImg.color = Color(1, 1, 1, 1)
    if self.playerFlightVisual ~= nil then
        self.playerFlightVisual:Reset(self:GetPlayerPlanePos())
    end

    if self.guideGroupGo ~= nil and not IsNull(self.guideGroupGo) then
        self.guideGroupGo:SetActive(not guideShownInSession)
    end

    -- ★ 只走 STG 路径（编辑器时间轴 / 背景层 / farm_monster）
    if self:_TryStartStgBattle(levelId) then
        Logger.Log('#PlaneBattle# 进入关卡(STG) levelId=' .. tostring(levelId))
        return
    end

    Logger.LogError('#PlaneBattle# STG 关卡加载失败，不回退旧 PlaneSpawn_Config levelId=' .. tostring(levelId))
    UIUtil.ShowTips("关卡加载失败")
    self:_ShowLevelSelect()
end

--- ---------------------------------------------------------------
--- STG 路径：StgBattleLogic 驱动
--- ---------------------------------------------------------------

--- @return boolean 是否成功启动（false = old 表适配失败，走 legacy）
function UIPlaneBattleView:_TryStartStgBattle(levelId)
    if self.logic ~= nil then
        self.logic:Destroy()
        self.logic = nil
    end

    -- 未导出 JSON 的关卡正常走旧表，缺省资源不是运行错误。
    if CS.UnityEngine.Resources.Load("DataTables/" .. tostring(levelId), typeof(CS.UnityEngine.TextAsset)) == nil then
        return false
    end

    local logic = StgBattleLogic.New()
    logic:Init(self:_BuildStgCallbacks())

    -- StartLevel 内部 Load 失败会回调 OnLoadError；这里先试加载判断是否能进 STG
    local StgLevelConfig = require "Game.STG.DataCenter.StgLevelConfig"
    StgLevelConfig.ClearCache(levelId)
    local cfg = StgLevelConfig.Load(levelId)
    if cfg == nil then
        logic:Destroy()
        return false
    end

    self.logic = logic
    logic:StartLevel(levelId)
    return true
end

function UIPlaneBattleView:_BuildStgCallbacks()
    local view = self
    return {
        -- 关卡数据就绪：设置初始僚机（英雄加成仍走 HeroDataManager）
        OnLevelLoaded = function(cfg)
            view.gateTargetProgress = { enemy_count = { [""] = 0 }, bucket_damage = {} }
            view.battleLevelName = cfg.levelName
            view.battleDuration = tonumber(cfg.timeline and cfg.timeline.duration) or 0
            view.hasRouteChoices = false
            for _, event in ipairs(cfg.timeline and cfg.timeline.events or {}) do
                if event.routeChoice and event.routeChoice~="" then view.hasRouteChoices=true; break end
            end
            view:_RefreshRouteHud("balanced")
            view.lastHudSecond = -1
            view:_RefreshHudLevelName()
            view:_RefreshHudProgress()
            local baseWingman = tonumber(cfg.playerRules and cfg.playerRules.initialWingman) or 0
            -- 没有新规则时兼容旧 PlaneLevel_Config.base_wingman
            local levelMeta = view.ctrl:GetLevelMeta(view.levelId)
            if not (cfg.playerRules and cfg.playerRules.initialWingman ~= nil) and levelMeta ~= nil then
                baseWingman = tonumber(levelMeta.base_wingman) or 0
            end
            local heroTroopBonus = view.battleTeam and view.battleTeam.wingmanBonus or 0
            -- 初始编队也写入逻辑层，否则首次过门会用逻辑层的 0 覆盖画面编队。
            if view.logic ~= nil then
                view.logic:AddWingman(math.min(24, baseWingman + heroTroopBonus))
                view.logic:UpgradeWeapon(view.battleTeam and view.battleTeam.weaponLevel or 0)
            end
            view:_RefreshBattleHeroHud()

            -- 背景层：编辑器配的滚屏贴图带/散布装饰在这里接起来。
            -- 滚动速度读 basicScroll.baseSpeed（change_scroll_speed 时间轴事件目前 StgBattleLogic
            -- 未消费，等它支持动态调速后，这里改成读 logic 上的当前速度字段即可）
            if view.bgRenderer ~= nil then
                local scroll = cfg.basicScroll or {}
                local baseSpeed = (tonumber(scroll.baseSpeed) or 0)
                    * (tonumber(scroll.speedMultiplier) or 1)
                view.bgRenderer:Setup(cfg, function() return baseSpeed end)
                view:_BindDynamicUnitsToUnitLayer()

                -- [新增] MonsterManager2D（视野驱动刷怪调度层，参考 LastZ MonsterManager 的设计）
                -- 的怪物/门都挂在同一个 UnitLayer 根节点下，和波次生成的敌机、背景渲染器挂的单位
                -- 共用一层——对齐 LastZ 原版"怪物/门统一挂在一个父节点下"的思路，不新建专属节点。
                -- cfg.monsterBornIds 当前固定为空数组（见 StgLevelFromPve.BuildEmptyCfg 的说明），
                -- 这里只打通调用链路，不会产生双重刷怪。
                if view.logic ~= nil and view.logic.SetMonsterParent ~= nil then
                    view.logic:SetMonsterParent(view.bgRenderer:GetUnitRoot())
                end
            end
        end,

        -- 波次生成请求：创建敌机
        OnSpawnRequests = function(requests)
            view:_OnStgSpawnRequests(requests)
        end,

        -- Boss
        OnSpawnBoss = function(bossId)
            view:_OnStgSpawnBoss(bossId)
        end,

        -- 数字门掉落（drop_digital_gate 事件）
        OnDropDigitalGate = function(ev)
            view:_OnStgDropDigitalGate(ev)
        end,

        -- 机关（spawn_trap，含预摆的数字门）
        OnSpawnTrap = function(trapId, x, y)
            view:_OnStgSpawnTrap(trapId, x, y)
        end,

        -- 时间轴教学横幅：复用战斗提示层，持续时间由关卡编辑器配置。
        OnShowBanner = function(text, duration)
            if view.gateFeedback ~= nil and text ~= nil and text ~= "" then
                view.gateFeedback:ShowMessage("作战提示", text, Color(0.45, 0.9, 1, 1), duration)
            end
        end,

        OnEffectStarted = function()
            return GateBattleReport.Snapshot(view:_GetGateRewardState())
        end,
        OnEffectExecuted = function(id, before, source)
            if view.battleStats then
                GateBattleReport.Record(view.battleStats.supplies, id, before,
                    GateBattleReport.Snapshot(view:_GetGateRewardState()), source, view.battleTime)
            end
        end,
        -- 数值变化：逻辑侧是权威，View 同步表现
        OnWingmanCountChanged = function(count)
            view:_SetWingmanCount(count)
        end,
        OnWeaponChanged = function(level, before)
            view.gateFeedback:SetCount(view.displayLogicalCount or 0, level)
            if view.isResolvingGate then
                local title = level > before and "武器升级" or "武器已满级"
                local unlock = level > before and (level == 1 and " · 追踪导弹解锁" or " · 脉冲激光解锁") or ""
                view.gateFeedback:ShowMessage(title, WEAPON_NAMES[before] .. " → " .. WEAPON_NAMES[level] .. unlock)
                view:_PlayGatePulse(Color(0.5, 0.75, 1, 0.8))
                if level > before then view:_PlayWeaponUpgradeFx(level) end
            end
        end,
        OnRepairHull = function(amount)
            local before, affected = 0, 0
            for _, member in ipairs(view.heroCombat and view.heroCombat.state.members or {}) do
                before = before + (member.dead and 0 or member.hp)
                if not member.dead and member.hp < member.maxHp then affected = affected + 1 end
            end
            if view.heroCombat then view.heroCombat:Repair(math.max(0, math.floor(amount))) end
            view:_RefreshHudHull()
            if view.isResolvingGate then
                local after = 0
                for _, member in ipairs(view.heroCombat and view.heroCombat.state.members or {}) do
                    after = after + (member.dead and 0 or member.hp)
                end
                local title = after > before and "全队装甲修复" or "装甲完好 · 无需修复"
                view.gateFeedback:ShowMessage(title, string.format("%d 架修复 · 总装甲 %d → %d · 不复活阵亡机", after > before and affected or 0, before, after), Color(0.4, 1, 0.65, 1))
                view:_PlayGatePulse(Color(0.3, 1, 0.65, 0.8))
            end
        end,
        OnWeaponModeChanged = function(mode, before)
            local names = { spread = "标准弹", pierce = "穿透弹", homing = "追踪弹" }
            view.gateFeedback.weaponMode = mode
            view.gateFeedback:SetCount(view.displayLogicalCount or 0, view:_GetBattleWeaponLevel())
            if mode ~= before then
                view.gateFeedback:ShowMessage("武器流派已切换", names[before] .. " → " .. names[mode])
                view:_PlayWeaponUpgradeFx(view:_GetBattleWeaponLevel())
            end
        end,
        OnRouteChoiceChanged = function(route, before)
            view:_RefreshRouteHud(route)
            view.gateFeedback:ShowMessage("路线构筑已锁定", GateBattleReport.RouteName(before) .. " → " .. GateBattleReport.RouteName(route))
            view:_PlayGatePulse(route == "mass" and Color(0.4, 1, 0.8, 0.85) or Color(0.72, 0.45, 1, 0.85))
        end,
        OnTimedBuffChanged = function(buffId, remaining)
            view:_RefreshTimedBuffHud(buffId, remaining)
        end,
        OnCombatUpgradeChanged = function(kind, value, before)
            if kind == "heroSkillCooldown" and view.heroCombat then
                view.heroCombat:ApplySkillUpgrade(value)
            end
            if view.gateFeedback then
                local labels = { primary = "主炮强化", secondary = "副武器强化", heroSkillCooldown = "英雄技能强化" }
                local text = labels[kind] or "战斗强化"
                view.gateFeedback:ShowMessage(text .. " · 已部署", string.format("本局效果 %.0f%%", (value or 1) * 100), Color(0.55, 1, 0.78, 1))
                view:_PlayGatePulse(Color(0.55, 0.8, 1, 0.85))
            end
        end,
        OnHeroSkillCharge = function(slot, percent)
            return view.heroCombat ~= nil and view.heroCombat:ChargeSlot(slot, percent) or false
        end,
        OnGoldChanged = function(battleGold)
            -- logic.gold 是当局累计，存档是历史累计，这里加增量
            local mgr = DataCenter.PlaneBattleDataManager
            if mgr ~= nil then
                local last = view._lastStgBattleGold or 0
                local delta = battleGold - last
                if delta > 0 then
                    mgr:AddGold(delta)
                end
                view._lastStgBattleGold = battleGold
            end
        end,

        -- 结算
        OnBattleWin = function()
            view:_OnStgBattleEnd(true)
        end,
        OnBattleLose = function()
            view:_OnStgBattleEnd(false)
        end,

        -- 加载失败：非玩家操作导致，弹提示退出关卡，不写存档/不算败局
        OnLoadError = function(levelId)
            view:_OnStgLoadError(levelId)
        end,
    }
end

--- STG：批量生成敌机
function UIPlaneBattleView:_OnStgSpawnRequests(requests)
    if requests == nil then
        return
    end
    for _, r in ipairs(requests) do
        local x = (tonumber(r.x) or 0) * SCREEN_HALF_W
        local metaId = tonumber(r.metaId) or 8001
        local enemy = PlaneUnit.New(self:_GetUnitParent(), "enemy", metaId)
        local canvasTop = self.battleContentTf.rect.height
        if canvasTop <= 0 then canvasTop = 1625 end
        -- 保留生成器传来的编队纵深，出生点始终在实际屏幕上沿之外。
        enemy:SetLocalPos(x, canvasTop + 80 + ((tonumber(r.y) or 1700) - 1700))
        -- 覆盖模板血量/速度
        if r.hp ~= nil and r.hp > 0 then
            enemy.hp = r.hp
            enemy.maxHp = r.hp
        end
        if r.speed ~= nil and r.speed > 0 then
            enemy.speed = r.speed
        end
        enemy.spawnX = x
        enemy.stgTemplateId = r.templateId
        -- JSON entryPath.amplitude 控制横向掠过幅度；直线波次保持 0。
        enemy.swayAmplitude = r.entryPathType == "from_top_sine" and (tonumber(r.amplitude) or 0) or 0
        enemy.swayFrequency = 2
        enemy.swayPhase = 0
        enemy.fireInterval = tonumber(r.fireInterval) or 0
        enemy:ConfigureBehavior(r.behavior, canvasTop)
        if r.templateId == "w_elite_guard" then
            enemy.isElite = true
            self:_ShowBossWarning("精英拦截机")
            self:_PlayEnemySound("lock")
        end
        table.insert(self.enemies, enemy)
    end
end

--- STG：生成 Boss
function UIPlaneBattleView:_OnStgSpawnBoss(bossId)
    -- bossId 是字符串，查 bossConfigs 拿 prefabPath/totalHp；首期仍用 PlaneUnit 内置 9001
    local metaId = tonumber(bossId) or 9001
    local boss = PlaneUnit.New(self:_GetUnitParent(), "boss", metaId)
    boss:SetLocalPos(0, 1650)
    boss.spawnX = 0
    local cfg = self.logic and self.logic:GetConfig()
    local bossConfig = cfg and cfg.bossById[bossId]
    boss.hp = bossConfig and bossConfig.totalHp or boss.hp
    boss.maxHp = boss.hp
    boss.stationY = 1050
    boss.speed = 300
    boss.entryActive = true
    boss.entryImpactPlayed = false
    boss.entryBaseScale = 0.72
    boss.rt.localScale = Vector3(0.72, 0.72, 1)
    boss.bossConfig = bossConfig
    boss.phaseId = nil
    boss.rageShield = 0
    boss.rageShieldMax = 0
    if cfg and cfg.bossCounterplay then
        boss.counterMode = self.logic:GetWeaponMode()
        boss.counterLargeFormation = self.logic:GetWingmanCount() >= 12
    end
    self:_RefreshBossPhase(boss, true)
    self.boss = boss
    self:_ShowBossWarning(bossConfig and bossConfig.bossName or "首领来袭")
    self:_RefreshBossHud()
    table.insert(self.enemies, boss)
end

--- STG：掉落数字门（drop_digital_gate）
function UIPlaneBattleView:_OnStgDropDigitalGate(ev)
    local cfg = self.logic and self.logic:GetConfig()
    if cfg == nil then
        return
    end

    -- drop_digital_gate 引用 isReusableGateTemplate=true 的门模板
    local gateType = ev.gateType
    local templates = cfg.gateTemplates
    local trapConfig = nil
    for _, t in pairs(templates or {}) do
        if t.gateType == gateType then
            trapConfig = t
            break
        end
    end
    if trapConfig == nil then
        -- 没有可复用模板，按 gateType 造一个临时配置
        trapConfig = {
            trapId = "drop_gate_" .. tostring(ev.time),
            type = "digital_gate",
            gateType = gateType,
            paraEntries = {},
            paraEntriesRight = {},
            initialValue = 0,
            positionX = ev.positionX or 0,
            positionY = ev.positionY or SPAWN_TOP_Y,
        }
        Logger.Log('#PlaneBattle# drop_digital_gate 无模板，使用空区间表 gateType=' .. tostring(gateType))
    end

    local count = math.max(1, tonumber(ev.count) or 1)
    local xMin = ev.offsetXMin or 0
    local xMax = ev.offsetXMax or 0

    for i = 1, count do
        local t = trapConfig
        -- 复制模板的全部字段，避免新增的冷却、双门比例、资源路径等参数
        -- 在掉落门上丢失；只覆盖每个实例必须独立的 id/位置。
        local inst = {}
        for k, v in pairs(t) do inst[k] = v end
        inst.trapId = tostring(t.trapId or "drop_gate") .. "_" .. i
        inst.positionX = (count == 1) and (xMin + xMax) * 0.5
            or (xMin + (xMax - xMin) * (i - 1) / math.max(1, count - 1))
        inst.positionY = ev.positionY or SPAWN_TOP_Y
        self:_CreateStgGateVisual(inst)
    end
end

--- STG：spawn_trap（含预摆的数字门 / 油桶等）
function UIPlaneBattleView:_OnStgSpawnTrap(trapId, x, y)
    local cfg = self.logic and self.logic:GetConfig()
    if cfg == nil then
        return
    end
    local trapConfig = cfg.trapById[trapId]
    if trapConfig == nil then
        Logger.LogError('#PlaneBattle# trap 不存在 trapId=' .. tostring(trapId))
        return
    end

    -- 事件 position 覆盖配置 position
    if x ~= nil and y ~= nil and (x ~= 0 or y ~= 0) then
        trapConfig = self:_CloneTrapWithPos(trapConfig, x, y)
    end

    if trapConfig.type == "digital_gate" then
        self:_CreateStgGateVisual(trapConfig)
    elseif trapConfig.type == "destructible" then
        -- 油桶：复用旧 BucketComponent（para 传 hp）
        local px = (tonumber(trapConfig.positionX) or 0) * SCREEN_HALF_W
        local py = tonumber(trapConfig.positionY) or SPAWN_TOP_Y
        local bucket = BucketComponent.New(self:_GetUnitParent(), px, py, trapConfig.hp or 15, nil, trapConfig.trapId)
        table.insert(self.buckets, bucket)
    elseif trapConfig.type == "laser_gate" then
        local px = (tonumber(trapConfig.positionX) or 0) * SCREEN_HALF_W
        local py = tonumber(trapConfig.positionY) or SPAWN_TOP_Y
        local half = 33
        for _, unit in ipairs(self.heroEscorts or {}) do
            if not unit.isDead then half = math.max(half, math.abs(unit.formationOffset.x) + (unit.collideRadius or 24)) end
        end
        table.insert(self.laserObstacles, LaserObstacle.New(self:_GetUnitParent(), trapConfig, px, py, half))
    else
        Logger.Log('#PlaneBattle# 未处理的 trap type=' .. tostring(trapConfig.type))
    end
end

function UIPlaneBattleView:_CloneTrapWithPos(trapConfig, x, y)
    local c = {}
    for k, v in pairs(trapConfig) do c[k] = v end
    c.positionX = x
    c.positionY = y
    return c
end

--- 为 STG 数字门创建表现 + 逻辑实例
function UIPlaneBattleView:_CreateStgGateVisual(trapConfig)
    local gate = StgGateFactory.Create(trapConfig, self.logic)
    if gate == nil then
        return
    end

    -- 表现：用旧 GateComponent（贴图/文字/下落/触发检测）
    -- 文本由 gate:GetDisplayText() 提供；kind 按正负区分红蓝
    local px = (tonumber(trapConfig.positionX) or 0) * SCREEN_HALF_W
    local py = tonumber(trapConfig.positionY) or SPAWN_TOP_Y
    local displayText = gate:GetDisplayText()
    local kind = gate.gateType == "gate_duet" and "add"
        or (gate:IsPositive() and "add" or "subtract")

    local visual = GateComponent.New(self:_GetUnitParent(), px, py, displayText, nil, kind)
    visual.stgGate = gate  -- 挂上逻辑实例，Update 里结算用
    local progress = self.gateTargetProgress and self.gateTargetProgress[gate.unlockMode]
    if progress then gate:TryUnlock(progress[gate.unlockTargetId] or 0) end
    if gate:IsHeroChargeGate() then
        local slot = trapConfig.heroChargeSlot or 0
        visual.chargeTargetName = slot == 0 and "全队英雄" or ("位置" .. slot .. " · 空位")
        for _, hero in ipairs(self.battleTeam and self.battleTeam.members or {}) do
            if hero.slot == slot then
                visual.chargeTargetName = hero.name
                visual.chargeIconPath = hero.avatar
                break
            end
        end
    end
    visual:ConfigureStg(_RequestChineseFont)
    visual.onHitFeedback = function(component, index, event)
        self:_PlayGateSound(event)
        local card = component.cards[index]
        local gx, gy = component:GetLocalPos()
        local c = card.accent
        self:_SpawnCombatFx(event == "hit" and "impact.png" or "shield_hit.png",
            gx + card.rt.anchoredPosition.x, gy, event == "hit" and 48 or 145,
            Color(c.r, c.g, c.b, 0.85), event == "hit" and 0.12 or 0.32)
    end

    table.insert(self.gates, visual)
    table.insert(self.stgGates, gate)
end

function UIPlaneBattleView:_OnStgBattleEnd(isWin)
    self.isBattleOver = true
    if self.heroCombat then self.heroCombat:CancelPending() end
    if self.heroCombat then self.heroCombat:ClearDamageFeedback() end
    if self.secondaryWeapon ~= nil then self.secondaryWeapon:Reset() end
    self:_HideBossAim()
    if isWin then
        -- 通关：推进存档进度
        local mgr = DataCenter.PlaneBattleDataManager
        if mgr ~= nil then
            mgr:OnLevelPass(self.levelId, 50)
        end
        if self.bossDefeat == nil then
            self:_ShowResultPanel(true)
        end
    else
        self:_ShowResultPanel(false)
    end
end

--- 关卡配置/资源加载失败：不是玩家操作导致的败局，提示后直接退出，
--- 不弹败局结算面板、不写存档、不广播胜负事件
function UIPlaneBattleView:_OnStgLoadError(levelId)
    if self.isBattleOver then
        return
    end
    self.isBattleOver = true
    Logger.LogError('#PlaneBattle# 关卡加载失败 levelId=' .. tostring(levelId))
    UIUtil.ShowTips("关卡加载失败，请重试")
    self:_CloseSelf()
end

--- ---------------------------------------------------------------
--- Legacy 路径：旧 PlaneSpawn_Config 时间轴
--- ---------------------------------------------------------------

function UIPlaneBattleView:_StartLegacyBattle(levelId)
    local levelMeta = self.ctrl:GetLevelMeta(levelId)
    self.levelMeta = levelMeta
    self.timeline = self.ctrl:GetSpawnTimeline(levelId)

    self.wingmanCount = 0
    if levelMeta ~= nil then
        local baseWingman = tonumber(levelMeta.base_wingman) or 0
        local heroTroopBonus = self.battleTeam and self.battleTeam.wingmanBonus or 0
        self:_SetWingmanCount(baseWingman + heroTroopBonus)
    end
    self:_RefreshBattleHeroHud()
    -- 尚未导出 JSON 的旧关也沿用太空主题，战斗波次仍读它自己的旧表。
    local theme = require("Game.STG.DataCenter.StgLevelConfig").Load(1001)
    if theme ~= nil and self.bgRenderer ~= nil then
        local scroll = theme.basicScroll or {}
        local speed = (tonumber(scroll.baseSpeed) or 0) * (tonumber(scroll.speedMultiplier) or 1)
        self.bgRenderer:Setup(theme, function() return speed end)
    end
    if self.gateFeedback ~= nil then self.gateFeedback:SetCount(#self.wingmen, self.battleTeam.weaponLevel) end
end

--- ---------------------------------------------------------------
--- 节点搭建
--- ---------------------------------------------------------------

function UIPlaneBattleView:_CreateBattleContentRoot()
    self.battleContentTf = self.transform:Find("BattleContent")
    self.hudContentTf = self.transform:Find("HudContent")

    -- 背景根节点：SetSiblingIndex(0) 压到 BattleContent 的最底层，
    -- 保证主机/僚机/敌机/门/子弹（都是后创建的，sibling index 更大）永远画在背景之上
    local bgRootGo = GameObject("BackgroundRoot", RectTransform)
    bgRootGo.transform:SetParent(self.battleContentTf, false)
    local bgRootRt = bgRootGo:GetComponent(RectTransform)
    bgRootRt.anchorMin = Vector2(0, 0)
    bgRootRt.anchorMax = Vector2(1, 1)
    bgRootRt.offsetMin = Vector2(0, 0)
    bgRootRt.offsetMax = Vector2(0, 0)
    bgRootGo.transform:SetSiblingIndex(0)

    self.backgroundRootGo = bgRootGo
    self.backgroundRootTf = bgRootGo.transform

    -- 飞机周围和底部引导区也可起拖；放在表现节点下层，HUD 按钮仍优先接收输入。
    local dragGo = GameObject("BattleDragSurface", RectTransform)
    dragGo.transform:SetParent(self.battleContentTf, false)
    local dragRt = dragGo:GetComponent(RectTransform)
    dragRt.anchorMin, dragRt.anchorMax = Vector2(0, 0), Vector2(1, 1)
    dragRt.offsetMin, dragRt.offsetMax = Vector2(0, 0), Vector2(0, 0)
    local dragImg = dragGo:AddComponent(Image)
    dragImg.color = Color(1, 1, 1, 0)
    dragImg.raycastTarget = true
    self:_BindFlightInput(dragGo:GetOrAddComponent(UIEventTrigger))
    self.dragSurfaceGo = dragGo
    self.inputCanvas = dragGo:GetComponentInParent(typeof(CS.UnityEngine.Canvas)).rootCanvas
    local function layer(name)
        local go=GameObject(name,RectTransform)
        go.transform:SetParent(self.battleContentTf,false)
        local rt=go:GetComponent(RectTransform)
        rt.anchorMin,rt.anchorMax=Vector2(0,0),Vector2(1,1)
        rt.offsetMin,rt.offsetMax=Vector2(0,0),Vector2(0,0)
        return go.transform
    end
    self.combatFxRootTf=layer("CombatEffects")
    self.attackWarningRootTf=layer("AttackWarnings")
end

--- 动态单位父节点：优先挂到背景配置里的 unit 层，没有则退回 BattleContent。
function UIPlaneBattleView:_GetUnitParent()
    if self.bgRenderer ~= nil then
        local tf = self.bgRenderer:GetUnitRoot()
        if tf ~= nil and not IsNull(tf) then
            return tf
        end
    end
    return self.battleContentTf
end

--- 进关后把已创建的主机/子弹挂到单位层（OnCreate 时背景层尚未按关卡配置排好序）
function UIPlaneBattleView:_BindDynamicUnitsToUnitLayer()
    local parent = self:_GetUnitParent()
    if parent == nil or IsNull(parent) then
        return
    end
    if self.playerPlaneGo ~= nil and not IsNull(self.playerPlaneGo) then
        self.playerPlaneGo.transform:SetParent(parent, false)
    end
    if self.bulletPool ~= nil and self.bulletPool.SetParent ~= nil then
        self.bulletPool:SetParent(parent)
    end
end

--- 每帧结束固定单位层内的绘制优先级，新增敌机或复用爆炸不会盖住已有敌弹与航线预警。
--- 只排 UnitLayer 内部的节点；CombatEffects / AttackWarnings 固定在 BattleContent 下，
--- 整块画在 BackgroundRoot（含 UnitLayer）之上，不参与这里的排序。
function UIPlaneBattleView:_RefreshBattleDrawOrder()
    local unitParent = self:_GetUnitParent()
    if unitParent == nil or IsNull(unitParent) then return end
    local layers = {}
    local function add(tf)
        if tf ~= nil and not IsNull(tf) and tf:IsChildOf(unitParent) then
            layers[#layers + 1] = tf
        end
    end
    add(self.secondaryWeapon and self.secondaryWeapon.root and self.secondaryWeapon.root.transform)
    for _, laser in ipairs(self.laserObstacles or {}) do
        if laser.root and not IsNull(laser.root) then add(laser.root.transform) end
    end
    add(self.playerPlaneGo and self.playerPlaneGo.transform)
    for _, unit in ipairs(self.heroEscorts or {}) do if unit.go and not IsNull(unit.go) then add(unit.go.transform) end end
    for _, gate in ipairs(self.gates or {}) do if gate.go and not IsNull(gate.go) then add(gate.go.transform) end end
    add(self.bulletPool and self.bulletPool.enemyLayer)
    local count = #layers
    if count == 0 then return end
    -- 目标状态：这些节点按上面的顺序占据单位层最上面的 count 个 sibling（新生成的敌机/僚机在它们下面）。
    -- 已经满足时不改 sibling，避免静止弹幕也反复触发 Canvas 重建。
    local first = unitParent.childCount - count
    for i, tf in ipairs(layers) do
        if tf:GetSiblingIndex() ~= first + i - 1 then
            for _, layer in ipairs(layers) do layer:SetAsLastSibling() end
            return
        end
    end
end

--- 主机从屏幕下方起飞，在战斗区四向移动。
function UIPlaneBattleView:_CreatePlayerPlane()
    local go = GameObject("PlayerPlane", RectTransform)
    go.transform:SetParent(self:_GetUnitParent(), false)

    local rt = go:GetComponent(RectTransform)
    rt.anchorMin        = Vector2(0.5, 0)
    rt.anchorMax        = Vector2(0.5, 0)
    rt.pivot             = Vector2(0.5, 0.5)
    rt.anchoredPosition  = Vector2(0, PLANE_BOTTOM_Y)
    rt.sizeDelta         = PLANE_SIZE

    local img = go:AddComponent(Image)
    img.color = Color(1, 1, 1, 0)
    self.playerFlightVisual = FlightVisual.New(go.transform, PLANE_SIZE, "Assets/Main/Sprites/STG/SpaceRaid/player_blue.png", nil, true)

    self.playerPlaneGo = go
    self.playerPlaneRt = rt
    self.playerPlaneImg = self.playerFlightVisual.bodyImg

    self:_BindFlightInput(go:GetOrAddComponent(UIEventTrigger))
end

--- ---------------------------------------------------------------
--- 主机输入：鼠标/触屏与键盘共用位移、边界及扫掠碰撞。
--- ---------------------------------------------------------------

function UIPlaneBattleView:_BindFlightInput(trigger)
    -- 战场专用：按下即可进行小幅拖动，免去 UI 默认拖动阈值造成的起步死区。
    -- 不修改 EventSystem 的全局阈值，菜单和 HUD 按钮继续使用自己的点击行为。
    trigger.onPointerDown = function(data)
        if self:_CanMovePlayerPlane() then data.useDragThreshold = false end
    end
    trigger.onDrag = function(data) self:_OnDragPlayerPlane(data) end
end

function UIPlaneBattleView:_OnDragPlayerPlane(data)
    local scale = self.inputCanvas ~= nil and self.inputCanvas.scaleFactor or 1
    self:_MovePlayerPlane(data.delta.x / math.max(0.01, scale), data.delta.y / math.max(0.01, scale))
end

function UIPlaneBattleView:_CanMovePlayerPlane()
    return not (self.isBattleOver or self.isInLevelSelect or self.isChoicePaused or self.bossDefeat ~= nil)
        and CS.UnityEngine.Time.timeScale > 0 and self.playerPlaneRt ~= nil
end

function UIPlaneBattleView:_GetKeyboardMoveDirection()
    local input, key = CS.UnityEngine.Input, CS.UnityEngine.KeyCode
    local left = input.GetKey(key.A) or input.GetKey(key.LeftArrow)
    local right = input.GetKey(key.D) or input.GetKey(key.RightArrow)
    local up = input.GetKey(key.W) or input.GetKey(key.UpArrow)
    local down = input.GetKey(key.S) or input.GetKey(key.DownArrow)
    return (right and 1 or 0) - (left and 1 or 0), (up and 1 or 0) - (down and 1 or 0)
end

function UIPlaneBattleView:_UpdateKeyboardInput(dt)
    if dt <= 0 or not self:_CanMovePlayerPlane() or not CS.UnityEngine.Application.isFocused then return end
    -- 输入框正在编辑文字时，不把 WASD/方向键作为飞行输入。
    local events = CS.UnityEngine.EventSystems.EventSystem.current
    local selected = events and events.currentSelectedGameObject
    if selected ~= nil and not IsNull(selected) then
        local field = selected:GetComponent(typeof(CS.UnityEngine.UI.InputField))
        local tmpField = selected:GetComponent(typeof(CS.TMPro.TMP_InputField))
        if (field ~= nil and field.isFocused) or (tmpField ~= nil and tmpField.isFocused) then return end
    end
    local x, y = self:_GetKeyboardMoveDirection()
    local length = math.sqrt(x * x + y * y)
    if length == 0 then return end
    local input, key = CS.UnityEngine.Input, CS.UnityEngine.KeyCode
    local focused = input.GetKey(key.LeftShift) or input.GetKey(key.RightShift)
    local distance = KEYBOARD_MOVE_SPEED * (focused and KEYBOARD_FOCUS_SPEED or 1) * dt / length
    self:_MovePlayerPlane(x * distance, y * distance)
end

function UIPlaneBattleView:_MovePlayerPlane(dx, dy)
    if not self:_CanMovePlayerPlane() or (dx == 0 and dy == 0) then return end

    if not guideShownInSession then
        guideShownInSession = true
        self:_HideGuide()
    end

    local pos = self.playerPlaneRt.anchoredPosition
    local newX = pos.x + dx
    local newY = pos.y + dy
    local leftBound, rightBound, bottomBound, topBound = self:_GetPlayerMoveBounds()
    newX = math.max(leftBound, math.min(rightBound, newX))
    newY = math.max(bottomBound, math.min(topBound, newY))

    local previousHeroes
    if self.heroCombat ~= nil then
        previousHeroes = {}
        for _, member in ipairs(self.heroCombat.state.members) do
            local p = member.rt.anchoredPosition
            previousHeroes[member.hero.id] = { x = p.x, y = p.y }
        end
    end
    self.playerPlaneRt.anchoredPosition = Vector2(newX, newY)
    if self.secondaryWeapon ~= nil then self.secondaryWeapon:MoveEmitter(newX, newY) end
    -- EventSystem 的拖动可能晚于战斗 Update，同次输入同步编队并扫掠整段路径。
    self:_RefreshWingmanFormation()
    self:_CheckEnemyBulletHits(0, newX - pos.x, newY - pos.y, previousHeroes)
    if not self.isBattleOver then self:_UpdateLaserObstacles(0, previousHeroes) end
    if not self.isBattleOver then self:_UpdateGates(0, pos.x, pos.y) end
end

--- 主机可进入战场下方三分之二；满编仍需给顶部 HUD 预留安全距离。
function UIPlaneBattleView:_GetPlayerMoveBounds()
    local rect = self.battleContentTf.rect
    local halfWidth = math.min(SCREEN_HALF_W, rect.width * 0.5)
    local leftBound = math.max(-SAFE_HALF_WIDTH, -halfWidth + PLANE_SIZE.x * 0.5 + 12)
    local rightBound = math.min(SAFE_HALF_WIDTH, halfWidth - PLANE_SIZE.x * 0.5 - 12)
    local frontExtent = PLANE_SIZE.y * 0.5
    for _, unit in ipairs(self.heroEscorts or {}) do
        if not unit.isDead then
            local halfSize = unit.rt.sizeDelta * 0.5
            frontExtent = math.max(frontExtent, unit.formationOffset.y + halfSize.y)
        end
    end
    local supportOffset = #(self.heroEscorts or {}) > 0 and 165 or 0
    -- 提前预留满编增援空间，过门增员时不缩小活动区或把主机突然推回去。
    for _, off in ipairs(FormationLayout.GetOffsets(WINGMAN_MAX)) do
        frontExtent = math.max(frontExtent, off.y + supportOffset + 26)
    end
    local topBound = math.max(PLAYER_MIN_Y,
        math.min(rect.height * 2 / 3 - PLANE_SIZE.y * 0.5, rect.height - 380 - frontExtent))
    return leftBound, rightBound, PLAYER_MIN_Y, topBound
end

--- 供门/编队读取主机当前坐标
function UIPlaneBattleView:GetPlayerPlanePos()
    if self.playerPlaneRt == nil or IsNull(self.playerPlaneRt) then
        return 0, PLANE_BOTTOM_Y
    end
    local pos = self.playerPlaneRt.anchoredPosition
    return pos.x, pos.y
end

--- ---------------------------------------------------------------
--- 僚机编队
--- ---------------------------------------------------------------

function UIPlaneBattleView:_SetWingmanCount(count)
    local logicalCount = math.max(0, math.floor(count))
    local before = self.displayLogicalCount or 0
    self.displayLogicalCount = logicalCount
    local showUpgrade = self.isResolvingGate and logicalCount > before
    count = math.max(0, math.min(WINGMAN_MAX, math.floor(count)))
    local diff = count - #self.wingmen

    if diff > 0 then
        for _ = 1, diff do
            local wingman = PlaneUnit.New(self:_GetUnitParent(), "wingman")
            wingman.fireCd = (#self.wingmen % 3) * WINGMAN_FIRE_INTERVAL / 3
            wingman.flightVisual:SetSupportStyle()
            if showUpgrade then
                local index = #self.wingmen + 1
                local side = (index % 2 == 0) and -1 or 1
                local batch = math.floor((index - 1) / 2)
                wingman.flightVisual:PlayJoin(batch * 0.07, side)
            end
            table.insert(self.wingmen, wingman)
        end
    elseif diff < 0 then
        for _ = 1, -diff do
            local wingman = table.remove(self.wingmen)
            if wingman ~= nil then
                local x, y = wingman:GetLocalPos()
                if self.isResolvingGate and wingman.flightVisual ~= nil then
                    wingman.flightVisual:PlayLeave((#self.retiringWingmen % 3) * 0.055, ((#self.retiringWingmen % 2) == 0) and -1 or 1)
                    table.insert(self.retiringWingmen, wingman)
                    self:_SpawnCombatFx("explosion.png", x, y, 64, Color(1, 0.48, 0.25, 0.9), 0.32)
                else
                    wingman:Destroy()
                end
            end
        end
    end

    self.wingmanCount = #self.wingmen
    self:_RefreshWingmanFormation()
    if self.gateFeedback ~= nil then self.gateFeedback:SetCount(logicalCount) end
    EventManager:GetInstance():Broadcast(EventId.PlaneWingmanCountChanged, self.wingmanCount)
end

function UIPlaneBattleView:_RefreshWingmanFormation()
    local offsets = FormationLayout.GetOffsets(#self.wingmen)
    local px, py = self:GetPlayerPlanePos()
    local halfWidth = math.min(SCREEN_HALF_W, self.battleContentTf.rect.width * .5)
    local shift = FormationLayout.GetHorizontalShift(offsets, px, halfWidth - 28)
    for i, wingman in ipairs(self.wingmen) do
        local off = offsets[i]
        if off ~= nil then
            wingman:SetLocalPos(px + off.x + shift, py + off.y + (#(self.heroEscorts or {}) > 0 and 165 or 0))
        end
    end
    local heroOffsets, heroHalfWidth = {}, 0
    for _, unit in ipairs(self.heroEscorts or {}) do
        heroOffsets[#heroOffsets + 1] = unit.formationOffset
        heroHalfWidth = math.max(heroHalfWidth, unit.rt.sizeDelta.x * .5)
    end
    -- 靠边时护航队列向内收，保留机间距离；槽位保持稳定，减员不会突然换位。
    local heroShift = FormationLayout.GetHorizontalShift(heroOffsets, px, halfWidth - heroHalfWidth - 12)
    for _, unit in ipairs(self.heroEscorts or {}) do
        unit:SetLocalPos(px + unit.formationOffset.x + heroShift, py + unit.formationOffset.y)
    end
end

--- 英雄护航机不受数字门增减影响，装甲与技能由 HeroCombatController 管理。
function UIPlaneBattleView:_CreateHeroAircraft()
    local offsets = { [2] = Vector2(-120,70), [3] = Vector2(120,70),
        [4] = Vector2(-210,155), [5] = Vector2(210,155) }
    for _, hero in ipairs(self.battleTeam.members) do
        if hero.slot ~= 1 then
            local unit = PlaneUnit.New(self:_GetUnitParent(), "wingman", nil, hero.aircraft.sprite)
            unit.flightVisual:SetEscortStyle()
            unit.hero, unit.formationOffset = hero, offsets[hero.slot]
            unit.fireCd = (#self.heroEscorts % 3) * WINGMAN_FIRE_INTERVAL / 3
            unit.collideRadius = 24
            table.insert(self.heroEscorts, unit)
        end
    end
    self:_RefreshWingmanFormation()
end

--- ---------------------------------------------------------------
--- 主循环（挂在 UpdateManager 上，UIBaseContainer 检测到 self.Update 存在会自动接管）
--- ---------------------------------------------------------------

function UIPlaneBattleView:Update()
    if self.bossAudio then
        local paused = self.isChoicePaused or self.isInLevelSelect or (self.isBattleOver and not self.bossDefeat)
            or CS.UnityEngine.Time.deltaTime <= 0
        self.bossAudio:Update(paused,self.logic and self.logic:GetBuffRemaining("freeze") > 0)
    end
    -- 逻辑已结算也继续播放短暂的击毁演出，随后才打开结果面板。
    if self.bossDefeat ~= nil then
        self:_UpdateBossDefeat(CS.UnityEngine.Time.deltaTime)
        return
    end
    if self.isBattleOver or self.isInLevelSelect then
        return
    end

    -- 三选一奖励卡打开时只保留 UI 输入，战场、时间轴、子弹和临时增益全部暂停。
    if self.isChoicePaused then
        self:_RestoreBattleShakeOffset()
        return
    end

    local dt = CS.UnityEngine.Time.deltaTime
    self:_UpdateKeyboardInput(dt)
    if self.isBattleOver or self.isChoicePaused or self.bossDefeat ~= nil then return end
    self.battleTime = self.battleTime + dt
    self.heroCombat:Tick(dt)
    if self.isBattleOver or self.bossDefeat ~= nil then return end

    -- 背景滚动：放在 STG/Legacy 分支之外统一驱动。
    -- 旧表关卡已在启动时加载默认太空主题，仍走同一滚动更新。
    if self.bgRenderer ~= nil then
        self.bgRenderer:Update(dt)
    end

    self:_RefreshWingmanFormation()
    self:_UpdateFlightVisuals(dt)
    if self.gateFeedback ~= nil then self.gateFeedback:Update(dt) end
    self:_UpdateWingmanFire(dt)
    self:_UpdateBossPhase()
    self:_UpdateEnemies(dt)
    self:_UpdateBossCinematic(dt)
    self:_UpdateBattleShake(dt)
    self:_UpdateCombatFx(dt)
    self:_UpdateBossWarning(dt)
    self:_UpdateGates(dt)
    self:_UpdateLaserObstacles(dt)
    if self.isBattleOver then return end
    if self.isChoicePaused then return end
    self:_UpdateBuckets(dt)
    self.bulletPool:Update(dt, self.enemies)
    self:_CheckBulletCollisions()
    if self.bossDefeat ~= nil then return end
    local px, py = self:GetPlayerPlanePos()
    self.secondaryWeapon:Update(dt, self:_GetBattleWeaponLevel(),
        px, py, self.enemies, self.secondaryHitCallback)
    if self.bossDefeat ~= nil then return end
    self:_CheckEnemyBulletHits(dt)
    self:_RefreshHudEnemyCount()
    self:_RefreshBossHud()

    self:_RefreshHudProgress()

    if self.logic ~= nil then
        -- ★ STG 路径：时间轴/波次/结算由 StgBattleLogic 驱动
        self.logic:Update(dt)
    else
        -- Legacy 路径：旧 PlaneSpawn_Config 时间轴 + 超时判负
        self:_ConsumeSpawnTimeline()
        self:_CheckBattleEnd()
    end
    self:_RefreshBattleDrawOrder()
end

function UIPlaneBattleView:_UpdateFlightVisuals(dt)
    local haste = math.max(self.logic and self.logic:GetBuffRemaining("haste") or 0,
        self.heroCombat and self.heroCombat.state.hasteRemaining or 0)
    local weaponMode = self.logic and self.logic:GetWeaponMode() or "spread"
    local x, y = self:GetPlayerPlanePos()
    if self.playerFlightVisual ~= nil then
        self.playerFlightVisual:SetHaste(haste)
        self.playerFlightVisual:SetWeaponLevel(self:_GetBattleWeaponLevel())
        self.playerFlightVisual:SetWeaponMode(weaponMode)
        self.playerFlightVisual:Update(dt, x, self.battleTime, y)
    end
    for i, wingman in ipairs(self.wingmen) do
        if wingman.flightVisual ~= nil then
            wingman.flightVisual:SetHaste(haste)
            wingman.flightVisual:SetWeaponMode(weaponMode)
            wingman.flightVisual.phase = i * 0.7
            local wx, wy = wingman:GetLocalPos()
            wingman.flightVisual:Update(dt, wx, self.battleTime, wy)
        end
    end
    for i = #self.retiringWingmen, 1, -1 do
        local wingman = self.retiringWingmen[i]
        if wingman == nil or wingman.flightVisual == nil or wingman.flightVisual:IsLeaveDone() then
            if wingman ~= nil then wingman:Destroy() end
            table.remove(self.retiringWingmen, i)
        else
            local wx, wy = wingman:GetLocalPos()
            wingman.flightVisual:Update(dt, wx, self.battleTime, wy)
        end
    end
    for _, unit in ipairs(self.heroEscorts or {}) do
        if not unit.isDead then
            unit.flightVisual:SetHaste(haste)
            unit.flightVisual:SetWeaponMode(weaponMode)
            local x, y = unit:GetLocalPos()
            unit.flightVisual:SetWeaponLevel(self:_GetBattleWeaponLevel())
            unit.flightVisual:Update(dt,x,self.battleTime,y)
        end
    end
end

--- Boss 配置的 phases 以血量阈值划分；进入下一段时即时替换巡航和弹幕参数。
function UIPlaneBattleView:_UpdateBossPhase()
    if self.boss ~= nil and not self.boss.isDead then
        self:_RefreshBossPhase(self.boss, false)
    end
end

function UIPlaneBattleView:_RefreshBossPhase(boss, isInitial)
    local cfg = boss and boss.bossConfig
    local phases = cfg and cfg.phases
    if phases == nil or #phases == 0 then
        return
    end

    local ratio = math.max(0, (boss.hp or 0) / math.max(1, boss.maxHp or 1))
    local selected = phases[1]
    for _, phase in ipairs(phases) do
        -- 与关卡编辑器预览一致：血量降至阈值时，进入该阶段。
        if ratio <= (tonumber(phase.hpThreshold) or 1) then
            selected = phase
        end
    end
    if boss.phaseId == selected.phaseId then
        return
    end

    local previousPhase = boss.phaseId
    boss.phaseId = selected.phaseId
    boss:SetBossPhase(selected.phaseId)
    boss.movePattern = selected.movePattern
    boss.attackSkills, boss.attackSkillIndex, boss.volleyIndex = selected.skills, 1, 0
    self:_ConfigureBossAttack(boss)
    boss.swayAmplitude = selected.movePattern == "figure_eight" and 220
        or (selected.movePattern == "horizontal_patrol" and 150 or 0)
    boss.swayFrequency = selected.movePattern == "figure_eight" and 1.65 or 0.9
    boss.verticalSwayAmplitude = selected.movePattern == "figure_eight" and 58 or 0
    boss.fireTimer = 0
    boss.pendingShot = nil
    boss.attackRecovery = nil
    boss.cannonFireTime = 0
    self:_HideBossAim()

    if selected.phaseId >= 2 and boss.counterMode then
        if boss.counterMode == "homing" then boss.swayFrequency = boss.swayFrequency * 1.3 end
    end

    if not isInitial then
        if self.bossAudio then self.bossAudio:StopAll() end
        boss.phaseTransition = { age = 0, duration = 0.72, from = previousPhase, to = boss.phaseId }
        local x, y = boss:GetLocalPos()
        self:_SpawnCombatFx("pulse_ring.png", x, y, 300, BossPresentation.Color(boss.bossTheme.accent, .55), .4,
            {startScale = 1, endScale = .5})
        if selected.phaseId >= 2 and (boss.rageShield or 0) <= 0 then
            boss.rageShieldMax = math.max(180, math.floor((boss.maxHp or 1000) * 0.12))
            if boss.counterMode == "pierce" then boss.rageShieldMax = math.floor(boss.rageShieldMax * 1.6) end
            boss.rageShield = boss.rageShieldMax
            local counter = boss.counterMode == "pierce" and " · 穿透反制：强化护盾"
                or (boss.counterMode == "homing" and " · 追踪反制：高速横移" or "")
            if boss.counterLargeFormation then counter = counter .. " · 编队反制：弹幕加密" end
            self:_ShowBossPhaseNotice((cfg.bossName or "首领") .. "·狂暴阶段 · 护盾启动" .. counter)
            self:_SpawnCombatFx("shield_hit.png", x, y, 300, BossPresentation.Color(BossPresentation.Shield, .65), .75)
        else
            self:_ShowBossPhaseNotice((cfg.bossName or "首领") .. "·狂暴阶段")
        end
    end
end

function UIPlaneBattleView:_ConfigureBossAttack(boss)
    local skill = boss.attackSkills and boss.attackSkills[boss.attackSkillIndex or 1]
    boss.fireInterval = skill and tonumber(skill.interval) or 0
    boss.shotCount = skill and tonumber(skill.bulletCount) or 1
    if boss.phaseId >= 2 and boss.counterLargeFormation then boss.shotCount = math.min(15, boss.shotCount + 2) end
    boss.spreadAngle = skill and tonumber(skill.spreadAngle) or 0
    boss.attackPattern = skill and skill.skillId or "spread_shot"
    boss.burstCount = math.max(1, math.min(3, math.floor(tonumber(skill and skill.burstCount) or 1)))
    boss.burstInterval = math.max(.2, tonumber(skill and skill.burstInterval) or .4)
    boss.recoveryDuration = math.max(0, tonumber(skill and skill.recoveryDuration) or 0)
    boss.recoveryMultiplier = math.max(1, math.min(2, tonumber(skill and skill.recoveryMultiplier) or 1))
end

function UIPlaneBattleView:_UpdateBossCinematic(dt)
    local boss = self.boss
    if dt <= 0 or boss == nil or boss.isDead or boss.rt == nil or IsNull(boss.rt) then return end
    if self.logic and self.logic:GetBuffRemaining("freeze") > 0 then return end
    local theme = boss.bossTheme or BossPresentation.Get(boss.phaseId)
    if boss.entryActive then
        local _, y = boss:GetLocalPos()
        local progress = math.max(0, math.min(1, 1 - math.max(0, y - boss.stationY) / 600))
        boss.entryProgress = progress
        local scale = 0.72 + 0.28 * progress
        boss.rt.localScale = Vector3(scale, scale, 1)
        if boss.stationEntered then
            boss.entryActive = false
            boss.rt.localScale = Vector3.one
            if not boss.entryImpactPlayed then
                boss.entryImpactPlayed = true
                local x, y = boss:GetLocalPos()
                self:_SpawnCombatFx("pulse_ring.png", x, y, 240, BossPresentation.Color(theme.accent, .7), .55,
                    {startScale = .7, endScale = 1.8})
                self:_SpawnCombatFx("impact.png", x, y - 42, 150, BossPresentation.Color(theme.core, .8), .3)
                self:_StartBattleShake(5, .2)
                self:_PlayBossSound("entry")
            end
        end
    end
    local transition = boss.phaseTransition
    if transition ~= nil then
        transition.age = transition.age + dt
        local p = math.min(1, transition.age / transition.duration)
        local bump = math.sin(p * math.pi) * 0.22
        boss.rt.localScale = Vector3(1 + bump, 1 + bump, 1)
        if p >= .55 and not transition.released then
            transition.released = true
            local x, y = boss:GetLocalPos()
            self:_SpawnCombatFx("pulse_ring.png", x, y, 230, BossPresentation.Color(theme.accent, .8), .45,
                {startScale = .65, endScale = 1.8})
            self:_SpawnCombatFx("impact.png", x, y, 140, BossPresentation.Color(theme.core, .75), .24)
            self:_StartBattleShake(7, .26)
            self:_PlayBossSound("phase")
        end
        if p >= 1 then boss.phaseTransition = nil; boss.rt.localScale = Vector3.one end
    end
    local recovery = boss.attackRecovery
    if recovery and recovery.settle <= 0 and not recovery.announced then
        recovery.announced = true
        local x, y = boss:GetLocalPos()
        self:_SpawnCombatFx("pulse_ring.png", x, y, 210, Color(.45, 1, .65, .65), .42,
            { startScale = .85, endScale = 1.45 })
    end
end

-- Shake the shared battle container, never individual collision coordinates or HUD.
function UIPlaneBattleView:_StartBattleShake(strength, duration)
    if not self.battleContentTf or IsNull(self.battleContentTf) then return end
    local base = self.battleShake and self.battleShake.base or self.battleContentTf.anchoredPosition
    self.battleShake = {base = base, age = 0, strength = strength, duration = duration}
end

function UIPlaneBattleView:_RestoreBattleShakeOffset()
    if self.battleShake and self.battleContentTf and not IsNull(self.battleContentTf) then
        self.battleContentTf.anchoredPosition = self.battleShake.base
    end
end

function UIPlaneBattleView:_ResetBattleShake()
    self:_RestoreBattleShakeOffset()
    self.battleShake = nil
end

function UIPlaneBattleView:_UpdateBattleShake(dt)
    local shake = self.battleShake
    if not shake or dt <= 0 then return end
    if not self.battleContentTf or IsNull(self.battleContentTf) then self.battleShake = nil; return end
    shake.age = shake.age + dt
    if shake.age >= shake.duration then self:_ResetBattleShake(); return end
    local amplitude = shake.strength * (1 - shake.age / shake.duration) ^ 2
    self.battleContentTf.anchoredPosition = Vector2(shake.base.x + math.sin(shake.age * 97) * amplitude,
        shake.base.y + math.sin(shake.age * 131) * amplitude * .6)
end

--- ---------------------------------------------------------------
--- 主炮与僚机自动开火
--- ---------------------------------------------------------------

function UIPlaneBattleView:_UpdateWingmanFire(dt)
    if dt <= 0 then return end
    local level = self:_GetBattleWeaponLevel()
    local mode = self.logic and self.logic:GetWeaponMode() or "spread"
    if self.primaryWeaponMode ~= mode then
        self.primaryWeaponMode, self.primaryFireTimer, self.primaryBurstShot = mode, 0, false
    end
    local fireRate = self.heroCombat and self.heroCombat.state:GetFireRate() or 1
    if self.logic ~= nil then
        fireRate = math.max(fireRate, self.logic:GetFireRateMultiplier()) * self.logic:GetPrimaryFireRateMultiplier()
    end
    self.primaryFireTimer = (self.primaryFireTimer or 0) + dt * fireRate
    local interval = self:_GetPrimaryFireInterval(mode, level)
    self.primaryFireTimer = math.min(self.primaryFireTimer, .9)
    local volleys = 0
    while self.primaryFireTimer + 1e-7 >= interval and volleys < 3 do
        self.primaryFireTimer = math.max(0, self.primaryFireTimer - interval)
        local x, y = self:GetPlayerPlanePos()
        -- 不同节奏保持近似原始直击 DPS，穿透/追踪的战术收益来自轨迹。
        local damageScale = mode == "pierce" and interval / PRIMARY_FIRE_INTERVAL
            or (mode == "homing" and (.26 - .02 * math.min(2, level)) / PRIMARY_FIRE_INTERVAL or 1)
        if mode == "homing" then x = x + (self.primaryBurstShot and 12 or -12) end
        local primaryBoost = self.logic and self.logic:GetPrimaryDamageMultiplier() or 1
        self:_FirePlayerVolley(x, y + 46, PRIMARY_BULLET_DAMAGE * damageScale * primaryBoost, level, self.playerFlightVisual, true, self.battleHero.id)
        self.primaryBurstShot = mode == "homing" and not self.primaryBurstShot or false
        interval = self:_GetPrimaryFireInterval(mode, level)
        volleys = volleys + 1
    end

    -- 每架机保持原频率与伤害，分三相开火，避免所有炮口同帧闪亮。
    local function fireUnit(unit, damage, sourceId, phase)
        unit.fireCd = math.min((unit.fireCd or phase or 0) + dt * fireRate, WINGMAN_FIRE_INTERVAL * 3)
        while unit.fireCd >= WINGMAN_FIRE_INTERVAL do
            unit.fireCd = unit.fireCd - WINGMAN_FIRE_INTERVAL
            local x, y = unit:GetLocalPos()
            local primaryBoost = self.logic and self.logic:GetPrimaryDamageMultiplier() or 1
            self:_FirePlayerVolley(x,y+30,damage * primaryBoost,level,unit.flightVisual,false,sourceId)
        end
    end
    for i, unit in ipairs(self.heroEscorts or {}) do
        if not unit.isDead then
            fireUnit(unit,WINGMAN_BULLET_DAMAGE,unit.hero.id,((i-1)%3)*WINGMAN_FIRE_INTERVAL/3)
        end
    end
    local logicalCount = self.logic and self.logic:GetWingmanCount() or #self.wingmen
    local multiplier = #self.wingmen > 0 and math.max(1, math.min(24, logicalCount) / #self.wingmen) or 1
    for _, wingman in ipairs(self.wingmen) do
        fireUnit(wingman,WINGMAN_BULLET_DAMAGE * multiplier)
    end
end

function UIPlaneBattleView:_GetPrimaryFireInterval(mode, level)
    level = math.min(2, math.max(0, level or 0))
    if mode == "pierce" then return .4 - .025 * level end
    if mode == "homing" then return self.primaryBurstShot and .09 or (.43 - .04 * level) end
    return PRIMARY_FIRE_INTERVAL
end

function UIPlaneBattleView:_GetBattleWeaponLevel()
    if self.logic ~= nil then return self.logic:GetWeaponLevel() end
    return self.battleTeam and self.battleTeam.weaponLevel or 0
end

--- 主炮和英雄护航保留升级弹道；普通增援只发一颗，避免全编队铺满同一种散射。
function UIPlaneBattleView:_FirePlayerVolley(x, y, damage, level, visual, primary, sourceId)
    local fired = false
    local mode = self.logic and self.logic:GetWeaponMode() or "spread"
    local function fire(offset, velocity, ratio)
        local accepted = self.bulletPool:Fire(x + offset, y, 1, damage * ratio, "player", velocity, level, primary, sourceId, false, mode)
        fired = accepted or fired
    end
    if not primary and sourceId == nil then
        local ratio = mode == "pierce" and (1 + level * .25)
            or (mode == "homing" and (.9 + level * .22) or (1 + math.min(2, level) * .25))
        -- 原散射两发合计 1.3、三发合计 1.5，单发支援维持总直击伤害。
        if mode == "spread" and level == 1 then ratio = 1.3 end
        fire(0, 0, ratio)
    elseif mode == "pierce" then
        fire(0, 0, 1 + level * 0.25)
    elseif mode == "homing" then
        fire(0, 0, 0.9 + level * 0.22)
    elseif level == 1 then
        fire(-7, 0, 0.65)
        fire(7, 0, 0.65)
    elseif level >= 2 then
        for shot = -1, 1 do fire(shot * 7, shot * 180, 0.5) end
    else
        fire(0, 0, 1)
    end
    if fired and visual ~= nil then visual:PlayFire(level, mode) end
end

--- 副武器只打敌机，复用同一死亡结算，首领击毁后立即停下本帧副武器更新。
function UIPlaneBattleView:_OnSecondaryHit(target, damage, x, y, weaponKind)
    if target == nil or target.isDead or self.isBattleOver then return false end
    if self.logic ~= nil then damage = damage * self.logic:GetSecondaryDamageMultiplier() end
    local dead = self:_TakeBattleTargetDamage(target, damage, x, y)
    local actualDamage = self._lastDamageApplied or 0
    self:_RecordBattleDamage(target, actualDamage, self.battleHero and self.battleHero.id)
    if dead then
        self:_OnEnemyDead(target)
    elseif actualDamage > 0 and self.battleTime >= (target.nextImpactAt or 0) then
        self:_SpawnWeaponImpact(weaponKind or "missile", x, y)
        target.nextImpactAt = self.battleTime + 0.1
    end
    return self.bossDefeat ~= nil or self.isBattleOver
end

--- ---------------------------------------------------------------
--- 敌机/boss 推进
--- ---------------------------------------------------------------

function UIPlaneBattleView:_UpdateEnemies(dt)
    local freeze = self.logic and self.logic:GetBuffRemaining("freeze") or 0
    local i = 1
    while i <= #self.enemies do
        local enemy = self.enemies[i]
        -- 首领蓄力时锁定位置，预警线和随后发射的弹道保持一致。
        local frozen = freeze > 0
        if not frozen then
            enemy:Update(dt, enemy.pendingShot ~= nil or enemy.attackRecovery ~= nil or enemy.phaseTransition ~= nil)
            self:_UpdateEnemyFire(enemy, dt)
        end
        enemy:UpdateRoleVisual(frozen and 0 or dt)
        enemy:UpdateBossWeaponVisual(frozen and 0 or dt)
        if not frozen and enemy.enemyRole == "charger" and enemy.roleState then
            local phase=enemy.roleState.phase
            if phase=="warning" and not enemy.chargeWarningHeard then
                enemy.chargeWarningHeard=true
                self:_PlayEnemySound("lock")
            elseif phase=="charge" and not enemy.chargeLaunchHeard then
                enemy.chargeLaunchHeard=true
                self:_PlayEnemySound("charge")
            end
        end
        enemy:UpdateFreezeVisual(freeze, self.battleTime)
        local _, y = enemy:GetLocalPos()
        if y < BOTTOM_RECYCLE_Y then
            enemy:Destroy()
            table.remove(self.enemies, i)
        else
            i = i + 1
        end
    end
end

--- 敌方射击使用波次 JSON 的 behavior.fireInterval。
--- 敌弹使用独立阵营，由护盾命中检测消费。
function UIPlaneBattleView:_UpdateEnemyFire(enemy, dt)
    if dt <= 0 or enemy == nil or enemy.isDead or enemy.entryActive or enemy.phaseTransition ~= nil or (enemy.fireInterval or 0) <= 0 then
        return
    end
    local recovery = enemy.attackRecovery
    if recovery ~= nil then
        -- 先让最后一轮弹幕通过完整可移动区域，再提示集中输出。
        local settle = math.min(dt, recovery.settle)
        recovery.settle = recovery.settle - settle
        recovery.remaining = math.max(0, recovery.remaining - (dt - settle))
        if recovery.remaining <= 0 then enemy.attackRecovery = nil end
        return
    end
    local pending = enemy.pendingShot
    if pending ~= nil then
        pending.remaining = math.max(0, pending.remaining - dt)
        if enemy.kind == "boss" then
            local theme = pending.bossTheme or BossPresentation.Get(enemy.phaseId)
            for _, line in ipairs(self.bossAimLines) do
                line.img.color = BossPresentation.Color(theme.accent, 0.18 + 0.25 * (1 - pending.remaining / pending.duration))
            end
        else
            enemy:ShowAttackWarning(#pending.bullets, pending.spread, pending.y, 1 - pending.remaining / pending.duration, false, pending.bullets)
        end
        if pending.remaining <= 0 then
            if pending.fired == nil then
                pending.fired, pending.burstTimer = 0, 0
            else
                pending.burstTimer = pending.burstTimer - dt
            end
            while pending.burstTimer <= 1e-7 and pending.fired < pending.burstCount do
                self:_FireEnemyVolley(pending.x, pending.y, pending.count, pending.spread, pending)
                pending.fired = pending.fired + 1
                pending.burstTimer = pending.burstTimer + pending.burstInterval
                enemy:PlayAttackFire()
                if enemy.kind == "boss" then self:_PlayBossSound("volley") end
            end
            if pending.fired >= pending.burstCount then self:_FinishEnemyAttack(enemy, pending) end
        end
        return
    end
    local x, y = enemy:GetLocalPos()
    if y < 360 or y > math.min(1400, (enemy.canvasHeight or 1500) - 100) then
        return
    end
    if enemy.kind == "boss" and not enemy.stationEntered then
        return
    end
    enemy.fireTimer = (enemy.fireTimer or 0) + dt
    local count = math.max(1, math.min(15, enemy.shotCount or 1))
    local spread = math.max(0, math.min(140, enemy.spreadAngle or 0))
    local pattern = enemy.attackPattern or "spread_shot"
    local warning = enemy.kind == "boss" and math.min(BOSS_SHOT_WARNING, enemy.fireInterval * .5)
        or (enemy.warningDuration or .75)
    if pattern == "sweep_shot" or pattern == "gap_shot" then warning = math.max(1.1, warning) end
    if (enemy.kind == "boss" or enemy.enemyRole == "armored" or pattern == "aimed_shot" or pattern == "gap_shot" or pattern == "sweep_shot") and enemy.fireTimer >= math.max(0, enemy.fireInterval - warning) then
        local px, py = self:GetPlayerPlanePos()
        local left, right, bottom, top = self:_GetPlayerMoveBounds()
        local half = 50
        for _, hero in ipairs(self.heroEscorts or {}) do
            if not hero.isDead then half = math.max(half, math.abs(hero.formationOffset.x) + (hero.collideRadius or 24)) end
        end
        local shot = EnemyAttackPattern.Build(pattern, {x=x, y=y-28, count=count, spread=spread,
            playerX=px, playerY=py, halfWidth=math.min(SCREEN_HALF_W, self.battleContentTf.rect.width*.5),
            formationHalfWidth=half, left=left, right=right, bottom=bottom, top=top,
            index=math.floor((enemy.volleyIndex or 0)/math.max(1, #(enemy.attackSkills or {})))+1})
        shot.remaining, shot.duration = warning, warning
        shot.burstCount = enemy.kind == "boss" and (enemy.burstCount or 1) or 1
        shot.burstInterval = enemy.burstInterval or .4
        if enemy.kind == "boss" then shot.bossTheme = enemy.bossTheme or BossPresentation.Get(enemy.phaseId) end
        enemy.pendingShot = shot
        if enemy.kind == "boss" then
            self:_ShowBossAim(enemy.pendingShot)
            self:_PlayBossSound("charge")
        else
            enemy:ShowAttackWarning(#shot.bullets, spread, y - 28, 0, false, shot.bullets)
            self:_PlayEnemySound("lock")
        end
        return
    end
    if enemy.fireTimer < enemy.fireInterval then
        return
    end
    enemy.fireTimer = 0
    self:_FireEnemyVolley(x, y - 28, count, spread)
end

function UIPlaneBattleView:_FinishEnemyAttack(enemy, shot)
    enemy.pendingShot, enemy.fireTimer = nil, 0
    enemy.volleyIndex = (enemy.volleyIndex or 0) + 1
    if enemy.kind == "boss" then
        local duration = enemy.recoveryDuration or 0
        if duration > 0 then
            local _, _, bottom = self:_GetPlayerMoveBounds()
            local halfWidth = math.min(SCREEN_HALF_W, self.battleContentTf.rect.width * .5)
            local clearance = 0
            for _, b in ipairs(shot.bullets) do
                local travel = b.vy < 0 and math.max(0, (b.y - bottom + 50) / -b.vy)
                    or (halfWidth * 2 + 50) / math.max(1, math.abs(b.vx))
                clearance = math.max(clearance, travel)
            end
            enemy.attackRecovery = { settle = clearance + .15, remaining = duration,
                duration = duration, multiplier = enemy.recoveryMultiplier or 1 }
        end
        if enemy.attackSkills and #enemy.attackSkills > 1 then
            enemy.attackSkillIndex = (enemy.attackSkillIndex or 1) % #enemy.attackSkills + 1
            self:_ConfigureBossAttack(enemy)
        end
        self:_HideBossAim()
    else
        enemy:HideAttackWarning()
    end
end

function UIPlaneBattleView:_FireEnemyVolley(x, y, count, spread, snapshot)
    local attack = snapshot or EnemyAttackPattern.Build("spread_shot", {x=x, y=y, count=count, spread=spread})
    for _, b in ipairs(attack.bullets) do
        self.bulletPool:Fire(b.x, b.y, -1, 1, "enemy", b.vx, nil, nil, nil, nil, nil, b.vy, attack.bossTheme)
    end
end

--- 预警线只用一组可复用 UI 节点；无碰撞、无输入，顶端与实际弹幕出生点重合。
function UIPlaneBattleView:_ShowBossAim(shot)
    if self.bossAimGo == nil or IsNull(self.bossAimGo) then
        self.bossAimGo = GameObject("BossAttackWarning", RectTransform)
        self.bossAimGo.transform:SetParent(self.attackWarningRootTf or self.battleContentTf, false)
        local rt = self.bossAimGo:GetComponent(RectTransform)
        rt.anchorMin = Vector2(0.5, 0)
        rt.anchorMax = Vector2(0.5, 0)
        rt.sizeDelta = Vector2(0, 0)
    end
    self.bossAimGo:GetComponent(RectTransform).anchoredPosition = Vector2(shot.x, shot.y)
    self.bossAimGo:SetActive(true)
    for i, bullet in ipairs(shot.bullets) do
        local line = self.bossAimLines[i]
        if line == nil then
            local go = GameObject("AimLine" .. tostring(i), RectTransform)
            go.transform:SetParent(self.bossAimGo.transform, false)
            local rt = go:GetComponent(RectTransform)
            rt.anchorMin = Vector2(0.5, 0.5)
            rt.anchorMax = Vector2(0.5, 0.5)
            rt.pivot = Vector2(0.5, 1)
            local img = go:AddComponent(Image)
            img.raycastTarget = false
            line = { go = go, rt = rt, img = img }
            self.bossAimLines[i] = line
        end
        line.rt.anchoredPosition = Vector2(bullet.x-shot.x, bullet.y-shot.y)
        line.rt.sizeDelta = Vector2(3, bullet.length)
        line.rt.localRotation = CS.UnityEngine.Quaternion.Euler(0, 0, bullet.angle)
        line.img.color = BossPresentation.Color((shot.bossTheme or BossPresentation.Get()).accent, .18)
        line.go:SetActive(true)
    end
    for i = #shot.bullets + 1, #self.bossAimLines do
        self.bossAimLines[i].go:SetActive(false)
    end
    self:_ShowBossAttackGuide(shot)
end

-- Reuse a small guide; its bounds come from the same locked snapshot as the bullets.
function UIPlaneBattleView:_ShowBossAttackGuide(shot)
    if self.bossAttackGuide == nil then
        local guide = {}
        for _, name in ipairs({"Fill", "EdgeLeft", "EdgeRight", "Hint"}) do
            local go = GameObject("BossGuide" .. name, RectTransform)
            go.transform:SetParent(self.bossAimGo.transform, false)
            local rt = go:GetComponent(RectTransform)
            rt.anchorMin, rt.anchorMax = Vector2(.5, .5), Vector2(.5, .5)
            local part = { go = go, rt = rt }
            if name == "Hint" then
                part.text = go:AddComponent(TMPText)
                part.text.fontSize, part.text.alignment = 22, TMPAlign.Center
                part.text.raycastTarget, part.text.enableWordWrapping = false, false
                part.text.outlineWidth, part.text.outlineColor = .18, Color(0, 0, 0, 1)
                _RequestChineseFont(part.text)
            else
                part.img = go:AddComponent(Image)
                part.img.raycastTarget = false
            end
            guide[name] = part
        end
        self.bossAttackGuide = guide
    end
    local guide = self.bossAttackGuide
    local _, _, bottom = self:_GetPlayerMoveBounds()
    local halfWidth = math.min(SCREEN_HALF_W, self.battleContentTf.rect.width * .5)
    local gap, sweep = shot.pattern == "gap_shot", shot.pattern == "sweep_shot"
    for _, name in ipairs({"Fill", "EdgeLeft", "EdgeRight"}) do guide[name].go:SetActive(gap or sweep) end
    local hintX, hintY = 0, bottom + 150
    if gap or sweep then
        local left = gap and math.max(-halfWidth, shot.gapCenter - shot.gapHalfWidth) or -halfWidth
        local right = gap and math.min(halfWidth, shot.gapCenter + shot.gapHalfWidth) or halfWidth
        local y = gap and (shot.y + bottom) * .5 or shot.targetY
        local height = gap and math.max(1, shot.y - bottom) or 126
        local x, width = (left + right) * .5, right - left
        local color = gap and Color(.25, 1, .65, .065) or Color(1, .3, .18, .075)
        guide.Fill.rt.anchoredPosition = Vector2(x - shot.x, y - shot.y)
        guide.Fill.rt.sizeDelta, guide.Fill.img.color = Vector2(width, height), color
        for i, name in ipairs({"EdgeLeft", "EdgeRight"}) do
            local edge = guide[name]
            edge.rt.anchoredPosition = gap and Vector2((i == 1 and left or right) - shot.x, y - shot.y)
                or Vector2(-shot.x, y + (i == 1 and -1 or 1) * height * .5 - shot.y)
            edge.rt.sizeDelta = gap and Vector2(2, height) or Vector2(width, 2)
            edge.img.color = gap and Color(.25, 1, .65, .65) or Color(1, .4, .2, .65)
        end
        hintX, hintY = gap and x or 0, gap and bottom + 150 or shot.targetY + 100
    end
    guide.Hint.rt.anchoredPosition = Vector2(hintX - shot.x, hintY - shot.y)
    guide.Hint.rt.sizeDelta = Vector2(430, 38)
    guide.Hint.text.text = gap and "缺口弹幕 · 移入绿框" or (sweep and "横扫来袭 · 上下闪避" or "瞄准锁定 · 横向闪避")
    guide.Hint.text.color = gap and Color(.45, 1, .75, 1) or Color(1, .8, .45, 1)
end

function UIPlaneBattleView:_HideBossAim()
    if self.bossAimGo ~= nil and not IsNull(self.bossAimGo) then
        self.bossAimGo:SetActive(false)
    end
end

--- ---------------------------------------------------------------
--- 数字门推进 + 触发
--- ---------------------------------------------------------------

function UIPlaneBattleView:_PlayGatePulse(color)
    local px, py = self:GetPlayerPlanePos()
    self:_SpawnCombatFx("shield_hit.png", px, py + 25, 160, color, 0.35)
end

function UIPlaneBattleView:_PlayWeaponUpgradeFx(level)
    local px, py = self:GetPlayerPlanePos()
    self:_SpawnCombatFx("shield_hit.png", px, py + 28, 230, Color(0.35, 0.95, 1, 0.95), 0.58)
    self:_SpawnCombatFx("impact.png", px, py + 34, 125, Color(1, 0.82, 0.28, 0.95), 0.34)
    for _, unit in ipairs(self.wingmen or {}) do
        local x, y = unit:GetLocalPos()
        self:_SpawnCombatFx("shield_hit.png", x, y, 74, Color(0.4, 0.95, 1, 0.78), 0.3)
    end
    if self.secondaryWeapon ~= nil then self.secondaryWeapon:Reset() end
    self:_PlayGateSound("upgrade")
end

--- 所有门共用节流，散射/多机命中不会同帧叠加音效；仍走全局 Effect 音量/静音设置。
function UIPlaneBattleView:_PlayGateSound(event)
    local path = GATE_SOUNDS[event]
    if path == nil then return end
    self.gateSoundTimes = self.gateSoundTimes or {}
    local group = event == "hit" and "hit" or ((event == "gain" or event == "loss") and "pass" or "tier")
    local now = CS.UnityEngine.Time.realtimeSinceStartup
    local interval = group == "hit" and 0.12 or 0.25
    if now - (self.gateSoundTimes[group] or -math.huge) < interval then return end
    self.gateSoundTimes[group] = now
    CS.GameEntry.Sound:PlayEffect(path, false, group == "hit" and 0.24 or 0.55)
end

function UIPlaneBattleView:_PlayBossSound(event)
    if not self.bossAudio then self.bossAudio = BossAudio.New() end
    return self.bossAudio:Play(event)
end

-- Combat cues use the existing Effect group, respect its mute/volume, and never loop.
function UIPlaneBattleView:_PlayEnemySound(event)
    local paths={light=SoundAssets.STG_EnemyLightDown,heavy=SoundAssets.STG_EnemyHeavyDown,
        charge_down=SoundAssets.STG_EnemyChargeDown,lock=SoundAssets.STG_EnemyLock,charge=SoundAssets.STG_EnemyCharge}
    local path=paths[event]
    if not path then return end
    local group=(event=="lock" or event=="charge") and "warning" or "death"
    local now=CS.UnityEngine.Time.realtimeSinceStartup
    self.enemySoundTimes=self.enemySoundTimes or {}
    if now-(self.enemySoundTimes[group] or -math.huge)<(group=="warning" and .28 or .12) then return end
    self.enemySoundTimes[group]=now
    local id=CS.GameEntry.Sound:PlayEffect(path,false,group=="warning" and .32 or .42)
    self.enemySoundIds=self.enemySoundIds or {}
    table.insert(self.enemySoundIds,id)
    if #self.enemySoundIds>16 then CS.GameEntry.Sound:StopSound(table.remove(self.enemySoundIds,1)) end
end

--- 返回主机即将经过的数字门选择预览；只做表现，不提前执行门效果。
function UIPlaneBattleView:_GetGatePreview(gate)
    if gate == nil then return nil end
    local _, gateY = gate:GetLocalPos()
    local _, playerY = self:GetPlayerPlanePos()
    local distance = gateY - playerY
    if distance < -80 or distance > 430 then return nil end
    -- 旧版表驱动的阈值门没有 StgGate 逻辑对象，也必须提前说明后果。
    if gate.stgGate == nil then
        local current = tonumber(self.wingmanCount) or 0
        if gate.kind == "lock" then
            local required = tonumber(gate.threshold) or 0
            local enough = current >= required
            local color = enough and Color(0.35, 1, 0.65, 1) or Color(1, 0.72, 0.3, 1)
            return enough and "编队达标 · 可通过" or string.format("编队不足 · 还差 %d 架", required - current),
                enough and "保持航线通过检查门" or "优先选择增援门，当前穿过将判负",
                color, "legacy-lock:" .. tostring(required) .. ":" .. tostring(current), 820
        end
        local text = gate.legacyText ~= nil and tostring(gate.legacyText.text or "") or ""
        local negative = gate.kind == "subtract" or string.find(text, "-", 1, true) ~= nil
        local x = gate:GetLocalPos()
        local leftSide = x < 0
        return negative and "危险门 · 需要避开" or "数字门 · 可获得增援",
            negative and "向另一侧移动，避免编队损失" or "保持航线通过，领取当前奖励",
            negative and Color(1, 0.42, 0.28, 1) or Color(0.35, 0.92, 1, 1),
            "legacy:" .. tostring(gate.kind) .. ":" .. text, nil,
            { left = { state = negative and (leftSide and "bad" or "good") or (leftSide and "good" or "neutral"), text = negative and (leftSide and "危险" or "推荐") or (leftSide and "通过" or "观察") }, right = { state = negative and (leftSide and "good" or "bad") or (leftSide and "neutral" or "good"), text = negative and (leftSide and "推荐" or "危险") or (leftSide and "观察" or "通过") }, recommended = negative and (leftSide and "right" or "left") or (leftSide and "left" or "right") }
    end
    local g = gate.stgGate
    if g:IsChoiceGate() then
        local choiceEffects = require("Game.STG.Trigger.StgTriggerEnum").EffectTable
        local routeChoice = true
        for _, id in ipairs(g:GetChoicePool()) do
            if not choiceEffects[id] or choiceEffects[id].type ~= 100 then routeChoice = false end
        end
        if routeChoice then
            return "航线构筑 · 三选一", "穿门后选择编队、穿透或追踪航线", Color(0.55, 0.82, 1, 1), "route-choice:" .. tostring(g.trapConfig.trapId), nil
        end
        return "战术补给 · 三选一", "穿门后暂停战场，选择一项临时增益", Color(0.55, 0.82, 1, 1), "choice:" .. tostring(g.trapConfig.trapId), nil
    end
    if not g:IsUnlocked() then
        local progress, required = g:GetUnlockProgress()
        return "目标门 · 尚未解锁", string.format("%s %.0f / %.0f · 解锁后穿门领取",
            g.unlockMode == "bucket_damage" and "目标伤害" or "敌机击破", progress, required),
            Color(.65, .78, .95, 1), "locked:" .. tostring(g) .. ":" .. progress, nil
    end
    if g:IsHeroChargeGate() then
        return "英雄技能充能", string.format("%s · 通过充能 %.0f%%", gate.chargeTargetName or "英雄", g.trapConfig.heroChargePercent),
            Color(.8, .7, 1, 1), "hero-charge:" .. tostring(g), nil
    end
    local TriggerEnum = require "Game.STG.Trigger.StgTriggerEnum"
    local EffectTable = TriggerEnum.EffectTable
    local function effectText(effectId)
        local meta = effectId ~= nil and EffectTable[effectId] or nil
        if meta == nil then return "待计算" end
        local reward = GateRewardPreview.Build(meta, self:_GetGateRewardState())
        return reward.available and (reward.title .. " " .. reward.value) or (reward.title .. " · " .. reward.button)
    end
    if g.gateType == "gate_duet" then
        local left = (g.leftValue or 0) < 0 and string.format("%+d 僚机", g.leftValue) or effectText(g.leftEffectId)
        local right = (g.rightValue or 0) < 0 and string.format("%+d 僚机", g.rightValue) or effectText(g.rightEffectId)
        local leftColor = (g.leftValue or 0) < 0 and Color(1, 0.42, 0.28, 1) or Color(0.35, 0.92, 1, 1)
        local rightColor = (g.rightValue or 0) < 0 and Color(1, 0.42, 0.28, 1) or Color(0.35, 0.92, 1, 1)
        local ls, rs = gate:GetStgSideState(true), gate:GetStgSideState(false)
        local leftState = ls.negative and "bad" or "good"
        local rightState = rs.negative and "bad" or "good"
        local recommended = (ls.negative and not rs.negative) and "right" or ((rs.negative and not ls.negative) and "left" or "both")
        return "左右选边 · 左 " .. left .. " / 右 " .. right,
            "向左飞：" .. left .. "　向右飞：" .. right,
            leftColor, "duet:" .. tostring(g.leftValue) .. ":" .. tostring(g.rightValue) .. ":" .. left .. ":" .. right, nil,
            { left = { state = leftState, text = left }, right = { state = rightState, text = right }, recommended = recommended }
    end
    local text = effectText(g.effectId)
    local negative = (g.value or 0) < 0 or (EffectTable[g.effectId] ~= nil and EffectTable[g.effectId].type == TriggerEnum.Type.RemoveWingman)
    local color = negative and Color(1, 0.42, 0.28, 1) or Color(0.35, 0.92, 1, 1)
    if g.gateType == "gate_step" then
        return "火力充能 · 当前 " .. tostring(math.floor(g.accumulatedDamage or 0)), "通过后领取：" .. text, Color(0.65, 0.72, 1, 1), "step:" .. tostring(g.accumulatedDamage) .. ":" .. text, nil,
            { left = { state = "neutral", text = "保持航线" }, right = { state = "neutral", text = "保持航线" }, recommended = "both" }
    end
    local gx = gate:GetLocalPos()
    local centered = math.abs(gx) < 40
    local leftSide = gx < 0
    local guide
    if centered then
        guide = { left = { state = negative and "bad" or "good", text = negative and "危险" or "通过" },
            right = { state = negative and "bad" or "good", text = negative and "危险" or "通过" }, recommended = "both" }
    elseif negative then
        guide = { left = { state = leftSide and "bad" or "good", text = leftSide and "危险" or "推荐" },
            right = { state = leftSide and "good" or "bad", text = leftSide and "推荐" or "危险" },
            recommended = leftSide and "right" or "left" }
    else
        guide = { left = { state = leftSide and "good" or "neutral", text = leftSide and "通过" or "观察" },
            right = { state = leftSide and "neutral" or "good", text = leftSide and "观察" or "通过" },
            recommended = leftSide and "left" or "right" }
    end
    return negative and "危险门 · 选择后会减员" or "数字门 · 选择奖励", "通过后领取：" .. text, color, "gate:" .. tostring(g.value) .. ":" .. text, nil, guide
end

function UIPlaneBattleView:_GetGateRewardState()
    local heroState = self.heroCombat and self.heroCombat.state
    return {
        gold = self.logic and self.logic:GetGold() or 0,
        weaponLevel = self:_GetBattleWeaponLevel(),
        weaponMode = self.logic and self.logic:GetWeaponMode() or "spread",
        routeChoice = self.logic and self.logic:GetRouteChoice() or "balanced",
        wingmanCount = self.logic and self.logic:GetWingmanCount() or #self.wingmen,
        members = heroState and heroState.members or {},
        primaryMultiplier = self.logic and self.logic:GetPrimaryDamageMultiplier() or 1,
        secondaryMultiplier = self.logic and self.logic:GetSecondaryDamageMultiplier() or 1,
        heroSkillCooldownMultiplier = self.logic and self.logic:GetHeroSkillCooldownMultiplier() or 1,
        hasteRemaining = math.max(self.logic and self.logic:GetBuffRemaining("haste") or 0,
            heroState and heroState.hasteRemaining or 0),
        freezeRemaining = self.logic and self.logic:GetBuffRemaining("freeze") or 0,
    }
end

function UIPlaneBattleView:_ResumeGateChoice()
    self.isChoicePaused = false
    if self.bossAudio then self.bossAudio:Update(false,self.logic and self.logic:GetBuffRemaining("freeze") > 0) end
    self.gateChoicePanel:Hide()
    -- A bullet waiting at the plane must not cause unavoidable damage on menu dismissal.
    for _, member in ipairs(self.heroCombat and self.heroCombat.state.members or {}) do
        if not member.dead then member.invincible = math.max(member.invincible or 0, 0.6) end
    end
end

function UIPlaneBattleView:_SkipGateChoice()
    if not self.isChoicePaused or self.logic == nil or self.logic.pendingGateChoices == nil then return false end
    local TriggerEnum = require "Game.STG.Trigger.StgTriggerEnum"
    local state = self:_GetGateRewardState()
    for _, id in ipairs(self.logic.pendingGateChoices) do
        if GateRewardPreview.Build(TriggerEnum.EffectTable[id], state).available then return false end
    end
    if not self.logic:SkipGateChoice() then return false end
    self:_ResumeGateChoice()
    self.gateFeedback:ShowMessage("继续作战", "补给均无收益，本次未领取额外增益")
    return true
end

function UIPlaneBattleView:_ApplyGateChoice(effectId)
    if not self.isChoicePaused or self.logic == nil then return false end
    local TriggerEnum = require "Game.STG.Trigger.StgTriggerEnum"
    local preview = GateRewardPreview.Build(TriggerEnum.EffectTable[effectId], self:_GetGateRewardState())
    if not preview.available then return false end
    local before = self.logic:GetWingmanCount()
    self.isResolvingGate = true
    local ok = self.logic:ResolveGateChoice(effectId)
    self.isResolvingGate = false
    if not ok then return false end
    self:_ResumeGateChoice()
    local meta = TriggerEnum.EffectTable[effectId]
    if ok and meta ~= nil and self.gateFeedback ~= nil then
        self.gateFeedback:ShowMessage(preview.title .. " · 已部署", preview.receipt, Color(0.45, 1, 0.78, 1))
        self:_PlayGatePulse(Color(0.45, 1, 0.78, 0.85))
        self:_PlayGateSound("gain")
        local after = self.logic:GetWingmanCount()
        if after ~= before then self.gateFeedback:Show(before, after) end
    end
    return ok
end

function UIPlaneBattleView:_OpenGateChoice(gate)
    local ids = gate and gate.stgGate and gate.stgGate:GetChoicePool() or {}
    local TriggerEnum = require "Game.STG.Trigger.StgTriggerEnum"
    if self.isChoicePaused or self.gateChoicePanel == nil or self.logic == nil then return false end
    if not self.logic:BeginGateChoice(ids) then
        Logger.LogError("#STG# 三选一配置无效，需要3个不同且存在的 effectId")
        return false
    end
    self.isChoicePaused = self.gateChoicePanel:Show(self.logic.pendingGateChoices, TriggerEnum.EffectTable, self:_GetGateRewardState())
    if self.isChoicePaused and self.bossAudio then self.bossAudio:Update(true,false) end
    if not self.isChoicePaused then self.logic:SkipGateChoice() end
    return self.isChoicePaused
end

function UIPlaneBattleView:_UpdateGates(dt, previousPlayerX, previousPlayerY)
    local px, py = self:GetPlayerPlanePos()
    local i = 1
    local previewGate, previewDistance = nil, math.huge
    while i <= #self.gates do
        local gate = self.gates[i]
        if gate.kind == "lock" then gate:RefreshThresholdDisplay(self.wingmanCount) end
        gate:Update(dt)

        if not gate.hasTriggered then
            local _, gateY = gate:GetLocalPos()
            local distance = gateY - py
            if distance >= -80 and distance < previewDistance then
                previewGate, previewDistance = gate, distance
            end
        end

        local passed, passX = gate:CheckTrigger(px, py, previousPlayerX, previousPlayerY)
        if passed then
            local before = self.logic and self.logic:GetWingmanCount() or #self.wingmen
            local resolved, negative = true, gate.kind == "subtract"
            self.isResolvingGate = true
            if gate.stgGate ~= nil then
                -- ★ STG 门：逻辑实例结算（内部走 StgBattleLogic:ExecuteEffect）
                local isLeft = gate:IsLeftAt(passX)
                negative = gate:GetStgSideState(isLeft).negative
                resolved = gate.stgGate:OnPass(isLeft)
                if resolved == "choice" then
                    self:_OpenGateChoice(gate)
                end
            elseif gate.kind == "lock" then
                -- Legacy 锁定门
                if self.wingmanCount >= (gate.threshold or 0) then
                    Logger.Log('#PlaneBattle# 通过锁定门 threshold=' .. tostring(gate.threshold) .. ' wingmanCount=' .. tostring(self.wingmanCount))
                else
                    self.isResolvingGate = false
                    if self.logic ~= nil then self.logic:Lose() else self:_OnBattleLose() end
                    return
                end
            else
                -- Legacy buff 门
                self:_ExecuteTrigger(gate.triggerMeta)
            end
            self.isResolvingGate = false
            if resolved and resolved ~= "choice" and gate.kind ~= "lock" then self:_PlayGateSound(negative and "loss" or "gain") end
            local after = self.logic and self.logic:GetWingmanCount() or #self.wingmen
            if after ~= before and self.gateFeedback ~= nil then
                self.gateFeedback:Show(before, after)
                local color = after > before and Color(0.3, 0.95, 1, 0.75) or Color(1, 0.4, 0.2, 0.7)
                self:_SpawnCombatFx("shield_hit.png", px, py + 25, 160, color, 0.35)
            end
            -- 已结算的门立即回收，避免停留在编队上遮挡收益表现。
            gate:Destroy()
            table.remove(self.gates, i)
            if self.isChoicePaused then
                self.gateFeedback:HidePreview()
                return
            end
        elseif gate:IsOutOfBounds(BOTTOM_RECYCLE_Y) then
            gate:Destroy()
            table.remove(self.gates, i)
        else
            i = i + 1
        end
    end
    if self.gateFeedback ~= nil then
        if previewGate ~= nil then
            local title, detail, color, key, positionY, routeGuide = self:_GetGatePreview(previewGate)
            if title ~= nil then self.gateFeedback:ShowPreview(title, detail, color, key, positionY, routeGuide)
            else self.gateFeedback:HidePreview() end
        else
            self.gateFeedback:HidePreview()
        end
    end
end

function UIPlaneBattleView:_RecordGateTargetProgress(mode, targetId, delta)
    if self.gateTargetProgress == nil then
        self.gateTargetProgress = { enemy_count = { [""] = 0 }, bucket_damage = {} }
    end
    local bucket = self.gateTargetProgress[mode]
    if bucket == nil then bucket = {}; self.gateTargetProgress[mode] = bucket end
    bucket[targetId] = (bucket[targetId] or 0) + math.max(0, tonumber(delta) or 0)
    for _, visual in ipairs(self.gates or {}) do
        local g = visual.stgGate
        if g ~= nil and not g:IsUnlocked() and g.unlockMode == mode then
            if mode == "bucket_damage" then g:OnTargetBucketAttacked(targetId, bucket[targetId] or 0)
            elseif g.unlockTargetId == "" or g.unlockTargetId == targetId then g:TryUnlock(bucket[g.unlockTargetId] or 0) end
            visual:RefreshStgDisplay()
            if g:IsUnlocked() then
                visual:RefreshStgLayout()
                visual:ShowUnlocked()
                self:_PlayGateSound("upgrade")
                local gx, gy = visual:GetLocalPos()
                self:_SpawnCombatFx("shield_hit.png", gx, gy, 180, Color(0.35, 0.8, 1, 0.9), 0.45)
            end
        end
    end
end

--- ---------------------------------------------------------------
--- 油桶推进（血量由子弹碰撞判定处理，见 _CheckBulletCollisions）
--- ---------------------------------------------------------------

function UIPlaneBattleView:_UpdateBuckets(dt)
    local i = 1
    while i <= #self.buckets do
        local bucket = self.buckets[i]
        bucket:Update(dt)

        if bucket.isDead then
            self:_ExecuteTrigger(bucket.triggerMeta)
            bucket:Destroy()
            table.remove(self.buckets, i)
        elseif bucket:IsOutOfBounds(BOTTOM_RECYCLE_Y) then
            bucket:Destroy()
            table.remove(self.buckets, i)
        else
            i = i + 1
        end
    end
end

function UIPlaneBattleView:_UpdateLaserObstacles(dt, previousHeroes)
    local members = self.heroCombat and self.heroCombat.state.members or {}
    local i = 1
    while i <= #(self.laserObstacles or {}) do
        local laser = self.laserObstacles[i]
        local function damage(member, amount)
            if self.heroCombat ~= nil and not self.isBattleOver then self.heroCombat:Damage(member.hero.id, amount) end
        end
        if previousHeroes then laser:CheckHits(members, damage, previousHeroes) end
        local out = laser:Update(dt, members, damage)
        if out then laser:Destroy(); table.remove(self.laserObstacles, i) else i = i + 1 end
        if self.isBattleOver then return end
    end
end

--- ---------------------------------------------------------------
--- 子弹碰撞判定（圆形距离，僚机子弹只打敌机/boss/油桶）
--- ---------------------------------------------------------------

function UIPlaneBattleView:_CheckBulletCollisions()
    local bullets = self.bulletPool:GetActiveList()
    if #bullets == 0 then
        return
    end

    -- 向上飞的子弹先经过下方门，再到敌机；按门高度排序避免同时命中多个门。
    self:_CheckBulletsAgainstGates(bullets)

    -- 敌机/boss
    -- 死亡回调会从 enemies 中移除目标，倒序遍历避免跳过相邻敌机。
    for enemyIndex = #self.enemies, 1, -1 do
        local enemy = self.enemies[enemyIndex]
        if not enemy.isDead then
            self:_CheckBulletsAgainstTarget(bullets, enemy, function(dead)
                if dead then
                    self:_OnEnemyDead(enemy)
                end
            end)
            if self.bossDefeat ~= nil then return end
        end
    end

    -- 油桶
    for _, bucket in ipairs(self.buckets) do
        if not bucket.isDead then
            self:_CheckBulletsAgainstTarget(bullets, bucket)
        end
    end
end

function UIPlaneBattleView:_CheckBulletsAgainstGates(bullets)
    local sorted = {}
    for _, gate in ipairs(self.gates) do
        if gate.stgGate ~= nil and not gate.hasTriggered then table.insert(sorted, gate) end
    end
    table.sort(sorted, function(a, b)
        local _, ay = a:GetLocalPos()
        local _, by = b:GetLocalPos()
        return ay < by
    end)
    local i = 1
    while i <= #bullets do
        local bullet, hit = bullets[i], false
        if bullet.faction ~= "enemy" then
            for _, gate in ipairs(sorted) do
                if not bullet.heroSkill and gate:TryHitBullet(bullet) then hit = true; break end
            end
        end
        if hit then self.bulletPool:Remove(bullet) else i = i + 1 end
    end
end

--- 每架英雄机独立装甲和短暂无敌，碰撞使用相对扫掠线段。
function UIPlaneBattleView:_CheckEnemyBulletHits(dt, moveX, moveY, previousHeroes)
    if self.heroCombat ~= nil then self.heroCombat:CheckEnemyBullets(moveX, moveY, previousHeroes) end
end

function UIPlaneBattleView:_CheckBulletsAgainstTarget(bullets, target, onHit)
    local tx, ty = target:GetLocalPos()
    local radius = (target.collideRadius or 35) + BUCKET_COLLIDE_EXTRA

    local i = 1
    while i <= #bullets do
        local b = bullets[i]
        if b.faction == "enemy" or (b.hitTargets and b.hitTargets[target]) then
            i = i + 1
        else
            local pos = b.rt.anchoredPosition
            local dx = pos.x - tx
            local dy = pos.y - ty
            if (dx * dx + dy * dy) <= (radius * radius) then
                local dead = self:_TakeBattleTargetDamage(target, b.damage, pos.x, pos.y)
                local actualDamage = self._lastDamageApplied or 0
                self:_RecordBattleDamage(target, actualDamage, b.sourceId)
                -- 同一目标密集命中合并火花，避免多僚机射击时遮住敌机。
                if not dead and actualDamage > 0 and target.kind ~= nil and self.battleTime >= (target.nextImpactAt or 0) then
                    self:_SpawnWeaponImpact(b.heroSkill and "skill" or b.weaponMode, pos.x, pos.y)
                    target.nextImpactAt = self.battleTime + 0.08
                end
                if b.hitTargets then b.hitTargets[target] = true end
                b.remainingHits = (b.remainingHits or 1) - 1
                if b.remainingHits <= 0 then self.bulletPool:Remove(b) else i = i + 1 end
                if onHit ~= nil then
                    onHit(dead)
                end
                if dead then
                    return
                end
            else
                i = i + 1
            end
        end
    end
end

--- 仅计敌机/Boss 实际扣血，溢出伤害、油桶、数字门不计入英雄输出。
function UIPlaneBattleView:_DamageFromHeroSkill(target, damage, sourceId, x, y)
    if target==nil or target.isDead or self.isBattleOver then return end
    local dead = self:_TakeBattleTargetDamage(target, damage, x, y)
    self:_RecordBattleDamage(target, self._lastDamageApplied or 0, sourceId)
    if dead then
        self:_OnEnemyDead(target)
    elseif (self._lastDamageApplied or 0) > 0 then
        self:_SpawnWeaponImpact("skill",x,y)
    end
end

--- Boss 狂暴阶段的额外护盾。护盾吸收伤害但不改变 Boss 血条，破盾时给出一次冲击反馈。
function UIPlaneBattleView:_TakeBattleTargetDamage(target, damage, x, y)
    self._lastDamageApplied = 0
    if target == nil or target.isDead then return true end
    damage = math.max(0, tonumber(damage) or 0)
    local recovery = target.kind == "boss" and target.attackRecovery
    if recovery and recovery.settle <= 0 and recovery.remaining > 0 then
        damage = damage * recovery.multiplier
    end
    if target.kind == "boss" and (target.rageShield or 0) > 0 then
        local absorbed = math.min(target.rageShield, damage)
        target.rageShield = target.rageShield - absorbed
        damage = damage - absorbed
        if self.battleTime >= (target.nextShieldFxAt or 0) then
            local bx, by = target:GetLocalPos()
            self:_SpawnCombatFx("shield_hit.png", x or bx, y or by, 115, BossPresentation.Color(BossPresentation.Shield, .9), .18)
            target.nextShieldFxAt = self.battleTime + 0.1
        end
        if target.rageShield <= 0 then
            self:_PlayBossSound("shield_break")
            local bx, by = target:GetLocalPos()
            self:_ShowBossPhaseNotice("狂暴护盾已击破", BossPresentation.Shield)
            self:_SpawnCombatFx("pulse_ring.png", bx, by, 260, BossPresentation.Color(BossPresentation.Shield, .85), .5,
                {startScale = .8, endScale = 1.6})
        end
        if damage <= 0 then return false end
    end
    local beforeHp = math.max(0, target.hp or 0)
    self._lastDamageApplied = math.min(beforeHp, damage)
    local dead = target:TakeDamage(damage)
    if target.bucketId ~= nil and target.bucketId ~= "" then
        self:_RecordGateTargetProgress("bucket_damage", target.bucketId, math.min(beforeHp, damage))
    end
    return dead
end

function UIPlaneBattleView:_RecordBattleDamage(target, damage, sourceId)
    if self.battleStats == nil or (target.kind ~= "enemy" and target.kind ~= "boss") then return end
    local amount = math.max(0,damage or 0) -- 调用者传入命中前血量封顶的实际扣血，击杀后 HP 已为 0。
    local key = sourceId or "reinforcement"
    self.battleStats.damage[key] = (self.battleStats.damage[key] or 0) + amount
end

function UIPlaneBattleView:_OnEnemyDead(enemy)
    for i, e in ipairs(self.enemies) do
        if e == enemy then
            if enemy.kind == "enemy" then
                self:_RecordGateTargetProgress("enemy_count", "", 1)
                if enemy.stgTemplateId ~= nil and enemy.stgTemplateId ~= "" then
                    self:_RecordGateTargetProgress("enemy_count", enemy.stgTemplateId, 1)
                end
            end
            local x, y = enemy:GetLocalPos()
            self:_SpawnEnemyDefeatFx(enemy,x,y)
            self:_SpawnGoldFlyup(x, y)
            if enemy.kind == "boss" then
                self:_HideBossAim()
                self:_BeginBossDefeat(x, y)
                self.boss = nil
                self:_RefreshBossHud()
                if self.logic ~= nil then
                    self.logic:OnBossDefeated()
                else
                    self:_OnBattleWin()
                end
            end
            enemy:Destroy()
            table.remove(self.enemies, i)
            return
        end
    end
end

function UIPlaneBattleView:_SpawnEnemyDefeatFx(enemy,x,y)
    local profile=EnemyRolePresentation.Get(enemy.enemyRole)
    local heavy=enemy.enemyRole=="armored" or enemy.kind=="boss"
    local size=profile and profile.deathSize or (heavy and 250 or 115)
    local c=profile and profile.deathColor or {1,.8,.4}
    if profile then self:_PlayEnemySound(profile.deathSound) end
    -- 死亡结算立即完成；池中的闪光、火团和余烬在目标销毁后独立播放。
    self:_SpawnCombatFx("impact.png",x,y,size*.65,Color(1,.92,.68,1),.12,
        {startScale=.7,endScale=1.25,fadePower=2})
    self:_SpawnCombatFx("explosion.png",x,y,size,Color(1,c[2],c[3],1),heavy and .46 or .3,
        {delay=.035,startScale=.35,endScale=1.1,fadeIn=.025})
    self:_SpawnCombatFx("explosion.png",x,y+10,size*.8,Color(.24,.28,.34,.3),heavy and .65 or .4,
        {delay=.16,startScale=.65,endScale=1.35,fadeIn=.1})
    if heavy then
        self:_SpawnCombatFx("pulse_ring.png",x,y,size*1.25,Color(1,.65,.2,.6),.4,
            {delay=.04,startScale=.25,endScale=1.25,fadePower=2})
        for i,offset in ipairs({{-30,15},{30,-10}}) do
            self:_SpawnCombatFx("explosion.png",x+offset[1],y+offset[2],size*.5,Color(1,.85,.5,1),.3,
                {delay=.1+i*.065,startScale=.35,endScale=1.15})
        end
    end
    local count=heavy and 4 or 2
    for i=1,count do
        local fx=self:_AcquireCombatFx(FX_DIR.."energy_bolt.png",x,y,enemy.enemyRole=="swarm" and 18 or 28,Color(c[1],c[2],c[3],.9),.35,false)
        if fx then
            fx.animation={startScale=1,endScale=.35,width=.4}
            local angle=i/count*math.pi*2
            fx.vx,fx.vy=math.cos(angle)*150,math.sin(angle)*150
            if enemy.enemyRole=="charger" then fx.vy=160;fx.vx=(i==1 and -1 or 1)*80 end
            fx.spin=i%2==0 and 240 or -240
        end
    end
end

--- 同一目标仍共享命中节流；每种弹道只用少量局部节点，避免覆盖数字门和敌弹。
function UIPlaneBattleView:_SpawnWeaponImpact(kind,x,y)
    if kind=="missile" or kind=="homing" then
        local size=kind=="missile" and 76 or 52
        self:_SpawnCombatFx("explosion.png",x,y,size,Color(1,.85,.5,.9),.22,
            {startScale=.35,endScale=1.1,fadePower=1.5})
        self:_SpawnCombatFx("impact.png",x,y,size*.7,Color(1,.95,.75,1),.1,
            {startScale=.8,endScale=1.1,fadePower=2})
    elseif kind=="pierce" or kind=="skill" then
        self:_SpawnCombatFx("energy_bolt.png",x,y,kind=="skill" and 110 or 82,Color(1,.85,.4,.9),.16,
            {width=.2,startScale=.8,endScale=1.25,fadePower=2})
        self:_SpawnCombatFx("impact.png",x,y,46,Color(1,.95,.75,1),.12,
            {width=1.4,height=.65,startScale=.65,endScale=1.15})
    elseif kind=="laser" then
        self:_SpawnCombatFx("impact.png",x,y,45,Color(.45,.9,1,.95),.12,
            {width=1.35,height=.65,startScale=.7,endScale=1.1})
    else
        self:_SpawnCombatFx("impact.png",x,y,44,Color(1,.88,.5,.95),.14,
            {startScale=.65,endScale=1.1,fadePower=1.5})
    end
end

function UIPlaneBattleView:_BeginBossDefeat(x, y)
    self:_ResetBattleShake()
    self:_PlayBossSound("defeat")
    self.bossDefeat = { age = 0, nextBurst = 1, x = x, y = y }
    if self.secondaryWeapon ~= nil then self.secondaryWeapon:Reset() end
    self.bulletPool:Clear()
    self.bossWarningTimer = 0
    if self.bossWarningGo ~= nil and not IsNull(self.bossWarningGo) then
        self.bossWarningGo:SetActive(false)
    end
end

function UIPlaneBattleView:_UpdateBossDefeat(dt)
    local defeat = self.bossDefeat
    if defeat == nil or dt <= 0 then return end
    defeat.age = defeat.age + dt
    self:_UpdateCombatFx(dt)
    if self.bgRenderer ~= nil then self.bgRenderer:Update(dt * 0.25) end
    local bursts = { { 0.12, -62, 30 }, { 0.27, 58, -14 }, { 0.43, -20, -42 }, { 0.58, 12, 20 } }
    while defeat.nextBurst <= #bursts and defeat.age >= bursts[defeat.nextBurst][1] do
        local burst = bursts[defeat.nextBurst]
        self:_SpawnCombatFx("explosion.png", defeat.x + burst[2], defeat.y + burst[3], 150, Color(1, 1, 1, 1))
        defeat.nextBurst = defeat.nextBurst + 1
    end
    if defeat.age >= BOSS_DEFEAT_DURATION then
        self.bossDefeat = nil
        if self.isBattleOver then self:_ShowResultPanel(true) end
    end
    self:_RefreshBattleDrawOrder()
end

--- 击毁反馈中的金币只做表现，实际金币结算仍由 StgBattleLogic → OnGoldChanged 管理。
function UIPlaneBattleView:_SpawnGoldFlyup(x, y)
    self:_AcquireCombatFx(RES_DIR .. "PlaneBattle_gold.png", x, y, 38, Color(1, 0.85, 0.2, 1), 0.62, true)
end

--- 同贴图节点回池，命中火花、爆炸和金币共享数量上限，不参与碰撞或输入。
function UIPlaneBattleView:_AcquireCombatFx(path, x, y, size, color, lifetime, gold)
    if self.battleContentTf == nil or #self.combatFx >= MAX_COMBAT_FX then return end
    local fx
    for i = #self.combatFxFree, 1, -1 do
        local candidate = self.combatFxFree[i]
        if IsNull(candidate.go) then
            table.remove(self.combatFxFree, i)
        elseif candidate.path == path then
            fx = table.remove(self.combatFxFree, i)
            break
        end
    end
    if fx == nil then
        local go = GameObject("CombatFx", RectTransform)
        go.transform:SetParent(self.combatFxRootTf or self.battleContentTf, false)
        local rt = go:GetComponent(RectTransform)
        rt.anchorMin = Vector2(0.5, 0)
        rt.anchorMax = Vector2(0.5, 0)
        rt.pivot = Vector2(0.5, 0.5)
        local img = go:AddComponent(Image)
        img.raycastTarget = false
        img:LoadSprite(path)
        fx = { go = go, rt = rt, img = img, path = path }
    end
    fx.age, fx.lifetime, fx.size = 0, lifetime, size
    fx.vx,fx.vy,fx.spin=nil,nil,nil
    fx.animation=nil
    fx.rt.localRotation=CS.UnityEngine.Quaternion.identity
    fx.color, fx.gold, fx.rise = color or Color(1, 1, 1, 1), gold, gold and 95 or 0
    fx.rt.anchoredPosition = Vector2(x, y)
    fx.rt.sizeDelta = Vector2(size, size)
    fx.img.color = fx.color
    fx.rt:SetAsLastSibling()
    fx.go:SetActive(true)
    table.insert(self.combatFx, fx)
    return fx
end

function UIPlaneBattleView:_SpawnCombatFx(spriteName, x, y, size, color, lifetime, animation)
    local fx=self:_AcquireCombatFx(FX_DIR .. spriteName, x, y, size, color, lifetime or FX_LIFETIME, false)
    if fx and animation then
        fx.animation=animation
        fx.age=-(animation.delay or 0)
        local scale=animation.startScale or .55
        fx.rt.sizeDelta=Vector2(size*scale*(animation.width or 1),size*scale*(animation.height or 1))
        fx.rt.localRotation=CS.UnityEngine.Quaternion.Euler(0,0,animation.angle or 0)
        if fx.age<0 or animation.fadeIn then fx.img.color=Color(fx.color.r,fx.color.g,fx.color.b,0) end
        fx.go:SetActive(fx.age>=0)
    end
    return fx
end

function UIPlaneBattleView:_UpdateCombatFx(dt)
    if dt<=0 then return end
    local i = #self.combatFx
    while i >= 1 do
        local fx = self.combatFx[i]
        if fx.go == nil or IsNull(fx.go) then
            table.remove(self.combatFx, i)
        else
            local oldAge=fx.age
            fx.age = fx.age + dt
            local activeDt=math.max(0,fx.age)-math.max(0,oldAge)
            local progress = math.max(0,math.min(1, fx.age / fx.lifetime))
            local animation=fx.animation or {}
            fx.go:SetActive(fx.age>=0 and progress<1)
            if fx.gold then
                local p = fx.rt.anchoredPosition
                fx.rt.anchoredPosition = Vector2(p.x, p.y + (fx.rise or 0) * activeDt)
                fx.rt.sizeDelta = Vector2(fx.size * (1 - progress * 0.3), fx.size * (1 - progress * 0.3))
            else
                local scale=(animation.startScale or .55)+progress*((animation.endScale or 1.45)-(animation.startScale or .55))
                fx.rt.sizeDelta = Vector2(fx.size*scale*(animation.width or 1),fx.size*scale*(animation.height or 1))
            end
            if fx.vx or fx.vy then
                local p=fx.rt.anchoredPosition
                fx.rt.anchoredPosition=Vector2(p.x+(fx.vx or 0)*activeDt,p.y+(fx.vy or 0)*activeDt)
                fx.rt.localRotation=CS.UnityEngine.Quaternion.Euler(0,0,(animation.angle or 0)+(fx.spin or 0)*math.max(0,fx.age))
            end
            local c = fx.color or Color(1, 1, 1, 1)
            local fadeIn=animation.fadeIn and math.max(0,math.min(1,fx.age/animation.fadeIn)) or (fx.age>=0 and 1 or 0)
            fx.img.color = Color(c.r, c.g, c.b, fadeIn*(1-progress)^(animation.fadePower or 1)*c.a)
            if progress >= 1 then
                fx.go:SetActive(false)
                if #self.combatFxFree < MAX_FREE_COMBAT_FX then
                    table.insert(self.combatFxFree, fx)
                else
                    fx.go:Destroy()
                end
                table.remove(self.combatFx, i)
            end
        end
        i = i - 1
    end
end

function UIPlaneBattleView:_ShowBossWarning(name)
    if self.bossWarningGo == nil or IsNull(self.bossWarningGo) then
        local go = GameObject("BossWarning", RectTransform)
        go.transform:SetParent(self.hudContentTf, false)
        local rt = go:GetComponent(RectTransform)
        rt.anchorMin = Vector2(0.5, 1)
        rt.anchorMax = Vector2(0.5, 1)
        rt.pivot = Vector2(0.5, 1)
        rt.anchoredPosition = Vector2(0, -348)
        rt.sizeDelta = Vector2(600, 60)
        local bg = go:AddComponent(Image)
        bg.color = Color(0.52, 0.04, 0.05, 0.88)
        bg.raycastTarget = false
        local textGo = GameObject("Text", RectTransform)
        textGo.transform:SetParent(go.transform, false)
        local textRt = textGo:GetComponent(RectTransform)
        textRt.anchorMin = Vector2(0, 0)
        textRt.anchorMax = Vector2(1, 1)
        textRt.offsetMin = Vector2(0, 0)
        textRt.offsetMax = Vector2(0, 0)
        local text = textGo:AddComponent(TMPText)
        text.fontSize = 28
        text.enableWordWrapping, text.enableAutoSizing = false, true
        text.fontSizeMin, text.fontSizeMax = 18, 28
        text.fontStyle = CS.TMPro.FontStyles.Bold
        text.alignment = TMPAlign.Center
        text.color = Color(1, 0.92, 0.7, 1)
        text.raycastTarget = false
        _RequestChineseFont(text)
        self.bossWarningGo = go
        self.bossWarningText = text
        self.bossWarningBg = bg
    end
    self:_SetBossWarningColor((self.boss and self.boss.bossTheme or BossPresentation.Get()).accent)
    self.bossWarningText.text = "警报  " .. tostring(name) .. " 接近"
    self.bossWarningGo:SetActive(true)
    self.bossWarningTimer = 1.8
end

--- 阶段转换沿用首领预警条，避免额外常驻 UI 遮挡弹幕；提示结束后自动隐藏。
function UIPlaneBattleView:_ShowBossPhaseNotice(text, tint)
    if self.bossWarningGo == nil or IsNull(self.bossWarningGo) then
        self:_ShowBossWarning("首领")
    end
    if self.bossWarningText ~= nil and not IsNull(self.bossWarningText) then
        self.bossWarningText.text = tostring(text)
    end
    if self.bossWarningGo ~= nil and not IsNull(self.bossWarningGo) then
        self.bossWarningGo:SetActive(true)
    end
    self:_SetBossWarningColor(tint or (self.boss and self.boss.bossTheme or BossPresentation.Get()).accent)
    self.bossWarningTimer = 1.35
end

function UIPlaneBattleView:_SetBossWarningColor(tint)
    if self.bossWarningBg then
        self.bossWarningBg.color = Color(tint[1] * .34, tint[2] * .34, tint[3] * .34, .9)
    end
    if self.bossWarningText then self.bossWarningText.color = Color(.8 + tint[1] * .2, .8 + tint[2] * .2, .8 + tint[3] * .2, 1) end
end

function UIPlaneBattleView:_UpdateBossWarning(dt)
    if self.bossWarningTimer == nil or self.bossWarningTimer <= 0 then
        return
    end
    self.bossWarningTimer = self.bossWarningTimer - dt
    if self.bossWarningTimer <= 0 and self.bossWarningGo ~= nil and not IsNull(self.bossWarningGo) then
        self.bossWarningGo:SetActive(false)
    end
end

--- ---------------------------------------------------------------
--- 时间轴：按 PlaneSpawn_Config 的 time 字段依次生成内容
--- ---------------------------------------------------------------

function UIPlaneBattleView:_ConsumeSpawnTimeline()
    if self.timeline == nil then
        return
    end

    while self.spawnCursor <= #self.timeline do
        local row = self.timeline[self.spawnCursor]
        if row.time > self.battleTime then
            break
        end

        self:_SpawnByRow(row)
        self.spawnCursor = self.spawnCursor + 1
    end
end

function UIPlaneBattleView:_SpawnByRow(row)
    local x = (tonumber(row.x) or 0) * SCREEN_HALF_W
    local triggerMeta = self.ctrl:GetTriggerMeta(row.trigger_id)

    if row.type == 1 then -- 敌机
        local metaId = tonumber(row.para)
        local enemy = PlaneUnit.New(self:_GetUnitParent(), "enemy", metaId)
        enemy:SetLocalPos(x, SPAWN_TOP_Y)
        table.insert(self.enemies, enemy)
    elseif row.type == 2 then -- 数字门（单侧）
        local gate = GateComponent.New(self:_GetUnitParent(), x, SPAWN_TOP_Y, row.para, triggerMeta)
        table.insert(self.gates, gate)
    elseif row.type == 3 then -- 油桶
        local hp = tonumber(row.para) or 1
        local bucket = BucketComponent.New(self:_GetUnitParent(), x, SPAWN_TOP_Y, hp, triggerMeta)
        table.insert(self.buckets, bucket)
    elseif row.type == 4 then -- boss
        local metaId = tonumber(row.para)
        local boss = PlaneUnit.New(self:_GetUnitParent(), "boss", metaId)
        boss:SetLocalPos(x, SPAWN_TOP_Y)
        table.insert(self.enemies, boss)
    elseif row.type == 5 then -- 锁定门（阈值门，横跨全屏不分左右）
        local gate = GateComponent.New(self:_GetUnitParent(), 0, SPAWN_TOP_Y, row.para, nil, "lock")
        gate:ConfigureThresholdGate(_RequestChineseFont, self.wingmanCount)
        table.insert(self.gates, gate)
    end
end

--- ---------------------------------------------------------------
--- 触发效果执行（对接 Logic/TriggerEventManager）
--- ---------------------------------------------------------------

function UIPlaneBattleView:_ExecuteTrigger(triggerMeta)
    if triggerMeta == nil then
        return
    end

    TriggerEventManager.Execute(triggerMeta, {
        AddWingman = function(count) self:_SetWingmanCount(#self.wingmen + count) end,
        RemoveWingman = function(count) self:_SetWingmanCount(#self.wingmen - count) end,
        AddGold = function(count)
            local mgr = DataCenter.PlaneBattleDataManager
            if mgr ~= nil then
                mgr:AddGold(count)
            end
        end,
        AddWingmanSupply = function(count) self:_SetWingmanCount(#self.wingmen + count) end,
    })
end

--- ---------------------------------------------------------------
--- 战斗结算
--- ---------------------------------------------------------------

function UIPlaneBattleView:_CheckBattleEnd()
    -- 时间到但没有boss/时间轴已耗尽且场上没有敌人 → 判负（首期简单规则：超时算失败）
    if self.levelMeta ~= nil and self.levelMeta.duration ~= nil then
        if self.battleTime > tonumber(self.levelMeta.duration) + 30 then
            self:_OnBattleLose()
        end
    end
end

function UIPlaneBattleView:_OnBattleWin()
    if self.isBattleOver then
        return
    end
    self.isBattleOver = true
    if self.heroCombat then self.heroCombat:CancelPending() end
    if self.heroCombat then self.heroCombat:ClearDamageFeedback() end
    if self.secondaryWeapon ~= nil then self.secondaryWeapon:Reset() end
    self:_HideBossAim()
    Logger.Log('#PlaneBattle# 战斗胜利 levelId=' .. tostring(self.levelId))
    self.ctrl:OnBattleWin(self.levelId, 50)
    if self.bossDefeat == nil then
        self:_ShowResultPanel(true)
    end
end

function UIPlaneBattleView:_OnBattleLose()
    if self.isBattleOver then
        return
    end
    self.isBattleOver = true
    if self.heroCombat then self.heroCombat:CancelPending() end
    if self.heroCombat then self.heroCombat:ClearDamageFeedback() end
    if self.secondaryWeapon ~= nil then self.secondaryWeapon:Reset() end
    self:_HideBossAim()
    Logger.Log('#PlaneBattle# 战斗失败 levelId=' .. tostring(self.levelId))
    self.ctrl:OnBattleLose(self.levelId)
    self:_ShowResultPanel(false)
end

function UIPlaneBattleView:_CloseSelf()
    UIManager:GetInstance():DestroyWindow(UIWindowNames.UIPlaneBattle)
end

--- ---------------------------------------------------------------
--- 跳过：直接判胜（策划意图是跳过战斗表现，不是真的放弃）
--- ---------------------------------------------------------------

function UIPlaneBattleView:_OnClickSkip()
    if self.isBattleOver then
        return
    end
    if self.logic ~= nil then
        -- STG 路径：由逻辑切 Result 并回调 OnBattleWin
        self.logic:Win()
    else
        self:_OnBattleWin()
    end
end

--- ---------------------------------------------------------------
--- 顶部 HUD：关卡名 / 金币 / 跳过 / 敌方兵力
--- ---------------------------------------------------------------

-- HUD 使用独立材质，去掉小字上的粗描边，不修改共享字体资产。
function UIPlaneBattleView:_RequestHudFont(text)
    _RequestChineseFont(text, function()
        if self.hudContentTf == nil or IsNull(self.hudContentTf) or IsNull(text) then return end
        if self.hudTextMaterial == nil then
            self.hudTextMaterial = CS.UnityEngine.Material(text.font.material)
            self.hudTextMaterial:SetFloat("_OutlineWidth", 0)
            self.hudTextMaterial:SetFloat("_FaceDilate", 0)
            self.hudTextMaterial:DisableKeyword("OUTLINE_ON")
            self.hudTextMaterial:DisableKeyword("UNDERLAY_ON")
            self.hudTextMaterial:DisableKeyword("UNDERLAY_INNER")
        end
        text.fontSharedMaterial = self.hudTextMaterial
        text.fontStyle = CS.TMPro.FontStyles.Normal
        text.extraPadding = false
    end)
end

function UIPlaneBattleView:_CreateHud()
    -- 信息集中在顶部，战场主体保持开阔。所有装饰均不拦截拖动。
    local plateGo = GameObject("HudTopPlate", RectTransform)
    plateGo.transform:SetParent(self.hudContentTf, false)
    local plateRt = plateGo:GetComponent(RectTransform)
    plateRt.anchorMin = Vector2(0, 1)
    plateRt.anchorMax = Vector2(1, 1)
    plateRt.pivot = Vector2(0.5, 1)
    plateRt.anchoredPosition = Vector2(0, 0)
    plateRt.sizeDelta = Vector2(0, 150)
    local plateImg = plateGo:AddComponent(Image)
    plateImg.color = Color(0.025, 0.055, 0.085, 0.86)
    plateImg.raycastTarget = false

    local trackGo = GameObject("HudProgressTrack", RectTransform)
    trackGo.transform:SetParent(self.hudContentTf, false)
    local trackRt = trackGo:GetComponent(RectTransform)
    trackRt.anchorMin = Vector2(0, 1)
    trackRt.anchorMax = Vector2(1, 1)
    trackRt.pivot = Vector2(0.5, 1)
    trackRt.offsetMin = Vector2(28, -152)
    trackRt.offsetMax = Vector2(-28, -147)
    local trackImg = trackGo:AddComponent(Image)
    trackImg.color = Color(0.2, 0.36, 0.44, 0.65)
    trackImg.raycastTarget = false
    local fillGo = GameObject("Progress", RectTransform)
    fillGo.transform:SetParent(trackGo.transform, false)
    local fillRt = fillGo:GetComponent(RectTransform)
    fillRt.anchorMin = Vector2(0, 0)
    fillRt.anchorMax = Vector2(0, 1)
    fillRt.offsetMin = Vector2(0, 0)
    fillRt.offsetMax = Vector2(0, 0)
    local fillImg = fillGo:AddComponent(Image)
    fillImg.color = Color(0.25, 0.85, 1, 1)
    fillImg.raycastTarget = false
    self.hudProgressRt = fillRt

    -- 英雄头像、装甲和技能集中到底栏，顶部不再重复显示驾驶员小字。

    -- Boss 血条默认隐藏，由 Boss 配置真正生成后显示。
    local bossGo = GameObject("HudBoss", RectTransform)
    bossGo.transform:SetParent(self.hudContentTf, false)
    local bossRt = bossGo:GetComponent(RectTransform)
    bossRt.anchorMin = Vector2(0.5, 1)
    bossRt.anchorMax = Vector2(0.5, 1)
    bossRt.pivot = Vector2(0.5, 1)
    bossRt.anchoredPosition = Vector2(0, -216)
    bossRt.sizeDelta = Vector2(520, 44)
    local bossBg = bossGo:AddComponent(Image)
    bossBg.color = Color(0.06, 0.03, 0.08, 0.9)
    bossBg.raycastTarget = false
    local bossFillGo = GameObject("Fill", RectTransform)
    bossFillGo.transform:SetParent(bossGo.transform, false)
    local bossFillRt = bossFillGo:GetComponent(RectTransform)
    bossFillRt.anchorMin = Vector2(0, 0)
    bossFillRt.anchorMax = Vector2(1, 1)
    bossFillRt.offsetMin = Vector2(4, 4)
    bossFillRt.offsetMax = Vector2(-4, -4)
    local bossFill = bossFillGo:AddComponent(Image)
    bossFill.color = Color(1, 0.26, 0.2, 1)
    bossFill.raycastTarget = false
    local bossTextGo = GameObject("Text", RectTransform)
    bossTextGo.transform:SetParent(bossGo.transform, false)
    local bossTextRt = bossTextGo:GetComponent(RectTransform)
    bossTextRt.anchorMin = Vector2(0, 0)
    bossTextRt.anchorMax = Vector2(1, 1)
    bossTextRt.offsetMin = Vector2(0, 0)
    bossTextRt.offsetMax = Vector2(0, 0)
    local bossText = bossTextGo:AddComponent(TMPText)
    bossText.fontSize = 26
    bossText.fontStyle = CS.TMPro.FontStyles.Bold
    bossText.alignment = TMPAlign.Center
    bossText.color = Color(1, 1, 1, 1)
    bossText.raycastTarget = false
    bossText.enableWordWrapping, bossText.enableAutoSizing = false, true
    bossText.fontSizeMin, bossText.fontSizeMax = 18, 26
    self:_RequestHudFont(bossText)
    self.hudBossRoot = bossGo
    self.hudBossFillRt = bossFillRt
    self.hudBossFill = bossFill
    self.hudBossText = bossText

    local statusGo = GameObject("AttackStatus", RectTransform)
    statusGo.transform:SetParent(bossGo.transform, false)
    local statusRt = statusGo:GetComponent(RectTransform)
    statusRt.anchorMin, statusRt.anchorMax = Vector2(.5, 0), Vector2(.5, 0)
    statusRt.pivot = Vector2(.5, 1)
    statusRt.anchoredPosition, statusRt.sizeDelta = Vector2(0, -48), Vector2(620, 32)
    local statusText = statusGo:AddComponent(TMPText)
    statusText.fontSize, statusText.alignment = 22, TMPAlign.Center
    statusText.enableWordWrapping, statusText.raycastTarget = false, false
    self:_RequestHudFont(statusText)
    self.hudBossStatusText = statusText

    local shieldGo = GameObject("Shield", RectTransform)
    shieldGo.transform:SetParent(self.hudContentTf, false)
    local shieldRt = shieldGo:GetComponent(RectTransform)
    shieldRt.anchorMin = Vector2(0.5, 1)
    shieldRt.anchorMax = Vector2(0.5, 1)
    shieldRt.pivot = Vector2(0.5, 1)
    shieldRt.anchoredPosition = Vector2(0, -268)
    shieldRt.sizeDelta = Vector2(520, 32)
    local shieldBg = shieldGo:AddComponent(Image)
    shieldBg.color = Color(0.02, 0.12, 0.22, 0.92)
    shieldBg.raycastTarget = false
    local shieldFillGo = GameObject("Fill", RectTransform)
    shieldFillGo.transform:SetParent(shieldGo.transform, false)
    local shieldFillRt = shieldFillGo:GetComponent(RectTransform)
    shieldFillRt.anchorMin, shieldFillRt.anchorMax = Vector2(0, 0), Vector2(1, 1)
    shieldFillRt.offsetMin, shieldFillRt.offsetMax = Vector2(3, 3), Vector2(-3, -3)
    local shieldFill = shieldFillGo:AddComponent(Image)
    shieldFill.color = Color(0.25, 0.78, 1, 1)
    shieldFill.raycastTarget = false
    local shieldTextGo = GameObject("Text", RectTransform)
    shieldTextGo.transform:SetParent(shieldGo.transform, false)
    local shieldTextRt = shieldTextGo:GetComponent(RectTransform)
    shieldTextRt.anchorMin, shieldTextRt.anchorMax = Vector2(0, 0), Vector2(1, 1)
    shieldTextRt.offsetMin, shieldTextRt.offsetMax = Vector2(0, 0), Vector2(0, 0)
    local shieldText = shieldTextGo:AddComponent(TMPText)
    shieldText.fontSize = 23
    shieldText.fontStyle = CS.TMPro.FontStyles.Bold
    shieldText.alignment = TMPAlign.Center
    shieldText.color = Color(0.78, 0.95, 1, 1)
    shieldText.raycastTarget = false
    self:_RequestHudFont(shieldText)
    self.hudBossShieldGo = shieldGo
    self.hudBossShieldFillRt = shieldFillRt
    self.hudBossShieldText = shieldText
    bossGo:SetActive(false)
    shieldGo:SetActive(false)

    local timeGo = GameObject("HudTime", RectTransform)
    timeGo.transform:SetParent(self.hudContentTf, false)
    local timeRt = timeGo:GetComponent(RectTransform)
    timeRt.anchorMin = Vector2(0.5, 1)
    timeRt.anchorMax = Vector2(0.5, 1)
    timeRt.pivot = Vector2(0.5, 1)
    timeRt.anchoredPosition = Vector2(0, -103)
    timeRt.sizeDelta = Vector2(260, 38)
    local timeText = timeGo:AddComponent(TMPText)
    timeText.fontSize = 26
    timeText.alignment = TMPAlign.Center
    timeText.color = Color(0.65, 0.8, 0.88, 1)
    timeText.raycastTarget = false
    self:_RequestHudFont(timeText)
    self.hudTimeText = timeText

    local buffGo = GameObject("HudTimedBuff", RectTransform)
    buffGo.transform:SetParent(self.hudContentTf, false)
    local buffRt = buffGo:GetComponent(RectTransform)
    buffRt.anchorMin, buffRt.anchorMax = Vector2(0.5, 1), Vector2(0.5, 1)
    buffRt.pivot = Vector2(0.5, 1)
    buffRt.anchoredPosition = Vector2(0, -182)
    buffRt.sizeDelta = Vector2(650, 30)
    local buffText = buffGo:AddComponent(TMPText)
    buffText.fontSize, buffText.alignment = 20, TMPAlign.Center
    buffText.enableWordWrapping = false
    buffText.color, buffText.raycastTarget = Color(0.55, 0.92, 1, 1), false
    self:_RequestHudFont(buffText)
    self.hudTimedBuffText = buffText
    buffGo:SetActive(false)

    local routeGo = GameObject("HudRoute", RectTransform)
    routeGo.transform:SetParent(self.hudContentTf, false)
    local routeRt = routeGo:GetComponent(RectTransform)
    routeRt.anchorMin, routeRt.anchorMax = Vector2(0.5, 1), Vector2(0.5, 1)
    routeRt.pivot = Vector2(0.5, 1)
    routeRt.anchoredPosition, routeRt.sizeDelta = Vector2(0, -155), Vector2(650, 24)
    local routeText = routeGo:AddComponent(TMPText)
    routeText.fontSize, routeText.alignment = 20, TMPAlign.Center
    routeText.enableWordWrapping, routeText.raycastTarget = false, false
    self:_RequestHudFont(routeText)
    self.hudRouteText = routeText
    routeGo:SetActive(false)

    -- 关卡名：顶部居中
    local nameGo = GameObject("HudLevelName", RectTransform)
    nameGo.transform:SetParent(self.hudContentTf, false)
    local nameRt = nameGo:GetComponent(RectTransform)
    nameRt.anchorMin = Vector2(0.5, 1)
    nameRt.anchorMax = Vector2(0.5, 1)
    nameRt.pivot = Vector2(0.5, 1)
    nameRt.anchoredPosition = Vector2(30, -38)
    nameRt.sizeDelta = Vector2(350, 48)
    local nameText = nameGo:AddComponent(TMPText)
    nameText.text = ""
    nameText.fontSize = 28
    nameText.enableWordWrapping = false
    nameText.enableAutoSizing, nameText.fontSizeMin, nameText.fontSizeMax = true, 22, 28
    nameText.fontStyle = CS.TMPro.FontStyles.Bold
    nameText.alignment = TMPAlign.Center
    nameText.color = Color(1, 1, 1, 1)
    nameText.raycastTarget = false
    self:_RequestHudFont(nameText)
    self.hudLevelNameText = nameText

    -- 金币：左上角图标 + 数字
    local coinIconGo = GameObject("HudCoinIcon", RectTransform)
    coinIconGo.transform:SetParent(self.hudContentTf, false)
    local coinIconRt = coinIconGo:GetComponent(RectTransform)
    coinIconRt.anchorMin = Vector2(0, 1)
    coinIconRt.anchorMax = Vector2(0, 1)
    coinIconRt.pivot = Vector2(0, 1)
    coinIconRt.anchoredPosition = Vector2(100, -49)
    coinIconRt.sizeDelta = Vector2(22, 22)
    local coinIconImg = coinIconGo:AddComponent(Image)
    coinIconImg.raycastTarget = false
    coinIconImg:LoadSprite(RES_DIR .. "PlaneBattle_icon_coin.png")

    local goldGo = GameObject("HudGoldText", RectTransform)
    goldGo.transform:SetParent(self.hudContentTf, false)
    local goldRt = goldGo:GetComponent(RectTransform)
    goldRt.anchorMin = Vector2(0, 1)
    goldRt.anchorMax = Vector2(0, 1)
    goldRt.pivot = Vector2(0, 1)
    goldRt.anchoredPosition = Vector2(128, -43)
    goldRt.sizeDelta = Vector2(90, 38)
    local goldText = goldGo:AddComponent(TMPText)
    goldText.text = "0"
    goldText.fontSize = 24
    goldText.enableWordWrapping = false
    goldText.enableAutoSizing, goldText.fontSizeMin, goldText.fontSizeMax = true, 16, 24
    goldText.overflowMode = CS.TMPro.TextOverflowModes.Ellipsis
    goldText.fontStyle = CS.TMPro.FontStyles.Bold
    goldText.alignment = TMPAlign.Left
    goldText.color = Color(1, 0.85, 0.2, 1)
    goldText.raycastTarget = false
    self:_RequestHudFont(goldText)
    self.hudGoldText = goldText

    -- 跳过：右上角半透明按钮
    local skipGo = GameObject("HudSkipBtn", RectTransform)
    skipGo.transform:SetParent(self.hudContentTf, false)
    local skipRt = skipGo:GetComponent(RectTransform)
    skipRt.anchorMin = Vector2(1, 1)
    skipRt.anchorMax = Vector2(1, 1)
    skipRt.pivot = Vector2(1, 1)
    skipRt.anchoredPosition = Vector2(-28, -38)
    skipRt.sizeDelta = Vector2(120, 52)
    local skipImg = skipGo:AddComponent(Image)
    skipImg.color = Color(0.12, 0.24, 0.32, 0.9)

    local skipTextGo = GameObject("Text", RectTransform)
    skipTextGo.transform:SetParent(skipGo.transform, false)
    local skipTextRt = skipTextGo:GetComponent(RectTransform)
    skipTextRt.anchorMin = Vector2(0, 0)
    skipTextRt.anchorMax = Vector2(1, 1)
    skipTextRt.offsetMin = Vector2(0, 0)
    skipTextRt.offsetMax = Vector2(0, 0)
    local skipText = skipTextGo:AddComponent(TMPText)
    skipText.text = "跳过 >"
    skipText.fontSize = 26
    skipText.alignment = TMPAlign.Center
    skipText.color = Color(1, 1, 1, 1)
    skipText.raycastTarget = false
    self:_RequestHudFont(skipText)

    local skipBtn = skipGo:AddComponent(Button)
    skipBtn.onClick:AddListener(function() self:_OnClickSkip() end)

    -- 敌方兵力：顶部居中偏下，深色胶囊 + 骷髅头 + 数字
    local capsuleGo = GameObject("HudEnemyCapsule", RectTransform)
    capsuleGo.transform:SetParent(self.hudContentTf, false)
    local capsuleRt = capsuleGo:GetComponent(RectTransform)
    capsuleRt.anchorMin = Vector2(1, 1)
    capsuleRt.anchorMax = Vector2(1, 1)
    capsuleRt.pivot = Vector2(1, 1)
    capsuleRt.anchoredPosition = Vector2(-28, -103)
    capsuleRt.sizeDelta = Vector2(140, 38)
    local capsuleImg = capsuleGo:AddComponent(Image)
    capsuleImg.color = Color(0, 0, 0, 0)
    capsuleImg.raycastTarget = false

    local skullGo = GameObject("Skull", RectTransform)
    skullGo.transform:SetParent(capsuleGo.transform, false)
    local skullRt = skullGo:GetComponent(RectTransform)
    skullRt.anchorMin = Vector2(0, 0.5)
    skullRt.anchorMax = Vector2(0, 0.5)
    skullRt.pivot = Vector2(0.5, 0.5)
    skullRt.anchoredPosition = Vector2(15, 0)
    skullRt.sizeDelta = Vector2(24, 24)
    local skullImg = skullGo:AddComponent(Image)
    skullImg.raycastTarget = false
    skullImg:LoadSprite(RES_DIR .. "PlaneBattle_icon_skull.png")

    local enemyTextGo = GameObject("Text", RectTransform)
    enemyTextGo.transform:SetParent(capsuleGo.transform, false)
    local enemyTextRt = enemyTextGo:GetComponent(RectTransform)
    enemyTextRt.anchorMin = Vector2(0, 0)
    enemyTextRt.anchorMax = Vector2(1, 1)
    enemyTextRt.offsetMin = Vector2(36, 0)
    enemyTextRt.offsetMax = Vector2(0, 0)
    local enemyText = enemyTextGo:AddComponent(TMPText)
    enemyText.text = "0"
    enemyText.fontSize = 26
    enemyText.fontStyle = CS.TMPro.FontStyles.Bold
    enemyText.alignment = TMPAlign.Left
    enemyText.color = Color(1, 1, 1, 1)
    enemyText.raycastTarget = false
    self.hudEnemyText = enemyText
    self:_RequestHudFont(enemyText)

    local hullGo = GameObject("HudHull", RectTransform)
    hullGo.transform:SetParent(self.hudContentTf, false)
    local hullRt = hullGo:GetComponent(RectTransform)
    hullRt.anchorMin = Vector2(0, 1)
    hullRt.anchorMax = Vector2(0, 1)
    hullRt.pivot = Vector2(0, 1)
    hullRt.anchoredPosition = Vector2(30, -103)
    hullRt.sizeDelta = Vector2(150, 38)
    local hullText = hullGo:AddComponent(TMPText)
    hullText.fontSize = 26
    hullText.fontStyle = CS.TMPro.FontStyles.Bold
    hullText.alignment = TMPAlign.Left
    hullText.color = Color(0.45, 0.9, 1, 1)
    hullText.raycastTarget = false
    self.hudHullText = hullText
    self:_RequestHudFont(hullText)
    self:_RefreshHudHull()
    self:_RefreshHudProgress()
end

function UIPlaneBattleView:_RefreshBossHud()
    if self.hudBossRoot == nil or IsNull(self.hudBossRoot) then
        return
    end
    local boss = self.boss
    local visible = boss ~= nil and not boss.isDead
    self.hudBossRoot:SetActive(visible)
    if not visible then
        if self.hudBossShieldGo ~= nil and not IsNull(self.hudBossShieldGo) then self.hudBossShieldGo:SetActive(false) end
        return
    end
    local fraction = math.max(0, math.min(1, (boss.hp or 0) / math.max(1, boss.maxHp or 1)))
    self.hudBossFillRt.anchorMax = Vector2(fraction, 1)
    local theme = boss.bossTheme or BossPresentation.Get(boss.phaseId)
    if self.hudBossFill then self.hudBossFill.color = BossPresentation.Color(theme.accent) end
    local phaseText = theme.label
    local recovery, pending = boss.attackRecovery, boss.pendingShot
    local status = ""
    if boss.entryActive then
        status = "首领入场 · 聚能中"
    elseif boss.phaseTransition then
        status = "阶段转换 · 狂暴护盾启动"
    elseif recovery then
        status = recovery.settle > 0 and "弹幕通过中 · 保持躲避" or string.format("输出窗口 %.1fs · 伤害+%d%% · 释放技能",
            recovery.remaining, math.floor((recovery.multiplier - 1) * 100 + .5))
    elseif pending then
        status = pending.fired and string.format("连续攻击 %d/%d · 保持躲避", pending.fired, pending.burstCount)
            or string.format("攻击预警 · 即将连射 %d 轮", pending.burstCount)
    end
    self.hudBossStatusText.color = recovery and recovery.settle <= 0 and Color(.55, 1, .7, 1) or BossPresentation.Color(theme.core)
    self.hudBossStatusText.text = status
    self.hudBossText.text = "首领·" .. phaseText .. "  "
        .. tostring(math.ceil(boss.hp or 0)) .. " / " .. tostring(math.ceil(boss.maxHp or 0))
    local shield = math.max(0, boss.rageShield or 0)
    local shieldMax = math.max(1, boss.rageShieldMax or 1)
    local shieldVisible = shield > 0 and (boss.phaseId or 1) >= 2
    if self.hudBossShieldGo ~= nil and not IsNull(self.hudBossShieldGo) then
        self.hudBossShieldGo:SetActive(shieldVisible)
        if shieldVisible then
            self.hudBossShieldFillRt.anchorMax = Vector2(math.max(0, math.min(1, shield / shieldMax)), 1)
            self.hudBossShieldText.text = "狂暴护盾  " .. tostring(math.ceil(shield)) .. " / " .. tostring(math.ceil(shieldMax))
        end
    end
end

function UIPlaneBattleView:_RefreshHudLevelName()
    if self.hudLevelNameText == nil or IsNull(self.hudLevelNameText) then
        return
    end
    local name = self.battleLevelName or (self.levelMeta and self.levelMeta.name)
    if name == nil or name == "" then
        name = "关卡 " .. tostring(self.levelId or "")
    end
    self.hudLevelNameText.text = name
end

function UIPlaneBattleView:_RefreshHudProgress()
    local duration = self.battleDuration or 0
    local elapsed = self.battleTime or 0
    if self.hudProgressRt ~= nil and not IsNull(self.hudProgressRt) then
        local progress = duration > 0 and math.min(elapsed / duration, 1) or 0
        self.hudProgressRt.anchorMax = Vector2(progress, 1)
    end
    local second = math.floor(elapsed)
    if second ~= self.lastHudSecond and self.hudTimeText ~= nil and not IsNull(self.hudTimeText) then
        self.lastHudSecond = second
        self.hudTimeText.text = string.format("%02d:%02d / %02d:%02d",
            math.floor(elapsed / 60), second % 60, math.floor(duration / 60), math.floor(duration % 60))
    end
end

function UIPlaneBattleView:_RefreshHudGold()
    local mgr = DataCenter.PlaneBattleDataManager
    if mgr ~= nil then
        self:_OnGoldChanged(mgr:GetTotalGold())
    end
end

function UIPlaneBattleView:_RefreshHudEnemyCount()
    if self.hudEnemyText == nil or IsNull(self.hudEnemyText) then
        return
    end
    local count = #self.enemies
    if count == self.lastHudEnemyCount then
        return
    end
    self.lastHudEnemyCount = count
    self.hudEnemyText.text = "敌机 " .. tostring(count)
end

function UIPlaneBattleView:_RefreshHudHull()
    if self.hudHullText == nil or IsNull(self.hudHullText) then
        return
    end
    local hull = self.playerHull or 0
    self.hudHullText.text = "装甲 " .. tostring(hull) .. "/" .. tostring(self.playerHullMax or PLAYER_HULL_MAX)
    self.hudHullText.color = hull <= 1 and Color(1, 0.45, 0.32, 1) or Color(0.45, 0.9, 1, 1)
end

--- ---------------------------------------------------------------
--- 四向拖动引导，首次拖动后消失（本局会话内只显示一次）。
--- ---------------------------------------------------------------

function UIPlaneBattleView:_CreateGuide()
    if guideShownInSession then
        return
    end

    local groupGo = GameObject("GuideGroup", RectTransform)
    groupGo.transform:SetParent(self.hudContentTf, false)
    local groupRt = groupGo:GetComponent(RectTransform)
    groupRt.anchorMin = Vector2(0, 0)
    groupRt.anchorMax = Vector2(1, 1)
    groupRt.offsetMin = Vector2(0, 0)
    groupRt.offsetMax = Vector2(0, 0)
    self.guideGroupGo = groupGo

    local function addArrow(offsetX, offsetY, text)
        local arrowGo = GameObject("Arrow", RectTransform)
        arrowGo.transform:SetParent(groupGo.transform, false)
        local arrowRt = arrowGo:GetComponent(RectTransform)
        arrowRt.anchorMin = Vector2(0.5, 0)
        arrowRt.anchorMax = Vector2(0.5, 0)
        arrowRt.pivot = Vector2(0.5, 0.5)
        arrowRt.anchoredPosition = Vector2(offsetX, PLANE_BOTTOM_Y + offsetY)
        arrowRt.sizeDelta = Vector2(60, 60)
        local arrowText = arrowGo:AddComponent(Text)
        arrowText.text = text
        arrowText.fontSize = 48
        arrowText.fontStyle = CS.UnityEngine.FontStyle.Bold
        arrowText.alignment = CS.UnityEngine.TextAnchor.MiddleCenter
        arrowText.color = Color(1, 1, 1, 0.65)
        arrowText.raycastTarget = false
    end

    addArrow(-100, 210, "<")
    addArrow(100, 210, ">")
    addArrow(0, 285, "^")
    addArrow(0, 135, "v")

    local handGo = GameObject("HandCursor", RectTransform)
    handGo.transform:SetParent(groupGo.transform, false)
    local handRt = handGo:GetComponent(RectTransform)
    handRt.anchorMin = Vector2(0.5, 0)
    handRt.anchorMax = Vector2(0.5, 0)
    handRt.pivot = Vector2(0.5, 0.5)
    handRt.anchoredPosition = Vector2(0, PLANE_BOTTOM_Y + 210)
    handRt.sizeDelta = Vector2(42, 58)
    local handImg = handGo:AddComponent(Image)
    handImg.raycastTarget = false
    handImg:LoadSprite(RES_DIR .. "PlaneBattle_icon_handcursor.png")

    local hintGo = GameObject("HintText", RectTransform)
    hintGo.transform:SetParent(groupGo.transform, false)
    local hintRt = hintGo:GetComponent(RectTransform)
    hintRt.anchorMin = Vector2(0.5, 0)
    hintRt.anchorMax = Vector2(0.5, 0)
    hintRt.pivot = Vector2(0.5, 0.5)
    hintRt.anchoredPosition = Vector2(0, PLANE_BOTTOM_Y + 80)
    hintRt.sizeDelta = Vector2(550, 76)
    local hintText = hintGo:AddComponent(TMPText)
    hintText.text = CS.UnityEngine.Application.isMobilePlatform and "按住拖动 · 上下左右移动"
        or "拖动 / WASD / 方向键 · 控制飞行\n按住 Shift · 慢速精细走位"
    hintText.fontSize = 23
    hintText.alignment = TMPAlign.Center
    hintText.color = Color(0.75, 0.9, 1, 0.85)
    hintText.raycastTarget = false
    self:_RequestHudFont(hintText)
end

function UIPlaneBattleView:_HideGuide()
    if self.guideGroupGo ~= nil and not IsNull(self.guideGroupGo) then
        self.guideGroupGo:SetActive(false)
    end
end

--- ---------------------------------------------------------------
--- 返回按钮：左下角
--- ---------------------------------------------------------------

function UIPlaneBattleView:_CreateBackButton()
    local backGo = GameObject("BtnBack", RectTransform)
    backGo.transform:SetParent(self.hudContentTf, false)
    local backRt = backGo:GetComponent(RectTransform)
    backRt.anchorMin = Vector2(0, 1)
    backRt.anchorMax = Vector2(0, 1)
    backRt.pivot = Vector2(0, 1)
    backRt.anchoredPosition = Vector2(28, -38)
    backRt.sizeDelta = Vector2(58, 52)
    local backImg = backGo:AddComponent(Image)
    backImg:LoadSprite(RES_DIR .. "PlaneBattle_btn_back.png")

    local backBtn = backGo:AddComponent(Button)
    -- 战斗中点返回：回选关界面，不关窗（和 barrel 跑酷关"结算后回选关"同一闭环）
    backBtn.onClick:AddListener(function() self:_ShowLevelSelect() end)
end

--- ---------------------------------------------------------------
--- 结算面板：胜利/失败
--- ---------------------------------------------------------------

function UIPlaneBattleView:_ShowResultPanel(isWin)
    self:_ResetBattleShake()
    if self.resultView == nil then
        self.resultView = BattleResultPanel.New(self.transform, _RequestChineseFont,
            function() self:_ShowLevelSelect() end, function() self:_OnClickNextLevel() end)
        self.resultPanelGo = self.resultView.go
    end
    local hasNext = self.ctrl:GetLevelMeta((tonumber(self.levelId) or 0) + 1) ~= nil
    self.resultView:Show(isWin, self.battleTeam, self.battleStats, self.battleTime, self.battleLevelName, hasNext)
end

function UIPlaneBattleView:_HideResultPanel()
    if self.resultPanelGo ~= nil and not IsNull(self.resultPanelGo) then
        self.resultPanelGo:SetActive(false)
    end
end

--- 五槽编队与选关共用入口。
function UIPlaneBattleView:_BuildLevelSelectPanel()
    local createPanel = function()
        if self.formationPanel ~= nil or self.transform == nil or IsNull(self.transform) then return end
        self.formationPanel = BattleFormationPanel.New(self.transform, _RequestChineseFont, self.ctrl,
            function(id) self:_EnterLevel(id) end, function() self:CloseSelf() end)
        self.levelSelectGo = self.formationPanel.go
        if self.levelSelectPending then
            self.levelSelectPending = false
            self:_ShowLevelSelect()
        end
    end
    self.levelSelectPanelCreate = createPanel
    -- 首次打开时先异步准备中文 TMP 字体，再创建包含中文的编队节点。
    -- 这样 TMP 不会经历“默认字体创建中文文本”的缺字告警阶段。
    if ChineseFontAsset ~= nil then
        createPanel()
    else
        _RequestChineseFont(nil, createPanel)
    end
end

function UIPlaneBattleView:_ShowLevelSelect()
    self.isInLevelSelect = true
    self.isBattleOver = true  -- 阻止 Update 里的战斗逻辑

    self:_ClearBattleObjects()
    if self.logic ~= nil then
        self.logic:Destroy()
        self.logic = nil
    end
    self:_HideResultPanel()
    self:_SetBattleHudVisible(false)

    if self.guideGroupGo ~= nil and not IsNull(self.guideGroupGo) then
        self.guideGroupGo:SetActive(false)
    end

    if self.formationPanel == nil then
        self.levelSelectPending = true
        return
    end
    if self.levelSelectGo ~= nil and not IsNull(self.levelSelectGo) then
        self.levelSelectGo:SetActive(true)
    end
    self.formationPanel:Show()

    Logger.Log('#PlaneBattle# 打开选关界面')
end

function UIPlaneBattleView:_HideLevelSelect()
    self.isInLevelSelect = false
    if self.levelSelectGo ~= nil and not IsNull(self.levelSelectGo) then
        self.levelSelectGo:SetActive(false)
    end
end

function UIPlaneBattleView:_SetBattleHudVisible(visible)
    if self.battleContentTf ~= nil and not IsNull(self.battleContentTf) then
        self.battleContentTf.gameObject:SetActive(visible)
    end
    if self.hudContentTf ~= nil and not IsNull(self.hudContentTf) then
        self.hudContentTf.gameObject:SetActive(visible)
    end
end

--- 胜利面板点"下一关"
function UIPlaneBattleView:_OnClickNextLevel()
    local nextLevelId = (tonumber(self.levelId) or 0) + 1
    if self.ctrl:GetLevelMeta(nextLevelId) == nil then
        self:_ShowLevelSelect()
        return
    end
    self:_HideResultPanel()
    self:_EnterLevel(nextLevelId)
end

--- ---------------------------------------------------------------
--- 清理
--- ---------------------------------------------------------------

function UIPlaneBattleView:_ClearBattleObjects()
    self:_ResetBattleShake()
    if self.bossAudio then self.bossAudio:Delete(); self.bossAudio = nil end
    self.primaryWeaponMode, self.primaryBurstShot = nil, nil
    for _,id in ipairs(self.enemySoundIds or {}) do CS.GameEntry.Sound:StopSound(id) end
    self.enemySoundIds,self.enemySoundTimes=nil,nil
    self.isChoicePaused = false
    self.pendingGateChoices = nil
    if self.gateChoicePanel ~= nil then self.gateChoicePanel:Hide() end
    if self.hudTimedBuffText ~= nil and not IsNull(self.hudTimedBuffText) then
        self.hudTimedBuffText.text = ""
        self.hudTimedBuffText.gameObject:SetActive(false)
    end
    self.hudTimedBuffKey = nil
    self.hasRouteChoices = false
    if self.hudRouteText ~= nil and not IsNull(self.hudRouteText) then
        self.hudRouteText.text = ""
        self.hudRouteText.gameObject:SetActive(false)
    end
    if self.heroCombat ~= nil then self.heroCombat:Delete(); self.heroCombat = nil end
    for _, unit in ipairs(self.heroEscorts or {}) do unit:Destroy() end
    self.heroEscorts = {}
    if self.playerHeroBadge ~= nil and not IsNull(self.playerHeroBadge) then self.playerHeroBadge:Destroy() end
    self.playerHeroBadge = nil
    if self.secondaryWeapon ~= nil then self.secondaryWeapon:Reset() end
    self.primaryFireTimer = 0
    if self.playerFlightVisual ~= nil then
        self.playerFlightVisual:Reset(self:GetPlayerPlanePos())
    end
    self.isResolvingGate = false
    self.displayLogicalCount = 0
    if self.gateFeedback ~= nil then
        self.gateFeedback:Reset()
        self.gateFeedback:SetCount(0)
    end
    self.bossDefeat = nil
    if self.bossAimGo ~= nil and not IsNull(self.bossAimGo) then
        self.bossAimGo:SetActive(false)
        self.bossAimGo:Destroy()
    end
    self.bossAimGo = nil
    self.bossAimLines = {}
    self.bossAttackGuide = nil
    for _, fx in ipairs(self.combatFx or {}) do
        if fx.go ~= nil and not IsNull(fx.go) then
            fx.go:Destroy()
        end
    end
    self.combatFx = {}
    for _, fx in ipairs(self.combatFxFree or {}) do
        if fx.go ~= nil and not IsNull(fx.go) then fx.go:Destroy() end
    end
    self.combatFxFree = {}
    self.boss = nil
    self.bossWarningTimer = 0
    if self.bossWarningGo ~= nil and not IsNull(self.bossWarningGo) then
        self.bossWarningGo:SetActive(false)
    end
    self:_RefreshBossHud()

    for _, wingman in ipairs(self.wingmen or {}) do
        wingman:Destroy()
    end
    self.wingmen = {}
    for _, wingman in ipairs(self.retiringWingmen or {}) do
        if wingman ~= nil then wingman:Destroy() end
    end
    self.retiringWingmen = {}

    for _, enemy in ipairs(self.enemies or {}) do
        enemy:Destroy()
    end
    self.enemies = {}

    for _, gate in ipairs(self.gates or {}) do
        gate:Destroy()
    end
    self.gates = {}

    for _, bucket in ipairs(self.buckets or {}) do
        bucket:Destroy()
    end
    self.buckets = {}
    for _, laser in ipairs(self.laserObstacles or {}) do laser:Destroy() end
    self.laserObstacles = {}

    -- STG 门是纯逻辑对象，无 GameObject，清列表即可
    self.stgGates = {}
    self.gateTargetProgress = nil

    if self.bulletPool ~= nil then
        self.bulletPool:Clear()
    end

    -- 背景层：清掉旧关卡的贴图带/装饰物节点。
    -- 这里只清层、不销毁 renderer 本身（renderer 生命周期跟随窗口，见 OnCreate/OnDestroy）——
    -- _EnterLevel 的调用顺序是先 _ClearBattleObjects 再 OnLevelLoaded→Setup，
    -- 所以进关时这里清空、紧接着 Setup 重建，正好是"清旧建新"，不会把刚建的背景清掉
    if self.bgRenderer ~= nil then
        self.bgRenderer:ClearLayers()
    end
end

return UIPlaneBattleView
