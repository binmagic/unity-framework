/**
 * [INPUT]: 依赖 src/bridge/client、src/policy/*、src/errors、src/types
 * [OUTPUT]: 对外提供 Gateway（工具层与桥之间的唯一通道：限流、策略闸、risk 解析、审计、seq 记忆）
 * [POS]: 无状态网关的「状态」都收在这里：当前连接、策略、限流窗口、最近 seq、describe 缓存、审计。
 *        工具层只管「参数 → 桥方法 → 渲染」，不该自己碰策略
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 */
import type { BridgeClient, BridgeOutcome } from './bridge/client.js';
import { GatewayError, type BridgeErrorPayload } from './errors.js';
import { AuditLog, sanitizeParams, type AuditRecord } from './policy/audit.js';
import {
  RateLimiter,
  checkPolicy,
  riskOfActionId,
  sessionAllowsGm,
  type PolicyCheckResult,
  type PolicyData,
} from './policy/policy.js';
import type { Receipt, Snapshot } from './types.js';

const DESCRIBE_CACHE_TTL_MS = 60000;

export interface GatewayOptions {
  projectRoot: string;
  bridge: BridgeClient;
  policy: PolicyData;
  audit: AuditLog;
}

export interface ActionCall {
  /** MCP 工具名（审计与回执用）。 */
  tool: string;
  method: 'act' | 'invoke';
  params: Record<string, unknown>;
  /** 桥侧 actionId（ui.click / 自定义动作 id）。 */
  actionId: string;
  /** 显式声明的 risk（invoke 用）；不给则按 actionId 前缀推。 */
  declaredRisk?: string;
  node?: string | null;
  confirm?: boolean;
  dryRun?: boolean;
  bypassUi?: boolean;
  /** 审计里记录的脱敏参数。 */
  auditParams: Record<string, unknown>;
}

export interface ActionResult {
  outcome: BridgeOutcome;
  /** 策略/限流在网关侧就拒了（没有发到桥）。 */
  denied: boolean;
  risk: string;
  receipt: Receipt | null;
}

function policyDeniedPayload(result: PolicyCheckResult): BridgeErrorPayload {
  const failure = result as Extract<PolicyCheckResult, { ok: false }>;
  return {
    code: 'POLICY_DENIED',
    message: failure.message,
    hint: failure.hint,
    retryable: false,
    jsonRpcCode: -32000,
  };
}

export class Gateway {
  readonly projectRoot: string;
  readonly bridge: BridgeClient;
  readonly policy: PolicyData;

  private readonly limiter: RateLimiter;
  private readonly audit: AuditLog;
  private lastSeq: number | null = null;
  private readonly describeCache = new Map<string, { at: number; data: Record<string, unknown> }>();

  constructor(options: GatewayOptions) {
    this.projectRoot = options.projectRoot;
    this.bridge = options.bridge;
    this.policy = options.policy;
    this.audit = options.audit;
    this.limiter = new RateLimiter(options.policy.maxRequestsPerSecond, options.policy.maxStepsPerMinute);
  }

  /** 最近一次已知的全局 seq（审计的 seqBefore）。 */
  get knownSeq(): number | null {
    return this.lastSeq;
  }

  noteSeq(seq: unknown): void {
    if (typeof seq === 'number' && Number.isFinite(seq)) {
      this.lastSeq = seq;
    }
  }

  private sessionId(): string {
    const hello = this.bridge.helloInfo;
    if (hello?.session?.id) {
      return hello.session.id;
    }
    const file = this.bridge.sessionFile;
    return file ? `pid:${file.pid}` : 'unknown';
  }

  /** 只读请求：过限流，不过策略闸（策略闸只管会改状态的动作）。 */
  async read(method: string, params: Record<string, unknown> = {}): Promise<BridgeOutcome> {
    const limit = this.limiter.tryRequest();
    if (!limit.ok) {
      return { ok: false, error: policyDeniedPayload(limit) };
    }
    return this.bridge.request(method, params);
  }

  /**
   * 动作请求：解析 risk → 策略闸（含 confirm）→ 限流 → 发桥 → 审计。
   *
   * 策略/限流拒绝时不发桥请求，但仍写审计——被拒的操作也要留痕。
   */
  async action(call: ActionCall): Promise<ActionResult> {
    const seqBefore = this.lastSeq;
    const started = Date.now();

    let risk = call.declaredRisk ?? riskOfActionId(call.actionId);
    let bypassUi = call.bypassUi === true;

    if (call.method === 'invoke' && call.declaredRisk === undefined) {
      const described = await this.describeAction(call.actionId);
      if (described) {
        if (typeof described['risk'] === 'string') {
          risk = described['risk'];
        }
        bypassUi = described['bypassUi'] === true;
      } else {
        // describe 拿不到就按最高估的 state_changing 走；宁可多问一次确认，不可漏判。
        risk = 'state_changing';
      }
    }

    const policyResult = checkPolicy(this.policy, {
      actionId: call.actionId,
      risk,
      node: call.node ?? null,
      confirm: call.confirm === true,
      sessionAllowGm: sessionAllowsGm(this.bridge.sessionFile),
    });

    if (!policyResult.ok) {
      this.#audit({
        tool: call.tool,
        actionId: call.actionId,
        target: call.node ?? null,
        params: call.auditParams,
        risk,
        ok: false,
        code: 'POLICY_DENIED',
        seqBefore,
        seqAfter: seqBefore,
        elapsedMs: Date.now() - started,
        gm: call.actionId.startsWith('gm.'),
        bypassUi,
        dryRun: call.dryRun === true,
        confirmed: call.confirm === true,
      });
      return { outcome: { ok: false, error: policyDeniedPayload(policyResult) }, denied: true, risk, receipt: null };
    }

    const rate = this.limiter.tryAction();
    if (!rate.ok) {
      this.#audit({
        tool: call.tool,
        actionId: call.actionId,
        target: call.node ?? null,
        params: call.auditParams,
        risk,
        ok: false,
        code: 'POLICY_DENIED',
        seqBefore,
        seqAfter: seqBefore,
        elapsedMs: Date.now() - started,
        gm: call.actionId.startsWith('gm.'),
        bypassUi,
        dryRun: call.dryRun === true,
        confirmed: call.confirm === true,
      });
      return { outcome: { ok: false, error: policyDeniedPayload(rate) }, denied: true, risk, receipt: null };
    }

    const requestLimit = this.limiter.tryRequest();
    if (!requestLimit.ok) {
      return { outcome: { ok: false, error: policyDeniedPayload(requestLimit) }, denied: true, risk, receipt: null };
    }

    const outcome = await this.bridge.request(call.method, call.params);

    let receipt: Receipt | null = null;
    let code: string | null = null;
    let ok = outcome.ok;

    if (outcome.ok) {
      receipt = (outcome.result ?? null) as Receipt | null;
      if (receipt && receipt.ok === false) {
        ok = false;
        code = receipt.error?.code ?? 'GAME_ERROR';
      }
      this.noteSeq(receipt?.atSeq);
    } else {
      code = outcome.error.code;
      const snapshot = outcome.error.snapshot as Snapshot | undefined;
      this.noteSeq(snapshot?.seq);
    }

    this.#audit({
      tool: call.tool,
      actionId: call.actionId,
      target: call.node ?? null,
      params: call.auditParams,
      risk,
      ok,
      code,
      seqBefore,
      seqAfter: this.lastSeq,
      elapsedMs: Date.now() - started,
      gm: call.actionId.startsWith('gm.'),
      bypassUi,
      dryRun: call.dryRun === true,
      confirmed: call.confirm === true,
    });

    return { outcome, denied: false, risk, receipt };
  }

  /** describe(kind=action)，带 60s 缓存——策略闸每次动作都要问一次 risk，不能每次都打桥。 */
  async describeAction(id: string): Promise<Record<string, unknown> | null> {
    const cached = this.describeCache.get(id);
    if (cached && Date.now() - cached.at < DESCRIBE_CACHE_TTL_MS) {
      return cached.data;
    }

    const outcome = await this.read('describe', { kind: 'action', id });
    if (!outcome.ok) {
      return null;
    }
    const data = outcome.result;
    if (!data || typeof data !== 'object') {
      return null;
    }
    const record = data as Record<string, unknown>;
    this.describeCache.set(id, { at: Date.now(), data: record });
    return record;
  }

  /** 写一条审计（只读工具不写，审计要能还原操作链而不是复述观察）。 */
  #audit(entry: Omit<AuditRecord, 'ts' | 'session'>): void {
    this.audit.write({
      ts: new Date().toISOString(),
      session: this.sessionId(),
      ...entry,
      params: sanitizeParams(entry.tool, entry.params),
    });
  }

  /** 连接类故障统一抛成 GatewayError（工具层按错误渲染）。 */
  static asGatewayError(error: unknown): GatewayError {
    if (error instanceof GatewayError) {
      return error;
    }
    return new GatewayError('GAME_ERROR', (error as Error)?.message ?? String(error), null);
  }
}
