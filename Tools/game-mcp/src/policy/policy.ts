/**
 * [INPUT]: 依赖 node:fs、node:path、src/bridge/session
 * [OUTPUT]: 对外提供 loadPolicy / checkPolicy / RateLimiter / riskOfActionId
 * [POS]: T7.5 网关侧策略闸。桥是最终裁决方，这里只做「早一步拒绝 + 提示 + 审计」，
 *        规则与桥侧 GameAgentPolicy 同构（精确相等或以 * 结尾的前缀匹配）
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * confirm 语义：命中 requireConfirmRisk 时**不自动拒绝**，而是回 POLICY_DENIED + hint
 * 「需用户确认后带 confirm: true 重试」。confirm 是纯网关侧参数，**不进桥协议**——
 * 否则 Agent 可以自己绕过确认。
 */
import fs from 'node:fs';
import path from 'node:path';
import type { SessionFile } from '../bridge/session.js';

export interface PolicyData {
  denyActions: string[];
  denyRisk: string[];
  denyNodes: string[];
  allowGm: boolean;
  requireConfirmRisk: string[];
  maxStepsPerMinute: number;
  maxRequestsPerSecond: number;
  audit: boolean;
  /** 实际生效的来源（便于 doctor 与审计追溯）。 */
  sources: string[];
  warnings: string[];
}

export const DEFAULT_POLICY: Omit<PolicyData, 'sources' | 'warnings'> = {
  denyActions: [],
  denyRisk: [],
  denyNodes: [],
  allowGm: false,
  requireConfirmRisk: ['irreversible', 'external'],
  maxStepsPerMinute: 120,
  maxRequestsPerSecond: 30,
  audit: true,
};

export const GATEWAY_POLICY_FILE = 'policy.json';
export const BRIDGE_POLICY_FILE = 'game-agent-policy.json';

function readJsonFile(filePath: string): Record<string, unknown> | null {
  try {
    const text = fs.readFileSync(filePath, 'utf8');
    const parsed: unknown = JSON.parse(text);
    if (typeof parsed === 'object' && parsed !== null) {
      return parsed as Record<string, unknown>;
    }
    return null;
  } catch {
    return null;
  }
}

function stringList(value: unknown): string[] {
  if (!Array.isArray(value)) {
    return [];
  }
  return value.filter((item): item is string => typeof item === 'string' && item !== '');
}

function numberOr(value: unknown, fallback: number): number {
  return typeof value === 'number' && Number.isFinite(value) && value >= 0 ? value : fallback;
}

/**
 * 载入网关策略 + 桥侧策略文件（双侧，桥为准）。
 *
 * 顺序：`--policy` / GAME_AGENT_POLICY > `<工程根>/Tools/game-mcp/policy.json`；
 * 桥侧固定读 `<工程根>/ProjectSettings/game-agent-policy.json`。两侧的 deny 规则取并集
 * （任一侧拒绝即拒绝），allowGm 取与——网关不能替用户打开 gm。
 */
export function loadPolicy(projectRoot: string, explicitPath?: string, gatewayDir?: string): PolicyData {
  const policy: PolicyData = {
    ...DEFAULT_POLICY,
    denyActions: [...DEFAULT_POLICY.denyActions],
    denyRisk: [...DEFAULT_POLICY.denyRisk],
    denyNodes: [...DEFAULT_POLICY.denyNodes],
    requireConfirmRisk: [...DEFAULT_POLICY.requireConfirmRisk],
    sources: [],
    warnings: [],
  };

  const gatewayCandidates = [
    explicitPath,
    process.env['GAME_AGENT_POLICY'],
    path.join(projectRoot, 'Tools', 'game-mcp', GATEWAY_POLICY_FILE),
    gatewayDir ? path.join(gatewayDir, GATEWAY_POLICY_FILE) : undefined,
  ].filter((item): item is string => typeof item === 'string' && item !== '');

  let loadedGateway = false;
  for (const candidate of gatewayCandidates) {
    if (!fs.existsSync(candidate)) {
      continue;
    }
    const raw = readJsonFile(candidate);
    if (!raw) {
      policy.warnings.push(`策略文件解析失败，按缺省处理: ${candidate}`);
      continue;
    }
    policy.sources.push(candidate);
    policy.denyActions.push(...stringList(raw['denyActions']));
    policy.denyRisk.push(...stringList(raw['denyRisk']));
    policy.denyNodes.push(...stringList(raw['denyNodes']));
    policy.allowGm = raw['allowGm'] === true;
    const confirm = stringList(raw['requireConfirmRisk']);
    if (confirm.length > 0 || raw['requireConfirmRisk'] !== undefined) {
      policy.requireConfirmRisk = confirm;
    }
    policy.maxStepsPerMinute = numberOr(raw['maxStepsPerMinute'], policy.maxStepsPerMinute);
    policy.maxRequestsPerSecond = numberOr(raw['maxRequestsPerSecond'], policy.maxRequestsPerSecond);
    if (typeof raw['audit'] === 'boolean') {
      policy.audit = raw['audit'];
    }
    loadedGateway = true;
    break;
  }

  if (!loadedGateway) {
    policy.sources.push('<缺省>');
  }

  // 桥侧策略：只读 deny 规则与 allowGm，桥为准。
  const bridgePath = path.join(projectRoot, 'ProjectSettings', BRIDGE_POLICY_FILE);
  if (fs.existsSync(bridgePath)) {
    const raw = readJsonFile(bridgePath);
    if (raw) {
      policy.sources.push(bridgePath);
      policy.denyActions.push(...stringList(raw['denyActions']));
      policy.denyRisk.push(...stringList(raw['denyRisk']));
      policy.denyNodes.push(...stringList(raw['denyNodes']));
      policy.allowGm = policy.allowGm && raw['allowGm'] === true;
    } else {
      policy.warnings.push(`桥侧策略文件解析失败: ${bridgePath}`);
    }
  }

  policy.denyActions = [...new Set(policy.denyActions)];
  policy.denyRisk = [...new Set(policy.denyRisk)];
  policy.denyNodes = [...new Set(policy.denyNodes)];

  return policy;
}

/** 与桥侧 GameAgentPolicy.RiskOf 同构：gm.* → debug，core.* → safe，其余 state_changing。 */
export function riskOfActionId(actionId: string | null | undefined): string {
  if (!actionId) {
    return 'state_changing';
  }
  if (actionId.startsWith('gm.')) {
    return 'debug';
  }
  if (actionId.startsWith('core.')) {
    return 'safe';
  }
  return 'state_changing';
}

/** 规则匹配：精确相等，或以 * 结尾的前缀匹配（与桥侧一致）。 */
export function matchesRule(rules: string[], value: string | null | undefined): string | null {
  if (!value) {
    return null;
  }
  for (const rule of rules) {
    if (rule === '') {
      continue;
    }
    if (rule.endsWith('*')) {
      if (value.startsWith(rule.slice(0, -1))) {
        return rule;
      }
      continue;
    }
    if (rule === value) {
      return rule;
    }
  }
  return null;
}

export interface PolicyCheckInput {
  actionId: string;
  risk: string;
  node?: string | null;
  confirm?: boolean;
  /** 会话文件里的 allowGm（Editor 菜单开关）。 */
  sessionAllowGm?: boolean;
}

export type PolicyCheckResult = { ok: true } | { ok: false; message: string; hint: string };

export function checkPolicy(policy: PolicyData, input: PolicyCheckInput): PolicyCheckResult {
  const { actionId, risk } = input;

  if (actionId.startsWith('gm.')) {
    const allow = policy.allowGm && input.sessionAllowGm === true;
    if (!allow) {
      return {
        ok: false,
        message: `gm 能力未开启: ${actionId}`,
        hint: 'gm 只能由用户在菜单 Tools/Game Agent 里打开；报告用户，不绕过',
      };
    }
  }

  // 桥侧硬闸（GameAgentPolicy）：external / debug 默认拒绝，只有菜单打开 gm 才放行。
  // 网关提前拦是为了给出可执行的 hint；最终裁决仍在桥。
  if ((risk === 'external' || risk === 'debug') && !(policy.allowGm && input.sessionAllowGm === true)) {
    return {
      ok: false,
      message: `风险等级 ${risk} 默认拒绝: ${actionId}`,
      hint: '报告用户，不绕过；debug / gm 只能由用户在菜单 Tools/Game Agent 里打开',
    };
  }

  const denyAction = matchesRule(policy.denyActions, actionId);
  if (denyAction) {
    return {
      ok: false,
      message: `动作被策略拒绝: ${actionId}（规则 ${denyAction}）`,
      hint: '报告用户，不绕过；策略文件见 Tools/game-mcp/policy.json 与 ProjectSettings/game-agent-policy.json',
    };
  }

  const denyRisk = matchesRule(policy.denyRisk, risk);
  if (denyRisk) {
    return {
      ok: false,
      message: `风险等级被策略拒绝: ${risk}（规则 ${denyRisk}）`,
      hint: '报告用户，不绕过',
    };
  }

  const denyNode = matchesRule(policy.denyNodes, input.node ?? null);
  if (denyNode) {
    return {
      ok: false,
      message: `目标被策略拒绝: ${input.node}（规则 ${denyNode}）`,
      hint: '报告用户，不绕过',
    };
  }

  if (policy.requireConfirmRisk.includes(risk) && input.confirm !== true) {
    return {
      ok: false,
      message: `风险等级 ${risk} 需要用户确认: ${actionId}`,
      hint: '先向用户说明这步会做什么并取得明确同意，再带 confirm: true 重试；不要自行确认',
    };
  }

  return { ok: true };
}

/**
 * 令牌桶（T8.2）：容量 = 突发上限，按固定速率连续补充。
 * 相比滑动窗口，令牌桶允许有界突发、不会在窗口边界出现「一次放行 2× 配额」，
 * 且 O(1) 内存，适合长驻网关进程。
 */
class TokenBucket {
  private tokens: number;
  private lastRefillMs: number;

  constructor(
    private readonly capacity: number,
    private readonly refillPerSecond: number,
    now = Date.now(),
  ) {
    this.tokens = capacity;
    this.lastRefillMs = now;
  }

  tryConsume(now = Date.now()): boolean {
    if (this.capacity <= 0) {
      return true;
    }
    const elapsed = Math.max(0, now - this.lastRefillMs);
    this.lastRefillMs = now;
    this.tokens = Math.min(this.capacity, this.tokens + (elapsed * this.refillPerSecond) / 1000);
    if (this.tokens < 1) {
      return false;
    }
    this.tokens -= 1;
    return true;
  }
}

/** 令牌桶限流：请求速率与动作速率各一个桶。 */
export class RateLimiter {
  private readonly requests: TokenBucket;
  private readonly actions: TokenBucket;

  constructor(
    private readonly maxRequestsPerSecond: number,
    private readonly maxStepsPerMinute: number,
  ) {
    this.requests = new TokenBucket(maxRequestsPerSecond, maxRequestsPerSecond);
    this.actions = new TokenBucket(maxStepsPerMinute, maxStepsPerMinute / 60);
  }

  /** 所有桥请求都要过这一关。 */
  tryRequest(now = Date.now()): PolicyCheckResult {
    if (this.requests.tryConsume(now)) {
      return { ok: true };
    }
    return {
      ok: false,
      message: `请求速率超限（${this.maxRequestsPerSecond} req/s）`,
      hint: '放慢节奏：一次 observe 就够，别循环刷',
    };
  }

  /** 只有会改变状态的动作（act / invoke）计入动作预算。 */
  tryAction(now = Date.now()): PolicyCheckResult {
    if (this.actions.tryConsume(now)) {
      return { ok: true };
    }
    return {
      ok: false,
      message: `动作速率超限（${this.maxStepsPerMinute} 动作/min）`,
      hint: '放慢节奏：先 game_wait 等落定，别连点',
    };
  }
}

/** 桥会话里的 allowGm（Editor 菜单开关），网关不能替用户打开。 */
export function sessionAllowsGm(session: SessionFile | null): boolean {
  return session?.allowGm === true;
}
