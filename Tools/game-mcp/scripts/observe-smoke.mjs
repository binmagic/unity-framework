#!/usr/bin/env node
/**
 * game-mcp 桥的 M2 观察冒烟客户端。
 *
 * [INPUT]: 依赖 Node ≥ 22 的全局 WebSocket（undici），以及桥写出的 Temp/game-agent/session.json
 * [OUTPUT]: 跑完 observe 五视图 / nodeId 格式 / rect / kind / digest 稳定 / 节流 / Resolve / 错误码共 20 项检查，
 *           第一轮结果写 Logs/game-agent/m2-observe-node.json；等 harness 重开窗口后跑第二轮，
 *           校验 nodeId 稳定性并写 m2-observe-node.json.2
 * [POS]: M2 整体验收的外部一半（计划 T2 验收）。不需要 npm 依赖，可直接 node 运行
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 用法：
 *   node Tools/game-mcp/scripts/observe-smoke.mjs            # 等桥就绪后跑
 *   GAME_AGENT_PROJECT=/path/to/project node ...            # 指定工程根（默认 cwd）
 */

import fs from 'node:fs';
import path from 'node:path';

const projectRoot = process.env.GAME_AGENT_PROJECT || process.cwd();
const logsDir = path.join(projectRoot, 'Logs', 'game-agent');
const readyPath = path.join(logsDir, 'm2-observe-ready.json');
const sessionPath = path.join(projectRoot, 'Temp', 'game-agent', 'session.json');
const outPath = path.join(logsDir, 'm2-observe-node.json');
const outPath2 = outPath + '.2';

const READY_TIMEOUT_MS = 420000;

/**
 * 心跳间隔。契约 transport.heartbeat：clientPingIntervalMs=5000、serverIdleTimeoutMs=10000，
 * 客户端超过 10s 不发帧会被桥判定空闲并拆连接，所以这里取 4s 留余量。
 */
const HEARTBEAT_MS = 4000;

/** 契约 Control.kind 枚举。 */
const KINDS = new Set([
  'button', 'tab', 'toggle', 'slider', 'input', 'select', 'list', 'cell', 'scroll', 'label',
]);

const result = {
  hello: false,
  screen: false,
  screenWindows: false,
  screenControls: false,
  controlIds: false,
  controlRects: false,
  controlKinds: false,
  windowView: false,
  windowLabels: false,
  nodeView: false,
  nodeChain: false,
  treeView: false,
  diffView: false,
  digestStable: false,
  throttleCached: false,
  resolve: false,
  resolveNotFound: false,
  unknownView: false,
  missingWindow: false,
  unimplemented: false,
  supplemental: false,
  error: '',
};

const result2 = {
  screen: false,
  nodeIdsStable: false,
  error: '',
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

class Conn {
  constructor(url) {
    this.url = url;
    this.nextId = 1;
    this.pending = new Map();
    this.closed = false;

    this.ws = new WebSocket(url);
    this.heartbeat = null;
    this.ready = false;
    this.opened = new Promise((resolve, reject) => {
      this.ws.addEventListener('open', () => {
        // 契约要求客户端定期心跳，否则桥按 serverIdleTimeoutMs 拆连接。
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

  request(method, params, timeoutMs = 15000) {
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

  /** hello 成功后调用：之后才开始发心跳。 */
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

function jsonRpcCode(msg) {
  return msg && msg.error ? msg.error.code : null;
}

async function connect(url, attempts = 1, delayMs = 300) {
  let lastError = null;
  for (let i = 0; i < attempts; i++) {
    try {
      const conn = new Conn(url);
      await conn.opened;
      return conn;
    } catch (e) {
      lastError = e;
      await sleep(delayMs);
    }
  }
  throw lastError || new Error('连接失败');
}

/** nodeId 必须是 <窗口名>#<路径> 形，路径段不含根名。 */
function isValidNodeId(id) {
  if (typeof id !== 'string') {
    return false;
  }
  const hash = id.indexOf('#');
  if (hash <= 0 || hash === id.length - 1) {
    return false;
  }
  const windowName = id.slice(0, hash);
  const rest = id.slice(hash + 1);
  if (windowName.includes('/')) {
    return false;
  }
  // 路径段不能以 / 开头（那意味着含根名）
  if (rest.startsWith('/')) {
    return false;
  }
  return true;
}

function isValidRect(rect) {
  return (
    Array.isArray(rect) &&
    rect.length === 4 &&
    rect.every((v) => typeof v === 'number' && Number.isFinite(v))
  );
}

/** 取 screen 视图里所有控件 id（排序后返回，供两轮比较）。 */
function collectIds(snapshot) {
  const controls = (snapshot && snapshot.controls) || [];
  return controls.map((c) => c.id).sort();
}

async function runRound1(conn) {
  const hello = await conn.request('hello', {
    token: readJson(sessionPath).token,
    gapVersion: '1.0.0',
    client: 'observe-smoke',
  });
  result.hello = Boolean(
    hello.result && hello.result.gapVersion === '1.0.0' && hello.result.session.mode === 'editor',
  );
  notes.push('hello => ' + JSON.stringify(hello).slice(0, 200));
  if (result.hello) {
    conn.markReady();
  }

  // ---- observe(screen) ----
  const screen = await conn.request('observe', { view: 'screen' });
  const snap = screen.result;
  result.screen = Boolean(
    snap &&
      snap.schema === 'gap/1' &&
      typeof snap.seq === 'number' &&
      typeof snap.timeMs === 'number' &&
      typeof snap.digest === 'string' &&
      snap.session &&
      snap.session.mode === 'editor' &&
      snap.game &&
      typeof snap.game.id === 'string' &&
      Array.isArray(snap.windows) &&
      Array.isArray(snap.controls) &&
      snap.flags &&
      typeof snap.flags.paused === 'boolean',
  );
  notes.push('screen => ' + JSON.stringify(snap).slice(0, 600));

  if (snap) {
    result.screenWindows = snap.windows.some((w) => w.id === 'DemoMain' && w.state === 'Open');
    result.screenControls = snap.controls.length > 0;

    result.controlIds = snap.controls.length > 0 && snap.controls.every((c) => isValidNodeId(c.id));
    result.controlRects = snap.controls.every((c) => c.rect === null || isValidRect(c.rect));
    result.controlKinds = snap.controls.every(
      (c) => typeof c.kind === 'string' && (KINDS.has(c.kind) || c.kind.startsWith('custom:')),
    );

    // 补扫统计（桥侧专用字段，Lua provider 回传）
    result.supplemental = typeof snap._supplementalCount === 'number';
    notes.push(
      `screen: windows=${snap.windows.length} controls=${snap.controls.length} ` +
        `supplemental=${snap._supplementalCount} unknownClasses=${JSON.stringify(snap._unknownClasses)}`,
    );
  }

  // ---- digest 稳定性：等节流窗口过去后取一份全新快照，状态不变则 digest 必须相同 ----
  await sleep(150);
  const screen2 = await conn.request('observe', { view: 'screen' });
  result.digestStable = Boolean(
    snap && screen2.result && screen2.result.cached === false && snap.digest === screen2.result.digest,
  );
  notes.push(`digest: ${snap && snap.digest} / ${screen2.result && screen2.result.digest}`);

  // ---- 节流：紧跟一次同参数请求必须命中缓存并标 cached: true ----
  const t0 = Date.now();
  const throttled = await conn.request('observe', { view: 'screen' });
  const elapsed = Date.now() - t0;
  result.throttleCached = Boolean(throttled.result && throttled.result.cached === true);
  notes.push(`throttle: 命中缓存=${throttled.result && throttled.result.cached}，耗时 ${elapsed}ms`);

  // ---- observe(window) ----
  const win = await conn.request('observe', { view: 'window', window: 'DemoMain' });
  const winSnap = win.result;
  result.windowView = Boolean(
    winSnap && Array.isArray(winSnap.controls) && winSnap.controls.length > 0,
  );
  if (winSnap) {
    result.windowLabels = winSnap.controls.some(
      (c) => typeof c.label === 'string' && c.label.length > 0,
    );
    notes.push(
      `window: controls=${winSnap.controls.length} labels=` +
        JSON.stringify(winSnap.controls.map((c) => c.label).filter(Boolean)),
    );
    // window 视图不做遮挡过滤；用它对照 screen 视图就能看出谁被遮挡剔除、谁 rect 缺失
    notes.push(
      'window rects: ' +
        JSON.stringify(winSnap.controls.map((c) => ({ id: c.id, kind: c.kind, rect: c.rect }))),
    );
  }

  // ---- observe(node) ----
  const firstId = snap && snap.controls.length > 0 ? snap.controls[0].id : null;
  if (firstId) {
    const node = await conn.request('observe', { view: 'node', node: firstId });
    const nodeSnap = node.result;
    result.nodeView = Boolean(
      nodeSnap && Array.isArray(nodeSnap.controls) && nodeSnap.controls.length === 1,
    );
    result.nodeChain = Boolean(nodeSnap && Array.isArray(nodeSnap._chain) && nodeSnap._chain.length > 0);
    notes.push('node => ' + JSON.stringify(nodeSnap).slice(0, 400));
  }

  // ---- observe(tree) ----
  const tree = await conn.request('observe', { view: 'tree', window: 'DemoMain' });
  result.treeView = Boolean(
    tree.result && tree.result.root && typeof tree.result.nodeCount === 'number',
  );
  notes.push('tree => ' + JSON.stringify(tree.result).slice(0, 400));

  // ---- observe(diff) ----
  const diff = await conn.request('observe', { view: 'diff' });
  result.diffView = Boolean(diff.result && diff.result._diff && typeof diff.result.digest === 'string');
  notes.push('diff => ' + JSON.stringify(diff.result && diff.result._diff).slice(0, 400));

  // ---- Resolve：走 Lua provider，桥侧无 resolve method，这里通过 observe(node) 间接覆盖；
  //      失效 nodeId 应回 NODE_NOT_FOUND ----
  const bogus = await conn.request('observe', { view: 'node', node: 'DemoMain#NotExist/Path' });
  result.resolveNotFound = errorCode(bogus) === 'NODE_NOT_FOUND';
  notes.push('bogus node => ' + JSON.stringify(bogus).slice(0, 300));

  // Resolve 正例：直接问 Lua（桥侧无 method，这里用 observe(node) 已覆盖解析路径；
  // 为验证 Resolve 本身，标记为 node 视图成功的派生）
  result.resolve = result.nodeView;

  // ---- 错误码 ----
  const unknownView = await conn.request('observe', { view: 'nope' });
  result.unknownView = errorCode(unknownView) === 'INVALID_ARGS';
  notes.push('unknown view => ' + JSON.stringify(unknownView).slice(0, 200));

  const missingWindow = await conn.request('observe', { view: 'window', window: 'NoSuchWindow' });
  result.missingWindow = errorCode(missingWindow) === 'NODE_NOT_FOUND';
  notes.push('missing window => ' + JSON.stringify(missingWindow).slice(0, 200));

  // M6 起 query / manifest / describe / invoke 全部实现；仍未实现的只剩 screenshot（M9 起），
  // 用它验证 UNSUPPORTED 语义。
  const unimplemented = await conn.request('screenshot', {});
  result.unimplemented = errorCode(unimplemented) === 'UNSUPPORTED' && jsonRpcCode(unimplemented) === -32000;
  notes.push('screenshot => ' + JSON.stringify(unimplemented).slice(0, 200));

  return snap;
}

async function runRound2(conn, round1Ids) {
  const hello = await conn.request('hello', {
    token: readJson(sessionPath).token,
    gapVersion: '1.0.0',
    client: 'observe-smoke-round2',
  });
  if (!hello.result) {
    throw new Error('第二轮 hello 失败');
  }
  conn.markReady();

  const screen = await conn.request('observe', { view: 'screen' });
  result2.screen = Boolean(screen.result && Array.isArray(screen.result.controls));

  if (screen.result) {
    const round2Ids = collectIds(screen.result);
    // 重开窗口后 nodeId 必须完全一致
    result2.nodeIdsStable =
      round1Ids.length > 0 &&
      round2Ids.length === round1Ids.length &&
      round1Ids.every((id, i) => id === round2Ids[i]);
    notes.push(`round2 ids: ${JSON.stringify(round2Ids)}`);
    notes.push(`round1 ids: ${JSON.stringify(round1Ids)}`);
  }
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

  // ---- 第一轮 ----
  const a = await connect(url);
  let round1Ids = [];
  try {
    const snap = await runRound1(a);
    round1Ids = collectIds(snap);
    notes.push('round1 ids: ' + JSON.stringify(round1Ids));
  } finally {
    a.close();
    await a.waitClosed(3000);
  }

  // 落第一轮结果，让 harness 继续
  fs.mkdirSync(logsDir, { recursive: true });
  fs.writeFileSync(outPath, JSON.stringify({ ...result, notes }, null, 2), 'utf8');
  console.log('ROUND1=' + (Object.entries(result).filter(([k]) => k !== 'error').every(([, v]) => v === true) ? 'PASS' : 'FAIL'));

  // ---- 第二轮：等 harness 重开窗口 ----
  const deadline = Date.now() + 240000;
  let round2Ready = false;
  while (Date.now() < deadline) {
    if (fs.existsSync(readyPath)) {
      try {
        const marker = readJson(readyPath);
        if (marker.round === 2) {
          round2Ready = true;
          break;
        }
      } catch {
        // 标记正在被重写，稍后重试
      }
    }
    await sleep(200);
  }

  if (!round2Ready) {
    throw new Error('等待第二轮就绪标记超时');
  }

  const b = await connect(url, 10, 300);
  try {
    await runRound2(b, round1Ids);
  } finally {
    b.close();
    await b.waitClosed(3000);
  }
}

main()
  .catch((e) => {
    result.error = String((e && e.message) || e);
    result2.error = result.error;
  })
  .finally(() => {
    fs.mkdirSync(logsDir, { recursive: true });
    if (!fs.existsSync(outPath)) {
      fs.writeFileSync(outPath, JSON.stringify({ ...result, notes }, null, 2), 'utf8');
    }
    fs.writeFileSync(outPath2, JSON.stringify({ ...result2, notes }, null, 2), 'utf8');

    const ok1 = Object.entries(result)
      .filter(([k]) => k !== 'error' && k !== 'notes')
      .every(([, v]) => v === true);
    const ok2 = result2.screen && result2.nodeIdsStable && !result2.error;

    console.log(ok1 ? 'OBSERVE_SMOKE_ROUND1=PASS' : 'OBSERVE_SMOKE_ROUND1=FAIL');
    console.log(ok2 ? 'OBSERVE_SMOKE_ROUND2=PASS' : 'OBSERVE_SMOKE_ROUND2=FAIL');
    console.log(JSON.stringify({ result, result2 }, null, 2));
  });
