/**
 * [INPUT]: 依赖 node:path
 * [OUTPUT]: 对外提供 AGENT_ADAPTERS / getAdapter / buildJsonEntry / buildTomlBlock / SERVER_KEY
 * [POS]: T7.6 的客户端适配表。路径与键名以各客户端官方文档为准，作为可更新数据维护：
 *        claude-code 项目级 `.mcp.json`；codex 项目级 `.codex/config.toml`（或 ~/.codex/config.toml）；
 *        workbuddy `~/.workbuddy/mcp.json`；antigravity 工作区 `.agents/mcp_config.json`
 *        （或 ~/.gemini/config/mcp_config.json）。改路径只改这个文件
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 */
import path from 'node:path';

export type AgentId = 'claude-code' | 'codex' | 'workbuddy' | 'antigravity' | 'generic';
export type ConfigScope = 'project' | 'user';

/** 各 IDE 客户端 mcpServers 配置里的条目名；网关自身的包名/命令名仍是 game-mcp。 */
export const SERVER_KEY = 'GAP';

export interface AgentContext {
  projectRoot: string;
  home: string;
}

export interface AgentAdapter {
  id: AgentId;
  label: string;
  format: 'json' | 'toml' | 'print';
  scopes: ConfigScope[];
  defaultScope: ConfigScope;
  configPath: (scope: ConfigScope, ctx: AgentContext) => string;
  /** JSON 条目是否带 `"type": "stdio"`（只有文档明确写了才带）。 */
  includeTypeStdio?: boolean;
  /** 写完还要人做的一步（doctor 也会提示）。 */
  notes: string[];
}

export const AGENT_ADAPTERS: AgentAdapter[] = [
  {
    id: 'claude-code',
    label: 'Claude Code',
    format: 'json',
    scopes: ['project', 'user'],
    defaultScope: 'project',
    includeTypeStdio: true,
    configPath: (scope, ctx) =>
      scope === 'project' ? path.join(ctx.projectRoot, '.mcp.json') : path.join(ctx.home, '.claude.json'),
    notes: [
      '项目级服务器首次使用会弹批准提示；已关掉提示可用 `claude mcp reset-project-choices` 复位',
      '用户级写 ~/.claude.json 的顶层 mcpServers（不是 ~/.claude/mcp.json）',
    ],
  },
  {
    id: 'codex',
    label: 'Codex',
    format: 'toml',
    scopes: ['project', 'user'],
    defaultScope: 'project',
    configPath: (scope, ctx) =>
      scope === 'project' ? path.join(ctx.projectRoot, '.codex', 'config.toml') : path.join(ctx.home, '.codex', 'config.toml'),
    notes: ['项目级 .codex/config.toml 只在「受信任的项目」里生效', '也可以用 `codex mcp add GAP -- node <dist> --project <root>`'],
  },
  {
    id: 'workbuddy',
    label: 'WorkBuddy',
    format: 'json',
    scopes: ['user'],
    defaultScope: 'user',
    configPath: (_scope, ctx) => path.join(ctx.home, '.workbuddy', 'mcp.json'),
    notes: [
      '写的是 ~/.workbuddy/mcp.json（不是 .mcp.json）',
      '新 MCP 不会自动生效：在连接器管理页右上角打开「自定义连接器」，对 GAP 点「信任」',
    ],
  },
  {
    id: 'antigravity',
    label: 'Antigravity',
    format: 'json',
    scopes: ['project', 'user'],
    defaultScope: 'project',
    configPath: (scope, ctx) =>
      scope === 'project'
        ? path.join(ctx.projectRoot, '.agents', 'mcp_config.json')
        : path.join(ctx.home, '.gemini', 'config', 'mcp_config.json'),
    notes: ['工作区级配置在 Restricted Mode 下要先信任工作区才会加载', '新增条目可能要几分钟才出现在 MCP 列表里'],
  },
  {
    id: 'generic',
    label: '其他客户端（只打印片段）',
    format: 'print',
    scopes: ['project'],
    defaultScope: 'project',
    configPath: (_scope, ctx) => ctx.projectRoot,
    notes: ['不写任何文件；把打印出来的 JSON 片段粘到客户端自己的 MCP 配置里'],
  },
];

export function getAdapter(id: string): AgentAdapter | null {
  return AGENT_ADAPTERS.find((adapter) => adapter.id === id) ?? null;
}

export interface ServerEntryInput {
  distEntry: string;
  projectRoot: string;
}

/** stdio 条目：node <dist>/game-mcp.js --project <root>。 */
export function buildJsonEntry(adapter: AgentAdapter, input: ServerEntryInput): Record<string, unknown> {
  const entry: Record<string, unknown> = {
    command: 'node',
    args: [input.distEntry, '--project', input.projectRoot],
  };
  if (adapter.includeTypeStdio) {
    entry['type'] = 'stdio';
  }
  return entry;
}

/** Codex 的 TOML 块（幂等替换用）。 */
export function buildTomlBlock(input: ServerEntryInput): string {
  const args = [input.distEntry, '--project', input.projectRoot]
    .map((item) => JSON.stringify(item))
    .join(', ');
  return [
    `[mcp_servers.${SERVER_KEY}]`,
    `command = "node"`,
    `args = [${args}]`,
    // 网关自己的超时更长（invoke 30s、wait 最高 60s），客户端默认 60s 会误杀。
    `startup_timeout_sec = 20`,
    `tool_timeout_sec = 180`,
  ].join('\n');
}
