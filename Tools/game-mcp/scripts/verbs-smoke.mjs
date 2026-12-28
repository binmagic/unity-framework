#!/usr/bin/env node
/**
 * game-mcp 桥的 M5 动词冒烟客户端（input / set / drag）。
 *
 * [INPUT]: 依赖 Node ≥ 22 的全局 WebSocket（undici）、桥写出的 Temp/game-agent/session.json，
 *          以及 M5VerbsHarness 的文件通道（ready / lua 请求-应答 / pause-resume 请求-应答）
 * [OUTPUT]: 跑完 input / set / drag 的正反例共 29 项检查，结果写 Logs/game-agent/m5-verbs-node.json
 * [POS]: M5 整体验收的外部一半（计划 T5 验收）。不需要 npm 依赖，可直接 node 运行
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 用法：
 *   node Tools/game-mcp/scripts/verbs-smoke.mjs           # 等 harness 写出 ready 标记后跑
 *   GAME_AGENT_PROJECT=/path/to/project node ...         # 指定工程根（默认 cwd）
 *
 * 回调证据：夹具的原生 Text 节点不进 observe 的 controls，所以「事件真的派发了吗」
 * 不能靠读文本，改看事件环里的 gameplay.fixture 自定义事件（按 data.kind 计数）。
 */

import fs from 'node:fs';
import path from 'node:path';

const projectRoot = process.env.GAME_AGENT_PROJECT || process.cwd();
const logsDir = path.join(projectRoot, 'Logs', 'game-agent');
const readyPath = path.join(logsDir, 'm5-verbs-ready.json');
const sessionPath = path.join(projectRoot, 'Temp', 'game-agent', 'session.json');
const outPath = path.join(logsDir, 'm5-verbs-node.json');

const luaRequestPath = path.join(logsDir, 'm5-verbs-lua.json');
const luaAckPath = path.join(logsDir, 'm5-verbs-lua.ack.json');
const pauseRequestPath = path.join(logsDir, 'm5-verbs-pause.request');
const pauseAckPath = path.join(logsDir, 'm5-verbs-pause.ack');
const resumeRequestPath = path.join(logsDir, 'm5-verbs-resume.request');
const resumeAckPath = path.join(logsDir, 'm5-verbs-resume.ack');

const WINDOW = 'DemoAgentFixture';
const READY_TIMEOUT_MS = 420000;
const HEARTBEAT_MS = 4000;

const result = {
  hello: false,
  fixtureReady: false,

  inputWrites: false,
  inputCallbackFired: false,
  inputSubmit: false,
  inputTruncates: false,
  inputPasswordDenied: false,
  inputMissingText: false,
  inputWrongKind: false,
  inputClear: false,
  inputDryRun: false,

  setToggleOn: false,
  setToggleNoop: false,
  setSlider: false,
  setSliderOutOfRange: false,
  setSelectByIndex: false,
  setSelectByValue: false,
  setSelectBadIndex: false,
  setKindMismatch: false,
  setMissingKind: false,

  dragScroll: false,
  dragGesture: false,
  dragMissingEndpoint: false,
  dragUnsupportedTarget: false,
  dragAbortPaused: false,
  dragAbortWindowClosed: false,

  pausedRejected: false,
  readOnlyWhilePaused: false,
  unknownVerb: false,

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

async function windowControls(conn, windowName = WINDOW) {
  const res = await conn.request('observe', { view: 'window', window: windowName });
  return (res.result && res.result.controls) || [];
}

function findControl(controls, nodeName) {
  return (
    controls.find((c) => c._nodeName === nodeName) ||
    controls.find((c) => typeof c.id === 'string' && c.id.endsWith('#' + nodeName)) ||
    null
  );
}

function controlId(controls, nodeName) {
  const hit = findControl(controls, nodeName);
  return hit ? hit.id : null;
}

/** 事件环里 gameplay.fixture 事件按 data.kind 的计数。 */
async function fixtureCounts(conn) {
  const res = await conn.request('events', { since: 0, type: 'gameplay.fixture', limit: 512 });
  const events = (res.result && res.result.events) || [];
  const counts = {};
  for (const ev of events) {
    const kind = ev && ev.data ? ev.data.kind : null;
    if (typeof kind === 'string') {
      counts[kind] = (counts[kind] || 0) + 1;
    }
  }
  return counts;
}

async function deltaOf(conn, kind, before) {
  // 回调在 Lua 侧同步执行，但事件要等下一帧泵才进环：给一点时间再读。
  await sleep(350);
  const after = await fixtureCounts(conn);
  return (after[kind] || 0) - (before[kind] || 0);
}

function rectPoint(control, nx, ny) {
  const rect = control && control.rect;
  if (!Array.isArray(rect) || rect.length !== 4) {
    return null;
  }
  return { x: rect[0] + rect[2] * nx, y: rect[1] + rect[3] * ny };
}

// ------------------------------------------------------------------
// 主流程
// ------------------------------------------------------------------

async function run(conn) {
  const hello = await conn.request('hello', {
    token: readJson(sessionPath).token,
    gapVersion: '1.0.0',
    client: 'verbs-smoke',
  });
  result.hello = Boolean(
    hello.result && hello.result.gapVersion === '1.0.0' && hello.result.session.mode === 'editor',
  );
  if (result.hello) {
    conn.markReady();
  }
  notes.push('hello => ' + JSON.stringify(hello).slice(0, 200));

  let controls = await windowControls(conn);
  notes.push('fixture controls => ' + JSON.stringify(controls.map((c) => ({ id: c.id, kind: c.kind, tags: c.tags }))));

  const ids = {
    input: controlId(controls, 'Input'),
    password: controlId(controls, 'PasswordInput'),
    toggle: controlId(controls, 'Toggle'),
    slider: controlId(controls, 'Slider'),
    dropdown: controlId(controls, 'Dropdown'),
    scroll: controlId(controls, 'Scroll'),
    disabled: controlId(controls, 'DisabledBtn'),
  };

  const kinds = new Set(controls.map((c) => c.kind));
  result.fixtureReady = Boolean(
    ids.input &&
      ids.password &&
      ids.toggle &&
      ids.slider &&
      ids.dropdown &&
      ids.scroll &&
      kinds.has('input') &&
      kinds.has('toggle') &&
      kinds.has('slider') &&
      kinds.has('select') &&
      kinds.has('scroll'),
  );

  if (!result.fixtureReady) {
    throw new Error('夹具窗口缺少必要控件: ' + JSON.stringify(ids));
  }

  const passwordControl = findControl(controls, 'PasswordInput');
  notes.push('password control => ' + JSON.stringify(passwordControl));

  // ----------------------------------------------------------------
  // input
  // ----------------------------------------------------------------

  let before = await fixtureCounts(conn);

  const wrote = await conn.request('act', {
    verb: 'input',
    node: ids.input,
    verbParams: { input: { text: 'hello' } },
  });
  notes.push('input write => ' + JSON.stringify(wrote).slice(0, 400));
  result.inputWrites = Boolean(
    wrote.result &&
      wrote.result.executed === true &&
      wrote.result.actionId === 'ui.input' &&
      wrote.result.tool === 'game_input' &&
      wrote.result.bypassUi === true &&
      wrote.result.valueAfter === 'hello',
  );
  result.inputCallbackFired = (await deltaOf(conn, 'input', before)) >= 1;

  before = await fixtureCounts(conn);
  const submitted = await conn.request('act', {
    verb: 'input',
    node: ids.input,
    verbParams: { input: { text: 'abc', submit: true } },
  });
  notes.push('input submit => ' + JSON.stringify(submitted).slice(0, 300));
  result.inputSubmit = Boolean(submitted.result && submitted.result.valueAfter === 'abc') &&
    (await deltaOf(conn, 'endEdit', before)) >= 1;

  const truncated = await conn.request('act', {
    verb: 'input',
    node: ids.input,
    verbParams: { input: { text: 'ABCDEFGHIJKL' } },
  });
  notes.push('input truncate => ' + JSON.stringify(truncated).slice(0, 300));
  result.inputTruncates = Boolean(
    truncated.result &&
      truncated.result.valueAfter === 'ABCDEFGH' &&
      typeof truncated.result.hint === 'string' &&
      truncated.result.hint.includes('characterLimit'),
  );

  const denied = await conn.request('act', {
    verb: 'input',
    node: ids.password,
    verbParams: { input: { text: 'secret' } },
  });
  notes.push('input password => ' + JSON.stringify(denied).slice(0, 300));
  result.inputPasswordDenied = errorCode(denied) === 'POLICY_DENIED';

  const missingText = await conn.request('act', { verb: 'input', node: ids.input, verbParams: { input: {} } });
  result.inputMissingText = errorCode(missingText) === 'INVALID_ARGS';

  const wrongKind = await conn.request('act', {
    verb: 'input',
    node: ids.toggle,
    verbParams: { input: { text: 'x' } },
  });
  result.inputWrongKind = errorCode(wrongKind) === 'INVALID_ARGS';

  const cleared = await conn.request('act', {
    verb: 'input',
    node: ids.input,
    verbParams: { input: { clear: true } },
  });
  notes.push('input clear => ' + JSON.stringify(cleared).slice(0, 300));
  result.inputClear = Boolean(cleared.result && cleared.result.valueAfter === '');

  const dry = await conn.request('act', {
    verb: 'input',
    node: ids.input,
    verbParams: { input: { text: 'dry-run' } },
    dryRun: true,
  });
  controls = await windowControls(conn);
  const inputAfterDry = findControl(controls, 'Input');
  result.inputDryRun = Boolean(
    dry.result &&
      dry.result.dryRun === true &&
      dry.result.executed === false &&
      inputAfterDry &&
      (inputAfterDry.value === '' || inputAfterDry.value === undefined),
  );

  // ----------------------------------------------------------------
  // set
  // ----------------------------------------------------------------

  before = await fixtureCounts(conn);
  const toggleOn = await conn.request('act', {
    verb: 'set',
    node: ids.toggle,
    verbParams: { set: { kind: 'toggle', value: true } },
  });
  notes.push('set toggle on => ' + JSON.stringify(toggleOn).slice(0, 300));
  result.setToggleOn = Boolean(
    toggleOn.result &&
      toggleOn.result.valueAfter === true &&
      (await deltaOf(conn, 'toggle', before)) >= 1,
  );

  before = await fixtureCounts(conn);
  const toggleAgain = await conn.request('act', {
    verb: 'set',
    node: ids.toggle,
    verbParams: { set: { kind: 'toggle', value: true } },
  });
  notes.push('set toggle noop => ' + JSON.stringify(toggleAgain).slice(0, 300));
  result.setToggleNoop = Boolean(
    toggleAgain.result &&
      toggleAgain.result.noop === true &&
      toggleAgain.result.valueAfter === true &&
      (await deltaOf(conn, 'toggle', before)) >= 1,
  );

  const sliderSet = await conn.request('act', {
    verb: 'set',
    node: ids.slider,
    verbParams: { set: { kind: 'slider', value: 80 } },
  });
  notes.push('set slider => ' + JSON.stringify(sliderSet).slice(0, 300));
  result.setSlider = Boolean(
    sliderSet.result &&
      typeof sliderSet.result.valueAfter === 'number' &&
      Math.abs(sliderSet.result.valueAfter - 80) < 0.01,
  );

  const sliderOut = await conn.request('act', {
    verb: 'set',
    node: ids.slider,
    verbParams: { set: { kind: 'slider', value: 500 } },
  });
  result.setSliderOutOfRange = errorCode(sliderOut) === 'INVALID_ARGS';

  const selectIndex = await conn.request('act', {
    verb: 'set',
    node: ids.dropdown,
    verbParams: { set: { kind: 'select', index: 2 } },
  });
  notes.push('set select index => ' + JSON.stringify(selectIndex).slice(0, 300));
  result.setSelectByIndex = Boolean(selectIndex.result && selectIndex.result.valueAfter === 2);

  const selectValue = await conn.request('act', {
    verb: 'set',
    node: ids.dropdown,
    verbParams: { set: { kind: 'select', value: 'Alpha' } },
  });
  notes.push('set select value => ' + JSON.stringify(selectValue).slice(0, 300));
  result.setSelectByValue = Boolean(selectValue.result && selectValue.result.valueAfter === 0);

  const selectBad = await conn.request('act', {
    verb: 'set',
    node: ids.dropdown,
    verbParams: { set: { kind: 'select', index: 9 } },
  });
  result.setSelectBadIndex = errorCode(selectBad) === 'INVALID_ARGS';

  const kindMismatch = await conn.request('act', {
    verb: 'set',
    node: ids.slider,
    verbParams: { set: { kind: 'toggle', value: true } },
  });
  result.setKindMismatch = errorCode(kindMismatch) === 'INVALID_ARGS';

  const missingKind = await conn.request('act', { verb: 'set', node: ids.toggle, verbParams: { set: {} } });
  result.setMissingKind = errorCode(missingKind) === 'INVALID_ARGS';

  // ----------------------------------------------------------------
  // drag
  // ----------------------------------------------------------------

  controls = await windowControls(conn);
  const scrollControl = findControl(controls, 'Scroll');
  const sliderControl = findControl(controls, 'Slider');

  if (!scrollControl || !sliderControl) {
    throw new Error('夹具窗口缺少 Scroll / Slider 控件');
  }

  const scrollBefore = scrollControl.value;
  const scrollTo = rectPoint(scrollControl, 0.5, 0.1);
  const dragScroll = await conn.request(
    'act',
    {
      verb: 'drag',
      node: ids.scroll,
      verbParams: { drag: { from: ids.scroll, to: scrollTo, durationMs: 600 } },
    },
    30000,
  );
  notes.push('drag scroll => ' + JSON.stringify(dragScroll).slice(0, 400));
  result.dragScroll = Boolean(
    dragScroll.result &&
      dragScroll.result.executed === true &&
      dragScroll.result.mode === 'scroll' &&
      dragScroll.result.valueAfter &&
      typeof dragScroll.result.valueAfter.y === 'number' &&
      scrollBefore &&
      Math.abs(dragScroll.result.valueAfter.y - scrollBefore.y) > 0.01,
  );

  const sliderBefore = sliderControl.value;
  const sliderTo = rectPoint(sliderControl, 0.95, 0.5);
  const dragGesture = await conn.request(
    'act',
    {
      verb: 'drag',
      node: ids.slider,
      verbParams: { drag: { from: ids.slider, to: sliderTo, durationMs: 500 } },
    },
    30000,
  );
  notes.push('drag gesture => ' + JSON.stringify(dragGesture).slice(0, 400));
  result.dragGesture = Boolean(
    dragGesture.result &&
      dragGesture.result.executed === true &&
      dragGesture.result.mode === 'gesture' &&
      typeof dragGesture.result.valueAfter === 'number' &&
      typeof sliderBefore === 'number' &&
      Math.abs(dragGesture.result.valueAfter - sliderBefore) > 0.5,
  );

  const dragMissing = await conn.request('act', {
    verb: 'drag',
    node: ids.scroll,
    verbParams: { drag: { from: ids.scroll } },
  });
  result.dragMissingEndpoint = errorCode(dragMissing) === 'INVALID_ARGS';

  const dragUnsupported = await conn.request('act', {
    verb: 'drag',
    node: ids.scroll,
    verbParams: { drag: { from: ids.disabled, to: scrollTo, durationMs: 300 } },
  });
  notes.push('drag unsupported => ' + JSON.stringify(dragUnsupported).slice(0, 300));
  result.dragUnsupportedTarget = errorCode(dragUnsupported) === 'INVALID_ARGS';

  // 拖拽中途暂停：必须中止并回 GAME_PAUSED，且带完成比例。
  const pausedDrag = conn.request(
    'act',
    {
      verb: 'drag',
      node: ids.scroll,
      verbParams: { drag: { from: ids.scroll, to: scrollTo, durationMs: 3000 } },
    },
    30000,
  );
  await sleep(300);
  await controlRequest(pauseRequestPath, pauseAckPath, '暂停');
  const pausedDragResult = await pausedDrag;
  notes.push('drag abort paused => ' + JSON.stringify(pausedDragResult).slice(0, 400));
  result.dragAbortPaused = Boolean(
    errorCode(pausedDragResult) === 'GAME_PAUSED' &&
      typeof errorMessage(pausedDragResult) === 'string' &&
      errorMessage(pausedDragResult).includes('已完成'),
  );

  // 暂停期间：字段类动作回 GAME_PAUSED，只读 observe 仍可用。
  const pausedSet = await conn.request('act', {
    verb: 'set',
    node: ids.toggle,
    verbParams: { set: { kind: 'toggle', value: false } },
  });
  result.pausedRejected = errorCode(pausedSet) === 'GAME_PAUSED';

  const pausedObserve = await conn.request('observe', { view: 'window', window: WINDOW });
  result.readOnlyWhilePaused = Boolean(pausedObserve.result && Array.isArray(pausedObserve.result.controls));

  await controlRequest(resumeRequestPath, resumeAckPath, '恢复');
  await sleep(300);

  const unknown = await conn.request('act', { verb: 'swipe', node: ids.toggle });
  result.unknownVerb = errorCode(unknown) === 'UNSUPPORTED';

  // 拖拽中途关窗口：必须中止并回 GAME_ERROR，且带完成比例。
  const closedDrag = conn.request(
    'act',
    {
      verb: 'drag',
      node: ids.scroll,
      verbParams: { drag: { from: ids.scroll, to: scrollTo, durationMs: 3000 } },
    },
    30000,
  );
  await sleep(300);
  await callLua('GameAgent.TestCloseWindow', [WINDOW]);
  const closedDragResult = await closedDrag;
  notes.push('drag abort closed => ' + JSON.stringify(closedDragResult).slice(0, 400));
  result.dragAbortWindowClosed = Boolean(
    errorCode(closedDragResult) === 'GAME_ERROR' &&
      typeof errorMessage(closedDragResult) === 'string' &&
      errorMessage(closedDragResult).includes('已完成'),
  );

  // 环境复原：把夹具窗口重新开回来（后面的回归要用）。
  await callLua('GameAgent.TestOpenWindow', [WINDOW]);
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

    console.log(ok ? 'VERBS_SMOKE=PASS' : 'VERBS_SMOKE=FAIL');
    process.exit(0);
  });
