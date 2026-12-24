// 《旁门仙路》v0.2.73 配置表校验 + LuaDatatable 生成。
// 用法：
//   node build-config.mjs check   校验源表
//   node build-config.mjs build   校验并生成 PangMen_*.lua
//   node build-config.mjs verify  校验并检查已生成 Lua 是否与源表一致（不写文件）
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { readXlsxTable } from './xlsx-io.mjs';

const ROOT = path.dirname(fileURLToPath(import.meta.url));
const SRC_DIR = path.join(ROOT, 'Configurations');
const OUT_DIR = path.resolve(ROOT, '../../Assets/Main/DataTable/Lua/LuaDatatable');
const SOURCE_VERSION = 'v0.2.73';

// key 列：生成后的 LocalController 表以该列为 data 的下标。
const TABLES = {
  item: { key: 'id' },
  building: { key: 'id' },
  monster: { key: 'id' },
  skill: { key: 'id' },
  player: { key: 'id' },
  const: { key: 'name' },
  level: { key: 'id' },
  realm: { key: 'id' },
  job: { key: 'id' },
  shop: { key: 'itemId' },
  merge: { key: 'fromId' },
  bag: { key: 'lv' },
  plot: { key: 'id' },
  dungeon: { key: 'id' },
  resource: { key: 'id' },
};
const KEYS = Object.keys(TABLES);
const NON_KEY_COLUMNS = new Set(['remark']);

function readAll() {
  const errors = [];
  const warnings = [];
  const tables = {};
  const present = fs.readdirSync(SRC_DIR).filter((f) => /\.xlsx$/i.test(f) && !f.startsWith('~$'));
  const expected = new Set(KEYS.map((k) => `${k}.xlsx`));
  for (const f of present) if (!expected.has(f)) errors.push(`多余的 xlsx：${f}`);
  for (const key of KEYS) {
    const file = path.join(SRC_DIR, `${key}.xlsx`);
    if (!fs.existsSync(file)) {
      errors.push(`缺少源表：${key}.xlsx`);
      continue;
    }
    let table;
    try {
      table = readXlsxTable(file);
    } catch (err) {
      errors.push(String(err?.message || err));
      continue;
    }
    if (table.title !== key) errors.push(`${key}.xlsx 第 1 行表名应为 ${key}，实际是「${table.title}」`);
    if (table.sheetName !== key) errors.push(`${key}.xlsx 工作表名应为 ${key}，实际是「${table.sheetName}」`);
    const keyCol = TABLES[key].key;
    if (!table.headers.includes(keyCol)) {
      errors.push(`${key}.xlsx 缺少 key 列 ${keyCol}`);
      continue;
    }
    const keyType = table.types[table.headers.indexOf(keyCol)];
    if (keyType !== 'number' && keyType !== 'id' && keyType !== 'string') {
      errors.push(`${key}.xlsx 的 key 列 ${keyCol} 类型为 ${keyType}，必须是 number/id/string`);
    }
    const seen = new Set();
    for (const row of table.rows) {
      const v = row[keyCol];
      if (v === '' || v === undefined || v === null) {
        errors.push(`${key}.xlsx 第 ${row.__line} 行缺少 key（${keyCol}）`);
        continue;
      }
      const k = `${typeof v}:${v}`;
      if (seen.has(k)) errors.push(`${key}.xlsx 第 ${row.__line} 行 key 重复：${keyCol}=${v}`);
      seen.add(k);
    }
    tables[key] = table;
  }
  if (errors.length) return { tables, errors, warnings };
  errors.push(...checkSemantics(tables, warnings));
  return { tables, errors, warnings };
}

/** 跨表外键与数据约束；只报能确定的问题。 */
function checkSemantics(tables, warnings) {
  const errors = [];
  const rows = (key) => tables[key].rows;
  const ids = (key, col) => new Set(rows(key).map((r) => r[col]));
  const warn = (msg) => warnings.push(msg);
  const must = (cond, msg) => { if (!cond) errors.push(msg); };

  const itemIds = ids('item', 'id');
  const buildingIds = ids('building', 'id');
  const skillIds = ids('skill', 'id');
  const monsterIds = ids('monster', 'id');
  const levelIds = ids('level', 'id');
  const realmIds = ids('realm', 'id');
  const dungeonIds = ids('dungeon', 'id');

  // 常量与储物袋列数
  const constMap = new Map(rows('const').map((r) => [r.name, r.value]));
  must(constMap.has('BagCols'), 'const 表缺少 BagCols');
  must(constMap.has('CoreBuildingId') && buildingIds.has(Number(constMap.get('CoreBuildingId'))), 'const.CoreBuildingId 在建筑表中不存在');
  must(constMap.has('DoorBaseId') && buildingIds.has(Number(constMap.get('DoorBaseId'))), 'const.DoorBaseId 在建筑表中不存在');

  // 道具 / 建筑 / 技能 / 怪物
  for (const it of rows('item')) {
    must(Number.isInteger(it.id) && it.id > 0, `道具 ${it.id} 的 id 非法`);
    must(String(it.name || '').trim() !== '', `道具 ${it.id} 缺少名称`);
    must(String(it.resourceCfgId || '').trim() !== '', `道具 ${it.id} 缺少 resourceCfgId`);
    if (it.resourceCfgId !== '' && !ids('resource', 'id').has(it.resourceCfgId)) {
      errors.push(`道具 ${it.id} 的 resourceCfgId=${it.resourceCfgId} 在资源表中不存在`);
    }
  }
  for (const b of rows('building')) {
    must(itemIds.has(b.id), `建筑 ${b.id} 在道具表中不存在`);
    if (b.nextLvId && !buildingIds.has(b.nextLvId)) errors.push(`建筑 ${b.id} 的 nextLvId=${b.nextLvId} 不存在`);
    if (b.frontBuildingId && !buildingIds.has(b.frontBuildingId)) errors.push(`建筑 ${b.id} 的 frontBuildingId=${b.frontBuildingId} 不存在`);
  }
  for (const m of rows('monster')) {
    must(m.id === m.baseId + m.lv - 1, `怪物 ${m.id} 的 id 应等于 baseId(${m.baseId}) + lv(${m.lv}) - 1`);
    const skillList = stringList(m.idskill).map(Number).filter((n) => n > 0);
    for (const sid of skillList) if (!skillIds.has(sid)) errors.push(`怪物 ${m.id} 的技能 ${sid} 不存在`);
  }
  for (const s of rows('skill')) {
    must(String(s.name || '').trim() !== '', `技能 ${s.id} 缺少名称`);
  }

  // 境界 / 关卡
  for (const r of rows('realm')) {
    if (r.id > 0 && r.breakLevelId && !levelIds.has(r.breakLevelId)) {
      errors.push(`境界 ${r.id}（${r.name}）的 breakLevelId=${r.breakLevelId} 不存在`);
    }
  }
  for (const l of rows('level')) {
    must(l.row >= 1 && l.column >= 1, `关卡 ${l.id} 的 row/column 非法`);
    const mids = objectItems(l.monsterIds).map(Number).filter((n) => n > 0);
    if (!mids.length) errors.push(`关卡 ${l.id} 未配置 monsterIds`);
    for (const mid of mids) {
      const hit = rows('monster').some((m) => m.baseId === mid);
      if (!hit) errors.push(`关卡 ${l.id} 的怪物 ${mid} 在怪物表中不存在`);
    }
    const houses = points(l.housePoint, true);
    for (const h of houses) {
      const d = rows('dungeon').find((x) => x.id === h.id);
      if (!d) { errors.push(`关卡 ${l.id} 引用的洞府 ${h.id} 不存在`); continue; }
      const grid = objectItems(d.gridArray);
      if (h.x < 0 || h.y < 0 || h.x + (grid[0]?.length || 0) > l.column || h.y + grid.length > l.row) {
        errors.push(`关卡 ${l.id} 的洞府 ${h.id} 摆放越界`);
      }
    }
    for (const p of points(l.monsterPoint, false)) {
      if (p.x < 0 || p.y < 0 || p.x >= l.column || p.y >= l.row) {
        errors.push(`关卡 ${l.id} 的怪物出生点 (${p.x},${p.y}) 越界`);
      }
    }
    if (l.mode === '破境幻境' && mids.length !== 1) errors.push(`关卡 ${l.id} 是破境幻境，monsterIds 只能填 1 种心魔`);
  }

  // 洞府
  for (const d of rows('dungeon')) {
    const grid = objectItems(d.gridArray);
    if (!grid.length) { errors.push(`洞府 ${d.id} 的 gridArray 为空`); continue; }
    const w = String(grid[0]).length;
    for (const row of grid) if (String(row).length !== w) errors.push(`洞府 ${d.id} 的 gridArray 行宽不一致`);
    const joined = grid.join('');
    for (const c of joined) if (!'01234'.includes(c)) { errors.push(`洞府 ${d.id} 的 gridArray 出现非法格子「${c}」`); break; }
    const core = joined.split('3').length - 1;
    if (core !== 1) errors.push(`洞府 ${d.id} 的蒲团格数量为 ${core}（应为 1）`);
    if (!joined.includes('4')) errors.push(`洞府 ${d.id} 没有门`);
  }

  // 职业
  let jobGroups = 0;
  const groups = new Map();
  for (const j of rows('job')) {
    if (!groups.has(j.baseId)) groups.set(j.baseId, []);
    groups.get(j.baseId).push(j);
  }
  jobGroups = groups.size;
  must(jobGroups >= 2, '职业表至少需要 2 个职业');
  for (const [baseId, list] of groups) {
    if (!list.some((r) => r.lvid === 0)) errors.push(`职业 ${baseId} 缺少凡人境行（lvid=0）`);
    for (const r of list) if (r.lvid > 0 && !realmIds.has(r.lvid)) errors.push(`职业 ${baseId} 的 lvid=${r.lvid} 在境界表中不存在`);
  }

  // 储物袋
  const bagLevels = rows('bag').map((b) => b.lv).sort((a, b) => a - b);
  for (let i = 0; i < bagLevels.length; i++) {
    if (bagLevels[i] !== i + 1) { errors.push(`背包表等级不连续：期望 ${i + 1}，实际 ${bagLevels[i]}`); break; }
  }

  // 商店 / 合成
  for (const s of rows('shop')) {
    if (!itemIds.has(s.itemId)) errors.push(`商店商品 ${s.itemId} 在道具表中不存在`);
  }
  for (const m of rows('merge')) {
    if (!itemIds.has(m.fromId)) errors.push(`合成 fromId=${m.fromId} 在道具表中不存在`);
    if (!itemIds.has(m.toId)) errors.push(`合成 toId=${m.toId} 在道具表中不存在`);
    if (m.fromId === m.toId) errors.push(`合成 fromId 与 toId 相同：${m.fromId}`);
  }

  // 剧情
  const triggers = new Set();
  for (const r of rows('plot')) {
    if (!r.trigger) { errors.push(`剧情第 ${r.__line} 行缺少 trigger`); continue; }
    if (triggers.has(r.trigger)) errors.push(`剧情 trigger 重复：${r.trigger}`);
    triggers.add(r.trigger);
  }
  for (const r of rows('plot')) {
    if (r.nextTrigger && r.nextTrigger !== 'null' && !triggers.has(r.nextTrigger) && !String(r.nextTrigger).startsWith('PopUp')) {
      errors.push(`剧情 ${r.trigger} 的 nextTrigger=${r.nextTrigger} 既没有台词也不是 PopUp* 动作事件`);
    }
  }
  must(triggers.has('Prologue_1'), '剧情表缺少 Prologue_1');

  if (!errors.length) {
    warn(`契约检查通过：${KEYS.length} 张表、${KEYS.reduce((n, k) => n + rows(k).length, 0)} 行数据`);
  }
  return errors;
}

function stringList(value) {
  if (typeof value === 'object' && value) return objectItems(value);
  return String(value ?? '').split(/[|,]/).map((s) => s.trim()).filter((s) => s !== '');
}
function objectItems(value) {
  if (Array.isArray(value)) return value;
  if (typeof value === 'string') {
    const s = value.trim();
    if (s.startsWith('{')) {
      try { return objectItems(JSON.parse(s)); } catch { return []; }
    }
    if (s === '') return [];
    return s.split(/[|,]/).map((x) => x.trim()).filter((x) => x !== '');
  }
  if (value && typeof value === 'object') {
    if (Array.isArray(value.items)) return value.items;
    return Object.values(value);
  }
  return [];
}
function points(value, keyIsId) {
  if (typeof value === 'string') {
    try { value = JSON.parse(value); } catch { return []; }
  }
  if (!value || typeof value !== 'object' || Array.isArray(value)) return [];
  const out = [];
  for (const [key, val] of Object.entries(value)) {
    if (key === 'items' || !Array.isArray(val) || val.length < 2) continue;
    const x = Number(val[0]);
    const y = Number(val[1]);
    if (!Number.isFinite(x) || !Number.isFinite(y)) continue;
    let id = 0;
    if (keyIsId) {
      const m = /^(\d+)(?:#\d+)?$/.exec(key);
      if (!m) continue;
      id = Number(m[1]);
    }
    out.push({ id, x, y });
  }
  return out;
}

function luaString(s) {
  let out = '"';
  for (const ch of String(s)) {
    const code = ch.codePointAt(0);
    if (ch === '\\') out += '\\\\';
    else if (ch === '"') out += '\\"';
    else if (ch === '\n') out += '\\n';
    else if (ch === '\r') out += '\\r';
    else if (ch === '\t') out += '\\t';
    else if (code < 0x20 || code === 0x7f) out += `\\${String(code).padStart(3, '0')}`;
    else out += ch;
  }
  return `${out}"`;
}
function luaValue(v) {
  if (typeof v === 'number') return Number.isFinite(v) ? String(v) : '0';
  if (typeof v === 'boolean') return v ? 'true' : 'false';
  if (v === null || v === undefined) return 'nil';
  if (Array.isArray(v)) return `{${v.map(luaValue).join(', ')}}`;
  if (typeof v === 'object') {
    const parts = Object.keys(v).map((k) => `[${luaString(k)}] = ${luaValue(v[k])}`);
    return `{${parts.join(', ')}}`;
  }
  return luaString(v);
}
function luaTableKey(v) {
  return typeof v === 'number' ? String(v) : luaString(v);
}

function generateTable(key, table) {
  const { key: keyCol } = TABLES[key];
  const keyIdx = table.headers.indexOf(keyCol);
  const rows = [...table.rows].sort((a, b) => {
    const av = a[keyCol];
    const bv = b[keyCol];
    if (typeof av === 'number' && typeof bv === 'number') return av - bv;
    return String(av).localeCompare(String(bv), 'en');
  });
  const lines = [];
  lines.push('-- 本文件由 Tools/PangMenConfig/build-config.mjs 生成，请勿手改。');
  lines.push(`-- 源表：Tools/PangMenConfig/Configurations/${key}.xlsx（旁门仙路 ${SOURCE_VERSION}）`);
  lines.push('local data_table =');
  lines.push('{');
  // 源表行顺序（Lua 的 data 以 key 为下标，pairs 遍历不保序，业务排序依赖这里）
  lines.push('    ["order"] = {');
  lines.push(`        ${table.rows.map((row) => luaTableKey(row[keyCol])).join(', ')},`);
  lines.push('    },');
  lines.push('    ["index"] = {');
  table.headers.forEach((h, i) => {
    let type = table.types[i];
    if (type === 'id') type = 'number';
    if (type === '{}') type = 'table';
    const def = `${`    [${luaString(h)}]`} = {${i + 1}, ${luaString(type)}},`;
    lines.push(def);
  });
  lines.push('    },');
  lines.push('    ["data"] = {');
  for (const row of rows) {
    const values = table.headers.map((h) => luaValue(row[h]));
    lines.push(`        [${luaTableKey(row[keyCol])}] = {${values.join(', ')}},`);
  }
  lines.push('    },');
  lines.push('}');
  lines.push('');
  lines.push('return data_table');
  lines.push('');
  return lines.join('\n');
}

function run(cmd) {
  const { tables, errors, warnings } = readAll();
  for (const w of warnings) console.log(`  · ${w}`);
  if (errors.length) {
    console.error(`配置校验失败（${errors.length} 项）`);
    for (const e of errors) console.error(`  - ${e}`);
    process.exitCode = 1;
    return { ok: false, tables, errors, warnings };
  }
  if (cmd === 'check') {
    console.log(`配置校验通过：${KEYS.length} 张 xlsx，表头、类型、key、外键一致`);
    return { ok: true, tables, errors, warnings };
  }
  const outputs = new Map(KEYS.map((k) => [`PangMen_${k}.lua`, generateTable(k, tables[k])]));
  if (cmd === 'build') {
    fs.mkdirSync(OUT_DIR, { recursive: true });
    for (const [name, content] of outputs) fs.writeFileSync(path.join(OUT_DIR, name), content, 'utf8');
    console.log(`已生成 ${outputs.size} 张 Lua 表到 ${path.relative(process.cwd(), OUT_DIR) || OUT_DIR}`);
    return { ok: true, tables, errors, warnings, outputs };
  }
  if (cmd === 'verify') {
    let drift = 0;
    for (const [name, content] of outputs) {
      const file = path.join(OUT_DIR, name);
      const existing = fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : null;
      if (existing !== content) {
        drift++;
        console.error(`  - 生成物与源表不一致：${name}`);
      }
    }
    if (drift) {
      console.error(`有 ${drift} 张 Lua 表需要重新生成，请运行 node build-config.mjs build`);
      process.exitCode = 1;
      return { ok: false, tables, errors, warnings, outputs };
    }
    console.log(`生成物一致：${outputs.size} 张 PangMen_*.lua 与源表匹配`);
    return { ok: true, tables, errors, warnings, outputs };
  }
  console.error('用法：node build-config.mjs <check|build|verify>');
  process.exitCode = 2;
  return { ok: false, tables, errors, warnings };
}

const cmd = process.argv[2] || 'check';
run(cmd);
