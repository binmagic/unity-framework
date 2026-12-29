/**
 * [INPUT]: 依赖 @modelcontextprotocol/sdk（stdio 传输）、src/server、src/gateway、src/bridge/client、
 *          src/policy/*、src/cli/*、src/paths、src/version
 * [OUTPUT]: 对外提供 CLI 入口：无子命令 = stdio MCP 服务；`init` / `doctor` / `--version` / `--help`
 * [POS]: T7.1 的启动面。stdout 是 MCP 通道，任何日志都必须走 stderr——往 stdout 打一行就毁掉整个会话
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 用法：
 *   node dist/game-mcp.js [--project <Unity 工程根>] [--policy <策略文件>]
 *   node dist/game-mcp.js init [--agent claude-code|codex|workbuddy|antigravity|generic|all]
 *                              [--scope project|user] [--dry-run] [--remove] [--no-claude-md]
 *   node dist/game-mcp.js doctor [--project <根>]
 */
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js';
import os from 'node:os';

import { BridgeClient } from './bridge/client.js';
import { runDoctor } from './cli/doctor.js';
import { runInit } from './cli/init.js';
import { AGENT_ADAPTERS, type AgentId, type ConfigScope } from './cli/agents.js';
import { Gateway } from './gateway.js';
import { gatewayDir, resolveProjectRoot } from './paths.js';
import { AuditLog } from './policy/audit.js';
import { loadPolicy } from './policy/policy.js';
import { createServer } from './server.js';
import { GAP_VERSION, GATEWAY_NAME, GATEWAY_VERSION } from './version.js';

interface ParsedArgs {
  command: string | null;
  flags: Map<string, string | boolean>;
}

const VALUE_FLAGS = new Set(['project', 'policy', 'agent', 'scope', 'session']);

function parseArgs(argv: string[]): ParsedArgs {
  const flags = new Map<string, string | boolean>();
  let command: string | null = null;

  for (let i = 0; i < argv.length; i++) {
    const token = argv[i] as string;
    if (token.startsWith('--')) {
      const name = token.slice(2);
      if (VALUE_FLAGS.has(name)) {
        const next = argv[i + 1];
        if (next === undefined || next.startsWith('--')) {
          throw new Error(`--${name} 需要一个值`);
        }
        flags.set(name, next);
        i += 1;
      } else {
        flags.set(name, true);
      }
      continue;
    }
    if (command === null) {
      command = token;
      continue;
    }
    throw new Error(`无法识别的参数: ${token}`);
  }

  return { command, flags };
}

function flagString(flags: Map<string, string | boolean>, name: string): string | undefined {
  const value = flags.get(name);
  return typeof value === 'string' ? value : undefined;
}

function flagBool(flags: Map<string, string | boolean>, name: string): boolean {
  return flags.get(name) === true;
}

function usage(): string {
  return [
    `${GATEWAY_NAME} ${GATEWAY_VERSION}（GAP ${GAP_VERSION}）`,
    '',
    '用法:',
    '  node dist/game-mcp.js [--project <Unity 工程根>] [--policy <策略文件>]',
    '      启动 stdio MCP 服务（客户端就是这样拉起它的）',
    '',
    '  node dist/game-mcp.js init [--agent <id|all>] [--scope project|user] [--dry-run] [--remove] [--no-claude-md]',
    '      幂等写 MCP 配置；短桩只写仓库根 CLAUDE.md 的带标记块（不创建也不修改 AGENTS.md）',
    `      --agent 可选: ${AGENT_ADAPTERS.map((adapter) => adapter.id).join(' | ')} | all（可逗号分隔）`,
    '',
    '  node dist/game-mcp.js doctor [--project <Unity 工程根>]',
    '      诊断 Play 状态 / session.json / 握手 / gapVersion / 策略 / 短桩 / 各客户端配置',
    '',
    '环境变量:',
    '  GAME_AGENT_PROJECT   工程根（等价 --project）',
    '  GAME_AGENT_SESSION   指定桥 pid（多候选时用）',
    '  GAME_AGENT_POLICY    网关策略文件（等价 --policy）',
    '  GAME_MCP_DEBUG=1     往 stderr 打诊断日志（不要往 stdout 打）',
  ].join('\n');
}

function resolveAgents(raw: string | undefined): AgentId[] {
  if (raw === undefined || raw === '' || raw === 'all') {
    return AGENT_ADAPTERS.map((adapter) => adapter.id);
  }
  const ids = raw.split(',').map((item) => item.trim()).filter((item) => item !== '');
  const unknown = ids.filter((id) => !AGENT_ADAPTERS.some((adapter) => adapter.id === id));
  if (unknown.length > 0) {
    throw new Error(`未知 --agent: ${unknown.join(', ')}（可选: ${AGENT_ADAPTERS.map((a) => a.id).join(' | ')} | all）`);
  }
  return ids as AgentId[];
}

async function startStdioServer(flags: Map<string, string | boolean>): Promise<void> {
  const projectRoot = resolveProjectRoot(flagString(flags, 'project'));
  const policyPath = flagString(flags, 'policy');
  const sessionPid = flagString(flags, 'session') ?? process.env['GAME_AGENT_SESSION'];

  const bridge = new BridgeClient({ projectRoot, sessionPid });
  const policy = loadPolicy(projectRoot, policyPath, gatewayDir());
  const audit = new AuditLog(projectRoot, policy.audit);
  const gateway = new Gateway({ projectRoot, bridge, policy, audit });
  const server = createServer(gateway);

  const debug = process.env['GAME_MCP_DEBUG'] === '1';
  if (debug) {
    process.stderr.write(`[game-mcp] project=${projectRoot} policy=${policy.sources.join(' + ')}\n`);
  }

  const shutdown = (): void => {
    bridge.close();
  };
  process.on('SIGINT', shutdown);
  process.on('SIGTERM', shutdown);
  process.on('exit', shutdown);
  // 客户端关掉 stdin 就是「会话结束」：主动断桥，别让 Editor 里留一条僵尸连接占着单连接名额。
  process.stdin.on('end', shutdown);
  process.stdin.on('close', shutdown);

  const transport = new StdioServerTransport();
  await server.connect(transport);

  if (debug) {
    process.stderr.write('[game-mcp] stdio ready\n');
  }
}

async function main(): Promise<number> {
  let parsed: ParsedArgs;
  try {
    parsed = parseArgs(process.argv.slice(2));
  } catch (error) {
    process.stderr.write(`${(error as Error).message}\n\n${usage()}\n`);
    return 2;
  }

  const { command, flags } = parsed;

  if (flagBool(flags, 'help') || command === 'help') {
    process.stdout.write(`${usage()}\n`);
    return 0;
  }

  if (flagBool(flags, 'version') || command === 'version') {
    process.stdout.write(`${GATEWAY_NAME} ${GATEWAY_VERSION} (gap ${GAP_VERSION})\n`);
    return 0;
  }

  if (command === 'init') {
    const projectRoot = resolveProjectRoot(flagString(flags, 'project'));
    let agents: AgentId[];
    try {
      agents = resolveAgents(flagString(flags, 'agent'));
    } catch (error) {
      process.stderr.write(`${(error as Error).message}\n`);
      return 2;
    }
    const scopeRaw = flagString(flags, 'scope');
    if (scopeRaw !== undefined && scopeRaw !== 'project' && scopeRaw !== 'user') {
      process.stderr.write(`--scope 只支持 project | user，收到: ${scopeRaw}\n`);
      return 2;
    }

    const result = runInit({
      projectRoot,
      home: os.homedir(),
      agents,
      scope: scopeRaw as ConfigScope | undefined,
      dryRun: flagBool(flags, 'dry-run'),
      remove: flagBool(flags, 'remove'),
      skipClaudeMd: flagBool(flags, 'no-claude-md'),
    });
    process.stdout.write(`${result.lines.join('\n')}\n`);
    return result.exitCode;
  }

  if (command === 'doctor') {
    const projectRoot = resolveProjectRoot(flagString(flags, 'project'));
    const result = await runDoctor({
      projectRoot,
      home: os.homedir(),
      sessionPid: flagString(flags, 'session') ?? process.env['GAME_AGENT_SESSION'],
      policyPath: flagString(flags, 'policy'),
    });
    process.stdout.write(`${result.lines.join('\n')}\n`);
    return result.exitCode;
  }

  if (command !== null) {
    process.stderr.write(`未知子命令: ${command}\n\n${usage()}\n`);
    return 2;
  }

  await startStdioServer(flags);
  return 0;
}

main()
  .then((code) => {
    if (code !== 0) {
      process.exit(code);
    }
  })
  .catch((error: unknown) => {
    process.stderr.write(`[game-mcp] 启动失败: ${(error as Error)?.stack ?? String(error)}\n`);
    process.exit(1);
  });
