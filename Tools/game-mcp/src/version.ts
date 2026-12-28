/**
 * [INPUT]: 无
 * [OUTPUT]: 对外提供 GAP_VERSION / GATEWAY_NAME / GATEWAY_VERSION / SERVER_NAME
 * [POS]: 版本常量。GAP_VERSION 必须与桥的 GameAgentProtocol.GapVersion 同主版本（桥按主版本判兼容）
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 */

/** 网关声明的协议版本（桥按主版本兼容：1.x ↔ 1.y）。 */
export const GAP_VERSION = '1.0.0';

export const GATEWAY_NAME = 'game-mcp';
export const GATEWAY_VERSION = '0.1.0';

/** MCP server 名（客户端里显示的名字）。 */
export const SERVER_NAME = 'game-mcp';
