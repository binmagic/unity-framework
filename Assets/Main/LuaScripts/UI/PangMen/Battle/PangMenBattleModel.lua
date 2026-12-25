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

--- 实体串：x,y,kind;...，kind 为 P(真人)/p(其他玩家)/m(怪物)/b(建筑)/d(门)。
function PangMenBattleModel.entities(battle)
    if not battle then return '' end
    local parts = {}
    local function add(x, y, kind)
        parts[#parts + 1] = string.format('%.2f,%.2f,%s', x or 0, y or 0, kind)
    end

    for _, p in ipairs(battle.players or {}) do
        if not p.out and p.avatar then
            add(p.avatar.x, p.avatar.y, p.id == battle.localPlayerId and 'P' or 'p')
        end
    end
    for _, m in ipairs(battle.monsters or {}) do
        if not m.dead and m.pos then
            add(m.pos.x, m.pos.y, 'm')
        end
    end
    for _, room in ipairs(battle.rooms or {}) do
        for _, b in ipairs(room.buildings or {}) do
            if b ~= room.core and b.cell then
                add(b.cell.x, b.cell.y, 'b')
            end
        end
        for _, d in ipairs(room.doors or {}) do
            if d.building and d.building.cell then
                add(d.building.cell.x, d.building.cell.y, 'd')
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

--- 建造面板条目：基础类建筑最多 limit 条。
function PangMenBattleModel.buildRows(room, battle, cfg, limit)
    local rows = {}
    if not room then return rows end
    limit = limit or 3
    for _, e in ipairs(room:buildEntries()) do
        if e.def and e.def.itemType2 == '基础' then
            local chk = room:canBuild(e.def.id)
            local cost = cfg and cfg:priceText(e.def.priceObj) or ''
            if e.shop and battle then
                local owned = battle:shopOwned(e.def.id)
                local left = owned - (room.usedShop[e.def.id] or 0)
                cost = cost .. string.format(' · 本局次数 %d/%d', math.max(0, left), owned)
            end
            rows[#rows + 1] = {
                id = e.def.id,
                name = e.def.name or '',
                cost = cost,
                reason = chk.ok and '' or (chk.reason or ''),
                ok = chk.ok,
            }
            if #rows >= limit then break end
        end
    end
    return rows
end

--- 升级面板快照。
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
    return {
        name = string.format('%s · %s 级', def.name or '', tostring(def.lv or '')),
        current = current,
        nextText = nextDef and ('下一级效果：' .. (nextDef.desc or '')) or '下一级效果：已是最高级',
        cost = nextDef and ('升级所需：' .. (cfg and cfg:priceText(nextDef.priceObj) or '')) or '升级所需：—',
        reason = chk.ok and '' or (chk.reason or ''),
        ok = chk.ok,
        canUpgrade = nextDef ~= nil,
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

--- 结算面板快照：返回标题、摘要、奖励三段。
function PangMenBattleModel.result(result, cfg)
    if not result then return '结算', '', '' end
    local title
    if result.win then
        title = '此局已胜'
    elseif result.reason == 'caught' then
        title = '被怪物抓住'
    else
        title = '洞府失守'
    end

    local lines = {}
    lines[#lines + 1] = string.format('灵石 +%s　道行 +%s',
        PangMenFormat.num(result.lingShi or 0), PangMenFormat.num(result.daoXing or 0))
    if result.realmAfter and result.realmBefore and result.realmAfter ~= result.realmBefore and cfg then
        local a = cfg:realm(result.realmBefore)
        local b = cfg:realm(result.realmAfter)
        if a and b then
            lines[#lines + 1] = string.format('境界：%s → %s', a.name or '', b.name or '')
        end
    end
    if result.newParts and #result.newParts > 0 then
        local parts = {}
        for i, v in ipairs(result.newParts) do parts[i] = tostring(v) end
        lines[#lines + 1] = '新异象：' .. table.concat(parts, '、')
    end

    local rewardLines = {}
    local lootParts = {}
    for _, p in ipairs(result.loot or {}) do
        lootParts[#lootParts + 1] = string.format('%s×%s', p.name or tostring(p.id), tostring(p.count or 1))
    end
    rewardLines[#rewardLines + 1] = #lootParts > 0 and ('得到物品：' .. table.concat(lootParts, '、')) or '得到物品：无'
    if result.lootLost and #result.lootLost > 0 then
        local lost = {}
        for _, p in ipairs(result.lootLost) do
            lost[#lost + 1] = string.format('%s×%s', p.name or tostring(p.id), tostring(p.count or 1))
        end
        rewardLines[#rewardLines + 1] = '储物袋已满，丢失：' .. table.concat(lost, '、')
    end
    return title, table.concat(lines, '\n'), table.concat(rewardLines, '\n')
end

return PangMenBattleModel
