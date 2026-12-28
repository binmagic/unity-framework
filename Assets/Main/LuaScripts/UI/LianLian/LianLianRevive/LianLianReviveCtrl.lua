--[[
-- [INPUT]: 依赖 UIBaseCtrl、DataCenter.MiniGameManager（统一服务层唯一 Lua 入口）、UIManager/UIWindowNames、EventManager
-- [OUTPUT]: 对外提供 LianLianReviveCtrl：WatchVideo（激励视频复活，ended==true 才发奖）、Share（本期未开放）、
--          CloseSelf/GiveUp（放弃复活→失败弹窗）
-- [POS]: 连连看复活弹窗 Ctrl 层；广告流程状态全部在 MiniGameManager.pending（Ctrl 无状态纪律），
--        发奖经 "LianLian_Revive" 广播由 LianLianPlayView 消费
-- [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md；发奖纪律见 Docs/minigame_services_design.md D6
--]]

local LianLianReviveCtrl = BaseClass("LianLianReviveCtrl", UIBaseCtrl)

local function ShowToast(desc)
    UIManager:GetInstance():OpenWindow(UIWindowNames.LianLianToast, { desc = desc })
end

--- 看视频复活：统一服务层一站式流程（启用检查→prepare→show→埋点），ended==true 才发奖（D6）
function LianLianReviveCtrl:WatchVideo()
    local mg = DataCenter.MiniGameManager
    if not mg:IsAdEnabled("reward") then
        ShowToast("广告未开通，暂不能看视频复活")
        return
    end
    mg:RequestRewardAd("reward", "lianlian_revive", function(payload)
        -- 窗口可能已被关闭：窗口不存在则不发奖（防过期回调误发奖）
        if not UIManager:GetInstance():GetWindow(UIWindowNames.LianLianRevive) then return end
        local errCode = payload.errCode or 9
        if errCode == 0 and payload.data and payload.data.ended == true then
            EventManager:GetInstance():Broadcast("LianLian_Revive")
            UIManager:GetInstance():DestroyWindow(UIWindowNames.LianLianRevive)
        elseif errCode == 4 then
            ShowToast("需要看完视频才能复活")
        elseif errCode == 5 then
            ShowToast("暂无广告库存，请稍后再试")
        elseif errCode == 7 then
            ShowToast("广告位未配置，请稍后再试")
        elseif errCode == 3 then
            ShowToast("网络异常，请稍后再试")
        else
            ShowToast("广告播放失败，请稍后再试")
        end
    end)
end

--- 分享复活：本期未开放（D11 只接广告），明确降级提示
function LianLianReviveCtrl:Share()
    ShowToast("分享功能暂未开放")
end

--- 关闭按钮 = 放弃复活
function LianLianReviveCtrl:CloseSelf()
    self:GiveUp()
end

--- 放弃复活 → 失败弹窗
function LianLianReviveCtrl:GiveUp()
    UIManager:GetInstance():DestroyWindow(UIWindowNames.LianLianRevive)
    UIManager:GetInstance():OpenWindow(UIWindowNames.LianLianLose, { canRevive = false })
end

return LianLianReviveCtrl