// 挑战生成器离线门禁：在 Lua 5.3 VM 中直接加载运行时 Lua 代码，验证全端确定性与几何/可解/难度带。
// 运行：node Tools/challenge-gen/verify.mjs [--days 365] [--candidates 24]
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = require('fengari');

const ROOT = path.resolve(import.meta.dirname, '../..');
const LUA_ROOT = path.join(ROOT, 'Assets/Main/LuaScripts');
const DATA_ROOT = path.join(ROOT, 'Assets/Main/DataTable/Lua');

function readLua(rel) {
  for (const base of [LUA_ROOT, DATA_ROOT]) {
    const p = path.join(base, rel);
    if (fs.existsSync(p) && fs.statSync(p).isFile()) return fs.readFileSync(p, 'utf8');
  }
  return null;
}

const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);

function pushStr(LL, str) {
  const b = to_luastring(String(str));
  lua.lua_pushlstring(LL, b, b.length);
}

// JS -> Lua：读取工程内 Lua 源文件
lua.lua_pushjsfunction(L, function(LL) {
  const rel = to_jsstring(lua.lua_tostring(LL, 1));
  const src = readLua(rel);
  if (src === null) lua.lua_pushboolean(LL, false);
  else pushStr(LL, src);
  return 1;
});
lua.lua_setglobal(L, to_luastring('__fsReadLua'));

// 内存 PlayerPrefs（仅用于挑战存档单测）
const pp = new Map();
lua.lua_pushjsfunction(L, function(LL) {
  const key = to_jsstring(lua.lua_tostring(LL, 1));
  const def = to_jsstring(lua.lua_tostring(LL, 2));
  pushStr(LL, pp.has(key) ? pp.get(key) : def);
  return 1;
});
lua.lua_setglobal(L, to_luastring('__ppGet'));
lua.lua_pushjsfunction(L, function(LL) {
  pp.set(to_jsstring(lua.lua_tostring(LL, 1)), to_jsstring(lua.lua_tostring(LL, 2)));
  return 0;
});
lua.lua_setglobal(L, to_luastring('__ppSet'));

const PRELUDE = `
local origRequire = require
function require(mod)
  if package.loaded[mod] ~= nil then return package.loaded[mod] end
  local rel = string.gsub(mod, "%.", "/") .. ".lua"
  local src = __fsReadLua(rel)
  if not src then return origRequire(mod) end
  local chunk, err = load(src, rel)
  if not chunk then error("load " .. rel .. ": " .. tostring(err)) end
  local ret = chunk()
  if ret == nil then ret = true end
  package.loaded[mod] = ret
  return ret
end

Logger = { Log = function() end, LogError = function(...) print("[ERR]", ...) end }

BaseClass = function(name, parent)
  local cls = {}
  cls.__index = cls
  cls.__init = function(self, ...) end
  cls.New = function(...)
    local o = setmetatable({}, cls)
    if o.__init then o:__init(...) end
    return o
  end
  return cls
end

CS = {
  UnityEngine = {
    PlayerPrefs = {
      GetString = function(k, d) return __ppGet(k, d or "") end,
      SetString = function(k, v) __ppSet(k, v) end,
      GetInt = function(k, d) return tonumber(__ppGet(k, tostring(d or 0))) or (d or 0) end,
      SetInt = function(k, v) __ppSet(k, tostring(v)) end,
      Save = function() end,
    },
  },
  System = {
    DateTimeOffset = { UtcNow = { ToUnixTimeSeconds = function()
      return _G.ChallengeUtcNowSeconds and _G.ChallengeUtcNowSeconds() or 1798732800
    end } },
  },
}

-- 项目 StringUtil 的最小等价实现（复合解析规则：| -> ; -> ,）
function string.split(s, sep)
  if s == nil then return nil end
  local out = {}
  local pos = 1
  while true do
    local i, j = string.find(s, sep, pos, true)
    if not i then out[#out + 1] = string.sub(s, pos); break end
    out[#out + 1] = string.sub(s, pos, i - 1)
    pos = j + 1
  end
  return out
end
function string.string2array_i(s, sep)
  local parts = string.split(s, sep or ",") or {}
  local out = {}
  for i, v in ipairs(parts) do out[i] = tonumber(v) end
  return out
end

local lc = {}
function lc:getTable(name)
  return require("LuaDatatable." .. name)
end
local function makeLine(tbl, id)
  return {
    getValue = function(_, field, def)
      local idx = tbl.index[field]
      local v = idx and tbl.data[id] and tbl.data[id][idx[1]]
      if v == nil or v == "" then return def end
      return v
    end,
    getIntValue = function(self, field, def)
      local v = self:getValue(field, def)
      if v == "" or v == nil then return def or 0 end
      return tonumber(v) or def or 0
    end,
    getStrValue = function(self, field, def)
      return tostring(self:getValue(field, def))
    end,
  }
end
function lc:visitTable(name, cb)
  local t = self:getTable(name)
  if not t or not t.data then return end
  for k, v in pairs(t.data) do cb(k, makeLine(t, k)) end
end
function lc:getValue(name, id, field, def)
  local t = self:getTable(name)
  if not t or not t.index or not t.index[field] then return def or "" end
  local row = t.data[id]
  if not row then return def or "" end
  local v = row[t.index[field][1]]
  if v == nil or v == "" then return def or "" end
  return v
end
function lc:getIntValue(name, id, field, def)
  local v = self:getValue(name, id, field, def)
  if v == "" then return def or 0 end
  return tonumber(v) or def or 0
end
function lc:getStrValue(name, id, field, def)
  return tostring(self:getValue(name, id, field, def))
end
LocalController = { instance = function() return lc end }

math.randomseed(1) -- 主线兜底路径不受影响；挑战链路禁用 math.random
`;

function runLua(code, chunkName) {
  const status = lauxlib.luaL_dostring(L, to_luastring(code, true));
  if (status !== lua.LUA_OK) {
    const err = to_jsstring(lua.lua_tostring(L, -1));
    lua.lua_pop(L, 1);
    throw new Error(`${chunkName}: ${err}`);
  }
}
runLua(PRELUDE, 'prelude');
runLua(fs.readFileSync(path.join(import.meta.dirname, 'verify.lua'), 'utf8'), 'verify.lua');

// 解析参数
const args = process.argv.slice(2);
if (args.includes('--audit-source')) {
  const XLSX = require('../xlsx2json/node_modules/xlsx');
  const wbL = XLSX.readFile(path.join(ROOT, 'Assets/Resources/DataTables/mahjong_level.xlsx'));
  const wbC = XLSX.readFile(path.join(ROOT, 'Assets/Resources/DataTables/mahjong_level_cell.xlsx'));
  const rowsL = XLSX.utils.sheet_to_json(wbL.Sheets.mahjong_level, { header: 1, defval: '' });
  const rowsC = XLSX.utils.sheet_to_json(wbC.Sheets.mahjong_level_cell, { header: 1, defval: '' });
  const cellsMap = new Map(rowsC.slice(4).map(r => [Number(r[0]), r[1]]));
  lua.lua_getglobal(L, to_luastring('ChallengeAuditSourceLevels'));
  lua.lua_newtable(L);
  let idx = 0;
  for (const r of rowsL.slice(4)) {
    if (!r[0]) continue;
    const id = Number(r[0]);
    idx++;
    lua.lua_newtable(L);
    lua.lua_pushinteger(L, id); lua.lua_setfield(L, -2, to_luastring('id'));
    lua.lua_pushinteger(L, Number(r[1])); lua.lua_setfield(L, -2, to_luastring('vertSize'));
    lua.lua_pushinteger(L, Number(r[2])); lua.lua_setfield(L, -2, to_luastring('horSize'));
    pushStr(L, cellsMap.get(id) || ''); lua.lua_setfield(L, -2, to_luastring('cellsRaw'));
    lua.lua_rawseti(L, -2, idx);
  }
  lua.lua_call(L, 1, 1);
  const lines = [];
  lua.lua_pushnil(L);
  while (lua.lua_next(L, -2) !== 0) {
    lines.push(to_jsstring(lua.lua_tostring(L, -1)));
    lua.lua_pop(L, 1);
  }
  lua.lua_pop(L, 1);
  for (const line of lines) console.log(' ', line);
  process.exit(0);
}
if (args.includes('--shell-audit')) {
  lua.lua_getglobal(L, to_luastring('ChallengeShellAudit'));
  lua.lua_call(L, 0, 1);
  const lines = [];
  lua.lua_pushnil(L);
  while (lua.lua_next(L, -2) !== 0) {
    lines.push(to_jsstring(lua.lua_tostring(L, -1)));
    lua.lua_pop(L, 1);
  }
  lua.lua_pop(L, 1);
  for (const line of lines) console.log(' ', line);
  process.exit(0);
}
const daysArg = Number(args[args.indexOf('--days') + 1]) || 365;
const forceAll = args.includes('--all-variants');

// 生成日期串（不依赖系统时区）
const epochDayOf20270101 = 20819;
const days = [];
for (let i = 0; i < daysArg; i++) {
  lua.lua_getglobal(L, to_luastring('Challenge'));
  lua.lua_getfield(L, -1, to_luastring('DateKeyFromEpochDay'));
  lua.lua_pushinteger(L, epochDayOf20270101 + i);
  lua.lua_call(L, 1, 1);
  days.push(to_jsstring(lua.lua_tostring(L, -1)));
  lua.lua_pop(L, 2);
}

// 调用 ChallengeVerifyRun(days, forceAll)
lua.lua_getglobal(L, to_luastring('ChallengeVerifyRun'));
lua.lua_newtable(L);
for (let i = 0; i < days.length; i++) {
  pushStr(L, days[i]);
  lua.lua_rawseti(L, -2, i + 1);
}
lua.lua_pushboolean(L, forceAll ? 1 : 0);
lua.lua_call(L, 2, 1);

function field(name) {
  lua.lua_getfield(L, -1, to_luastring(name));
  return lua.lua_tostring(L, -1);
}
const report = {};
for (const k of ['total','geomFail','solvableFail','detFail','openingHit','densityHit','zeroHit','wonCount','tileMin','tileMax','maxMs','totalMs']) {
  lua.lua_getfield(L, -1, to_luastring(k));
  report[k] = Number(lua.lua_tonumber(L, -1));
  lua.lua_pop(L, 1);
}
lua.lua_getfield(L, -1, to_luastring('samples'));
const samples = [];
lua.lua_pushnil(L);
while (lua.lua_next(L, -2) !== 0) {
  samples.push(to_jsstring(lua.lua_tostring(L, -1)));
  lua.lua_pop(L, 1);
}
lua.lua_pop(L, 1);
lua.lua_getfield(L, -1, to_luastring('failures'));
const failures = [];
lua.lua_pushnil(L);
while (lua.lua_next(L, -2) !== 0) {
  failures.push(to_jsstring(lua.lua_tostring(L, -1)));
  lua.lua_pop(L, 1);
}
lua.lua_pop(L, 2);

console.log('=== Challenge Generator Offline Gate ===');
console.log('days:', daysArg, 'forceAllVariants:', forceAll, 'builds:', report.total);
console.log('tile range:', report.tileMin, '-', report.tileMax);
console.log('geometry fail:', report.geomFail, '| constructive fail:', report.solvableFail, '| determinism fail:', report.detFail);
console.log('band hit: opening', `${report.openingHit}/${report.total}`, 'density', `${report.densityHit}/${report.total}`, 'zeroMatch', `${report.zeroHit}/${report.total}`);
console.log('simulation won:', `${report.wonCount}/${report.total}`);
console.log('time: total', `${report.totalMs.toFixed(1)}ms`, 'max', `${report.maxMs.toFixed(2)}ms`, 'avg', `${(report.totalMs / Math.max(1, report.total)).toFixed(2)}ms`);
console.log('--- samples ---');
for (const s of samples.slice(0, 8)) console.log(' ', s);
if (failures.length) {
  console.log('--- failures (first 20) ---');
  for (const f of failures.slice(0, 20)) console.log(' ', f);
}
const pass = report.total > 0 && report.geomFail === 0 && report.solvableFail === 0 && report.detFail === 0;
console.log('VERDICT:', pass ? 'PASS' : 'FAIL');
process.exit(pass ? 0 : 1);
