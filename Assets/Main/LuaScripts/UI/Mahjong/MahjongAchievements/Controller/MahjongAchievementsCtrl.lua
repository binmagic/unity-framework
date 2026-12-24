--[[
-- 麻将 MahjongAchievements - 控制器（全 Lua 化）
-- 成就系统 Lua 侧尚未实现，返回 0 占位；已移除 C# AchievementsController 桥接。
-- 列表项模板保留在 prefab 的嵌套实例中，后续按成就数据动态生成。
--]]
local MahjongAchievementsCtrl = BaseClass("MahjongAchievementsCtrl", UIBaseCtrl)

function MahjongAchievementsCtrl:__init()
    self.achievements = {}
end

function MahjongAchievementsCtrl:GetAchievementCount()
    return #self.achievements
end

--- 关闭自身
function MahjongAchievementsCtrl:CloseSelf()
    UIManager:GetInstance():DestroyWindow(UIWindowNames.MahjongAchievements)
end

return MahjongAchievementsCtrl
