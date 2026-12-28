/**
 * [INPUT]: 依赖 node:fs、node:path
 * [OUTPUT]: 对外提供 discoverSession（会话发现）与 SessionFile / SessionCandidate / DiscoveryResult
 * [POS]: T7.2 的「找桥」一半。桥是单连接的，找错工程等于连错桥，所以这里宁可报 BRIDGE_BUSY 让人选
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 发现顺序（契约 technical-design §8.5）：
 *   1. --project / GAME_AGENT_PROJECT / cwd 作为主工程根；
 *   2. 主工程根没有会话时，扫 cwd 下一层「看起来像 Unity 工程」的目录（ProjectSettings/ProjectVersion.txt）；
 *   3. 多个存活候选 → BRIDGE_BUSY 并列 pid；GAME_AGENT_SESSION=<pid> 可指定。
 */
import fs from 'node:fs';
import path from 'node:path';

export interface SessionFile {
  pid: number;
  port: number;
  token: string;
  gameId: string;
  projectPath: string;
  mode: string;
  startedAt: string;
  gapVersion: string;
  allowGm: boolean;
}

export interface SessionCandidate {
  pid: number;
  port: number;
  projectPath: string;
  sessionPath: string;
  startedAt: string;
  gapVersion: string;
  allowGm: boolean;
}

export type DiscoveryResult =
  | { ok: true; session: SessionFile; sessionPath: string; warnings: string[] }
  | {
      ok: false;
      code: 'BRIDGE_UNREACHABLE' | 'BRIDGE_BUSY';
      message: string;
      hint: string;
      candidates: SessionCandidate[];
    };

const SESSION_RELATIVE = path.join('Temp', 'game-agent', 'session.json');
const MAX_SCAN_DIRS = 64;

export function sessionPathFor(projectRoot: string): string {
  return path.join(projectRoot, SESSION_RELATIVE);
}

function isPidAlive(pid: number): boolean {
  if (!Number.isInteger(pid) || pid <= 0) {
    return false;
  }
  try {
    process.kill(pid, 0);
    return true;
  } catch (error) {
    // EPERM 说明进程存在但不属于当前用户；ESRCH 才是真的没了。
    return (error as NodeJS.ErrnoException).code === 'EPERM';
  }
}

function readSessionFile(sessionPath: string): { session: SessionFile; warnings: string[] } | null {
  let text: string;
  try {
    text = fs.readFileSync(sessionPath, 'utf8');
  } catch {
    return null;
  }

  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
  } catch {
    return null;
  }

  if (typeof parsed !== 'object' || parsed === null) {
    return null;
  }

  const raw = parsed as Record<string, unknown>;
  const pid = typeof raw.pid === 'number' ? raw.pid : Number.NaN;
  const port = typeof raw.port === 'number' ? raw.port : Number.NaN;
  const token = typeof raw.token === 'string' ? raw.token : '';

  if (!Number.isInteger(pid) || !Number.isInteger(port) || token === '') {
    return null;
  }

  const warnings: string[] = [];
  const projectPath = typeof raw.projectPath === 'string' ? raw.projectPath : '';
  if (projectPath === '') {
    warnings.push('session.json 缺 projectPath，无法核对它属于哪个工程');
  }

  const session: SessionFile = {
    pid,
    port,
    token,
    gameId: typeof raw.gameId === 'string' ? raw.gameId : 'unknown',
    projectPath,
    mode: typeof raw.mode === 'string' ? raw.mode : 'editor',
    startedAt: typeof raw.startedAt === 'string' ? raw.startedAt : '',
    gapVersion: typeof raw.gapVersion === 'string' ? raw.gapVersion : '',
    allowGm: raw.allowGm === true,
  };

  return { session, warnings };
}

function looksLikeUnityProject(dir: string): boolean {
  try {
    return fs.existsSync(path.join(dir, 'ProjectSettings', 'ProjectVersion.txt'));
  } catch {
    return false;
  }
}

function candidateRoots(primaryRoot: string): string[] {
  const roots = [primaryRoot];

  let entries: fs.Dirent[];
  try {
    entries = fs.readdirSync(primaryRoot, { withFileTypes: true });
  } catch {
    return roots;
  }

  let scanned = 0;
  for (const entry of entries) {
    if (scanned >= MAX_SCAN_DIRS) {
      break;
    }
    if (!entry.isDirectory() || entry.name.startsWith('.')) {
      continue;
    }
    scanned += 1;
    const dir = path.join(primaryRoot, entry.name);
    if (looksLikeUnityProject(dir)) {
      roots.push(dir);
    }
  }

  return roots;
}

function toCandidate(session: SessionFile, sessionPath: string): SessionCandidate {
  return {
    pid: session.pid,
    port: session.port,
    projectPath: session.projectPath,
    sessionPath,
    startedAt: session.startedAt,
    gapVersion: session.gapVersion,
    allowGm: session.allowGm,
  };
}

/**
 * 找出一个可连的桥会话。
 *
 * @param primaryRoot 主工程根（--project / GAME_AGENT_PROJECT / cwd）
 * @param pidOverride GAME_AGENT_SESSION 指定的 pid
 */
export function discoverSession(primaryRoot: string, pidOverride?: string): DiscoveryResult {
  const roots = candidateRoots(primaryRoot);
  const alive: Array<{ session: SessionFile; sessionPath: string; warnings: string[] }> = [];
  const stale: SessionCandidate[] = [];

  for (const root of roots) {
    const sessionPath = sessionPathFor(root);
    const read = readSessionFile(sessionPath);
    if (!read) {
      continue;
    }
    if (isPidAlive(read.session.pid)) {
      alive.push({ session: read.session, sessionPath, warnings: read.warnings });
    } else {
      stale.push(toCandidate(read.session, sessionPath));
    }
  }

  if (pidOverride !== undefined && pidOverride !== '') {
    const wanted = Number(pidOverride);
    const hit = alive.find((entry) => entry.session.pid === wanted);
    if (hit) {
      return { ok: true, session: hit.session, sessionPath: hit.sessionPath, warnings: hit.warnings };
    }
    return {
      ok: false,
      code: 'BRIDGE_UNREACHABLE',
      message: `GAME_AGENT_SESSION 指定的 pid ${pidOverride} 没有对应的存活桥`,
      hint: '用 game-mcp doctor 看当前有哪些候选；去掉 GAME_AGENT_SESSION 让网关自动选',
      candidates: alive.map((entry) => toCandidate(entry.session, entry.sessionPath)),
    };
  }

  if (alive.length === 1) {
    const only = alive[0] as (typeof alive)[number];
    return { ok: true, session: only.session, sessionPath: only.sessionPath, warnings: only.warnings };
  }

  if (alive.length > 1) {
    return {
      ok: false,
      code: 'BRIDGE_BUSY',
      message: `发现 ${alive.length} 个存活的桥会话，无法自动选择`,
      hint: '用 GAME_AGENT_SESSION=<pid> 指定其中一个（pid 见 candidates）',
      candidates: alive.map((entry) => toCandidate(entry.session, entry.sessionPath)),
    };
  }

  if (stale.length > 0) {
    return {
      ok: false,
      code: 'BRIDGE_UNREACHABLE',
      message: `session.json 存在但对应进程已退出（pid ${stale.map((c) => c.pid).join(', ')}）`,
      hint: '桥已随 Editor 退出或域重载清理；请在 Unity 里重新进入 Play 模式',
      candidates: stale,
    };
  }

  return {
    ok: false,
    code: 'BRIDGE_UNREACHABLE',
    message: `没有找到桥会话（已查 ${roots.length} 个工程根）`,
    hint: '请先在 Unity Editor 里进入 Play 模式；桥就绪后会写 Temp/game-agent/session.json',
    candidates: [],
  };
}
