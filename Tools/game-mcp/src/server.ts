/**
 * [INPUT]: 依赖 @modelcontextprotocol/sdk、src/gateway、src/tools、src/rules、src/version
 * [OUTPUT]: 对外提供 createServer（装好 14 个工具与 server instructions 的 McpServer）
 * [POS]: stdio 与（将来的）HTTP 传输共用这一层；传输只负责收发，不碰工具逻辑
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 */
import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';

import type { Gateway } from './gateway.js';
import { SERVER_INSTRUCTIONS } from './rules.js';
import { registerTools } from './tools.js';
import { GATEWAY_VERSION, SERVER_NAME } from './version.js';

export function createServer(gateway: Gateway): McpServer {
  const server = new McpServer(
    { name: SERVER_NAME, version: GATEWAY_VERSION },
    {
      // 守则三层送达的第一层：支持 instructions 字段的客户端自动拿到。
      instructions: SERVER_INSTRUCTIONS,
    },
  );

  registerTools(server, gateway);
  return server;
}
