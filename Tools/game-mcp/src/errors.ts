/**
 * [INPUT]: 无
 * [OUTPUT]: 对外提供 GatewayError（网关自有错误）与 BridgeErrorPayload（桥回的错误）
 * [POS]: 网关的错误统一形状。桥错误原样透传，网关自有错误（连不上、策略、参数）用同一套 code/hint 语义，
 *        这样 Agent 只需要认一套错误码，不用区分「谁报的」
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 */

export interface BridgeErrorPayload {
  code: string;
  message: string;
  hint: string | null;
  retryable: boolean;
  snapshot?: unknown;
  jsonRpcCode: number;
}

/** 网关自己产生的错误（不是桥回的）。 */
export class GatewayError extends Error {
  readonly code: string;
  readonly hint: string | null;
  readonly retryable: boolean;
  readonly snapshot?: unknown;
  readonly data?: unknown;

  constructor(
    code: string,
    message: string,
    hint: string | null = null,
    options: { retryable?: boolean; snapshot?: unknown; data?: unknown } = {},
  ) {
    super(message);
    this.name = 'GatewayError';
    this.code = code;
    this.hint = hint;
    this.retryable = options.retryable ?? false;
    this.snapshot = options.snapshot;
    this.data = options.data;
  }

  toPayload(): BridgeErrorPayload {
    return {
      code: this.code,
      message: this.message,
      hint: this.hint,
      retryable: this.retryable,
      snapshot: this.snapshot,
      jsonRpcCode: -32000,
    };
  }
}

/** 桥不可用类错误：Agent 不该重试，应告知用户处理 Editor 状态。 */
export function isBridgeUnavailable(code: string): boolean {
  return code === 'BRIDGE_UNREACHABLE' || code === 'BRIDGE_BUSY' || code === 'GAME_PAUSED';
}
