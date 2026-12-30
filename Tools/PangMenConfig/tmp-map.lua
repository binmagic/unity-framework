local script = arg and arg[0] or 'tmp-map.lua'
local dir = script:match('^(.*)[/\\]') or '.'
dir = dir:gsub('\\', '/')
local root = dir .. '/../..'
package.path = root .. '/Assets/Main/LuaScripts/?.lua;' .. root .. '/Assets/Main/DataTable/Lua/?.lua;' .. package.path

require "Framework.Common.BaseClass"
Singleton = require "Framework.Common.Singleton"
Logger = { LogWarning = function(msg) print('WARN ' .. msg) end }
TableName = {
    PangMen_Item = "PangMen_item", PangMen_Building = "PangMen_building", PangMen_Monster = "PangMen_monster",
    PangMen_Skill = "PangMen_skill", PangMen_Player = "PangMen_player", PangMen_Const = "PangMen_const",
    PangMen_Level = "PangMen_level", PangMen_Realm = "PangMen_realm", PangMen_Job = "PangMen_job",
    PangMen_Shop = "PangMen_shop", PangMen_Merge = "PangMen_merge", PangMen_Bag = "PangMen_bag",
    PangMen_Plot = "PangMen_plot", PangMen_Dungeon = "PangMen_dungeon", PangMen_Resource = "PangMen_resource",
}
local stub = {}
function stub:getTable(name) return require("LuaDatatable." .. name) end
LocalController = {}
function LocalController:instance() return stub end

local PangMenConfig = require "Game.PangMen.Config.PangMenConfig"
local PangMenBattle = require "Game.PangMen.Simulation.PangMenBattle"
local cfg = PangMenConfig:GetInstance()
local level = cfg:levelDef(40001)
local battle = PangMenBattle.New({
    cfg = cfg, level = level, seed = 1, localPlayerId = 1,
    roster = { { id = 1, name = 'T', isHuman = 'TRUE' } },
})
for _, r in ipairs(battle.rooms or {}) do
    local blk = r.tpl and r.tpl.block or {}
    local core = r.tpl and r.tpl.core or r.core or {}
    local sl = (r.tpl and r.tpl.slots) or {}
    print(string.format('room id=%s tplid=%s core=%s,%s block=%s,%s-%s,%s slots=%d',
        tostring(r.id), tostring(r.tpl and r.tpl.id), tostring(core.x), tostring(core.y),
        tostring(blk.x0), tostring(blk.y0), tostring(blk.x1), tostring(blk.y1), #sl))
end
print('players', #(battle.players or {}))
for _, p in ipairs(battle.players or {}) do
    print('player', p.id, p.name, p.isHuman, p.spawn and (p.spawn.x .. ',' .. p.spawn.y) or '?')
end
