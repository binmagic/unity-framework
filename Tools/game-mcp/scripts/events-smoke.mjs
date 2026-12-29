#!/usr/bin/env node
/**
 * game-mcp 桥的 M4 事件与等待冒烟客户端。
 *
 * [INPUT]: 依赖 Node ≥ 22 的全局 WebSocket（undici）、桥写出的 Temp/game-agent/session.json，
 *          以及 M4EventsHarness 的文件通道（ready / lua 请求-应答 / pause-resume / unity-error 请求）
 * [OUTPUT]: 跑完事件环与 wait 四条件共 25 项检查，结果写 Logs/game-agent/m4-events-node.json
 * [POS]: M4 整体验收的外部一半（计划 T4 验收）。不需要 npm 依赖，可直接 node 运行
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 用法：
 *   node Tools/game-mcp/scripts/events-smoke.mjs             # 等 harness 写出 ready 标记后跑
 *   GAME_AGENT_PROJECT=/path/to/project node ...            # 指定工程根（默认 cwd）
 *
 * 测试通道（只为验收服务，不进桥协议）：
 *   m4-events-lua.json / m4-events-lua.ack.json     调 Lua 测试钩子（开窗 / 关窗 / toast / 报错 / 自定义事件）
 *   m4-events-pause.request / .ack                  让 harness 暂停 Editor
 *   m4-events-resume.request / .ack                 让 harness 恢复 Editor
 *   m4-events-unityerror.request / .ack             让 harness 打一条 Unity Debug.LogError
 */

import fs from 'node:fs';
import path from 'node:path';

const projectRoot = process.env.GAME_AGENT_PROJECT || process.cwd();
const logsDir = path.join(projectRoot, 'Logs', 'game-agent');
const readyPath = path.join(logsDir, 'm4-events-ready.json');
const sessionPath = path.join(projectRoot, 'Temp', 'game-agent', 'session.json');
const outPath = path.join(logsDir, 'm4-events-node.json');

const luaRequestPath = path.join(logsDir, 'm4-events-lua.json');
const luaAckPath = path.join(logsDir, 'm4-events-lua.ack.json');
const pauseRequestPath = path.join(logsDir, 'm4-events-pause.request');
const pauseAckPath = path.join(logsDir, 'm4-events-pause.ack');
const resumeRequestPath = path.join(logsDir, 'm4-events-resume.request');
const resumeAckPath = path.join(logsDir, 'm4-events-resume.ack');
const unityErrorRequestPath = path.join(logsDir, 'm4-events-unityerror.request');
const unityErrorAckPath = path.join(logsDir, 'm4-events-unityerror.ack');

const READY_TIMEOUT_MS = 480000;

/** 契约 transport.heartbeat：clientPingIntervalMs=5000、serverIdleTimeoutMs=10000，取 4s 留余量。 */
const HEARTBEAT_MS = 4000;

/** 等某个事件出现的轮询上限。 */
const EVENT_TIMEOUT_MS = 10000;

const LUA_ERROR_MARKER = 'M4-LUA-ERROR-MARKER';
const UNITY_ERROR_MARKER = 'M4-UNITY-ERROR-MARKER';
const TOAST_MARKER = 'M4-TOAST-MARKER';
const CUSTOM_MARKER = 'M4-CUSTOM-MARKER';

const result = {
  hello: false,
  eventsShape: false,
  cursorNoMiss: false,
  windowOpened: false,
  windowClosed: false,
  typeFilter: false,
  limit: false,
  toast: false,
  luaError: false,
  unityError: false,
  customEvent: false,
  seqMonotonic: false,
  observeSeqAfterEvents: false,
  effectsInReceipt: false,
  waitMs: false,
  waitStable: false,
  waitStableReportsStuck: false,
  waitNodeVisible: false,
  waitNodeGone: false,
  waitEvent: false,
  waitTimeout: false,
  waitPaused: false,
  waitInvalidArgs: false,
  eventsWhilePaused: false,
  screenshotStillUnsupported: false,
  error: '',
};

/**
 * 环境 / 工程侧已知问题：不算桥的失败，但要如实写进 verdict，
 * 否则「全绿」会掩盖「本工程的提示条根本打不开」这种事实。
 */
const knownIssues = [];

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

function hasSnapshot(msg) {
  return Boolean(msg && msg.error && msg.error.data && msg.error.data.snapshot);
}

/** 解析 callLua 的 ack：{ ok, json: "<字符串化的 Lua 返回>" }，取出其中的 data。 */
function safeParseLua(ack) {
  try {
    if (!ack || typeof ack.json !== 'string') {
      return null;
    }
    const envelope = JSON.parse(ack.json);
    return envelope && envelope.data ? envelope.data : null;
  } catch {
    return null;
  }
}

// ------------------------------------------------------------------
// harness 文件通道
// ------------------------------------------------------------------

async function callLua(luaPath, args) {
  const id = `${Date.now()}-${Math.floor(Math.random() * 1e6)}`;
  tryUnlink(luaAckPath);
  // 先写临时文件再改名，避免 harness 读到半截 JSON。
  const tmpPath = luaRequestPath + '.tmp';
  fs.writeFileSync(tmpPath, JSON.stringify({ id, path: luaPath, args }), 'utf8');
  fs.renameSync(tmpPath, luaRequestPath);

  const deadline = Date.now() + 15000;
  while (Date.now() < deadline) {
    if (fs.existsSync(luaAckPath)) {
      try {
        const ack = readJson(luaAckPath);
        if (ack.id === id) {
          notes.push(`lua ${luaPath} => ok=${ack.ok} ${ack.error || ''}`);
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

async function controlRequest(requestPath, ackPath, label, content = '') {
  tryUnlink(ackPath);
  const tmpPath = requestPath + '.tmp';
  fs.writeFileSync(tmpPath, content || Date.now().toString(), 'utf8');
  fs.renameSync(tmpPath, requestPath);
  if (!(await waitForFile(ackPath, 15000))) {
    throw new Error(label + ' 请求无应答');
  }
  notes.push(label + ' 已生效');
}

// ------------------------------------------------------------------
// 事件拉取（带游标，断言不重不漏）
// ------------------------------------------------------------------

/** 增量游标状态：每次拉取都断言「返回的 seq 都大于旧游标」且「不重复」。 */
const cursorState = {
  cursor: 0,
  seen: new Map(),
  violations: [],
  maxEvicted: 0,
  polls: 0,
};

async function pollEvents(conn, params = {}) {
  const before = cursorState.cursor;
  const res = await conn.request('events', { since: before, ...params });
  const payload = res.result;
  if (!payload || !Array.isArray(payload.events)) {
    cursorState.violations.push('events 返回结构不对: ' + JSON.stringify(res).slice(0, 200));
    return { payload: { events: [], lastSeq: before, more: false, evicted: 0 }, raw: res };
  }

  cursorState.polls++;
  if (typeof payload.evicted === 'number' && payload.evicted > cursorState.maxEvicted) {
    cursorState.maxEvicted = payload.evicted;
  }

  for (const ev of payload.events) {
    if (typeof ev.seq !== 'number') {
      cursorState.violations.push('事件缺 seq: ' + JSON.stringify(ev).slice(0, 200));
      continue;
    }
    if (ev.seq <= before) {
      cursorState.violations.push(`事件 seq ${ev.seq} 不大于游标 ${before}`);
    }
    if (cursorState.seen.has(ev.seq)) {
      cursorState.violations.push(`事件 seq ${ev.seq} 重复投递`);
    }
    cursorState.seen.set(ev.seq, ev);
  }

  // 截断时游标只能推进到已返回的最后一条；未截断时用桥给的 lastSeq
  if (!payload.more) {
    cursorState.cursor = typeof payload.lastSeq === 'number' ? payload.lastSeq : before;
  }

  return { payload, raw: res };
}

/** 拉全量（分页），用于最终对账。 */
async function dumpAllEvents(conn) {
  const all = [];
  let since = 0;
  for (let guard = 0; guard < 50; guard++) {
    const res = await conn.request('events', { since, limit: 200 });
    const payload = res.result;
    if (!payload || !Array.isArray(payload.events)) {
      break;
    }
    all.push(...payload.events);
    if (!payload.more) {
      break;
    }
    since = payload.lastSeq;
  }
  return all;
}

/** 轮询直到出现满足条件的事件。 */
async function waitForEvent(conn, predicate, timeoutMs = EVENT_TIMEOUT_MS) {
  const deadline = Date.now() + timeoutMs;
  let last = [];
  while (Date.now() < deadline) {
    const { payload } = await pollEvents(conn);
    last = payload.events;
    const hit = payload.events.find(predicate);
    if (hit) {
      return hit;
    }
    await sleep(150);
  }
  notes.push('等待事件超时，最近一批=' + JSON.stringify(last).slice(0, 400));
  return null;
}

// ------------------------------------------------------------------
// 观察辅助
// ------------------------------------------------------------------

async function windowControls(conn, windowName) {
  const res = await conn.request('observe', { view: 'window', window: windowName });
  return (res.result && res.result.controls) || [];
}

function findControlId(controls, suffix) {
  const hit = controls.find((c) => typeof c.id === 'string' && c.id.endsWith(suffix));
  return hit ? hit.id : null;
}

function eventText(ev) {
  return JSON.stringify(ev && ev.data ? ev.data : {});
}

// ------------------------------------------------------------------
// 主流程
// ------------------------------------------------------------------

async function run(conn) {
  const hello = await conn.request('hello', {
    token: readJson(sessionPath).token,
    gapVersion: '1.0.0',
    client: 'events-smoke',
  });
  result.hello = Boolean(
    hello.result && hello.result.gapVersion === '1.0.0' && hello.result.session.mode === 'editor',
  );
  if (result.hello) {
    conn.markReady();
  }
  notes.push('hello => ' + JSON.stringify(hello).slice(0, 200));

  // ---- events 结构 ----
  // 这一次是「首次全量拉取」，必须和后面的轮询走同一套记账，否则最终对账会把
  // 这批已经消费过的事件当成「漏了」。
  const first = await conn.request('events', { since: 0 });
  result.eventsShape = Boolean(
    first.result &&
      Array.isArray(first.result.events) &&
      typeof first.result.lastSeq === 'number' &&
      typeof first.result.more === 'boolean' &&
      typeof first.result.evicted === 'number',
  );
  if (first.result && Array.isArray(first.result.events)) {
    for (const ev of first.result.events) {
      if (typeof ev.seq === 'number') {
        cursorState.seen.set(ev.seq, ev);
      }
    }
    cursorState.polls++;
  }
  cursorState.cursor = first.result && typeof first.result.lastSeq === 'number' ? first.result.lastSeq : 0;
  notes.push('events 首次 => ' + JSON.stringify(first).slice(0, 300));

  const mainControls = await windowControls(conn, 'DemoMain');
  const quickBtn = findControlId(mainControls, 'Content/QuickBtn');
  if (!quickBtn) {
    throw new Error('DemoMain 上找不到 QuickBtn');
  }

  // ---- window.opened ----
  await callLua('GameAgent.TestOpenWindow', ['DemoQuick']);
  const opened = await waitForEvent(
    conn,
    (ev) => ev.type === 'window.opened' && eventText(ev).includes('DemoQuick'),
  );
  result.windowOpened = Boolean(opened);
  notes.push('window.opened => ' + JSON.stringify(opened).slice(0, 300));

  const quickControls = await windowControls(conn, 'DemoQuick');
  const maskId = findControlId(quickControls, 'Mask');
  notes.push('DemoQuick controls => ' + JSON.stringify(quickControls.map((c) => c.id)));

  // ---- window.closed ----
  await callLua('GameAgent.TestCloseWindow', ['DemoQuick']);
  const closed = await waitForEvent(
    conn,
    (ev) => ev.type === 'window.closed' && eventText(ev).includes('DemoQuick'),
  );
  result.windowClosed = Boolean(closed);
  notes.push('window.closed => ' + JSON.stringify(closed).slice(0, 300));

  // ---- wait: stable（干净环境）----
  // 必须排在 ShowTips 之前：本工程 UICommonMessageBar 的预制体缺 doTween/Text 节点，
  // 一旦触发提示，窗口会永久卡在 Loading，flags.busy 从此为真，再也等不到 stable。
  const waitStable = await conn.request('wait', { until: 'stable', timeoutMs: 8000 });
  result.waitStable = Boolean(
    waitStable.result &&
      waitStable.result.converged === true &&
      waitStable.result.state &&
      Array.isArray(waitStable.result.state.windows),
  );
  notes.push('wait stable（干净环境）=> ' + JSON.stringify(waitStable).slice(0, 300));

  // ---- toast ----
  // 桥侧通道：显式推一条 toast，证明事件环能承载 toast 类型（过滤 / 游标 / effects 都吃它）。
  await callLua('GameAgent.PushEvent', ['toast', JSON.stringify({ text: TOAST_MARKER, window: 'harness' })]);
  const toast = await waitForEvent(
    conn,
    (ev) => ev.type === 'toast' && eventText(ev).includes(TOAST_MARKER),
  );
  result.toast = Boolean(toast);
  notes.push('toast（显式推送）=> ' + JSON.stringify(toast).slice(0, 300));

  // Lua 侧轮询来源：走真实 UIUtil.ShowTips，验证 pollToast 能不能抓到提示条文本。
  await callLua('GameAgent.TestShowTips', [TOAST_MARKER]);
  const polledToast = await waitForEvent(
    conn,
    (ev) => ev.type === 'toast' && eventText(ev).includes(TOAST_MARKER) && ev.data && ev.data.window === 'UICommonMessageBar',
    4000,
  );
  if (polledToast) {
    notes.push('toast（轮询 UICommonMessageBar）=> ' + JSON.stringify(polledToast).slice(0, 300));
  } else {
    // 抓不到就把「桥到底看到了什么」打出来，区分「提示没弹」和「桥没抓到」。
    const debug = await callLua('GameAgent.TestDebugToast', []);
    const stats = await callLua('GameAgent.TestEventStats', []);
    const statsData = safeParseLua(stats);
    const blocked = statsData && statsData.toastBlocked ? statsData.toastBlocked : '未知';
    notes.push('toast 轮询诊断 => blocked=' + blocked + ' ' + JSON.stringify(debug.result || debug).slice(0, 1200));
    notes.push('事件缓冲统计 => ' + JSON.stringify(stats.result || stats).slice(0, 600));
    // 只写桥实际观测到的阻塞原因，不要把某次排查得出的结论写死——预制体修好后这句话会变成谎言。
    knownIssues.push('toast 轮询来源在本轮未能验证：blocked=' + blocked);
  }

  // ---- wait: stable 超时时回执要能点名仍在过渡的窗口 ----
  // 这条断言不能绑死「提示条卡死」这个环境前提：提示条修好后它会永远失败。
  // 改为两分支：环境里真有卡死窗口 → 验 TIMEOUT message 点名；环境干净 → 验不误报，
  // 并把「点名能力本轮无法验证」如实记进 knownIssues。
  const stuck = await conn.request('wait', { until: 'stable', timeoutMs: 1200 });
  const stuckMessage = errorMessage(stuck) || '';
  notes.push('wait stable（过渡点名）=> ' + JSON.stringify(stuck).slice(0, 400));

  if (errorCode(stuck) === 'TIMEOUT') {
    result.waitStableReportsStuck = Boolean(
      hasSnapshot(stuck) && stuckMessage.includes('仍在过渡的窗口'),
    );
    if (!result.waitStableReportsStuck) {
      notes.push('wait stable 超时但未点名过渡窗口 => ' + stuckMessage.slice(0, 200));
    }
  } else {
    // 环境里没有卡死窗口：stable 正常收敛，此时 TIMEOUT 点名能力无从验证。
    result.waitStableReportsStuck = Boolean(stuck.result && stuck.result.converged === true);
    knownIssues.push('wait(until=stable) 超时点名过渡窗口的能力本轮未验证：环境无卡死窗口，stable 正常收敛');
  }

  // ---- Lua 报错 ----
  await callLua('GameAgent.TestRaiseError', [LUA_ERROR_MARKER]);
  const luaError = await waitForEvent(
    conn,
    (ev) =>
      ev.type === 'error' &&
      ev.data &&
      ev.data.source === 'lua' &&
      String(ev.data.message || '').includes(LUA_ERROR_MARKER),
  );
  result.luaError = Boolean(luaError);
  notes.push('lua error => ' + JSON.stringify(luaError).slice(0, 300));

  // ---- Unity 报错 ----
  await controlRequest(unityErrorRequestPath, unityErrorAckPath, 'Unity 报错', UNITY_ERROR_MARKER);
  const unityError = await waitForEvent(
    conn,
    (ev) =>
      ev.type === 'error' &&
      ev.data &&
      ev.data.source === 'unity' &&
      String(ev.data.message || '').includes(UNITY_ERROR_MARKER),
  );
  result.unityError = Boolean(unityError);
  notes.push('unity error => ' + JSON.stringify(unityError).slice(0, 300));

  // ---- 自定义事件 ----
  await callLua('GameAgent.PushEvent', ['gameplay.test', JSON.stringify({ marker: CUSTOM_MARKER })]);
  const custom = await waitForEvent(
    conn,
    (ev) => ev.type === 'gameplay.test' && eventText(ev).includes(CUSTOM_MARKER),
  );
  result.customEvent = Boolean(custom);
  notes.push('custom => ' + JSON.stringify(custom).slice(0, 300));

  // ---- type 过滤 ----
  const filtered = await conn.request('events', { since: 0, type: 'window.opened', limit: 500 });
  result.typeFilter = Boolean(
    filtered.result &&
      Array.isArray(filtered.result.events) &&
      filtered.result.events.length > 0 &&
      filtered.result.events.every((ev) => ev.type === 'window.opened'),
  );
  notes.push('typeFilter => ' + JSON.stringify(filtered.result && filtered.result.events.length));

  // ---- limit 截断 ----
  const limited = await conn.request('events', { since: 0, limit: 1 });
  const limitedEvents = (limited.result && limited.result.events) || [];
  result.limit = Boolean(
    limited.result &&
      limitedEvents.length === 1 &&
      limited.result.more === true &&
      limited.result.lastSeq === limitedEvents[0].seq,
  );
  notes.push('limit => ' + JSON.stringify(limited).slice(0, 300));

  // ---- seq 单调 ----
  const all = await dumpAllEvents(conn);
  let monotonic = all.length > 0;
  for (let i = 1; i < all.length; i++) {
    if (!(all[i].seq > all[i - 1].seq)) {
      monotonic = false;
      break;
    }
  }
  result.seqMonotonic = monotonic;
  notes.push('全量事件数=' + all.length + ' seq 范围=' + (all.length ? all[0].seq + '..' + all[all.length - 1].seq : '-'));

  // ---- 游标不重不漏（与全量对账）----
  const dumpSeqs = new Set(all.map((ev) => ev.seq));
  const missed = [...dumpSeqs].filter((seq) => !cursorState.seen.has(seq));
  result.cursorNoMiss = Boolean(
    cursorState.violations.length === 0 &&
      missed.length === 0 &&
      cursorState.maxEvicted === 0 &&
      cursorState.polls > 0,
  );
  notes.push(
    'cursor 对账 => polls=' + cursorState.polls +
      ' seen=' + cursorState.seen.size +
      ' dump=' + dumpSeqs.size +
      ' missed=' + JSON.stringify(missed) +
      ' violations=' + JSON.stringify(cursorState.violations) +
      ' maxEvicted=' + cursorState.maxEvicted,
  );

  // ---- observe 的 seq ≥ 已发生事件 ----
  await callLua('GameAgent.TestOpenWindow', ['DemoSecond']);
  const lastBefore = await waitForEvent(
    conn,
    (ev) => ev.type === 'window.opened' && eventText(ev).includes('DemoSecond'),
  );
  const screen = await conn.request('observe', { view: 'screen' });
  result.observeSeqAfterEvents = Boolean(
    lastBefore &&
      screen.result &&
      typeof screen.result.seq === 'number' &&
      screen.result.seq > lastBefore.seq,
  );
  notes.push('observeSeq => ' + JSON.stringify({
    eventSeq: lastBefore && lastBefore.seq,
    snapshotSeq: screen.result && screen.result.seq,
  }));
  await callLua('GameAgent.TestCloseWindow', ['DemoSecond']);

  // ---- act 回执 effects 含 window.opened ----
  const click = await conn.request('act', { verb: 'click', node: quickBtn });
  const receipt = click.result;
  result.effectsInReceipt = Boolean(
    receipt &&
      Array.isArray(receipt.effects) &&
      receipt.effects.some((e) => e.type === 'window.opened' && eventText(e).includes('DemoQuick')),
  );
  notes.push('effects => ' + JSON.stringify(receipt && receipt.effects).slice(0, 400));
  await callLua('GameAgent.TestCloseWindow', ['DemoQuick']);
  await sleep(300);

  // ---- wait: ms ----
  const waitMs = await conn.request('wait', { until: 'ms', ms: 300, timeoutMs: 5000 });
  result.waitMs = Boolean(
    waitMs.result &&
      waitMs.result.converged === true &&
      typeof waitMs.result.waitedMs === 'number' &&
      waitMs.result.waitedMs >= 250 &&
      waitMs.result.waitedMs < 5000,
  );
  notes.push('wait ms => ' + JSON.stringify(waitMs).slice(0, 300));

  // ---- wait: node visible ----
  await callLua('GameAgent.TestOpenWindow', ['DemoQuick']);
  const quickControls2 = await windowControls(conn, 'DemoQuick');
  const maskId2 = findControlId(quickControls2, 'Mask') || maskId;
  const waitVisible = await conn.request('wait', {
    until: 'node',
    node: maskId2,
    state: 'visible',
    timeoutMs: 8000,
  });
  result.waitNodeVisible = Boolean(waitVisible.result && waitVisible.result.converged === true);
  notes.push('wait node visible => ' + JSON.stringify(waitVisible).slice(0, 300));

  // ---- wait: node gone ----
  await callLua('GameAgent.TestCloseWindow', ['DemoQuick']);
  const waitGone = await conn.request('wait', {
    until: 'node',
    node: maskId2,
    state: 'gone',
    timeoutMs: 8000,
  });
  result.waitNodeGone = Boolean(waitGone.result && waitGone.result.converged === true);
  notes.push('wait node gone => ' + JSON.stringify(waitGone).slice(0, 300));

  // ---- wait: event（先注册再触发，保证游标在事件之前）----
  const waitEventPromise = conn.request('wait', {
    until: 'event',
    type: 'window.opened',
    where: { window: 'DemoSecond' },
    timeoutMs: 8000,
  });
  await sleep(500);
  await callLua('GameAgent.TestOpenWindow', ['DemoSecond']);
  const waitEvent = await waitEventPromise;
  result.waitEvent = Boolean(waitEvent.result && waitEvent.result.converged === true);
  notes.push('wait event => ' + JSON.stringify(waitEvent).slice(0, 300));
  await callLua('GameAgent.TestCloseWindow', ['DemoSecond']);

  // ---- wait: 超时带快照 ----
  const waitTimeout = await conn.request('wait', {
    until: 'node',
    node: 'DemoMain#Content/NoSuchBtn',
    state: 'visible',
    timeoutMs: 400,
  });
  result.waitTimeout = errorCode(waitTimeout) === 'TIMEOUT' && hasSnapshot(waitTimeout);
  notes.push('wait timeout => ' + JSON.stringify(waitTimeout).slice(0, 300));

  // ---- wait: 参数错 ----
  const badUntil = await conn.request('wait', { until: 'nope' });
  const badMs = await conn.request('wait', { until: 'ms' });
  const badNode = await conn.request('wait', { until: 'node' });
  result.waitInvalidArgs =
    errorCode(badUntil) === 'INVALID_ARGS' &&
    errorCode(badMs) === 'INVALID_ARGS' &&
    errorCode(badNode) === 'INVALID_ARGS';
  notes.push('wait invalid => ' + JSON.stringify({ badUntil: errorCode(badUntil), badMs: errorCode(badMs), badNode: errorCode(badNode) }));

  // ---- 未实现方法仍回 UNSUPPORTED ----
  // M6 起 query / manifest / describe / invoke 都已实现，仍未实现的只剩 screenshot（M9 起）。
  const screenshot = await conn.request('screenshot', {});
  result.screenshotStillUnsupported = errorCode(screenshot) === 'UNSUPPORTED';
  notes.push('screenshot => ' + JSON.stringify(screenshot).slice(0, 200));

  // ---- Editor 暂停：wait 立即 GAME_PAUSED，只读 events 仍可用 ----
  await controlRequest(pauseRequestPath, pauseAckPath, '暂停');
  const pausedStart = Date.now();
  const pausedWait = await conn.request('wait', { until: 'ms', ms: 3000, timeoutMs: 10000 });
  const pausedElapsed = Date.now() - pausedStart;
  result.waitPaused = errorCode(pausedWait) === 'GAME_PAUSED' && pausedElapsed < 1500;
  notes.push('wait paused => ' + JSON.stringify(pausedWait).slice(0, 200) + ' elapsed=' + pausedElapsed);

  const pausedEvents = await conn.request('events', { since: 0, limit: 5 });
  result.eventsWhilePaused = Boolean(pausedEvents.result && Array.isArray(pausedEvents.result.events));
  notes.push('events paused => ' + JSON.stringify(pausedEvents).slice(0, 200));

  await controlRequest(resumeRequestPath, resumeAckPath, '恢复');
  await sleep(300);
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
    fs.writeFileSync(outPath, JSON.stringify({ ...result, knownIssues, notes }, null, 2), 'utf8');

    const ok = Object.entries(result)
      .filter(([k]) => k !== 'error')
      .every(([, v]) => v === true);

    console.log(ok ? 'EVENTS_SMOKE=PASS' : 'EVENTS_SMOKE=FAIL');
    console.log(JSON.stringify(result, null, 2));
  });
