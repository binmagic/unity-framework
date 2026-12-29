/**
 * [INPUT]: 依赖 node:fs、node:path、node:url
 * [OUTPUT]: 对外提供 resolveProjectRoot / gatewayDir / isUnityProject / expandHome
 * [POS]: 客户端启动网关时的 cwd 不可控（可能是工程根，也可能不是），所以工程根要自己找
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const MAX_UPWARD = 8;

export function isUnityProject(dir: string): boolean {
  try {
    return fs.existsSync(path.join(dir, 'ProjectSettings', 'ProjectVersion.txt'));
  } catch {
    return false;
  }
}

function findUpward(start: string): string | null {
  let current = path.resolve(start);
  for (let i = 0; i < MAX_UPWARD; i++) {
    if (isUnityProject(current)) {
      return current;
    }
    const parent = path.dirname(current);
    if (parent === current) {
      break;
    }
    current = parent;
  }
  return null;
}

/** 网关自身所在目录（打包后是 dist/）。 */
export function gatewayDir(): string {
  return path.dirname(fileURLToPath(import.meta.url));
}

/** 打包产物路径（doctor 检查用）。 */
export function distEntry(): string {
  return path.join(gatewayDir(), 'game-mcp.js');
}

/**
 * 解析工程根：`--project` > GAME_AGENT_PROJECT > cwd（自身或向上找）> 网关所在仓库（向上找）> cwd。
 */
export function resolveProjectRoot(explicit?: string): string {
  if (explicit && explicit !== '') {
    return path.resolve(explicit);
  }

  const fromEnv = process.env['GAME_AGENT_PROJECT'];
  if (fromEnv && fromEnv !== '') {
    return path.resolve(fromEnv);
  }

  const cwd = process.cwd();
  const fromCwd = findUpward(cwd);
  if (fromCwd) {
    return fromCwd;
  }

  // 客户端常把 cwd 设成别的地方；网关自己就在 <工程根>/Tools/game-mcp/dist 里。
  const fromGateway = findUpward(gatewayDir());
  if (fromGateway) {
    return fromGateway;
  }

  return cwd;
}

export function expandHome(input: string, home: string): string {
  if (input === '~') {
    return home;
  }
  if (input.startsWith('~/')) {
    return path.join(home, input.slice(2));
  }
  return input;
}
