/**
 * [INPUT]: 依赖 node:fs、node:path、src/bridge/client、src/bridge/session、src/policy/policy、
 *          src/cli/agents、src/paths、src/rules、src/version
 * [OUTPUT]: 对外提供 runDoctor（可执行修复建议清单）
 * [POS]: T7.6 的 doctor。它只诊断与建议，不代写任何规则文件（AGENTS.md 尤其不碰）
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 */
import fs from 'node:fs';
import path from 'node:path';

import { BridgeClient } from '../bridge/client.js';
import { discoverSession, sessionPathFor } from '../bridge/session.js';
import { GatewayError } from '../errors.js';
import { distEntry, isUnityProject } from '../paths.js';
import { BRIDGE_POLICY_FILE, GATEWAY_POLICY_FILE, loadPolicy } from '../policy/policy.js';
import { CLAUDE_MD_BEGIN, CLAUDE_MD_END } from '../rules.js';
import { GAP_VERSION } from '../version.js';
import { AGENT_ADAPTERS, SERVER_KEY, type AgentContext } from './agents.js';

export interface DoctorOptions {
  projectRoot: string;
  home: string;
  sessionPid?: string;
  policyPath?: string;
}

export interface DoctorResult {
  lines: string[];
  exitCode: number;
}

type Mark = '✓' | '✗' | '!';

function line(mark: Mark, text: string): string {
  return `${mark} ${text}`;
}

function readTextIfExists(filePath: string): string | null {
  try {
    return fs.readFileSync(filePath, 'utf8');
  } catch {
    return null;
  }
}

function configLooksRight(adapterId: string, configPath: string, expectedDist: string): { ok: boolean; detail: string } {
  const text = readTextIfExists(configPath);
  if (text === null) {
    return { ok: false, detail: '配置文件不存在' };
  }

  if (adapterId === 'codex') {
    if (!text.includes(`[mcp_servers.${SERVER_KEY}]`)) {
      return { ok: false, detail: `没有 [mcp_servers.${SERVER_KEY}] 块` };
    }
    if (!text.includes(expectedDist)) {
      return { ok: false, detail: '块里的 args 没有指向本工程的 dist/game-mcp.js' };
    }
    return { ok: true, detail: '已指向本工程' };
  }

  try {
    const parsed: unknown = JSON.parse(text);
    if (typeof parsed !== 'object' || parsed === null) {
      return { ok: false, detail: '配置不是 JSON 对象' };
    }
    const servers = (parsed as Record<string, unknown>)['mcpServers'];
    if (typeof servers !== 'object' || servers === null) {
      return { ok: false, detail: '没有 mcpServers 段' };
    }
    const entry = (servers as Record<string, unknown>)[SERVER_KEY];
    if (typeof entry !== 'object' || entry === null) {
      return { ok: false, detail: `没有 ${SERVER_KEY} 条目` };
    }
    const args = (entry as Record<string, unknown>)['args'];
    if (!Array.isArray(args) || !args.includes(expectedDist)) {
      return { ok: false, detail: '条目的 args 没有指向本工程的 dist/game-mcp.js' };
    }
    return { ok: true, detail: '已指向本工程' };
  } catch (error) {
    return { ok: false, detail: `JSON 解析失败: ${(error as Error).message}` };
  }
}

export async function runDoctor(options: DoctorOptions): Promise<DoctorResult> {
  const lines: string[] = [];
  let failures = 0;
  const ctx: AgentContext = { projectRoot: options.projectRoot, home: options.home };
  const entry = distEntry();

  lines.push('game-mcp doctor');
  lines.push(`工程根: ${options.projectRoot}`);
  lines.push('');

  // ---- 1. 工程与自身 ----
  lines.push(line(isUnityProject(options.projectRoot) ? '✓' : '✗', `工程根含 ProjectSettings/ProjectVersion.txt`));
  if (!isUnityProject(options.projectRoot)) {
    failures += 1;
    lines.push('    修复：用 --project <Unity 工程根> 指定，或把 cwd 切到工程根');
  }

  const distExists = fs.existsSync(entry);
  lines.push(line(distExists ? '✓' : '✗', `打包产物 ${entry}`));
  if (!distExists) {
    failures += 1;
    lines.push('    修复：在 Tools/game-mcp 下跑 `npm install && npm run build`');
  }

  // ---- 2. 会话与 Play 状态 ----
  const sessionPath = sessionPathFor(options.projectRoot);
  const discovery = discoverSession(options.projectRoot, options.sessionPid);
  if (!discovery.ok) {
    failures += 1;
    lines.push(line('✗', `${discovery.code}: ${discovery.message}`));
    lines.push(`    修复：${discovery.hint}`);
    if (discovery.candidates.length > 0) {
      for (const candidate of discovery.candidates) {
        lines.push(
          `    候选 pid=${candidate.pid} port=${candidate.port} project=${candidate.projectPath} startedAt=${candidate.startedAt}`,
        );
      }
      lines.push('    修复：用 GAME_AGENT_SESSION=<pid> 指定');
    }
  } else {
    const session = discovery.session;
    lines.push(line('✓', `session.json: pid=${session.pid} port=${session.port} gapVersion=${session.gapVersion}`));
    lines.push(line('✓', `Editor 处于 Play 模式（pid ${session.pid} 存活）`));
    if (session.projectPath !== '' && path.resolve(session.projectPath) !== path.resolve(options.projectRoot)) {
      lines.push(
        line('!', `session.json 的 projectPath=${session.projectPath} 与当前工程根不一致（可能是从别处拷来的会话文件）`),
      );
    }
    for (const warning of discovery.warnings) {
      lines.push(line('!', warning));
    }
    if (session.gapVersion !== '' && session.gapVersion.split('.')[0] !== GAP_VERSION.split('.')[0]) {
      failures += 1;
      lines.push(
        line('✗', `gapVersion 不兼容：桥 ${session.gapVersion}，网关 ${GAP_VERSION}（主版本必须一致）`),
      );
      lines.push('    修复：升级网关或桥到同一主版本');
    }
  }
  lines.push(`    会话文件: ${sessionPath}`);

  // ---- 3. 握手 ----
  if (discovery.ok) {
    const client = new BridgeClient({ projectRoot: options.projectRoot, sessionPid: options.sessionPid });
    try {
      await client.ensureConnected();
      const hello = client.helloInfo;
      lines.push(line('✓', `hello 握手成功：gap=${hello?.gapVersion} game=${hello?.game.title ?? hello?.game.id}`));
      lines.push(line('✓', `桥能力: ${(hello?.capabilities ?? []).join(', ')}`));
      if (hello?.session.paused === true) {
        lines.push(line('!', 'Editor 处于暂停状态：动作会回 GAME_PAUSED，只读仍可用'));
      }

      // 桥在握手能力表里声明了 screenshot；声明与实现不一致会骗到 Agent，所以实测一次，如实报告。
      const shot = await client.request('screenshot', {});
      if (shot.ok) {
        const data = (shot.result ?? {}) as Record<string, unknown>;
        const width = typeof data['width'] === 'number' ? data['width'] : '?';
        const height = typeof data['height'] === 'number' ? data['height'] : '?';
        const bytes = typeof data['bytes'] === 'number' ? data['bytes'] : 0;
        lines.push(line('✓', `screenshot 可用（${width}x${height} · ${Math.round(bytes / 1024)}KB）`));
      } else if (shot.error.code === 'UNSUPPORTED') {
        lines.push(line('!', 'screenshot 未实现（桥回 UNSUPPORTED）'));
        lines.push('    影响：纯文本路径不受影响；不要让 Agent 以为截图可用');
      } else {
        lines.push(line('!', `screenshot 探测失败: ${shot.error.code} ${shot.error.message}`));
      }
    } catch (error) {
      failures += 1;
      const gatewayError = error instanceof GatewayError ? error : new GatewayError('GAME_ERROR', String(error));
      lines.push(line('✗', `${gatewayError.code}: ${gatewayError.message}`));
      if (gatewayError.hint) {
        lines.push(`    修复：${gatewayError.hint}`);
      }
    } finally {
      client.close();
    }
  }
  lines.push('');

  // ---- 4. 策略 ----
  const policy = loadPolicy(options.projectRoot, options.policyPath);
  lines.push(line('✓', `策略来源: ${policy.sources.join(' + ')}`));
  const gatewayPolicyPath = path.join(options.projectRoot, 'Tools', 'game-mcp', GATEWAY_POLICY_FILE);
  if (!fs.existsSync(gatewayPolicyPath)) {
    lines.push(line('!', `网关策略文件不存在（按缺省处理）: ${gatewayPolicyPath}`));
    lines.push('    缺省: requireConfirmRisk=[irreversible,external] maxStepsPerMinute=120 maxRequestsPerSecond=30');
  }
  const bridgePolicyPath = path.join(options.projectRoot, 'ProjectSettings', BRIDGE_POLICY_FILE);
  if (!fs.existsSync(bridgePolicyPath)) {
    lines.push(line('!', `桥侧策略文件不存在（桥按无 deny 规则处理，gm 硬闸仍生效）: ${bridgePolicyPath}`));
  }
  for (const warning of policy.warnings) {
    lines.push(line('!', warning));
  }
  lines.push(
    line('✓', `requireConfirmRisk=[${policy.requireConfirmRisk.join(',')}] maxStepsPerMinute=${policy.maxStepsPerMinute} maxRequestsPerSecond=${policy.maxRequestsPerSecond} audit=${policy.audit}`),
  );

  // ---- 5. 根 CLAUDE.md 短桩 ----
  const claudeMdPath = path.join(options.projectRoot, 'CLAUDE.md');
  const claudeMd = readTextIfExists(claudeMdPath);
  if (claudeMd === null) {
    lines.push(line('!', `根 CLAUDE.md 不存在: ${claudeMdPath}`));
    lines.push('    修复：跑 `game-mcp init --agent claude-code`（或任意 agent）写入带标记的短桩块');
  } else if (claudeMd.includes(CLAUDE_MD_BEGIN) && claudeMd.includes(CLAUDE_MD_END)) {
    lines.push(line('✓', `根 CLAUDE.md 含短桩标记块: ${claudeMdPath}`));
  } else {
    lines.push(line('!', `根 CLAUDE.md 没有完整的短桩标记块: ${claudeMdPath}`));
    lines.push('    修复：跑 `game-mcp init`（幂等替换）；标记不完整时 init 会拒绝覆盖并要求人工检查');
  }

  // ---- 6. 各客户端配置 ----
  for (const adapter of AGENT_ADAPTERS) {
    if (adapter.format === 'print') {
      continue;
    }
    const scope = adapter.defaultScope;
    const configPath = adapter.configPath(scope, ctx);
    const check = configLooksRight(adapter.id, configPath, entry);
    lines.push(line(check.ok ? '✓' : '!', `${adapter.label}（${scope}）: ${check.detail} — ${configPath}`));
    if (!check.ok) {
      lines.push(`    修复：跑 \`game-mcp init --agent ${adapter.id}\`（加 --dry-run 先看要写什么）`);
    }
    for (const note of adapter.notes) {
      lines.push(`    · ${note}`);
    }
  }

  // ---- 7. 其他客户端规则文件：只建议，不代写 ----
  const agentsMdPath = path.join(options.projectRoot, 'AGENTS.md');
  if (!fs.existsSync(agentsMdPath)) {
    lines.push('');
    lines.push(line('!', 'AGENTS.md 不存在（网关不创建也不修改它）'));
    lines.push('    建议：需要 Codex 等客户端自动读到规则时，自行把 `game-mcp init` 打印的短桩片段粘进对应规则文件');
  }

  lines.push('');
  lines.push(failures === 0 ? '结论: 没有阻断项' : `结论: ${failures} 个阻断项（✗）`);
  return { lines, exitCode: failures === 0 ? 0 : 1 };
}
