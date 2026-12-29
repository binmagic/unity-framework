#!/usr/bin/env node
/**
 * game-mcp 桥的 M3 动作冒烟客户端。
 *
 * [INPUT]: 依赖 Node ≥ 22 的全局 WebSocket（undici）、桥写出的 Temp/game-agent/session.json，
 *          以及 M3ActHarness 的文件通道（ready / lua 请求-应答 / pause-resume 请求-应答）
 * [OUTPUT]: 跑完 act 前置管线与 click 注入共 20 项检查，结果写 Logs/game-agent/m3-act-node.json
 * [POS]: M3 整体验收的外部一半（计划 T3 验收）。不需要 npm 依赖，可直接 node 运行
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 用法：
 *   node Tools/game-mcp/scripts/act-smoke.mjs               # 等 harness 写出 ready 标记后跑
 *   GAME_AGENT_PROJECT=/path/to/project node ...           # 指定工程根（默认 cwd）
 *
 * 测试通道（只为验收服务，不进桥协议）：
 *   m3-act-lua.json / m3-act-lua.ack.json   调 Lua 测试钩子（置灰 / 连点保护）
 *   m3-act-pause.request / .ack             让 harness 暂停 Editor
 *   m3-act-resume.request / .ack            让 harness 恢复 Editor
 */

import fs from 'node:fs';
import path from 'node:path';

const projectRoot = process.env.GAME_AGENT_PROJECT || process.cwd();
const logsDir = path.join(projectRoot, 'Logs', 'game-agent');
const readyPath = path.join(logsDir, 'm3-act-ready.json');
const sessionPath = path.join(projectRoot, 'Temp', 'game-agent', 'session.json');
const outPath = path.join(logsDir, 'm3-act-node.json');

const luaRequestPath = path.join(logsDir, 'm3-act-lua.json');
const luaAckPath = path.join(logsDir, 'm3-act-lua.ack.json');
const pauseRequestPath = path.join(logsDir, 'm3-act-pause.request');
const pauseAckPath = path.join(logsDir, 'm3-act-pause.ack');
const resumeRequestPath = path.join(logsDir, 'm3-act-resume.request');
const resumeAckPath = path.join(logsDir, 'm3-act-resume.ack');

const policyPath = path.join(projectRoot, 'ProjectSettings', 'game-agent-policy.json');

const READY_TIMEOUT_MS = 420000;

/** 契约 transport.heartbeat：clientPingIntervalMs=5000、serverIdleTimeoutMs=10000，取 4s 留余量。 */
const HEARTBEAT_MS = 4000;

/** 等窗口出现 / 消失的轮询上限。 */
const WINDOW_TIMEOUT_MS = 10000;

const result = {
  hello: false,
  dryRun: false,
  clickOpensWindow: false,
  receiptShape: false,
  injectedRoute: false,
  occluded: false,
  occluderReported: false,
  maskClosesWindow: false,
  maskPointAdjusted: false,
  explicitCenterOccluded: false,
  explicitPoint: false,
  pointOutOfRange: false,
  nodeNotFound: false,
  disabledStopClicking: false,
  disabledInteractable: false,
  staleExpectSeq: false,
  pausedRejected: false,
  readOnlyWhilePaused: false,
  idempotentReplay: false,
  policyDenied: false,
  unsupportedVerb: false,
  invalidArgs: false,
  aliasNotRegistered: false,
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

function errorHint(msg) {
  return msg && msg.error && msg.error.data ? msg.error.data.hint : null;
}

function errorMessage(msg) {
  return msg && msg.error ? msg.error.message : null;
}

function hasSnapshot(msg) {
  return Boolean(msg && msg.error && msg.error.data && msg.error.data.snapshot);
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

async function controlRequest(requestPath, ackPath, label) {
  tryUnlink(ackPath);
  const tmpPath = requestPath + '.tmp';
  fs.writeFileSync(tmpPath, Date.now().toString(), 'utf8');
  fs.renameSync(tmpPath, requestPath);
  if (!(await waitForFile(ackPath, 15000))) {
    throw new Error(label + ' 请求无应答');
  }
  notes.push(label + ' 已生效');
}

// ------------------------------------------------------------------
// 观察辅助
// ------------------------------------------------------------------

async function screenSnapshot(conn) {
  const res = await conn.request('observe', { view: 'screen' });
  return res.result;
}

function windowIds(snapshot) {
  return ((snapshot && snapshot.windows) || []).map((w) => w.id);
}

async function waitForWindow(conn, windowName, present, timeoutMs = WINDOW_TIMEOUT_MS) {
  const deadline = Date.now() + timeoutMs;
  let last = null;
  while (Date.now() < deadline) {
    last = await screenSnapshot(conn);
    const has = windowIds(last).includes(windowName);
    if (has === present) {
      return last;
    }
    await sleep(200);
  }
  notes.push(`等待窗口 ${windowName} ${present ? '出现' : '消失'} 超时，当前窗口=${JSON.stringify(windowIds(last))}`);
  return null;
}

async function windowControls(conn, windowName) {
  const res = await conn.request('observe', { view: 'window', window: windowName });
  return (res.result && res.result.controls) || [];
}

function findControlId(controls, suffix) {
  const hit = controls.find((c) => typeof c.id === 'string' && c.id.endsWith(suffix));
  return hit ? hit.id : null;
}

function isReceiptShapeOk(receipt) {
  return Boolean(
    receipt &&
      receipt.ok === true &&
      receipt.actionId === 'ui.click' &&
      receipt.tool === 'game_click' &&
      receipt.target &&
      typeof receipt.target.node === 'string' &&
      typeof receipt.executed === 'boolean' &&
      typeof receipt.dryRun === 'boolean' &&
      receipt.risk === 'state_changing' &&
      typeof receipt.bypassUi === 'boolean' &&
      Array.isArray(receipt.hitPoint) &&
      receipt.hitPoint.length === 2 &&
      receipt.hitPoint.every((v) => typeof v === 'number') &&
      typeof receipt.pointAdjusted === 'boolean' &&
      typeof receipt.atSeq === 'number' &&
      typeof receipt.digestBefore === 'string' &&
      typeof receipt.digestAfter === 'string' &&
      Array.isArray(receipt.effects) &&
      receipt.state &&
      Array.isArray(receipt.state.windows) &&
      receipt.state.flags &&
      typeof receipt.elapsedMs === 'number',
  );
}

// ------------------------------------------------------------------
// 主流程
// ------------------------------------------------------------------

async function run(conn) {
  const hello = await conn.request('hello', {
    token: readJson(sessionPath).token,
    gapVersion: '1.0.0',
    client: 'act-smoke',
  });
  result.hello = Boolean(
    hello.result && hello.result.gapVersion === '1.0.0' && hello.result.session.mode === 'editor',
  );
  if (result.hello) {
    conn.markReady();
  }
  notes.push('hello => ' + JSON.stringify(hello).slice(0, 200));

  // 找控件 id（不硬编码窗口根名以外的东西）
  const mainControls = await windowControls(conn, 'DemoMain');
  notes.push('DemoMain controls => ' + JSON.stringify(mainControls.map((c) => c.id)));
  const quickBtn = findControlId(mainControls, 'Content/QuickBtn');
  const nextBtn = findControlId(mainControls, 'Content/NextBtn');
  if (!quickBtn || !nextBtn) {
    throw new Error('DemoMain 上找不到 QuickBtn / NextBtn');
  }

  // ---- dryRun：只校验不执行 ----
  const dry = await conn.request('act', { verb: 'click', node: quickBtn, dryRun: true });
  result.dryRun = Boolean(
    dry.result &&
      dry.result.dryRun === true &&
      dry.result.executed === false &&
      dry.result.digestBefore === dry.result.digestAfter &&
      !dry.result.state.windows.includes('DemoQuick'),
  );
  notes.push('dryRun => ' + JSON.stringify(dry).slice(0, 400));

  // ---- click：打开 DemoQuick ----
  const click = await conn.request('act', { verb: 'click', node: quickBtn });
  const receipt = click.result;
  result.receiptShape = isReceiptShapeOk(receipt);
  result.injectedRoute = Boolean(receipt && receipt.bypassUi === false);
  notes.push('click => ' + JSON.stringify(click).slice(0, 600));

  const afterQuick = await waitForWindow(conn, 'DemoQuick', true);
  result.clickOpensWindow = Boolean(afterQuick) && !errorCode(click);

  // ---- 遮挡：DemoQuick 的 Mask 盖住了 DemoMain 的 NextBtn ----
  const occluded = await conn.request('act', { verb: 'click', node: nextBtn });
  result.occluded = errorCode(occluded) === 'NODE_OCCLUDED';
  const occluderText = `${errorMessage(occluded) || ''} ${errorHint(occluded) || ''}`;
  result.occluderReported = result.occluded && occluderText.includes('遮挡者');
  notes.push('occluded => ' + JSON.stringify(occluded).slice(0, 500));

  // ---- 点 Mask 关闭 DemoQuick，回到 DemoMain ----
  const quickControls = await windowControls(conn, 'DemoQuick');
  const maskBtn = findControlId(quickControls, 'Mask');
  if (!maskBtn) {
    throw new Error('DemoQuick 上找不到 Mask');
  }

  // batchmode 固定 640x480，DemoQuick 里 620x640 的居中 Panel 会盖满全屏，
  // 全屏遮罩 Mask 物理上无处可点。缩小 Panel 让遮罩露出可点区域，
  // 才能验证「中心被挡 → rect 内采样命中」与「显式 point 被挡即 NODE_OCCLUDED」。
  const shrunk = await callLua('GameAgent.TestSetRectSize', ['DemoQuick#Panel', 300, 200]);
  notes.push('shrink Panel => ' + JSON.stringify(shrunk).slice(0, 200));
  await sleep(200);

  // 显式点中心：Mask 中心被 Panel 盖住，显式 point 不做采样，必须回 NODE_OCCLUDED。
  const explicitCenter = await conn.request('act', { verb: 'click', node: maskBtn, point: [0.5, 0.5] });
  result.explicitCenterOccluded = errorCode(explicitCenter) === 'NODE_OCCLUDED';
  notes.push('explicitCenter => ' + JSON.stringify(explicitCenter).slice(0, 400));

  // 默认自动选点：中心被挡时在 rect 内采样，点到面板外的遮罩区域，关闭弹窗。
  const maskClick = await conn.request('act', { verb: 'click', node: maskBtn });
  const backToMain = await waitForWindow(conn, 'DemoQuick', false);
  result.maskClosesWindow = Boolean(backToMain) && !errorCode(maskClick) &&
    windowIds(backToMain).includes('DemoMain');
  result.maskPointAdjusted = Boolean(
    maskClick.result &&
      maskClick.result.pointAdjusted === true &&
      Array.isArray(maskClick.result.hitPoint) &&
      (Math.abs(maskClick.result.hitPoint[0] - 0.5) > 0.0001 ||
        Math.abs(maskClick.result.hitPoint[1] - 0.5) > 0.0001),
  );
  notes.push('mask => ' + JSON.stringify(maskClick).slice(0, 500));

  // 显式点可见区域（左上角内缩）：必须按请求点执行且不偏移。
  await conn.request('act', { verb: 'click', node: quickBtn });
  await waitForWindow(conn, 'DemoQuick', true);
  await callLua('GameAgent.TestSetRectSize', ['DemoQuick#Panel', 300, 200]);
  await sleep(200);
  const quickControls2 = await windowControls(conn, 'DemoQuick');
  const maskBtn2 = findControlId(quickControls2, 'Mask') || maskBtn;
  const explicit = await conn.request('act', { verb: 'click', node: maskBtn2, point: [0.05, 0.05] });
  const backToMain2 = await waitForWindow(conn, 'DemoQuick', false);
  result.explicitPoint = Boolean(
    backToMain2 &&
      !errorCode(explicit) &&
      explicit.result &&
      explicit.result.pointAdjusted === false &&
      Math.abs(explicit.result.hitPoint[0] - 0.05) < 0.0001 &&
      Math.abs(explicit.result.hitPoint[1] - 0.05) < 0.0001,
  );
  notes.push('explicitPoint => ' + JSON.stringify(explicit).slice(0, 400));

  // point 越界 → INVALID_ARGS
  const outOfRange = await conn.request('act', { verb: 'click', node: quickBtn, point: [1.5, 0.5] });
  result.pointOutOfRange = errorCode(outOfRange) === 'INVALID_ARGS';
  notes.push('pointOutOfRange => ' + JSON.stringify(outOfRange).slice(0, 300));

  // ---- NODE_NOT_FOUND ----
  const notFound = await conn.request('act', { verb: 'click', node: 'DemoMain#Content/NoSuchBtn' });
  result.nodeNotFound = errorCode(notFound) === 'NODE_NOT_FOUND';
  notes.push('notFound => ' + JSON.stringify(notFound).slice(0, 300));

  // ---- 连点保护 → NODE_DISABLED ----
  await callLua('GameAgent.TestSetStopClicking', [nextBtn, true]);
  const stopClicking = await conn.request('act', { verb: 'click', node: nextBtn });
  result.disabledStopClicking = errorCode(stopClicking) === 'NODE_DISABLED';
  notes.push('stopClicking => ' + JSON.stringify(stopClicking).slice(0, 300));
  await callLua('GameAgent.TestSetStopClicking', [nextBtn, false]);

  // ---- 置灰 → NODE_DISABLED ----
  await callLua('GameAgent.TestSetInteractable', [nextBtn, false]);
  const greyed = await conn.request('act', { verb: 'click', node: nextBtn });
  result.disabledInteractable = errorCode(greyed) === 'NODE_DISABLED';
  notes.push('interactable=false => ' + JSON.stringify(greyed).slice(0, 300));
  await callLua('GameAgent.TestSetInteractable', [nextBtn, true]);

  // ---- expectSeq 过期 → NODE_STALE + 最新快照 ----
  const before = await screenSnapshot(conn);
  const staleSeq = before.seq;
  const openSecond = await conn.request('act', { verb: 'click', node: nextBtn });
  const withSecond = await waitForWindow(conn, 'DemoSecond', true);
  if (!withSecond) {
    notes.push('打开 DemoSecond 失败: ' + JSON.stringify(openSecond).slice(0, 300));
  }

  const stale = await conn.request('act', { verb: 'click', node: quickBtn, expectSeq: staleSeq });
  result.staleExpectSeq = errorCode(stale) === 'NODE_STALE' && hasSnapshot(stale);
  notes.push('stale => ' + JSON.stringify(stale).slice(0, 400));

  // 复原：关掉 DemoSecond
  const secondControls = await windowControls(conn, 'DemoSecond');
  const backBtn = findControlId(secondControls, 'Content/BackBtn');
  if (backBtn) {
    await conn.request('act', { verb: 'click', node: backBtn });
    await waitForWindow(conn, 'DemoSecond', false);
  }

  // ---- Editor 暂停：动作回 GAME_PAUSED，只读仍可用 ----
  await controlRequest(pauseRequestPath, pauseAckPath, '暂停');
  const pausedAct = await conn.request('act', { verb: 'click', node: quickBtn });
  result.pausedRejected = errorCode(pausedAct) === 'GAME_PAUSED';
  const pausedObserve = await conn.request('observe', { view: 'screen' });
  result.readOnlyWhilePaused = Boolean(
    pausedObserve.result && pausedObserve.result.flags && pausedObserve.result.flags.paused === true,
  );
  notes.push('paused => ' + JSON.stringify(pausedAct).slice(0, 300));
  await controlRequest(resumeRequestPath, resumeAckPath, '恢复');
  await sleep(300);

  // ---- requestId 幂等：重复请求重放首次回执，不重复注入 ----
  const requestId = 'm3-idem-' + Date.now();
  const first = await conn.request('act', { verb: 'click', node: quickBtn, requestId });
  const replay = await conn.request('act', { verb: 'click', node: quickBtn, requestId });
  result.idempotentReplay = Boolean(
    first.result &&
      replay.result &&
      replay.result.replayed === true &&
      replay.result.atSeq === first.result.atSeq,
  );
  notes.push('idempotent => ' + JSON.stringify({ first: first.result && first.result.atSeq, replay: replay.result && replay.result.atSeq, replayed: replay.result && replay.result.replayed }));

  // 清理：关掉 DemoQuick（默认自动选点）
  const quickControls3 = await windowControls(conn, 'DemoQuick');
  const maskBtn3 = findControlId(quickControls3, 'Mask');
  if (maskBtn3) {
    await conn.request('act', { verb: 'click', node: maskBtn3 });
    await waitForWindow(conn, 'DemoQuick', false);
  }

  // ---- 策略闸：denyNodes 命中 → POLICY_DENIED ----
  const policyBackup = fs.existsSync(policyPath) ? fs.readFileSync(policyPath, 'utf8') : null;
  try {
    fs.writeFileSync(
      policyPath,
      JSON.stringify({ denyActions: [], denyRisk: [], denyNodes: [quickBtn], allowGm: false }, null, 2),
      'utf8',
    );
    await sleep(200);
    const denied = await conn.request('act', { verb: 'click', node: quickBtn });
    result.policyDenied = errorCode(denied) === 'POLICY_DENIED';
    notes.push('policy => ' + JSON.stringify(denied).slice(0, 300));
  } finally {
    if (policyBackup === null) {
      tryUnlink(policyPath);
    } else {
      fs.writeFileSync(policyPath, policyBackup, 'utf8');
    }
  }

  // ---- 参数与能力边界 ----
  // M5 起 input / set / drag 都已实现，「未实现动词」只能拿一个桥不认识的 verb 来验。
  // （早先这里用 verb=input 期望 UNSUPPORTED，M5 之后它会变成 INVALID_ARGS——那是环境变了，不是桥坏了。）
  const unsupported = await conn.request('act', { verb: 'swipe', node: quickBtn });
  result.unsupportedVerb = errorCode(unsupported) === 'UNSUPPORTED';
  notes.push('unsupported verb => ' + JSON.stringify(unsupported).slice(0, 200));

  const invalid = await conn.request('act', { verb: 'click' });
  result.invalidArgs = errorCode(invalid) === 'INVALID_ARGS';
  notes.push('invalid args => ' + JSON.stringify(invalid).slice(0, 200));

  const alias = await conn.request('act', { verb: 'click', node: '@notRegistered' });
  result.aliasNotRegistered = errorCode(alias) === 'NODE_NOT_FOUND';
  notes.push('alias => ' + JSON.stringify(alias).slice(0, 200));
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
      .filter(([k]) => k !== 'error')
      .every(([, v]) => v === true);

    console.log(ok ? 'ACT_SMOKE=PASS' : 'ACT_SMOKE=FAIL');
    console.log(JSON.stringify(result, null, 2));
  });
