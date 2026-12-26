--[[
-- [INPUT]: 依赖 PangMenFormat、PangMenIdle（仅须 formatDuration 文案）；接收 cfg/profile/idle 实例
-- [OUTPUT]: snapshot() 返回大厅顶栏/立绘/右上灵石/左侧职业竖标/底部职业栏/开始与黄粱弹窗/头像选择所需字段
-- [POS]: 大厅 UI 的纯数据模型，对齐 H5 src/ui/lobby.js 的 refresh/openStart/openHuangliang/openAvatarPicker
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenFormat = require "Game.PangMen.Util.PangMenFormat"
local PangMenIdle = require "Game.PangMen.Services.PangMenIdle"

local PangMenLobbyModel = {}

local function monsterNames(cfg, lv)
    local names = {}
    for _, id in ipairs(lv.monsterIds or {}) do
        local m = cfg:monster(id)
        names[#names + 1] = m and m.name or PangMenFormat.numText(id)
    end
    return table.concat(names, '、')
end

local function realmLabel(cfg, seq)
    if seq <= 0 then return '凡人' end
    local row = cfg:realm(seq)
    return row and row.name or string.format('第%s境', PangMenFormat.num(seq))
end

-- 左侧职业竖标：H5 用 writing-mode: vertical-rl，这里逐字换行还原
local function verticalText(text)
    local out = {}
    local i = 1
    local len = #text
    while i <= len do
        local b = string.byte(text, i)
        local size = 1
        if b >= 0xF0 then size = 4 elseif b >= 0xE0 then size = 3 elseif b >= 0xC0 then size = 2 end
        out[#out + 1] = string.sub(text, i, i + size - 1)
        i = i + size
    end
    return table.concat(out, '\n')
end

function PangMenLobbyModel.snapshot(cfg, profile, idle)
    local jobId = profile.data.currentJob
    local job = jobId and cfg:job(jobId) or nil
    local need = jobId and profile:daoXingNeed(jobId) or 0
    local exp = need > 0 and math.min(profile:daoXing(), need) or profile:daoXing()

    local daoText
    if need > 0 then
        daoText = string.format('道行：%s/%s', PangMenFormat.num(exp), PangMenFormat.num(need))
    else
        daoText = '道行：已至最高境'
    end

    local realmText = job
        and string.format('%s · %s 级', profile:realmName(jobId), tostring(profile:levelOf(jobId)))
        or '尚未选择职业'

    -- 底部职业栏：已解锁显示名字与等级，未解锁显示 ?/未解锁，空位显示 ?
    local slots = {}
    local jobs = cfg.tables.job or {}
    local slotCount = math.max(5, #jobs)
    for i = 1, slotCount do
        local row = jobs[i]
        if not row then
            slots[i] = { empty = true, qText = '?' }
        else
            local st = profile:jobState(row.id)
            local active = jobId ~= nil and tostring(row.id) == tostring(jobId)
            slots[i] = {
                jobId = row.id,
                name = row.name,
                unlocked = st.unlocked and true or false,
                active = active,
                lvText = st.unlocked and string.format('%s 级', tostring(profile:levelOf(row.id))) or '未解锁',
                qText = '?',
                lockedTip = string.format('解锁需 %s 灵石', PangMenFormat.num(row.unlockLingShi)),
                desc = tostring(row.desc or ''),
                unlockPrice = tonumber(row.unlockLingShi) or 0,
            }
            local slot = slots[i]
            if st.unlocked then
                slot.meta = string.format('%s 级 · 境界 %s · 道行 %s/%s',
                    tostring(profile:levelOf(row.id)),
                    tostring(profile:realmName(row.id)),
                    PangMenFormat.num(profile:daoXing()),
                    PangMenFormat.num(profile:daoXingNeed(row.id)))
            else
                slot.lack = math.max(0, slot.unlockPrice - profile:lingShi())
                slot.meta = slot.lack > 0
                    and string.format('解锁需 %s 灵石（还差 %s）', PangMenFormat.num(slot.unlockPrice), PangMenFormat.num(slot.lack))
                    or string.format('解锁需 %s 灵石', PangMenFormat.num(slot.unlockPrice))
            end
        end
    end

    -- 开始游戏：道行满才出现「境界突破」，否则给出积攒道行提示
    local breakMode = { show = false, sub = '' }
    local breakHint = { show = false, text = '' }
    local lv = job and cfg.breakLevelFor(profile:realmOf(jobId)) or nil
    local canBreak = job and lv and profile:canBreakthrough(jobId) or { ok = false }
    if canBreak.ok and lv then
        breakMode.show = true
        breakMode.levelId = lv.id
        breakMode.sub = string.format('%s · %s → 破「%s」（道行已满）',
            job.name, profile:realmName(jobId), tostring(lv.level))
    elseif job and lv then
        breakHint.show = true
        breakHint.text = string.format('道行未满 %s/%s：闯黄粱幻境或领挂机可积攒道行',
            PangMenFormat.num(profile:daoXing()), PangMenFormat.num(profile:daoXingNeed(jobId)))
    end

    -- 黄粱幻境列表
    local huangRows = {}
    for _, level in ipairs(cfg.tables.level or {}) do
        if level.mode == '黄粱幻境' then
            huangRows[#huangRows + 1] = {
                levelId = level.id,
                name = cfg:levelTitle(level),
                sub = string.format('敌：%s ×%s · 胜 +%s 灵石 +%s 道行 · 败 +%s 灵石 +%s 道行',
                    monsterNames(cfg, level),
                    PangMenFormat.numText(level.monsterCount),
                    PangMenFormat.numText(level.winRewardLingShi),
                    PangMenFormat.numText(level.winRewardDaoXing),
                    PangMenFormat.numText(level.loseRewardLingShi),
                    PangMenFormat.numText(level.loseRewardDaoXing)),
            }
        end
    end

    -- 头像选择：跟随境界 + 立绘表中已有的职业×境界
    local avatarKey = profile:avatarKey()
    local avatarOptions = {
        { key = 'auto', label = '跟随境界' },
    }
    for _, portrait in ipairs(cfg.tables.portrait or {}) do
        local portraitJob = cfg:job(portrait.jobId)
        avatarOptions[#avatarOptions + 1] = {
            key = tostring(portrait.jobId) .. ':' .. tostring(portrait.realmSeq),
            label = string.format('%s · %s',
                portraitJob and portraitJob.name or tostring(portrait.jobId),
                realmLabel(cfg, portrait.realmSeq)),
            realmSeq = portrait.realmSeq,
        }
    end

    -- 头像展示：auto 跟随当前职业境界；显式 key 取冒号左侧职业；
    -- 立绘表里石佛道是 realm_N 实拍图，蛊道只有 default.png，需要 UI 侧分开处理
    local avatarJobId, avatarRealm
    local pickedJob, pickedRealm = string.match(tostring(avatarKey), '^(%d+):(%d+)$')
    if pickedJob then
        avatarJobId = pickedJob
        avatarRealm = tonumber(pickedRealm) or 0
    else
        avatarJobId = jobId
        avatarRealm = jobId and profile:realmOf(jobId) or 0
    end

    local function portraitInfo(portraitJobId, portraitRealm)
        local icon = portraitJobId and cfg:portraitOf(portraitJobId, portraitRealm) or nil
        local isShifo = type(icon) == 'string' and string.find(icon, 'Portraits/Shifo/realm_', 1, true) ~= nil
        return icon ~= nil, isShifo
    end
    local avatarHasArt, avatarIsShifo = portraitInfo(avatarJobId, avatarRealm)
    local portraitArt = jobId and cfg:portraitOf(jobId, profile:realmOf(jobId)) or nil
    local portraitHasArt, portraitIsShifo = portraitInfo(jobId, jobId and profile:realmOf(jobId) or 0)

    local st = profile:idleStatus()
    local idleText
    if st.running then
        idleText = string.format('挂机中：%s / %s · 可领 %s 轮',
            PangMenIdle.formatDuration(st.passedSec),
            PangMenIdle.formatDuration(st.planSec),
            PangMenFormat.numText(st.claimable))
    elseif st.daoFull then
        idleText = '道行已满，先突破境界再来枯坐'
    else
        local rates = profile:idleRates()
        idleText = string.format('枯坐修行：每 5 分钟消耗 %s 灵石 · 产出 %s 道行',
            PangMenFormat.numText(rates.lingPer5m), PangMenFormat.numText(rates.daoPer5m))
    end

    return {
        name = PangMenFormat.playerName(cfg),
        realmText = realmText,
        daoText = daoText,
        daoFull = need > 0 and exp >= need,
        lingText = PangMenFormat.num(profile:lingShi()),
        jobSide = job and verticalText(job.name) or '',
        jobName = job and job.name or '',
        hasJob = job ~= nil,
        startTip = job and '点击开始游戏，进入黄粱一梦' or '请先完成序章并选择职业',
        idleText = idleText,
        idleRunning = st.running,
        idleDaoFull = st.daoFull,
        slots = slots,
        breakMode = breakMode,
        breakHint = breakHint,
        huangRows = huangRows,
        avatarKey = avatarKey,
        avatarJobId = avatarJobId and tostring(avatarJobId) or nil,
        avatarRealm = avatarRealm,
        avatarHasArt = avatarHasArt,
        avatarIsShifo = avatarIsShifo,
        portraitJobId = jobId and tostring(jobId) or nil,
        portraitRealm = jobId and profile:realmOf(jobId) or nil,
        portraitHasArt = jobId ~= nil and cfg:portraitOf(jobId, profile:realmOf(jobId)) ~= nil,
        portraitIsShifo = jobId ~= nil
            and type(cfg:portraitOf(jobId, profile:realmOf(jobId))) == 'string'
            and string.find(cfg:portraitOf(jobId, profile:realmOf(jobId)), 'Portraits/Shifo/realm_', 1, true) ~= nil,
        avatarOptions = avatarOptions,
    }
end

return PangMenLobbyModel
