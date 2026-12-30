--[[
-- [INPUT]: 依赖 PangMenGame、PangMenSettingsModel、UIBaseView/UIButton/UISlider/UITMPInput/UITextMeshProUGUI、CommonUtil/App
-- [OUTPUT]: 绑定 PangMenSettings 预制体，刷新设置首页/二级页，处理声音/体验/存档/关于与协议弹窗、GM 调试弹窗、Toast（支持指定时长）
-- [POS]: P4 设置窗口视图层，对应 H5 ui/lobby.js openSettings/settingsPage 与 ui/settingsPanel.js 的控件行为
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"
local PangMenSettingsModel = require "UI.PangMen.Settings.PangMenSettingsModel"

local PangMenSettingsView = BaseClass("PangMenSettingsView", UIBaseView)
local base = UIBaseView

local TOAST_SECONDS = 1.8

function PangMenSettingsView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function PangMenSettingsView:ComponentDefine()
    self.titleText = self:AddComponent(UITextMeshProUGUI, "TitleText")
    self.closeBtn = self:AddComponent(UIButton, "CloseBtn")

    self.homePanel = self:AddComponent(UIBaseComponent, "HomePanel")
    self.soundPage = self:AddComponent(UIBaseComponent, "SoundPage")
    self.feelPage = self:AddComponent(UIBaseComponent, "FeelPage")
    self.savePage = self:AddComponent(UIBaseComponent, "SavePage")
    self.aboutPage = self:AddComponent(UIBaseComponent, "AboutPage")

    self.soundCard = self:AddComponent(UIButton, "HomePanel/SoundCard")
    self.soundCardValue = self:AddComponent(UITextMeshProUGUI, "HomePanel/SoundCard/Value")
    self.feelCard = self:AddComponent(UIButton, "HomePanel/FeelCard")
    self.feelCardValue = self:AddComponent(UITextMeshProUGUI, "HomePanel/FeelCard/Value")
    self.saveCard = self:AddComponent(UIButton, "HomePanel/SaveCard")
    self.saveCardValue = self:AddComponent(UITextMeshProUGUI, "HomePanel/SaveCard/Value")
    self.aboutCard = self:AddComponent(UIButton, "HomePanel/AboutCard")
    self.aboutCardValue = self:AddComponent(UITextMeshProUGUI, "HomePanel/AboutCard/Value")
    self.statsText = self:AddComponent(UITextMeshProUGUI, "HomePanel/StatsText")

    self.soundBackBtn = self:AddComponent(UIButton, "SoundPage/BackBtn")
    self.soundTitleText = self:AddComponent(UITextMeshProUGUI, "SoundPage/PageTitle")
    self.musicSwitchBtn = self:AddComponent(UIButton, "SoundPage/MusicSwitchBtn")
    self.musicSwitchText = self:AddComponent(UITextMeshProUGUI, "SoundPage/MusicSwitchBtn/Text")
    self.musicVolumePct = self:AddComponent(UITextMeshProUGUI, "SoundPage/MusicVolumePct")
    self.musicVolumeSlider = self:AddComponent(UISlider, "SoundPage/MusicVolumeSlider")
    self.sfxSwitchBtn = self:AddComponent(UIButton, "SoundPage/SfxSwitchBtn")
    self.sfxSwitchText = self:AddComponent(UITextMeshProUGUI, "SoundPage/SfxSwitchBtn/Text")
    self.sfxVolumePct = self:AddComponent(UITextMeshProUGUI, "SoundPage/SfxVolumePct")
    self.sfxVolumeSlider = self:AddComponent(UISlider, "SoundPage/SfxVolumeSlider")

    self.feelBackBtn = self:AddComponent(UIButton, "FeelPage/BackBtn")
    self.feelTitleText = self:AddComponent(UITextMeshProUGUI, "FeelPage/PageTitle")
    self.vibrateSwitchBtn = self:AddComponent(UIButton, "FeelPage/VibrateSwitchBtn")
    self.vibrateSwitchText = self:AddComponent(UITextMeshProUGUI, "FeelPage/VibrateSwitchBtn/Text")
    self.qualityHighBtn = self:AddComponent(UIButton, "FeelPage/QualityHighBtn")
    self.qualityHighText = self:AddComponent(UITextMeshProUGUI, "FeelPage/QualityHighBtn/Text")
    self.qualityLowBtn = self:AddComponent(UIButton, "FeelPage/QualityLowBtn")
    self.qualityLowText = self:AddComponent(UITextMeshProUGUI, "FeelPage/QualityLowBtn/Text")
    self.guideSwitchBtn = self:AddComponent(UIButton, "FeelPage/GuideSwitchBtn")
    self.guideSwitchText = self:AddComponent(UITextMeshProUGUI, "FeelPage/GuideSwitchBtn/Text")

    self.saveBackBtn = self:AddComponent(UIButton, "SavePage/BackBtn")
    self.saveTitleText = self:AddComponent(UITextMeshProUGUI, "SavePage/PageTitle")
    self.exportBtn = self:AddComponent(UIButton, "SavePage/ExportBtn")
    self.importBtn = self:AddComponent(UIButton, "SavePage/ImportBtn")
    self.resetBtn = self:AddComponent(UIButton, "SavePage/ResetBtn")
    self.importInput = self:AddComponent(UITMPInput, "SavePage/ImportInput")

    self.aboutBackBtn = self:AddComponent(UIButton, "AboutPage/BackBtn")
    self.aboutTitleText = self:AddComponent(UITextMeshProUGUI, "AboutPage/PageTitle")
    self.termsBtn = self:AddComponent(UIButton, "AboutPage/TermsBtn")
    self.privacyBtn = self:AddComponent(UIButton, "AboutPage/PrivacyBtn")
    self.ratingBtn = self:AddComponent(UIButton, "AboutPage/RatingBtn")
    self.feedbackBtn = self:AddComponent(UIButton, "AboutPage/FeedbackBtn")
    self.versionText = self:AddComponent(UITextMeshProUGUI, "AboutPage/VersionText")

    self.docMask = self:AddComponent(UIBaseComponent, "DocMask")
    self.docMaskBtn = self:AddComponent(UIButton, "DocMask/DocMaskBtn")
    self.docTitleText = self:AddComponent(UITextMeshProUGUI, "DocMask/DocBox/DocTitle")
    self.docBodyText = self:AddComponent(UITextMeshProUGUI, "DocMask/DocBox/DocBody")
    self.docCopyBtn = self:AddComponent(UIButton, "DocMask/DocBox/DocCopyBtn")
    self.docCopyText = self:AddComponent(UITextMeshProUGUI, "DocMask/DocBox/DocCopyBtn/Text")
    self.docCloseBtn = self:AddComponent(UIButton, "DocMask/DocBox/DocCloseBtn")

    self.confirmMask = self:AddComponent(UIBaseComponent, "ConfirmMask")
    self.confirmText = self:AddComponent(UITextMeshProUGUI, "ConfirmMask/ConfirmBox/ConfirmText")
    self.confirmYesBtn = self:AddComponent(UIButton, "ConfirmMask/ConfirmBox/ConfirmYesBtn")
    self.confirmNoBtn = self:AddComponent(UIButton, "ConfirmMask/ConfirmBox/ConfirmNoBtn")

    self.gmBtn = self:AddComponent(UIButton, "HomePanel/GmBtn")
    self.gmMask = self:AddComponent(UIBaseComponent, "GmMask")
    self.gmMaskBtn = self:AddComponent(UIButton, "GmMask/GmMaskBtn")
    self.gmCloseBtn = self:AddComponent(UIButton, "GmMask/GmBox/GmCloseBtn")
    self.gmInfo = self:AddComponent(UITextMeshProUGUI, "GmMask/GmBox/GmInfo")
    self.gmLingBtn = self:AddComponent(UIButton, "GmMask/GmBox/GmLingBtn")
    self.gmDaoXingBtn = self:AddComponent(UIButton, "GmMask/GmBox/GmDaoXingBtn")
    self.gmRealmBtn = self:AddComponent(UIButton, "GmMask/GmBox/GmRealmBtn")
    self.gmItemInput = self:AddComponent(UITMPInput, "GmMask/GmBox/GmItemInput")
    self.gmItemBtn = self:AddComponent(UIButton, "GmMask/GmBox/GmItemBtn")

    self.toastText = self:AddComponent(UITextMeshProUGUI, "ToastText")

    self.soundCard:SetOnClick(BindCallback(self, function() self:GoPage('sound') end))
    self.feelCard:SetOnClick(BindCallback(self, function() self:GoPage('feel') end))
    self.saveCard:SetOnClick(BindCallback(self, function() self:GoPage('save') end))
    self.aboutCard:SetOnClick(BindCallback(self, function() self:GoPage('about') end))

    self.soundBackBtn:SetOnClick(BindCallback(self, self.OnBackClick))
    self.feelBackBtn:SetOnClick(BindCallback(self, self.OnBackClick))
    self.saveBackBtn:SetOnClick(BindCallback(self, self.OnBackClick))
    self.aboutBackBtn:SetOnClick(BindCallback(self, self.OnBackClick))

    self.musicSwitchBtn:SetOnClick(BindCallback(self, self.OnMusicSwitchClick))
    self.sfxSwitchBtn:SetOnClick(BindCallback(self, self.OnSfxSwitchClick))
    self.musicVolumeSlider:SetOnValueChanged(BindCallback(self, self.OnMusicVolumeChanged))
    self.sfxVolumeSlider:SetOnValueChanged(BindCallback(self, self.OnSfxVolumeChanged))
    self.vibrateSwitchBtn:SetOnClick(BindCallback(self, self.OnVibrateSwitchClick))
    self.qualityHighBtn:SetOnClick(BindCallback(self, function() self:OnQualityClick('high') end))
    self.qualityLowBtn:SetOnClick(BindCallback(self, function() self:OnQualityClick('low') end))
    self.guideSwitchBtn:SetOnClick(BindCallback(self, self.OnGuideSwitchClick))

    self.exportBtn:SetOnClick(BindCallback(self, self.OnExportClick))
    self.importBtn:SetOnClick(BindCallback(self, self.OnImportClick))
    self.resetBtn:SetOnClick(BindCallback(self, self.OnResetClick))

    self.termsBtn:SetOnClick(BindCallback(self, function() self:OpenDoc('terms') end))
    self.privacyBtn:SetOnClick(BindCallback(self, function() self:OpenDoc('privacy') end))
    self.ratingBtn:SetOnClick(BindCallback(self, function() self:OpenDoc('rating') end))
    self.feedbackBtn:SetOnClick(BindCallback(self, function() self:OpenDoc('feedback') end))

    self.docMaskBtn:SetOnClick(BindCallback(self, self.OnDocClose))
    self.docCopyBtn:SetOnClick(BindCallback(self, self.OnDocCopy))
    self.docCloseBtn:SetOnClick(BindCallback(self, self.OnDocClose))
    self.confirmYesBtn:SetOnClick(BindCallback(self, self.OnConfirmYes))
    self.confirmNoBtn:SetOnClick(BindCallback(self, self.OnConfirmNo))

    self.gmBtn:SetOnClick(BindCallback(self, self.OnGmOpen))
    self.gmMaskBtn:SetOnClick(BindCallback(self, self.OnGmClose))
    self.gmCloseBtn:SetOnClick(BindCallback(self, self.OnGmClose))
    self.gmLingBtn:SetOnClick(BindCallback(self, self.OnGmLingShi))
    self.gmDaoXingBtn:SetOnClick(BindCallback(self, self.OnGmDaoXing))
    self.gmRealmBtn:SetOnClick(BindCallback(self, self.OnGmRealmUp))
    self.gmItemBtn:SetOnClick(BindCallback(self, self.OnGmAddItem))

    self.closeBtn:SetOnClick(BindCallback(self, self.OnCloseClick))
end

function PangMenSettingsView:DataDefine()
    self.game = nil
    self.profile = nil
    self.page = 'home'
    self.doc = nil
    self.version = ''
    self.envText = '未知环境'
    self.toastTimer = 0
    self.syncing = false
    self.confirmAction = nil
end

function PangMenSettingsView:OnEnable()
    base.OnEnable(self)
    self.game = PangMenGame:GetInstance()
    self.profile = self.game.profile
    self.version = (App and App.GetVersion and App.GetVersion()) or ''
    self.envText = self:BuildEnvText()
    self.page = 'home'
    self.doc = nil
    self.toastTimer = 0
    self.syncing = false
    self.confirmAction = nil
    self.confirmMask:SetActive(false)
    self.gmMask:SetActive(false)
    self.gmItemInput:SetText('')
    self.importInput:SetText('')
    self:RefreshView()
end

function PangMenSettingsView:OnDisable()
    self.game = nil
    self.profile = nil
    self.doc = nil
    self.confirmAction = nil
    self.gmMask:SetActive(false)
    base.OnDisable(self)
end

function PangMenSettingsView:BuildEnvText()
    local env = '未知环境'
    pcall(function()
        env = tostring(CS.UnityEngine.Screen.width) .. '×' .. tostring(CS.UnityEngine.Screen.height)
            .. ' · ' .. tostring(CS.UnityEngine.SystemInfo.deviceModel)
    end)
    return env
end

function PangMenSettingsView:Update()
    -- 框架 UpdateManager 的回调不带参数，时间必须自己从 Unity 取，否则 toast 不会消失
    local dt = 0.016
    if CS and CS.UnityEngine and CS.UnityEngine.Time then
        dt = CS.UnityEngine.Time.deltaTime
    end
    if dt > 0.1 then dt = 0.1 end
    if self.toastTimer > 0 then
        self.toastTimer = self.toastTimer - dt
        if self.toastTimer <= 0 then
            self.toastTimer = 0
            self.toastText:SetText('')
        end
    end
end

function PangMenSettingsView:RefreshView()
    if not self.profile then return end
    local home = PangMenSettingsModel.home(self.profile, self.version)
    local byKey = {}
    for _, card in ipairs(home.cards) do byKey[card.key] = card end
    self.soundCardValue:SetText(byKey.sound and byKey.sound.value or '')
    self.feelCardValue:SetText(byKey.feel and byKey.feel.value or '')
    self.saveCardValue:SetText(byKey.save and byKey.save.value or '')
    self.aboutCardValue:SetText(byKey.about and byKey.about.value or '')
    self.statsText:SetText(home.statsText)
    self:RefreshGmPanel()

    local sound = PangMenSettingsModel.sound(self.profile)
    self.musicSwitchText:SetText(sound.musicSwitchText)
    self.musicVolumePct:SetText(sound.musicPct)
    self.syncing = true
    self.musicVolumeSlider:SetValue(sound.musicVolume)
    self.musicVolumeSlider:SetInteractable(sound.musicOn)
    self.sfxSwitchText:SetText(sound.sfxSwitchText)
    self.sfxVolumePct:SetText(sound.sfxPct)
    self.sfxVolumeSlider:SetValue(sound.sfxVolume)
    self.sfxVolumeSlider:SetInteractable(sound.sfxOn)
    self.syncing = false

    local feel = PangMenSettingsModel.feel(self.profile)
    self.vibrateSwitchText:SetText(feel.vibrateSwitchText)
    self.qualityHighText:SetText(feel.highLabel)
    self.qualityLowText:SetText(feel.lowLabel)
    self.guideSwitchText:SetText(feel.guideSwitchText)

    self.soundTitleText:SetText(PangMenSettingsModel.pageTitle('sound'))
    self.feelTitleText:SetText(PangMenSettingsModel.pageTitle('feel'))
    self.saveTitleText:SetText(PangMenSettingsModel.pageTitle('save'))
    self.aboutTitleText:SetText(PangMenSettingsModel.pageTitle('about'))
    self.versionText:SetText(home.versionText)

    self.homePanel:SetActive(self.page == 'home')
    self.soundPage:SetActive(self.page == 'sound')
    self.feelPage:SetActive(self.page == 'feel')
    self.savePage:SetActive(self.page == 'save')
    self.aboutPage:SetActive(self.page == 'about')

    self.docMask:SetActive(self.doc ~= nil)
    if self.doc then
        self.docTitleText:SetText(self.doc.title)
        self.docBodyText:SetText(self.doc.body)
        self.docCopyBtn:SetActive(self.doc.showCopy == true)
        self.docCopyText:SetText('复制信息')
    end
end

function PangMenSettingsView:GoPage(key)
    self.page = key
    self.doc = nil
    self:RefreshView()
end

function PangMenSettingsView:OnBackClick()
    self.page = 'home'
    self.doc = nil
    self:RefreshView()
end

function PangMenSettingsView:OnCloseClick()
    self.ctrl:Close()
end

function PangMenSettingsView:ShowToast(text, duration)
    if text == nil or text == '' then return end
    self.toastText:SetText(text)
    self.toastTimer = duration or TOAST_SECONDS
end

function PangMenSettingsView:OnMusicSwitchClick()
    if not self.profile then return end
    local sound = PangMenSettingsModel.sound(self.profile)
    self.profile:updateSettings({ musicOn = not sound.musicOn })
    self:RefreshView()
end

function PangMenSettingsView:OnSfxSwitchClick()
    if not self.profile then return end
    local sound = PangMenSettingsModel.sound(self.profile)
    self.profile:updateSettings({ sfxOn = not sound.sfxOn })
    self:RefreshView()
end

function PangMenSettingsView:OnMusicVolumeChanged(value)
    if not self.profile or self.syncing then return end
    self.profile:updateSettings({ musicVolume = value })
    self:RefreshView()
end

function PangMenSettingsView:OnSfxVolumeChanged(value)
    if not self.profile or self.syncing then return end
    self.profile:updateSettings({ sfxVolume = value })
    self:RefreshView()
end

function PangMenSettingsView:OnVibrateSwitchClick()
    if not self.profile then return end
    local feel = PangMenSettingsModel.feel(self.profile)
    local on = not feel.vibrateOn
    self.profile:updateSettings({ vibrateOn = on })
    if on then
        pcall(function()
            CS.MoreMountains.NiceVibrations.MMVibrationManager.Haptic(
                CS.MoreMountains.NiceVibrations.HapticTypes.MediumImpact)
        end)
    end
    self:RefreshView()
end

function PangMenSettingsView:OnQualityClick(key)
    if not self.profile then return end
    local feel = PangMenSettingsModel.feel(self.profile)
    if feel.quality == key then return end
    self.profile:updateSettings({ quality = key })
    self:RefreshView()
end

function PangMenSettingsView:OnGuideSwitchClick()
    if not self.profile then return end
    local on = not self.profile:guideOn()
    self.profile:setGuideOn(on)
    if not on and self.game and self.game.guide then
        self.game.guide:skipAll()
    end
    self:RefreshView()
end

function PangMenSettingsView:OnExportClick()
    if not self.profile then return end
    local ok, json = pcall(function() return self.profile:exportSave() end)
    if not ok or type(json) ~= 'string' or json == '' then
        self:ShowToast('导出失败，请稍后重试')
        return
    end
    local copied = pcall(function() CommonUtil.CopyTextToClipboard(json) end)
    if not copied then
        self:ShowToast('导出失败，请检查系统剪贴板')
        return
    end
    self:ShowToast(PangMenSettingsModel.exportMessage())
end

function PangMenSettingsView:OnImportClick()
    if not self.profile then return end
    local text = self.importInput:GetText() or ''
    text = text:match('^%s*(.-)%s*$') or ''
    if text == '' then
        self:ShowToast(PangMenSettingsModel.importEmptyMessage())
        return
    end
    self:ShowConfirm(PangMenSettingsModel.importConfirmText(), function() self:DoImport(text) end)
end

function PangMenSettingsView:DoImport(text)
    if not self.profile then return end
    local res = self.profile:importSave(text)
    if not res or not res.ok then
        self:ShowToast(PangMenSettingsModel.importFailedMessage(res and res.reason))
        return
    end
    local storyDone = self.profile:storyDone()
    local msg = PangMenSettingsModel.importSuccessMessageFor(res, self.game.cfg)
    local game = self.game
    if game and game.ReloadAfterImport then
        game:ReloadAfterImport()
    end
    if storyDone and game then
        -- 设置窗口随导入立刻关闭，提示交给重新打开的大厅 Toast 显示
        game:QueueToast(msg)
    end
end

function PangMenSettingsView:OnResetClick()
    if not self.profile then return end
    self:ShowConfirm(PangMenSettingsModel.resetConfirmText(), function()
        if self.game and self.game.ResetProfile then
            self.game:ResetProfile()
        else
            self.profile:reset()
        end
    end)
end

function PangMenSettingsView:OpenDoc(key)
    if not self.profile then return end
    self.doc = PangMenSettingsModel.doc(key, self.profile, self.version, self.envText)
    self:RefreshView()
end

function PangMenSettingsView:OnDocClose()
    self.doc = nil
    self:RefreshView()
end

function PangMenSettingsView:ShowConfirm(text, action)
    self.confirmText:SetText(text or '')
    self.confirmAction = action
    self.confirmMask:SetActive(true)
end

function PangMenSettingsView:OnConfirmYes()
    local action = self.confirmAction
    self.confirmAction = nil
    self.confirmMask:SetActive(false)
    if action then action() end
end

function PangMenSettingsView:OnConfirmNo()
    self.confirmAction = nil
    self.confirmMask:SetActive(false)
end

function PangMenSettingsView:RefreshGmPanel()
    if not self.profile then return end
    self.gmInfo:SetText(PangMenSettingsModel.gmInfo(self.profile))
end

function PangMenSettingsView:OnGmOpen()
    if not self.profile then return end
    self:RefreshGmPanel()
    self.gmMask:SetActive(true)
end

function PangMenSettingsView:OnGmClose()
    self.gmMask:SetActive(false)
end

function PangMenSettingsView:OnGmLingShi()
    if not self.profile then return end
    local res = self.profile:gmAddItem(90001, 1000)
    self:RefreshGmPanel()
    if res and res.ok then
        self:ShowToast('灵石 +1000')
    else
        self:ShowToast((res and res.reason) or '灵石添加失败')
    end
end

function PangMenSettingsView:OnGmDaoXing()
    if not self.profile then return end
    if not self.profile:hasJob() then
        self:ShowToast('尚未选择职业')
        return
    end
    local res = self.profile:gmAddItem('daoxing', 1000)
    self:RefreshGmPanel()
    if res and res.ok then
        local gained = tonumber(res.gained) or 0
        if gained > 0 then
            self:ShowToast('道行 +' .. tostring(gained))
        else
            self:ShowToast('道行已满')
        end
    else
        self:ShowToast((res and res.reason) or '道行添加失败')
    end
end

function PangMenSettingsView:OnGmRealmUp()
    if not self.profile then return end
    if not self.profile:hasJob() then
        self:ShowToast('尚未选择职业')
        return
    end
    local res = self.profile:gmRealmUp()
    self:RefreshGmPanel()
    if res and res.ok then
        self:ShowToast('境界提升：' .. tostring(res.name or ''))
    else
        self:ShowToast((res and res.reason) or '破境失败')
    end
end

function PangMenSettingsView:OnGmAddItem()
    if not self.profile then return end
    local text = self.gmItemInput:GetText() or ''
    text = text:match('^%s*(.-)%s*$') or ''
    if text == '' then
        self:ShowToast('请输入道具 ID')
        return
    end
    local id, count = text:match('^(%d+)[%s,]+(%d+)$')
    if not id then
        id = text:match('^(%d+)$')
        count = 1
    end
    if not id then
        self:ShowToast('格式：60001 或 60001 10')
        return
    end
    count = math.max(1, math.min(tonumber(count) or 1, 999999))
    local res = self.profile:gmAddItem(tonumber(id) or id, count)
    self:RefreshGmPanel()
    if res and res.ok then
        self:ShowToast(tostring(res.name or '道具') .. ' +' .. tostring(res.count or count))
    else
        self:ShowToast((res and res.reason) or '添加道具失败')
    end
end

function PangMenSettingsView:OnDocCopy()
    if not self.doc or not self.doc.showCopy then return end
    local ok = pcall(function() CommonUtil.CopyTextToClipboard(self.doc.copyText or '') end)
    if ok then
        self:ShowToast(PangMenSettingsModel.copyFeedbackMessage())
    else
        self:ShowToast(PangMenSettingsModel.copyFailedMessage())
    end
end

return PangMenSettingsView
