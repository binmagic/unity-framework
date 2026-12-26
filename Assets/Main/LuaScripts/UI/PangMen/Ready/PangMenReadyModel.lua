--[[
-- [INPUT]: 依赖 PangMenFormat、PangMenConfig
-- [OUTPUT]: snapshot() 返回关卡标题/模式/敌人/奖励文案
-- [POS]: 准备界面静态关卡信息模型；座位与就绪状态由 PangMenReadyRoom 提供
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenFormat = require "Game.PangMen.Util.PangMenFormat"

local PangMenReadyModel = {}

function PangMenReadyModel.snapshot(cfg, levelId)
    local lv = cfg:levelDef(levelId)
    if not lv then
        return {
            found = false,
            title = '准备',
            levelText = '关卡不存在',
            modeText = '',
            monsterText = '',
            rewardText = '',
        }
    end
    local names = {}
    for _, id in ipairs(lv.monsterIds or {}) do
        local m = cfg:monster(id)
        names[#names + 1] = m and m.name or PangMenFormat.numText(id)
    end
    return {
        found = true,
        level = lv,
        title = '准备',
        -- H5 顶栏只有一行 .rd-mode「模式 · 关名」，关卡名不再单独重复一行
        levelText = '',
        modeText = string.format('%s · %s', lv.mode or '', cfg:levelTitle(lv)),
        monsterText = string.format('敌：%s ×%s', table.concat(names, '、'), PangMenFormat.numText(lv.monsterCount)),
        rewardText = string.format('胜：+%s 灵石 +%s 道行 · 败：+%s 灵石 +%s 道行',
            PangMenFormat.numText(lv.winRewardLingShi),
            PangMenFormat.numText(lv.winRewardDaoXing),
            PangMenFormat.numText(lv.loseRewardLingShi),
            PangMenFormat.numText(lv.loseRewardDaoXing)),
    }
end

return PangMenReadyModel
