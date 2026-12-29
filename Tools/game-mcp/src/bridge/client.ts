/**
 * [INPUT]: 依赖 src/bridge/ws、src/bridge/session、src/errors、src/version
 * [OUTPUT]: 对外提供 BridgeClient（连接、hello 握手、5s ping、请求超时、断线重连、桥错误透传）
 * [POS]: T7.2 的「连桥」一半。网关无状态：这里只缓存当前连接与最近一次事件游标，不作为事实来源
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 关键约束：
 * - 桥是单连接的，第二个连接会收到 BRIDGE_BUSY 帧然后被关掉——所以握手期必须能识别「 unsolicited 错误帧」。
 * - 已写进 socket 的请求**绝不自动重试**（动作重放会二次注入）；只有「连接还没建起来」才允许下次重来。
 * - 桥的空闲超时是 10s，网关 5s 发一次 ping；连续 12s 收不到任何入站数据就判死。
 */
import { GatewayError, type BridgeErrorPayload } from '../errors.js';
import { GAP_VERSION, GATEWAY_NAME, GATEWAY_VERSION } from '../version.js';
import { discoverSession, type SessionFile } from './session.js';
import { WsClient } from './ws.js';

const PING_INTERVAL_MS = 5000;
const DEAD_AFTER_MS = 12000;
const DEFAULT_REQUEST_TIMEOUT_MS = 20000;
const CONNECT_TIMEOUT_MS = 5000;

/**
 * 单消息上限。契约 transport.limits.maxMessageBytes = 8MB，
 * 但截图走独立上限 screenshotMaxMessageBytes = 16MB。
 * 桥侧按 16MB 发截图，网关若按 8MB 收会把正常截图判成超限并 close 1009，
 * 所以这里直接取两者较大值——非截图消息实际远小于 8MB，放宽没有副作用。
 */
const MAX_MESSAGE_BYTES = 16 * 1024 * 1024;

/** 截图要占主线程（抓帧 + JPEG 编码 + base64），网关必须等得比普通只读请求久。 */
const SCREENSHOT_REQUEST_TIMEOUT_MS = 45000;

export interface BridgeClientOptions {
  projectRoot: string;
  /** GAME_AGENT_SESSION 覆盖。 */
  sessionPid?: string;
  /** 只连不握手（doctor 用）。 */
  clientName?: string;
}

export type BridgeOutcome =
  | { ok: true; result: unknown }
  | { ok: false; error: BridgeErrorPayload };

interface Pending {
  method: string;
  resolve: (outcome: BridgeOutcome) => void;
  timer: NodeJS.Timeout;
}

export interface HelloInfo {
  gapVersion: string;
  capabilities: string[];
  game: { id: string; title: string; version: string };
  session: { id: string; mode: string; paused: boolean; readOnly: boolean };
}

export class BridgeClient {
  readonly projectRoot: string;

  private readonly sessionPid: string | undefined;
  private readonly clientName: string;

  private ws: WsClient | null = null;
  private session: SessionFile | null = null;
  private hello: HelloInfo | null = null;
  private connecting: Promise<void> | null = null;
  private nextId = 1;
  private readonly pending = new Map<number, Pending>();
  private pingTimer: NodeJS.Timeout | null = null;
  private lastInboundAt = 0;
  private unsolicited: BridgeErrorPayload | null = null;
  private lastEventSeq: number | null = null;

  constructor(options: BridgeClientOptions) {
    this.projectRoot = options.projectRoot;
    this.sessionPid = options.sessionPid;
    this.clientName = options.clientName ?? `${GATEWAY_NAME}/${GATEWAY_VERSION}`;
  }

  /** 当前会话文件（连上后才有）。 */
  get sessionFile(): SessionFile | null {
    return this.session;
  }

  /** 握手结果（连上后才有）。 */
  get helloInfo(): HelloInfo | null {
    return this.hello;
  }

  get isConnected(): boolean {
    return this.ws !== null && !this.ws.isClosed;
  }

  /** 事件游标记忆（仅省 token，不是事实来源）。 */
  get rememberedEventSeq(): number | null {
    return this.lastEventSeq;
  }

  rememberEventSeq(seq: number): void {
    this.lastEventSeq = seq;
  }

  /** 确保已连接；失败抛 GatewayError（BRIDGE_UNREACHABLE / BRIDGE_BUSY）。 */
  async ensureConnected(): Promise<void> {
    if (this.isConnected && this.hello) {
      return;
    }
    if (this.connecting) {
      return this.connecting;
    }

    this.connecting = this.#connect().finally(() => {
      this.connecting = null;
    });
    return this.connecting;
  }

  async #connect(): Promise<void> {
    const discovery = discoverSession(this.projectRoot, this.sessionPid);
    if (!discovery.ok) {
      throw new GatewayError(discovery.code, discovery.message, discovery.hint, {
        retryable: true,
        data: { candidates: discovery.candidates },
      });
    }

    const session = discovery.session;
    const ws = new WsClient({
      host: '127.0.0.1',
      port: session.port,
      connectTimeoutMs: CONNECT_TIMEOUT_MS,
      maxMessageBytes: MAX_MESSAGE_BYTES,
    });

    this.unsolicited = null;
    ws.on('message', (text: string) => this.#onMessage(text));
    ws.on('close', () => this.#onClose());
    ws.on('error', () => {
      // 错误统一在 close 里收敛成 BRIDGE_UNREACHABLE，避免同一个故障报两次。
    });

    try {
      await ws.connect();
    } catch (error) {
      ws.removeAllListeners();
      throw new GatewayError(
        'BRIDGE_UNREACHABLE',
        `连不上桥 127.0.0.1:${session.port}：${(error as Error).message}`,
        '确认 Unity 仍在 Play 模式；若刚退出过 Play，桥可能正在清理，稍后重试',
        { retryable: true, data: { sessionPath: discovery.sessionPath, pid: session.pid } },
      );
    }

    this.ws = ws;
    this.session = session;
    this.lastInboundAt = Date.now();

    // 握手：首帧必须是 hello。
    const outcome = await this.#send('hello', {
      token: session.token,
      gapVersion: GAP_VERSION,
      client: this.clientName,
    }, CONNECT_TIMEOUT_MS);

    if (!outcome.ok) {
      const error = outcome.error;
      this.#teardown();
      if (error.code === 'BRIDGE_BUSY') {
        throw new GatewayError(
          'BRIDGE_BUSY',
          '桥已被另一个客户端占用（桥是单连接的）',
          '关掉另一个 game-mcp 客户端或冒烟脚本后重试；用 game-mcp doctor 看是谁占着',
          { retryable: true },
        );
      }
      if (error.code === 'POLICY_DENIED') {
        throw new GatewayError(
          'BRIDGE_UNREACHABLE',
          `握手 token 校验失败：${error.message}`,
          'session.json 可能已过期（桥重启会换 token）；重新进入 Play 模式后再试',
          { retryable: true },
        );
      }
      throw new GatewayError(error.code, error.message, error.hint, { retryable: error.retryable });
    }

    this.hello = outcome.result as HelloInfo;
    this.#startHeartbeat();
  }

  /**
   * 发一条桥请求。
   *
   * 连接失败抛 GatewayError；桥回的错误以 `{ ok: false, error }` 返回（不抛），
   * 因为「动作失败」是正常业务结果，不是网关故障。
   */
  async request(method: string, params: Record<string, unknown> = {}): Promise<BridgeOutcome> {
    await this.ensureConnected();

    const timeoutMs = this.#timeoutFor(method, params);
    return this.#send(method, params, timeoutMs);
  }

  #timeoutFor(method: string, params: Record<string, unknown>): number {
    // wait / invoke 自己带 timeoutMs 时，桥侧的收敛上限才是真的；网关必须等得比它久。
    const declared = params['timeoutMs'];
    if (typeof declared === 'number' && Number.isFinite(declared) && declared > 0) {
      return Math.min(declared + 10000, 120000);
    }
    if (method === 'wait' || method === 'invoke') {
      return 45000;
    }
    if (method === 'screenshot') {
      return SCREENSHOT_REQUEST_TIMEOUT_MS;
    }
    return DEFAULT_REQUEST_TIMEOUT_MS;
  }

  #send(method: string, params: Record<string, unknown>, timeoutMs: number): Promise<BridgeOutcome> {
    const ws = this.ws;
    if (!ws || ws.isClosed) {
      return Promise.reject(
        new GatewayError('BRIDGE_UNREACHABLE', '连接已关闭', '重新进入 Play 模式后重试', { retryable: true }),
      );
    }

    const id = this.nextId++;
    const payload = JSON.stringify({ id, method, params });

    return new Promise<BridgeOutcome>((resolve) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        resolve({
          ok: false,
          error: {
            code: 'TIMEOUT',
            message: `桥在 ${timeoutMs}ms 内没有应答 ${method}`,
            hint: '桥可能卡在主线程（长耗时逻辑或域重载）；用 game_observe 确认是否还活着',
            retryable: true,
            jsonRpcCode: -32000,
          },
        });
      }, timeoutMs);

      this.pending.set(id, { method, resolve, timer });

      try {
        ws.send(payload);
      } catch (error) {
        clearTimeout(timer);
        this.pending.delete(id);
        resolve({
          ok: false,
          error: {
            code: 'BRIDGE_UNREACHABLE',
            message: `发送失败：${(error as Error).message}`,
            hint: '连接已断；重新进入 Play 模式后重试',
            retryable: true,
            jsonRpcCode: -32001,
          },
        });
      }
    });
  }

  #onMessage(text: string): void {
    this.lastInboundAt = Date.now();

    let msg: unknown;
    try {
      msg = JSON.parse(text);
    } catch {
      return;
    }
    if (typeof msg !== 'object' || msg === null) {
      return;
    }

    const record = msg as Record<string, unknown>;
    const id = record['id'];

    if (typeof id === 'number' && this.pending.has(id)) {
      const entry = this.pending.get(id) as Pending;
      this.pending.delete(id);
      clearTimeout(entry.timer);
      entry.resolve(toOutcome(record));
      return;
    }

    // id 为 null 的错误帧：桥在关闭连接前发的（例如单连接门禁的 BRIDGE_BUSY）。
    const errorNode = record['error'];
    if (errorNode && typeof errorNode === 'object') {
      this.unsolicited = toErrorPayload(errorNode as Record<string, unknown>);
      // 桥马上要关连接了：所有在途请求按这个错误收敛，别让它们各自超时。
      this.#failAllPending(this.unsolicited);
    }
  }

  #onClose(): void {
    const payload: BridgeErrorPayload = this.unsolicited ?? {
      code: 'BRIDGE_UNREACHABLE',
      message: '与桥的连接已断开',
      hint: '桥可能已退出 Play 模式、正在域重载，或被另一个客户端挤掉；确认 Editor 状态后重试',
      retryable: true,
      jsonRpcCode: -32001,
    };
    this.#failAllPending(payload);
    this.#teardown();
  }

  #failAllPending(payload: BridgeErrorPayload): void {
    for (const [id, entry] of this.pending) {
      this.pending.delete(id);
      clearTimeout(entry.timer);
      entry.resolve({ ok: false, error: payload });
    }
  }

  #startHeartbeat(): void {
    this.#stopHeartbeat();
    this.pingTimer = setInterval(() => {
      const ws = this.ws;
      if (!ws || ws.isClosed) {
        return;
      }
      if (Date.now() - this.lastInboundAt > DEAD_AFTER_MS) {
        // 收不到 pong 也收不到任何数据：判死，别让请求一直挂着。
        try {
          ws.close(1001, 'gateway heartbeat timeout');
        } catch {
          // 忽略。
        }
        return;
      }
      try {
        ws.ping();
      } catch {
        // 忽略，close 事件会收敛。
      }
    }, PING_INTERVAL_MS);
    this.pingTimer.unref?.();
  }

  #stopHeartbeat(): void {
    if (this.pingTimer) {
      clearInterval(this.pingTimer);
      this.pingTimer = null;
    }
  }

  #teardown(): void {
    this.#stopHeartbeat();
    const ws = this.ws;
    this.ws = null;
    this.hello = null;
    this.session = null;
    if (ws) {
      ws.removeAllListeners();
      try {
        ws.close(1000, 'gateway teardown');
      } catch {
        // 忽略。
      }
    }
  }

  /** 主动断开（进程退出 / doctor 结束）。 */
  close(): void {
    this.#failAllPending({
      code: 'BRIDGE_UNREACHABLE',
      message: '网关主动断开',
      hint: null,
      retryable: true,
      jsonRpcCode: -32001,
    });
    this.#teardown();
  }
}

function toErrorPayload(errorNode: Record<string, unknown>): BridgeErrorPayload {
  const data = (errorNode['data'] ?? {}) as Record<string, unknown>;
  return {
    code: typeof data['code'] === 'string' ? data['code'] : 'GAME_ERROR',
    message: typeof errorNode['message'] === 'string' ? errorNode['message'] : '桥返回了未知错误',
    hint: typeof data['hint'] === 'string' ? data['hint'] : null,
    retryable: data['retryable'] === true,
    snapshot: data['snapshot'],
    jsonRpcCode: typeof errorNode['code'] === 'number' ? errorNode['code'] : -32000,
  };
}

function toOutcome(record: Record<string, unknown>): BridgeOutcome {
  const errorNode = record['error'];
  if (errorNode && typeof errorNode === 'object') {
    return { ok: false, error: toErrorPayload(errorNode as Record<string, unknown>) };
  }
  return { ok: true, result: record['result'] ?? null };
}
