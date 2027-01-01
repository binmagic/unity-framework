--[[
-- 麻将 Debug 面板 - 控制器
-- 调试功能入口：直接驱动 MahjongGame（玩法权威），保持 View → Ctrl → Manager 的 MVC 流程。
-- 当前提供：
--   ClearTopLayer    清理：清除棋盘最高层的所有牌
--   AddLayer         新建：按牌板规则在最高层之上再加一层
--   RefreshTopLayer  刷新：重新生成最高层所有牌的图案（改牌对象，不是只换 UI 贴图）
--   DarkenTopLayer   暗牌：把最高层的牌全部设为暗牌（牌背朝上）
--   WildTopLayer     任意牌：把最高层的牌全部设为任意牌（可与任何牌消除）
--   RevealAll        翻明：把所有暗牌翻回明牌
--   ReplaceRandomTopTile 替换：随机把最高层一张牌替换成下拉选中的特殊牌
--]]
local MahjongGame = require "DataCenter.Mahjong.MahjongGame"
local MahjongBoard = require "DataCenter.Mahjong.MahjongBoard"
local MahjongPlayView = require "UI.Mahjong.MahjongPlay.View.MahjongPlayView"
local MahjongDebugCtrl = BaseClass("MahjongDebugCtrl", UIBaseCtrl)

local function Game() return MahjongGame.GetInstance() end

function MahjongDebugCtrl:__init()
end

--- 清理：清除最高层的所有牌；返回被清除的张数
function MahjongDebugCtrl:ClearTopLayer()
    local g = Game()
    if not g then return 0 end
    return g:DebugClearTopLayer() or 0
end

--- 新建：按牌板规则在最高层之上新增一层；返回新增的张数
function MahjongDebugCtrl:AddLayer()
    local g = Game()
    if not g then return 0 end
    return g:DebugAddLayer() or 0
end

--- 刷新：重新生成最高层所有牌的图案；返回被改写的张数
function MahjongDebugCtrl:RefreshTopLayer()
    local g = Game()
    if not g then return 0 end
    return g:DebugRefreshTopLayer() or 0
end

--- 暗牌：把最高层的牌全部设为暗牌；返回被改动的张数
function MahjongDebugCtrl:DarkenTopLayer()
    local g = Game()
    if not g then return 0 end
    return g:DebugDarkenTopLayer() or 0
end

--- 任意牌：把最高层的牌全部设为任意牌；返回被改动的张数
function MahjongDebugCtrl:WildTopLayer()
    local g = Game()
    if not g then return 0 end
    return g:DebugWildTopLayer() or 0
end

--- 翻明：把所有暗牌翻回明牌；返回被改动的张数
function MahjongDebugCtrl:RevealAll()
    local g = Game()
    if not g then return 0 end
    return g:DebugRevealAll() or 0
end

--- 特殊牌种类列表（填充「替换」下拉用）；元素形如 {key, name}
function MahjongDebugCtrl:GetSpecialKinds()
    return MahjongBoard:GetSpecialKinds()
end

--- 替换：随机把最高层一张牌替换成指定种类的特殊牌；返回被替换的牌 id（nil 表示无候选）
-- kind 可为 "category_wild:<分类>" 复合形式（如 "category_wild:bamboo"），无需额外分类参数
function MahjongDebugCtrl:ReplaceRandomTopTile(kind, category)
    local g = Game()
    if not g then return nil end
    return g:DebugReplaceRandomTopTile(kind, category)
end

--- 读取当前 Board 实际生效的布局值 {scaleX, scaleY, posY}，用于 Debug 输入框回显
function MahjongDebugCtrl:GetBoardLayout()
    return MahjongPlayView.GetCurrentBoardLayout()
end

--- 设置 Board 布局调参值；空字符串 / nil 表示恢复该项自动计算
function MahjongDebugCtrl:SetBoardLayout(scaleX, scaleY, posY)
    return MahjongPlayView.SetBoardLayout(scaleX, scaleY, posY)
end

--- 复位 Board 布局调参，恢复 AdaptLayout() 默认行为
function MahjongDebugCtrl:ResetBoardLayout()
    return MahjongPlayView.ResetBoardLayout()
end

--[[ ============ GM 预留开关（模式 / 有相有无，默认 0 = 没有） ============ ]]
-- 本期不接任何玩法分支；仅 GM 可读写，非 GM 恒返回 0，不写存档

--- 读取 gm_mode_switch（非 GM 恒为 0）
function MahjongDebugCtrl:GetGmModeSwitch()
    local g = Game()
    if not g then return 0 end
    return g:GetData():GetGmModeSwitch()
end

--- GM 侧切换 gm_mode_switch（非 GM 无效，返回 0）
function MahjongDebugCtrl:SetGmModeSwitch(v)
    local g = Game()
    if not g then return 0 end
    return g:GetData():SetGmModeSwitch(v)
end

return MahjongDebugCtrl
