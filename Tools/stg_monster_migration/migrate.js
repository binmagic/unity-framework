// 一次性迁移：barrel_monster + barrel_monster_base → lw_monster（LastZ 结构），
// lw_monster_born 去掉 para3/para4 并按 LastZ 覆盖，aps_pve_level_old 的刷怪列按 LastZ 同步。
// 用法：node migrate.js <spaceRoot> <lastzRoot>   （只写 Assets/Resources/DataTables 下的 xlsx 和报告）
const fs = require('fs');
const path = require('path');

const spaceRoot = process.argv[2];
const lastzRoot = process.argv[3];
if (!spaceRoot || !lastzRoot) {
  console.error('usage: node migrate.js <spaceRoot> <lastzRoot>');
  process.exit(1);
}

const toolLib = path.join(spaceRoot, 'Tools/xlsx2json/lib');
const XLSX = require(path.join(spaceRoot, 'Tools/xlsx2json/node_modules/xlsx'));
const lua = require(path.join(toolLib, 'lua-table'));

const LEVELS = path.join(spaceRoot, 'Assets/Resources/DataTables');
const LZ_TABLE = path.join(lastzRoot, 'Assets/Main/DataTable/Lua/LuaDatatable');

const LEVEL_SYNC_COLUMNS = ['farm_monster', 'battle_monster', 'speed_z', 'speed_x', 'level_length', 'boss_line'];

function readSheet(file) {
  const wb = XLSX.readFile(file);
  return XLSX.utils.sheet_to_json(wb.Sheets[wb.SheetNames[0]], { header: 1, defval: null, raw: true });
}

function writeSheet(file, name, rows) {
  const ws = XLSX.utils.aoa_to_sheet(rows);
  const wb = XLSX.utils.book_new();
  XLSX.utils.book_append_sheet(wb, ws, name);
  const tmp = file + '.tmp.xlsx';
  XLSX.writeFile(wb, tmp);
  fs.renameSync(tmp, file);
}

function loadLuaTable(file) {
  const t = lua.parse(fs.readFileSync(file, 'utf8'));
  const index = lua.get(t.value, 'index');
  const data = lua.get(t.value, 'data');
  const columns = [...index.keyed]
    .map(([name, def]) => ({ name: String(name), pos: def.items[0], type: String(def.items[1]) }))
    .sort((a, b) => a.pos - b.pos);
  const rows = new Map();
  for (const [key, row] of data.keyed) rows.set(String(key), row.items);
  return { columns, rows };
}

const isBlank = v => v === null || v === undefined || v === '';

// ---------- lw_monster ----------

// LastZ lw_monster.lua 的 34 列；property 是 {[k]=v}，skill/collide_damage 是 {a,b}
const LW_MONSTER_HEAD = {
  id: 'id#id', asset: 'asset#string', model_size: 'model_size#number', avatar: 'avatar#string', icon: 'icon#string',
  relation_type: 'relation_type#number', monster_type: 'monster_type#number', is_boss: 'is_boss#number', param: 'param#number',
  hp_bar_num: 'hp_bar_num#number', death_sound: 'death_sound#string', is_attack: 'is_attack#number', is_move: 'is_move#number',
  move_speed: 'move_speed#number', alert_range: 'alert_range#number', property: 'property#{}', skill: 'skill#[]',
  monster_effect: 'monster_effect#number', hp_bar_height: 'hp_bar_height#number', collide_radius: 'collide_radius#number',
  ignore_hit_stiff: 'ignore_hit_stiff#number', ignore_hit_back: 'ignore_hit_back#number', hide_damage_txt: 'hide_damage_txt#number',
  gold: 'gold#string', behit_sound: 'behit_sound#string', collide_damage: 'collide_damage#[]', collide_count: 'collide_count#number',
  crash_shake: 'crash_shake#string', prefab_change: 'prefab_change#string', death_asset: 'death_asset#string',
  born_show: 'born_show#string', run_ani_speed: 'run_ani_speed#number', run_show: 'run_show#string', monster_ai: 'monster_ai#number',
};

// 这几列在 LastZ 里空值导出为 ""，运行时靠 tonumber("")==nil 走默认值（run_ani_speed 默认 1、collide_count 默认 -1）。
// 声明 #number 会把空格子导成 0，所以和原 barrel_monster_base 一样不写类型，空格子写 '' 保持 "" 输出
const UNTYPED_NUMBER_COLUMNS = new Set(['monster_effect', 'collide_count', 'run_ani_speed', 'monster_ai']);
for (const c of UNTYPED_NUMBER_COLUMNS) LW_MONSTER_HEAD[c] = c;

function emptyAsBlankString(row, cols) {
  cols.forEach((c, i) => {
    if (UNTYPED_NUMBER_COLUMNS.has(c) && isBlank(row[i])) row[i] = '';
  });
  return row;
}

function luaToCell(value, colName) {
  if (value === undefined || value === null) return null;
  if (value instanceof lua.LuaTable) {
    if (colName === 'property') {
      const obj = {};
      for (const [k, v] of value.keyed) obj[String(k)] = lua.toJs(v);
      return Object.keys(obj).length ? JSON.stringify(obj) : null;
    }
    const arr = value.items.map(v => lua.toJs(v));
    return arr.length ? arr.join(',') : null;
  }
  if (value === '') return null;
  return value;
}

function arrayCell(raw) {
  if (isBlank(raw)) return null;
  const s = String(raw).trim().replace(/^\[/, '').replace(/\]$/, '');
  return s === '' ? null : s;
}

function buildLwMonster(report) {
  const lz = loadLuaTable(path.join(LZ_TABLE, 'lw_monster.lua'));
  const cols = lz.columns.map(c => c.name);
  for (const c of cols) if (!LW_MONSTER_HEAD[c]) throw new Error('LastZ lw_monster 出现未知列 ' + c);

  const rows = new Map();
  for (const [id, items] of lz.rows) {
    rows.set(id, cols.map((c, i) => luaToCell(items[i], c)));
  }
  report.lwMonsterFromLastZ = rows.size;

  // space 独有 id：barrel_monster(property) + barrel_monster_base(其余列) 合成一行
  const inst = readSheet(path.join(LEVELS, 'barrel_monster.xlsx'));
  const base = readSheet(path.join(LEVELS, 'barrel_monster_base.xlsx'));
  const baseHead = base[2].map(String);
  const baseById = new Map(base.slice(4).filter(r => r && !isBlank(r[0])).map(r => [String(r[0]), r]));
  const instHead = inst[2].map(String);
  const iId = instHead.indexOf('id'), iBase = instHead.indexOf('baseId'), iProp = instHead.indexOf('property');

  let added = 0;
  const missingBase = [];
  for (const r of inst.slice(4)) {
    if (!r || isBlank(r[iId])) continue;
    const id = String(r[iId]);
    if (rows.has(id)) continue;
    const b = baseById.get(String(r[iBase]));
    if (!b) { missingBase.push(id); continue; }
    const row = cols.map(c => {
      if (c === 'id') return Number(id);
      if (c === 'property') {
        if (isBlank(r[iProp])) return null;
        return JSON.stringify(JSON.parse(String(r[iProp])));
      }
      const bi = baseHead.indexOf(c);
      if (bi < 0) return null;
      const v = b[bi];
      if (isBlank(v)) return null;
      if (c === 'skill' || c === 'collide_damage') return arrayCell(v);
      return v;
    });
    rows.set(id, row);
    added++;
  }
  report.lwMonsterFromSpaceOnly = added;
  report.lwMonsterMissingBase = missingBase;

  const ids = [...rows.keys()].sort((a, b) => Number(a) - Number(b));
  const sheet = [['lw_monster'], [], cols, cols.map(c => LW_MONSTER_HEAD[c])];
  for (const id of ids) sheet.push(emptyAsBlankString(rows.get(id), cols));
  writeSheet(path.join(LEVELS, 'lw_monster.xlsx'), 'lw_monster', sheet);
  report.lwMonsterTotal = ids.length;
  return new Set(ids);
}

// ---------- lw_monster_born ----------

const BORN_COLS = ['id', 'coord', 'type', 'para', 'monster', 'buff_item', 'para2'];
const BORN_HEAD = ['id#id', 'coord#string', 'type#number', 'para#string', 'monster#string', 'buff_item#string', 'para2#string'];

function buildBorn(report) {
  const lz = loadLuaTable(path.join(LZ_TABLE, 'lw_monster_born.lua'));
  const lzCols = lz.columns.map(c => c.name);
  const sp = readSheet(path.join(LEVELS, 'lw_monster_born.xlsx'));
  const spHead = sp[2].map(String);

  const rows = new Map();
  for (const r of sp.slice(4)) {
    if (!r || isBlank(r[0])) continue;
    rows.set(String(r[0]), BORN_COLS.map(c => {
      const i = spHead.indexOf(c);
      return i < 0 || isBlank(r[i]) ? null : r[i];
    }));
  }
  const spaceCount = rows.size;

  let overwritten = 0, changed = [], addedFromLz = 0;
  for (const [id, items] of lz.rows) {
    const row = BORN_COLS.map(c => {
      const i = lzCols.indexOf(c);
      return i < 0 ? null : luaToCell(items[i], c);
    });
    row[0] = Number(id);
    const old = rows.get(id);
    if (old) {
      const diff = BORN_COLS.some((c, i) => String(old[i] ?? '') !== String(row[i] ?? ''));
      if (diff) { overwritten++; if (changed.length < 200) changed.push({ id, space: old, lastz: row }); }
    } else {
      addedFromLz++;
    }
    rows.set(id, row);
  }
  report.bornSpaceRows = spaceCount;
  report.bornOverwrittenByLastZ = overwritten;
  report.bornAddedFromLastZ = addedFromLz;
  report.bornSpaceOnlyKept = spaceCount - (lz.rows.size - addedFromLz);
  report.bornChangedSamples = changed;

  const ids = [...rows.keys()].sort((a, b) => Number(a) - Number(b));
  const sheet = [['lw_monster_born'], [], BORN_COLS.slice(), BORN_HEAD.slice()];
  for (const id of ids) sheet.push(rows.get(id));
  writeSheet(path.join(LEVELS, 'lw_monster_born.xlsx'), 'lw_monster_born', sheet);
  return rows;
}

// ---------- aps_pve_level_old ----------

function syncLevels(report) {
  const lz = loadLuaTable(path.join(LZ_TABLE, 'aps_pve_level_old.lua'));
  const lzCol = {};
  lz.columns.forEach((c, i) => { lzCol[c.name] = i; });

  const file = path.join(LEVELS, 'aps_pve_level_old.xlsx');
  const sheet = readSheet(file);
  const head = sheet[2].map(v => (v === null ? '' : String(v)));
  const col = {};
  LEVEL_SYNC_COLUMNS.forEach(c => { col[c] = head.indexOf(c); if (col[c] < 0) throw new Error('关卡表缺列 ' + c); });
  const fi = head.indexOf('farm_monster');

  let synced = 0, unchanged = 0;
  const spaceOnly = [];
  const changes = {};
  for (let r = 4; r < sheet.length; r++) {
    const row = sheet[r];
    if (!row || isBlank(row[0]) || isBlank(row[fi])) continue;
    const id = String(row[0]);
    const l = lz.rows.get(id);
    // LastZ 同 id 但没有 farm_monster 的是另一种玩法的关（如 1700008 生存 Boss 关），不是同一关，不同步
    if (!l || isBlank(luaToCell(l[lzCol.farm_monster], 'farm_monster'))) { spaceOnly.push(id); continue; }
    let any = false;
    for (const c of LEVEL_SYNC_COLUMNS) {
      if (lzCol[c] === undefined) continue;
      let v = luaToCell(l[lzCol[c]], c);
      // speed_z/level_length 等列没有类型标注，空格子会导成 -1；写 '' 才能和 LastZ 一样导出 ""
      if (isBlank(v)) v = '';
      const cur = isBlank(row[col[c]]) ? '' : row[col[c]];
      if (String(cur) !== String(v)) {
        while (row.length <= col[c]) row.push(null);
        row[col[c]] = v;
        changes[c] = (changes[c] || 0) + 1;
        any = true;
      }
    }
    if (any) synced++; else unchanged++;
  }
  writeSheet(file, 'aps_pve_level_old', sheet);
  report.levelsSynced = synced;
  report.levelsAlreadySame = unchanged;
  report.levelsSpaceOnly = spaceOnly;
  report.levelColumnChanges = changes;
  return sheet;
}

// ---------- 引用完整性 ----------

function checkReferences(levelSheet, bornRows, monsterIds, report) {
  const head = levelSheet[2].map(v => (v === null ? '' : String(v)));
  const fi = head.indexOf('farm_monster');
  const missingBorn = new Set(), missingMonster = new Set();
  for (let r = 4; r < levelSheet.length; r++) {
    const row = levelSheet[r];
    if (!row || isBlank(row[fi])) continue;
    for (const b of String(row[fi]).split('|').filter(Boolean)) {
      const born = bornRows.get(b);
      if (!born) { missingBorn.add(b); continue; }
      for (const pair of String(born[4] ?? '').split(',')) {
        const id = pair.split('|')[0].trim();
        if (id && !monsterIds.has(id)) missingMonster.add(id);
      }
    }
  }
  report.refMissingBorn = [...missingBorn];
  report.refMissingMonster = [...missingMonster];
}

const report = {};
const monsterIds = buildLwMonster(report);
const bornRows = buildBorn(report);
const levelSheet = syncLevels(report);
checkReferences(levelSheet, bornRows, monsterIds, report);

const out = path.join(__dirname, 'migration_report.json');
fs.writeFileSync(out, JSON.stringify(report, null, 1));
const summary = Object.fromEntries(Object.entries(report).map(([k, v]) => [k, Array.isArray(v) ? `[${v.length}]` : (typeof v === 'object' ? v : v)]));
console.log(JSON.stringify(summary, null, 1));
console.log('report ->', out);
