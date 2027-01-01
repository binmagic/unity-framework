/**
 * [INPUT]: 依赖 @modelcontextprotocol/sdk、zod、src/gateway、src/render/text、src/rules、src/errors、src/types
 * [OUTPUT]: 对外提供 registerTools（固定 14 个 MCP 工具）
 * [POS]: T7.3 工具面。工具数恒定 14 个——不为每个玩法加工具，客户端每次会话都要为工具列表付 token
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 约定：
 * - 每个工具都返回 `content[0].text`（自足可读）+ `structuredContent`（原始对象）双通道；
 * - 失败一律 `isError: true`，文本首行 `✗ <code> <message>`，次行 hint；
 * - `confirm` 只在网关侧消费，**不进桥协议**。
 */
import type { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import type { CallToolResult } from '@modelcontextprotocol/sdk/types.js';
import { z } from 'zod';

import { GatewayError, type BridgeErrorPayload } from './errors.js';
import type { Gateway } from './gateway.js';
import {
  renderDescribe,
  renderError,
  renderEvents,
  renderHelp,
  renderIntro,
  renderManifest,
  renderQuery,
  renderReceipt,
  renderSnapshot,
  renderWait,
} from './render/text.js';
import { RULES_TEXT } from './rules.js';
import type {
  Control,
  EventsResult,
  IntroResult,
  ManifestResult,
  QueryResult,
  Receipt,
  Snapshot,
  WaitResult,
} from './types.js';

const SCREEN_BUDGET_TOKENS = 800;
const OTHER_BUDGET_TOKENS = 1200;

function textResult(text: string, structured?: unknown): CallToolResult {
  const result: CallToolResult = { content: [{ type: 'text', text }] };
  if (structured !== undefined && structured !== null && typeof structured === 'object') {
    result.structuredContent = structured as Record<string, unknown>;
  }
  return result;
}

function errorResult(payload: BridgeErrorPayload): CallToolResult {
  return {
    content: [{ type: 'text', text: renderError(payload) }],
    structuredContent: { ok: false, error: payload },
    isError: true,
  };
}

function gatewayErrorResult(error: unknown): CallToolResult {
  const gatewayError =
    error instanceof GatewayError
      ? error
      : new GatewayError('GAME_ERROR', (error as Error)?.message ?? String(error), null);
  return errorResult(gatewayError.toPayload());
}

type ReadOutcome = { ok: true; result: unknown } | { ok: false; payload: BridgeErrorPayload };

async function readBridge(gateway: Gateway, method: string, params: Record<string, unknown> = {}): Promise<ReadOutcome> {
  try {
    const outcome = await gateway.read(method, params);
    if (outcome.ok) {
      // 只读工具的结果一律当对象用。桥回了 null / 非对象时宁可报错，也不要让下游解引用炸成
      // 「Cannot read properties of null」——那种文本对 Agent 毫无意义。
      if (outcome.result === null || typeof outcome.result !== 'object') {
        return {
          ok: false,
          payload: {
            code: 'GAME_ERROR',
            message: `桥回给 ${method} 的结果不是对象`,
            hint: '报告用户；不要伪造结果',
            retryable: false,
            jsonRpcCode: -32000,
          },
        };
      }
      return { ok: true, result: outcome.result };
    }
    return { ok: false, payload: outcome.error };
  } catch (error) {
    return {
      ok: false,
      payload:
        error instanceof GatewayError
          ? error.toPayload()
          : new GatewayError('GAME_ERROR', (error as Error)?.message ?? String(error), null).toPayload(),
    };
  }
}

function notAnObject(method: string): BridgeErrorPayload {
  return {
    code: 'GAME_ERROR',
    message: `桥回给 ${method} 的回执不是对象`,
    hint: '报告用户；不要伪造结果',
    retryable: false,
    jsonRpcCode: -32000,
  };
}

function dropUndefined(params: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(params)) {
    if (value !== undefined) {
      out[key] = value;
    }
  }
  return out;
}

// ------------------------------------------------------------------
// 观察面：filter（网关侧实现）
// ------------------------------------------------------------------

interface ObserveFilter {
  kind?: string | string[];
  tag?: string;
  text?: string;
}

function applyFilter(snapshot: Snapshot, filter: ObserveFilter | undefined): { snapshot: Snapshot; note: string | null } {
  if (!filter || Object.keys(filter).length === 0) {
    return { snapshot, note: null };
  }
  const controls = Array.isArray(snapshot.controls) ? snapshot.controls : [];
  const kinds = filter.kind === undefined ? null : Array.isArray(filter.kind) ? filter.kind : [filter.kind];
  const text = filter.text?.toLowerCase();

  const kept = controls.filter((control: Control) => {
    if (kinds && !kinds.includes(control.kind ?? '')) {
      return false;
    }
    if (filter.tag !== undefined) {
      const tags = Array.isArray(control.tags) ? control.tags : [];
      if (!tags.includes(filter.tag)) {
        return false;
      }
    }
    if (text !== undefined) {
      const haystack = `${control.id} ${control.alias ?? ''} ${control.label ?? ''}`.toLowerCase();
      if (!haystack.includes(text)) {
        return false;
      }
    }
    return true;
  });

  const filtered: Snapshot = { ...snapshot, controls: kept };
  filtered['_gatewayFilter'] = {
    applied: true,
    kept: kept.length,
    total: controls.length,
    filter,
  };
  const note = `filter: 保留 ${kept.length} / ${controls.length} 个控件（网关侧过滤，桥未实现 filter）`;
  return { snapshot: filtered, note };
}

// ------------------------------------------------------------------
// 工具注册
// ------------------------------------------------------------------

export function registerTools(server: McpServer, gateway: Gateway): void {
  // ---- 1. game_help ----
  server.registerTool(
    'game_help',
    {
      title: '操作守则与本游戏最短上手',
      description:
        '返回操作守则（12 条 + 反模式）与本游戏的能力目录摘要。**操作游戏前先调它**；' +
        'topic=rules 只要守则，topic=quickstart 只要能力目录，缺省两者都给。桥没连上时仍会返回守则。',
      inputSchema: {
        topic: z.enum(['rules', 'quickstart']).optional().describe('rules=只回守则；quickstart=只回能力目录'),
      },
      annotations: { readOnlyHint: true, openWorldHint: false },
    },
    async ({ topic }) => {
      const manifestOutcome = await readBridge(gateway, 'manifest', { section: 'all' });
      const manifest = manifestOutcome.ok ? (manifestOutcome.result as ManifestResult) : null;
      const manifestError = manifestOutcome.ok ? null : `${manifestOutcome.payload.code} ${manifestOutcome.payload.message}`;

      const text = renderHelp({
        rulesText: RULES_TEXT,
        manifest,
        manifestError,
        topic: topic ?? 'all',
      });

      return textResult(text, {
        topic: topic ?? 'all',
        rules: RULES_TEXT,
        manifest,
        manifestError,
      });
    },
  );

  // ---- 2. game_manifest ----
  server.registerTool(
    'game_manifest',
    {
      title: '能力目录',
      description:
        '列出本游戏暴露的能力：queries / actions / playbooks / states / events / aliases。' +
        '默认只回 id + 一句话；detail=true 才带参数 schema。自定义动作要先在这里找到 id。',
      inputSchema: {
        section: z
          .enum(['all', 'queries', 'actions', 'playbooks', 'states', 'events', 'aliases'])
          .optional()
          .describe('缺省 all'),
        detail: z.boolean().optional().describe('true 才带 params schema'),
      },
      annotations: { readOnlyHint: true, openWorldHint: false },
    },
    async ({ section, detail }) => {
      const outcome = await readBridge(gateway, 'manifest', dropUndefined({ section, detail }));
      if (!outcome.ok) {
        return errorResult(outcome.payload);
      }
      const manifest = outcome.result as ManifestResult;
      return textResult(renderManifest(manifest), manifest);
    },
  );

  // ---- 3. game_describe ----
  server.registerTool(
    'game_describe',
    {
      title: '单项详情',
      description:
        '看某个 query / action / alias / playbook / state / event 的参数 schema、风险等级、前置条件与示例。' +
        '调 game_invoke 之前先 describe 一次，别猜参数。',
      inputSchema: {
        kind: z.enum(['query', 'action', 'alias', 'playbook', 'state', 'event']),
        id: z.string().min(1).describe('manifest 里列出的 id'),
      },
      annotations: { readOnlyHint: true, openWorldHint: false },
    },
    async ({ kind, id }) => {
      const outcome = await readBridge(gateway, 'describe', { kind, id });
      if (!outcome.ok) {
        return errorResult(outcome.payload);
      }
      const data = (outcome.result ?? {}) as Record<string, unknown>;
      return textResult(renderDescribe(kind, id, data), data);
    },
  );

  // ---- 4. game_observe ----
  server.registerTool(
    'game_observe',
    {
      title: '观察界面',
      description:
        '取一份界面快照：flow / 窗口栈 / 可操作控件（nodeId · kind · label · state）/ hints / gameplay。' +
        'view=screen 缺省；window 看单窗口全量；node 看单控件全字段与父子链；tree 看层级；diff 与上一次 observe 比。' +
        '动作带的 expectSeq 就取这里的 seq。filter 是网关侧过滤（kind / tag / text），桥未实现 filter。',
      inputSchema: {
        view: z.enum(['screen', 'window', 'node', 'tree', 'diff']).optional().describe('缺省 screen'),
        window: z.string().optional().describe('view=window/tree 时必填'),
        node: z.string().optional().describe('view=node 时必填（nodeId 或 @alias）'),
        filter: z
          .object({
            kind: z.union([z.string(), z.array(z.string())]).optional(),
            tag: z.string().optional(),
            text: z.string().optional().describe('对 id / alias / label 做不区分大小写的子串匹配'),
          })
          .optional(),
        sinceSeq: z.number().int().nonnegative().optional().describe('要求返回的 seq 不早于它；桥节流缓存导致落后时会重试一次，仍落后回 NODE_STALE'),
        detail: z.boolean().optional().describe('true 带更多字段（label 全文、rect 等）'),
      },
      annotations: { readOnlyHint: true, openWorldHint: false },
    },
    async ({ view, window, node, filter, sinceSeq, detail }) => {
      const resolvedView = view ?? 'screen';
      const bridgeParams = dropUndefined({ view: resolvedView, window, node, detail });

      let outcome = await readBridge(gateway, 'observe', bridgeParams);
      if (!outcome.ok) {
        return errorResult(outcome.payload);
      }

      let snapshot = outcome.result as Snapshot;
      gateway.noteSeq(snapshot.seq);

      if (typeof sinceSeq === 'number' && typeof snapshot.seq === 'number' && snapshot.seq < sinceSeq) {
        // 桥对 observe 有 100ms 单槽节流缓存；等一个窗口再取一次，别把旧快照当新界面。
        await new Promise((resolve) => setTimeout(resolve, 150));
        outcome = await readBridge(gateway, 'observe', bridgeParams);
        if (!outcome.ok) {
          return errorResult(outcome.payload);
        }
        snapshot = outcome.result as Snapshot;
        gateway.noteSeq(snapshot.seq);

        if (typeof snapshot.seq === 'number' && snapshot.seq < sinceSeq) {
          return errorResult({
            code: 'NODE_STALE',
            message: `拿到的快照 seq=${snapshot.seq} 早于 sinceSeq=${sinceSeq}`,
            hint: '用这份新快照重新决策；桥可能仍在节流窗口内',
            retryable: true,
            snapshot,
            jsonRpcCode: -32000,
          });
        }
      }

      const filtered = applyFilter(snapshot, filter as ObserveFilter | undefined);
      const budget = resolvedView === 'screen' ? SCREEN_BUDGET_TOKENS : OTHER_BUDGET_TOKENS;
      let text = renderSnapshot(filtered.snapshot, { view: resolvedView, budgetTokens: budget });
      if (filtered.note) {
        text = `${text}\n${filtered.note}`;
      }
      if (resolvedView === 'diff' && typeof sinceSeq === 'number') {
        text = `${text}\n注意：桥侧 diff 的基线是「上一次 observe」，不是 sinceSeq（sinceSeq 语义未落地）`;
      }
      return textResult(text, filtered.snapshot);
    },
  );

  // ---- 5. game_query ----
  server.registerTool(
    'game_query',
    {
      title: '读玩法数据',
      description:
        '只读查询：内建 core.session / core.flow / core.logs / core.errors / core.config，以及 manifest 里声明的 query。' +
        '返回 { atSeq, data, truncated? }；数组结果用 cursor / limit 分页。',
      inputSchema: {
        id: z.string().min(1).describe('query id'),
        params: z.record(z.unknown()).optional().describe('按 game_describe 的 schema 传'),
        cursor: z.string().optional().describe('上一次返回的 truncated.more'),
        limit: z.number().int().positive().optional().describe('数组分页上限（桥侧默认 200 / 上限 1000）'),
      },
      annotations: { readOnlyHint: true, openWorldHint: false },
    },
    async ({ id, params, cursor, limit }) => {
      const outcome = await readBridge(gateway, 'query', dropUndefined({ id, params, cursor, limit }));
      if (!outcome.ok) {
        return errorResult(outcome.payload);
      }
      const result = outcome.result as QueryResult;
      gateway.noteSeq(result.atSeq);
      return textResult(renderQuery(id, result), result);
    },
  );

  // ---- 6. game_events ----
  server.registerTool(
    'game_events',
    {
      title: '事件流',
      description:
        '拉取事件（window.opened / toast / error / gameplay.* 等），seq 升序。' +
        '不传 since 时用上一次返回的 lastSeq（会话内记忆，仅省 token）。evicted 变大说明可能漏过事件，应重新 observe。',
      inputSchema: {
        since: z.number().int().nonnegative().optional().describe('游标；缺省用上次 lastSeq'),
        type: z.string().optional().describe('按事件类型过滤（如 gameplay.demo）'),
        limit: z.number().int().positive().optional().describe('缺省 200，上限 512'),
      },
      annotations: { readOnlyHint: true, openWorldHint: false },
    },
    async ({ since, type, limit }) => {
      const remembered = gateway.bridge.rememberedEventSeq;
      const effectiveSince = since ?? remembered ?? undefined;
      const outcome = await readBridge(gateway, 'events', dropUndefined({ since: effectiveSince, type, limit }));
      if (!outcome.ok) {
        return errorResult(outcome.payload);
      }
      const result = outcome.result as EventsResult;
      if (typeof result.lastSeq === 'number') {
        gateway.bridge.rememberEventSeq(result.lastSeq);
        gateway.noteSeq(result.lastSeq);
      }
      return textResult(renderEvents(result), result);
    },
  );

  // ---- 7. game_screenshot ----
  server.registerTool(
    'game_screenshot',
    {
      title: '截图（增强，可选）',
      description:
        '抓一帧界面并以图片返回。**增强不是前提**：纯文本路径靠 game_observe 就够。' +
        'node 只截某个控件；annotate 画 nodeId 框；maxWidth 降采样（64–7680）。',
      inputSchema: {
        node: z.string().optional().describe('只截某个控件'),
        annotate: z.boolean().optional().describe('画 nodeId 框'),
        maxWidth: z.number().int().positive().optional().describe('降采样宽度上限（64–7680）'),
        requestId: z.string().optional().describe('幂等键（桥侧 TTL 30s / 256 条）'),
      },
      annotations: { readOnlyHint: true, openWorldHint: false },
    },
    async ({ node, annotate, maxWidth, requestId }) => {
      const outcome = await readBridge(
        gateway,
        'screenshot',
        dropUndefined({ node, annotate, maxWidth, requestId }),
      );
      if (!outcome.ok) {
        return errorResult(outcome.payload);
      }
      const data = (outcome.result ?? {}) as Record<string, unknown>;
      const base64 = typeof data['base64'] === 'string' ? data['base64'] : '';
      const mime = typeof data['mime'] === 'string' ? data['mime'] : 'image/jpeg';
      if (base64 === '') {
        return errorResult({
          code: 'GAME_ERROR',
          message: '桥回了截图结果但没有 base64 数据',
          hint: '报告用户；不要伪造截图',
          retryable: false,
          jsonRpcCode: -32000,
        });
      }
      const rect = data['rect'];
      const width = typeof data['width'] === 'number' ? data['width'] : null;
      const height = typeof data['height'] === 'number' ? data['height'] : null;
      const quality = typeof data['quality'] === 'number' ? data['quality'] : null;
      const replayed = data['replayed'] === true;
      const bytes = Math.round((base64.length * 3) / 4);
      const sizeText = width !== null && height !== null ? ` · ${width}x${height}` : '';
      const qualityText = quality !== null ? ` · q${quality}` : '';
      const text = `截图 ${mime}${sizeText} · ${Math.round(bytes / 1024)}KB${qualityText}${Array.isArray(rect) ? ` · rect=${JSON.stringify(rect)}` : ''}${replayed ? ' · replayed' : ''}`;
      return {
        content: [
          { type: 'image', data: base64, mimeType: mime },
          { type: 'text', text },
        ],
        structuredContent: {
          mime,
          rect: rect ?? null,
          width,
          height,
          quality,
          bytes,
          replayed,
        },
      };
    },
  );

  // ---- 8. game_wait ----
  server.registerTool(
    'game_wait',
    {
      title: '等落定',
      description:
        '等条件收敛：until=stable（界面静下来）/ node（某控件出现、可用或消失）/ event（某类事件）/ ms（硬等，上限 5000）。' +
        '不要用 sleep 盲等。超时回 TIMEOUT 并附当时快照，由你决定下一步。',
      inputSchema: {
        until: z.enum(['stable', 'node', 'event', 'ms']),
        timeoutMs: z.number().int().positive().max(60000).optional().describe('缺省 5000，上限 60000'),
        node: z.string().optional().describe('until=node 时必填'),
        state: z.enum(['visible', 'enabled', 'gone']).optional().describe('until=node 的目标状态，缺省 visible'),
        type: z.string().optional().describe('until=event 的事件类型'),
        where: z.record(z.unknown()).optional().describe('until=event 的字段等值过滤'),
        ms: z.number().int().positive().max(5000).optional().describe('until=ms 的时长，硬上限 5000'),
      },
      annotations: { readOnlyHint: true, openWorldHint: false },
    },
    async ({ until, timeoutMs, node, state, type, where, ms }) => {
      const outcome = await readBridge(gateway, 'wait', dropUndefined({ until, timeoutMs, node, state, type, where, ms }));
      if (!outcome.ok) {
        return errorResult(outcome.payload);
      }
      const result = outcome.result as WaitResult;
      gateway.noteSeq(result.atSeq);
      return textResult(renderWait(result), result);
    },
  );

  // ---- 9–12. act 动词 ----
  const actCommon = {
    expectSeq: z.number().int().nonnegative().optional().describe('observe 的 seq；过期回 NODE_STALE 并附新快照'),
    requestId: z.string().optional().describe('幂等键（桥侧 TTL 30s / 256 条）'),
    dryRun: z.boolean().optional().describe('true 只做前置校验与计划，零注入'),
    confirm: z.boolean().optional().describe('网关侧风险确认；命中 requireConfirmRisk 时必须由用户同意后带 true 重试'),
  };

  async function runAct(
    tool: string,
    verb: string,
    node: string | null,
    verbParams: Record<string, unknown>,
    rest: { expectSeq?: number; requestId?: string; dryRun?: boolean; confirm?: boolean },
    wait: { wait?: 'stable'; waitTimeoutMs?: number } = {},
  ): Promise<CallToolResult> {
    const params = dropUndefined({
      verb,
      node: node ?? undefined,
      expectSeq: rest.expectSeq,
      requestId: rest.requestId,
      dryRun: rest.dryRun,
      verbParams: { [verb]: dropUndefined(verbParams) },
    });

    let result;
    try {
      result = await gateway.action({
        tool,
        method: 'act',
        params,
        actionId: `ui.${verb}`,
        node,
        confirm: rest.confirm,
        dryRun: rest.dryRun,
        auditParams: { verb, node, ...dropUndefined(verbParams), ...dropUndefined(rest) },
      });
    } catch (error) {
      return gatewayErrorResult(error);
    }

    if (!result.outcome.ok) {
      return errorResult(result.outcome.error);
    }

    const raw = result.outcome.result;
    if (raw === null || typeof raw !== 'object') {
      return errorResult(notAnObject('act'));
    }
    const receipt = raw as Receipt;
    let text = renderReceipt(receipt);

    if (wait.wait === 'stable' && receipt.ok !== false && rest.dryRun !== true) {
      // 动作默认不等落定；wait=stable 是网关侧便利：动作成功后再等一次静定。
      const waited = await readBridge(gateway, 'wait', {
        until: 'stable',
        timeoutMs: wait.waitTimeoutMs ?? 3000,
      });
      if (waited.ok) {
        text += `\n${renderWait(waited.result as WaitResult)}`;
      } else {
        text += `\n${renderError(waited.payload)}`;
      }
    }

    return receipt.ok === false
      ? { content: [{ type: 'text', text }], structuredContent: receipt as Record<string, unknown>, isError: true }
      : textResult(text, receipt);
  }

  server.registerTool(
    'game_click',
    {
      title: '点击',
      description:
        '点击一个控件。node 用 observe 返回的 nodeId 或 @alias。带 expectSeq 防过期；' +
        'wait="stable" 会在点击后再等界面静定（需要等动画/网络时用它，别盲等）。',
      inputSchema: {
        node: z.string().min(1).describe('nodeId 或 @alias'),
        point: z
          .tuple([z.number(), z.number()])
          .optional()
          .describe('rect 内归一化点 [nx, ny]（左上原点 0..1）；不给点中心'),
        wait: z.enum(['stable']).optional().describe('点击后等界面静定'),
        waitTimeoutMs: z.number().int().positive().max(60000).optional().describe('wait=stable 的超时，缺省 3000'),
        ...actCommon,
      },
      annotations: { readOnlyHint: false, idempotentHint: false, openWorldHint: false },
    },
    async ({ node, point, wait, waitTimeoutMs, expectSeq, requestId, dryRun, confirm }) =>
      runAct('game_click', 'click', node, { point }, { expectSeq, requestId, dryRun, confirm }, { wait, waitTimeoutMs }),
  );

  server.registerTool(
    'game_input',
    {
      title: '输入文本',
      description: '向输入框写入文本。submit=true 会顺带提交；clear=true 先清空。写入后回执带 valueAfter 回读值。',
      inputSchema: {
        node: z.string().min(1).describe('nodeId 或 @alias'),
        text: z.string().describe('要写入的文本（审计只记长度，不记内容）'),
        submit: z.boolean().optional(),
        clear: z.boolean().optional(),
        ...actCommon,
      },
      annotations: { readOnlyHint: false, idempotentHint: false, openWorldHint: false },
    },
    async ({ node, text, submit, clear, expectSeq, requestId, dryRun, confirm }) =>
      runAct('game_input', 'input', node, { text, submit, clear }, { expectSeq, requestId, dryRun, confirm }),
  );

  server.registerTool(
    'game_set',
    {
      title: '赋值（开关 / 滑条 / 选项）',
      description:
        '给控件赋值。kind 必填（桥侧契约要求）：toggle 传 value 布尔；slider 传 value 数值；' +
        'select 传 index（选项下标）。值没变时回执带 noop=true。',
      inputSchema: {
        node: z.string().min(1).describe('nodeId 或 @alias'),
        kind: z.enum(['toggle', 'slider', 'select']).describe('桥侧契约要求显式给 kind'),
        value: z.unknown().optional().describe('toggle=布尔；slider=数值；select 一般用 index'),
        index: z.number().int().nonnegative().optional().describe('select 的选项下标'),
        ...actCommon,
      },
      annotations: { readOnlyHint: false, idempotentHint: false, openWorldHint: false },
    },
    async ({ node, kind, value, index, expectSeq, requestId, dryRun, confirm }) =>
      runAct('game_set', 'set', node, { kind, value, index }, { expectSeq, requestId, dryRun, confirm }),
  );

  server.registerTool(
    'game_drag',
    {
      title: '拖动 / 滑动手势',
      description:
        '从一个点拖到另一个点。from / to 可以是 nodeId / @alias，或 { x, y } 归一化屏幕坐标。' +
        '回执带 mode（scroll 或 gesture），说明这次被判定成了哪种。',
      inputSchema: {
        from: z.union([z.string(), z.object({ x: z.number(), y: z.number() })]),
        to: z.union([z.string(), z.object({ x: z.number(), y: z.number() })]),
        durationMs: z.number().int().positive().max(3000).optional().describe('缺省 300，上限 3000'),
        ...actCommon,
      },
      annotations: { readOnlyHint: false, idempotentHint: false, openWorldHint: false },
    },
    async ({ from, to, durationMs, expectSeq, requestId, dryRun, confirm }) =>
      runAct('game_drag', 'drag', null, { from, to, durationMs }, { expectSeq, requestId, dryRun, confirm }),
  );

  // ---- 13. game_invoke ----
  server.registerTool(
    'game_invoke',
    {
      title: '执行游戏自定义动作',
      description:
        '执行 manifest 里声明的 action（macro 由桥逐步执行，handler 在 Lua 内执行）。' +
        '先 game_describe 看参数与风险；macro 失败即停，回执 steps[] 会标出失败步的 nodeId / code / hint。' +
        'dryRun=true 只出计划零注入。风险等级命中策略的 requireConfirmRisk 时，必须先取得用户同意再带 confirm=true 重试。',
      inputSchema: {
        id: z.string().min(1).describe('manifest 里的 action id'),
        params: z.record(z.unknown()).optional().describe('按 game_describe 的 schema'),
        ...actCommon,
      },
      annotations: { readOnlyHint: false, idempotentHint: false, openWorldHint: false },
    },
    async ({ id, params: actionParams, expectSeq, requestId, dryRun, confirm }) => {
      const bridgeParams = dropUndefined({
        id,
        params: actionParams,
        expectSeq,
        requestId,
        dryRun,
        // confirm 故意不下发：它是网关侧语义，进桥协议就等于让 Agent 自己绕过确认。
      });

      let result;
      try {
        result = await gateway.action({
          tool: 'game_invoke',
          method: 'invoke',
          params: bridgeParams,
          actionId: id,
          confirm,
          dryRun,
          auditParams: { id, params: actionParams, expectSeq, dryRun, confirm },
        });
      } catch (error) {
        return gatewayErrorResult(error);
      }

      if (!result.outcome.ok) {
        return errorResult(result.outcome.error);
      }

      const raw = result.outcome.result;
      if (raw === null || typeof raw !== 'object') {
        return errorResult(notAnObject('invoke'));
      }
      const receipt = raw as Receipt;
      const text = renderReceipt(receipt);
      return receipt.ok === false
        ? { content: [{ type: 'text', text }], structuredContent: receipt as Record<string, unknown>, isError: true }
        : textResult(text, receipt);
    },
  );

  // ---- 14. game_intro ----
  server.registerTool(
    'game_intro',
    {
      title: '开始介绍游戏玩法',
      description:
        '返回可直接讲给玩家的玩法说明与 Widget Map（只读，不操作界面、不触发引导）。' +
        'Widget Map 以控件为中心列出全局控件、所属界面、用途与跳转，配合 game_observe 可快速掌握整个游戏；' +
        'Pack 可通过 Registry.RegisterIntroProvider / RegisterWidgetMap 提供专属内容，未注册时框架基于能力目录与别名表降级生成。' +
        'detail=true 附详细上手步骤与别名。',
      inputSchema: {
        detail: z.boolean().optional().describe('true 附详细上手步骤与别名；缺省只回简明说明'),
      },
      annotations: { readOnlyHint: true, openWorldHint: false },
    },
    async ({ detail }) => {
      const outcome = await readBridge(gateway, 'intro', dropUndefined({ detail }));
      if (!outcome.ok) {
        return errorResult(outcome.payload);
      }
      const result = outcome.result as IntroResult;
      return textResult(renderIntro(result), result);
    },
  );
}

/** 工具面常量（doctor / 回归断言用）：必须恒定 14 个。 */
export const TOOL_NAMES = [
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
] as const;
