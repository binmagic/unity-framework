--[[
-- 麻将游戏内页 - 视图（全 Lua 化，窗口内 UI 棋盘版）
--
-- UI 布局完全按原项目 2_Game_Constructor.unity 的 CanvasMain/SceneGui 重建在
-- MahjongPlay.prefab 中：Bkg Green 背景、HeaderGui（LEVEL/SCORE/MATCHES +
-- ButtonToMap/ButtonMenu）、FooterGui（Bottom Pannel + Shuffle/Hint/Undo 及计数角标）。
-- Board 的锚点（stretch、四边 0、Scale 1/1/1）来自 prefab；运行时不做任何缩放，
-- 只在其基础上做「整体下移」的避让，绝不覆盖 prefab 的锚点。
-- 布局顺序：HeaderGui → 顶部 4 格牌槽 → 棋盘 → FooterGui，四者按实际 rect 动态计算，
-- 保证牌槽与牌面永不重叠（换关后棋盘尺寸变化会自动重排）。
-- 本 View 只负责绑定 prefab 节点、按屏幕适配 HUD 缩放、启动 MahjongGame 并刷新数值。
--
-- 节点路径对应 MahjongPlay.prefab：
--   Board                                       棋盘容器（牌由其内动态创建）
--   HeaderGui/Level/LevelNumberText             关卡号
--   ComboFx_*                                   连击 / 倍率打击感飘字（动态创建在窗口根下）
--   HeaderGui/ScoreCounter/ScoreCounterText     分数
--   HeaderGui/PossibleMatchesCounter/CounterText 可配对数
--   HeaderGui/ButtonToMap / ButtonMenu          返回地图 / 设置菜单
--   FooterGui/FooterPanel/PanelScroll/ViewPort/Content/... 洗牌 / 提示 / 撤销按钮及计数
--]]
local MahjongGame = require "DataCenter.Mahjong.MahjongGame"
local Challenge = require "DataCenter.Mahjong.MahjongChallenge"
local MahjongTrayView = require "Scene.Mahjong.MahjongTrayView"
local MahjongTween = require "Scene.Mahjong.MahjongTween"
local MahjongComboFx = require "Scene.Mahjong.MahjongComboFx"
local MahjongPlayView = BaseClass("MahjongPlayView", UIBaseView)
local base = UIBaseView

local Screen = CS.UnityEngine.Screen
local Vector2 = CS.UnityEngine.Vector2
local Vector3 = CS.UnityEngine.Vector3
local RectTransform = typeof(CS.UnityEngine.RectTransform)
local NewTMPText = typeof(CS.NewTMPText)

-- 原项目 CanvasMain 参考分辨率与 CanvasScaler 匹配系数（0.4 宽 / 0.6 高）
local REF_W, REF_H = 2048, 2732

-- 布局间距（根节点坐标）
local TRAY_GAP = 14        -- 牌槽顶边与 HeaderGui 下沿的间距
local TRAY_BOARD_GAP = 18  -- 牌槽底边与棋盘顶边的最小间距（保证两个 UI 永不重叠）
local FOOTER_GAP = 10      -- 棋盘底边与 FooterGui 的最小间距
-- 棋盘最小缩放：仅在恢复自动等比避让时生效（当前已停用，Board 不带缩放）
local MIN_BOARD_SCALE = 0.2
-- 窗口刚创建、rect 尚未生效时，布局最多延后重试的帧数
local LAYOUT_RETRY_MAX = 5

-- Debug 布局调参覆盖值（模块级，跨换关保留）：
-- scaleX / scaleY / posY 为 nil 时沿用 AdaptLayout() 自动计算的当前值；
-- 一旦在 Debug 面板填入数字，即覆盖最终写入 Board 的对应分量（位置 X 恒为 0）。
local layoutOverride = { scaleX = nil, scaleY = nil, posY = nil }

--- 找到当前打开的 MahjongPlay 窗口 View
local function GetPlayView()
    local result = nil
    if UIManager then
        UIManager:GetInstance():EnumWindows(function(window)
            if window and window.Name == UIWindowNames.MahjongPlay and window.View then
                result = window.View
            end
        end)
    end
    return result
end

--- 读取当前 Board 实际生效的布局值，供 Debug 面板初始化输入框（默认即当前值）
function MahjongPlayView.GetCurrentBoardLayout()
    local view = GetPlayView()
    local rt = view and view.boardContainer and view.boardContainer.rectTransform
    if not rt then
        return { scaleX = 1, scaleY = 1, posY = 0 }
    end
    local s = rt.localScale
    local p = rt.anchoredPosition
    return {
        scaleX = s and s.x or 1,
        scaleY = s and s.y or 1,
        posY = p and p.y or 0,
    }
end

--- 设置 Debug 覆盖值并立即重算布局；传 nil 表示恢复该项自动计算
function MahjongPlayView.SetBoardLayout(scaleX, scaleY, posY)
    layoutOverride.scaleX = scaleX
    layoutOverride.scaleY = scaleY
    layoutOverride.posY = posY
    local view = GetPlayView()
    if view then view:AdaptLayout() end
    return view ~= nil
end

--- 清空全部覆盖值，恢复 AdaptLayout() 默认行为并立即重算
function MahjongPlayView.ResetBoardLayout()
    layoutOverride.scaleX = nil
    layoutOverride.scaleY = nil
    layoutOverride.posY = nil
    local view = GetPlayView()
    if view then view:AdaptLayout() end
    return view ~= nil
end

local function GetRect(tr)
    if not tr then return nil end
    return tr:GetComponent(RectTransform)
end

function MahjongPlayView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    -- 连击 / 倍率飘字（动态挂在窗口根下，位置跟随最后选中的牌）
    local captionGo = self.transform:Find("HeaderGui/Level/LevelNumberText")
    local captionTmp = captionGo and captionGo:GetComponent(NewTMPText)
    self.comboFx = MahjongComboFx.New(self.rectTransform, captionTmp and captionTmp.font)
    self.lastComboFxSeq = 0
    -- 顶部 4 格牌槽（Vita 类玩法：点牌飞入槽，同图案成对消除，槽满失败）
    self.trayView = MahjongTrayView.New(self.transform, self.boardContainer)
    -- 牌槽视图交给玩法层：点牌入槽飞行动画、提示时槽位高亮都走它
    MahjongGame.GetInstance():SetTrayView(self.trayView)
    self:StartGame()
    -- 布局必须在棋盘建好之后：需要棋盘实际内容高度来避让牌槽
    self:AdaptLayout()
end

function MahjongPlayView:ComponentDefine()
    self.boardContainer = self:AddComponent(UIBaseContainer, "Board")

    self.levelLabel          = self:AddComponent(UITextMeshProUGUIEx, "HeaderGui/Level/LevelText")
    self.levelNumberText     = self:AddComponent(UITextMeshProUGUIEx, "HeaderGui/Level/LevelNumberText")
    self.scoreCounterText    = self:AddComponent(UITextMeshProUGUIEx, "HeaderGui/ScoreCounter/ScoreCounterText")
    self.possibleMatchesText = self:AddComponent(UITextMeshProUGUIEx, "HeaderGui/PossibleMatchesCounter/CounterText")
    self.buttonToMap         = self:AddComponent(UIButton, "HeaderGui/ButtonToMap")
    self.buttonMenu          = self:AddComponent(UIButton, "HeaderGui/ButtonMenu")

    local footer = "FooterGui/FooterPanel/PanelScroll/ViewPort/Content/"
    self.shuffleButton     = self:AddComponent(UIButton, footer .. "ShuffleButton")
    self.shufflesCountText = self:AddComponent(UITextMeshProUGUIEx, footer .. "ShuffleButton/CounterPanel/ShufflesCountText")
    self.hintButton        = self:AddComponent(UIButton, footer .. "HintButton")
    self.hintsCountText    = self:AddComponent(UITextMeshProUGUIEx, footer .. "HintButton/CounterPanel/HintsCountText")
    self.undoButton        = self:AddComponent(UIButton, footer .. "UndoButton")
    self.undoCountsText    = self:AddComponent(UITextMeshProUGUIEx, footer .. "UndoButton/CounterPanel/UndoCountsText")

    if self.buttonToMap then
        self.buttonToMap:SetOnClick(BindCallback(self, self.OnToMapClick))
    end
    if self.buttonMenu then
        self.buttonMenu:SetOnClick(BindCallback(self, self.OnMenuClick))
    end
    if self.shuffleButton then
        self.shuffleButton:SetOnClick(BindCallback(self, self.OnShuffleClick))
    end
    if self.hintButton then
        self.hintButton:SetOnClick(BindCallback(self, self.OnHintClick))
    end
    if self.undoButton then
        self.undoButton:SetOnClick(BindCallback(self, self.OnUndoClick))
    end
end

--- 按原项目 CanvasScaler 规则换算 HUD 比例，并保证「牌槽 / 棋盘 / 底部按钮」三者互不重叠
-- 布局策略（全部按根节点实际尺寸动态计算，不写死像素）：
--   1. HeaderGui / FooterGui / 牌槽 统一按 scale 缩放
--   2. 牌槽上移：顶边紧贴 HeaderGui 下沿 + TRAY_GAP
--   3. 棋盘下移：若棋盘顶边高于牌槽底边 + TRAY_BOARD_GAP，则整体下移；棋盘本身不做任何缩放
function MahjongPlayView:AdaptLayout()
    local scale = 0.4 * (Screen.width / REF_W) + 0.6 * (Screen.height / REF_H)
    if scale <= 0 then scale = 0.6326 end
    self.hudScale = scale

    local header = self.transform:Find("HeaderGui")
    local footer = self.transform:Find("FooterGui")
    if header then header:Set_localScale(scale, scale, 1) end
    if footer then footer:Set_localScale(scale, scale, 1) end
    if self.trayView then self.trayView:SetScale(scale) end

    local rootRT = self.rectTransform
    if not rootRT then return end
    local rootH = rootRT.rect.height
    if not rootH or rootH <= 0 then
        -- 窗口刚创建时 rect 可能还没生效：延后几帧重试，否则牌槽会停在默认位置与棋盘重叠
        self.layoutValid = false
        self.layoutRetry = (self.layoutRetry or 0) + 1
        if self.layoutRetry <= LAYOUT_RETRY_MAX then
            TimerManager:GetInstance():DelayNextFrameAction(function()
                if self:IsDestroy() then return end
                self:AdaptLayout()
            end)
        else
            Logger.Log("[MahjongPlayView] layout retry exhausted, keep prefab defaults")
        end
        return
    end
    self.layoutValid = true
    self.layoutRetry = 0

    -- Header / Footer 实际占用高度（rect 不含缩放，需乘自身 localScale）
    local headerH = 0
    local headerRT = GetRect(header)
    if headerRT then headerH = headerRT.rect.height * headerRT.localScale.y end

    local footerH = 0
    local footerPanelRT = GetRect(self.transform:Find("FooterGui/FooterPanel"))
    if footerPanelRT then
        footerH = footerPanelRT.rect.height * (footer and footer.localScale.y or scale)
    end

    -- 牌槽上移：紧贴 Header 下沿
    local trayTop = headerH + TRAY_GAP
    if self.trayView then self.trayView:SetTopOffset(trayTop) end
    local trayBottom = trayTop + (self.trayView and self.trayView:GetPanelHeight() or 0)

    -- 棋盘下移：保证棋盘顶边在牌槽底边之下
    local game = MahjongGame.GetInstance()
    local view = game and game.view
    local boardRT = self.boardContainer and self.boardContainer.rectTransform
    if not view or not boardRT then return end

    local halfH = view:GetContentHalfHeight()
    -- 记录 prefab 原始缩放，避免多次布局（换关）后缩放被累乘
    if not self.boardBaseScale then
        self.boardBaseScale = { x = boardRT.localScale.x, y = boardRT.localScale.y }
    end
    local sx, sy = self.boardBaseScale.x, self.boardBaseScale.y

    -- 可用纵向空间：牌槽底边 → Footer 顶边（仅用于空间提示，不再据此压缩棋盘）
    local avail = rootH - (trayBottom + TRAY_BOARD_GAP) - (footerH + FOOTER_GAP)
    local need = halfH * 2 * sy
    -- 按需求：Board 不带任何缩放，空间不足也不压缩；
    -- 如需恢复自动等比避让，取消下面被注释的压缩段即可（MIN_BOARD_SCALE 一并恢复生效）。
    -- if avail > 0 and need > avail then
    --     local k = avail / need
    --     if k < MIN_BOARD_SCALE then k = MIN_BOARD_SCALE end
    --     sx, sy = sx * k, sy * k
    --     Logger.Log(string.format(
    --         "[MahjongPlayView] 棋盘缩放以避让牌槽 k=%.3f scale=(%.3f,%.3f)", k, sx, sy))
    -- end
    if avail > 0 and need > avail then
        Logger.Log(string.format(
            "[MahjongPlayView] 棋盘高度超出可用空间（不缩放）：need=%.0f avail=%.0f", need, avail))
    end
    local boardTop = rootH / 2 - halfH * sy          -- 未下移时棋盘顶边距窗口顶部
    local shift = trayBottom + TRAY_BOARD_GAP - boardTop
    if shift < 0 then shift = 0 end
    -- Debug 覆盖：nil 时完全沿用自动计算结果，保证默认行为不变
    local finalSx = (layoutOverride.scaleX ~= nil) and layoutOverride.scaleX or sx
    local finalSy = (layoutOverride.scaleY ~= nil) and layoutOverride.scaleY or sy
    local finalY  = (layoutOverride.posY ~= nil) and layoutOverride.posY or -shift
    boardRT.localScale = Vector3(finalSx, finalSy, 1)
    boardRT.anchoredPosition = Vector2(0, finalY)

    self.lastBoard = game.board
    Logger.Log(string.format(
        "[MahjongPlayView] layout rootH=%.0f headerH=%.0f trayTop=%.0f trayBottom=%.0f footerH=%.0f boardHalf=%.0f scaleY=%.3f shift=%.0f finalScale=(%.3f,%.3f) finalY=%.1f",
        rootH, headerH, trayTop, trayBottom, footerH, halfH, sy, shift, finalSx, finalSy, finalY))
end

--- 关卡切换后棋盘尺寸会变，需要重新做一次避让布局
function MahjongPlayView:RefreshLayoutIfNeeded()
    local game = MahjongGame.GetInstance()
    if game and game.board ~= self.lastBoard then
        self:AdaptLayout()
    elseif self.layoutValid == false then
        self:AdaptLayout()   -- 上次布局因 rect 未就绪而跳过，这里补一次
    end
end

--- 启动玩法关卡：挑战日历选中日期时走确定性挑战棋盘，否则走主线关卡
function MahjongPlayView:StartGame()
    local game = MahjongGame.GetInstance()
    local renderOpts = {
        uiContainer = self.boardContainer,
        onTileClick = function(id) game:OnTileClicked(id) end,
    }
    local pendingDateKey = Challenge.ConsumePendingDateKey()
    if pendingDateKey then
        if game:LoadChallenge(pendingDateKey, self.boardContainer.transform, renderOpts) then
            Logger.Log("[MahjongPlayView] challenge board created, dateKey=" .. tostring(pendingDateKey))
            return
        end
        Logger.LogError("[MahjongPlayView] 挑战棋盘加载失败，回退主线关卡: " .. tostring(pendingDateKey))
    end
    local level = game:GetStartLevel()
    game:LoadLevel(level, self.boardContainer.transform, renderOpts)
    Logger.Log("[MahjongPlayView] board created, level=" .. tostring(level))
end

function MahjongPlayView:OnEnable()
    base.OnEnable(self)
    self:RefreshWindow()
    self:StartBgm()
end

--- 麻将背景音乐循环（受 SettingKeys.BG_MUSIC_ON 控制）
function MahjongPlayView:StartBgm()
    if self.bgmId then return end
    if not Setting:GetPublicBool(SettingKeys.BG_MUSIC_ON, true) then return end
    self.bgmId = CS.GameEntry.Sound:PlayEffect(_ToID(SoundAssets.Mahjong_LoopMelody), true, 1.0)
end

function MahjongPlayView:StopBgm()
    if self.bgmId then
        CS.GameEntry.Sound:StopSound(self.bgmId)
        self.bgmId = nil
    end
end

function MahjongPlayView:OnToggleMusic(on)
    if on then self:StartBgm() else self:StopBgm() end
end

--- 刷新全部 HUD 数值
function MahjongPlayView:RefreshWindow()
    local ctrl = self.ctrl
    if not ctrl then return end

    local function setText(comp, value)
        if comp then comp:SetText(tostring(value)) end
    end

    -- 挑战态顶部展示「YYYY-MM-DD · 变体名」并隐藏「LEVEL」标签；主线保持原样
    local isChallenge = ctrl:IsChallenge()
    if self.levelLabel then self.levelLabel:SetActive(not isChallenge) end
    if isChallenge then
        setText(self.levelNumberText, ctrl:GetLevelTitle())
    else
        setText(self.levelNumberText, ctrl:GetCurrentLevel())
    end
    setText(self.scoreCounterText,    ctrl:GetScore())
    setText(self.possibleMatchesText, ctrl:GetPossibleMatches())
    setText(self.shufflesCountText,   ctrl:GetShuffleCount())
    setText(self.hintsCountText,      ctrl:GetHintCount())
    setText(self.undoCountsText,      ctrl:GetUndoCount())
    -- 道具按钮可用态随变体规则刷新（纯净日禁用提示/洗牌等）
    if self.shuffleButton then self.shuffleButton:SetInteractable(ctrl:IsPropEnabled("shuffle")) end
    if self.hintButton then self.hintButton:SetInteractable(ctrl:IsPropEnabled("hint")) end
    if self.undoButton then self.undoButton:SetInteractable(ctrl:IsPropEnabled("undo")) end
    self:RefreshComboHud()
    if self.trayView then
        self.trayView:SetTray(MahjongGame.GetInstance():GetTray())
    end
    -- 换关后棋盘尺寸变化，重新做一次牌槽/棋盘避让
    self:RefreshLayoutIfNeeded()
end

--- 连击 / 倍率飘字：仅在成功消除（seq 变化）时弹一条，位置跟随最后选中的牌
-- 要换特效只需替换 Scene/Mahjong/MahjongComboFx.lua 或本方法，
-- 数据源（ctrl:GetComboFxSeq / GetComboLevel / GetComboMultiplier / GetLastPickWorldPos）不变。
function MahjongPlayView:RefreshComboHud()
    if not self.comboFx then return end
    local ctrl = self.ctrl
    local seq = ctrl and ctrl:GetComboFxSeq() or 0
    local level = ctrl and ctrl:GetComboLevel() or 1
    if seq ~= (self.lastComboFxSeq or 0) then
        self.lastComboFxSeq = seq
        if level >= 2 then
            self.comboFx:Play(ctrl:GetLastPickWorldPos(), level, ctrl:GetComboMultiplier())
        else
            self.comboFx:Clear()
        end
    elseif level < 2 then
        -- 撤销 / 重开等断连刷新：清掉残留飘字
        self.comboFx:Clear()
    end
end

--- 事件回调：只更新可配对数
function MahjongPlayView:OnPossibleMatches(count)
    if self.possibleMatchesText then
        self.possibleMatchesText:SetText(tostring(count or 0))
    end
end

--- 事件回调：全部 HUD 刷新
function MahjongPlayView:OnHudRefresh()
    self:RefreshWindow()
end

--- 事件回调：胜利弹窗（挑战态打开专属挑战胜利界面，展示榜单分 = 积分 + 时间奖励）
function MahjongPlayView:OnWinEvent()
    local game = MahjongGame.GetInstance()
    local winName = (game and game:IsChallenge()) and UIWindowNames.MahjongChallengeWin
        or UIWindowNames.MahjongWin
    UIManager:GetInstance():OpenWindow(winName)
end

--- 事件回调：无可配对且无法洗牌，弹失败窗
function MahjongPlayView:OnNoMatchesEvent()
    UIManager:GetInstance():OpenWindow(UIWindowNames.MahjongLose)
end

function MahjongPlayView:OnToMapClick()
    self.ctrl:BackToMap()
end

function MahjongPlayView:OnMenuClick()
    self.ctrl:OpenSettings()
end

function MahjongPlayView:OnShuffleClick()
    self.ctrl:UseShuffle()
    self:RefreshWindow()
end

function MahjongPlayView:OnHintClick()
    self.ctrl:UseHint()
    self:RefreshWindow()
end

function MahjongPlayView:OnUndoClick()
    self.ctrl:Undo()
    self:RefreshWindow()
end

function MahjongPlayView:OnAddListener()
    base.OnAddListener(self)
    self.hudRefreshCb = BindCallback(self, self.OnHudRefresh)
    self.possibleMatchesCb = BindCallback(self, self.OnPossibleMatches)
    self.winCb = BindCallback(self, self.OnWinEvent)
    self.noMatchesCb = BindCallback(self, self.OnNoMatchesEvent)
    self.toggleMusicCb = BindCallback(self, self.OnToggleMusic)
    local em = EventManager:GetInstance()
    em:AddListener(EventId.MahjongHudRefresh, self.hudRefreshCb)
    em:AddListener(EventId.MahjongPossibleMatches, self.possibleMatchesCb)
    em:AddListener(EventId.MahjongWin, self.winCb)
    em:AddListener(EventId.MahjongNoMatches, self.noMatchesCb)
    em:AddListener(EventId.MahjongToggleMusic, self.toggleMusicCb)
end

function MahjongPlayView:OnRemoveListener()
    base.OnRemoveListener(self)
    local em = EventManager:GetInstance()
    if self.hudRefreshCb then
        em:RemoveListener(EventId.MahjongHudRefresh, self.hudRefreshCb)
    end
    if self.possibleMatchesCb then
        em:RemoveListener(EventId.MahjongPossibleMatches, self.possibleMatchesCb)
    end
    if self.winCb then
        em:RemoveListener(EventId.MahjongWin, self.winCb)
    end
    if self.noMatchesCb then
        em:RemoveListener(EventId.MahjongNoMatches, self.noMatchesCb)
    end
    if self.toggleMusicCb then
        em:RemoveListener(EventId.MahjongToggleMusic, self.toggleMusicCb)
    end
    self.hudRefreshCb = nil
    self.possibleMatchesCb = nil
    self.winCb = nil
    self.noMatchesCb = nil
    self.toggleMusicCb = nil
    self:RemoveAllUIListeners()
end

function MahjongPlayView:OnDisable()
    self:StopBgm()
    base.OnDisable(self)
end

function MahjongPlayView:OnDestroy()
    self:StopBgm()
    local game = MahjongGame.GetInstance()
    if game then game:SetTrayView(nil) end
    -- 停掉连击飘字与所有麻将补间（飞行 / 抖动 / 槽位脉冲），避免回调碰到已销毁节点
    if self.comboFx then self.comboFx:Destroy(); self.comboFx = nil end
    MahjongTween.StopAll()
    if self.trayView then
        self.trayView:Destroy()
        self.trayView = nil
    end
    -- 窗口销毁即棋盘销毁：清掉玩法侧对已销毁 UI 节点的引用，避免悬空
    MahjongGame.GetInstance():Destroy()
    base.OnDestroy(self)
end

return MahjongPlayView
