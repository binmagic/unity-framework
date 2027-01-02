// 生成挑战模式 2 张源表并追加 mahjong_config 7 个数值键。
// 骨架直接取自已通过几何门禁的 101-111 关牌位，保证 4 格全支撑 / 错位骑缝 / 层严格递减。
// 运行：node Tools/challenge-gen/build-tables.mjs
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const XLSX = require('../xlsx2json/node_modules/xlsx');

const ROOT = path.resolve(import.meta.dirname, '../..');
const DT = path.join(ROOT, 'Assets/Resources/DataTables');

function readSheet(file, sheet) {
  const wb = XLSX.readFile(path.join(DT, file));
  return XLSX.utils.sheet_to_json(wb.Sheets[sheet], { header: 1, defval: '' });
}

function writeSingleSheet(file, sheetName, rows) {
  const wb = XLSX.utils.book_new();
  const ws = XLSX.utils.aoa_to_sheet(rows);
  XLSX.utils.book_append_sheet(wb, ws, sheetName);
  XLSX.writeFile(wb, path.join(DT, file));
}

function makeMeta(file) {
  const metaPath = path.join(DT, file + '.meta');
  if (fs.existsSync(metaPath)) return;
  const guid = crypto.createHash('md5').update('mahjong-challenge:' + file).digest('hex');
  const text = `fileFormatVersion: 2\nguid: ${guid}\nDefaultImporter:\n  externalObjects: {}\n  userData: \n  assetBundleName: \n  assetBundleVariant: \n`;
  fs.writeFileSync(metaPath, text, 'utf8');
}

// ---- 1. Shell 表：从已验证关卡抽取 ----
const levelRows = readSheet('mahjong_level.xlsx', 'mahjong_level');
const cellRows = readSheet('mahjong_level_cell.xlsx', 'mahjong_level_cell');
const levelMap = new Map();
for (let i = 4; i < levelRows.length; i++) {
  const r = levelRows[i];
  if (r[0] === '' || r[0] == null) continue;
  levelMap.set(Number(r[0]), r);
}
const cellsMap = new Map();
for (let i = 4; i < cellRows.length; i++) {
  const r = cellRows[i];
  if (r[0] === '' || r[0] == null) continue;
  cellsMap.set(Number(r[0]), r[1]);
}

// 取自已上线 96-111 关：4 格全支撑 / 层严格递减 / CanShuffle 全部由离线门禁复核
const SHELLS = [
  { id: 101, name: 'S_LIGHT_WING', src: 98 },
  { id: 102, name: 'S_GATE',       src: 101 },
  { id: 103, name: 'S_BUTTERFLY',  src: 102 },
  { id: 104, name: 'S_TWIN',       src: 103 },
  { id: 105, name: 'S_TOWER',      src: 104 },
  { id: 106, name: 'S_SPIRE',      src: 107 },
  { id: 107, name: 'S_CITADEL',    src: 109 },
  { id: 108, name: 'S_PYRAMID',    src: 110 },
];

const shellRows = [
  ['麻将周期挑战几何骨架表（cells 与 mahjong_level_cell 同构，运行时用 StringUtil 解析）', '', '', '', '', ''],
  ['', '', '', '', '', ''],
  [
    '骨架编号，稳定唯一【关联mahjong_challenge_variant.shell_pool】',
    '骨架名称（抽象化，换皮可改）',
    '网格行数（0-based def 行上界+1）',
    '网格列数（0-based def 列上界+2）',
    '缩放（对齐 mahjong_level，渲染层未使用）',
    '牌位数据cells#string【与mahjong_level_cell同格式】\n# "row;col;layer,layer|row;col;layer"\n1;0;0|6;1;1,2',
  ],
  ['id#id', 'name#string', 'vert_size#number', 'hor_size#number', 'scale#number', 'cells#string'],
];

for (const s of SHELLS) {
  const lv = levelMap.get(s.src);
  const cells = cellsMap.get(s.src);
  if (!lv || !cells) throw new Error(`缺失源关卡 ${s.src}`);
  shellRows.push([s.id, s.name, Number(lv[1]), Number(lv[2]), Number(lv[5]), cells]);
}
writeSingleSheet('mahjong_challenge_shell.xlsx', 'mahjong_challenge_shell', shellRows);
makeMeta('mahjong_challenge_shell.xlsx');

// ---- 2. Variant 表 ----
const variantHeader = [
  'id#id', 'effective_month#string', 'rotate_index#number', 'variant_id#string', 'display_name#string',
  'shell_pool#[]', 'order_bias#string', 'opening_pairs_min#number', 'opening_pairs_max#number',
  'pm_density_min#number', 'pm_density_max#number', 'max_zero_match#number',
  'star_pairs#number', 'wild_pairs#number', 'category_wild_pairs#number', 'face_down_pairs#number',
  'allow_hint#bool', 'allow_shuffle#bool', 'allow_undo#bool', 'auto_rescue#bool',
  'shuffle_limit#number', 'undo_limit#number', 'hint_limit#number', 'auto_rescue_limit#number',
  'star_2_ratio#number', 'star_3_ratio#number',
  'max_shuffle_3star#number', 'max_undo_3star#number', 'require_no_restart_3star#bool',
];
const variantDesc = [
  '变体编号，稳定唯一', '生效月份YYYYMM（取<=挑战日所在月的最大版本，按月冻结历史）',
  '同版本轮换序号（0-based）', '变体标识（枚举：VA_CLASSIC/VA_PURIST/VA_COMBO/VA_GRAND）',
  '界面显示名（抽象化，换皮可改）',
  '骨架ID池#[]【关联mahjong_challenge_shell.id】\n# 裸逗号列表\n101,102,103,104',
  '拆除序偏好枚举（top=先拆上层/edge=先拆边缘/spread=均匀铺开）',
  '开局可消对目标带下限', '开局可消对目标带上限',
  '平均可消对密度目标带下限', '平均可消对密度目标带上限',
  '仿真零可消对次数上限',
  '星牌对数（每对2张，只与星牌配对）', '任意牌对数（每对2张，可与任意牌配对）',
  '分类万能牌对数（每对2张同分类）', '暗牌对数（每对2张普通牌牌背朝上）',
  '是否允许提示', '是否允许主动洗牌', '是否允许撤销', '是否允许无安全可点自动救援',
  '主动洗牌独立次数上限（-1=用主线库存，0=禁用）',
  '撤销次数上限（-1=不限次数， >=0=挑战独立计数）',
  '提示独立次数上限（-1=用主线库存，0=禁用）', '自动救援最大次数',
  '2星得分比阈值（score/base_total）', '3星得分比阈值（score/base_total）',
  '3星质量条件：主动洗牌次数上限', '3星质量条件：撤销次数上限', '3星质量条件：是否要求无失败重开',
];
const variantRows = [
  ['麻将周期挑战变体表（4 变体按月轮换；难度锁牌面密度带而非只锁牌数）', ...Array(variantHeader.length - 1).fill('')],
  Array(variantHeader.length).fill(''),
  variantDesc,
  variantHeader,
  [1, '202701', 0, 'VA_CLASSIC', '经典日', '101,102,103,104', 'spread',
    4, 6, 0.075, 0.095, 2, 2, 1, 1, 0,
    true, true, true, true, -1, -1, -1, 5,
    1.55, 2.05, 0, 1, false],
  [2, '202701', 1, 'VA_PURIST', '纯净日', '103,104,105', 'top',
    3, 5, 0.065, 0.085, 3, 1, 0, 0, 0,
    false, false, true, false, 0, 3, 0, 0,
    1.60, 2.10, 0, 1, true],
  [3, '202701', 2, 'VA_COMBO', '连击日', '101,102,103,104', 'edge',
    5, 7, 0.090, 0.115, 2, 3, 2, 0, 0,
    true, true, true, true, -1, -1, -1, 5,
    1.80, 2.25, 0, 1, false],
  [4, '202701', 3, 'VA_GRAND', '大盘日', '106,107,108', 'top',
    3, 5, 0.055, 0.075, 4, 2, 1, 0, 2,
    true, true, true, true, 2, 3, -1, 2,
    1.50, 1.95, 1, 2, false],
];
writeSingleSheet('mahjong_challenge_variant.xlsx', 'mahjong_challenge_variant', variantRows);
makeMeta('mahjong_challenge_variant.xlsx');

// ---- 3. mahjong_config 追加挑战相关数值键 ----
const rawCfgRows = readSheet('mahjong_config.xlsx', 'mahjong_config');
const challengeKeys = new Set([
  'challenge_seed_version', 'challenge_tz_offset_sec', 'challenge_refresh_hour',
  'challenge_anchor_epoch_day', 'challenge_candidate_count',
  'challenge_backfill_days', 'challenge_trophy_once',
  // 榜单分（积分 + 时间奖励）参数
  'challenge_time_par_base_sec', 'challenge_time_par_sec_per_pair',
  'challenge_time_bonus_per_sec', 'challenge_time_bonus_cap',
]);
const cfgRows = rawCfgRows.slice(0, 4).concat(rawCfgRows.slice(4).filter(r => !challengeKeys.has(r[1])));
const newKeys = [
  ['challenge_seed_version', 1],
  ['challenge_tz_offset_sec', 28800],
  ['challenge_refresh_hour', 4],
  ['challenge_anchor_epoch_day', 20819],
  ['challenge_candidate_count', 24],
  ['challenge_backfill_days', 31],
  ['challenge_trophy_once', 1],
  // 榜单分：标准用时 = 基准秒 + 每对秒数 × 对数；时间奖励 = max(0, 标准用时 - 实际用时) × 每秒奖励，封顶 cap
  ['challenge_time_par_base_sec', 15],
  ['challenge_time_par_sec_per_pair', 3],
  ['challenge_time_bonus_per_sec', 12],
  ['challenge_time_bonus_cap', 6000],
];
let nextId = cfgRows.slice(4).reduce((m, r) => Math.max(m, Number(r[0]) || 0), 0) + 1;
for (const [key, value] of newKeys) {
  cfgRows.push([nextId++, key, value]);
}
writeSingleSheet('mahjong_config.xlsx', 'mahjong_config', cfgRows);

console.log('built:', shellRows.length - 4, 'shells,', variantRows.length - 4, 'variants,', cfgRows.length - 4, 'config keys');
