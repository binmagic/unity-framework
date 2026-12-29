/**
 * [INPUT]: 依赖 node:fs、node:path、src/cli/agents、src/rules、src/paths
 * [OUTPUT]: 对外提供 runInit（幂等写 MCP 配置 + 根 CLAUDE.md 带标记短桩块）
 * [POS]: T7.6 的 init。**只写仓库根 CLAUDE.md**，不创建也不修改 AGENTS.md（Q1）；
 *        其他客户端只写 MCP 配置并输出可人工粘贴的短桩片段
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 幂等：重复运行只替换带标记的块与同名 server 条目，不产生重复块。
 */
import fs from 'node:fs';
import path from 'node:path';

import { CLAUDE_MD_BEGIN, CLAUDE_MD_BLOCK, CLAUDE_MD_END, SHORT_STUB } from '../rules.js';
import { distEntry } from '../paths.js';
import {
  AGENT_ADAPTERS,
  SERVER_KEY,
  buildJsonEntry,
  buildTomlBlock,
  getAdapter,
  type AgentContext,
  type AgentId,
  type ConfigScope,
} from './agents.js';

export interface InitOptions {
  projectRoot: string;
  home: string;
  agents: AgentId[];
  scope?: ConfigScope;
  dryRun: boolean;
  remove: boolean;
  /** 不碰根 CLAUDE.md（只想改 MCP 配置时用）。 */
  skipClaudeMd: boolean;
}

export interface InitResult {
  lines: string[];
  exitCode: number;
}

function readTextIfExists(filePath: string): string | null {
  try {
    return fs.readFileSync(filePath, 'utf8');
  } catch {
    return null;
  }
}

function writeFileEnsured(filePath: string, content: string): void {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  fs.writeFileSync(filePath, content, 'utf8');
}

// ------------------------------------------------------------------
// 根 CLAUDE.md 的带标记块
// ------------------------------------------------------------------

export interface BlockResult {
  status: 'created' | 'updated' | 'unchanged' | 'removed' | 'error';
  detail: string;
  content: string | null;
}

export function applyClaudeMdBlock(filePath: string, remove: boolean): BlockResult {
  const existing = readTextIfExists(filePath);

  if (existing === null) {
    if (remove) {
      return { status: 'unchanged', detail: '文件不存在，无需清除', content: null };
    }
    return { status: 'created', detail: '新建文件并写入短桩块', content: `${CLAUDE_MD_BLOCK}\n` };
  }

  const beginIndex = existing.indexOf(CLAUDE_MD_BEGIN);
  const endIndex = existing.indexOf(CLAUDE_MD_END);

  if (beginIndex < 0 && endIndex < 0) {
    if (remove) {
      return { status: 'unchanged', detail: '文件里没有标记块', content: existing };
    }
    const separator = existing.endsWith('\n') ? '\n' : '\n\n';
    return { status: 'updated', detail: '在文件末尾追加短桩块', content: `${existing}${separator}${CLAUDE_MD_BLOCK}\n` };
  }

  if (beginIndex < 0 || endIndex < 0 || endIndex < beginIndex) {
    return {
      status: 'error',
      detail: '标记不完整（只找到 begin 或 end）：请人工检查，init 不猜',
      content: existing,
    };
  }

  const before = existing.slice(0, beginIndex);
  const after = existing.slice(endIndex + CLAUDE_MD_END.length);

  if (remove) {
    const rest = `${before}${after}`.replace(/\n{3,}/g, '\n\n').trim();
    return {
      status: 'removed',
      detail: '移除短桩块',
      // 只剩空白的文件是我们自己创建的，可以连文件一起删掉。
      content: rest === '' ? null : `${rest}\n`,
    };
  }

  const next = `${before}${CLAUDE_MD_BLOCK}${after}`;
  if (next === existing) {
    return { status: 'unchanged', detail: '短桩块已是最新', content: existing };
  }
  return { status: 'updated', detail: '替换短桩块', content: next };
}

// ------------------------------------------------------------------
// JSON / TOML 配置
// ------------------------------------------------------------------

function upsertJsonServer(
  filePath: string,
  entry: Record<string, unknown> | null,
): { status: 'created' | 'updated' | 'unchanged' | 'removed' | 'error'; detail: string; content: string | null } {
  const existing = readTextIfExists(filePath);
  let root: Record<string, unknown> = {};

  if (existing !== null && existing.trim() !== '') {
    try {
      const parsed: unknown = JSON.parse(existing);
      if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) {
        return { status: 'error', detail: '文件不是 JSON 对象：init 不覆盖', content: null };
      }
      root = parsed as Record<string, unknown>;
    } catch (error) {
      return { status: 'error', detail: `JSON 解析失败：${(error as Error).message}；init 不覆盖`, content: null };
    }
  }

  const servers = (root['mcpServers'] ?? {}) as Record<string, unknown>;
  if (typeof servers !== 'object' || servers === null || Array.isArray(servers)) {
    return { status: 'error', detail: 'mcpServers 不是对象：init 不覆盖', content: null };
  }

  const had = Object.prototype.hasOwnProperty.call(servers, SERVER_KEY);
  const previous = servers[SERVER_KEY];

  if (entry === null) {
    if (!had) {
      return { status: 'unchanged', detail: `没有 ${SERVER_KEY} 条目`, content: existing };
    }
    delete servers[SERVER_KEY];
  } else {
    if (had && JSON.stringify(previous) === JSON.stringify(entry)) {
      return { status: 'unchanged', detail: '条目已是最新', content: existing };
    }
    servers[SERVER_KEY] = entry;
  }

  root['mcpServers'] = servers;
  const content = `${JSON.stringify(root, null, 2)}\n`;
  const status = entry === null ? 'removed' : existing === null ? 'created' : 'updated';
  return { status, detail: entry === null ? `移除 ${SERVER_KEY} 条目` : `写入 ${SERVER_KEY} 条目`, content };
}

function upsertTomlServer(
  filePath: string,
  block: string | null,
): { status: 'created' | 'updated' | 'unchanged' | 'removed' | 'error'; detail: string; content: string | null } {
  const existing = readTextIfExists(filePath);
  const header = `[mcp_servers.${SERVER_KEY}]`;

  if (existing === null || existing.trim() === '') {
    if (block === null) {
      return { status: 'unchanged', detail: '文件不存在，无需清除', content: null };
    }
    return { status: 'created', detail: '新建文件并写入 TOML 块', content: `${block}\n` };
  }

  const lines = existing.split('\n');
  const startIndex = lines.findIndex((line) => line.trim() === header);

  if (startIndex < 0) {
    if (block === null) {
      return { status: 'unchanged', detail: '没有 game-mcp 块', content: existing };
    }
    const separator = existing.endsWith('\n') ? '\n' : '\n\n';
    return { status: 'updated', detail: '在文件末尾追加 TOML 块', content: `${existing}${separator}${block}\n` };
  }

  let endIndex = lines.length;
  for (let i = startIndex + 1; i < lines.length; i++) {
    const line = lines[i] as string;
    if (line.startsWith('[') && line.trim() !== '') {
      endIndex = i;
      break;
    }
  }

  const before = lines.slice(0, startIndex).join('\n');
  const after = lines.slice(endIndex).join('\n');

  if (block === null) {
    const rest = [before, after].filter((part) => part.trim() !== '').join('\n').replace(/\n{3,}/g, '\n\n');
    return {
      status: 'removed',
      detail: '移除 game-mcp 块',
      content: rest.trim() === '' ? null : `${rest}\n`,
    };
  }

  const next = [before, block, after].filter((part) => part.trim() !== '').join('\n');
  const content = `${next}\n`;
  if (content === existing) {
    return { status: 'unchanged', detail: 'TOML 块已是最新', content: existing };
  }
  return { status: 'updated', detail: '替换 TOML 块', content };
}

// ------------------------------------------------------------------
// init 主体
// ------------------------------------------------------------------

export function runInit(options: InitOptions): InitResult {
  const lines: string[] = [];
  let exitCode = 0;

  const ctx: AgentContext = { projectRoot: options.projectRoot, home: options.home };
  const entryInput = { distEntry: distEntry(), projectRoot: options.projectRoot };

  lines.push(`game-mcp init${options.dryRun ? '（dry-run，不写文件）' : ''}`);
  lines.push(`工程根: ${options.projectRoot}`);
  lines.push(`网关入口: ${entryInput.distEntry}`);
  lines.push('');

  // ---- 根 CLAUDE.md 短桩 ----
  if (!options.skipClaudeMd) {
    const claudeMdPath = path.join(options.projectRoot, 'CLAUDE.md');
    const block = applyClaudeMdBlock(claudeMdPath, options.remove);
    lines.push(`[CLAUDE.md] ${claudeMdPath}`);
    if (block.status === 'error') {
      lines.push(`  ✗ ${block.detail}`);
      exitCode = 1;
    } else {
      if (!options.dryRun) {
        if (block.content === null) {
          try {
            fs.rmSync(claudeMdPath, { force: true });
          } catch {
            // 忽略：文件可能已被外部删掉。
          }
        } else if (block.content !== null && block.status !== 'unchanged') {
          writeFileEnsured(claudeMdPath, block.content);
        }
      }
      lines.push(`  ${block.status === 'unchanged' ? '·' : '✓'} ${block.detail}`);
    }
    lines.push('');
  }

  // ---- 各客户端 MCP 配置 ----
  for (const id of options.agents) {
    const adapter = getAdapter(id);
    if (!adapter) {
      lines.push(`✗ 未知客户端: ${id}`);
      exitCode = 1;
      continue;
    }

    const scope = options.scope ?? adapter.defaultScope;
    if (!adapter.scopes.includes(scope)) {
      lines.push(`✗ ${adapter.label} 不支持 --scope ${scope}（支持: ${adapter.scopes.join(' / ')}）`);
      exitCode = 1;
      continue;
    }

    if (adapter.format === 'print') {
      lines.push(`[${adapter.label}] 不写文件，片段如下：`);
      lines.push(
        JSON.stringify(
          { mcpServers: { [SERVER_KEY]: buildJsonEntry(adapter, entryInput) } },
          null,
          2,
        ),
      );
      for (const note of adapter.notes) {
        lines.push(`  · ${note}`);
      }
      lines.push('');
      continue;
    }

    const configPath = adapter.configPath(scope, ctx);
    const result =
      adapter.format === 'json'
        ? upsertJsonServer(configPath, options.remove ? null : buildJsonEntry(adapter, entryInput))
        : upsertTomlServer(configPath, options.remove ? null : buildTomlBlock(entryInput));

    lines.push(`[${adapter.label}] ${configPath}（scope=${scope}）`);
    if (result.status === 'error') {
      lines.push(`  ✗ ${result.detail}`);
      exitCode = 1;
    } else {
      if (!options.dryRun && result.status !== 'unchanged') {
        if (result.content === null) {
          try {
            fs.rmSync(configPath, { force: true });
          } catch {
            // 忽略。
          }
        } else if (result.content !== null) {
          writeFileEnsured(configPath, result.content);
        }
      }
      lines.push(`  ${result.status === 'unchanged' ? '·' : '✓'} ${result.detail}`);
    }
    for (const note of adapter.notes) {
      lines.push(`  · ${note}`);
    }
    lines.push('');
  }

  // ---- 其他客户端的规则文件：只给片段，不代写 ----
  if (!options.remove) {
    lines.push('其他客户端的规则文件由使用者自行处理：网关**不创建也不修改 AGENTS.md**。');
    lines.push('需要的话把下面这段粘到对应客户端的规则文件里：');
    lines.push('---');
    lines.push(SHORT_STUB);
    lines.push('---');
    lines.push('');
    lines.push(`可用客户端: ${AGENT_ADAPTERS.map((adapter) => adapter.id).join(' | ')}（--agent all 写全部）`);
  }

  return { lines, exitCode };
}
