/**
 * [INPUT]: 依赖 esbuild
 * [OUTPUT]: 把 src/index.ts 打成单文件 dist/game-mcp.js（各客户端以 `node <path>` 启动）
 * [POS]: T7.1 的构建入口。产物自包含（SDK 与 zod 都打进去），运行时不再需要 node_modules
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 用法：node build.mjs [--watch]
 */
import { build, context } from 'esbuild';
import { chmodSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const outfile = join(here, 'dist', 'game-mcp.js');

const options = {
  entryPoints: [join(here, 'src', 'index.ts')],
  outfile,
  bundle: true,
  platform: 'node',
  target: 'node18',
  format: 'esm',
  // 打包单文件的目的是「客户端只写 node <path> 就能起」；依赖全部内联。
  // 例外：Node 内置模块由 esbuild 按 platform=node 自动标为 external。
  banner: { js: '#!/usr/bin/env node' },
  sourcemap: false,
  minify: false,
  legalComments: 'none',
  logLevel: 'info',
};

mkdirSync(dirname(outfile), { recursive: true });

if (process.argv.includes('--watch')) {
  const ctx = await context(options);
  await ctx.watch();
  console.error('[game-mcp] watching…');
} else {
  await build(options);
  try {
    chmodSync(outfile, 0o755);
  } catch {
    // Windows 上没有可执行位，忽略。
  }
  console.error(`[game-mcp] built ${outfile}`);
}
