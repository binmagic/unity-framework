#!/usr/bin/env node
/**
 * [INPUT]: 依赖 @modelcontextprotocol/sdk（客户端）、test/mock-bridge.mjs、dist/game-mcp.js
 * [OUTPUT]: 网关协议回归：14 工具 × 正常/错误路径、渲染器截断、策略闸、审计、init/doctor
 * [POS]: T7.8 的验收脚本。不经 LLM，直接用 MCP 客户端驱动网关，所以能断言「回执结构 / 错误码 / 守则生效」
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 用法：node test/gateway-regress.mjs [--keep]   （需先 npm run build）
 */
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { startMockBridge } from './mock-bridge.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.dirname(here);
const distEntry = path.join(root, 'dist', 'game-mcp.js');
const keep = process.argv.includes('--keep');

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

const results = [];
function check(name, ok, detail = '') {
  results.push({ name, ok: Boolean(ok), detail });
  console.log(`${ok ? '✓' : '✗'} ${name}${ok ? '' : ` — ${detail}`}`);
}

function estimateTokens(text) {
  let cjk = 0;
  let other = 0;
  for (const ch of text) {
    if (/[\u2E80-\u9FFF\uF900-\uFAFF\uFF00-\uFFEF\u3000-\u303F]/.test(ch)) {
      cjk += 1;
    } else {
      other += 1;
    }
  }
  return Math.ceil(cjk + other / 4);
}

function makeProject(name, policy) {
  const projectRoot = fs.mkdtempSync(path.join(os.tmpdir(), `game-mcp-${name}-`));
  fs.mkdirSync(path.join(projectRoot, 'ProjectSettings'), { recursive: true });
  fs.writeFileSync(path.join(projectRoot, 'ProjectSettings', 'ProjectVersion.txt'), 'm_EditorVersion: 2022.3.62f3c1\n');
  if (policy) {
    fs.mkdirSync(path.join(projectRoot, 'Tools', 'game-mcp'), { recursive: true });
    fs.writeFileSync(path.join(projectRoot, 'Tools', 'game-mcp', 'policy.json'), JSON.stringify(policy, null, 2));
  }
  return projectRoot;
}

async function startGateway(projectRoot, label) {
  const transport = new StdioClientTransport({
    command: 'node',
    args: [distEntry, '--project', projectRoot],
    env: { ...process.env, GAME_MCP_DEBUG: '1' },
    stderr: 'pipe',
  });
  const stderrChunks = [];
  transport.stderr?.on('data', (chunk) => stderrChunks.push(String(chunk)));

  const client = new Client({ name: `regress-${label}`, version: '1.0.0' }, { capabilities: {} });
  await client.connect(transport);
  return {
    client,
    stderr: () => stderrChunks.join(''),
    close: async () => {
      await client.close().catch(() => {});
    },
  };
}

async function call(client, name, args = {}) {
  const res = await client.callTool({ name, arguments: args });
  const text = (res.content ?? []).filter((item) => item.type === 'text').map((item) => item.text).join('\n');
  return { res, text, structured: res.structuredContent ?? null, isError: res.isError === true };
}

async function callExpectThrow(client, name, args) {
  try {
    const out = await call(client, name, args);
    return { threw: false, out };
  } catch (error) {
    return { threw: true, message: String(error?.message ?? error) };
  }
}

/**
 * 跑 CLI 子命令。必须异步：mock 桥跑在本进程里，spawnSync 会把事件循环卡住，
 * 桥就没法 accept 连接——doctor 会假报 BRIDGE_UNREACHABLE。
 */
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

function readAudit(projectRoot) {
  const dir = path.join(projectRoot, 'Logs', 'game-agent');
  if (!fs.existsSync(dir)) {
    return [];
  }
  const file = fs.readdirSync(dir).find((name) => name.endsWith('.jsonl'));
  if (!file) {
    return [];
  }
  return fs
    .readFileSync(path.join(dir, file), 'utf8')
    .split('\n')
    .filter((line) => line.trim() !== '')
    .map((line) => JSON.parse(line));
}

// ------------------------------------------------------------------

async function main() {
  if (!fs.existsSync(distEntry)) {
    console.error(`缺少 ${distEntry}，先跑 npm run build`);
    process.exit(2);
  }

  // 默认 30 req/s 是给 Agent 用的；回归脚本连发几十条，会把自己打满——主工程放宽，限流另开工程验。
  const projectMain = makeProject('main', { maxRequestsPerSecond: 500 });
  const projectBig = makeProject('big');
  const projectPolicy = makeProject('policy', {
    requireConfirmRisk: ['irreversible', 'external', 'state_changing'],
    denyNodes: ['DemoMain#Content/SoundToggle'],
    maxStepsPerMinute: 2,
    maxRequestsPerSecond: 200,
  });
  const projectDown = makeProject('down');
  const projectRate = makeProject('rate', { maxRequestsPerSecond: 1, maxStepsPerMinute: 100 });

  const bridge = await startMockBridge({ projectRoot: projectMain });
  const bigBridge = await startMockBridge({ projectRoot: projectBig, big: true });
  const policyBridge = await startMockBridge({ projectRoot: projectPolicy });
  const rateBridge = await startMockBridge({ projectRoot: projectRate });

  const gateways = [];
  try {
    // ================= G1：主功能 =================
    const g1 = await startGateway(projectMain, 'main');
    gateways.push(g1);
    const client = g1.client;

    const tools = await client.listTools();
    const names = tools.tools.map((tool) => tool.name).sort();
    check('工具面恒定 14 个', names.length === 14 && EXPECTED_TOOLS.every((name) => names.includes(name)), names.join(','));
    check('每个工具都有 description 与 inputSchema', tools.tools.every((tool) => tool.description && tool.inputSchema), '');

    const instructions = client.getInstructions() ?? '';
    check('server instructions 存在', instructions.includes('game_help() → game_intro(detail=true)'), instructions.slice(0, 80));
    check('server instructions 含 12 条守则', instructions.includes('操作守则（12 条）') && instructions.includes('12. 未知即问'), '');
    check('server instructions 含反模式', instructions.includes('常见反模式'), '');

    // ---- game_help ----
    const help = await call(client, 'game_help', {});
    check('game_help 回守则 + 能力目录', help.text.includes('操作守则（12 条）') && help.text.includes('queries(') && help.text.includes('actions('), help.text.slice(0, 120));
    check('game_help 守则与 instructions 同源', help.text.includes('先看后动') && instructions.includes('先看后动') && help.text.includes('不越权不顺手') && instructions.includes('不越权不顺手'), '');
    check('game_help structuredContent 带 rules', typeof help.structured?.rules === 'string' && help.structured.rules.includes('操作守则'), '');
    const helpRules = await call(client, 'game_help', { topic: 'rules' });
    check('game_help(topic=rules) 只回守则', helpRules.text.includes('操作守则') && !helpRules.text.includes('queries('), '');
    const helpQuick = await call(client, 'game_help', { topic: 'quickstart' });
    check('game_help(topic=quickstart) 只回目录', !helpQuick.text.includes('操作守则（12 条）') && helpQuick.text.includes('actions('), '');

    // ---- game_manifest / game_describe ----
    const manifest = await call(client, 'game_manifest', {});
    check('game_manifest(all) 列出各段', manifest.text.includes('queries(4)') && manifest.text.includes('actions(3)') && manifest.text.includes('aliases(2)'), manifest.text.slice(0, 200));
    const manifestActions = await call(client, 'game_manifest', { section: 'actions', detail: true });
    check('game_manifest(section=actions, detail) 带 risk 与 params', manifestActions.text.includes('risk=state_changing') && manifestActions.text.includes('params='), manifestActions.text.slice(0, 200));
    const manifestBad = await callExpectThrow(client, 'game_manifest', { section: 'nope' });
    // 工具 schema 的 enum 先拦：SDK 客户端把输入校验错误当 isError 结果回（不抛），桥侧则是 INVALID_ARGS。
    check('game_manifest 未知 section 被拒（不静默放行）',
      manifestBad.threw === true || manifestBad.out?.isError === true,
      manifestBad.threw ? manifestBad.message.slice(0, 140) : (manifestBad.out?.text ?? '').slice(0, 140));

    const describe = await call(client, 'game_describe', { kind: 'action', id: 'mock.quick' });
    check('game_describe 回 schema / risk / steps', describe.text.includes('execKind=macro') && describe.text.includes('risk=state_changing') && describe.text.includes('steps(1)'), describe.text.slice(0, 200));
    const describeMissing = await call(client, 'game_describe', { kind: 'action', id: 'nope' });
    check('game_describe 未注册 id 回 NODE_NOT_FOUND', describeMissing.isError && describeMissing.text.startsWith('✗ NODE_NOT_FOUND'), describeMissing.text.slice(0, 120));

    // ---- game_intro ----
    const intro = await call(client, 'game_intro', {});
    check('game_intro 文本自足且标来源', !intro.isError && intro.text.includes('intro ·') &&
      intro.text.includes('source=framework') && intro.text.includes('本游戏尚未注册专属玩法介绍'), intro.text.slice(0, 200));
    check('game_intro structuredContent 是 IntroResult', intro.structured?.available === false &&
      intro.structured?.source === 'framework' && Array.isArray(intro.structured?.highlights), JSON.stringify(intro.structured).slice(0, 200));
    check('game_intro 带 Widget Map 且文本通道可读', intro.text.includes('widget map (source=framework, 2 entries)') &&
      intro.text.includes('DemoMain:') && intro.text.includes('@nav.quick') &&
      intro.structured?.widgetsSource === 'framework' && intro.structured?.widgets?.length === 2,
      intro.text.slice(-260));
    const introDetail = await call(client, 'game_intro', { detail: true });
    check('game_intro(detail=true) 附上手步骤', !introDetail.isError &&
      introDetail.text.includes('上手步骤') && Array.isArray(introDetail.structured?.steps) &&
      introDetail.structured.steps.length > 0, introDetail.text.slice(-160));

    // ---- game_observe ----
    const observe = await call(client, 'game_observe', { view: 'screen' });
    check('observe 文本自足（头 + 窗口 + 控件 + hints + gameplay）',
      observe.text.includes('[gap/1]') && observe.text.includes('flow=lobby') && observe.text.includes('seq=') &&
      observe.text.includes('windows(2 自顶向下)') && observe.text.includes('controls(5)') &&
      observe.text.includes('hints(1)') && observe.text.includes('gameplay:'),
      observe.text.slice(0, 300));
    check('observe 控件行带 alias / kind / label / state',
      observe.text.includes('DemoMain#Content/QuickBtn @nav.quick · button · 「快速开始」 · on'),
      observe.text.split('\n').find((line) => line.includes('QuickBtn')) ?? '');
    const controlLines = observe.text.split('\n').filter((line) => line.startsWith(' ') && line.includes(' · '));
    check('observe 控件行 ≤ 120 字符', controlLines.length >= 5 && controlLines.every((line) => line.trim().length <= 120),
      controlLines.map((line) => line.length).join(','));
    check('observe structuredContent 是原始快照', observe.structured?.schema === 'gap/1' && Array.isArray(observe.structured?.controls) && observe.structured.controls.length === 5, '');
    const observeSeq = observe.structured?.seq;

    const filtered = await call(client, 'game_observe', { view: 'screen', filter: { kind: 'button' } });
    check('observe filter（网关侧）生效', filtered.text.includes('filter: 保留') && filtered.structured?.controls.every((c) => c.kind === 'button'), filtered.text.slice(-120));
    const filteredText = await call(client, 'game_observe', { view: 'screen', filter: { text: '昵称' } });
    check('observe filter text 命中 label', filteredText.structured?.controls.length === 1 && filteredText.structured.controls[0].id.includes('NameInput'), '');

    const nodeView = await call(client, 'game_observe', { view: 'node', node: '@nav.quick' });
    check('observe(view=node) 支持 @alias 并带父子链', nodeView.text.includes('chain:') && nodeView.structured?.controls?.length === 1, nodeView.text.slice(0, 200));
    const treeView = await call(client, 'game_observe', { view: 'tree', window: 'DemoMain' });
    check('observe(view=tree) 渲染层级', treeView.text.includes('tree: window=DemoMain') && treeView.text.includes('QuickBtn'), treeView.text.slice(0, 200));
    const diffView = await call(client, 'game_observe', { view: 'diff', sinceSeq: 1 });
    check('observe(view=diff) 渲染差异并说明基线', diffView.text.includes('diff: baseline=yes') && diffView.text.includes('+controls(1)') && diffView.text.includes('不是 sinceSeq'), diffView.text.slice(0, 300));
    const stale = await call(client, 'game_observe', { view: 'screen', sinceSeq: 999999 });
    check('observe sinceSeq 落后回 NODE_STALE 并附快照', stale.isError && stale.text.startsWith('✗ NODE_STALE') && stale.text.includes('[gap/1]'), stale.text.slice(0, 160));

    // ---- game_query ----
    const query = await call(client, 'game_query', { id: 'core.session' });
    check('query 回 atSeq + data', query.text.includes('query core.session · atSeq=') && query.structured?.data?.uiReady === true, query.text.slice(0, 160));
    const queryUnknown = await call(client, 'game_query', { id: 'nope' });
    check('query 未注册 id 回 NODE_NOT_FOUND（不是空数据）', queryUnknown.isError && queryUnknown.text.startsWith('✗ NODE_NOT_FOUND'), queryUnknown.text.slice(0, 120));
    const queryBadArgs = await call(client, 'game_query', { id: 'core.logs', params: { limit: 'abc' } });
    check('query 参数不符回 INVALID_ARGS', queryBadArgs.isError && queryBadArgs.text.startsWith('✗ INVALID_ARGS'), queryBadArgs.text.slice(0, 120));
    const queryPage1 = await call(client, 'game_query', { id: 'mock.big', limit: 10 });
    check('query 数组分页带 truncated.more', queryPage1.structured?.truncated?.more === '10' && queryPage1.text.includes('truncated: shown 10 / total 1000'), queryPage1.text.slice(0, 200));
    const queryPage2 = await call(client, 'game_query', { id: 'mock.big', limit: 10, cursor: '10' });
    check('query 游标翻页', queryPage2.structured?.data?.[0]?.index === 10, '');

    // ---- game_events（since 记忆）----
    const events1 = await call(client, 'game_events', {});
    check('events 首次拉全量', events1.text.includes('events(3)') && events1.structured?.events?.length === 3, events1.text.slice(0, 160));
    const lastSeq = events1.structured?.lastSeq;
    const before = bridge.state.calls.length;
    const events2 = await call(client, 'game_events', {});
    const eventsCall = bridge.state.calls.slice(before).find((entry) => entry.method === 'events');
    check('events 缺省 since 用上次 lastSeq', eventsCall?.params?.since === lastSeq, JSON.stringify(eventsCall?.params));
    check('events 第二次无新事件', events2.text.includes('events(0)') && events2.text.includes('没有新事件'), events2.text.slice(0, 160));
    const eventsTyped = await call(client, 'game_events', { since: 0, type: 'gameplay.demo' });
    check('events type 过滤', eventsTyped.structured?.events?.length === 1 && eventsTyped.structured.events[0].type === 'gameplay.demo', '');

    // ---- game_screenshot ----
    const shot = await call(client, 'game_screenshot', {});
    check('screenshot 未实现回 UNSUPPORTED', shot.isError && shot.text.startsWith('✗ UNSUPPORTED'), shot.text.slice(0, 120));

    // ---- game_wait ----
    const wait = await call(client, 'game_wait', { until: 'stable', timeoutMs: 1000 });
    check('wait(stable) 收敛', wait.text.startsWith('✓ wait(until=stable) converged') && wait.structured?.converged === true, wait.text.slice(0, 160));
    const waitBad = await call(client, 'game_wait', { until: 'nope' });
    check('wait 未知 until 被工具 schema 拒', waitBad.isError || waitBad.text.includes('INVALID_ARGS'), waitBad.text.slice(0, 160));

    // ---- 动作：click / input / set / drag ----
    const freshObserve = await call(client, 'game_observe', { view: 'screen' });
    const freshSeq = freshObserve.structured?.seq;
    const click = await call(client, 'game_click', { node: 'DemoMain#Content/QuickBtn', expectSeq: freshSeq });
    check('click(nodeId) 成功并带回执', !click.isError && click.text.startsWith('✓ game_click') && click.structured?.ok === true && click.text.includes('effects(1)'), click.text.slice(0, 200));
    const clickAlias = await call(client, 'game_click', { node: '@nav.quick' });
    check('click(@alias) 成功且 target 回真实 nodeId', !clickAlias.isError && clickAlias.structured?.target?.node === 'DemoMain#Content/QuickBtn' && clickAlias.structured?.target?.alias === '@nav.quick', JSON.stringify(clickAlias.structured?.target));
    const clickUnknown = await call(client, 'game_click', { node: 'DemoMain#Content/Nope' });
    check('click 未知 node 回 NODE_NOT_FOUND', clickUnknown.isError && clickUnknown.text.startsWith('✗ NODE_NOT_FOUND'), clickUnknown.text.slice(0, 120));
    const clickDisabled = await call(client, 'game_click', { node: 'DemoMain#Content/DisabledBtn' });
    check('click 置灰控件回 NODE_DISABLED', clickDisabled.isError && clickDisabled.text.startsWith('✗ NODE_DISABLED'), clickDisabled.text.slice(0, 120));
    const clickStale = await call(client, 'game_click', { node: 'DemoMain#Content/QuickBtn', expectSeq: 1 });
    check('click expectSeq 过期回 NODE_STALE 并附快照', clickStale.isError && clickStale.text.startsWith('✗ NODE_STALE') && clickStale.text.includes('[gap/1]'), clickStale.text.slice(0, 160));
    const clickFuture = await call(client, 'game_click', { node: 'DemoMain#Content/QuickBtn', expectSeq: 999999 });
    check('click expectSeq 大于当前 seq 回 INVALID_ARGS', clickFuture.isError && clickFuture.text.startsWith('✗ INVALID_ARGS'), clickFuture.text.slice(0, 160));

    const injectedBefore = bridge.state.injected;
    const dry = await call(client, 'game_click', { node: 'DemoMain#Content/QuickBtn', dryRun: true });
    check('click dryRun 零注入', !dry.isError && dry.structured?.dryRun === true && dry.structured?.executed === false && bridge.state.injected === injectedBefore, `injected ${injectedBefore} → ${bridge.state.injected}`);
    check('dryRun 文本标注未注入', dry.text.includes('dryRun（未注入）') && dry.text.includes('dryRunPlan'), dry.text.slice(0, 200));

    const clickWait = await call(client, 'game_click', { node: 'DemoMain#Content/QuickBtn', wait: 'stable', waitTimeoutMs: 1000 });
    check('click(wait=stable) 追加等待结果', clickWait.text.includes('wait(until=stable) converged'), clickWait.text.slice(-200));

    const input = await call(client, 'game_input', { node: 'DemoMain#Content/NameInput', text: 'hunter2-secret', submit: true });
    check('input 成功并回读 valueAfter', !input.isError && input.structured?.valueAfter === 'hunter2-secret' && input.text.includes('valueAfter='), input.text.slice(0, 200));

    const setNoKind = await callExpectThrow(client, 'game_set', { node: 'DemoMain#Content/SoundToggle', value: false });
    check('set 缺 kind 被工具 schema 拒（不静默瞎猜）', setNoKind.threw || setNoKind.out?.isError, JSON.stringify(setNoKind).slice(0, 160));
    const set = await call(client, 'game_set', { node: 'DemoMain#Content/SoundToggle', kind: 'toggle', value: false });
    check('set(toggle) 成功', !set.isError && set.structured?.ok === true, set.text.slice(0, 160));

    const drag = await call(client, 'game_drag', { from: 'DemoMain#Content/QuickBtn', to: { x: 0.5, y: 0.8 }, durationMs: 200 });
    check('drag 成功并标 mode', !drag.isError && drag.structured?.mode === 'scroll' && drag.text.includes('mode=scroll'), drag.text.slice(0, 200));

    // ---- game_invoke ----
    const invoke = await call(client, 'game_invoke', { id: 'mock.quick', params: { tag: 'x' } });
    check('invoke macro 回 steps[]', !invoke.isError && invoke.structured?.steps?.length === 3 && invoke.text.includes('steps(3)') && invoke.text.includes('✓ ui.click'), invoke.text.slice(0, 300));
    const invokeUnknown = await call(client, 'game_invoke', { id: 'nope' });
    check('invoke 未注册动作回 NODE_NOT_FOUND', invokeUnknown.isError && invokeUnknown.text.startsWith('✗ NODE_NOT_FOUND'), invokeUnknown.text.slice(0, 120));
    const invokeGm = await call(client, 'game_invoke', { id: 'gm.cheat' });
    check('invoke gm.* 未开启被策略拒（网关侧先拦）', invokeGm.isError && invokeGm.text.startsWith('✗ POLICY_DENIED') && invokeGm.text.includes('gm'), invokeGm.text.slice(0, 160));
    const injectedBeforeInvoke = bridge.state.injected;
    const invokeDry = await call(client, 'game_invoke', { id: 'mock.quick', dryRun: true });
    check('invoke dryRun 零注入', !invokeDry.isError && invokeDry.structured?.dryRun === true && bridge.state.injected === injectedBeforeInvoke, '');

    // ---- 审计 ----
    const audit = readAudit(projectMain);
    check('审计落盘', audit.length > 0, `entries=${audit.length}`);
    const inputAudit = audit.find((entry) => entry.tool === 'game_input');
    check('审计脱敏：input 文本只记长度', inputAudit && typeof inputAudit.params.text === 'object' && inputAudit.params.text.length === 'hunter2-secret'.length, JSON.stringify(inputAudit?.params));
    check('审计含 seqBefore/seqAfter/risk/ok/code', audit.every((entry) => 'seqBefore' in entry && 'seqAfter' in entry && 'risk' in entry && 'ok' in entry && 'code' in entry), '');
    check('审计记录被策略拒绝的操作（含 gm 打标）', audit.some((entry) => entry.code === 'POLICY_DENIED' && entry.actionId === 'gm.cheat' && entry.gm === true), '');
    check('审计标 dryRun / confirmed', audit.some((entry) => entry.dryRun === true) && audit.every((entry) => 'confirmed' in entry), '');

    // ================= G5：大快照截断 =================
    const gBig = await startGateway(projectBig, 'big');
    gateways.push(gBig);
    const bigObserve = await call(gBig.client, 'game_observe', { view: 'screen' });
    const bigTokens = estimateTokens(bigObserve.text);
    check('大快照按预算截断（≤ 800 token）', bigTokens <= 800, `tokens=${bigTokens}`);
    check('截断后保留 truncated 与 more', bigObserve.text.includes('truncated: shown') && bigObserve.text.includes('more='), bigObserve.text.slice(-200));
    check('截断后说明丢弃了什么', bigObserve.text.includes('已丢弃') || bigObserve.text.includes('因预算未显示'), bigObserve.text.slice(-200));
    check('截断不丢 structuredContent', bigObserve.structured?.controls?.length === 200 && bigObserve.structured?.truncated?.total === 260,
      `controls=${bigObserve.structured?.controls?.length} total=${bigObserve.structured?.truncated?.total}`);

    // ================= G2：策略闸 =================
    const g2 = await startGateway(projectPolicy, 'policy');
    gateways.push(g2);
    const danger = await call(g2.client, 'game_invoke', { id: 'mock.danger' });
    check('requireConfirmRisk 命中时不自动放行', danger.isError && danger.text.startsWith('✗ POLICY_DENIED') && danger.text.includes('confirm'), danger.text.slice(0, 200));
    check('确认提示要求用户同意', danger.text.includes('取得明确同意') && danger.text.includes('confirm: true'), danger.text.slice(0, 200));
    const dangerOk = await call(g2.client, 'game_invoke', { id: 'mock.danger', confirm: true });
    check('带 confirm:true 重试放行', !dangerOk.isError && dangerOk.structured?.ok === true, dangerOk.text.slice(0, 160));

    const callsBeforeDeny = policyBridge.state.calls.length;
    const deniedNode = await call(g2.client, 'game_click', { node: 'DemoMain#Content/SoundToggle', confirm: true });
    const actCalls = policyBridge.state.calls.slice(callsBeforeDeny).filter((entry) => entry.method === 'act');
    check('denyNodes 命中：回 POLICY_DENIED 且不发桥', deniedNode.isError && deniedNode.text.startsWith('✗ POLICY_DENIED') && actCalls.length === 0, `${deniedNode.text.slice(0, 120)} / actCalls=${actCalls.length}`);

    const rate1 = await call(g2.client, 'game_click', { node: 'DemoMain#Content/QuickBtn', confirm: true });
    const rate2 = await call(g2.client, 'game_click', { node: 'DemoMain#Content/QuickBtn', confirm: true });
    check('动作限流生效（maxStepsPerMinute=2）', !rate1.isError && rate2.isError && rate2.text.includes('动作速率超限'), `${rate1.isError}/${rate2.isError} ${rate2.text.slice(0, 120)}`);

    // ================= G6：请求速率限流 =================
    const g6 = await startGateway(projectRate, 'rate');
    gateways.push(g6);
    const rateObs1 = await call(g6.client, 'game_observe', { view: 'screen' });
    const rateObs2 = await call(g6.client, 'game_observe', { view: 'screen' });
    check('请求速率限流生效（maxRequestsPerSecond=1）',
      !rateObs1.isError && rateObs2.isError && rateObs2.text.includes('请求速率超限'),
      `${rateObs1.isError}/${rateObs2.isError} ${rateObs2.text.slice(0, 140)}`);
    // T8.2 令牌桶：速率 1/s，等 1.1s 后应补回 1 个令牌，不会永久锁死。
    await new Promise((resolve) => setTimeout(resolve, 1100));
    const rateObs3 = await call(g6.client, 'game_observe', { view: 'screen' });
    check('令牌桶按速率补充（1.1s 后恢复）', !rateObs3.isError, rateObs3.text.slice(0, 140));

    // ================= G4：桥被占用 =================
    const g4 = await startGateway(projectMain, 'busy');
    gateways.push(g4);
    const busy = await call(g4.client, 'game_observe', { view: 'screen' });
    check('桥被占用回 BRIDGE_BUSY（不挂起）', busy.isError && busy.text.startsWith('✗ BRIDGE_BUSY'), busy.text.slice(0, 160));

    // ================= G3：桥未起 =================
    const g3 = await startGateway(projectDown, 'down');
    gateways.push(g3);
    const started = Date.now();
    const down = await call(g3.client, 'game_observe', { view: 'screen' });
    const elapsed = Date.now() - started;
    check('桥未起回 BRIDGE_UNREACHABLE（不挂起）', down.isError && down.text.startsWith('✗ BRIDGE_UNREACHABLE') && elapsed < 8000, `${down.text.slice(0, 140)} / ${elapsed}ms`);
    check('BRIDGE_UNREACHABLE 的 hint 指向进 Play', down.text.includes('Play'), down.text.slice(0, 200));
    const downHelp = await call(g3.client, 'game_help', {});
    check('桥未起时 game_help 仍回守则', downHelp.text.includes('操作守则（12 条）') && downHelp.text.includes('本游戏能力目录不可用'), downHelp.text.slice(-160));

    // ================= CLI：init / doctor =================
    // doctor 自己也要连桥，先把所有网关关掉，否则拿到的是 BRIDGE_BUSY 而不是真实诊断。
    for (const gateway of gateways.splice(0)) {
      await gateway.close();
    }

    const initDry = await runCli(['init', '--agent', 'claude-code,codex,generic', '--dry-run', '--project', projectMain], projectMain);
    check('init --dry-run 不写文件', initDry.status === 0 && !fs.existsSync(path.join(projectMain, '.mcp.json')) && !fs.existsSync(path.join(projectMain, 'CLAUDE.md')), initDry.stdout.slice(0, 200));

    const initReal = await runCli(['init', '--agent', 'claude-code,codex,generic', '--project', projectMain], projectMain);
    const mcpJsonPath = path.join(projectMain, '.mcp.json');
    const codexPath = path.join(projectMain, '.codex', 'config.toml');
    const claudeMdPath = path.join(projectMain, 'CLAUDE.md');
    check('init 写 .mcp.json', initReal.status === 0 && fs.existsSync(mcpJsonPath), initReal.stdout.slice(0, 300));
    if (fs.existsSync(mcpJsonPath)) {
      const config = JSON.parse(fs.readFileSync(mcpJsonPath, 'utf8'));
      const entry = config.mcpServers?.['GAP'];
      check('.mcp.json 条目指向本 dist 与工程根', entry?.command === 'node' && entry?.args?.[0] === distEntry && entry?.args?.[2] === projectMain, JSON.stringify(entry));
    }
    check('init 写 .codex/config.toml', fs.existsSync(codexPath) && fs.readFileSync(codexPath, 'utf8').includes('[mcp_servers.GAP]'), '');
    check('init 写根 CLAUDE.md 带标记块', fs.existsSync(claudeMdPath) && fs.readFileSync(claudeMdPath, 'utf8').includes('<!-- game-agent:begin -->'), '');
    check('init 不创建 AGENTS.md', !fs.existsSync(path.join(projectMain, 'AGENTS.md')), '');
    check('init 打印可粘贴短桩片段', initReal.stdout.includes('不创建也不修改 AGENTS.md') &&
      initReal.stdout.includes('先按 `game_help` → `game_intro(detail=true)`'), initReal.stdout.slice(-300));
    check('generic 只打印不写文件', !fs.existsSync(path.join(projectMain, 'mcp_config.json')), '');

    const stubBefore = fs.readFileSync(claudeMdPath, 'utf8');
    const initAgain = await runCli(['init', '--agent', 'claude-code,codex', '--project', projectMain], projectMain);
    const stubAfter = fs.readFileSync(claudeMdPath, 'utf8');
    check('重复 init 幂等（无重复块）',
      initAgain.status === 0 && stubBefore === stubAfter && (stubAfter.match(/<!-- game-agent:begin -->/g) ?? []).length === 1,
      initAgain.stdout.slice(0, 200));

    const initRemove = await runCli(['init', '--agent', 'claude-code,codex', '--remove', '--project', projectMain], projectMain);
    const readIfExists = (filePath) => (fs.existsSync(filePath) ? fs.readFileSync(filePath, 'utf8') : '');
    check('init --remove 清掉短桩与条目',
      initRemove.status === 0 &&
      !fs.existsSync(claudeMdPath) &&
      !readIfExists(mcpJsonPath).includes('GAP') &&
      !readIfExists(codexPath).includes('mcp_servers.GAP'),
      initRemove.stdout.slice(0, 300));
    check('init --remove 不碰 AGENTS.md', !fs.existsSync(path.join(projectMain, 'AGENTS.md')), '');

    const doctorUp = await runCli(['doctor', '--project', projectMain], projectMain);
    check('doctor（桥在）握手通过', doctorUp.status === 0 && doctorUp.stdout.includes('hello 握手成功') && doctorUp.stdout.includes('没有阻断项'), doctorUp.stdout.slice(0, 400));
    check('doctor 如实报告 screenshot 未实现', doctorUp.stdout.includes('screenshot 未实现'), '');

    const doctorDown = await runCli(['doctor', '--project', projectDown], projectDown);
    check('doctor（桥不在）报阻断项并提示进 Play', doctorDown.status === 1 && doctorDown.stdout.includes('BRIDGE_UNREACHABLE') && doctorDown.stdout.includes('Play'), doctorDown.stdout.slice(0, 300));
  } finally {
    for (const gateway of gateways) {
      await gateway.close();
    }
    await bridge.close();
    await bigBridge.close();
    await policyBridge.close();
    await rateBridge.close();
    if (!keep) {
      for (const dir of [projectMain, projectBig, projectPolicy, projectDown, projectRate]) {
        fs.rmSync(dir, { recursive: true, force: true });
      }
    } else {
      console.log(`保留临时工程: ${[projectMain, projectBig, projectPolicy, projectDown, projectRate].join(', ')}`);
    }
  }

  const failed = results.filter((item) => !item.ok);
  console.log('');
  console.log(`共 ${results.length} 项，通过 ${results.length - failed.length}，失败 ${failed.length}`);
  if (failed.length > 0) {
    for (const item of failed) {
      console.log(`  ✗ ${item.name} — ${item.detail}`);
    }
    process.exit(1);
  }
}

main().catch((error) => {
  console.error('回归脚本异常:', error);
  process.exit(2);
});
