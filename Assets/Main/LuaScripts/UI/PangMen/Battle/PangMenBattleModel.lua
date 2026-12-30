--[[
-- [INPUT]: 依赖 PangMenBattle 的只读状态、PangMenConfig 的文案/价格/关卡接口与 PangMenFormat 数字格式化
-- [OUTPUT]: 提供战斗 HUD/实体串/地图格串/镜头中心/建造升级面板/结算文案的纯数据快照
-- [POS]: P3 战斗界面模型层，对应 H5 ui/battleView.js 的 HUD 与弹窗数据整理；不直接操作 Unity 对象
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenFormat = require "Game.PangMen.Util.PangMenFormat"

local PangMenBattleModel = {}

local function ceil(n)
    return math.ceil(n or 0)
end

local function roomDoorText(room)
    local door = room and room.doors and room.doors[1]
    if not door then return '' end
    local hp = math.max(0, ceil(door.hp))
    local maxHp = math.max(0, ceil(door.maxHp))
    return string.format('门 %d/%d%s', hp, maxHp, door.alive and '' or '（已毁）')
end

--- 地图格串：按行拼接 0/1/2/4/5，供 PangMenBattleBoard.SetGrid 使用。
function PangMenBattleModel.gridString(battle)
    local map = battle and battle.map
    if not map then return '', 0, 0 end
    local parts = {}
    for y = 0, map.h - 1 do
        for x = 0, map.w - 1 do
            parts[#parts + 1] = string.char(48 + map:type(x, y))
        end
    end
    return table.concat(parts), map.h, map.w
end

--- 实体串：x,y,kind,uid,art,dir,anim,extra;...。
--- kind 为 P(真人)/p(其他玩家)/m(怪物)/b(建筑)/c(蒲团)/d(门)；art 为 _Art_PangMen 下相对路径。
--- 字段保持纯文本，方向/动画/门的存活状态供 PangMenBattleBoard 直接驱动精灵。
function PangMenBattleModel.entities(battle)
    if not battle then return '' end
    local parts = {}
    local function add(x, y, kind, uid, art, dir, anim, extra)
        parts[#parts + 1] = string.format(
            '%.2f,%.2f,%s,%s,%s,%s,%.3f,%s',
            x or 0, y or 0, kind, tostring(uid or ''), tostring(art or ''),
            tostring(dir or ''), anim or 0, tostring(extra or ''))
    end

    local cfg = battle.cfg
    local defaultAvatar = cfg and cfg.avatarList and cfg.avatarList[1]
    for _, p in ipairs(battle.players or {}) do
        if not p.out and p.avatar then
            local spec = cfg and cfg:avatarFor(p.jobId, p.realm) or nil
            spec = spec or defaultAvatar
            add(p.avatar.x, p.avatar.y, p.id == battle.localPlayerId and 'P' or 'p',
                p.id, spec and spec.image or '', p.avatar.dir, p.avatar.anim, p.color)
        end
    end
    for _, m in ipairs(battle.monsters or {}) do
        if not m.dead and m.pos then
            local art = m.def and m.def.resourcePath or ''
            add(m.pos.x, m.pos.y, 'm', m.uid, art, m.dir, m.anim, '')
        end
    end
    for _, room in ipairs(battle.rooms or {}) do
        if room.core and room.core.cell then
            local art = room.core.def and room.core.def.resourcePath or ''
            add(room.core.cell.x, room.core.cell.y, 'c', room.core.uid, art, '', 0,
                room.occupied and '1' or '0')
        end
        for _, b in ipairs(room.buildings or {}) do
            if b ~= room.core and b.cell then
                local art = b.def and b.def.resourcePath or ''
                add(b.cell.x, b.cell.y, 'b', b.uid, art, '', 0, '')
            end
        end
        for _, d in ipairs(room.doors or {}) do
            local b = d.building
            if b and b.cell then
                local art = b.def and b.def.resourcePath or ''
                add(b.cell.x, b.cell.y, 'd', b.uid, art, '', 0, d.alive and '1' or '0')
            end
        end
    end
    return table.concat(parts, ';')
end

--- 镜头中心：入住后聚焦洞府，未入住时锁定真人角色。
function PangMenBattleModel.camera(battle)
    local human = battle and battle.human
    local room = battle and battle.humanRoom
    local block = room and room.tpl and room.tpl.block
    if block then
        return (block.x0 + block.x1 + 1) / 2, (block.y0 + block.y1 + 1) / 2
    end
    if human and human.avatar then
        return human.avatar.x or 0, human.avatar.y or 0
    end
    return 0, 0
end

--- 战斗 HUD 快照。
function PangMenBattleModel.hud(battle, cfg)
    local room = battle and battle.humanRoom
    local phase = battle and battle.phase or ''
    local phaseShort = ''
    local detail = ''

    if phase == 'rush' then
        phaseShort = '抢房'
        local windowLeft = math.max(0, (cfg and cfg:num('PrepareSeconds', 30) or 30) - (battle.time or 0))
        if room then
            detail = string.format('已入住洞府 %s · 怪物 %d 秒后出现', tostring(room.id), ceil(windowLeft))
        else
            detail = string.format('抢房：拖动摇杆走到蒲团入住 · 怪物 %d 秒后出现', ceil(windowLeft))
        end
    elseif phase == 'prepare' then
        phaseShort = '准备'
        local left = math.max(0, ceil(battle.prepareLeft or 0))
        if room then
            detail = string.format('准备阶段：%d 秒后怪物出现', left)
        else
            detail = string.format('你还没入住！拖动摇杆抢一间洞府（%d 秒后怪物出现，会先追你）', left)
        end
    elseif phase == 'fight' then
        phaseShort = '战斗'
        local alive = battle:monstersAlive()
        local left = (battle.level.monsterCount or 0) - (battle.spawned or 0) + #alive
        local lv = #alive > 0 and alive[1].level or battle.level.monsterLv
        if room then
            detail = string.format('%s：剩余怪物 %d · 怪物等级 %s',
                cfg and cfg:levelTitle(battle.level) or '', left, tostring(lv or ''))
        else
            detail = string.format('怪物在追你！快抢一间洞府入住 · 剩余怪物 %d', left)
        end
    elseif phase == 'over' then
        phaseShort = '结束'
        detail = battle.result and battle.result.win and '此局已胜' or '此局已败'
    end

    local repair = PangMenBattleModel.repairInfo(room)
    return {
        phaseText = phaseShort,
        detailText = detail,
        timerText = string.format('%02d:%02d', math.floor((battle and battle.time or 0) / 60), math.floor((battle and battle.time or 0) % 60)),
        lingText = (cfg and cfg:resourceName('ling') or '灵渣') .. '：' .. PangMenFormat.num(room and room.ling or 0),
        shenText = (cfg and cfg:resourceName('shen') or '灵香灰') .. '：' .. PangMenFormat.num(room and room.shen or 0),
        roomText = room and ('洞府 ' .. tostring(room.id)) or '未入住',
        doorText = room and roomDoorText(room) or '',
        repairText = repair and repair.text or '修复',
        repairReady = repair and repair.ready or false,
        repairVisible = repair ~= nil,
    }
end

-- H5 BUILD_TABS：基础 / 经济 全量，阵法 / 符箓 只认储物袋里真正有的
local BUILD_TABS = { '基础', '经济', '阵法', '符箓' }

local function buildEntryVisible(entry, battle)
    local def = entry and entry.def
    local cat = def and def.itemType2
    local known = false
    for _, key in ipairs(BUILD_TABS) do
        if key == cat then known = true; break end
    end
    if not known then return false end
    if cat == '阵法' or cat == '符箓' then
        return entry.shop ~= nil and battle ~= nil and battle:shopOwned(def.id) > 0
    end
    return true
end

--- 建造面板页签（H5 buildTabsOf）：固定顺序，仅显示当前可见条目里出现过的分类。
function PangMenBattleModel.buildTabs(room, battle)
    local tabs = {}
    if not room then return tabs end
    local entries = room:buildEntries()
    for _, key in ipairs(BUILD_TABS) do
        for _, e in ipairs(entries) do
            if e.def and e.def.itemType2 == key and buildEntryVisible(e, battle) then
                tabs[#tabs + 1] = { key = key, label = key }
                break
            end
        end
    end
    return tabs
end

--- 建造面板条目（H5 openBuild.renderList）：指定页签的全部可见条目。
function PangMenBattleModel.buildRows(room, battle, cfg, tab)
    local rows = {}
    if not room then return rows end
    tab = tab or '基础'
    for _, e in ipairs(room:buildEntries()) do
        if e.def and e.def.itemType2 == tab and buildEntryVisible(e, battle) then
            local chk = room:canBuild(e.def.id)
            local cost = '建造所需资源：' .. (cfg and cfg:priceText(e.def.priceObj) or '')
            if e.shop and battle then
                local owned = battle:shopOwned(e.def.id)
                local left = owned - (room.usedShop[e.def.id] or 0)
                cost = cost .. (owned > 0
                    and string.format(' · 本局次数 %d/%d', math.max(0, left), owned)
                    or ' · 本局次数 0（未携带）')
            end
            rows[#rows + 1] = {
                id = e.def.id,
                name = e.def.name or '',
                desc = '建筑效果：' .. (e.def.desc or ''),
                cost = cost,
                reason = chk.ok and '' or (chk.reason or ''),
                ok = chk.ok,
            }
        end
    end
    return rows
end

--- 升级面板快照（H5 openUpgrade）。
function PangMenBattleModel.upgradeInfo(room, building, cfg)
    if not room or not building or not building.def then return nil end
    local def = building.def
    local nextDef = cfg and cfg:nextOf(def) or nil
    local current = '当前效果：' .. (def.desc or '')
    if building.isDoor and building.door then
        current = current .. string.format('（门耐久 %d/%d%s）',
            ceil(building.door.hp), ceil(building.door.maxHp),
            building.door.alive and '' or '，已被攻破')
    end
    local chk = room:canUpgrade(building)
    local reason = ''
    if not chk.ok then
        if not nextDef then
            reason = '已是最高级，无法再升级'
        elseif chk.lack then
            local lack = {}
            local price = nextDef.priceObj or {}
            local ling, shen = room.ling or 0, room.shen or 0
            if (price.ling or 0) > ling + 1e-6 then
                lack[#lack + 1] = (cfg and cfg:resourceName('ling') or '灵渣') .. ' ' .. ceil((price.ling or 0) - ling)
            end
            if (price.shen or 0) > shen + 1e-6 then
                lack[#lack + 1] = (cfg and cfg:resourceName('shen') or '灵香灰') .. ' ' .. ceil((price.shen or 0) - shen)
            end
            reason = '资源不足，还差 ' .. table.concat(lack, '、')
        else
            reason = chk.reason or ''
        end
    end
    return {
        name = string.format('%s · %s 级', def.name or '', tostring(def.lv or '')),
        current = current,
        nextText = nextDef and ('下一级效果：' .. (nextDef.desc or '')) or '下一级效果：已是最高级',
        cost = nextDef and ('升级所需资源：' .. (cfg and cfg:priceText(nextDef.priceObj) or '')) or '升级所需资源：—',
        reason = reason,
        ok = chk.ok,
        lack = chk.lack and true or false,
        canUpgrade = nextDef ~= nil,
        buttonText = (nextDef and chk.ok) and ('升级为「' .. (nextDef.name or '') .. '」') or '升级',
    }
end

--- 修门技能按钮快照。
function PangMenBattleModel.repairInfo(room)
    if not room then return nil end
    local sk = room:repairSkill()
    if not sk then return nil end
    local text
    if sk.active then
        text = '修复中…'
    elseif sk.ready then
        text = '修复'
    else
        text = string.format('修复 %.0fs', sk.cdLeft)
    end
    return { text = text, ready = sk.ready and not sk.active }
end

--- 结算面板快照（H5 showResult）：标题 / 灵石道行 / 说明行 / 物品文本 / 自动退出标记。
function PangMenBattleModel.result(result, cfg, battle)
    if not result then
        return {
            title = '结算', win = false, reward = '', notes = '', lootText = '',
            lootHint = '', lootEmpty = true, autoExit = true,
        }
    end
    local win = result.win and true or false
    local caught = (not win) and result.reason == 'caught'
    local isBreak = battle and battle.level and battle.level.mode == '破境幻境'
    local title
    if win then
        title = isBreak and '破境成功' or '黄粱梦醒'
    else
        title = caught and '被怪物抓住' or '洞府失守'
    end

    local reward = string.format('灵石 +%s　道行 +%s',
        PangMenFormat.num(result.lingShi or 0), PangMenFormat.num(result.daoXing or 0))

    local notes = {}
    local job = cfg and battle and cfg:job(battle.jobId)
    if job then notes[#notes + 1] = '出战职业：' .. (job.name or '') end
    if win then
        if result.realmAfter and result.realmBefore and result.realmAfter ~= result.realmBefore and cfg then
            local a = cfg:realm(result.realmBefore)
            local b = cfg:realm(result.realmAfter)
            notes[#notes + 1] = string.format('境界：%s → %s',
                a and a.name or '凡人', b and b.name or '')
        end
        for _, seq in ipairs(result.newParts or {}) do
            local part = cfg and battle and cfg:partOf(battle.jobId, seq)
            if part then
                notes[#notes + 1] = string.format('获得异象部件「%s」：%s',
                    part.partName or '', part.desc or '')
            end
        end
        notes[#notes + 1] = isBreak
            and string.format('存活玩家 %d 人，均得本境异象', result.alive or 0)
            or string.format('存活玩家 %d 人，各自结算奖励', result.alive or 0)
    elseif caught then
        notes[#notes + 1] = '洞外游荡时被怪物碰到，视为本局失败'
    end
    if (result.daoXingWanted or 0) > (result.daoXing or 0) then
        notes[#notes + 1] = '道行已至本境上限，超出部分不计'
    end

    local lootItems = {}
    for _, p in ipairs(result.lootPlaced or {}) do
        lootItems[#lootItems + 1] = string.format('%s×%s', p.name or tostring(p.id), tostring(p.count or 1))
    end
    for _, p in ipairs(result.lootTemp or {}) do
        lootItems[#lootItems + 1] = string.format('%s×%s（临时）', p.name or tostring(p.id), tostring(p.count or 1))
    end
    for _, p in ipairs(result.lootLost or {}) do
        lootItems[#lootItems + 1] = string.format('%s×%s（丢失）', p.name or tostring(p.id), tostring(p.count or 1))
    end

    return {
        title = title,
        win = win,
        reward = reward,
        notes = table.concat(notes, '\n'),
        lootText = table.concat(lootItems, '、'),
        lootHint = (#(result.lootLost or {}) > 0) and '因背包容量不足会丢失物品' or '',
        lootEmpty = #lootItems == 0,
        autoExit = not win,
    }
end

return PangMenBattleModel
