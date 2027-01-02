#!/usr/bin/env node
/**
 * 麻将关卡固定策略跑批与难度评估（GAP/MCP 客户端）。
 *
 * [INPUT]: 通过 MCP SDK 连接 Tools/game-mcp/dist/game-mcp.js；只读依赖 MahjongPack 暴露的
 *          mahjong.state / hint / level / levelLayout / metrics / trace 与 9 条 macro action；
 *          所有写操作仅走 game_invoke（真实 UI 注入），零 bypassUi、零 gm.*
 * [OUTPUT]: 每关的布局 / 决策轨迹 / 道具与死局指标 / 可解释难度评分，写 JSON 与 Markdown 报告
 * [POS]: AI 难度评估闭环的执行端。固定策略基线保证同一关卡跨轮次、跨版本可比；
 *        评分模型与原始指标分离，便于用积累样本回归校准。换游戏时重写策略与评分段即可
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 用法：
 *   node Tools/game-mcp/scripts/mahjong-difficulty-audit.mjs --levels 7-10
 *   node Tools/game-mcp/scripts/mahjong-difficulty-audit.mjs --from-current --runs 3
 *   node Tools/game-mcp/scripts/mahjong-difficulty-audit.mjs --levels 7 --strategy greedy --dry-run
 *
 * 注意：Unity 桥是单 WebSocket 连接；运行期间不要让其他 MCP 客户端同时占用桥，
 *       出现 BRIDGE_BUSY / BRIDGE_UNREACHABLE 时先释放桥连接，不要重试硬闯。
 */

import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Client } from '../node_modules/@modelcontextprotocol/sdk/dist/esm/client/index.js';
import { StdioClientTransport } from '../node_modules/@modelcontextprotocol/sdk/dist/esm/client/stdio.js';

const SCRIPT_DIR = path.dirname(fileURLToPath(import.meta.url));
const GAME_MCP_DIR = path.resolve(SCRIPT_DIR, '..');
const DEFAULT_PROJECT = path.resolve(GAME_MCP_DIR, '../..');
const STRATEGY_VERSION = 'baseline-v1';
const REPORT_VERSION = '1.0.0';

const REQUIRED_QUERIES = [
  'mahjong.state', 'mahjong.hint', 'mahjong.level',
  'mahjong.levelLayout', 'mahjong.metrics',
];
const REQUIRED_ACTIONS = [
  'mahjong.start', 'mahjong.pickTile', 'mahjong.useShuffle',
  'mahjong.undo', 'mahjong.winNext', 'mahjong.loseRescue',
  'mahjong.loseUndo', 'mahjong.loseRestart',
];

const DEFAULTS = {
  levels: '7',
  runs: 1,
  strategy: 'baseline',
  throttleMs: 560,
  maxSteps: 600,
  maxRescues: 20,
  retryLevel: 2,
  resume: null,
  compact: false,
  project: DEFAULT_PROJECT,
  gateway: path.join(GAME_MCP_DIR, 'dist', 'game-mcp.js'),
  out: null,
  outExplicit: false,
  summary: null,
  summaryExplicit: false,
  recompute: null,
  fromCurrent: false,
  dryRun: false,
  selfTest: false,
  traceLimit: 200,
};

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));
const round = (v, digits = 2) => {
  const p = 10 ** digits;
  return Math.round(v * p) / p;
};
const mean = (arr) => (arr.length ? arr.reduce((a, b) => a + b, 0) / arr.length : 0);
const stddev = (arr) => {
  if (arr.length < 2) return 0;
  const m = mean(arr);
  return Math.sqrt(mean(arr.map((x) => (x - m) ** 2)));
};

function usage() {
  return [
    '用法：node Tools/game-mcp/scripts/mahjong-difficulty-audit.mjs [选项]',
    '',
    '  --levels <spec>      关卡范围或列表：7 / 7-10 / 1,3,7,30（默认 7）',
    '  --runs <n>           每关重复轮数（当前仅支持 1：游戏通关后自动进入下一关，无法原地重开）',
    '  --strategy <name>    baseline（洗牌+提示+暂存）或 greedy（不主动洗牌）（默认 baseline）',
    '  --from-current      从当前牌局开始，不调用 mahjong.start / winNext 切关',
    '  --dry-run           只做认知与能力校验，不执行任何写操作',
    '  --self-test         离线验证策略与评分纯函数，不连接 Unity 桥',
    '  --throttle-ms <n>    game_invoke 节流毫秒数（默认 560，规避 120 动作/分钟限流）',
    '  --max-steps <n>      单轮最多决策步数（默认 600）',
    '  --max-rescues <n>    单轮最多失败救援次数（默认 20）',
    '  --retry-level <n>    同关失败后重开本关的次数（默认 2）',
    '  --resume <file>      读取既有报告，跳过已完成关卡并从断点续跑（写回同文件）',
    '  --compact            精简 samples 字段，适合 100 关全量跑批',
    '  --trace-limit <n>    每轮保留的 tilePicked 事件条数（默认 200，0 表示不采集）',
    '  --project <path>     Unity 工程根（默认脚本所在工程）',
    '  --gateway <path>     game-mcp.js 路径（默认 ../dist/game-mcp.js）',
    '  --recompute <file>   离线重算既有 JSON 报告的评分与摘要（不连桥、不改游戏状态）',
    '  --out <file>         JSON 报告路径（默认 Logs/game-agent/mahjong-difficulty-audit.json）',
    '  --summary <file>     Markdown 摘要路径（默认与 --out 同目录 .md）',
    '  -h, --help           显示本帮助',
  ].join('\n');
}

function parseArgs(argv) {
  const cfg = { ...DEFAULTS };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '-h' || a === '--help') {
      console.log(usage());
      process.exit(0);
    }
    if (a === '--from-current') { cfg.fromCurrent = true; continue; }
    if (a === '--dry-run') { cfg.dryRun = true; continue; }
    if (a === '--self-test') { cfg.selfTest = true; continue; }
    if (a === '--compact') { cfg.compact = true; continue; }
    const eq = a.indexOf('=');
    const key = eq >= 0 ? a.slice(0, eq) : a;
    const val = eq >= 0 ? a.slice(eq + 1) : argv[++i];
    if (val === undefined || val.startsWith('--')) {
      throw new Error(`选项 ${a} 缺少值`);
    }
    switch (key) {
      case '--levels': cfg.levels = val; break;
      case '--runs': cfg.runs = intOption(key, val, 1, 50); break;
      case '--strategy': cfg.strategy = val; break;
      case '--throttle-ms': cfg.throttleMs = intOption(key, val, 0, 10000); break;
      case '--max-steps': cfg.maxSteps = intOption(key, val, 1, 5000); break;
      case '--max-rescues': cfg.maxRescues = intOption(key, val, 0, 100); break;
      case '--retry-level': cfg.retryLevel = intOption(key, val, 0, 10); break;
      case '--resume': cfg.resume = path.resolve(val); break;
      case '--trace-limit': cfg.traceLimit = intOption(key, val, 0, 512); break;
      case '--project': cfg.project = path.resolve(val); break;
      case '--gateway': cfg.gateway = path.resolve(val); break;
      case '--recompute': cfg.recompute = path.resolve(val); break;
      case '--out': cfg.out = path.resolve(val); cfg.outExplicit = true; break;
      case '--summary': cfg.summary = path.resolve(val); cfg.summaryExplicit = true; break;
      default: throw new Error(`未知选项：${a}\n${usage()}`);
    }
  }
  if (!['baseline', 'greedy'].includes(cfg.strategy)) {
    throw new Error(`不支持的策略：${cfg.strategy}（可选 baseline / greedy）`);
  }
  if (cfg.runs > 1) {
    throw new Error('当前游戏通关后自动进入下一关、且无原地重开入口，--runs 仅支持 1；'
      + '需要同关多轮样本时请手动回到该关入口后分别执行脚本');
  }
  cfg.levelList = parseLevelSpec(cfg.levels);
  const outPath = cfg.out || path.join(cfg.project, 'Logs', 'game-agent', 'mahjong-difficulty-audit.json');
  cfg.out = outPath;
  cfg.summary = cfg.summary || outPath.replace(/\.json$/i, '.md');
  return cfg;
}

function intOption(name, val, min, max) {
  const n = Number(val);
  if (!Number.isInteger(n) || n < min || n > max) {
    throw new Error(`${name} 需要 ${min}–${max} 的整数，收到：${val}`);
  }
  return n;
}

function parseLevelSpec(spec) {
  const out = [];
  for (const part of String(spec).split(',')) {
    const token = part.trim();
    if (!token) continue;
    const range = token.match(/^(\d+)\s*-\s*(\d+)$/);
    if (range) {
      const lo = Number(range[1]);
      const hi = Number(range[2]);
      if (lo < 1 || hi < lo || hi > 200) throw new Error(`非法关卡范围：${token}`);
      for (let lv = lo; lv <= hi; lv++) out.push(lv);
    } else if (/^\d+$/.test(token)) {
      const lv = Number(token);
      if (lv < 1 || lv > 200) throw new Error(`非法关卡：${token}`);
      out.push(lv);
    } else {
      throw new Error(`无法解析关卡：${token}`);
    }
  }
  if (!out.length) throw new Error('未指定任何关卡');
  return [...new Set(out)];
}

/** GAP/MCP 客户端：统一解析 structuredContent，识别桥状态错误。 */
async function createGap(cfg) {
  const transport = new StdioClientTransport({
    command: 'node',
    args: [cfg.gateway, '--project', cfg.project],
  });
  const client = new Client({ name: 'mahjong-difficulty-audit', version: REPORT_VERSION });
  await client.connect(transport);
  let lastInvokeAt = 0;

  async function call(name, args = {}) {
    const r = await client.callTool({ name, arguments: args });
    const text = (r.content || []).map((c) => c.text || '').join('\n');
    const structured = r.structuredContent || null;
    const ok = !r.isError && !(structured && structured.ok === false)
      && !text.startsWith('✗') && !/^(POLICY_DENIED|BRIDGE_|GAME_PAUSED)/.test(text);
    return { ok, text, structured };
  }

  async function mustRead(name, args = {}) {
    const r = await call(name, args);
    if (!r.ok) {
      throw new Error(`${name} 失败：${extractError(r)}`);
    }
    return r;
  }

  async function query(id, params) {
    const r = await mustRead('game_query', { id, ...(params ? { params } : {}) });
    return r.structured?.data;
  }

  async function invoke(id, params = {}) {
    const wait = cfg.throttleMs - (Date.now() - lastInvokeAt);
    if (wait > 0) await sleep(wait);
    lastInvokeAt = Date.now();
    return call('game_invoke', { id, params });
  }

  async function observe() {
    return mustRead('game_observe', { view: 'screen' });
  }

  async function events(since = 0, type, limit = 512) {
    const r = await mustRead('game_events', { since, ...(type ? { type } : {}), limit });
    return r.structured;
  }

  /** 按守则处理 NODE_STALE / 同一失败最多重试 1 次；桥级错误立即抛出。 */
  async function safeInvoke(id, params = {}, ctx = {}) {
    const r = await invoke(id, params);
    if (r.ok) return { ok: true, receipt: r.structured, text: r.text };
    const code = r.structured?.code || (r.text.match(/([A-Z][A-Z0-9_]{3,})/) || [])[1] || 'UNKNOWN';
    if (['BRIDGE_UNREACHABLE', 'BRIDGE_BUSY', 'GAME_PAUSED', 'POLICY_DENIED'].includes(code)) {
      throw new Error(`桥/网关状态中断（${code}）：${r.text.slice(0, 240)}`);
    }
    let retried = false;
    if (['NODE_STALE', 'NODE_NOT_FOUND'].includes(code) && ctx.retryOnStale !== false) {
      await observe();
      const again = await invoke(id, params);
      if (again.ok) return { ok: true, receipt: again.structured, text: again.text };
      retried = true;
      return { ok: false, code: again.structured?.code || 'UNKNOWN', text: again.text, retried };
    }
    return { ok: false, code, text: r.text, retried };
  }

  async function close() {
    await client.close();
  }

  /** 认知四步：game_help → game_intro → game_manifest → game_observe。 */
  async function orient() {
    await mustRead('game_help');
    await mustRead('game_intro', { detail: true });
    const manifest = (await mustRead('game_manifest', { section: 'all', detail: true })).structured;
    await observe();
    const qIds = new Set((manifest?.queries || []).map((x) => x.id));
    const aIds = new Set((manifest?.actions || []).map((x) => x.id));
    const missing = [
      ...REQUIRED_QUERIES.filter((id) => !qIds.has(id)),
      ...REQUIRED_ACTIONS.filter((id) => !aIds.has(id)),
    ];
    if (missing.length) {
      throw new Error(`MahjongPack 能力缺失：${missing.join(', ')}；请确认已启动 Play 并加载 MahjongPack`);
    }
    return manifest;
  }

  return { call, mustRead, query, invoke, safeInvoke, observe, events, close, orient };
}

function extractError(r) {
  if (r.structured?.code) return `${r.structured.code}: ${r.structured.hint || r.text.slice(0, 200)}`;
  return String(r.text || '').slice(0, 240);
}

/** 牌面配对判定，与 MahjongGame:CanMatch 口径一致（只读视图，不泄露暗牌）。 */
function canMatch(a, b) {
  if (!a || !b || a.id === b.id) return false;
  if (a.wild || b.wild) return true;
  if (a.categoryWild || b.categoryWild) return !!a.category && a.category === b.category;
  if (a.star || b.star) return a.star === true && b.star === true;
  return a.category === b.category && a.spriteId === b.spriteId;
}

/**
 * 固定、确定性策略。返回单步动作，所有决策只依赖只读 query 的结果。
 * baseline：直接消对 → 只读提示清槽 → 主动洗牌 → 危险撤销/救援 → 同类别暂存
 * greedy：跳过主动洗牌（用于测量自然死局率，作为 baseline 的对照）
 */
function decide(state, hint, strategy) {
  const tray = state.tray || [];
  const free = state.freeTiles || [];
  const trayCount = state.trayCount ?? tray.length;
  const capacity = state.trayCapacity ?? 4;
  const last = trayCount > 0 ? tray[trayCount - 1] : null;

  if (last) {
    const match = free.find((t) => canMatch(t, last));
    if (match) return { kind: 'pick', tileId: match.id, reason: 'match-tray-tail' };
  }
  if (hint?.trayIndex != null && hint.tiles?.length) {
    return { kind: 'pick', tileId: hint.tiles[0].id, reason: 'hint-clear-tray' };
  }
  if (hint?.tiles?.length >= 2) {
    return { kind: 'pick', tileId: hint.tiles[0].id, reason: 'hint-pair' };
  }
  if (strategy === 'baseline' && state.possibleMatches === 0
      && state.shuffles > 0 && trayCount <= 2) {
    return { kind: 'shuffle', reason: 'zero-matches-shuffle' };
  }
  if (trayCount >= capacity - 1) {
    return { kind: 'undo-or-rescue', reason: 'tray-danger' };
  }
  const cand = [...free].sort((a, b) => {
    const sa = (last && a.category === last.category ? 100 : 0) + (a.layer || 0) * 10 + (a.row || 0);
    const sb = (last && b.category === last.category ? 100 : 0) + (b.layer || 0) * 10 + (b.row || 0);
    return sb - sa;
  })[0];
  if (cand) return { kind: 'pick', tileId: cand.id, reason: 'buffer-tile' };
  return { kind: 'shuffle', reason: 'no-candidate' };
}

/** 三层可解释启发式难度评分（0–100），相对固定策略而非绝对难度。 */
function scoreRun(run) {
  const layout = run.layout || {};
  const samples = run.samples || [];
  const tileCount = layout.tileCount || run.start?.tilesLeft || 0;
  const pairs = Math.max(1, layout.pairs || Math.floor(tileCount / 2));
  const capacity = run.start?.trayCapacity || 4;
  const pmValues = samples.map((s) => s.possibleMatches).filter((v) => typeof v === 'number');
  const avgPm = mean(pmValues);
  const pmDensity = avgPm / pairs;
  const zeroSamples = samples.filter((s) => s.possibleMatches === 0).length;
  const zeroRatio = zeroSamples / Math.max(1, pmValues.length);
  // 逐关计数优先取脚本采样；metrics 来自事件环，跨关累计时仅作交叉核对
  const trayPeak = Math.max(run.trayPeak || 0, run.bufferPeak || 0);

  // 静态结构（0–30）：牌数、层数、堆叠密度
  const sTile = clamp((tileCount - 50) / 94, 0, 1) * 12;
  const sLayer = clamp(((layout.maxLayer || 2) - 2) / 2, 0, 1) * 8;
  const sStack = clamp(((layout.stackedCells || 0) / Math.max(1, tileCount)) / 0.25, 0, 1) * 10;
  const staticScore = round(sTile + sLayer + sStack, 1);

  // 实时决策压力（0–40）：可消对密度、零可消对占比、牌槽峰值、暂存比例
  const dPm = clamp(1 - pmDensity / 0.16, 0, 1) * 14;
  const dZero = clamp(zeroRatio / 0.35, 0, 1) * 10;
  const dTray = clamp(trayPeak / capacity, 0, 1) * 8;
  const dBuffer = clamp((run.bufferMoves || 0) / pairs / 0.10, 0, 1) * 8;
  const decisionScore = round(dPm + dZero + dTray + dBuffer, 1);

  // 资源与失败（0–30）：洗牌、救援、撤销、未通关；用脚本逐关计数，避免 metrics 跨关累计
  const runShuffles = run.shuffles || 0;
  const runRescues = run.rescues || 0;
  const runUndos = run.undos || 0;
  const rShuffle = clamp((runShuffles + runRescues * 2) / 3, 0, 1) * 18;
  const rUndo = clamp(runUndos / 3, 0, 1) * 6;
  const rFail = run.won ? 0 : 6;
  const resourceScore = round(rShuffle + rUndo + rFail, 1);

  const total = round(clamp(staticScore + decisionScore + resourceScore, 0, 100), 1);
  let grade = 'D';
  let label = '极简';
  if (total >= 72) { grade = 'S'; label = '极难'; }
  else if (total >= 55) { grade = 'A'; label = '困难'; }
  else if (total >= 38) { grade = 'B'; label = '中等'; }
  else if (total >= 22) { grade = 'C'; label = '简单'; }

  return {
    total, grade, label,
    breakdown: { staticScore, decisionScore, resourceScore },
    derived: {
      avgPossibleMatches: round(avgPm, 2),
      pmDensity: round(pmDensity, 4),
      zeroMatchRatio: round(zeroRatio, 3),
      trayPeak,
      sampleCount: pmValues.length,
    },
  };
}

function aggregateRuns(runs) {
  if (!runs.length) return null;
  const scores = runs.map((r) => r.difficulty.total);
  const wins = runs.filter((r) => r.won).length;
  const pick = (fn) => round(mean(runs.map(fn)), 2);
  return {
    runCount: runs.length,
    passRate: round(wins / runs.length, 3),
    avgDifficulty: round(mean(scores), 1),
    difficultyStdDev: round(stddev(scores), 2),
    avgScore: pick((r) => r.end?.score || 0),
    avgStars: pick((r) => r.end?.stars || 0),
    avgClicks: pick((r) => r.clicks),
    avgPairs: pick((r) => r.pairs),
    avgBufferMoves: pick((r) => r.bufferMoves),
    avgShuffles: pick((r) => r.shuffles),
    avgRescues: pick((r) => r.rescues),
    avgUndos: pick((r) => r.undos),
    avgZeroMatchSamples: pick((r) => (r.samples || []).filter((s) => s.possibleMatches === 0).length),
    avgTrayPeak: pick((r) => r.difficulty?.derived?.trayPeak || 0),
    avgElapsedMs: pick((r) => r.wallElapsedMs),
    grade: runs[runs.length - 1].difficulty.grade,
    label: runs[runs.length - 1].difficulty.label,
  };
}

function renderMarkdown(report) {
  const lines = [
    '# 麻将关卡固定策略难度评估报告',
    '',
    `- 生成时间：${report.meta.generatedAt}`,
    `- 策略：\`${report.meta.strategy}\`（${STRATEGY_VERSION}） | 每关轮数：${report.meta.runs}`,
    `- 评分模型：静态 30 + 决策压力 40 + 资源/失败 30 = 100（相对固定策略的观测难度）`,
    `- 报告版本：${REPORT_VERSION} | 网关：GAP v1 / MahjongPack`,
    '',
    '## 总览',
    '',
    '| 关卡 | 牌数 | 最大层 | 堆叠格 | 通关率 | 均分难度 | 等级 | 平均点击 | 平均洗牌 | 平均救援 | 决策前零可消对 | 牌槽峰值 |',
    '|---:|---:|---:|---:|---:|---:|:---:|---:|---:|---:|---:|---:|',
  ];
  for (const lv of report.levels) {
    const a = lv.aggregate;
    const l = lv.layout || {};
    lines.push(
      `| ${lv.level} | ${l.tileCount ?? '-'} | ${l.maxLayer ?? '-'} | ${l.stackedCells ?? '-'} ` +
      `| ${(a.passRate * 100).toFixed(0)}% | ${a.avgDifficulty} | ${a.grade} ${a.label} ` +
      `| ${a.avgClicks} | ${a.avgShuffles} | ${a.avgRescues} | ${a.avgZeroMatchSamples} | ${a.avgTrayPeak} |`,
    );
  }
  lines.push('', '## 逐轮明细', '', '| 关卡 | 轮次 | 结果 | 星级 | 得分 | 点击/对 | 暂存 | 洗牌 | 救援 | 撤销 | 决策前零可消对 | 牌槽峰值 | 难度 | 备注 |',
    '|---:|---:|:---:|---:|---:|:---:|---:|---:|---:|---:|---:|---:|---:|---|');
  for (const lv of report.levels) {
    for (const r of lv.runs) {
      const m = r.metrics || {};
      const d = r.difficulty;
      lines.push(
        `| ${lv.level} | ${r.runIndex} | ${r.won ? '通关' : '失败'} | ${r.end?.stars ?? '-'} ` +
        `| ${r.end?.score ?? '-'} | ${r.clicks}/${r.pairs} | ${r.bufferMoves} | ${r.shuffles} ` +
        `| ${r.rescues} | ${r.undos} | ${(r.samples || []).filter((s) => s.possibleMatches === 0).length} | ${d.derived.trayPeak} ` +
        `| ${d.total} (${d.grade}) | ${[
          ...(r.errors || []),
          ...(r.metricsCrossLevel ? ['metrics 跨关累计（评分采用脚本逐关计数）'] : []),
        ].join('; ')} |`,
      );
    }
  }
  lines.push('', '## 评分口径', '',
    '- 静态结构分（30）：牌数 12 + 最大层 8 + 堆叠格密度 10。',
    '- 决策压力分（40）：可消对密度 14 + 零可消对占比 10 + 牌槽峰值 8 + 暂存比例 8。',
    '- 资源/失败分（30）：洗牌与救援 18 + 撤销 6 + 未通关 6。',
    '- S ≥ 72 极难 / A ≥ 55 困难 / B ≥ 38 中等 / C ≥ 22 简单 / D < 22 极简。',
    '- `mahjong.metrics` 来自最后一次 `levelStarted` 起的只读事件环；`evicted > 0` 时该轮指标可能被截断，见 JSON 明细。',
    '',
  );
  return lines.join('\n');
}

/** 逐关增量落盘，长跑批中途异常也能保留已完成关卡的数据。 */
function saveReport(report, cfg) {
  fs.mkdirSync(path.dirname(cfg.out), { recursive: true });
  fs.writeFileSync(cfg.out, JSON.stringify(report, null, 2));
  fs.writeFileSync(cfg.summary, renderMarkdown(report));
}

async function runOne(gap, cfg, level, runIndex) {
  const t0 = Date.now();
  const errors = [];
  const samples = [];
  const reasonCounts = {};
  let clicks = 0;
  let pairs = 0;
  let bufferMoves = 0;
  let bufferPeak = 0;
  let undos = 0;
  let shuffles = 0;
  let rescues = 0;
  let trayPeak = 0;

  const start = await gap.query('mahjong.state');
  const levelInfo = await gap.query('mahjong.level');
  const layout = await gap.query('mahjong.levelLayout');
  const evictedBefore = (await gap.query('mahjong.metrics'))?.evicted || 0;
  if (!start?.available) throw new Error('当前不在牌局中，无法采样');
  if (!cfg.fromCurrent && start.level !== level) {
    throw new Error(`关卡错位：期望 ${level}，实际 ${start.level}；请从对应入口关开始或核对 --levels`);
  }

  for (let step = 0; step < cfg.maxSteps; step++) {
    const s = await gap.query('mahjong.state');
    if (s.won) break;
    if (s.paused && s.loseReason) {
      if (rescues >= cfg.maxRescues) {
        errors.push(`救援预算耗尽 (${cfg.maxRescues})，loseReason=${s.loseReason}`);
        break;
      }
      if (s.window !== 'MahjongLose') {
        errors.push(`游戏暂停但失败弹窗未打开（loseReason=${s.loseReason}），无法自动恢复`);
        break;
      }
      // 洗牌按钮在洗牌次数为 0 时隐藏（MahjongLoseView.RefreshWindow），退回「关闭并撤销一步」
      const action = s.shuffles > 0 ? 'mahjong.loseRescue' : 'mahjong.loseUndo';
      const r = await gap.safeInvoke(action, {}, { retryOnStale: false });
      rescues++;
      if (!r.ok) {
        errors.push(`${action} ${r.code}: ${String(r.text || '').slice(0, 120)}`);
        break;
      }
      continue;
    }
    trayPeak = Math.max(trayPeak, s.trayCount || 0);
    bufferPeak = Math.max(bufferPeak, s.trayCount || 0);
    samples.push(cfg.compact
      ? { step, tilesLeft: s.tilesLeft, possibleMatches: s.possibleMatches, tray: s.trayCount }
      : {
        step,
        tilesLeft: s.tilesLeft,
        free: (s.freeTiles || []).length,
        possibleMatches: s.possibleMatches,
        tray: s.trayCount,
        score: s.score,
        combo: s.comboLevel,
      });

    const hint = await gap.query('mahjong.hint');
    const d = decide(s, hint, cfg.strategy);
    reasonCounts[d.reason] = (reasonCounts[d.reason] || 0) + 1;

    if (d.kind === 'pick') {
      const r = await gap.safeInvoke('mahjong.pickTile', { tileId: d.tileId });
      clicks++;
      if (d.reason === 'buffer-tile') bufferMoves++;
      if (!r.ok) { errors.push(`pick ${d.tileId} ${r.code}: ${String(r.text || '').slice(0, 120)}`); break; }
      if (d.reason === 'match-tray-tail' || d.reason === 'hint-clear-tray') pairs++;
      continue;
    }
    if (d.kind === 'shuffle') {
      if (s.shuffles <= 0) {
        errors.push('无可选配对且洗牌次数已用尽');
        break;
      }
      const r = await gap.safeInvoke('mahjong.useShuffle');
      shuffles++;
      if (!r.ok) { errors.push(`useShuffle ${r.code}`); break; }
      continue;
    }
    if (d.kind === 'undo-or-rescue') {
      let recovered = false;
      if (s.undoSteps > 0) {
        const r = await gap.safeInvoke('mahjong.undo');
        undos++;
        if (r.ok) { recovered = true; } else { errors.push(`undo ${r.code}`); }
      }
      if (!recovered && s.shuffles > 0) {
        const r = await gap.safeInvoke('mahjong.useShuffle');
        shuffles++;
        if (r.ok) { recovered = true; } else { errors.push(`useShuffle ${r.code}`); }
      }
      if (!recovered) {
        errors.push('牌槽危险且无撤销/洗牌可用');
        break;
      }
    }
  }
  if (samples.length === 0) errors.push('未采集到任何决策样本');

  const end = await gap.query('mahjong.state');
  const metrics = await gap.query('mahjong.metrics');
  let trace = [];
  const evictedDelta = Math.max(0, (metrics?.evicted || 0) - evictedBefore);
  if (cfg.traceLimit > 0) {
    const ev = await gap.events(0, 'gameplay.mahjong.tilePicked', cfg.traceLimit);
    trace = (ev?.events || []).map((e) => e.data || {});
  }
  // 事件环 512 条滚动淘汰属正常；仅当本关窗口已顶满环容量时才视为指标可能不完整
  if ((metrics?.eventWindow || 0) >= 512 && evictedDelta > 0
      && !errors.some((e) => e.includes('事件环'))) {
    errors.push(`事件环已满（淘汰 ${evictedDelta} 条），metrics 可能不完整`);
  }

  const run = {
    level, runIndex,
    layout, start, end, levelInfo, metrics,
    samples, trace, reasonCounts, errors,
    clicks, pairs, bufferMoves, bufferPeak, undos, shuffles, rescues, trayPeak,
    won: end?.won === true,
    wallElapsedMs: Date.now() - t0,
    metricsCrossLevel: metrics?.picks != null && metrics.picks !== clicks,
  };
  run.difficulty = scoreRun(run);
  return run;
}

/** 离线自检：验证关卡解析、配对规则、固定策略与评分单调性（不连接桥、不改游戏状态）。 */
function runSelfTest() {
  assert.deepEqual(parseLevelSpec('7-9,1,3,7'), [7, 8, 9, 1, 3]);
  assert.throws(() => parseLevelSpec('0'), /非法关卡/);
  assert.throws(() => parseLevelSpec('9-3'), /非法关卡范围/);

  assert.equal(canMatch({ id: 1, category: 'bamboo', spriteId: 3 }, { id: 2, category: 'bamboo', spriteId: 3 }), true);
  assert.equal(canMatch({ id: 1, category: 'bamboo', spriteId: 3 }, { id: 2, category: 'bamboo', spriteId: 4 }), false);
  assert.equal(canMatch({ id: 1, star: true, spriteId: 3 }, { id: 2, star: false, spriteId: 3 }), false);
  assert.equal(canMatch({ id: 1, wild: true }, { id: 2, category: 'dots', spriteId: 9 }), true);
  assert.equal(canMatch({ id: 1, categoryWild: true, category: 'dots' }, { id: 2, category: 'bamboo', spriteId: 3 }), false);

  const stateBase = {
    tray: [{ id: 10, category: 'bamboo', spriteId: 5 }],
    trayCount: 1, trayCapacity: 4, shuffles: 3, undoSteps: 1, possibleMatches: 2,
    freeTiles: [
      { id: 11, category: 'bamboo', spriteId: 5, layer: 0, row: 1 },
      { id: 12, category: 'dots', spriteId: 8, layer: 2, row: 4 },
    ],
  };
  assert.equal(decide(stateBase, {}, 'baseline').reason, 'match-tray-tail');
  const unmatchedTray = { ...stateBase, tray: [{ id: 10, category: 'bamboo', spriteId: 6 }] };
  assert.equal(decide(unmatchedTray, { trayIndex: 1, tiles: [{ id: 12 }] }, 'baseline').reason, 'hint-clear-tray');
  const zeroState = {
    ...stateBase, tray: [], trayCount: 0, possibleMatches: 0,
    freeTiles: [{ id: 12, category: 'dots', spriteId: 8, layer: 2, row: 4 }],
  };
  assert.equal(decide(zeroState, {}, 'baseline').kind, 'shuffle');
  assert.equal(decide(zeroState, {}, 'greedy').kind, 'pick');
  assert.equal(decide({ ...stateBase, trayCount: 3, tray: [1, 2, 3].map((id) => ({ id, category: 'x', spriteId: id })) }, {}, 'baseline').kind, 'undo-or-rescue');

  const easy = {
    layout: { tileCount: 76, pairs: 38, maxLayer: 2, stackedCells: 8 },
    start: { trayCapacity: 4, tilesLeft: 76 }, metrics: { zeroMatchSamples: 0, shuffles: 0, rescues: 0, undos: 0, trayPeak: 0 },
    samples: Array.from({ length: 38 }, (_, i) => ({ possibleMatches: 7 - (i % 3) })),
    clicks: 76, pairs: 38, bufferMoves: 0, trayPeak: 0, won: true, end: { score: 21960, stars: 3 }, wallElapsedMs: 30000,
  };
  const hard = {
    layout: { tileCount: 144, pairs: 72, maxLayer: 4, stackedCells: 32 },
    start: { trayCapacity: 4, tilesLeft: 144 }, metrics: { zeroMatchSamples: 12, shuffles: 3, rescues: 2, undos: 1, trayPeak: 3 },
    samples: Array.from({ length: 72 }, (_, i) => ({ possibleMatches: i % 9 === 0 ? 0 : 1 })),
    clicks: 160, pairs: 70, bufferMoves: 12, trayPeak: 3, shuffles: 3, rescues: 2, undos: 1,
    won: false, end: { score: 12000, stars: 0 }, wallElapsedMs: 120000,
  };
  easy.difficulty = scoreRun(easy);
  hard.difficulty = scoreRun(hard);
  assert.ok(hard.difficulty.total > easy.difficulty.total, '高难样例评分应高于简单样例');
  assert.ok(Math.abs(
    hard.difficulty.total - Object.values(hard.difficulty.breakdown).reduce((a, b) => a + b, 0),
  ) <= 0.2, '三层分项之和应等于总分');
  assert.equal(aggregateRuns([easy, hard]).runCount, 2);
  const md = renderMarkdown({ meta: { generatedAt: 'now', strategy: 'baseline', runs: 1 }, levels: [
    { level: 7, layout: hard.layout, runs: [hard], aggregate: aggregateRuns([hard]) },
  ] });
  assert.ok(md.includes('| 7 | 144 | 4 | 32 |'));

  console.log('self-test ok：parseLevelSpec / canMatch / decide / scoreRun / aggregateRuns / renderMarkdown');
}

async function main() {
  const cfg = parseArgs(process.argv.slice(2));
  if (cfg.selfTest) {
    runSelfTest();
    return;
  }
  if (cfg.recompute) {
    const report = JSON.parse(fs.readFileSync(cfg.recompute, 'utf8'));
    for (const lv of report.levels) {
      for (const r of lv.runs) {
        r.metricsCrossLevel = r.metrics?.picks != null && r.metrics.picks !== r.clicks;
        r.difficulty = scoreRun(r);
      }
      lv.aggregate = aggregateRuns(lv.runs);
    }
    report.meta.recomputedAt = new Date().toISOString();
    report.meta.reportVersion = REPORT_VERSION;
    report.meta.scoreDataPolicy = '逐关评分采用脚本采样与 invoke 计数，metrics 仅作事件环交叉核对';
    const out = cfg.out;
    saveReport(report, { ...cfg, out });
    console.log(`离线重算完成：${out}（${report.levels.length} 关）`);
    return;
  }
  const gap = await createGap(cfg);
  try {
    await gap.orient();
    console.log('认知完成：MahjongPack 能力校验通过');
    if (cfg.dryRun) {
      const s = await gap.query('mahjong.state');
      const l = await gap.query('mahjong.level');
      console.log(`dry-run：当前 level=${s?.level} window=${s?.window} startLevel=${l?.startLevel} ` +
        `tilesLeft=${s?.tilesLeft}；未执行任何写操作`);
      return;
    }

    let report = {
      meta: {
        reportVersion: REPORT_VERSION,
        strategyVersion: STRATEGY_VERSION,
        strategy: cfg.strategy,
        runs: cfg.runs,
        levelsRequested: cfg.levelList,
        fromCurrent: cfg.fromCurrent,
        throttleMs: cfg.throttleMs,
        maxSteps: cfg.maxSteps,
        maxRescues: cfg.maxRescues,
        retryLevel: cfg.retryLevel,
        generatedAt: new Date().toISOString(),
        project: cfg.project,
      },
      levels: [],
    };
    if (cfg.resume) {
      report = JSON.parse(fs.readFileSync(cfg.resume, 'utf8'));
      const done = new Set(report.levels.filter((lv) => lv.runs?.some((r) => r.won)).map((lv) => lv.level));
      cfg.levelList = cfg.levelList.filter((lv) => !done.has(lv));
      if (!cfg.levelList.length) {
        console.log('所有请求关卡均已完成，无需续跑');
        return;
      }
      report.levels = report.levels.filter((lv) => !cfg.levelList.includes(lv.level));
      if (!cfg.outExplicit) cfg.out = cfg.resume;
      if (!cfg.summaryExplicit) cfg.summary = cfg.out.replace(/\.json$/i, '.md');
      console.log(`续跑：已完成 ${done.size} 关，待跑 ${cfg.levelList.length} 关（${cfg.levelList[0]}–${cfg.levelList[cfg.levelList.length - 1]}）`);
    }

    let nextExpectedLevel = cfg.fromCurrent ? null : cfg.levelList[0];
    if (!cfg.fromCurrent) {
      const s = await gap.query('mahjong.state');
      const l = await gap.query('mahjong.level');
      if (l?.startLevel !== cfg.levelList[0]) {
        throw new Error(`入口关卡为 ${l?.startLevel}，与 --levels 首关 ${cfg.levelList[0]} 不一致；` +
          '请先在 Unity 主界面选到目标关卡，或使用 --from-current 跑当前牌局');
      }
      if (s?.window === 'MahjongMain') {
        const r = await gap.safeInvoke('mahjong.start');
        if (!r.ok) throw new Error(`mahjong.start 失败：${r.code} ${r.text.slice(0, 160)}`);
      } else if (s?.window === 'MahjongWin') {
        const r = await gap.safeInvoke('mahjong.winNext');
        if (!r.ok) throw new Error(`mahjong.winNext 失败：${r.code} ${r.text.slice(0, 160)}`);
      } else if (s?.window !== 'MahjongPlay') {
        throw new Error(`当前窗口为 ${s?.window}，无法安全进入第 ${cfg.levelList[0]} 关`);
      }
      const entered = await gap.query('mahjong.state');
      if (entered?.level !== cfg.levelList[0]) {
        throw new Error(`进关后关卡错位：期望 ${cfg.levelList[0]}，实际 ${entered?.level}`);
      }
    }

    for (let li = 0; li < cfg.levelList.length; li++) {
      const level = cfg.levelList[li];
      const runs = [];
      let won = false;
      for (let attempt = 0; attempt <= cfg.retryLevel; attempt++) {
        const run = await runOne(gap, cfg, level, attempt + 1);
        runs.push(run);
        console.log(
          `L${level} #${attempt + 1} ${run.won ? 'WIN' : 'FAIL'} ` +
          `difficulty=${run.difficulty.total}(${run.difficulty.grade}) ` +
          `clicks=${run.clicks} pairs=${run.pairs} buffer=${run.bufferMoves} ` +
          `shuffle=${run.shuffles} rescue=${run.rescues} ` +
          `zeroPM=${(run.samples || []).filter((s) => s.possibleMatches === 0).length} ` +
          `trayPeak=${run.difficulty.derived.trayPeak} ` +
          `time=${(run.wallElapsedMs / 1000).toFixed(1)}s` +
          (run.errors.length ? ` errors=${run.errors.join('; ')}` : ''),
        );
        if (run.won) { won = true; break; }
        if (attempt >= cfg.retryLevel) break;
        const cur = await gap.query('mahjong.state');
        if (cur?.window === 'MahjongLose') {
          const r = await gap.safeInvoke('mahjong.loseRestart', {}, { retryOnStale: false });
          if (!r.ok) throw new Error(`mahjong.loseRestart 失败：${r.code} ${String(r.text || '').slice(0, 120)}`);
        } else if (cur?.window === 'MahjongPlay') {
          const back = await gap.safeInvoke('mahjong.backToMap');
          if (!back.ok) throw new Error(`mahjong.backToMap 失败：${back.code}`);
          const again = await gap.safeInvoke('mahjong.start');
          if (!again.ok) throw new Error(`mahjong.start 失败：${again.code}`);
        } else {
          break;
        }
        console.log(`  L${level} 重开本关（第 ${attempt + 2} 次）`);
      }
      report.levels.push({ level, layout: runs[0]?.layout || null, runs, aggregate: aggregateRuns(runs) });
      saveReport(report, cfg);
      const a = report.levels[report.levels.length - 1].aggregate;
      console.log(`AGG L${level} passRate=${a.passRate} difficulty=${a.avgDifficulty}(${a.grade} ${a.label})`);
      if (!won) {
        throw new Error(`第 ${level} 关连续 ${runs.length} 次未通关，已保存数据，无法继续推进`);
      }
      if (li < cfg.levelList.length - 1) {
        if (cfg.fromCurrent) {
          throw new Error('--from-current 下无法自动切关；请手动重置牌局');
        }
        const r = await gap.safeInvoke('mahjong.winNext');
        if (!r.ok) throw new Error(`mahjong.winNext 失败：${r.code} ${r.text.slice(0, 160)}`);
        nextExpectedLevel = level + 1;
      }
      if (nextExpectedLevel !== null && li < cfg.levelList.length - 1
          && cfg.levelList[li + 1] !== nextExpectedLevel) {
        throw new Error(`后续关卡不连续：期望 ${nextExpectedLevel}，请求 ${cfg.levelList[li + 1]}`);
      }
    }

    console.log(`报告已写出：${cfg.out}`);
    console.log(`摘要已写出：${cfg.summary}`);
  } finally {
    await gap.close();
  }
}

main().catch((err) => {
  console.error(`[mahjong-difficulty-audit] ${err.message}`);
  if (process.env.AUDIT_DEBUG) console.error(err.stack);
  process.exitCode = 1;
});
