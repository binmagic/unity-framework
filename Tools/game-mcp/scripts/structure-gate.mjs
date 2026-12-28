#!/usr/bin/env node
/**
 * [INPUT]: 依赖 node:fs、node:path（纯静态扫描，不依赖 Unity 或网关进程）
 * [OUTPUT]: 四条结构门禁断言，任一失败 exit 1
 * [POS]: T8.4 结构门禁 CI。保证桥代码严格限定在 Editor 程序集内、
 *        运行时程序集零引用、不新增桥编译宏、打包机不残留 session.json
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 用法：node Tools/game-mcp/scripts/structure-gate.mjs [--root <Unity工程根>]
 */

import fs from 'node:fs';
import path from 'node:path';

const BRIDGE_DIR = path.join('Assets', 'Editor', 'GameAgent');
const BRIDGE_TYPES = [
  'GameAgentPump', 'GameAgentProtocol', 'GameAgentObserve', 'GameAgentAct',
  'GameAgentPolicy', 'GameAgentServer', 'GameAgentSession', 'GameAgentJson',
  'GameAgentInput', 'GameAgentDrag', 'GameAgentFieldAct', 'GameAgentInvoke',
  'GameAgentWait', 'GameAgentEvents', 'GameAgentQuery', 'GameAgentLua',
  'GameAgentMenu', 'GameAgentLog', 'WebSocketCodec', 'IGameAgentContext',
  'GameAgentFault', 'GameAgentRequest', 'GameAgentConnection',
];
const BRIDGE_TYPE_RE = new RegExp(`\\b(${BRIDGE_TYPES.join('|')})\\b`);
const GAME_AGENT_TOKEN_RE = /\b(?:IGameAgent\w*|GameAgent[A-Z]\w*)\b|(?<![\w.])GameAgent\./;
const BRIDGE_MACRO_RE = /GAME[_]?AGENT|GAME[_]?MCP|\bGAP[_]?(?:V|MCP)/i;

function walk(dir, out = []) {
  let entries;
  try {
    entries = fs.readdirSync(dir, { withFileTypes: true });
  } catch {
    return out;
  }
  for (const entry of entries) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      // 跳过第三方库与 Unity 生成目录，避免无关扫描噪声
      if (entry.name === 'Library' || entry.name === 'Temp' || entry.name === 'Logs' ||
          entry.name === 'obj' || entry.name === 'bin' || entry.name === 'node_modules') {
        continue;
      }
      walk(full, out);
    } else if (entry.name.endsWith('.cs')) {
      out.push(full);
    }
  }
  return out;
}

function rel(root, full) {
  return path.relative(root, full).split(path.sep).join('/');
}

function run(root) {
  const files = walk(path.join(root, 'Assets'));
  const results = [];

  // 断言 1：Assets/Editor/GameAgent/** 之外无桥源文件
  const straySources = [];
  for (const file of files) {
    const r = rel(root, file);
    if (r.startsWith(BRIDGE_DIR + '/')) {
      continue;
    }
    const text = fs.readFileSync(file, 'utf8');
    if (BRIDGE_TYPE_RE.test(text) || /\bclass\s+GameAgent\w*/.test(text)) {
      straySources.push(r);
    }
  }
  results.push({
    name: 'A1 桥源文件全部位于 Assets/Editor/GameAgent/**',
    ok: straySources.length === 0,
    detail: straySources.length === 0 ? `扫描 ${files.length} 个 .cs，无越界` : straySources.join(', '),
  });

  // 断言 2：Assembly-CSharp（运行时程序集，Assets/Editor 之外）无 GameAgent 类型引用
  const runtimeRefs = [];
  for (const file of files) {
    const r = rel(root, file);
    if (r.startsWith('Assets/Editor/')) {
      continue;
    }
    const text = fs.readFileSync(file, 'utf8');
    if (GAME_AGENT_TOKEN_RE.test(text)) {
      runtimeRefs.push(r);
    }
  }
  results.push({
    name: 'A2 Assembly-CSharp 中无 GameAgent 类型引用',
    ok: runtimeRefs.length === 0,
    detail: runtimeRefs.length === 0 ? '运行时 .cs 零引用' : runtimeRefs.join(', '),
  });

  // 断言 3：Scripting Define Symbols 无桥相关编译宏
  const settingsPath = path.join(root, 'ProjectSettings', 'ProjectSettings.asset');
  const macroHits = [];
  if (fs.existsSync(settingsPath)) {
    const text = fs.readFileSync(settingsPath, 'utf8');
    const lines = text.split(/\r?\n/);
    for (let i = 0; i < lines.length; i++) {
      if (lines[i].includes('scriptingDefineSymbols:')) {
        for (let j = i + 1; j < lines.length && /^\s{4}\S/.test(lines[j]); j++) {
          const symbols = lines[j].replace(/^\s*\S+:\s*/, '').split(';').map((s) => s.trim());
          for (const symbol of symbols) {
            if (BRIDGE_MACRO_RE.test(symbol)) {
              macroHits.push(symbol);
            }
          }
        }
      }
    }
  }
  results.push({
    name: 'A3 Scripting Define Symbols 无桥相关宏',
    ok: macroHits.length === 0,
    detail: macroHits.length === 0 ? (fs.existsSync(settingsPath) ? '未发现桥宏' : 'ProjectSettings.asset 不存在（跳过）') : [...new Set(macroHits)].join(', '),
  });

  // 断言 4：打包机 / CI 无 Temp/game-agent/session.json
  const sessionPath = path.join(root, 'Temp', 'game-agent', 'session.json');
  results.push({
    name: 'A4 打包机无 Temp/game-agent/session.json',
    ok: !fs.existsSync(sessionPath),
    detail: fs.existsSync(sessionPath) ? '发现桥会话残留（Editor 仍在 Play 或未清理）' : '无残留会话文件',
  });

  for (const r of results) {
    console.log(`${r.ok ? '✓' : '✗'} ${r.name} — ${r.detail}`);
  }
  const failed = results.filter((r) => !r.ok);
  console.log(`\n结构门禁：${results.length - failed.length}/${results.length} 通过`);
  return failed.length === 0;
}

const args = process.argv.slice(2);
let root = process.cwd();
for (let i = 0; i < args.length; i++) {
  if (args[i] === '--root' && args[i + 1]) {
    root = path.resolve(args[++i]);
  }
}
process.exit(run(root) ? 0 : 1);
