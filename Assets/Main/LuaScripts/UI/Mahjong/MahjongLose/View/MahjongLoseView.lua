--[[
-- 麻将 失败弹窗 - 视图
-- 节点路径对应干净副本 MahjongLose.prefab（由源 prefab 剔除 C# 控制器后的副本）
--]]
local MahjongLoseView = BaseClass("MahjongLoseView", UIBaseView)
local base = UIBaseView

function MahjongLoseView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function MahjongLoseView:ComponentDefine()
    self.titleText = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/SettingsPanel/TextTitle")
    self.shuffleCountText = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/SettingsPanel/Shuffleicon/CounterPanel/ShufflesCountText")
    self.closeBtn = self:AddComponent(UIButton, "GuiMask/SettingsPanel/ButtonClose")
    self.restartBtn = self:AddComponent(UIButton, "GuiMask/SettingsPanel/ButtonRestartLevel")
    self.shuffleBtn = self:AddComponent(UIButton, "GuiMask/SettingsPanel/ButtonShuffle")
    self.closeBtn:SetOnClick(BindCallback(self, self.OnCloseClick))
    self.restartBtn:SetOnClick(BindCallback(self, self.OnRestartClick))
    self.shuffleBtn:SetOnClick(BindCallback(self, self.OnShuffleClick))
end

function MahjongLoseView:DataDefine()
end

function MahjongLoseView:DataDestroy()
end

function MahjongLoseView:OnEnable()
    base.OnEnable(self)
    self:RefreshWindow()
    SoundUtil.PlayEffect(SoundAssets.Mahjong_LevelFail)
end

--- 刷新窗口数据（桥接 C# 核心层）
function MahjongLoseView:RefreshWindow()
    local reason = self.ctrl:GetLoseReason()
    if self.titleText then
        if reason == "tray" then
            self.titleText:SetText("TRAY FULL")
        else
            self.titleText:SetText("NO MOVES")
        end
    end
    local sc = self.ctrl:GetShuffleCount()
    if self.shuffleCountText then
        self.shuffleCountText:SetText(tostring(sc))
    end
    -- 没有洗牌次数时隐藏洗牌按钮，避免点了没反应
    if self.shuffleBtn then
        self.shuffleBtn:SetActive(sc > 0)
    end
end

function MahjongLoseView:OnCloseClick()
    self.ctrl:CloseSelf()
end

function MahjongLoseView:OnRestartClick()
    self.ctrl:RestartLevel()
end

function MahjongLoseView:OnShuffleClick()
    self.ctrl:Shuffle()
end
function MahjongLoseView:OnAddListener()
    base.OnAddListener(self)
end

function MahjongLoseView:OnRemoveListener()
    base.OnRemoveListener(self)
    self:RemoveAllUIListeners()
end

function MahjongLoseView:OnDisable()
    base.OnDisable(self)
end

function MahjongLoseView:OnDestroy()
    self:DataDestroy()
    base.OnDestroy(self)
end

return MahjongLoseView
