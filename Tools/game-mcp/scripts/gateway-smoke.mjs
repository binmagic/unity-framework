#!/usr/bin/env node
/**
 * game-mcp 网关的 M7 冒烟客户端：用 MCP 客户端（stdio）驱动网关，打**真实桥**。
 *
 * [INPUT]: 依赖 @modelcontextprotocol/sdk（客户端）、Tools/game-mcp/dist/game-mcp.js、
 *          桥写出的 Temp/game-agent/session.json，以及 M7GatewayHarness 的文件通道
 *          （ready / 控制请求-应答 / lua 请求-应答 / node 结果）
 * [OUTPUT]: 跑完 M7 的 39 项检查，结果写 Logs/game-agent/m7-gateway-node.json
 * [POS]: M7 整体验收的外部一半（计划 T7 验收）。与 M1–M6 的冒烟不同：
 *        这里不直连桥，而是拉起网关进程走 stdio MCP——验的是 Agent 真正看到的那一层
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 用法：
 *   node Tools/game-mcp/scripts/gateway-smoke.mjs        # 等 harness 写出 ready 标记后跑
 *   GAME_AGENT_PROJECT=/path/to/project node ...         # 指定工程根（默认 cwd）
 *
 * 顺序有讲究：
 *   1. 桥是**单连接**的：G1（功能）跑完关掉，才起 G2（策略），两个都关掉才跑 doctor。
 *   2. 夹具必须**后开**：先在 DemoMain 独占栈顶时跑 observe / query / click / invoke，
 *      再通过控制通道请求「打开 DemoAgentFixture + 缩放到屏幕内」跑 input / set / drag。
 *   3. eventsCursor 依赖「先取一次 since=0 记住 lastSeq，再产生新事件」——顺序不能挪。
 */

import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const gatewayRoot = path.dirname(here);
const distEntry = path.join(gatewayRoot, 'dist', 'game-mcp.js');
const projectRoot = process.env.GAME_AGENT_PROJECT || process.cwd();
const logsDir = path.join(projectRoot, 'Logs', 'game-agent');

const readyPath = path.join(logsDir, 'm7-gateway-ready.json');
const outPath = path.join(logsDir, 'm7-gateway-node.json');
const controlRequestPath = path.join(logsDir, 'm7-gateway-control.json');
const controlAckPath = path.join(logsDir, 'm7-gateway-control.ack.json');
const luaRequestPath = path.join(logsDir, 'm7-gateway-lua.json');
const luaAckPath = path.join(logsDir, 'm7-gateway-lua.ack.json');

const WINDOW = 'DemoMain';
const QUICK_WINDOW = 'DemoQuick';
const FIXTURE_WINDOW = 'DemoAgentFixture';
const READY_TIMEOUT_MS = 420000;

const EXPECTED_TOOLS = [
  'game_help',
  'game_manifest',
  'game_describe',
  'game_observe',
  'game_query',
  'game_events',
  'game_screenshot',
  'game_wait',
  'game_click',
  'game_input',
  'game_set',
  'game_drag',
  'game_invoke',
  'game_intro',
];

const READ_ONLY_TOOLS = new Set([
  'game_help',
  'game_manifest',
  'game_describe',
  'game_intro',
  'game_observe',
  'game_query',
  'game_events',
  'game_screenshot',
  'game_wait',
]);

const AUDIT_FIELDS = [
  'ts',
  'session',
  'tool',
  'actionId',
  'target',
  'params',
  'risk',
  'ok',
  'code',
  'seqBefore',
  'seqAfter',
  'elapsedMs',
  'gm',
  'bypassUi',
  'dryRun',
  'confirmed',
];

const result = {
  helloInstructions: false,
  toolSurface14: false,
  helpRules: false,
  helpManifest: false,

  manifestAll: false,
  manifestDetail: false,
  describeAction: false,
  describeUnknown: false,
  intro: false,

  observeScreenText: false,
  observeStructured: false,
  observeAlias: false,
  observeNode: false,
  observeTree: false,
  observeDiff: false,
  observeFilter: false,

  queryCore: false,
  queryPack: false,
  queryUnknown: false,
  events: false,
  eventsCursor: false,
  waitStable: false,
  screenshotAvailable: false,

  clickNode: false,
  clickAlias: false,
  clickUnknown: false,
  clickDryRun: false,
  clickExpectSeqAhead: false,

  inputFixture: false,
  setFixture: false,
  dragFixture: false,

  invokeMacro: false,
  invokeHandler: false,
  invokeDryRun: false,
  invokeUnknown: false,

  policyDenyNode: false,
  policyConfirm: false,
  auditWritten: false,
  doctor: false,

  error: '',
  knownIssues: [],
};

const notes = [];

/** 阶段 A 里发现的节点 id（阶段 C 的策略文件要用）。 */
let quickNodeId = null;
let fixtureToggleId = null;
let auditBaselineLines = 0;

// ------------------------------------------------------------------
// 基础工具
// ------------------------------------------------------------------

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

async function waitForFile(filePath, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (fs.existsSync(filePath)) {
      return true;
    }
    await sleep(200);
  }
  return false;
}

function readJson(filePath) {
  return JSON.parse(fs.readFileSync(filePath, 'utf8'));
}

function tryUnlink(filePath) {
  try {
    fs.unlinkSync(filePath);
  } catch {
    // 不存在即可
  }
}

/** 网关的错误结构：网关级错误是 `{ok:false,error}`，回执级失败是回执自带 `error`。 */
function codeOf(out) {
  const structured = out?.structured;
  if (structured && structured.error && typeof structured.error.code === 'string') {
    return structured.error.code;
  }
  return null;
}

function note(label, value) {
  notes.push(`${label} => ${typeof value === 'string' ? value : JSON.stringify(value).slice(0, 600)}`);
}

async function startGateway(policyPath, label) {
  const args = [distEntry, '--project', projectRoot];
  if (policyPath) {
    args.push('--policy', policyPath);
  }

  const transport = new StdioClientTransport({
    command: 'node',
    args,
    env: { ...process.env, GAME_MCP_DEBUG: '1' },
    stderr: 'pipe',
  });

  const stderrChunks = [];
  transport.stderr?.on('data', (chunk) => stderrChunks.push(String(chunk)));

  const client = new Client({ name: `gateway-smoke-${label}`, version: '1.0.0' }, { capabilities: {} });
  await client.connect(transport);

  return {
    client,
    label,
    stderr: () => stderrChunks.join(''),
    close: async () => {
      await client.close().catch(() => {});
    },
  };
}

async function call(client, name, args = {}) {
  const res = await client.callTool({ name, arguments: args });
  const text = (res.content ?? [])
    .filter((item) => item.type === 'text')
    .map((item) => item.text)
    .join('\n');
  return { res, text, structured: res.structuredContent ?? null, isError: res.isError === true };
}

/** CLI 子命令必须异步 spawn：网关/桥在别的进程，但 doctor 也要占桥连接，不能卡死本进程。 */
function runCli(args, cwd) {
  return new Promise((resolve) => {
    const child = spawn('node', [distEntry, ...args], { cwd });
    let stdout = '';
    let stderr = '';
    child.stdout.on('data', (chunk) => {
      stdout += String(chunk);
    });
    child.stderr.on('data', (chunk) => {
      stderr += String(chunk);
    });
    child.on('close', (status) => resolve({ status, stdout, stderr }));
  });
}

function writePolicy(name, data) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), `game-mcp-policy-${name}-`));
  const file = path.join(dir, 'policy.json');
  fs.writeFileSync(file, JSON.stringify(data, null, 2), 'utf8');
  return file;
}

// ------------------------------------------------------------------
// harness 文件通道
// ------------------------------------------------------------------

async function control(op, timeoutMs = 180000) {
  const id = `${Date.now()}-${Math.floor(Math.random() * 1e6)}`;
  tryUnlink(controlAckPath);
  const tmpPath = controlRequestPath + '.tmp';
  fs.writeFileSync(tmpPath, JSON.stringify({ id, op }), 'utf8');
  fs.renameSync(tmpPath, controlRequestPath);

  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (fs.existsSync(controlAckPath)) {
      try {
        const ack = readJson(controlAckPath);
        if (ack.id === id) {
          note(`control ${op}`, ack);
          return ack;
        }
      } catch {
        // ack 正在被重写
      }
    }
    await sleep(150);
  }

  throw new Error('控制通道无应答: ' + op);
}

async function callLua(luaPath, args) {
  const id = `${Date.now()}-${Math.floor(Math.random() * 1e6)}`;
  tryUnlink(luaAckPath);
  const tmpPath = luaRequestPath + '.tmp';
  fs.writeFileSync(tmpPath, JSON.stringify({ id, path: luaPath, args }), 'utf8');
  fs.renameSync(tmpPath, luaRequestPath);

  const deadline = Date.now() + 15000;
  while (Date.now() < deadline) {
    if (fs.existsSync(luaAckPath)) {
      try {
        const ack = readJson(luaAckPath);
        if (ack.id === id) {
          note(`lua ${luaPath}(${JSON.stringify(args).slice(0, 80)})`, { ok: ack.ok, error: ack.error ?? null });
          return ack;
        }
      } catch {
        // ack 正在被重写
      }
    }
    await sleep(100);
  }

  throw new Error('Lua 测试钩子无应答: ' + luaPath);
}

/** 调一个测试钩子并要求它成功；返回信封里的 data（信封已拆）。 */
async function callLuaOk(luaPath, args) {
  const ack = await callLua(luaPath, args);
  if (!ack || !ack.ok) {
    throw new Error(`Lua 钩子 ${luaPath} 调用失败: ${ack ? ack.error : '无应答'}`);
  }
  // ack.ok 只代表「Lua 没抛异常」；guard() 会把内部错误包成 { ok:false, code, message }。
  if (!ack.json || ack.json.ok !== true) {
    const detail = ack.json ? `${ack.json.code}: ${ack.json.message}` : '无返回';
    throw new Error(`Lua 钩子 ${luaPath} 返回失败: ${detail}`);
  }
  return ack.json.data;
}

// ------------------------------------------------------------------
// 观察辅助
// ------------------------------------------------------------------

async function screenWindowIds(client) {
  const out = await call(client, 'game_observe', { view: 'screen' });
  const windows = out.structured?.windows ?? [];
  return windows.map((w) => w?.id).filter((id) => typeof id === 'string');
}

async function waitWindow(client, name, present, timeoutMs = 10000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const ids = await screenWindowIds(client);
    if (ids.includes(name) === present) {
      return true;
    }
    await sleep(200);
  }
  return false;
}

function findControl(controls, nodeName) {
  return (
    controls.find((c) => c._nodeName === nodeName) ||
    controls.find((c) => typeof c.id === 'string' && c.id.endsWith('#' + nodeName)) ||
    null
  );
}

/** rect 是归一化 [x, y, w, h]（左上原点），drag 的 {x,y} 端点也是归一化屏幕点——同一坐标系。 */
function rectPoint(control, nx, ny) {
  const rect = control && control.rect;
  if (!Array.isArray(rect) || rect.length !== 4) {
    return null;
  }
  return { x: rect[0] + rect[2] * nx, y: rect[1] + rect[3] * ny };
}

// ------------------------------------------------------------------
// 阶段 A：DemoMain 独占栈顶
// ------------------------------------------------------------------

async function phaseA(client) {
  // ---- 工具面与守则 ----
  const tools = await client.listTools();
  const names = tools.tools.map((tool) => tool.name).sort();
  result.toolSurface14 = Boolean(
    names.length === 14 &&
      EXPECTED_TOOLS.every((name) => names.includes(name)) &&
      tools.tools.every((tool) => tool.description && tool.inputSchema),
  );
  note('tools', names.join(','));

  const instructions = client.getInstructions() ?? '';
  result.helloInstructions = instructions.includes('game_help() → game_intro(detail=true)') &&
    instructions.includes('操作守则（12 条）');
  note('instructions', instructions.slice(0, 200));

  const help = await call(client, 'game_help', {});
  note('game_help', help.text.slice(0, 300));
  result.helpRules = Boolean(
    help.text.includes('操作守则（12 条）') &&
      help.text.includes('先看后动') &&
      instructions.includes('先看后动') &&
      typeof help.structured?.rules === 'string',
  );
  result.helpManifest = help.text.includes('queries(') && help.text.includes('actions(');

  // ---- manifest / describe ----
  const manifest = await call(client, 'game_manifest', { section: 'all' });
  const m = manifest.structured ?? {};
  result.manifestAll = Boolean(
    Array.isArray(m.queries) &&
      Array.isArray(m.actions) &&
      Array.isArray(m.aliases) &&
      Array.isArray(m.playbooks) &&
      Array.isArray(m.events) &&
      m.queries.some((q) => q.id === 'core.session') &&
      m.actions.some((a) => a.id === 'lianlian.openQuick') &&
      m.aliases.some((a) => a.id === '@nav.quick'),
  );

  const manifestDetail = await call(client, 'game_manifest', { section: 'actions', detail: true });
  const md = manifestDetail.structured ?? {};
  const detailEntry = (md.actions ?? []).find((a) => a.id === 'lianlian.openQuick');
  const plainEntry = (m.actions ?? []).find((a) => a.id === 'lianlian.openQuick');
  note('manifest detail lianlian.openQuick', detailEntry);
  result.manifestDetail = Boolean(
    detailEntry &&
      Array.isArray(detailEntry.params) &&
      detailEntry.params.length >= 1 &&
      typeof detailEntry.risk === 'string' &&
      plainEntry &&
      plainEntry.params === undefined,
  );

  const described = await call(client, 'game_describe', { kind: 'action', id: 'lianlian.openQuick' });
  const d = described.structured ?? {};
  note('describe lianlian.openQuick', d);
  result.describeAction = Boolean(
    d.id === 'lianlian.openQuick' &&
      d.kind === 'action' &&
      d.risk === 'state_changing' &&
      d.execKind === 'macro' &&
      Array.isArray(d.steps) &&
      d.steps.length === 3 &&
      Array.isArray(d.params) &&
      d.params.some((p) => p.name === 'tag'),
  );

  const describeUnknown = await call(client, 'game_describe', { kind: 'query', id: 'nope.nope' });
  result.describeUnknown = describeUnknown.isError && codeOf(describeUnknown) === 'NODE_NOT_FOUND';

  const intro = await call(client, 'game_intro', { detail: true });
  result.intro = Boolean(
    !intro.isError &&
      intro.text.includes('intro ·') &&
      intro.text.includes('source=framework') &&
      typeof intro.structured?.text === 'string' &&
      intro.structured.text.length > 0 &&
      Array.isArray(intro.structured?.highlights) &&
      intro.text.includes('widget map (source=framework') &&
      intro.structured?.widgetsSource === 'framework' &&
      Array.isArray(intro.structured?.widgets) && intro.structured.widgets.length > 0,
  );
  note('intro', intro.text.slice(0, 300));

  // ---- observe ----
  const screen = await call(client, 'game_observe', {});
  const snap = screen.structured ?? {};
  note('observe screen', screen.text.slice(0, 400));
  result.observeScreenText = Boolean(
    screen.text.includes('seq=') &&
      screen.text.includes('windows(') &&
      screen.text.includes('controls(') &&
      screen.text.includes(WINDOW),
  );
  result.observeStructured = Boolean(
    typeof snap.seq === 'number' && Array.isArray(snap.windows) && Array.isArray(snap.controls) && snap.controls.length > 0,
  );

  const quick = (snap.controls ?? []).find((c) => c && c.alias === '@nav.quick');
  result.observeAlias = Boolean(quick && typeof quick.id === 'string');
  if (!quick || typeof quick.id !== 'string') {
    throw new Error('DemoMain 上找不到 @nav.quick 控件，后续 click / invoke 用例无法进行');
  }
  quickNodeId = quick.id;

  const nodeView = await call(client, 'game_observe', { view: 'node', node: quickNodeId });
  const nv = nodeView.structured ?? {};
  result.observeNode = Boolean(
    !nodeView.isError &&
      Array.isArray(nv.controls) &&
      nv.controls[0] &&
      nv.controls[0].id === quickNodeId &&
      nodeView.text.includes(quickNodeId),
  );

  const tree = await call(client, 'game_observe', { view: 'tree', window: WINDOW });
  const tv = tree.structured ?? {};
  result.observeTree = Boolean(!tree.isError && tv.root && typeof tv.nodeCount === 'number' && tree.text.includes('tree:'));

  // diff 的基线是「上一次 observe」；先取一份不同 key 的快照（桥对 observe 有 100ms 单槽节流缓存）。
  await call(client, 'game_observe', { view: 'screen', detail: true });
  const diff = await call(client, 'game_observe', { view: 'diff' });
  const dv = diff.structured ?? {};
  note('observe diff', diff.text.slice(0, 300));
  result.observeDiff = Boolean(
    !diff.isError && dv._diff && typeof dv._diff === 'object' && typeof dv.digest === 'string' && diff.text.includes('diff:'),
  );

  const filtered = await call(client, 'game_observe', { view: 'screen', filter: { text: 'quick' } });
  const fv = filtered.structured ?? {};
  const gf = fv._gatewayFilter;
  note('observe filter', gf);
  result.observeFilter = Boolean(
    !filtered.isError && gf && gf.applied === true && gf.kept >= 1 && gf.kept <= gf.total && filtered.text.includes('filter:'),
  );

  // ---- query ----
  const qSession = await call(client, 'game_query', { id: 'core.session' });
  const qs = qSession.structured ?? {};
  note('query core.session', qs);
  result.queryCore = Boolean(
    !qSession.isError &&
      typeof qs.atSeq === 'number' &&
      qs.data &&
      Array.isArray(qs.data.windows) &&
      qs.data.windows.some((w) => w.id === WINDOW),
  );

  const qPack = await call(client, 'game_query', { id: 'lianlian.guide' });
  result.queryPack = Boolean(!qPack.isError && qPack.structured && qPack.structured.data && typeof qPack.structured.data === 'object');

  const qUnknown = await call(client, 'game_query', { id: 'nope.nope' });
  result.queryUnknown = qUnknown.isError && codeOf(qUnknown) === 'NODE_NOT_FOUND';

  // ---- events（先记住 lastSeq，后面验网关的游标记忆）----
  const ev1 = await call(client, 'game_events', { since: 0, limit: 512 });
  const ev1s = ev1.structured ?? {};
  note('events since=0', { count: (ev1s.events ?? []).length, lastSeq: ev1s.lastSeq });
  result.events = Boolean(!ev1.isError && Array.isArray(ev1s.events) && typeof ev1s.lastSeq === 'number');
  const lastSeq1 = typeof ev1s.lastSeq === 'number' ? ev1s.lastSeq : 0;

  // ---- wait ----
  const waited = await call(client, 'game_wait', { until: 'stable', timeoutMs: 8000 });
  note('wait stable', waited.text.slice(0, 200));
  result.waitStable = Boolean(
    !waited.isError && waited.structured?.converged === true && Array.isArray(waited.structured?.state?.windows),
  );

  // ---- screenshot（T9.1 落地后必须可用；专门的 17 项验收在 screenshot-smoke.mjs）----
  const shot = await call(client, 'game_screenshot', {});
  note('screenshot', { isError: shot.isError, text: shot.text.slice(0, 200), structured: shot.structured });
  const shotImage = (shot.res.content ?? []).find((item) => item.type === 'image');
  result.screenshotAvailable = Boolean(
    !shot.isError &&
      shotImage &&
      typeof shotImage.data === 'string' &&
      shotImage.data.length > 0 &&
      shotImage.mimeType === 'image/jpeg',
  );
  if (shot.isError) {
    result.knownIssues.push(`screenshot 不可用: ${codeOf(shot) ?? '?'} ${shot.text.slice(0, 120)}`);
  }

  // ---- click：dryRun / 未知节点 / expectSeq 超前 ----
  const dry = await call(client, 'game_click', { node: quickNodeId, dryRun: true });
  const dryReceipt = dry.structured ?? {};
  const afterDryWindows = await screenWindowIds(client);
  note('click dryRun', dryReceipt);
  result.clickDryRun = Boolean(
    !dry.isError &&
      dryReceipt.dryRun === true &&
      dryReceipt.executed === false &&
      !afterDryWindows.includes(QUICK_WINDOW),
  );

  const unknown = await call(client, 'game_click', { node: '@nav.__nope__' });
  result.clickUnknown = unknown.isError && codeOf(unknown) === 'NODE_NOT_FOUND';

  const fresh = await call(client, 'game_observe', { view: 'screen' });
  const seqNow = typeof fresh.structured?.seq === 'number' ? fresh.structured.seq : 0;
  const ahead = await call(client, 'game_click', { node: quickNodeId, expectSeq: seqNow + 1000 });
  note('click expectSeq ahead', ahead.text.slice(0, 200));
  result.clickExpectSeqAhead = ahead.isError && codeOf(ahead) === 'INVALID_ARGS';

  // ---- click：nodeId ----
  const clicked = await call(client, 'game_click', { node: quickNodeId });
  const cr = clicked.structured ?? {};
  const opened = await waitWindow(client, QUICK_WINDOW, true, 10000);
  note('click node', cr);
  result.clickNode = Boolean(
    !clicked.isError && cr.executed === true && cr.actionId === 'ui.click' && cr.target?.node === quickNodeId && opened,
  );
  await callLuaOk('GameAgent.TestCloseWindow', [QUICK_WINDOW]);
  if (!(await waitWindow(client, QUICK_WINDOW, false, 10000))) {
    result.knownIssues.push('DemoQuick 关闭后仍留在窗口栈里，后续 click 可能被遮挡');
  }
  await sleep(300);

  // ---- events 游标记忆（此时已经有新事件了）----
  const ev2 = await call(client, 'game_events', {});
  const ev2s = ev2.structured ?? {};
  note('events 缺省 since', { count: (ev2s.events ?? []).length, lastSeq: ev2s.lastSeq, base: lastSeq1 });
  result.eventsCursor = Boolean(
    !ev2.isError &&
      Array.isArray(ev2s.events) &&
      ev2s.events.length > 0 &&
      ev2s.events.every((e) => typeof e?.seq === 'number' && e.seq > lastSeq1),
  );

  // ---- click：@alias ----
  const clickedAlias = await call(client, 'game_click', { node: '@nav.quick' });
  const ar = clickedAlias.structured ?? {};
  const openedAlias = await waitWindow(client, QUICK_WINDOW, true, 10000);
  note('click alias', ar);
  result.clickAlias = Boolean(
    !clickedAlias.isError && ar.executed === true && ar.target?.alias === '@nav.quick' && openedAlias,
  );
  await callLuaOk('GameAgent.TestCloseWindow', [QUICK_WINDOW]);
  if (!(await waitWindow(client, QUICK_WINDOW, false, 10000))) {
    result.knownIssues.push('DemoQuick 第二次关闭后仍留在窗口栈里');
  }
  await sleep(300);

  // ---- invoke ----
  const invUnknown = await call(client, 'game_invoke', { id: 'lianlian.nope' });
  result.invokeUnknown = invUnknown.isError && codeOf(invUnknown) === 'NODE_NOT_FOUND';

  const invDry = await call(client, 'game_invoke', { id: 'lianlian.openQuick', params: { tag: 'm7-dry' }, dryRun: true });
  const idr = invDry.structured ?? {};
  const windowsAfterDry = await screenWindowIds(client);
  note('invoke dryRun', idr);
  result.invokeDryRun = Boolean(
    !invDry.isError &&
      idr.dryRun === true &&
      idr.executed === false &&
      Array.isArray(idr.steps) &&
      idr.steps.length === 3 &&
      !windowsAfterDry.includes(QUICK_WINDOW),
  );

  const invMacro = await call(client, 'game_invoke', { id: 'lianlian.openQuick', params: { tag: 'm7-smoke' } });
  const imr = invMacro.structured ?? {};
  note('invoke macro', imr);
  const macroShape = Boolean(
    !invMacro.isError &&
      imr.ok === true &&
      imr.executed === true &&
      Array.isArray(imr.steps) &&
      imr.steps.length === 3 &&
      imr.steps.every((s) => s.ok === true) &&
      imr.steps.map((s) => s.kind).join(',') === 'ui.click,ui.wait,emit',
  );
  const demoEvents = await call(client, 'game_events', { since: 0, type: 'gameplay.demo', limit: 512 });
  const emitted = (demoEvents.structured?.events ?? []).some((e) => e?.data?.tag === 'm7-smoke');
  result.invokeMacro = macroShape && emitted;
  await callLuaOk('GameAgent.TestCloseWindow', [QUICK_WINDOW]);
  if (!(await waitWindow(client, QUICK_WINDOW, false, 10000))) {
    result.knownIssues.push('macro 打开的 DemoQuick 关闭后仍留在窗口栈里');
  }
  await sleep(300);

  const invHandler = await call(client, 'game_invoke', { id: 'lianlian.echo', params: { text: 'hello' } });
  const ihr = invHandler.structured ?? {};
  note('invoke handler', ihr);
  result.invokeHandler = Boolean(
    !invHandler.isError && ihr.ok === true && ihr.executed === true && ihr.bypassUi === true && ihr.result?.echoed === 'hello',
  );
}

// ------------------------------------------------------------------
// 阶段 B：夹具（input / set / drag）
// ------------------------------------------------------------------

async function phaseB(client) {
  const ack = await control('openFixture');
  if (!ack || ack.ok !== true) {
    throw new Error('打开夹具窗口失败: ' + (ack ? ack.error : '无应答'));
  }

  const win = await call(client, 'game_observe', { view: 'window', window: FIXTURE_WINDOW });
  const controls = win.structured?.controls ?? [];
  const ids = {
    input: findControl(controls, 'Input')?.id ?? null,
    toggle: findControl(controls, 'Toggle')?.id ?? null,
    scroll: findControl(controls, 'Scroll')?.id ?? null,
  };
  note('fixture ids', ids);
  if (!ids.input || !ids.toggle || !ids.scroll) {
    throw new Error('夹具窗口缺少必要控件: ' + JSON.stringify(ids));
  }
  fixtureToggleId = ids.toggle;

  const wrote = await call(client, 'game_input', { node: ids.input, text: 'hello' });
  const wr = wrote.structured ?? {};
  note('input', wr);
  result.inputFixture = Boolean(
    !wrote.isError && wr.executed === true && wr.actionId === 'ui.input' && wr.valueAfter === 'hello',
  );

  const set = await call(client, 'game_set', { node: ids.toggle, kind: 'toggle', value: true });
  const sr = set.structured ?? {};
  note('set toggle', sr);
  result.setFixture = Boolean(!set.isError && sr.executed === true && sr.actionId === 'ui.set' && sr.valueAfter === true);

  const scrollControl = findControl(controls, 'Scroll');
  const before = scrollControl?.value;
  const to = rectPoint(scrollControl, 0.5, 0.1);
  if (!to) {
    throw new Error('Scroll 控件拿不到 rect，无法算 drag 终点');
  }

  const drag = await call(client, 'game_drag', { from: ids.scroll, to, durationMs: 600 });
  const dr = drag.structured ?? {};
  note('drag scroll', dr);
  result.dragFixture = Boolean(
    !drag.isError &&
      dr.executed === true &&
      dr.mode === 'scroll' &&
      dr.valueAfter &&
      typeof dr.valueAfter.y === 'number' &&
      (!before || typeof before.y !== 'number' || Math.abs(dr.valueAfter.y - before.y) > 0.01),
  );
}

// ------------------------------------------------------------------
// 阶段 C：策略闸（第二个网关实例）
// ------------------------------------------------------------------

async function phaseC(client) {
  if (!quickNodeId || !fixtureToggleId) {
    throw new Error('阶段 A/B 没拿到节点 id，策略用例无法进行');
  }

  const denied = await call(client, 'game_click', { node: quickNodeId });
  note('policy denyNodes', denied.text.slice(0, 200));
  result.policyDenyNode = Boolean(
    denied.isError && codeOf(denied) === 'POLICY_DENIED' && denied.text.includes(quickNodeId),
  );

  const needConfirm = await call(client, 'game_set', { node: fixtureToggleId, kind: 'toggle', value: false });
  note('policy requireConfirm', needConfirm.text.slice(0, 200));
  const askedForConfirm = Boolean(
    needConfirm.isError && codeOf(needConfirm) === 'POLICY_DENIED' && needConfirm.text.includes('confirm'),
  );

  const confirmed = await call(client, 'game_set', {
    node: fixtureToggleId,
    kind: 'toggle',
    value: false,
    confirm: true,
  });
  const cr = confirmed.structured ?? {};
  note('policy confirm=true', cr);
  result.policyConfirm = Boolean(askedForConfirm && !confirmed.isError && cr.executed === true);
}

// ------------------------------------------------------------------
// 审计与 doctor
// ------------------------------------------------------------------

function auditFilePath() {
  const stamp = new Date().toISOString().slice(0, 10);
  return path.join(logsDir, `${stamp}.jsonl`);
}

function readAuditLines() {
  const file = auditFilePath();
  if (!fs.existsSync(file)) {
    return [];
  }
  return fs
    .readFileSync(file, 'utf8')
    .split('\n')
    .filter((line) => line.trim() !== '');
}

function auditCheck() {
  const lines = readAuditLines().slice(auditBaselineLines);
  let records = [];
  try {
    records = lines.map((line) => JSON.parse(line));
  } catch (error) {
    note('audit parse error', String(error?.message ?? error));
    result.auditWritten = false;
    return;
  }

  note('audit records', { count: records.length, tools: [...new Set(records.map((r) => r.tool))] });

  const allHaveFields = records.length > 0 && records.every((r) => AUDIT_FIELDS.every((field) => field in r));
  const hasClick = records.some((r) => r.tool === 'game_click' && r.ok === true);
  const inputRecord = records.find((r) => r.tool === 'game_input');
  const inputSanitized = Boolean(
    inputRecord &&
      inputRecord.params &&
      typeof inputRecord.params.text === 'object' &&
      inputRecord.params.text !== null &&
      typeof inputRecord.params.text.length === 'number',
  );
  const deniedRecord = records.find((r) => r.code === 'POLICY_DENIED' && r.ok === false);
  const confirmedRecord = records.find((r) => r.confirmed === true && r.ok === true);
  const dryRecord = records.find((r) => r.dryRun === true);
  const noReadOnly = records.every((r) => !READ_ONLY_TOOLS.has(r.tool));

  result.auditWritten = Boolean(
    allHaveFields && hasClick && inputSanitized && deniedRecord && confirmedRecord && dryRecord && noReadOnly,
  );
}

async function doctorCheck() {
  // 桥是单连接的：网关全关掉之后桥才会放行，doctor 连不上就等一下再试。
  for (let attempt = 0; attempt < 12; attempt++) {
    const out = await runCli(['doctor', '--project', projectRoot], projectRoot);
    if (out.stdout.includes('BRIDGE_BUSY')) {
      await sleep(1000);
      continue;
    }

    note('doctor', out.stdout.slice(0, 1200));
    if (out.stderr.trim() !== '') {
      note('doctor stderr', out.stderr.slice(0, 400));
    }

    result.doctor = Boolean(
      out.status === 0 &&
        out.stdout.includes('hello 握手成功') &&
        out.stdout.includes('screenshot 未实现') &&
        out.stdout.includes('没有阻断项'),
    );
    return;
  }

  note('doctor', '连续 12 次都拿到 BRIDGE_BUSY');
  result.doctor = false;
}

// ------------------------------------------------------------------
// 主流程
// ------------------------------------------------------------------

async function main() {
  if (!fs.existsSync(distEntry)) {
    throw new Error(`缺少 ${distEntry}，先在 Tools/game-mcp 下跑 npm run build`);
  }

  if (!(await waitForFile(readyPath, READY_TIMEOUT_MS))) {
    throw new Error('等待桥就绪标记超时: ' + readyPath);
  }

  const ready = readJson(readyPath);
  note('ready', ready);
  auditBaselineLines = readAuditLines().length;

  // G1：功能面。默认 30 req/s 是给 Agent 用的，冒烟连发几十条会把自己打满。
  const policyG1 = writePolicy('g1', { maxRequestsPerSecond: 500, maxStepsPerMinute: 500 });
  const g1 = await startGateway(policyG1, 'g1');
  try {
    await phaseA(g1.client);
    await phaseB(g1.client);
  } finally {
    note('g1 stderr', g1.stderr().slice(0, 400));
    await g1.close();
  }

  await sleep(500);

  // G2：策略闸（denyNodes + requireConfirmRisk）。必须等 G1 断开——桥只接受一个连接。
  const policyG2 = writePolicy('g2', {
    maxRequestsPerSecond: 500,
    maxStepsPerMinute: 500,
    denyNodes: [quickNodeId],
    requireConfirmRisk: ['state_changing'],
  });
  const g2 = await startGateway(policyG2, 'g2');
  try {
    await phaseC(g2.client);
  } finally {
    note('g2 stderr', g2.stderr().slice(0, 400));
    await g2.close();
  }

  await sleep(500);
  auditCheck();
  await doctorCheck();
}

main()
  .catch((error) => {
    result.error = String(error?.message ?? error);
    notes.push('FATAL ' + String(error?.stack ?? error).slice(0, 1200));
  })
  .finally(() => {
    fs.mkdirSync(logsDir, { recursive: true });
    fs.writeFileSync(outPath, JSON.stringify({ ...result, notes }, null, 2), 'utf8');

    const ok = Object.entries(result)
      .filter(([key]) => key !== 'error' && key !== 'knownIssues')
      .every(([, value]) => value === true);

    console.log(ok ? 'GATEWAY_SMOKE=PASS' : 'GATEWAY_SMOKE=FAIL');
    process.exit(0);
  });
