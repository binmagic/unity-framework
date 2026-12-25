--[[
-- [INPUT]: 依赖 PangMenFormat、PangMenConfig、PangMenProfile
-- [OUTPUT]: rows() 返回破境行与两条黄粱幻境行（名称/副文案/可用状态）
-- [POS]: 选关 UI 数据模型，对应 H5 lobby.js openStart/openHuangliang 的关卡卡片字段
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenFormat = require "Game.PangMen.Util.PangMenFormat"

local PangMenLevelsModel = {}

local function monsterNames(cfg, lv)
    local names = {}
    for _, id in ipairs(lv.monsterIds or {}) do
        local m = cfg:monster(id)
        names[#names + 1] = m and m.name or PangMenFormat.numText(id)
    end
    return table.concat(names, '、')
end

function PangMenLevelsModel.rows(cfg, profile)
    local rows = {}
    local jobId = profile.data.currentJob
    local job = jobId and cfg:job(jobId) or nil
    if job then
        local lv = cfg:breakLevelFor(profile:realmOf(jobId))
        local can = profile:canBreakthrough(jobId)
        if can.ok and lv then
            rows[1] = {
                kind = 'break',
                levelId = lv.id,
                name = '境界突破',
                sub = string.format('%s · %s → 破「%s」（道行已满）',
                    job.name, profile:realmName(jobId), tostring(lv.level)),
                enabled = true,
            }
        else
            rows[1] = {
                kind = 'info',
                name = '道行未满',
                sub = string.format('%s/%s：闯黄粱幻境或领挂机可积攒道行',
                    PangMenFormat.num(profile:daoXing()),
                    PangMenFormat.num(profile:daoXingNeed(jobId))),
                enabled = false,
            }
        end
    else
        rows[1] = { kind = 'info', name = '尚未选择职业', sub = '请先完成序章', enabled = false }
    end

    local index = 1
    for _, lv in ipairs(cfg.tables.level or {}) do
        if lv.mode == '黄粱幻境' then
            index = index + 1
            if index > 3 then break end
            rows[index] = {
                kind = 'huangliang',
                levelId = lv.id,
                name = cfg:levelTitle(lv),
                sub = string.format('敌：%s ×%s · 胜 +%s 灵石 +%s 道行 · 败 +%s 灵石 +%s 道行',
                    monsterNames(cfg, lv),
                    PangMenFormat.numText(lv.monsterCount),
                    PangMenFormat.numText(lv.winRewardLingShi),
                    PangMenFormat.numText(lv.winRewardDaoXing),
                    PangMenFormat.numText(lv.loseRewardLingShi),
                    PangMenFormat.numText(lv.loseRewardDaoXing)),
                enabled = true,
            }
        end
    end
    return rows
end

return PangMenLevelsModel
