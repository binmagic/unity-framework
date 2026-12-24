--[[
-- 麻将主界面 - 控制器（占位桥接层）
-- 提供场景级事件广播入口，桥接地图/关卡切换意图给麻将场景 C# 层。
--]]
local MahjongMainCtrl = BaseClass("MahjongMainCtrl", UIBaseCtrl)

function MahjongMainCtrl:__init()
end

--- 进入下一关：关闭主界面，打开游戏内页
function MahjongMainCtrl:NextLevel()
    self:CloseSelf()
    UIManager:GetInstance():OpenWindow(UIWindowNames.MahjongPlay)
    EventManager:GetInstance():Broadcast(EventId.MahjongNextLevel)
end

--- 返回地图
function MahjongMainCtrl:BackToMap()
    EventManager:GetInstance():Broadcast(EventId.MahjongBackToMap)
end

--- 打开设置
function MahjongMainCtrl:OpenSettings()
    UIManager:GetInstance():OpenWindow(UIWindowNames.MahjongSettings)
end

--- 打开成就
function MahjongMainCtrl:OpenAchievements()
    UIManager:GetInstance():OpenWindow(UIWindowNames.MahjongAchievements)
end

--- 打开资料
function MahjongMainCtrl:OpenProfile()
    UIManager:GetInstance():OpenWindow(UIWindowNames.MahjongProfile)
end

--- 关闭自身
function MahjongMainCtrl:CloseSelf()
    UIManager:GetInstance():DestroyWindow(UIWindowNames.MahjongMain)
end

return MahjongMainCtrl
