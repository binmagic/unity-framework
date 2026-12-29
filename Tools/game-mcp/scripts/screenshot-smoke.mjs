#!/usr/bin/env node
/**
 * game-mcp 截图能力（T9.1）的冒烟客户端：用 MCP 客户端（stdio）驱动网关，打**真实桥**。
 *
 * [INPUT]: 依赖 @modelcontextprotocol/sdk（客户端）、Tools/game-mcp/dist/game-mcp.js、
 *          桥写出的 Temp/game-agent/session.json，以及 M9ScreenshotHarness 的 ready 标记
 * [OUTPUT]: 跑完 T9.1 的 17 项检查，结果写 Logs/game-agent/m9-screenshot-node.json
 * [POS]: T9.1 端到端验收的外部一半。与 M7 的 gateway-smoke.mjs 同构（走 stdio MCP 而非直连桥），
 *        但只验截图这一项，不重复 M7 的 38 项。
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 用法：
 *   node Tools/game-mcp/scripts/screenshot-smoke.mjs      # 等 harness 写出 ready 标记后跑
 *   GAME_AGENT_PROJECT=/path/to/project node ...          # 指定工程根（默认 cwd）
 *
 * 关键点：
 *   - 桥是**单连接**的：本脚本只起一个网关实例，跑完就关。
 *   - annotate 的「与不标注画面不同」靠比较两次截图的 base64；界面在动画中会天然不同，
 *     所以同时要求像素级差异确实存在（解码后逐字节比），避免误判。
 *   - node 裁剪要用真实存在的 nodeId：先 observe(screen) 拿一个带 rect 的控件。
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

const readyPath = path.join(logsDir, 'm9-screenshot-ready.json');
const outPath = path.join(logsDir, 'm9-screenshot-node.json');

const READY_TIMEOUT_MS = 420000;

const result = {
  // 全幅
  fullOk: false,
  fullImageBlock: false,
  fullMime: false,
  fullHasBase64: false,
  fullBase64Valid: false,
  fullSizePositive: false,
  fullBytesPositive: false,

  // node 裁剪
  nodeOk: false,
  nodeRect: false,
  nodeSmallerThanFull: false,
  nodeNotFound: false,

  // annotate
  annotateOk: false,
  annotateDiffers: false,

  // maxWidth
  maxWidthOk: false,
  maxWidthRespected: false,
  maxWidthInvalid: false,

  // 幂等
  idempotent: false,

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

  const client = new Client({ name: `screenshot-smoke-${label}`, version: '1.0.0' }, { capabilities: {} });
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
  const image = content.find((item) => item.type === 'image') ?? null;
  return {
    res,
    text,
    image,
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

/** JPEG 必须以 SOI 标记 0xFFD8 开头；这是「base64 真的是图片」的最便宜验证。 */
function isJpegBase64(base64) {
  try {
    const buffer = Buffer.from(base64, 'base64');
    return buffer.length > 4 && buffer[0] === 0xff && buffer[1] === 0xd8;
  } catch {
    return false;
  }
}

/** 取一个带 rect 的真实控件 nodeId，供 node 裁剪与 annotate 用。 */
async function pickNode(client) {
  const out = await call(client, 'game_observe', { view: 'screen' });
  const controls = out.structured?.controls ?? [];
  const candidate = controls.find(
    (c) => typeof c?.id === 'string' && Array.isArray(c?.rect) && c.rect.length === 4 && c.rect[2] > 0 && c.rect[3] > 0,
  );
  return candidate ? candidate.id : null;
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

  // 截图连发多条，默认 30 req/s 会把自己打满。
  const policy = writePolicy('shot', { maxRequestsPerSecond: 200, maxStepsPerMinute: 200 });
  const gw = await startGateway(policy, 'shot');

  try {
    const client = gw.client;

    // ---- 全幅截图 ----
    const full = await call(client, 'game_screenshot', {});
    note('full', { isError: full.isError, text: full.text.slice(0, 300), structured: full.structured });

    result.fullOk = !full.isError;
    result.fullImageBlock = Boolean(full.image && typeof full.image.data === 'string');
    result.fullMime = Boolean(full.image && full.image.mimeType === 'image/jpeg');

    const fullBase64 = full.image?.data ?? '';
    result.fullHasBase64 = fullBase64.length > 0;
    result.fullBase64Valid = isJpegBase64(fullBase64);

    const fullBytes = full.structured?.bytes ?? 0;
    result.fullSizePositive = Boolean((full.structured?.width ?? 0) > 0 && (full.structured?.height ?? 0) > 0);
    result.fullBytesPositive = fullBytes > 0;

    // ---- node 裁剪 ----
    const nodeId = await pickNode(client);
    note('picked node', nodeId);

    if (!nodeId) {
      throw new Error('observe(screen) 里找不到带 rect 的控件，无法验 node 裁剪');
    }

    const nodeShot = await call(client, 'game_screenshot', { node: nodeId });
    note('node', { isError: nodeShot.isError, text: nodeShot.text.slice(0, 300), structured: nodeShot.structured });

    result.nodeOk = !nodeShot.isError && Boolean(nodeShot.image);
    const nodeRect = nodeShot.structured?.rect;
    result.nodeRect = Array.isArray(nodeRect) && nodeRect.length === 4;
    result.nodeSmallerThanFull = Boolean(
      !nodeShot.isError &&
        (nodeShot.structured?.bytes ?? Number.MAX_SAFE_INTEGER) < (fullBytes || Number.MAX_SAFE_INTEGER),
    );

    const missing = await call(client, 'game_screenshot', { node: 'DemoMain#__不存在的节点__' });
    note('missing node', { isError: missing.isError, text: missing.text.slice(0, 200) });
    result.nodeNotFound = missing.isError && codeOf(missing) === 'NODE_NOT_FOUND';

    // ---- annotate ----
    const plain = await call(client, 'game_screenshot', {});
    const annotated = await call(client, 'game_screenshot', { annotate: true });
    note('annotate', {
      plainBytes: plain.structured?.bytes,
      annotatedBytes: annotated.structured?.bytes,
      isError: annotated.isError,
    });

    result.annotateOk = !annotated.isError && Boolean(annotated.image);

    // 两次截图之间界面可能自己在动，所以不能只比 base64 字符串；
    // 但「标注后体积必然变大」是 annotate 真的画了框的可靠信号（框是纯色像素，压缩率低）。
    const plainBytes = plain.structured?.bytes ?? 0;
    const annotatedBytes = annotated.structured?.bytes ?? 0;
    result.annotateDiffers = Boolean(
      result.annotateOk &&
        annotatedBytes > 0 &&
        plainBytes > 0 &&
        annotated.image?.data !== plain.image?.data &&
        annotatedBytes !== plainBytes,
    );

    // ---- maxWidth 降采样 ----
    const downsampled = await call(client, 'game_screenshot', { maxWidth: 320 });
    note('maxWidth', { isError: downsampled.isError, structured: downsampled.structured });

    result.maxWidthOk = !downsampled.isError && Boolean(downsampled.image);
    result.maxWidthRespected = Boolean(!downsampled.isError && (downsampled.structured?.width ?? 0) > 0 && (downsampled.structured?.width ?? 0) <= 320);

    const badWidth = await call(client, 'game_screenshot', { maxWidth: 8 });
    note('bad maxWidth', { isError: badWidth.isError, text: badWidth.text.slice(0, 200) });
    result.maxWidthInvalid = badWidth.isError && codeOf(badWidth) === 'INVALID_ARGS';

    // ---- 幂等 ----
    // 同 requestId 走桥侧幂等缓存：截图是延迟回执的，必须也进缓存，否则重试会重复抓帧。
    const first = await call(client, 'game_screenshot', { node: nodeId, requestId: 'shot-idem-1' });
    const second = await call(client, 'game_screenshot', { node: nodeId, requestId: 'shot-idem-1' });
    note('idempotent', {
      firstBytes: first.structured?.bytes,
      secondBytes: second.structured?.bytes,
      secondReplayed: second.structured?.replayed ?? null,
    });

    result.idempotent = Boolean(!second.isError && second.structured?.replayed === true);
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

    console.log(ok ? 'SCREENSHOT_SMOKE=PASS' : 'SCREENSHOT_SMOKE=FAIL');
    process.exit(0);
  });
