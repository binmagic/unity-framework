/**
 * [INPUT]: 依赖 node:net、node:crypto
 * [OUTPUT]: 对外提供 WsClient（最小 RFC6455 客户端：握手、掩码、分片重组、ping/pong、close、UTF-8 校验）
 * [POS]: 网关到桥的传输层。自己写而不是用全局 WebSocket，是为了不把网关绑死在 Node ≥ 22 上（契约只要求 Node ≥ 18）
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 只实现桥用得到的那部分：文本帧 + 分片、ping/pong、close。不做 permessage-deflate（契约明确关闭）。
 * 客户端→服务端的帧必须掩码；服务端→客户端的帧不带掩码（带也按 RFC 处理）。
 */
import { createHash, randomBytes } from 'node:crypto';
import { EventEmitter } from 'node:events';
import net from 'node:net';

const WS_GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';

const OPCODE_CONTINUATION = 0x0;
const OPCODE_TEXT = 0x1;
const OPCODE_BINARY = 0x2;
const OPCODE_CLOSE = 0x8;
const OPCODE_PING = 0x9;
const OPCODE_PONG = 0xa;

export interface WsClientOptions {
  host: string;
  port: number;
  /** TCP 连接 + HTTP 握手总超时。 */
  connectTimeoutMs?: number;
  /** 单帧上限（契约 transport.limits.maxFrameBytes）。 */
  maxFrameBytes?: number;
  /** 单消息上限（契约 transport.limits.maxMessageBytes）。 */
  maxMessageBytes?: number;
}

export interface WsCloseInfo {
  code: number;
  reason: string;
}

/**
 * 最小 WebSocket 客户端。
 *
 * 事件：
 * - `open`                握手完成
 * - `message` (text)      一条完整文本消息
 * - `close` ({code,reason}) 连接关闭（对端 close、网络断开、超限、协议错都会走到这里）
 * - `error` (Error)       协议/网络错误（随后通常会 close）
 */
export class WsClient extends EventEmitter {
  readonly host: string;
  readonly port: number;

  private readonly connectTimeoutMs: number;
  private readonly maxFrameBytes: number;
  private readonly maxMessageBytes: number;

  private socket: net.Socket | null = null;
  private buffer: Buffer = Buffer.alloc(0);
  private handshakeDone = false;
  private handshakeText = '';
  private closed = false;
  private fragments: Buffer[] = [];
  private fragmentOpcode = 0;
  private fragmentBytes = 0;
  private openWaiters: Array<{ resolve: () => void; reject: (e: Error) => void }> = [];

  constructor(options: WsClientOptions) {
    super();
    this.host = options.host;
    this.port = options.port;
    this.connectTimeoutMs = options.connectTimeoutMs ?? 5000;
    this.maxFrameBytes = options.maxFrameBytes ?? 1048576;
    this.maxMessageBytes = options.maxMessageBytes ?? 8388608;
  }

  /** 建立连接并完成握手；失败抛错（不会挂起）。 */
  async connect(): Promise<void> {
    if (this.socket) {
      throw new Error('已经连接过');
    }

    const key = randomBytes(16).toString('base64');
    const expectedAccept = createHash('sha1').update(key + WS_GUID).digest('base64');

    await new Promise<void>((resolve, reject) => {
      const socket = net.createConnection({ host: this.host, port: this.port });
      this.socket = socket;
      socket.setNoDelay(true);

      const timer = setTimeout(() => {
        cleanup();
        this.#fail(new Error(`连接超时 ${this.host}:${this.port}（${this.connectTimeoutMs}ms）`));
        reject(new Error(`连接超时 ${this.host}:${this.port}`));
      }, this.connectTimeoutMs);

      const onConnect = () => {
        const request =
          `GET / HTTP/1.1\r\n` +
          `Host: ${this.host}:${this.port}\r\n` +
          `Upgrade: websocket\r\n` +
          `Connection: Upgrade\r\n` +
          `Sec-WebSocket-Key: ${key}\r\n` +
          `Sec-WebSocket-Version: 13\r\n` +
          `\r\n`;
        socket.write(request);
      };

      const onData = (chunk: Buffer) => {
        if (!this.handshakeDone) {
          this.handshakeText += chunk.toString('latin1');
          const end = this.handshakeText.indexOf('\r\n\r\n');
          if (end < 0) {
            if (this.handshakeText.length > 65536) {
              cleanup();
              this.#fail(new Error('握手响应过大'));
              reject(new Error('握手响应过大'));
            }
            return;
          }

          const head = this.handshakeText.slice(0, end);
          const rest = Buffer.from(this.handshakeText.slice(end + 4), 'latin1');
          this.handshakeText = '';
          this.buffer = rest;

          const statusLine = head.split('\r\n')[0] ?? '';
          if (!/^HTTP\/1\.1 101/.test(statusLine)) {
            cleanup();
            const error = new Error(`握手被拒: ${statusLine}`);
            this.#fail(error);
            reject(error);
            return;
          }

          const accept = /sec-websocket-accept:\s*([^\r\n]+)/i.exec(head)?.[1]?.trim();
          if (accept !== expectedAccept) {
            cleanup();
            const error = new Error('Sec-WebSocket-Accept 校验失败');
            this.#fail(error);
            reject(error);
            return;
          }

          this.handshakeDone = true;
          cleanup();
          socket.on('data', (next: Buffer) => this.#onData(next));
          this.#drainBuffer();
          this.emit('open');
          for (const waiter of this.openWaiters.splice(0)) {
            waiter.resolve();
          }
          resolve();
          return;
        }
      };

      const onError = (err: Error) => {
        cleanup();
        this.#fail(err);
        reject(err);
      };

      const onClose = () => {
        cleanup();
        const error = new Error('连接在握手完成前被关闭');
        this.#fail(error);
        reject(error);
      };

      const cleanup = () => {
        clearTimeout(timer);
        socket.off('connect', onConnect);
        socket.off('data', onData);
        socket.off('error', onError);
        socket.off('close', onClose);
      };

      socket.on('connect', onConnect);
      socket.on('data', onData);
      socket.on('error', onError);
      socket.on('close', onClose);
    });

    // 握手之后的生命周期事件。
    // 用断言绕开 TS 的控制流收窄：this.socket 的赋值发生在上面的 Promise 回调里，
    // 这里直接读会被当成 null（守卫之后变成 never）。
    const socket = this.socket as net.Socket | null;
    if (socket === null) {
      return;
    }
    socket.on('error', (err: Error) => {
      this.emit('error', err);
      this.#finish(1006, err.message);
    });
    socket.on('close', () => {
      this.#finish(1006, 'socket closed');
    });
  }

  /** 发一条文本消息。 */
  send(text: string): void {
    const payload = Buffer.from(text, 'utf8');
    this.#writeFrame(OPCODE_TEXT, payload);
  }

  /** 发一个 ping（契约 heartbeat.clientPingIntervalMs = 5000）。 */
  ping(): void {
    this.#writeFrame(OPCODE_PING, Buffer.alloc(0));
  }

  /** 主动关闭。 */
  close(code = 1000, reason = ''): void {
    if (this.closed) {
      return;
    }
    const payload = Buffer.alloc(2 + Buffer.byteLength(reason, 'utf8'));
    payload.writeUInt16BE(code, 0);
    payload.write(reason, 2, 'utf8');
    try {
      this.#writeFrame(OPCODE_CLOSE, payload);
    } catch {
      // 对端已断，忽略。
    }
    this.socket?.end();
    this.#finish(code, reason);
  }

  get isClosed(): boolean {
    return this.closed;
  }

  // ------------------------------------------------------------------

  #writeFrame(opcode: number, payload: Buffer): void {
    if (this.closed || !this.socket || !this.handshakeDone) {
      throw new Error('连接未就绪');
    }
    if (payload.length > this.maxFrameBytes) {
      throw new Error(`单帧超限: ${payload.length} > ${this.maxFrameBytes}`);
    }

    const header: number[] = [];
    header.push(0x80 | opcode);

    const length = payload.length;
    if (length < 126) {
      header.push(0x80 | length);
    } else if (length <= 0xffff) {
      header.push(0x80 | 126);
      header.push((length >> 8) & 0xff, length & 0xff);
    } else {
      header.push(0x80 | 127);
      const high = Math.floor(length / 0x100000000);
      const low = length >>> 0;
      header.push(
        (high >>> 24) & 0xff,
        (high >>> 16) & 0xff,
        (high >>> 8) & 0xff,
        high & 0xff,
        (low >>> 24) & 0xff,
        (low >>> 16) & 0xff,
        (low >>> 8) & 0xff,
        low & 0xff,
      );
    }

    const mask = randomBytes(4);
    const masked = Buffer.allocUnsafe(length);
    for (let i = 0; i < length; i++) {
      masked[i] = (payload[i] as number) ^ (mask[i & 3] as number);
    }

    this.socket.write(Buffer.concat([Buffer.from(header), mask, masked]));
  }

  #onData(chunk: Buffer): void {
    this.buffer = this.buffer.length === 0 ? chunk : Buffer.concat([this.buffer, chunk]);
    this.#drainBuffer();
  }

  #drainBuffer(): void {
    for (;;) {
      const frame = this.#readFrame();
      if (!frame) {
        return;
      }
      if (this.closed) {
        return;
      }
      this.#handleFrame(frame.fin, frame.opcode, frame.payload);
    }
  }

  #readFrame(): { fin: boolean; opcode: number; payload: Buffer } | null {
    const buf = this.buffer;
    if (buf.length < 2) {
      return null;
    }

    const first = buf[0] as number;
    const second = buf[1] as number;
    const fin = (first & 0x80) !== 0;
    const rsv = first & 0x70;
    const opcode = first & 0x0f;
    const masked = (second & 0x80) !== 0;
    let length = second & 0x7f;
    let offset = 2;

    if (rsv !== 0) {
      this.#protocolError('RSV 位非零（未协商任何扩展）');
      return null;
    }

    if (length === 126) {
      if (buf.length < offset + 2) {
        return null;
      }
      length = buf.readUInt16BE(offset);
      offset += 2;
    } else if (length === 127) {
      if (buf.length < offset + 8) {
        return null;
      }
      const high = buf.readUInt32BE(offset);
      const low = buf.readUInt32BE(offset + 4);
      const total = high * 0x100000000 + low;
      if (total > this.maxFrameBytes) {
        this.#oversize(`单帧超限: ${total} > ${this.maxFrameBytes}`);
        return null;
      }
      length = total;
      offset += 8;
    }

    if (length > this.maxFrameBytes) {
      this.#oversize(`单帧超限: ${length} > ${this.maxFrameBytes}`);
      return null;
    }

    const maskBytes = masked ? 4 : 0;
    if (buf.length < offset + maskBytes + length) {
      return null;
    }

    let payload = buf.subarray(offset + maskBytes, offset + maskBytes + length);
    if (masked) {
      const mask = buf.subarray(offset, offset + 4);
      const unmasked = Buffer.allocUnsafe(length);
      for (let i = 0; i < length; i++) {
        unmasked[i] = (payload[i] as number) ^ (mask[i & 3] as number);
      }
      payload = unmasked;
    } else {
      payload = Buffer.from(payload);
    }

    this.buffer = buf.subarray(offset + maskBytes + length);
    return { fin, opcode, payload };
  }

  #handleFrame(fin: boolean, opcode: number, payload: Buffer): void {
    if (opcode === OPCODE_PING) {
      try {
        this.#writeFrame(OPCODE_PONG, payload);
      } catch {
        // 连接已断。
      }
      return;
    }

    if (opcode === OPCODE_PONG) {
      return;
    }

    if (opcode === OPCODE_CLOSE) {
      const code = payload.length >= 2 ? payload.readUInt16BE(0) : 1005;
      const reason = payload.length > 2 ? payload.subarray(2).toString('utf8') : '';
      this.socket?.end();
      this.#finish(code, reason);
      return;
    }

    if (opcode === OPCODE_TEXT || opcode === OPCODE_BINARY) {
      if (fin) {
        this.#emitMessage(opcode, payload);
        return;
      }
      this.fragmentOpcode = opcode;
      this.fragments = [payload];
      this.fragmentBytes = payload.length;
      return;
    }

    if (opcode === OPCODE_CONTINUATION) {
      if (this.fragments.length === 0) {
        this.#protocolError('收到没有起始帧的 continuation');
        return;
      }
      this.fragmentBytes += payload.length;
      if (this.fragmentBytes > this.maxMessageBytes) {
        this.#oversize(`单消息超限: ${this.fragmentBytes} > ${this.maxMessageBytes}`);
        return;
      }
      this.fragments.push(payload);
      if (fin) {
        const joined = Buffer.concat(this.fragments);
        const opcodeToEmit = this.fragmentOpcode;
        this.fragments = [];
        this.fragmentBytes = 0;
        this.fragmentOpcode = 0;
        this.#emitMessage(opcodeToEmit, joined);
      }
      return;
    }

    this.#protocolError(`未知 opcode: ${opcode}`);
  }

  #emitMessage(opcode: number, payload: Buffer): void {
    if (opcode === OPCODE_BINARY) {
      // 契约只用文本帧；二进制按 UTF-8 尽力解成文本，至少不静默丢消息。
      this.emit('message', payload.toString('utf8'));
      return;
    }

    let text: string;
    try {
      text = new TextDecoder('utf-8', { fatal: true }).decode(payload);
    } catch {
      this.#protocolError('文本帧不是合法 UTF-8');
      return;
    }
    this.emit('message', text);
  }

  #protocolError(message: string): void {
    this.emit('error', new Error(message));
    try {
      this.#writeFrame(OPCODE_CLOSE, Buffer.from([0x03, 0xea]));
    } catch {
      // 忽略。
    }
    this.socket?.destroy();
    this.#finish(1002, message);
  }

  #oversize(message: string): void {
    this.emit('error', new Error(message));
    try {
      this.#writeFrame(OPCODE_CLOSE, Buffer.from([0x03, 0xf1]));
    } catch {
      // 忽略。
    }
    this.socket?.destroy();
    this.#finish(1009, message);
  }

  #fail(error: Error): void {
    this.emit('error', error);
    this.#finish(1006, error.message);
  }

  #finish(code: number, reason: string): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    for (const waiter of this.openWaiters.splice(0)) {
      waiter.reject(new Error('连接已关闭'));
    }
    this.emit('close', { code, reason } satisfies WsCloseInfo);
  }
}
