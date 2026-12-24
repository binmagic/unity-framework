--[[
-- 麻将游戏内页 - 视图（全 Lua 化，窗口内 UI 棋盘版）
--
-- 职责：用代码动态创建 Board 棋盘容器 + HUD（6 个 Text + 5 个 Button）挂在本窗口根节点下，
--       启动 MahjongGame 关卡，响应事件广播刷新数值，并在胜利/无解时自动弹出胜负窗口。
--
-- 设计要点（对齐 lianlian / 框架规范）：
-- - 窗口 prefab 由 UIManager 运行时加载并挂到 GameFramework2D/UI/UIContainer/<Layer> 下。
-- - 棋盘不再是独立的 2D 场景节点：Board 容器由代码创建在本窗口内，牌由 MahjongView
--   用 RectTransform + UIImage + UIButton 动态生成，随窗口创建/销毁，无独立相机与射线轮询。
-- - HUD 节点全部由代码创建（GameObject + UnityEngine.UI.Text/Image/Button），
--   再用框架 AddComponent(UIText/UIButton, go) 绑定，与 lianlian 的窗口内组件绑定同一范式。
--]]
local MahjongGame = require "DataCenter.Mahjong.MahjongGame"
local MahjongPlayView = BaseClass("MahjongPlayView", UIBaseView)
local base = UIBaseView

local GameObject = CS.UnityEngine.GameObject
local Vector2 = CS.UnityEngine.Vector2
local Color = CS.UnityEngine.Color
local Font = CS.UnityEngine.Font
local Resources = CS.UnityEngine.Resources
local RectTransform = typeof(CS.UnityEngine.RectTransform)
local UnityText = typeof(CS.UnityEngine.UI.Text)
local UnityImage = typeof(CS.UnityEngine.UI.Image)
local UnityButton = typeof(CS.UnityEngine.UI.Button)
local TextAnchor = CS.UnityEngine.TextAnchor

local TEXT_COLOR = Color(1, 1, 1, 1)
local BUTTON_COLOR = Color(0.18, 0.28, 0.42, 0.92)

--- 新建一个 RectTransform 子节点（锚点居中，按像素定位）
local function NewRect(name, parent, px, py, w, h)
    local go = GameObject(name, RectTransform)
    local rt = go.transform
    rt:SetParent(parent, false)
    rt.anchorMin = Vector2(0.5, 0.5)
    rt.anchorMax = Vector2(0.5, 0.5)
    rt.pivot = Vector2(0.5, 0.5)
    rt.anchoredPosition = Vector2(px, py)
    rt.sizeDelta = Vector2(w, h)
    return go
end

--- 取得内置字体（Unity 2022 为 LegacyRuntime.ttf，旧版回退 Arial.ttf）
local function GetBuiltinFont()
    local f = Resources.GetBuiltinResource(typeof(Font), "LegacyRuntime.ttf")
    if not f then f = Resources.GetBuiltinResource(typeof(Font), "Arial.ttf") end
    if not f then f = Font.CreateDynamicFontFromOSFont("Arial", 28) end
    return f
end

--- 新建一个 Text 子节点
local function NewText(name, parent, px, py, w, h, text, font)
    local go = NewRect(name, parent, px, py, w, h)
    local t = go:AddComponent(UnityText)
    t.font = font
    t.fontSize = 26
    t.alignment = TextAnchor.MiddleCenter
    t.color = TEXT_COLOR
    t.raycastTarget = false
    t.text = text or ""
    return go
end

--- 新建一个 Button 子节点（自带 Image 作为点击目标 + Text 作为标签）
local function NewButton(name, parent, px, py, w, h, label, font)
    local go = NewRect(name, parent, px, py, w, h)
    local img = go:AddComponent(UnityImage)
    img.color = BUTTON_COLOR
    img.raycastTarget = true
    go:AddComponent(UnityButton)                 -- Selectable 会自动取本节点 Image 作 targetGraphic
    NewText("Text", go.transform, 0, 0, w, h, label, font)
    return go
end

function MahjongPlayView:OnCreate()
    base.OnCreate(self)
    self:CreateBoard()
    self:CreateHud()
end

--- 代码动态创建窗口内 Board 棋盘容器，并启动玩法关卡
--- 棋盘与 HUD 同属本窗口，Board 位于 GuiMask 之后、HUD 之下（sibling 顺序保证层级）
function MahjongPlayView:CreateBoard()
    local go = GameObject("Board", RectTransform)
    local rt = go.transform
    rt:SetParent(self.transform, false)
    rt.anchorMin = Vector2(0, 0)
    rt.anchorMax = Vector2(1, 1)
    rt.pivot = Vector2(0.5, 0.5)
    rt.anchoredPosition = Vector2(0, 0)
    rt.sizeDelta = Vector2(0, 0)
    rt:SetSiblingIndex(1)                     -- GuiMask(0) 之后，TopBar/BottomBar 之前
    self.boardContainer = self:AddComponent(UIBaseContainer, go)

    local game = MahjongGame.GetInstance()
    local level = game:GetStartLevel()
    game:LoadLevel(level, self.boardContainer.transform, {
        uiContainer = self.boardContainer,
        onTileClick = function(id) game:OnTileClicked(id) end,
    })

    -- 内容适配：按 Board 实际像素与盘面尺寸等比缩放（与 lianlian 的 Board 缩放同一手法）
    local board = game.board
    if board then
        local boardRt = self.boardContainer.rectTransform   -- 真正的 RectTransform（框架组件已缓存）
        local bw, bh = boardRt.rect.width, boardRt.rect.height
        local CELL = 70
        local contentW = board.horSize * CELL + 179 / 100 * CELL
        local contentH = board.vertSize * CELL + 222 / 100 * CELL
        if bw > 0 and bh > 0 and contentW > 0 and contentH > 0 then
            local s = math.min(bw / contentW, bh / contentH)
            self.boardContainer.transform:Set_localScale(s, s, 1)
        end
    end
    Logger.Log("[MahjongPlayView] board created, level=" .. tostring(level))
end

--- 代码动态创建 HUD 并绑定框架 UI 组件
function MahjongPlayView:CreateHud()
    local root = self.transform
    local font = GetBuiltinFont()

    -- 顶部信息栏
    local topBar = NewRect("TopBar", root, 0, -70, 1000, 110)
    self.levelNumberText     = self:AddComponent(UIText, NewText("LevelNumberText", topBar.transform, -400, 0, 160, 60, "1", font))
    self.scoreCounterText    = self:AddComponent(UIText, NewText("ScoreCounterText", topBar.transform, -220, 0, 200, 60, "0", font))
    self.possibleMatchesText = self:AddComponent(UIText, NewText("CounterText", topBar.transform, -20, 0, 200, 60, "0", font))
    self.buttonToMap         = self:AddComponent(UIButton, NewButton("ButtonToMap", topBar.transform, 240, 0, 160, 70, "MAP", font))
    self.buttonMenu          = self:AddComponent(UIButton, NewButton("ButtonMenu", topBar.transform, 420, 0, 160, 70, "MENU", font))

    -- 底部道具栏（计数文字作为按钮子节点）
    local bottomBar = NewRect("BottomBar", root, 0, 90, 800, 110)
    self.shuffleButton = self:AddComponent(UIButton, NewButton("ShuffleButton", bottomBar.transform, -260, 0, 200, 80, "SHUFFLE", font))
    self.shufflesCountText = self:AddComponent(UIText, NewText("ShufflesCountText", self.shuffleButton.transform, 0, -26, 60, 36, "5", font))
    self.hintButton = self:AddComponent(UIButton, NewButton("HintButton", bottomBar.transform, 0, 0, 200, 80, "HINT", font))
    self.hintsCountText = self:AddComponent(UIText, NewText("HintsCountText", self.hintButton.transform, 0, -26, 60, 36, "5", font))
    self.undoButton = self:AddComponent(UIButton, NewButton("UndoButton", bottomBar.transform, 260, 0, 200, 80, "UNDO", font))
    self.undoCountsText = self:AddComponent(UIText, NewText("UndoCountsText", self.undoButton.transform, 0, -26, 60, 36, "0", font))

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

function MahjongPlayView:OnEnable()
    base.OnEnable(self)
    self:RefreshWindow()
end

--- 刷新全部 HUD 数值
function MahjongPlayView:RefreshWindow()
    local ctrl = self.ctrl
    if not ctrl then return end

    local function setText(comp, value)
        if comp then comp:SetText(tostring(value)) end
    end

    setText(self.levelNumberText,     ctrl:GetCurrentLevel())
    setText(self.scoreCounterText,    ctrl:GetScore())
    setText(self.possibleMatchesText, ctrl:GetPossibleMatches())
    setText(self.shufflesCountText,   ctrl:GetShuffleCount())
    setText(self.hintsCountText,      ctrl:GetHintCount())
    setText(self.undoCountsText,      ctrl:GetUndoCount())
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

--- 事件回调：胜利弹窗
function MahjongPlayView:OnWinEvent()
    UIManager:GetInstance():OpenWindow(UIWindowNames.MahjongWin)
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
    local em = EventManager:GetInstance()
    em:AddListener(EventId.MahjongHudRefresh, self.hudRefreshCb)
    em:AddListener(EventId.MahjongPossibleMatches, self.possibleMatchesCb)
    em:AddListener(EventId.MahjongWin, self.winCb)
    em:AddListener(EventId.MahjongNoMatches, self.noMatchesCb)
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
    self.hudRefreshCb = nil
    self.possibleMatchesCb = nil
    self.winCb = nil
    self.noMatchesCb = nil
    self:RemoveAllUIListeners()
end

function MahjongPlayView:OnDisable()
    base.OnDisable(self)
end

function MahjongPlayView:OnDestroy()
    -- 窗口销毁即棋盘销毁：清掉玩法侧对已销毁 UI 节点的引用，避免悬空
    MahjongGame.GetInstance():Destroy()
    base.OnDestroy(self)
end

return MahjongPlayView
