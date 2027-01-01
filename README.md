# game-mcp 接入与对接指南

本仓库的 `feature/mcp` 分支提供 **GAP v1**：让 Claude Code、Codex、WorkBuddy、Antigravity 等 Agent 通过标准 MCP 操作 Unity Editor 中正在运行的游戏（观察界面、点击/输入/拖拽控件、读玩法数据、调用游戏自定义动作）。

桥代码只在 `Assets/Editor/GameAgent/`，不进运行时包；网关是无状态 Node 进程，走 **stdio** 传输。

## 架构与分层

```
Agent 客户端 ──(MCP over stdio)──> Tools/game-mcp/dist/game-mcp.js
                                    │ 工具面 14 个 / 守则 / 策略 / 审计 / 渲染
                                    │ GAP v1 WebSocket（单连接 + hello 握手）
                                    ▼
                        Unity Editor 桥 Assets/Editor/GameAgent/
                        （Play 模式启动，写 Temp/game-agent/session.json）
                                    │
                                    ▼
                        游戏 UI / Lua Provider / 自定义 Pack
```

| 层 | 位置 | 说明 |
|---|---|---|
| 冻结契约 | `Tools/game-mcp/protocol/gap-v1.json` | GAP 1.0.0，**只增不改**；定义方法、错误码、模型与能力 |
| Editor 桥 | `Assets/Editor/GameAgent/` | 进入 Play 模式时自动起本地 WebSocket，退出 Play / 域重载 / 退出 Editor 时清理 |
| MCP 网关 | `Tools/game-mcp/` | Node ≥ 18 + TypeScript，打包为单文件 `dist/game-mcp.js`（已 gitignore） |

桥是**单连接**的：第二个连接会收到 `BRIDGE_BUSY` 帧后被关闭。因此同一时刻只能有一个 Agent 会话接桥；`doctor` 也不要与正在运行的网关并发。

---

## 1. 前置条件与构建

1. Unity Editor（本工程验证版本 `2022.3.62f3c1`），打开本工程并进入 **Play 模式**。桥在 `Temp/game-agent/session.json` 写入 `pid`、端口、token 与 `gapVersion`。
2. Node.js **≥ 18**（网关自带最小 RFC6455 WebSocket 客户端，不依赖 Node ≥ 22 的全局 `WebSocket`）。
3. 构建网关（`dist/` 不入库，clone 后必须构建一次）：

**菜单一键完成（推荐）**：Unity 菜单 `Tools/Game Agent/安装 MCP（WorkBuddy）` 会自动探测 Node.js（含 Dock 启动时的 PATH 兜底）、按需执行 `npm install` 与 `npm run build`、幂等写入 `~/.workbuddy/mcp.json` 的 `GAP` 条目、启用桥并请求进入 Play 模式；已有产物且源码未变时直接跳过构建。状态可用 `Tools/Game Agent/查看端口与会话` 诊断。

等价命令行：

```bash
cd <工程根>/Tools/game-mcp
npm install
npm run typecheck
npm run build
node dist/game-mcp.js --version
```

本工程根路径示例：`/Users/bianxueming/Unity/lianlian-game`。

---

## 2. 快速接入

### 2.1 一键写入客户端配置

```bash
cd <工程根>/Tools/game-mcp
node dist/game-mcp.js init --agent claude-code --dry-run   # 先看要写什么
node dist/game-mcp.js init --agent claude-code             # 实际写入
```

`init` 是幂等的：重复运行只替换带标记的短桩块与同名 `GAP` 条目，不产生重复配置。常用参数：

| 参数 | 说明 |
|---|---|
| `--agent <id\|all>` | `claude-code` / `codex` / `workbuddy` / `antigravity` / `generic` / `all`（可逗号分隔），缺省 `all` |
| `--scope project\|user` | 配置作用域，缺省按客户端各自的默认作用域 |
| `--dry-run` | 只打印计划，不写文件 |
| `--remove` | 移除已写入的 `GAP` 条目与短桩块 |
| `--no-claude-md` | 不碰仓库根 `CLAUDE.md`（只想改 MCP 配置时用） |
| `--project <根>` | 显式指定 Unity 工程根 |

按 Q1 约定：`init` **只写仓库根 `CLAUDE.md` 的带标记短桩块**（`<!-- game-agent:begin -->` … `<!-- game-agent:end -->`），**不创建也不修改 `AGENTS.md`**。其他客户端的 Agent 规则文件只打印可粘贴片段，由使用者自行处理。

### 2.2 自检

```bash
node dist/game-mcp.js doctor
```

`doctor` 逐项检查：工程根、打包产物、`session.json` 与 Play 状态、pid 存活、`hello` 握手与 `gapVersion` 主版本兼容、实测 `screenshot`（当前回 `UNSUPPORTED` 会如实标 `!`）、策略文件、根 `CLAUDE.md` 标记块、各客户端配置是否指向本工程。有阻断项（`✗`）时退出码为 1。

### 2.3 首次对话验证

在已接入的 Agent 里发一句：

> 先调 `game_help`，再观察当前 UI Snapshot，告诉我栈顶窗口和前 3 个可点控件。

预期：`game_help` 返回 12 条守则 + 能力目录；`game_observe` 返回带 `seq` 的快照；结论带 `nodeId` / `flow` / `seq`。

---

## 3. 各客户端接入

`init` 会按客户端官方路径写配置，条目统一为 `command: "node"`、`args: ["<工程根>/Tools/game-mcp/dist/game-mcp.js", "--project", "<工程根>"]`。

| 客户端 | `--agent` | 配置文件（project / user 默认） | 写后还需人工做一步 |
|---|---|---|---|
| Claude Code | `claude-code` | `<工程根>/.mcp.json` / `~/.claude.json` | 项目级服务器首次使用需批准；复位可用 `claude mcp reset-project-choices` |
| Codex | `codex` | `<工程根>/.codex/config.toml` / `~/.codex/config.toml` | 项目级 `.codex/config.toml` 仅在「受信任的项目」生效 |
| WorkBuddy | `workbuddy` | `~/.workbuddy/mcp.json`（**不是** `.mcp.json`） | 在连接器管理页右上角「自定义连接器」对 `GAP` 点「信任」 |
| Antigravity | `antigravity` | `<工程根>/.agents/mcp_config.json` / `~/.gemini/config/mcp_config.json` | Restricted Mode 下需先信任工作区；新条目可能几分钟后才出现 |
| 其他客户端 | `generic` | 不写文件，只打印 JSON 片段 | 把片段粘进客户端自己的 MCP 配置 |

### 手动配置示例

Claude Code（`<工程根>/.mcp.json`）：

```json
{
  "mcpServers": {
    "GAP": {
      "type": "stdio",
      "command": "node",
      "args": [
        "/Users/bianxueming/Unity/lianlian-game/Tools/game-mcp/dist/game-mcp.js",
        "--project",
        "/Users/bianxueming/Unity/lianlian-game"
      ]
    }
  }
}
```

Codex（`<工程根>/.codex/config.toml`，`startup_timeout_sec` / `tool_timeout_sec` 已放宽以免误杀 `wait` / `invoke`）：

```toml
[mcp_servers.GAP]
command = "node"
args = ["/Users/bianxueming/Unity/lianlian-game/Tools/game-mcp/dist/game-mcp.js", "--project", "/Users/bianxueming/Unity/lianlian-game"]
startup_timeout_sec = 20
tool_timeout_sec = 180
```

WorkBuddy（`~/.workbuddy/mcp.json`）：与 Claude Code 的 JSON 相同，但不带 `"type": "stdio"`，且**必须在连接器管理页点「信任」**才会生效。

---

## 4. CLI 与环境变量

```bash
# stdio MCP 服务（客户端拉起的就是它；stdout 只走 MCP 协议，日志只走 stderr）
node dist/game-mcp.js [--project <Unity 工程根>] [--policy <策略文件>] [--session <pid>]

# 配置接入与自检
node dist/game-mcp.js init  [--agent <id|all>] [--scope project|user] [--dry-run] [--remove] [--no-claude-md]
node dist/game-mcp.js doctor [--project <根>] [--policy <策略文件>] [--session <pid>]
node dist/game-mcp.js --version | --help
```

| 环境变量 | 作用 |
|---|---|
| `GAME_AGENT_PROJECT` | 工程根，等价 `--project` |
| `GAME_AGENT_SESSION` | 指定桥 pid（多存活候选时用于消歧） |
| `GAME_AGENT_POLICY` | 网关策略文件，等价 `--policy` |
| `GAME_MCP_DEBUG=1` | 往 stderr 打诊断日志（**绝不往 stdout 打**） |

工程根解析顺序：`--project` → `GAME_AGENT_PROJECT` → cwd 自身或向上找 `ProjectSettings/ProjectVersion.txt` → 网关目录向上找 → cwd。所以即使客户端把 cwd 设到别处，网关也能定位本工程。

---

## 5. MCP 工具面与调用约定

工具面恒定 **14 个**，只读工具带 `readOnlyHint: true`：

| 工具 | 用途 | 关键参数 |
|---|---|---|
| `game_help` | **操作前先调**：12 条守则 + 能力目录摘要 | `topic=rules\|quickstart` |
| `game_manifest` | 列本游戏暴露的能力 | `section=all\|queries\|actions\|playbooks\|states\|events\|aliases`、`detail` |
| `game_describe` | 看单项参数 schema、风险等级与示例 | `kind`、`id` |
| `game_observe` | 取界面快照（flow / 窗口栈 / 控件 / hints / gameplay） | `view=screen\|window\|node\|tree\|diff`、`window`、`node`、`filter`、`sinceSeq`、`detail` |
| `game_query` | 读玩法数据（`core.session` 等内建 + Pack query） | `id`、`params`、`cursor`、`limit` |
| `game_events` | 拉事件流（`window.opened` / `toast` / `gameplay.*`） | `since`、`type`、`limit` |
| `game_screenshot` | 截图（当前 M9 前桥回 `UNSUPPORTED`） | `node`、`annotate`、`maxWidth` |
| `game_wait` | 等落定 | `until=stable\|node\|event\|ms`、`timeoutMs`、`node`、`state`、`type`、`where`、`ms` |
| `game_click` | 点击控件 | `node`、`point`、`wait=stable`、`expectSeq`、`requestId`、`dryRun`、`confirm` |
| `game_input` | 输入文本 | `node`、`text`、`submit`、`clear` + 动作公共参数 |
| `game_set` | 开关 / 滑条 / 选项赋值 | `node`、`kind=toggle\|slider\|select`（**必填**）、`value`、`index` + 动作公共参数 |
| `game_drag` | 拖拽 / 滑动手势 | `from`、`to`、`durationMs` + 动作公共参数 |
| `game_invoke` | 执行 manifest 声明的自定义动作（macro / handler） | `id`、`params` + 动作公共参数 |
| `game_intro` | **开始介绍游戏玩法**与 Widget Map（只读；Pack 未提供时框架降级生成） | `detail` |

动作公共参数：`expectSeq`（observe 的 `seq`，防过期）、`requestId`（幂等键，桥侧 TTL 30s / 256 条）、`dryRun`（只校验与计划，零注入）、`confirm`（网关侧风险确认）。

**Widget Map（控件地图）**：`game_intro` 的 `widgets` 字段以控件为中心描述整个游戏的控件、所属界面、用途与跳转（`{ id, window?, title, kind?, target?, when? }`），让 Agent 不必逐屏探索就能掌握全局拓扑。Pack 可用 `Registry.RegisterWidgetMap(fn)`（或 `IntroProvider` 返回的 `widgets` 字段）提供；未注册时框架从 `@alias` 别名表自动派生（`widgetsSource="framework"`），不写死任何游戏内容。

### 输出与错误约定

- **双通道**：`content[0].text` 是自足可读文本；`structuredContent` 是原始 JSON 对象。截图成功时 `content[0]` 为图片、`content[1]` 为说明。
- **错误**：`isError: true`，文本首行 `✗ <code> <message>`，次行 `hint`。
- **守则单一真源**：`Tools/game-mcp/src/rules.ts` 同时供 server instructions、`game_help`、根 `CLAUDE.md` 短桩使用。server instructions 开头自成一段（部分客户端只读前 512 字符）。

### 核心循环

```
首次连接先完成认知（固定顺序，未走完不动界面）：
game_help → game_intro(detail=true)（玩法 + Widget Map）
          → game_manifest(section=all)（可用功能）
          → game_observe(view=screen)（当前界面、seq 与 nodeId/@alias）

之后每一步：
game_observe / game_query（看界面与局面）
  → game_click / game_input / game_set / game_drag / game_invoke（带 expectSeq）
  → 读回执（ok / code / hint / effects）
  → game_wait 等落定 / game_events 看异步结果
```

---

## 6. 对接开发

### 6.1 用 MCP SDK 驱动网关

任何支持 MCP stdio 的客户端都能直接接入；用官方 SDK 做自动化对接的最小示例：

```js
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';

const transport = new StdioClientTransport({
  command: 'node',
  args: ['<工程根>/Tools/game-mcp/dist/game-mcp.js', '--project', '<工程根>'],
});
const client = new Client({ name: 'my-agent', version: '1.0.0' });
await client.connect(transport);

const help = await client.callTool({ name: 'game_help', arguments: {} });
const obs = await client.callTool({ name: 'game_observe', arguments: { view: 'screen' } });
const seq = obs.structuredContent.seq;
// 动作带 expectSeq，过期会回 NODE_STALE 并附最新快照
await client.callTool({
  name: 'game_click',
  arguments: { node: '@some-alias', expectSeq: seq },
});
await client.close(); // 关 stdin 会让网关主动断桥，不占单连接名额
```

现成的端到端样例见 `Tools/game-mcp/scripts/gateway-smoke.mjs`；协议回归见 `Tools/game-mcp/test/gateway-regress.mjs`。

### 6.2 对接桥协议时需知道的语义

这些语义在网关与桥之间已经对齐，自研客户端或直接接桥时必须遵守：

- **hello 首帧**：`{ token, gapVersion: "1.0.0", client }`；token 来自 `session.json`。token 失效映射为 `BRIDGE_UNREACHABLE`（session 过期）。
- **单连接**：第二个连接收到 `id: null` 的 `BRIDGE_BUSY` 错误帧后被关闭。握手期需能识别该帧。
- **不自动重试已写进 socket 的请求**：动作重放等于二次注入；仅连接未建立时才允许重来。
- **心跳**：网关 5s 发 ping，桥空闲超时 10s；连续 12s 无入站数据判死。
- **expectSeq**：`expectSeq > 当前 seq` → `INVALID_ARGS`；否则该 seq 处记录的 digest 必须与当前 digest 相等，否则 `NODE_STALE` 附最新快照。
- **observe 侧差异**：`filter`（kind / tag / text）由网关实现并标 `_gatewayFilter`；`sinceSeq` 语义是「不返回更旧快照」（桥 100ms 节流缓存导致落后时等 150ms 重试一次，仍落后回 `NODE_STALE`）；`view=diff` 的基线是「上一次 observe」而非 `sinceSeq`。
- **主线程预算**：桥几何富化单请求预算 16ms，超预算返回 `partial: true` + `truncated`，剩余控件 `rect: null`，且不进节流缓存；`digest` 不受影响。
- **渲染截断**：`game_observe` 文本按 token 预算分级丢弃（L0 全量 → L1 缩短 label → L2 丢非交互控件 → L3 gameplay 只留标量 → 硬截断），完整数据始终在 `structuredContent`。

### 6.3 错误码

`INVALID_ARGS` · `UNSUPPORTED` · `BRIDGE_UNREACHABLE` · `BRIDGE_BUSY` · `GAME_PAUSED` · `GAME_ERROR` · `TIMEOUT` · `POLICY_DENIED` · `NODE_NOT_FOUND` · `NODE_DISABLED` · `NODE_NOT_VISIBLE` · `NODE_OCCLUDED` · `NODE_STALE` · `PRECONDITION_FAILED`

---

## 7. 策略、风险确认与审计

### 7.1 策略文件

网关读 `<工程根>/Tools/game-mcp/policy.json`（或 `--policy` / `GAME_AGENT_POLICY`），桥读 `<工程根>/ProjectSettings/game-agent-policy.json`。两侧 **deny 规则取并集**（任一拒绝即拒绝），**allowGm 取与**（网关不能替用户打开 gm）。

```json
{
  "denyActions": [],
  "denyRisk": [],
  "denyNodes": [],
  "allowGm": false,
  "requireConfirmRisk": ["irreversible", "external"],
  "maxStepsPerMinute": 120,
  "maxRequestsPerSecond": 30,
  "audit": true
}
```

- 匹配规则：精确相等，或以 `*` 结尾的前缀匹配。
- 限流：令牌桶（容量=突发上限，连续补充），请求速率与动作速率各一个桶。
- `external` / `debug` 风险在两侧均有硬闸；`gm.*` 默认拒绝，只能由用户在菜单 `Tools/Game Agent` 打开且策略两侧均允许。
- 规则文件缺失时按上述缺省处理，`doctor` 会如实提示 `!`。

### 7.2 confirm 是网关侧语义

命中 `requireConfirmRisk` 的动作返回 `POLICY_DENIED` + hint「取得用户同意后带 `confirm: true` 重试」。Agent 必须先向用户说明并取得明确同意，再带 `confirm: true` 重试；**`confirm` 不下发桥协议**，不能靠修改桥请求绕过。

### 7.3 审计

动作与被拒操作写入 `Logs/game-agent/<YYYY-MM-DD>.jsonl`（只读不写）。字段含 `ts / session / tool / actionId / target / params / risk / ok / code / seqBefore / seqAfter / elapsedMs / gm / bypassUi / dryRun / confirmed`。`game_input` 的 `text` 只记长度，键名含 `password` / `token` / `secret` / `auth` 的一律 `<redacted>`。

---

## 8. 常见问题排查

| 现象 | 原因 | 处理 |
|---|---|---|
| `BRIDGE_UNREACHABLE` | 未进 Play 模式、桥已停、`session.json` 过期或端口不通 | 告知用户进入 Play；可跑 `doctor` 看详情。**这是 Editor 状态问题，不要重试硬闯** |
| `BRIDGE_BUSY` | 另一个 Agent / 网关实例已占住单连接 | 关闭另一个会话；多 Unity 实例时用 `GAME_AGENT_SESSION=<pid>` 指定 |
| `GAME_PAUSED` | Editor 暂停中 | 只读仍可用；动作需用户恢复 Play |
| `NODE_STALE` | 快照已过期（digest 不匹配）或 `sinceSeq` 落后 | 重新 `game_observe`，用新 `seq` 重新决策，不合并过期信息 |
| `NODE_OCCLUDED` | 目标控件被弹窗 / 其他窗口遮挡 | 先 `game_observe` 看窗口栈与 `hints`，按用户意图处理遮挡 |
| `POLICY_DENIED` | 命中策略或风险确认闸 | 看 `hint`；高风险需用户同意后带 `confirm: true`；不要自行改策略绕过 |
| `UNSUPPORTED`（screenshot） | 桥尚未实装截图（M9 T9.1） | 如实报告，纯文本路径靠 `game_observe` 已足够，不要伪造 |
| 客户端看不到 `GAP` | 未构建 `dist/`、未点批准/信任、配置指向旧路径 | 点 `Tools/Game Agent/安装 MCP（WorkBuddy）` 一键补齐前置与配置，再用 `查看端口与会话` 诊断；WorkBuddy 仍需在连接器管理页点「信任」；命令行等价：`npm run build` + `init --dry-run` + `doctor` |

---

## 9. 验收与测试

```bash
cd <工程根>/Tools/game-mcp
npm run typecheck     # TypeScript 严格检查
npm run build         # esbuild 打包 dist/game-mcp.js
npm test              # mock 桥协议回归（88 项）
npm run gate          # 四条结构门禁（运行时零引用 / 无桥宏 / 无 session.json 残留）
```

Unity 侧端到端验收（batchmode，harness 会自行写 verdict 并退出，不要加 `-quit`）：

```bash
UNITY="<Unity.app/Contents/MacOS/Unity>"
"$UNITY" -batchmode -nographics -projectPath <工程根> \
  -executeMethod M7GatewayHarness.RunBatch \
  -logFile <工程根>/Logs/game-agent/m7-gateway-unity.log
node <工程根>/Tools/game-mcp/scripts/gateway-smoke.mjs   # 打真实桥，38 项

"$UNITY" -batchmode -nographics -projectPath <工程根> \
  -executeMethod M8EditModeHarness.RunBatch \
  -logFile <工程根>/Logs/game-agent/m8-editmode-unity.log
"$UNITY" -batchmode -nographics -projectPath <工程根> \
  -executeMethod M8LifecycleHarness.RunBatch \
  -logFile <工程根>/Logs/game-agent/m8-lifecycle-unity.log
```

---

## 10. 文档索引与当前状态

| 文档 | 内容 |
|---|---|
| `Tools/game-mcp/protocol/gap-v1.json` | 冻结的 GAP v1 契约（只增不改） |
| `Docs/game-agent-mcp-design.md` | 产品设计、12 条守则与验收场景 |
| `Docs/game-agent-mcp-technical-design.md` | 技术设计、协议细节与落地补充 |
| `Docs/game-agent-mcp-implementation-plan.md` | M0–M9 里程碑计划与落地结果 |
| `Docs/CLAUDE.md` | 桥侧源码头部注释规范 |

**当前进度**：M0–M8 已全部完成并推送到 `origin/feature/mcp`；真实客户端（Claude Code / Codex）接入与「第二个 Agent 行为一致」、`screenshot` 实装等增强属 M9（P1/P2）。`dist/` 不入库，使用前需按第 1 节构建。
