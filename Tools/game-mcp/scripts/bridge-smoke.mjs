#!/usr/bin/env node
/**
 * game-mcp 桥的 M1 冒烟客户端。
 *
 * [INPUT]: 依赖 Node ≥ 22 的全局 WebSocket（undici），以及桥写出的 Temp/game-agent/session.json
 * [OUTPUT]: 跑完 hello / ping / 未知方法 / 未实现方法 / 单连接门禁 / 重连 / 首帧非 hello 七项检查，
 *           把结果写到 Logs/game-agent/m1-bridge-node.json，供 Editor 侧的 M1BridgeHarness 读取
 * [POS]: M1 整体验收的外部一半（计划 T1 验收）。不需要 npm 依赖，可直接 node 运行
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 用法：
 *   node Tools/game-mcp/scripts/bridge-smoke.mjs            # 等桥就绪后跑
 *   GAME_AGENT_PROJECT=/path/to/project node ...            # 指定工程根（默认 cwd）
 */

import fs from 'node:fs';
import path from 'node:path';

const projectRoot = process.env.GAME_AGENT_PROJECT || process.cwd();
const logsDir = path.join(projectRoot, 'Logs', 'game-agent');
const readyPath = path.join(logsDir, 'm1-bridge-ready.json');
const sessionPath = path.join(projectRoot, 'Temp', 'game-agent', 'session.json');
const outPath = path.join(logsDir, 'm1-bridge-node.json');

const READY_TIMEOUT_MS = 180000;

const result = {
  hello: false,
  ping: false,
  unknownMethod: false,
  unimplemented: false,
  secondConnectionBusy: false,
  reconnect: false,
  nonHelloFirstFrame: false,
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
    this.unexpected = [];
    this.closed = false;
    this.closeCode = null;
    this.closeReason = '';

    this.ws = new WebSocket(url);
    this.opened = new Promise((resolve, reject) => {
      this.ws.addEventListener('open', () => resolve(this));
      this.ws.addEventListener('error', () => reject(new Error('连接失败: ' + url)));
    });

    this.ws.addEventListener('message', (event) => this.#onMessage(event.data));
    this.ws.addEventListener('close', (event) => {
      this.closed = true;
      this.closeCode = event.code;
      this.closeReason = event.reason || '';
      for (const [, entry] of this.pending) {
        entry.reject(new Error('连接已关闭 code=' + event.code));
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
      return;
    }

    this.unexpected.push(msg);
  }

  request(method, params, timeoutMs = 5000) {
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

  async waitUnexpected(timeoutMs = 3000) {
    const deadline = Date.now() + timeoutMs;
    while (Date.now() < deadline) {
      if (this.unexpected.length > 0) {
        return this.unexpected[0];
      }
      await sleep(50);
    }
    return null;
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

  // ---- 连接 A：hello / ping / 未知方法 / 未实现方法 ----
  const a = await connect(url);

  const hello = await a.request('hello', {
    token: session.token,
    gapVersion: '1.0.0',
    client: 'bridge-smoke',
  });
  result.hello = Boolean(
    hello.result &&
      hello.result.gapVersion === '1.0.0' &&
      hello.result.session &&
      hello.result.session.mode === 'editor' &&
      Array.isArray(hello.result.capabilities) &&
      hello.result.capabilities.length === 9 &&
      hello.result.game &&
      typeof hello.result.game.id === 'string',
  );
  notes.push('hello => ' + JSON.stringify(hello).slice(0, 300));

  const ping = await a.request('ping', {});
  result.ping = Boolean(
    ping.result &&
      typeof ping.result.timeMs === 'number' &&
      typeof ping.result.seq === 'number' &&
      typeof ping.result.paused === 'boolean',
  );
  notes.push('ping => ' + JSON.stringify(ping).slice(0, 200));

  const unknown = await a.request('definitely_not_a_method', {});
  result.unknownMethod = errorCode(unknown) === 'INVALID_ARGS' && jsonRpcCode(unknown) === -32602;
  notes.push('unknown => ' + JSON.stringify(unknown).slice(0, 200));

  const unimplemented = await a.request('observe', { view: 'screen' });
  result.unimplemented = errorCode(unimplemented) === 'UNSUPPORTED' && jsonRpcCode(unimplemented) === -32000;
  notes.push('observe => ' + JSON.stringify(unimplemented).slice(0, 200));

  // ---- 连接 B：A 仍在线，应被单连接门禁拒绝 ----
  const b = await connect(url);
  const busy = await b.waitUnexpected(3000);
  result.secondConnectionBusy = Boolean(busy) && errorCode(busy) === 'BRIDGE_BUSY' && jsonRpcCode(busy) === -32001;
  notes.push('second connection => ' + JSON.stringify(busy).slice(0, 200));
  b.close();

  // ---- 断开 A 后重连 ----
  a.close();
  await a.waitClosed(3000);
  await sleep(300);

  const c = await connect(url, 10, 300);
  const helloAgain = await c.request('hello', {
    token: session.token,
    gapVersion: '1.0.0',
    client: 'bridge-smoke-reconnect',
  });
  result.reconnect = Boolean(helloAgain.result && helloAgain.result.gapVersion === '1.0.0');
  notes.push('reconnect => ' + JSON.stringify(helloAgain).slice(0, 200));
  c.close();
  await c.waitClosed(3000);
  await sleep(300);

  // ---- 首帧不是 hello：应回 INVALID_ARGS 并断开 ----
  const d = await connect(url, 10, 300);
  const badFirst = await d.request('ping', {});
  const closed = await d.waitClosed(3000);
  result.nonHelloFirstFrame = errorCode(badFirst) === 'INVALID_ARGS' && closed;
  notes.push('non-hello first frame => ' + JSON.stringify(badFirst).slice(0, 200) + ' closed=' + closed);
}

main()
  .catch((e) => {
    result.error = String((e && e.message) || e);
  })
  .finally(() => {
    result.notes = notes;
    fs.mkdirSync(logsDir, { recursive: true });
    fs.writeFileSync(outPath, JSON.stringify(result, null, 2), 'utf8');
    const ok =
      result.hello &&
      result.ping &&
      result.unknownMethod &&
      result.unimplemented &&
      result.secondConnectionBusy &&
      result.reconnect &&
      result.nonHelloFirstFrame &&
      !result.error;
    console.log(ok ? 'BRIDGE_SMOKE=PASS' : 'BRIDGE_SMOKE=FAIL');
    console.log(JSON.stringify(result, null, 2));
  });
