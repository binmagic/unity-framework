/**
 * [INPUT]: 依赖 node:fs、node:path
 * [OUTPUT]: 对外提供 AuditLog（写 Logs/game-agent/<YYYY-MM-DD>.jsonl）与 sanitizeParams
 * [POS]: T7.5 的审计一半。审计要能还原一次完整操作链，所以每条都带 session / tool / actionId / seq 前后值
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 脱敏：输入框文本可能是密码（夹具里就有 PasswordInput），一律只记长度；
 * 键名命中 password / token / secret / key / credential / auth 的值一律替换。
 */
import fs from 'node:fs';
import path from 'node:path';

export interface AuditRecord {
  ts: string;
  session: string;
  tool: string;
  actionId: string;
  target: string | null;
  params: Record<string, unknown>;
  risk: string;
  ok: boolean;
  code: string | null;
  seqBefore: number | null;
  seqAfter: number | null;
  elapsedMs: number | null;
  gm: boolean;
  bypassUi: boolean;
  dryRun: boolean;
  confirmed: boolean;
}

const SENSITIVE_KEY_RE = /(password|passwd|secret|token|credential|auth|apikey|api_key)/i;

export function sanitizeParams(tool: string, params: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(params)) {
    if (SENSITIVE_KEY_RE.test(key)) {
      out[key] = '<redacted>';
      continue;
    }
    if (key === 'text' && tool === 'game_input') {
      // 输入内容可能是密码：只记长度，足够排查「有没有填」但不留内容。
      out[key] = { length: typeof value === 'string' ? value.length : 0 };
      continue;
    }
    if (value !== null && typeof value === 'object' && !Array.isArray(value)) {
      out[key] = sanitizeParams(tool, value as Record<string, unknown>);
      continue;
    }
    out[key] = value;
  }
  return out;
}

export class AuditLog {
  private readonly dir: string;
  private failed = false;

  constructor(
    projectRoot: string,
    private readonly enabled: boolean,
  ) {
    this.dir = path.join(projectRoot, 'Logs', 'game-agent');
  }

  /** 审计文件路径（doctor 会用到）。 */
  filePathFor(date = new Date()): string {
    const stamp = date.toISOString().slice(0, 10);
    return path.join(this.dir, `${stamp}.jsonl`);
  }

  write(record: AuditRecord): void {
    if (!this.enabled || this.failed) {
      return;
    }
    try {
      fs.mkdirSync(this.dir, { recursive: true });
      fs.appendFileSync(this.filePathFor(), JSON.stringify(record) + '\n', 'utf8');
    } catch {
      // 审计写不进去不能拖垮操作；只失败一次，避免每条都重试。
      this.failed = true;
    }
  }
}
