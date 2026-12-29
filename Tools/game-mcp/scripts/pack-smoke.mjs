#!/usr/bin/env node
/**
 * game-mcp 桥的 M6 冒烟客户端（Pack 注册体系 / query / manifest / describe / invoke）。
 *
 * [INPUT]: 依赖 Node ≥ 22 的全局 WebSocket（undici）、桥写出的 Temp/game-agent/session.json，
 *          以及 M6PackHarness 的文件通道（ready / lua 请求-应答 / node 结果）
 * [OUTPUT]: 跑完 M6 的 38 项检查，结果写 Logs/game-agent/m6-pack-node.json
 * [POS]: M6 整体验收的外部一半（计划 T6 验收）。不需要 npm 依赖，可直接 node 运行
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 用法：
 *   node Tools/game-mcp/scripts/pack-smoke.mjs           # 等 harness 写出 ready 标记后跑
 *   GAME_AGENT_PROJECT=/path/to/project node ...         # 指定工程根（默认 cwd）
 *
 * 顺序有讲究：manifest / describe 必须在注册验收夹具之前跑（夹具会往注册表里塞东西），
 * 快照三项要在 DemoMain 独占栈顶时跑（flow 由窗口栈推导），dryRun 必须在真跑 macro 之前跑。
 */

import fs from 'node:fs';
import path from 'node:path';

const projectRoot = process.env.GAME_AGENT_PROJECT || process.cwd();
const logsDir = path.join(projectRoot, 'Logs', 'game-agent');
const readyPath = path.join(logsDir, 'm6-pack-ready.json');
const sessionPath = path.join(projectRoot, 'Temp', 'game-agent', 'session.json');
const outPath = path.join(logsDir, 'm6-pack-node.json');

const luaRequestPath = path.join(logsDir, 'm6-pack-lua.json');
const luaAckPath = path.join(logsDir, 'm6-pack-lua.ack.json');

const WINDOW = 'DemoMain';
const QUICK_WINDOW = 'DemoQuick';
const READY_TIMEOUT_MS = 420000;
const HEARTBEAT_MS = 4000;

// 验收夹具 id（TestRegisterFixture 注册，TestUnregister 清掉）
const FIXTURE_ARRAY_QUERY = 'test.array';
const FIXTURE_PLACEHOLDER_ACTION = 'test.placeholder';
const FIXTURE_FAIL_MACRO = 'test.failMacro';

const result = {
  hello: false,

  manifestAll: false,
  manifestSection: false,
  manifestDetail: false,
  manifestUnknownSection: false,
  describeQuery: false,
  describeAction: false,
  describeAlias: false,
  describeUnknown: false,

  queryCoreSession: false,
  queryCoreFlow: false,
  queryCoreLogs: false,
  queryCoreErrors: false,
  queryCoreConfig: false,
  queryPackGuide: false,
  queryAtSeq: false,
  queryUnknown: false,
  queryBadArgs: false,
  queryLimit: false,

  registerRejectsReserved: false,
  registerRejectsGm: false,
  registerRejectsBadSchema: false,
  registerRejectsMissingTitle: false,
  gmHiddenInManifest: false,

  aliasInObserve: false,
  aliasAct: false,
  aliasUnknown: false,

  invokeHandler: false,
  invokeHandlerBadArgs: false,
  invokeMacro: false,
  invokeMacroEmit: false,
  invokeMacroStopsOnFailure: false,
  invokeDryRun: false,
  invokeUnknown: false,
  invokePlaceholder: false,

  snapshotFlow: false,
  snapshotGameplay: false,
  snapshotHints: false,

  error: '',
  knownIssues: [],
};

const notes = [];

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

class Conn {
  constructor(url) {
    this.url = url;
    this.nextId = 1;
    this.pending = new Map();
    this.closed = false;
    this.ready = false;
    this.heartbeat = null;

    this.ws = new WebSocket(url);
    this.opened = new Promise((resolve, reject) => {
      this.ws.addEventListener('open', () => {
        // 桥要求首帧必须是 hello，所以 hello 成功前（markReady）不发心跳。
        this.heartbeat = setInterval(() => {
          if (this.closed || !this.ready) {
            return;
          }
          this.request('ping', {}).catch(() => {});
        }, HEARTBEAT_MS);
        resolve(this);
      });
      this.ws.addEventListener('error', () => reject(new Error('连接失败: ' + url)));
    });

    this.ws.addEventListener('message', (event) => this.#onMessage(event.data));
    this.ws.addEventListener('close', () => {
      this.closed = true;
      if (this.heartbeat) {
        clearInterval(this.heartbeat);
        this.heartbeat = null;
      }
      for (const [, entry] of this.pending) {
        entry.reject(new Error('连接已关闭'));
      }
      this.pending.clear();
    });
  }

  #onMessage(data) {
    const text = typeof data === 'string' ? data : Buffer.from(data).toString('utf8');
    let msg;
    try {
      msg = JSON.parse(text);
    } catch {
      notes.push('收到非 JSON 消息: ' + text.slice(0, 200));
      return;
    }

    if (msg && msg.id !== undefined && msg.id !== null && this.pending.has(msg.id)) {
      const entry = this.pending.get(msg.id);
      this.pending.delete(msg.id);
      entry.resolve(msg);
    }
  }

  request(method, params, timeoutMs = 20000) {
    const id = this.nextId++;
    const payload = JSON.stringify({ id, method, params });
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error('请求超时: ' + method));
      }, timeoutMs);

      this.pending.set(id, {
        resolve: (msg) => {
          clearTimeout(timer);
          resolve(msg);
        },
        reject: (err) => {
          clearTimeout(timer);
          reject(err);
        },
      });

      this.ws.send(payload);
    });
  }

  markReady() {
    this.ready = true;
  }

  async waitClosed(timeoutMs = 3000) {
    const deadline = Date.now() + timeoutMs;
    while (Date.now() < deadline) {
      if (this.closed) {
        return true;
      }
      await sleep(50);
    }
    return false;
  }

  close() {
    try {
      this.ws.close();
    } catch {
      // 忽略
    }
  }
}

function errorCode(msg) {
  return msg && msg.error && msg.error.data ? msg.error.data.code : null;
}

function errorMessage(msg) {
  return msg && msg.error ? msg.error.message : null;
}

/**
 * invoke 失败有两种形态：前置失败走 JSON-RPC error；
 * macro 中途失败走「result 回执里 ok=false + error」。两种都要能读到 code。
 */
function failureCode(msg) {
  if (msg && msg.error && msg.error.data && msg.error.data.code) {
    return msg.error.data.code;
  }
  if (msg && msg.result && msg.result.error && msg.result.error.code) {
    return msg.result.error.code;
  }
  return null;
}

function failureText(msg) {
  const parts = [];
  if (msg && msg.error) {
    parts.push(String(msg.error.message || ''));
    if (msg.error.data && msg.error.data.hint) {
      parts.push(String(msg.error.data.hint));
    }
  }
  if (msg && msg.result && msg.result.error) {
    parts.push(String(msg.result.error.message || ''));
    if (msg.result.error.hint) {
      parts.push(String(msg.result.error.hint));
    }
  }
  return parts.join(' | ');
}

// ------------------------------------------------------------------
// harness 文件通道
// ------------------------------------------------------------------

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
          notes.push(`lua ${luaPath}(${JSON.stringify(args).slice(0, 120)}) => ok=${ack.ok} ${ack.error || ''}`);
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
  // ack.ok 只代表「Lua 没抛异常」；guard() 会把内部错误包成 { ok:false, code, message }，
  // 所以还得看信封自己的 ok，否则会把失败当成功。
  if (!ack.json || ack.json.ok !== true) {
    const detail = ack.json ? `${ack.json.code}: ${ack.json.message}` : '无返回';
    throw new Error(`Lua 钩子 ${luaPath} 返回失败: ${detail}`);
  }
  return ack.json.data;
}

// ------------------------------------------------------------------
// 观察辅助
// ------------------------------------------------------------------

async function screenWindows(conn) {
  const res = await conn.request('observe', { view: 'screen' });
  return (res.result && res.result.windows) || [];
}

function hasWindow(windows, name) {
  return windows.some((w) => w && w.id === name);
}

async function waitWindow(conn, name, present, timeoutMs = 10000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const windows = await screenWindows(conn);
    if (hasWindow(windows, name) === present) {
      return true;
    }
    await sleep(200);
  }
  return false;
}

async function windowControls(conn, windowName = WINDOW) {
  const res = await conn.request('observe', { view: 'window', window: windowName });
  return (res.result && res.result.controls) || [];
}

/** 事件环里 gameplay.demo 事件按 data.tag 的计数。 */
async function demoCounts(conn) {
  const res = await conn.request('events', { since: 0, type: 'gameplay.demo', limit: 512 });
  const events = (res.result && res.result.events) || [];
  const counts = {};
  for (const ev of events) {
    const tag = ev && ev.data ? ev.data.tag : null;
    if (typeof tag === 'string') {
      counts[tag] = (counts[tag] || 0) + 1;
    }
  }
  return counts;
}

async function waitFor(fn, timeoutMs = 4000, stepMs = 150) {
  const deadline = Date.now() + timeoutMs;
  let last = null;
  while (Date.now() < deadline) {
    last = await fn();
    if (last) {
      return last;
    }
    await sleep(stepMs);
  }
  return last;
}

// ------------------------------------------------------------------
// 主流程
// ------------------------------------------------------------------

async function run(conn) {
  const hello = await conn.request('hello', {
    token: readJson(sessionPath).token,
    gapVersion: '1.0.0',
    client: 'pack-smoke',
  });
  result.hello = Boolean(
    hello.result && hello.result.gapVersion === '1.0.0' && hello.result.session.mode === 'editor',
  );
  if (result.hello) {
    conn.markReady();
  }
  notes.push('hello => ' + JSON.stringify(hello).slice(0, 400));

  // ----------------------------------------------------------------
  // manifest / describe
  // ----------------------------------------------------------------

  const manifestAll = await conn.request('manifest', { section: 'all' });
  notes.push('manifest(all) => ' + JSON.stringify(manifestAll).slice(0, 600));
  const mAll = manifestAll.result;
  result.manifestAll = Boolean(
    mAll &&
      Array.isArray(mAll.queries) &&
      Array.isArray(mAll.actions) &&
      Array.isArray(mAll.aliases) &&
      Array.isArray(mAll.playbooks) &&
      Array.isArray(mAll.events) &&
      mAll.queries.some((q) => q.id === 'core.session') &&
      mAll.queries.some((q) => q.id === 'lianlian.guide') &&
      mAll.actions.some((a) => a.id === 'lianlian.openQuick') &&
      mAll.actions.some((a) => a.id === 'lianlian.echo') &&
      mAll.aliases.some((a) => a.id === '@nav.quick') &&
      mAll.playbooks.some((p) => p.id === 'lianlian.demoTour') &&
      mAll.events.some((e) => e.id === 'gameplay.demo'),
  );

  const manifestQueries = await conn.request('manifest', { section: 'queries' });
  const mq = manifestQueries.result;
  result.manifestSection = Boolean(
    mq &&
      mq.section === 'queries' &&
      Array.isArray(mq.queries) &&
      mq.queries.length > 0 &&
      Array.isArray(mq.actions) &&
      mq.actions.length === 0 &&
      Array.isArray(mq.aliases) &&
      mq.aliases.length === 0,
  );

  const manifestDetail = await conn.request('manifest', { section: 'queries', detail: true });
  const md = manifestDetail.result;
  const logsEntry = md && Array.isArray(md.queries) ? md.queries.find((q) => q.id === 'core.logs') : null;
  const plainEntry =
    mAll && Array.isArray(mAll.queries) ? mAll.queries.find((q) => q.id === 'core.logs') : null;
  result.manifestDetail = Boolean(
    md &&
      md.detail === true &&
      logsEntry &&
      Array.isArray(logsEntry.params) &&
      logsEntry.params.length === 2 &&
      typeof logsEntry.result === 'string' &&
      plainEntry &&
      plainEntry.params === undefined,
  );
  notes.push('manifest detail core.logs => ' + JSON.stringify(logsEntry));

  const manifestBad = await conn.request('manifest', { section: 'nope' });
  result.manifestUnknownSection = errorCode(manifestBad) === 'INVALID_ARGS';

  const describeQuery = await conn.request('describe', { kind: 'query', id: 'core.logs' });
  notes.push('describe(query core.logs) => ' + JSON.stringify(describeQuery).slice(0, 400));
  const dq = describeQuery.result;
  result.describeQuery = Boolean(
    dq &&
      dq.id === 'core.logs' &&
      dq.kind === 'query' &&
      Array.isArray(dq.params) &&
      dq.params.map((p) => p.name).join(',') === 'limit,type' &&
      typeof dq.result === 'string',
  );

  const describeAction = await conn.request('describe', { kind: 'action', id: 'lianlian.openQuick' });
  notes.push('describe(action lianlian.openQuick) => ' + JSON.stringify(describeAction).slice(0, 500));
  const da = describeAction.result;
  result.describeAction = Boolean(
    da &&
      da.id === 'lianlian.openQuick' &&
      da.kind === 'action' &&
      da.risk === 'state_changing' &&
      da.execKind === 'macro' &&
      Array.isArray(da.steps) &&
      da.steps.length === 3 &&
      Array.isArray(da.params) &&
      da.params.length === 1 &&
      da.params[0].name === 'tag',
  );

  const describeAlias = await conn.request('describe', { kind: 'alias', id: '@nav.quick' });
  notes.push('describe(alias @nav.quick) => ' + JSON.stringify(describeAlias).slice(0, 300));
  const dal = describeAlias.result;
  result.describeAlias = Boolean(
    dal && dal.id === '@nav.quick' && dal.kind === 'alias' && dal.nodeId === 'DemoMain#Content/QuickBtn',
  );

  const describeUnknown = await conn.request('describe', { kind: 'query', id: 'nope.nope' });
  result.describeUnknown = errorCode(describeUnknown) === 'NODE_NOT_FOUND';

  // ----------------------------------------------------------------
  // query
  // ----------------------------------------------------------------

  const qSession = await conn.request('query', { id: 'core.session' });
  notes.push('query core.session => ' + JSON.stringify(qSession).slice(0, 500));
  const session = qSession.result && qSession.result.data;
  result.queryCoreSession = Boolean(
    session &&
      session.uiReady === true &&
      Array.isArray(session.windows) &&
      typeof session.windowCount === 'number' &&
      session.windows.some((w) => w.id === WINDOW && w.ready === true),
  );
  result.queryAtSeq = Boolean(
    qSession.result && typeof qSession.result.atSeq === 'number' && qSession.result.atSeq >= 0,
  );

  const qFlow = await conn.request('query', { id: 'core.flow' });
  notes.push('query core.flow => ' + JSON.stringify(qFlow).slice(0, 300));
  const flow = qFlow.result && qFlow.result.data;
  result.queryCoreFlow = Boolean(
    flow && flow.registered === true && flow.machine === 'window-stack' && typeof flow.state === 'string',
  );

  const qLogs = await conn.request('query', { id: 'core.logs', params: { limit: 5 } });
  notes.push('query core.logs => ' + JSON.stringify(qLogs).slice(0, 400));
  const logs = qLogs.result && qLogs.result.data;
  result.queryCoreLogs = Boolean(
    logs &&
      Array.isArray(logs.entries) &&
      logs.entries.length <= 5 &&
      typeof logs.total === 'number' &&
      typeof logs.capacity === 'number',
  );

  const qErrors = await conn.request('query', { id: 'core.errors' });
  notes.push('query core.errors => ' + JSON.stringify(qErrors).slice(0, 400));
  const errors = qErrors.result && qErrors.result.data;
  result.queryCoreErrors = Boolean(
    errors &&
      Array.isArray(errors.entries) &&
      errors.entries.length <= 1 &&
      'latest' in errors &&
      errors.stats !== undefined,
  );

  const qConfig = await conn.request('query', { id: 'core.config' });
  notes.push('query core.config => ' + JSON.stringify(qConfig).slice(0, 300));
  const config = qConfig.result && qConfig.result.data;
  result.queryCoreConfig = Boolean(
    config &&
      typeof config.available === 'boolean' &&
      'itemMd5' in config &&
      'functionOnConfig' in config,
  );

  const qGuide = await conn.request('query', { id: 'lianlian.guide' });
  notes.push('query lianlian.guide => ' + JSON.stringify(qGuide).slice(0, 400));
  const guide = qGuide.result && qGuide.result.data;
  result.queryPackGuide = Boolean(
    guide && typeof guide.available === 'boolean' && 'guideId' in guide && 'inGuide' in guide,
  );

  const qUnknown = await conn.request('query', { id: 'nope.nope' });
  notes.push('query unknown => ' + JSON.stringify(qUnknown).slice(0, 300));
  result.queryUnknown = errorCode(qUnknown) === 'NODE_NOT_FOUND';

  const qBad = await conn.request('query', { id: 'core.logs', params: { limit: 0 } });
  notes.push('query bad args => ' + JSON.stringify(qBad).slice(0, 300));
  result.queryBadArgs =
    errorCode(qBad) === 'INVALID_ARGS' && String(errorMessage(qBad) || '').includes('limit');

  // 数组分页：内建 core.* 全回对象，必须靠夹具给一个「data 是数组」的查询才验得到。
  await callLuaOk('GameAgent.TestRegisterFixture', ['arrayQuery', FIXTURE_ARRAY_QUERY]);
  const qPage1 = await conn.request('query', { id: FIXTURE_ARRAY_QUERY, limit: 10 });
  const qPage2 = await conn.request('query', { id: FIXTURE_ARRAY_QUERY, limit: 10, cursor: '10' });
  notes.push('query page1 => ' + JSON.stringify(qPage1).slice(0, 300));
  notes.push('query page2 => ' + JSON.stringify(qPage2).slice(0, 300));
  const p1 = qPage1.result;
  const p2 = qPage2.result;
  result.queryLimit = Boolean(
    p1 &&
      Array.isArray(p1.data) &&
      p1.data.length === 10 &&
      p1.data[0] === 1 &&
      p1.truncated &&
      p1.truncated.total === 500 &&
      p1.truncated.more === 'cursor=10' &&
      p2 &&
      Array.isArray(p2.data) &&
      p2.data.length === 10 &&
      p2.data[0] === 11,
  );
  await callLuaOk('GameAgent.TestUnregister', ['query', FIXTURE_ARRAY_QUERY]);

  // ----------------------------------------------------------------
  // 注册期校验（非法注册必须当场报错，不能等到调用才失败）
  // ----------------------------------------------------------------

  const reservedQuery = await callLua('GameAgent.TestRegister', [
    'query',
    JSON.stringify({ id: 'core.evil', title: '越权占 core 前缀' }),
  ]);
  const reservedAction = await callLua('GameAgent.TestRegister', [
    'action',
    JSON.stringify({ id: 'ui.evil', title: '越权占 ui 前缀' }),
  ]);
  notes.push('register reserved => ' + JSON.stringify([reservedQuery, reservedAction]));
  result.registerRejectsReserved = Boolean(
    reservedQuery &&
      reservedQuery.ok &&
      reservedQuery.json &&
      reservedQuery.json.data &&
      reservedQuery.json.data.accepted === false &&
      String(reservedQuery.json.data.error || '').includes('保留前缀') &&
      reservedAction &&
      reservedAction.json &&
      reservedAction.json.data &&
      reservedAction.json.data.accepted === false,
  );

  const gmReg = await callLua('GameAgent.TestRegister', [
    'query',
    JSON.stringify({ id: 'gm.cheat', title: '未开 gm 就想注册' }),
  ]);
  notes.push('register gm => ' + JSON.stringify(gmReg));
  result.registerRejectsGm = Boolean(
    gmReg &&
      gmReg.ok &&
      gmReg.json &&
      gmReg.json.data &&
      gmReg.json.data.accepted === false &&
      String(gmReg.json.data.error || '').includes('allowGm'),
  );

  const badSchema = await callLua('GameAgent.TestRegister', [
    'query',
    JSON.stringify({
      id: 'pack.badSchema',
      title: '非法 schema',
      params: { n: { type: 'bogus' } },
    }),
  ]);
  notes.push('register bad schema => ' + JSON.stringify(badSchema));
  result.registerRejectsBadSchema = Boolean(
    badSchema &&
      badSchema.ok &&
      badSchema.json &&
      badSchema.json.data &&
      badSchema.json.data.accepted === false &&
      String(badSchema.json.data.error || '').includes('params schema 非法'),
  );

  const noTitle = await callLua('GameAgent.TestRegister', [
    'query',
    JSON.stringify({ id: 'pack.noTitle' }),
  ]);
  notes.push('register no title => ' + JSON.stringify(noTitle));
  result.registerRejectsMissingTitle = Boolean(
    noTitle &&
      noTitle.ok &&
      noTitle.json &&
      noTitle.json.data &&
      noTitle.json.data.accepted === false &&
      String(noTitle.json.data.error || '').includes('title'),
  );

  const manifestAfter = await conn.request('manifest', { section: 'all' });
  const ma = manifestAfter.result;
  const allIds = ma
    ? []
        .concat(ma.queries || [], ma.actions || [], ma.aliases || [], ma.playbooks || [], ma.events || [])
        .map((e) => e.id)
    : [];
  const gmQuery = await conn.request('query', { id: 'gm.cheat' });
  result.gmHiddenInManifest = Boolean(
    ma &&
      ma.allowGm === false &&
      allIds.length > 0 &&
      !allIds.some((id) => typeof id === 'string' && id.startsWith('gm.')) &&
      errorCode(gmQuery) === 'POLICY_DENIED',
  );

  // ----------------------------------------------------------------
  // alias
  // ----------------------------------------------------------------

  const controls = await windowControls(conn);
  const quickControl = controls.find((c) => c.id === 'DemoMain#Content/QuickBtn');
  notes.push('quick control => ' + JSON.stringify(quickControl));
  result.aliasInObserve = Boolean(quickControl && quickControl.alias === '@nav.quick');

  const aliasUnknown = await conn.request('act', { verb: 'click', node: '@nav.__nope__' });
  notes.push('act unknown alias => ' + JSON.stringify(aliasUnknown).slice(0, 300));
  result.aliasUnknown = errorCode(aliasUnknown) === 'NODE_NOT_FOUND';

  // ----------------------------------------------------------------
  // 快照三段（flow / gameplay / hints）
  // ----------------------------------------------------------------

  const screen = await conn.request('observe', { view: 'screen' });
  const snap = screen.result;
  notes.push('screen flow/gameplay/hints => ' + JSON.stringify({
    flow: snap && snap.flow,
    gameplay: snap && snap.gameplay,
    hints: snap && snap.hints,
  }).slice(0, 500));

  result.snapshotFlow = Boolean(
    snap && snap.flow && snap.flow.machine === 'window-stack' && typeof snap.flow.state === 'string',
  );
  result.snapshotGameplay = Boolean(
    snap &&
      snap.gameplay &&
      snap.gameplay.pack === 'lianlian' &&
      typeof snap.gameplay.windowCount === 'number',
  );

  // Pack 的 hints 在本工程恒为空（引导是存根），「空数组」与「没接上提供者」长得一样，
  // 换探针证明快照的 hints 段确实走的是 Pack 的提供者。
  // 两次 observe 必须用不同的 detail：桥对 observe 有单槽节流缓存
  // （key = view/window/node/detail，100ms 内且事件环没新增就回缓存），
  // 同参数连着读两次只会拿到同一份快照，还原根本验不出来。
  // 前面那次 screen 用的是 detail=false，这里先切 true 再切回 false，
  // 两次都必然落在与缓存不同的 key 上，不依赖时序。
  const PROBE = 'm6-hints-probe';
  await callLuaOk('GameAgent.TestSwapHints', [PROBE]);
  const probed = await conn.request('observe', { view: 'screen', detail: true });
  const probedHints = probed.result && probed.result.hints;
  await callLuaOk('GameAgent.TestSwapHints', ['']);
  const restored = await conn.request('observe', { view: 'screen', detail: false });
  const restoredHints = restored.result && restored.result.hints;
  notes.push('hints probe => ' + JSON.stringify({ probedHints, restoredHints }).slice(0, 400));
  result.snapshotHints = Boolean(
    Array.isArray(probedHints) &&
      probedHints.some((h) => h && h.text === PROBE) &&
      Array.isArray(restoredHints) &&
      !restoredHints.some((h) => h && h.text === PROBE),
  );

  // ----------------------------------------------------------------
  // invoke：handler
  // ----------------------------------------------------------------

  const invokeUnknown = await conn.request('invoke', { id: 'lianlian.nope' });
  notes.push('invoke unknown => ' + JSON.stringify(invokeUnknown).slice(0, 300));
  result.invokeUnknown = failureCode(invokeUnknown) === 'NODE_NOT_FOUND';

  const echoBad = await conn.request('invoke', { id: 'lianlian.echo', params: {} });
  notes.push('invoke echo bad args => ' + JSON.stringify(echoBad).slice(0, 300));
  result.invokeHandlerBadArgs =
    failureCode(echoBad) === 'INVALID_ARGS' && String(failureText(echoBad)).includes('text');

  const echo = await conn.request('invoke', { id: 'lianlian.echo', params: { text: 'hello' } });
  notes.push('invoke echo => ' + JSON.stringify(echo).slice(0, 500));
  const echoReceipt = echo.result;
  result.invokeHandler = Boolean(
    echoReceipt &&
      echoReceipt.ok === true &&
      echoReceipt.tool === 'game_invoke' &&
      echoReceipt.actionId === 'lianlian.echo' &&
      echoReceipt.executed === true &&
      echoReceipt.bypassUi === true &&
      echoReceipt.risk === 'safe' &&
      echoReceipt.result &&
      echoReceipt.result.echoed === 'hello' &&
      echoReceipt.result.length === 5,
  );

  // ----------------------------------------------------------------
  // invoke：占位缺参数（必须在 Plan 阶段就报，不能把 {{x}} 当 nodeId 丢给桥）
  // ----------------------------------------------------------------

  await callLuaOk('GameAgent.TestRegisterFixture', ['placeholderAction', FIXTURE_PLACEHOLDER_ACTION]);
  const placeholder = await conn.request('invoke', { id: FIXTURE_PLACEHOLDER_ACTION });
  notes.push('invoke placeholder => ' + JSON.stringify(placeholder).slice(0, 400));
  result.invokePlaceholder =
    failureCode(placeholder) === 'INVALID_ARGS' &&
    String(failureText(placeholder)).includes('missingNode');
  await callLuaOk('GameAgent.TestUnregister', ['action', FIXTURE_PLACEHOLDER_ACTION]);

  // ----------------------------------------------------------------
  // invoke：dryRun（零注入）
  // ----------------------------------------------------------------

  const beforeDry = await demoCounts(conn);
  const dry = await conn.request('invoke', { id: 'lianlian.openQuick', params: { tag: 'dry' }, dryRun: true });
  notes.push('invoke dryRun => ' + JSON.stringify(dry).slice(0, 600));
  const dryReceipt = dry.result;
  const windowsAfterDry = await screenWindows(conn);
  const afterDry = await demoCounts(conn);
  result.invokeDryRun = Boolean(
    dryReceipt &&
      dryReceipt.dryRun === true &&
      dryReceipt.executed === false &&
      Array.isArray(dryReceipt.steps) &&
      dryReceipt.steps.length === 3 &&
      dryReceipt.steps.every((s) => s.ok === true) &&
      typeof dryReceipt.dryRunPlan === 'string' &&
      !hasWindow(windowsAfterDry, QUICK_WINDOW) &&
      JSON.stringify(beforeDry) === JSON.stringify(afterDry),
  );

  // ----------------------------------------------------------------
  // alias：真点一次（dryRun 之后，证明 @alias 能点中目标）
  // ----------------------------------------------------------------

  const aliasClick = await conn.request('act', { verb: 'click', node: '@nav.quick' }, 30000);
  notes.push('act @nav.quick => ' + JSON.stringify(aliasClick).slice(0, 400));
  const quickOpened = await waitWindow(conn, QUICK_WINDOW, true, 10000);
  result.aliasAct = Boolean(
    aliasClick.result &&
      aliasClick.result.executed === true &&
      aliasClick.result.actionId === 'ui.click' &&
      aliasClick.result.target &&
      aliasClick.result.target.alias === '@nav.quick' &&
      quickOpened,
  );

  // 复原：关掉快捷界面，让 DemoMain 回到栈顶（后面 macro 还要点它）。
  await callLuaOk('GameAgent.TestCloseWindow', [QUICK_WINDOW]);
  const closed = await waitWindow(conn, QUICK_WINDOW, false, 10000);
  if (!closed) {
    result.knownIssues.push('DemoQuick 关闭后仍留在窗口栈里，后续 macro 可能被遮挡');
  }
  await sleep(300);

  // ----------------------------------------------------------------
  // invoke：macro
  // ----------------------------------------------------------------

  const beforeMacro = await demoCounts(conn);
  const macro = await conn.request(
    'invoke',
    { id: 'lianlian.openQuick', params: { tag: 'm6-smoke' } },
    45000,
  );
  notes.push('invoke macro => ' + JSON.stringify(macro).slice(0, 900));
  const macroReceipt = macro.result;
  result.invokeMacro = Boolean(
    macroReceipt &&
      macroReceipt.ok === true &&
      macroReceipt.executed === true &&
      macroReceipt.dryRun === false &&
      macroReceipt.risk === 'state_changing' &&
      macroReceipt.bypassUi === false &&
      Array.isArray(macroReceipt.steps) &&
      macroReceipt.steps.length === 3 &&
      macroReceipt.steps.every((s) => s.ok === true) &&
      macroReceipt.steps.map((s) => s.kind).join(',') === 'ui.click,ui.wait,emit',
  );

  const afterMacro = await waitFor(async () => {
    const counts = await demoCounts(conn);
    return (counts['m6-smoke'] || 0) > (beforeMacro['m6-smoke'] || 0) ? counts : null;
  }, 5000);
  result.invokeMacroEmit = Boolean(afterMacro);

  // ----------------------------------------------------------------
  // invoke：失败即停
  // ----------------------------------------------------------------

  await callLuaOk('GameAgent.TestRegisterFixture', ['failMacro', FIXTURE_FAIL_MACRO]);
  const beforeFail = await demoCounts(conn);
  const failed = await conn.request('invoke', { id: FIXTURE_FAIL_MACRO }, 45000);
  notes.push('invoke failMacro => ' + JSON.stringify(failed).slice(0, 700));
  const failReceipt = failed.result;
  const afterFail = await demoCounts(conn);
  result.invokeMacroStopsOnFailure = Boolean(
    failReceipt &&
      failReceipt.ok === false &&
      failReceipt.executed === false &&
      Array.isArray(failReceipt.steps) &&
      failReceipt.steps.length === 1 &&
      failReceipt.steps[0].stepIndex === 0 &&
      failReceipt.steps[0].kind === 'ui.click' &&
      failReceipt.steps[0].ok === false &&
      failReceipt.steps[0].code === 'NODE_NOT_FOUND' &&
      failReceipt.error &&
      failReceipt.error.code === 'NODE_NOT_FOUND' &&
      (afterFail['should-not-run'] || 0) === (beforeFail['should-not-run'] || 0),
  );
  await callLuaOk('GameAgent.TestUnregister', ['action', FIXTURE_FAIL_MACRO]);
}

async function main() {
  if (typeof WebSocket === 'undefined') {
    throw new Error('当前 Node 没有全局 WebSocket，需要 Node ≥ 22');
  }

  if (!(await waitForFile(readyPath, READY_TIMEOUT_MS))) {
    throw new Error('等待桥就绪标记超时: ' + readyPath);
  }

  const session = readJson(sessionPath);
  const url = `ws://127.0.0.1:${session.port}`;
  notes.push(`连接 ${url}（gameId=${session.gameId} gapVersion=${session.gapVersion}）`);

  const conn = new Conn(url);
  await conn.opened;
  try {
    await run(conn);
  } finally {
    conn.close();
    await conn.waitClosed(3000);
  }
}

main()
  .catch((e) => {
    result.error = String((e && e.message) || e);
  })
  .finally(() => {
    fs.mkdirSync(logsDir, { recursive: true });
    fs.writeFileSync(outPath, JSON.stringify({ ...result, notes }, null, 2), 'utf8');

    const ok = Object.entries(result)
      .filter(([k]) => k !== 'error' && k !== 'knownIssues')
      .every(([, v]) => v === true);

    console.log(ok ? 'PACK_SMOKE=PASS' : 'PACK_SMOKE=FAIL');
    process.exit(0);
  });
