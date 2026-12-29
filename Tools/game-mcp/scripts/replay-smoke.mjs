#!/usr/bin/env node
/**
 * game-mcp 录制回放（T9.2）的冒烟客户端：用 MCP 客户端（stdio）驱动网关，打**真实桥**，走一段真实动作序列。
 *
 * [INPUT]: 依赖 @modelcontextprotocol/sdk（客户端）、Tools/game-mcp/dist/game-mcp.js、
 *          桥写出的 Temp/game-agent/session.json，以及 M9ReplayHarness 的 ready 标记
 * [OUTPUT]: 跑完录制阶段的检查，结果写 Logs/game-agent/m9-replay-node.json
 * [POS]: T9.2 端到端验收的外部一半。**只负责录制阶段**——回放阶段由 harness 在 Editor 侧独立完成，
 *        客户端那时已经断开（这正是「无 Agent 参与下可重放」的验收点）。
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 用法：
 *   node Tools/game-mcp/scripts/replay-smoke.mjs      # 等 harness 写出 ready 标记后跑
 *   GAME_AGENT_PROJECT=/path/to/project node ...      # 指定工程根（默认 cwd）
 *
 * 关键点：
 *   - 桥是**单连接**的：本脚本只起一个网关实例，跑完就关。
 *   - 动作序列必须走真实状态变化（开窗 / 关窗），否则回放的断言没有意义。
 *   - 故意夹一条 dryRun 和若干只读探测；它们有没有被录进脚本由 harness 读脚本真判
 *     （客户端看不到脚本，在这里判等于写死 true）。
 */

import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const gatewayRoot = path.dirname(here);
const distEntry = path.join(gatewayRoot, 'dist', 'game-mcp.js');
const projectRoot = process.env.GAME_AGENT_PROJECT || process.cwd();
const logsDir = path.join(projectRoot, 'Logs', 'game-agent');

const readyPath = path.join(logsDir, 'm9-replay-ready.json');
const outPath = path.join(logsDir, 'm9-replay-node.json');

const READY_TIMEOUT_MS = 420000;

const result = {
  clickNextOk: false,
  secondOpened: false,
  clickBackOk: false,
  backToMain: false,
  error: '',
};

const notes = [];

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

function note(label, value) {
  notes.push(`${label} => ${typeof value === 'string' ? value : JSON.stringify(value).slice(0, 600)}`);
}

function codeOf(out) {
  const structured = out?.structured;
  if (structured && structured.error && typeof structured.error.code === 'string') {
    return structured.error.code;
  }
  return null;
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

  const client = new Client({ name: `replay-smoke-${label}`, version: '1.0.0' }, { capabilities: {} });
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
  const content = res.content ?? [];
  const text = content
    .filter((item) => item.type === 'text')
    .map((item) => item.text)
    .join('\n');
  return {
    res,
    text,
    structured: res.structuredContent ?? null,
    isError: res.isError === true,
  };
}

function writePolicy(name, data) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), `game-mcp-policy-${name}-`));
  const file = path.join(dir, 'policy.json');
  fs.writeFileSync(file, JSON.stringify(data, null, 2), 'utf8');
  return file;
}

/** 找控件 id：不硬编码窗口根名以外的东西。 */
async function findControl(client, windowName, suffix) {
  const out = await call(client, 'game_observe', { view: 'window', window: windowName });
  const controls = out.structured?.controls ?? [];
  return controls.find((c) => typeof c?.id === 'string' && c.id.endsWith(suffix))?.id ?? null;
}

async function waitForWindow(client, windowName, present, timeoutMs = 8000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const out = await call(client, 'game_observe', { view: 'screen' });
    const windows = out.structured?.windows ?? [];
    const found = windows.some((w) => w?.id === windowName);
    if (found === present) {
      return true;
    }
    await sleep(150);
  }
  return false;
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

  note('ready', JSON.parse(fs.readFileSync(readyPath, 'utf8')));

  const policy = writePolicy('replay', { maxRequestsPerSecond: 200, maxStepsPerMinute: 200 });
  const gw = await startGateway(policy, 'replay');

  try {
    const client = gw.client;

    const nextBtn = await findControl(client, 'DemoMain', 'Content/NextBtn');
    if (!nextBtn) {
      throw new Error('DemoMain 上找不到 NextBtn');
    }
    note('nextBtn', nextBtn);

    // ---- 夹一条 dryRun：它不该被录进脚本（语义不同，回放会真的执行）----
    const dry = await call(client, 'game_click', { node: nextBtn, dryRun: true });
    note('dryRun', { isError: dry.isError, text: dry.text.slice(0, 200) });

    // ---- 只读探测：observe / query / events 都不该进脚本 ----
    await call(client, 'game_observe', { view: 'screen' });
    await call(client, 'game_query', { id: 'core.session' });
    await call(client, 'game_events', {});

    // ---- 真实动作 1：点 NextBtn 打开 DemoSecond ----
    const clickNext = await call(client, 'game_click', { node: nextBtn, wait: 'stable' });
    note('clickNext', { isError: clickNext.isError, text: clickNext.text.slice(0, 400) });
    result.clickNextOk = !clickNext.isError;

    result.secondOpened = await waitForWindow(client, 'DemoSecond', true);
    note('secondOpened', result.secondOpened);

    const backBtn = await findControl(client, 'DemoSecond', 'Content/BackBtn');
    if (!backBtn) {
      throw new Error('DemoSecond 上找不到 BackBtn');
    }
    note('backBtn', backBtn);

    // ---- 真实动作 2：点 BackBtn 回到 DemoMain ----
    const clickBack = await call(client, 'game_click', { node: backBtn, wait: 'stable' });
    note('clickBack', { isError: clickBack.isError, text: clickBack.text.slice(0, 400) });
    result.clickBackOk = !clickBack.isError;

    result.backToMain = await waitForWindow(client, 'DemoSecond', false);
    note('backToMain', result.backToMain);

    // 注意：「dryRun / 只读探测有没有被录进脚本」**不在这里判定**——
    // 客户端看不到脚本，判了就是假的。由 harness 读落盘脚本逐字段真判。
  } finally {
    note('gateway stderr', gw.stderr().slice(0, 400));
    await gw.close();
  }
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
      .filter(([key]) => key !== 'error')
      .every(([, value]) => value === true);

    console.log(ok ? 'REPLAY_SMOKE=PASS' : 'REPLAY_SMOKE=FAIL');
    process.exit(0);
  });
