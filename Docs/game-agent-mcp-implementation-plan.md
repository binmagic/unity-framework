# 游戏智能体协议（GAP v1）与 game-mcp 实施计划

> 对应设计：[game-agent-mcp-design.md](./game-agent-mcp-design.md)
> 对应技术实现：[game-agent-mcp-technical-design.md](./game-agent-mcp-technical-design.md)
> 状态：**只排计划，不写代码**。范围与词汇以设计草案为准，落点与代码约束以技术实现为准，本文只负责「先做什么、谁依赖谁、怎么算做完」。
> **Q1–Q6 已全部拍板（见 §14）**，计划按定稿执行；后续如需推翻，走「只增不改 + 回填两份文档」。
> **进度：M0 探针已完成（§2），`gap-v1` 契约已冻结于 `Tools/game-mcp/protocol/gap-v1.json`；M1 桥骨架已完成（§3，含端到端验收）；M2 观察已完成（§4，含端到端验收）；M3 动作（click 先行）已完成（§5，含端到端验收）；M4 事件与等待已完成（§6，含端到端验收）；M5 其余动词 + 测试夹具已完成（§7，含端到端验收，29 项全绿）；M6 Pack 与自定义能力已完成（§8，含端到端验收，38 项全绿，M2/M3/M4/M5 回归均 pass）；M7 网关 game-mcp 已完成（§9，含真实桥端到端验收 38 项全绿 + mock 桥协议回归 87 项全绿，已拆 3 commit 提交于 `fc08ac9`，未推送）；M8 安全与工程化已完成（§10，含双域重载生命周期专项全绿、结构门禁 4/4、EditMode 桥侧用例 100% 通过，未提交）；下一步 M9 增强（P1/P2）。**
> **运行环境：仅 Unity Editor（Play 模式）**。桥代码全部落 `Assets/Editor/`，运行时程序集零改动。

## 0. 计划基线：已核实的环境事实

本节是排期依据，开工前不必重查；与两份文档冲突时以本文的实测为准，并回填技术实现文档。

### 0.1 传输与进程

| 事实 | 依据 | 对计划的影响 |
|---|---|---|
| Editor 编译引用 `unity-4.8-api/System.dll`，其中含 `AcceptWebSocketAsync` / `HttpListenerWebSocketContext` | `Library/Bee/artifacts/*/Assembly-CSharp-Editor.rsp` | **编译期可用、运行期不可用**（M0 实测 `AcceptWebSocketAsync` 抛 `NotImplementedException`）→ 传输定为 `TcpListener` + 最小 RFC6455，见 §2 |
| 另有 `Facades/System.Net.WebSockets.dll`、`System.Net.Sockets.dll` | 同上 | TcpListener + RFC6455（原备选）**已成为正选**，M1 直接按此实现 |
| Unity 2022.3.62f3c1 LTS；`apiCompatibilityLevel: 6`、`allowUnsafeCode: 1` | `ProjectSettings/ProjectVersion.txt`、`ProjectSettings.asset` | 桌面 Mono，无 IL2CPP 约束 |
| `Assets/Editor/` 下**无 asmdef** | 全工程 asmdef 清单 | 桥进 `Assembly-CSharp-Editor`，天然不进 Player 包（技术实现 §0.17 成立） |
| 已有编辑器泵先例 | `Assets/Editor/UIRecognize/Provider/EditorHttpPump.cs:33-42` | 生命周期钩子写法可直接照抄 |

### 0.2 C# ↔ Lua 调用面（桥只用这些）

| 能力 | 位置 | 备注 |
|---|---|---|
| `XLuaManager.Env`（`LuaEnv`） | `Assets/Main/Scripts/XLua/XLuaManager.cs:104` | 桥经 `GameEntry.Lua.Env` 取；`GameEntry.Lua` 在 `Framework/GameEntry.cs:48` |
| `LuaEnv.Global`（`LuaTable`） | `Assets/Main/Scripts/3rdParty/XLua/Src/LuaEnv.cs:218` | 取全局表 `GameAgent` |
| `LuaTable.Get<T>(object key)` / `GetInPath<T>(string path)` | `LuaTable.cs:318` / `:135` | 取函数用 `GetInPath<LuaFunction>("GameAgent.Observe")` |
| `LuaFunction.Call<T>(params object[])` | `XLuaManager.cs:2125`（工程自带 partial 扩展，`#if true`） | **M0 S2 已实测**：单返回值、无返回值给 `default`、多返回值只取第一个、Lua `error()` 抛 `XLua.LuaException`（带 traceback）、`Call<string>` 遇 Lua number 会转成字符串 → Lua 侧每个入口恰好返回一个 JSON 字符串 |
| XLua 运行时类型在 `Assembly-CSharp`（`3rdParty/XLua/Src` 下无 asmdef） | 目录核查 | Editor 程序集可引用，方向单向成立 |
| `rapidjson` 为 XLua 内建模块 | `XLuaManager.cs:149` | Lua 侧 JSON 编码现成 |

### 0.3 Lua 侧加载与目录

- Editor 下 `IsSimulation = true`（`XLuaManager.cs:473`），`CustomLoader`（`:443`）从 `Application.dataPath + LuaRootPathEditor`（`/Main/LuaScripts/`、`/Main/DataTable/Lua/`）读**原始 `.lua`**，并把模块名里的 `.` 换成 `/`。
  → `require "Util.GameAgent.GameAgentMain"` **无需任何登记**即可命中，懒加载方案成立（技术实现 §0.12 成立）。
- Lua 顶层目录固定 9 个（`Assets/.claude/rules.md:429-434`），新增只能落 `UI/` 或 `Slg/UI/`；工具类落 `Util/`。→ provider 落 `Assets/Main/LuaScripts/Util/GameAgent/`，**不改 `Global/Global.lua`**。
- 事件总线：`EventManager` 是 Lua 单例，`EventManager:GetInstance():AddListener / RemoveListener / Broadcast`（`Framework/UI/Message/EventManager.lua:25-34`）；`EventId.OpenUI = 767`（`EventId.lua:763`）、`CloseUI = 821`（`:816`）、`BeforeCloseUI = 2127`（`:1720`）。

### 0.4 UI 框架可用的读取入口

| 入口 | 位置 |
|---|---|
| `UIManager:GetWindow(ui_name)` | `Framework/UI/UIManager.lua:122-124` |
| `UIManager:EnumWindows(fn)` | `UIManager.lua:639` |
| `UIManager:GetUICamera()` | `UIManager.lua:1134` |
| `UIManager:DumpUIHierarchy()`（仅深度 2，桥自己实现更深版本） | `UIManager.lua:1195` |
| 层对象 `window.Layer:GetName()`；`self.layers` 以 `layerConf.Name` 为键 | `UIManager.lua:66-95`、`:647-651` |
| 组件表 `view.components[instanceId][class]`，容器提供 `Walk / GetComponent / GetComponents / GetComponentsCount` | `Framework/UI/Base/UIBaseContainer.lua:32/121/138/145/230/264/281` |
| 窗口根被改名 `trans:SetName(_ToID(window.Name))` | `UIManager.lua:540` |

### 0.5 组件类清单（kind 映射的依据）

`Framework/UI/Component/` 实际存在：`UIButton`、`UIInput`、`UITMPInput`、`UIToggle`、`UISlider`、`UIDropdown`、`UITMPDropdown`、`UIScrollRect`、`UIScrollView`、`UIScrollViewEx`、`UIScrollViewExclusive`、`UIScrollPage`、`UILoopListView2`、`UIUnlimitedScrollView`、`GridInfinityScrollView`、`HorizontalInfinityScrollView`、`UIEventTrigger`、`UIText`、`UINewText`、`UITextMeshProUGUI`、`UITextMeshProUGUIEx`、`UINewTMPText`、`UITweenNumberText`；`ComponentExt/`：`UIButton_LongPress`、`UIEmpty4Raycast`、`GetHDRIntensity`。

> **已回填（M2 T2.6）**：技术实现 §4.2 的「组件类 → kind」表已按上述清单补全（43 个类全部有归属），真源为 `Provider/KindMap.lua`。

### 0.6 测试与环境

- `com.unity.test-framework: 1.1.33`、`com.unity.ugui: 1.0.0`、`com.unity.textmeshpro: 3.0.9`（`Packages/manifest.json`）。
- **零 asmdef 测试方案已被验证**：`Assets/Editor/UIRecognize/Tests/SmokeTest.cs` 证明 `Assembly-CSharp-Editor` 能被 Test Runner 收集并执行 NUnit。→ 桥测试直接放 `Assets/Editor/GameAgent/Tests/`，不必建 asmdef。
- 现有夹具：`UI/Demo/{DemoLoading,DemoMain,DemoQuick,DemoSecond}` + `UI/UICommonMessageBar`（prefab 在 `Assets/Main/Prefabs/UI/Demo/`），窗口名与路由登记在 `UI/Config/UIWindowNames.lua:15-21`、`UI/Config/UIConfig.lua`。
- **夹具缺口**：四个 Demo 视图只用了 `UIImage / UITextMeshProUGUIEx / UIButton`（`DemoMainView.lua:16-19`、`DemoQuickView.lua:16-20`、`DemoSecondView.lua:16-19`）——**没有** input / toggle / slider / dropdown / scroll / 长列表 / 同名兄弟节点。M5 的动词验收必须先补夹具（见 T5.0）。
- 菜单惯例为 `Tools/...`（`Tools/UI/识图生成 UI`、`Tools/Create New Scene In Root`）→ 桥菜单用 `Tools/Game Agent/...`；开关走 `EditorPrefs`（先例 `UIRecognize.HttpLog`）。
- 网关环境：本机 Node **v22.23.4** / npm 10.9.9（要求 ≥ 18）。仓库**无 `Tools/` 目录**；`.gitignore` 已忽略 `/Temp/`、`/Logs/`（`session.json` 与审计日志不入库），未忽略 `Tools/`——建网关时需补 `Tools/game-mcp/node_modules`、`dist`。
- **`Temp/` 会被 Unity 清空**（启动与退出都会）：会话文件按设计放 `Temp/game-agent/session.json`（本就短命），但**审计日志与任何要留存的文件必须放 `Logs/game-agent/`**（M0 探针报告曾因放 Temp 被删）。
- **batchmode 可进 Play 模式**（M0 已验证）：`-batchmode -executeMethod GameAgentSpikeRunner.RunBatch`（**不加 `-quit`**）+ `EditorApplication.EnterPlaymode()` + `EditorApplication.update` 状态机可跑通「编辑态探针 → 进 Play → 等 Lua/窗口 → 跑探针 → 退 Play → 写报告 → `EditorApplication.Exit`」；状态必须放 `SessionState`（跨域重载存活）。
- **子进程占住 stdout**：`Unity.ILPP.Runner` 继承 stdout，用 `Unity … | tail` 会让命令看似挂住（M0 踩过）→ 重定向到文件，或跑完 `pkill -f Unity.ILPP.Runner`。
- **全局 `Task` 类型遮蔽**：工程有 `public class Task`（`Scripts/Common/Other/TaskManager.cs:11`），`Task.Run` 会报 CS0117 → 一律写 `System.Threading.Tasks.Task`。
- **仓库根没有 `CLAUDE.md` / `AGENTS.md`**（只有 `Assets/CLAUDE.md`、`Docs/CLAUDE.md`、`.claude/settings.local.json`）。**已定（Q1）**：新建**根 `CLAUDE.md`** 作为唯一短桩落点，由 `game-mcp init` 幂等写入带标记块；**不建、不写 `AGENTS.md`**（使用者在外部自行解决），网关对其他客户端只写 MCP 配置 + 输出可复制片段。
- **网关放本仓库 `Tools/game-mcp/`（已定，Q3）**：与协议同仓同步，暂不拆独立仓库；`.gitignore` 需补 `Tools/game-mcp/node_modules`、`dist`。
- **Lua provider 落 `Assets/Main/LuaScripts/Util/GameAgent/`（已定，Q6）**，不改 `Global/Global.lua`、不新建 Lua 顶层目录。

## 1. 总体节奏

```
M0 探针 ──► 冻结协议 ──┬─► M1 桥骨架 ─► M3 动作 ─► M5 其余动词 ─► M8 安全与工程化
（0.5–1d）  （契约）   │                      ▲
                       ├─► M2 观察 ─► M4 事件与等待 ─► M6 Pack 与自定义能力
                       │
                       └─► M7 网关（Node）── 用 mock 桥并行，协议冻结后即可开工
```

三条泳道并行，**关键路径是 M0 → M1 → M2 → M3 → M4 → M5 → M6**；网关（M7）靠「协议先冻结 + mock 桥」与 M2–M6 并行，不阻塞主链。

阶段与设计草案分期的对应关系：

| 计划阶段 | 覆盖技术实现 T 编号 | 对应设计分期 |
|---|---|---|
| M0 | —（前置） | — |
| M1 | T1 | P0 |
| M2 | T2 | P0 |
| M3 | T3 | P0 |
| M4 | T4 | P0 |
| M5 | T5 | P0 |
| M6 | T6 | P0（骨架）/ P1（完整 Pack） |
| M7 | T8 | P0（stdio + 单 Agent）/ P1（多 Agent） |
| M8 | T7 + T10 | P1 |
| M9 | T9 + P2 项 | P1（截图）/ P2（录制回放、第二游戏） |

## 2. M0 探针（已完成，2026-12-25）

目的：在写任何正式代码前，把「可能推翻架构」的四个假设各验一次，每条都有明确的失败回退。**四条全部跑完，结论如下**。

| # | 探针 | 结果 | 结论 / 处置 |
|---|---|---|---|
| S1 | HttpListener + WS 服务端在 Editor Mono 下可用 | **不通过** | 拆三段定性：原始 TCP 回环 ✅（S1a）、HttpListener 普通 HTTP ✅（S1b）、WS 升级 ❌（S1c/S1d：`AcceptWebSocketAsync` 抛 `NotImplementedException`，`IsWebSocketRequest` 对合法 `Upgrade: websocket` 也返回 false）→ **按回退方案定为 `TcpListener` + 最小 RFC6455** |
| S2 | Editor 程序集调 XLua 的实际行为 | **通过** | 单返回值；无返回值给 `default`；多返回值只取第一个；Lua `error()` 抛 `XLua.LuaException`（带 traceback）；`Call<string>` 遇 Lua number 会转成字符串（`42` → `"42"`）→ Lua 侧每个入口恰好返回一个 JSON 字符串 |
| S3 | Lua 懒加载命中 | **通过** | `require "Util.GameAgent.*"` 免登记命中，重复 require 复用 `package.loaded`；模块不存在时抛 Lua 错误（`no such file … in CustomLoaders!`）→ 桥首次请求时懒加载即可 |
| S4 | 组件 `transform` 回溯路径 | **通过** | `DemoMain` 的 4 个组件全部是窗口根后代；回溯路径与 `AddComponent` 入参一致（`Bg` / `Content/Title` / `Content/QuickBtn` / `Content/NextBtn`）；`GetInstanceID()` 比较可用；字符串 `Find` 可反查同一节点（`notDescendant=0`、`findMismatch=0`）→ nodeId 路径段按回溯生成 |

**顺带核实的两点（已回填技术实现）**：

- 窗口根节点名**仍是窗口名**——`_ToID(window.Name)` 得到 id，但 `SetName(int)` 又用 `LuaStringLookupTable.Get(id)` 换回原字符串（`UnityExtension.cs:830`）。技术实现 §0.1 原判断已更正。
- 「可观察」判定必须同时满足 `window.State == WindowState.Open(2)` 且 `view.transform ~= nil and view.gameObject ~= nil`；只看 `window.View ~= nil` 会在窗口未 Open 时取到空节点。

**未做（留给 M1）**：`EditorApplication.update` 在**默认域重载**与**关闭域重载**两种 Enter Play Mode Options 配置下的触发时序（技术实现 R8）——本次 batchmode 跑的是默认配置。

**M0 出口（已产出）**：

- **冻结契约**：`Tools/game-mcp/protocol/gap-v1.json`——method 表（11 个）、错误码（14 个）、`Control / Snapshot / Window / Hint / Truncated / Event / Receipt / StepReceipt / WaitResult / SessionFile` 字段、传输与信封约束、Lua provider 契约、13 工具映射；`status: frozen`，后续只增不改。
- **探针代码保留可重跑**：`Assets/Editor/GameAgent/Spikes/`（`GameAgentSpikeRunner.cs` + `SpikeReport.cs`）+ `Assets/Main/LuaScripts/Util/GameAgent/GameAgentSpike.lua`（临时模块，M2 的 `GameAgentMain` 落地后删除）；报告写 `Logs/game-agent/spike-report.json`；重跑方式见技术实现 §0.19。
- **结论已回填**：技术实现 §0.1（窗口根名）、§0.13 与 §7.1（传输定为 TcpListener + RFC6455）、§0.19（实测踩坑清单）、§12 的 R1 / R2。

## 3. M1 桥骨架（已完成，2026-12-25）

目标：能握手、能发现、生命周期干净。**不做任何 UI 能力**。

| # | 任务 | 产出 | 依赖 | 验收 |
|---|---|---|---|---|
| T1.1 | 菜单与开关 | `Assets/Editor/GameAgent/GameAgentMenu.cs`：`Tools/Game Agent/启用`（`EditorPrefs`，默认关）、`查看端口与会话`、`允许 gm.*`、`导出 manifest 快照`（另加 `重启桥`、`详细日志`） | — | ✅ 菜单可开关；默认关闭时不监听端口 |
| T1.2 | 主线程泵 | `GameAgentPump.cs`：`EditorApplication.update` 泵 + `playModeStateChanged` / `AssemblyReloadEvents.beforeAssemblyReload` / `afterAssemblyReload` / `EditorApplication.quitting`；`ConcurrentQueue<Request>` FIFO；`deadlineMs` 过期即回 `TIMEOUT` 不执行；`requestId` 幂等缓存（TTL 30s / 256 条）；单帧预算 8ms | S1、S2 | ✅ 暂停时只读方法仍可执行、动作方法回 `GAME_PAUSED`（单测覆盖） |
| T1.3 | 传输（**TcpListener + 最小 RFC6455**，M0 已定） | `GameAgentServer.cs` + `WebSocketCodec.cs`：握手（`Sec-WebSocket-Key` + GUID → SHA1 → base64）、帧编解码、**客户端掩码解码**、分片重组、ping/pong/close、UTF-8 与 Origin 校验；单连接（第二个连接回 `BRIDGE_BUSY`）、文本帧、单帧 ≤ 1MB、单消息 ≤ 8MB、`NoDelay`、token 鉴权、10s 无消息断开 | S1（已结论） | ✅ 握手 + 文本帧双向通；超限回 close 1009；断线后端口释放；帧编解码有纯函数单测 |
| T1.4 | 会话文件 | `GameAgentSession.cs`：端口 43110 起 +20 退避；写 `<工程>/Temp/game-agent/session.json`（600 权限，字段含 `pid/port/token/gameId/projectPath/mode/startedAt/gapVersion/allowGm`）；四种清理时机（退出播放态 / `beforeAssemblyReload` / `quitting` / 下次启动判陈旧） | T1.2 | ✅ 关开关 / 退出播放态后文件消失、端口关闭；⚠️ 两种域重载配置**只测了默认配置** |
| T1.5 | 协议层 | `GameAgentProtocol.cs`：JSON-RPC 精简版编解码（**改用桥自带 `GameAgentJson.cs`，不用 LitJson**，原因见技术实现 §0.8）、method 分发、GAP 错误码 → JSON-RPC 三类码映射（`-32602` / `-32000` / `-32001`）、`error.data` 带 `code / hint / snapshot` | M0 冻结协议 | ✅ `hello` / `ping` 往返正常；`gapVersion` 不匹配有明确错误（主版本不同即拒） |
| T1.6 | Lua 桥接封装 | `GameAgentLua.cs`：`GameEntry.Lua.Env` 取表、函数缓存、`Call<string>` 统一包装（异常 → `GAME_ERROR`，traceback 截断 ≤ 1KB） | S2、S3 | ✅ Lua 未就绪时回 `BRIDGE_UNREACHABLE`，不抛未捕获异常 |

**M1 验收（整体）——已通过**：

| 验收项 | 方式 | 结果 |
|---|---|---|
| 单测（帧编解码 / JSON / 协议层 / 契约一致性） | `Assets/Editor/GameAgent/Tests/WebSocketCodecTests.cs`，batchmode `-runTests -testPlatform EditMode` | **77 / 77 通过** |
| `hello` + `ping` 往返 | `Tools/game-mcp/scripts/bridge-smoke.mjs`（Node ≥ 22 全局 WebSocket，零依赖）连真实桥 | ✅ |
| 未知 method → `INVALID_ARGS`（`-32602`）、未实现 method → `UNSUPPORTED`（`-32000`） | 同上 | ✅ |
| 单连接门禁：第二个连接回 `BRIDGE_BUSY`（`-32001`） | 同上 | ✅ |
| 断开后重连、首帧非 `hello` 被拒并断开 | 同上 | ✅ |
| 关闭桥开关 → 端口释放 + `session.json` 清理 | `Assets/Editor/GameAgent/Spikes/M1BridgeHarness.cs`（batchmode 起桥 + 自动开关 + 退出播放态） | ✅ |
| 重新打开开关 → 桥再次就绪 | 同上 | ✅ |
| 退出播放态 → 桥停 + `session.json` 清理 | 同上 | ✅ |
| 域重载（进 Play）后钩子自动重挂 | 同上（`[InitializeOnLoadMethod]` 按 `SessionState` 恢复） | ✅ |
| 退出 Editor（`quitting`） | 代码路径与前三者同源，**未单独跑**（batchmode 下由 `EditorApplication.Exit` 收尾） | ⚠️ 未单独验证 |
| 两种 Enter Play Mode Options 配置 | 只跑了默认（开启域重载） | ⚠️ 留给 M2 顺手补 |

**重跑方式**：菜单 `Tools/Game Agent/Spikes/Run M1 Bridge Harness`，或 batchmode
`Unity -batchmode -nographics -projectPath <工程> -executeMethod M1BridgeHarness.RunBatch -logFile Logs/game-agent/m1-bridge-unity.log`（**不要加 `-quit`**），
再另开终端跑 `GAME_AGENT_PROJECT=<工程> node Tools/game-mcp/scripts/bridge-smoke.mjs`。verdict 落 `Logs/game-agent/m1-bridge-verdict.json`。
harness 会临时改 `EditorPrefs` 的 `GameAgent.Enabled`，结束时无论成败都还原。

## 4. M2 观察（只读，3–4 人日）—— 已完成（2026-12-25）

目标：Agent 能「看懂当前界面」，但一个动作都不能做。

| # | 任务 | 产出 | 依赖 | 验收 |
|---|---|---|---|---|
| T2.1 | Lua 入口 | `LuaScripts/Util/GameAgent/GameAgentMain.lua`：懒加载、请求分发、每个入口 `xpcall` 包裹、错误统一 `Logger.LogError` 并回 `GAME_ERROR`；全部读操作判空（`DataCenter.GuideManager` 存根、`LuaEntry.Player` 可能为 nil） | S3 | 未进 Play / Lua 未起时不崩 |
| T2.2 | 窗口栈 provider | `Provider/WindowProvider.lua`：`UIManager:GetWindow / EnumWindows`、`windowStack / otherWindowStack`、层名 `window.Layer:GetName()`、状态 `WindowState`、窗口根 `window.View.gameObject` | T2.1 | Demo 四窗口的栈序与层名正确 |
| T2.3 | 控件采集 | `Provider/ControlProvider.lua`：遍历 `view.components`（Lua 组件表，高优先级）+ 桥侧 UGUI 补扫（`GetComponentsInChildren` 找 `Button / Toggle / Slider / InputField / TMP_InputField / ScrollRect / Dropdown` 及 `IPointerClickHandler`，仅补未绑定的） | T2.2、S4 | 输出「补扫命中但无 Lua 组件」清单（技术实现 R3） |
| T2.4 | nodeId 生成 | `Provider/NodeId.lua`：窗口段取 `UIWindow.Name`；路径段从组件 `transform` 回溯到窗口根拼接（不含根名），同名兄弟按 `GetSiblingIndex` 加 `[n]`；列表 cell 追加 `[key]` 或 `[#index]`；以 `InstanceID + 窗口实例` 缓存，销毁失效 | T2.3 | 重开窗口后 nodeId 不变；同名兄弟消歧正确；反查（nodeId → transform）走字符串 `Find`，**不用 `_ToID`** |
| T2.5 | 快照组装 | `Provider/Snapshot.lua`：`screen / window / node / tree / diff` 五视图；`controls` 只列「此刻点得到」的（visible、enabled、射线可命中）；`rect` 用 `GetWorldCorners` + 目标 Canvas 相机投影归一化；`label` 去富文本标签 + 截断 40 字符；排序「OrderInLayer 降序 → 栈顶优先 → 从上到下从左到右」；裁剪返回 `truncated: { more, shown, total }` | T2.4 | `screen` 视图 token 预算内可读；被弹窗遮住的控件不进 `controls` |
| T2.6 | kind 映射表补齐 | 按 §0.5 的实际组件清单补全技术实现 §4.2 映射表（含 `UIToggle / UITMPInput / UITMPDropdown / UIUnlimitedScrollView / UIScrollViewExclusive / UIText`），并同步回技术实现文档 | T2.3 | 每个已存在组件类都有归属（进 `controls` / `label` / 不进） |
| T2.7 | digest | `Provider/Digest.lua`：对「flow + 窗口栈（id/state/layer）+ 控件（id + 状态位 + value 摘要）+ flags」规范化排序后 FNV-1a | T2.5 | 状态不变则 digest 不变；开关一个窗口必变 |
| T2.8 | `Resolve` | `GameAgent.Resolve(nodeIdOrAlias)` → `{ window, transformPath, kind, rect, state, component }`，供 M3 注入前解析 | T2.4 | 对 Demo 全部控件可解析；失效 nodeId 回 `NODE_NOT_FOUND` |
| T2.9 | 桥侧 `observe` | `GameAgentProtocol` 接 `observe`（`view / window / node / filter / sinceSeq / detail`），节流 100ms（重复请求回缓存 + `cached: true`） | T2.5 | `observe(screen)` 主线程 ≤ 8ms（40 控件内） |

**M2 验收（整体）**：对 Demo 四窗口输出稳定 nodeId 与控件清单；新会话仅凭 `observe` 就能回答「现在在哪个界面、有哪些按钮能做什么」。

### 4.1 实际产出与验收结果（2026-12-25）

- Lua provider（`Assets/Main/LuaScripts/Util/GameAgent/`）：`GameAgentMain.lua` + `Provider/{Json, NodeId, WindowProvider, Tree, KindMap, ControlProvider, Digest, Snapshot}.lua`。
- 桥侧：`GameAgentObserve.cs`（observe 分发 + rect + 遮挡 + 节流 + seq）、`GameAgentProtocol.cs` 接 `observe`、`GameAgentPump.cs` 的 seq 改由 observe 分配、`GameAgentLua.cs` 增加 provider 懒加载、`GameAgentLog.cs` 的 Verbose 改内存镜像。
- 验收：`Spikes/M2ObserveHarness.cs`（batchmode，需先切 `Assets/launcher.unity`）+ `Tools/game-mcp/scripts/observe-smoke.mjs`（Node ≥ 22，带契约心跳）。
- 结果：**第一轮 21 项 + 第二轮 2 项全绿**，`Logs/game-agent/m2-observe-verdict.json` 为 `{"pass":true,"failures":0}`；退出播放态后桥停、`session.json` 清理、端口释放均已复核。
- 离线单测（临时，不入库）：Json / Digest（FNV-1a 32 三个已知向量）/ NodeId（假 Transform 树）三套全绿。

### 4.2 与原计划的偏差

| 项 | 计划 | 实际 | 原因 |
|---|---|---|---|
| UGUI 补扫执行侧 | 桥 C# 侧 `GetComponentsInChildren` | **Lua 侧**单次遍历 + 探测（`Provider/Tree.lua`） | nodeId 路径算法只有 Lua 一份实现，补扫必须同源，否则同一控件两种 id |
| `rect` / 遮挡 | 计划未指定执行侧（T2.5 写 Lua） | **桥 C# 侧**按 `instanceId` 计算 | `CS.UnityEngine.Vector3` 被 Lua 覆盖，Lua 侧拿不到 `Vector3[]` 与 `typeof` |
| 节流缓存 | 缓存整条响应 | 只缓存 `result`，每次用当次请求 id 重新包信封，并标 `cached: true/false` | 复用旧信封 id 会让客户端等不到自己的 id |
| `Resolve` | T2.8 独立验收 | M2 内由 `observe(node)` 覆盖解析路径；`GameAgent.Resolve` 已实现但未单独端到端验证 | 契约 11 个 method 里没有 `resolve` |
| alias | 设计里 nodeId 支持 `@alias` | M2 无 alias 表，`@alias` 一律 `NODE_NOT_FOUND` | alias 属 M6 Pack 范围 |

### 4.3 M2 遗留（进 M3 / M4 / M5）

- `sinceSeq` 的严格语义与 `DrainEvents` 真实缓冲留 M4；`diff` 目前与「上一次 observe」比较。
- 虚拟列表 cell 的 `[key]` / `[#index]` 需 M5 的 `DemoAgentFixture` 夹具才能覆盖。
- `flow` / `hints` / `gameplay` 目前为空（Pack 未接，M6）。
- 关闭域重载配置与 `quitting` 路径仍未单独验证（技术实现 R8，M1 起遗留）。

## 5. M3 动作（click 先行，2–3 人日）—— 已完成（2026-12-25）

| # | 任务 | 产出 | 依赖 | 验收 |
|---|---|---|---|---|
| T3.1 | 统一前置管线 | 解析目标 → 存在性（`NODE_NOT_FOUND`）→ 可见性（`NODE_NOT_VISIBLE`）→ 可用性（`NODE_DISABLED`，含 `stopClicking`）→ `expectSeq`（`NODE_STALE` + 最新 screen 快照）→ 策略（`POLICY_DENIED`）→ `isPaused`（`GAME_PAUSED`）→ `dryRun` | T2.8 | 每一步的失败码与 hint 正确；`dryRun` 只校验不执行 |
| T3.2 | click 注入 | `GameAgentInput.cs`：选点（中心优先 / 显式 `point` / 被挡采样）→ Canvas 相机投影 → `PointerEventData` → `EventSystem.RaycastAll` 命中校验（首个结果非目标或其子节点 → `NODE_OCCLUDED`，回执附遮挡者）→ `ExecuteEvents` 依次 `pointerEnter / pointerDown / pointerUp / pointerClick / pointerExit`；无原生 `Button` 时按 handler 接口派发；仍无响应走 `direct` 兜底（`UIButton:Click()` / `onClick.Invoke()`）并标 `bypassUi: true` | T3.1 | 「打开 DemoQuick → 点 Mask 关闭 → 回到 DemoMain」全链路成功 |
| T3.3 | 回执组装 | `effects`（到下一帧泵为止进入事件环的 `window.opened/closed / toast / error / flow.changed`，去重截断 10 条）、`state` level-0 摘要、`digestBefore / digestAfter`、`atSeq`、`elapsedMs`、`risk`、`bypassUi`、`dryRun`、`hitPoint` / `pointAdjusted` | T3.2、T4（effects 依赖事件环，M3 可先给空数组） | 每步动作都有可复核回执 |
| T3.4 | 幂等与并发 | `requestId` 幂等（重复返回首次回执 + `replayed: true`）；命令串行执行；`expectSeq` 语义落地 | T1.2 | 两个 Agent 同时点同一按钮不产生竞态 |

**M3 验收（整体）**：遮挡返回 `NODE_OCCLUDED` 不穿透；置灰 / 连点保护返回 `NODE_DISABLED`；`expectSeq` 过期返回 `NODE_STALE`；Editor 暂停时动作回 `GAME_PAUSED` 而只读仍可用。

### 5.1 实际产出与验收结果（2026-12-25）

- **桥侧新增**：`GameAgentAct.cs`（`act` 分发 + 契约前置 7 步 + 回执组装 + 回执延后一帧）、`GameAgentInput.cs`（选点 + 射线命中校验 + `ExecuteEvents` 派发 + direct 兜底）、`GameAgentPolicy.cs`（风险分级 + gm 闸 + `ProjectSettings/game-agent-policy.json` 的 `denyActions / denyRisk / denyNodes`）。
- **改造**：`GameAgentObserve` 抽出 `TrySnapshot(view, window, node, detail, context, bypassCache, ...)` 供动作复用并维护 seq→digest 历史（`expectSeq` 校验）；遮挡判定改为与 click 选点同源；协议层加 `act` 分发（暂停判定交回管线第 6 步，暂停时仍能拿到存在性 / 可见性 / 置灰诊断）；泵每帧 `GameAgentAct.Tick()` 推进延迟回执。
- **Lua provider**：`GameAgentMain.lua` 新增 `NodeIdOfInstance`（遮挡者回执）、`DirectClick`（无指针 handler 的 direct 兜底）；测试钩子 `TestSetStopClicking` / `TestSetInteractable` / `TestSetRectSize`；修正 `Resolve` 的 instanceId 口径。
- **验收结果**：`Logs/game-agent/m3-act-verdict.json` = `{"pass":true,"failures":0}`；`act-smoke.mjs` 24 项全绿（hello / dryRun / 打开 DemoQuick / 回执字段 / 射线注入 / 遮挡 + 遮挡者 / 点 Mask 关闭 / 自动采样 `hitPoint` + `pointAdjusted` / 显式 `point` 命中与被挡 / `point` 越界 / NODE_NOT_FOUND / 连点保护 / 置灰 / NODE_STALE + 快照 / GAME_PAUSED + 只读仍可用 / 幂等重放 / POLICY_DENIED / 未实现 verb / 缺参 / `@alias` 未注册）。退出播放态后桥停、session 删除、端口释放。

### 5.2 与原计划的偏差

- **click 增加了选点语义**（原计划只写「取中心」）：`DemoQuick` 这类「全屏遮罩 + 居中面板」结构点中心必然被挡，而人类点的是面板外的遮罩区域。`act` 增加可选 `point`（rect 内归一化 `[nx, ny]`），默认中心优先、被挡则在 rect 内采样；契约按「只增不改」补 `verbParams.click.point` 与回执 `hitPoint` / `pointAdjusted`。详见技术实现 §0.21、§5.1。
- **observe 的遮挡判定同步改为多点**：否则 `screen` 视图会剔除「中心被挡但四周可点」的控件，与 click 的可点性不一致。
- **验收用例依赖设计分辨率**：batchmode 固定 640x480，`620x640` 的居中 `Panel` 会盖满全屏、遮罩无处可点；验收改用 Lua 测试钩子 `GameAgent.TestSetRectSize` 在运行时把 `Panel` 缩到 300x200（不改游戏资产）。

### 5.3 M3 遗留（进 M4 / M5 / M6）

- `effects` 仍为空数组：真实事件缓冲与「到下一帧泵为止」的收集窗口待 M4 事件环落地。
- `input / set / drag` 未实现（回 `UNSUPPORTED`）：待 M5，**前置是补 `DemoAgentFixture` 夹具窗口**（现有 Demo 只有 button / label）。
- `@alias` 仍回 `NODE_NOT_FOUND`：待 M6 Pack 的 alias 表。
- `GameAgentPolicy` 只落地了 deny 规则与风险分级；审计落盘、限流待 M8。

## 6. M4 事件与等待（1.5–2 人日）—— 已完成（2026-12-28）

| # | 任务 | 产出 | 依赖 | 验收 |
|---|---|---|---|---|
| T4.1 | Lua 事件缓冲 | `Provider/EventBuffer.lua`：512 条环形缓冲 `{ lseq, t, type, data }`；订阅 `EventId.OpenUI / CloseUI / BeforeCloseUI`、Lua `Logger.LogError`、Pack `PushEvent`；`toast` 不改 `UIUtil`，改为命中 `UICommonMessageBar` 时读 `Panel/msgItem1 / msgItem2` 文本 | T2.1 | 开关窗口、报错、toast 都能进缓冲 |
| T4.2 | 桥侧拉取与 seq | `GameAgentPump` 每帧（及每次 `observe / events` 前）调 `GameAgent.DrainEvents(lastLseq)`，映射为**桥统一分配的全局 `seq`** 并入桥事件环（512 条 / 1MB / 单条 ≤ 4KB）；`Application.logMessageReceived` 的 Error / Exception 并入 `error` 类型 | T4.1 | `observe` 的 `seq` ≥ 已发生事件；`events.since` 游标不漏事件 |
| T4.3 | `events` | 桥方法 `events`（`since / type / limit`）→ `{ events, lastSeq }` | T4.2 | 连续拉取不重不漏 |
| T4.4 | `wait` | `stable`（连续 150ms digest 未变且 `flags.busy == false`）、`node`（`visible / enabled / gone`）、`event`（基于桥事件环游标）、`ms`（硬上限 5000ms）；`timeoutMs` 默认 5000 / 上限 60000；超时回 `TIMEOUT` + 当前 `state`；暂停时立即回 `GAME_PAUSED` 不空等 | T4.2、T2.7 | 四种条件各自收敛或超时；超时必带快照摘要 |

### 6.1 实际产出与验收结果（2026-12-28）

- **Lua provider**：`Provider/EventBuffer.lua`（512 条环形缓冲、单条 ≤ 4KB 超限改存 `truncated + preview`；窗口开关 / toast / Lua 报错三路来源；`Drain(lastLseq)` 增量拉取；`Stats / Reset`）。窗口开关用**轮询 diff**而非订阅 `EventId.OpenUI / CloseUI`，toast 用**轮询读提示条文本**而非改 `UIUtil`，Lua 报错走 `Logger.LogError / LogErrorFormat` 的**透传包装**（原因见技术实现 §0.22）。
- **桥侧新增**：`GameAgentEvents.cs`（桥事件环 512 条 / 1MB / 单条 ≤ 4KB、Lua 增量拉取、`Application.logMessageReceived` 并入、`events` 方法、`CollectSince / CollectEffects`）、`GameAgentWait.cs`（Pending 队列 + 逐帧推进 + `deferredSend` 延迟响应；`stable / node / event / ms` 四条件；超时回 `TIMEOUT` + 快照；暂停立即 `GAME_PAUSED`）。
- **改造**：`GameAgentPump` 每帧固定顺序改为「先拉事件 → 再推进 act 延迟回执 → 再推进 wait」；`wait` 跳过队列 deadline 判定；`GameAgentObserve` 取快照前先拉事件、节流缓存在事件入环计数变化后作废、抽出公共 `BuildStateSummary`；`GameAgentAct` 回执的 `effects` 由事件环真实填充；协议层加 `events / wait` 分发。
- **验收结果**：`Logs/game-agent/m4-events-verdict.json` = `{"pass":true,"failures":0}`；`events-smoke.mjs` 26 项全绿（hello / events 结构 / 游标不重不漏 / window.opened / window.closed / type 过滤 / limit 截断且游标不越界 / toast / Lua 报错 / Unity 报错 / 自定义事件 / seq 单调 / observe 的 seq ≥ 事件 / 回执 effects / wait 四条件 / stable 超时点名卡死窗口 / 超时带快照 / 暂停即 GAME_PAUSED / 参数错 / 暂停时只读仍可用 / 未实现 query）。同轮复跑 M2（21+2 项）与 M3（24 项）回归，均 `pass: true`。

### 6.2 与原计划的偏差

- **窗口开关不订阅 `EventId.OpenUI / CloseUI`**（原计划 T4.1 明确写了订阅）：`EventManager:Broadcast` 在 CS 侧持有该 eventId 引用时只走 `EventNotify.Fire*`、**不派发 Lua messenger**（`EventManager.lua:44-50`），且 `Messenger` 监听表是弱键（`Messenger.lua:57` `__mode="k"`）回调会被 GC——两种都是静默丢事件。改为对 `WindowProvider.Collect()` 的就绪集合做前后 diff（本来每帧就要读），零侵入、零丢事件，语义还更准。
- **toast 读 `Panel/msgItem{1,2}/doTween/Text`**（原计划写 `msgItem1 / msgItem2`）：实际文本挂在 `doTween/Text` 上。
- **error 事件必须限流**（原计划未提）：工程里一个坏预制体就能让某个组件每帧抛一次异常，实测一次验收刷了 12000+ 条，把 512 条环刷爆、`window.opened / toast` 全被淘汰。Unity 侧同键 1000ms 内只记一条 + 全局每秒 20 条上限，Lua 侧同消息连续出现只记前 3 条；被抑制的条数随下一条 error 以 `data.suppressed` 带出（不静默丢弃），`stackTrace` 截断到 1024 字符并标 `stackTruncated`。
- **射线加了异常兜底与熔断**：`EventSystem.RaycastAll` 会因坏预制体抛异常，而 observe 每帧对每个节点采 25 个点——等于桥自己每帧造几百条异常，还会让正在处理的请求挂死到超时。`GameAgentInput.SafeRaycastAll` 吞异常 + 熔断 30 帧，射线不可信时按「打不到任何元素」的保守语义处理。
- **泵加了异常兜底**：`Tick` 三段各自兜底、`Process` 整体兜底，任何实现层异常都回一条 `GAME_ERROR` 回执而不是让请求挂死。
- **契约补 `state.transitioning` 与 `Window.state / transitioning`**：`wait(until=stable)` 等不到收敛时，光看 `flags.busy=true` 无从判断是谁；一个永远打不开的窗口就能让 busy 永久为真。`TIMEOUT` 回执的 message 直接点名仍在过渡的窗口。
- **验收产物分两类**：`messages` 是桥的失败，`knownIssues` 是环境 / 工程侧已知问题（不算失败但如实记录），避免「全绿」掩盖事实。

### 6.3 M4 遗留（进 M5 / M6 / M8）

- **toast 轮询来源在本工程无法验证**（已记入 verdict 的 `knownIssues`）：`UICommonMessageBar.prefab` 的 `msgItem{1,2}/doTween` 下**没有 `Text` 节点**，而 `CommonMessageBarItem.lua:34` 的 `msgTxt_path = "doTween/Text"` 指向它，`OnCreate` 抛错后窗口永久卡在 `Loading` —— **`UIUtil.ShowTips` 全线不可用**。这是工程预制体与 Lua 路径不匹配，不是桥的问题，但需要业务侧修（补预制体节点或改 Lua 路径）。副作用：窗口创建失败留下的半成品实例缺 `CanvasRenderer`，`GraphicRaycaster` 每帧对它射线抛 `MissingComponentException`（一次验收仍刷 3864 条，桥侧限流后已不污染事件环）。
- `input / set / drag` 未实现（回 `UNSUPPORTED`）：待 M5，**前置是补 `DemoAgentFixture` 夹具窗口**。
- `@alias` 仍回 `NODE_NOT_FOUND`：待 M6 Pack 的 alias 表。
- 审计落盘与限流待 M8；关闭域重载配置 + `EditorApplication.quitting` 路径未单独验证（技术实现 R8）。
- `M2ObserveHarness` 已补开跑前清产物（原先会把上一轮的旧 `m2-observe-node.json` 当成本轮结果，跑出「什么都没测却 PASS」的假绿）。


## 7. M5 其余动词 + 测试夹具（3–4 人日）

**落地结果（已完成）**：`m5-verbs-verdict.json` = `{"pass":true,"failures":0}`，`verbs-smoke.mjs` 29 项全绿；同轮复跑 M2（21+2 项）、M3（23 项）、M4（26 项）回归均 `pass: true`。

- T5.0 夹具：`Assets/Editor/GameAgent/Spikes/M5FixtureBuilder.cs` 用 `UnityEngine.UI.DefaultControls` 生成 `Assets/Main/Prefabs/UI/Demo/DemoAgentFixture.prefab`（输入框 `characterLimit=8` / 密码框 / Toggle / Slider / Dropdown / ScrollRect 长列表 20 个同名兄弟 `Item` / 置灰按钮 / 长按按钮 / Echo），Lua 侧 `Config.lua` + `DemoAgentFixtureView.lua`，登记 `UIWindowNames.lua` / `UIConfig.lua`（仅此一处业务侧改动）。**夹具只含原生 UGUI 控件、不绑业务 Lua 组件**，observe 走 UGUI 补扫路径；回调证据靠 View 推 `gameplay.fixture` 事件进事件环（原生 Text 节点不进 controls，读不到文本）。
- T5.1 / T5.2 字段类动作：`GameAgentFieldAct.cs`。写入后一律回读，不一致回 `GAME_ERROR`；值未变时 Unity 会静默早退，桥补发一次回调并标 `noop: true`；密码框一律 `POLICY_DENIED`；滑条越界 `INVALID_ARGS`（不做静默钳制）。这两个动词走组件 API 而非指针注入，回执 `bypassUi` 恒为 true。
- T5.3 拖拽：`GameAgentDrag.cs`。派发顺序照 `StandaloneInputModule` 的拖拽分支走（pointerDown → `pointerDrag` + beginDrag → 逐帧 `OnDrag` → endDrag → pointerUp），由主线程泵逐帧推进；回执标 `mode: scroll | gesture`；Editor 暂停 → `GAME_PAUSED`、目标销毁 / 失活 → `GAME_ERROR`，两者都带完成比例。
- 动词参数按契约读 `params.verbParams.<verb>.<key>`，同时兼容 M3 客户端的顶层写法（`params.point`）。
- 顺带修的两处 provider 缺陷：补扫分支原先把「没有 `interactable` 属性」（ScrollRect / Scrollbar）误判成置灰；原生控件原先不带 `value` / `editable` / 密码标记。补扫现在给 input / toggle / slider / dropdown / scroll 补值与状态，`digest` 也因此对原生控件的值变化敏感。滑条在 `KindMap` 里补认 `ui.drag`（拖手柄是玩家最常见用法）。
- 未覆盖：虚拟列表（`UILoopListView2` 等）与 T5.4 的 cell 键、页签 / `UIScrollPage` 的 `select`，留到 M6 与夹具二期；Dropdown 的 `select` 走直接赋值而非「展开后点选项」，回执 `hint` 已如实说明。

| # | 任务 | 产出 | 依赖 | 验收 |
|---|---|---|---|---|
| T5.0 | **补测试夹具窗口（已获批，Q2）** | 新增 `Assets/Main/LuaScripts/UI/Demo/DemoAgentFixture/`（`Config.lua` + `View.lua`）+ `Assets/Main/Prefabs/UI/Demo/DemoAgentFixture.prefab`，并登记 `UIWindowNames.lua` / `UIConfig.lua`；覆盖：输入框、Toggle、Slider、Dropdown、ScrollRect、长列表（含虚拟列表）、同名兄弟节点、置灰按钮、长按按钮 | M2 | 夹具只在开发态入口打开，不影响现有 Demo 流程；`observe(window)` 能完整列出各类控件 |
| T5.1 | `input` | 目标须为 `UIInput / UITMPInput`；`ActivateInputField` → 写 `text`（触发 `onValueChanged`）→ 可选 `submit` 触发 `EndEdit`；`characterLimit` 截断并在 `hint` 说明；密码框一律 `POLICY_DENIED`；**写入后回读校验**，不一致回 `GAME_ERROR`（附实际值）；旧输入栈下 `text` 只接受已合成字符串（IME 不可控） | T3.1 | 夹具输入框写入 / 提交 / 超长截断 / 密码框拒绝各自通过 |
| T5.2 | `set` | `toggle`（`isOn` + `onValueChanged`，值未变也派发一次并标 `noop: true`）、`slider`（`value` + `onValueChanged`，越界 `INVALID_ARGS`）、`select`（Dropdown / 页签 / `UIScrollPage`，按 `value` 或 `index`，选项不可见先滚动，失败 `NODE_NOT_VISIBLE`）；统一「写入后回读」进 `valueAfter` | T3.1 | 四类赋值各自通过；回读值与期望一致 |
| T5.3 | `drag` | `from / to` 支持 nodeId、`@alias`、归一化点；`pointerDown` → 按 `durationMs`（默认 300 / 上限 3000）**逐帧插值** `OnDrag`（由 `EditorApplication.update` 驱动）→ `pointerUp` / `IEndDragHandler`；滚动列表走 `ScrollRect` 语义（`normalizedPosition` + `onValueChanged`），手势型走真实拖拽，回执标 `mode: "scroll" \| "gesture"`；中途目标销毁 / 失活 / Editor 暂停即中止并回 `GAME_ERROR` / `GAME_PAUSED`（附完成比例） | T3.2 | 列表滚动与手势拖拽各一例；中止路径可复核 |
| T5.4 | 虚拟列表 cell 键 | Pack 提供 cellKey 提取器；缺省 `[#index]`（稳定性随滚动变化，回执标注） | T5.0 | 滚动后 cell nodeId 行为符合声明 |

## 8. M6 Pack 与自定义能力（3–4 人日）

| # | 任务 | 产出 | 依赖 | 验收 |
|---|---|---|---|---|
| T6.1 | 注册 API | `Registry/*.lua`：`RegisterQuery / RegisterAction / RegisterAlias / RegisterSummary / RegisterStateProvider / RegisterHintsProvider / RegisterPolicy / RegisterPlaybook / PushEvent`；注册即校验必填字段与 id 命名空间（禁占 `ui. / core. / gm.` 保留前缀，除非 `gm.` 且桥 `allowGm` 打开）；`risk` 缺省按 `state_changing` | T2.1 | 非法注册在注册时即报错，不等到调用 |
| T6.2 | 参数 schema | `Schema.lua`：受限子集 `string / int / number / bool / enum / array / object`，字段含 `required / default / min / max / values / desc`；供校验与 `describe` 输出 | T6.1 | 缺参 / 类型错 / 越界分别回 `INVALID_ARGS` 且 hint 指明字段 |
| T6.3 | `query` | `GameAgent.Query(id, argsJson)` → `{ atSeq, data, truncated? }`；内置 `core.*`（含 `core.errors` 最近一条）；全部判空 | T6.1 | 未注册 id 回明确错误而非空数据 |
| T6.4 | `Plan` / `Evaluate` | `Plan.lua`：macro 展开、`@alias` 与 `{{param}}` 代入、返回 `{ kind: "macro"\|"handler", steps, risk, precondition }`；`handler` 型在 `Plan` 内用 `xpcall` 执行并返回结果（traceback 截断 ≤ 1KB）；`Evaluate(stepJson, stateJson)` 判 `flow.expect / query.check / emit` | T6.1、T6.2 | 计划可 `dryRun` 输出将执行的步骤序列与风险 |
| T6.5 | 桥侧 `invoke` | 逐步执行 `ui.click / ui.input / ui.set / ui.drag / ui.wait`（复用 M3 / M5 原语），非注入步骤回调 `GameAgent.Evaluate`；**每步之间重新 `Resolve` / 取状态**（macro 内部不用外部 `expectSeq`）；失败即停，返回已完成步骤 + 失败步详情（`stepIndex / nodeId / code / hint`） | T6.4、T3、T5 | macro 失败即停且可定位；`dryRun` 不产生任何注入 |
| T6.6 | `manifest` / `describe` | `Manifest(section)`、`Describe(kind, id)`；默认只回 id + 一句话，`detail=true` 才带 schema | T6.1 | 能力目录可枚举、可详情 |
| T6.7 | 首个 Pack | `Util/GameAgent/Pack/LianLianPack.lua`：一条真实 query + 一条 macro + 别名表 + summary + state provider（`flow` 未注册时为空，观察仍可用）；`hints` 因 `GuideManager` 为存根先降级为空，只保留 `IsCanOpenUI` 结果作为 `blocking` 提示 | T6.3、T6.5 | **新增一条 query + 一条 macro 只改 Pack 文件**，桥与网关零改动 |

**落地结果（已完成）**：`m6-pack-verdict.json` = `{"pass":true,"failures":0}`，`pack-smoke.mjs` 38 项全绿；同轮复跑 M2（21+2 项）、M3（24 项）、M4（26 项）、M5（29 项）回归均 `pass: true`。

- T6.1 注册：`Registry.lua`。命名空间保留前缀 `ui. / core. / gm.`，内建项走 `RegisterBuiltin*` 绕过；`gm.*` 需桥 `allowGm` 打开才允许注册。注册失败 = 留痕（`Registry.Errors` + `Logger.LogError`）+ `error()`，**当场炸，不带病上线**。风险缺省按 `state_changing`（宁可高估）。`bypassUi` 缺省按 kind 推：handler 在 Lua 内执行完桥无法保证没绕过 UI，默认 `true`；macro 的注入步骤由桥执行，默认 `false`——必须与 `Plan.Build` 一致，否则 `describe` 会骗 Agent。
- T6.2 schema：`Schema.lua`。受限子集 `string / int / number / bool / enum / array / object`；字段名排序保证「同时缺两个必填字段」时报错稳定；未知字段忽略不报错；`int` 接受 `3.0` 拒绝 `3.5`；字符串长度按 UTF-8 字符计。`CheckDeclaration` 供注册期校验（type 合法性、enum 必须有 values、min ≤ max、嵌套递归）。
- T6.3 query：`GameAgentQuery.cs` + `CoreQueries.lua`。**只有 `params` 参与 schema 校验**，`cursor / limit` 归桥侧数组分页——两者混在一起会让 `core.logs` 这种自己声明了 `limit` 的查询把分页参数当成自己的参数。`atSeq` 由桥补（Lua 不知道桥全局 seq）。未注册 id 回 `NODE_NOT_FOUND` 而不是空数据。
- T6.4 Plan / Evaluate：`Plan.lua`。动词参数收进 `params` 子对象（步骤自身的 `kind`（`ui.set`）与 set 动词的 `kind` 参数（`toggle/slider/select`）**同名撞车**，平铺必然冲突），桥按 `verbParams.<verb>` 组装 act 请求，与契约完全同构。`{{param}}` 整串时保留原类型、嵌在字符串里时按 `tostring` 拼；`@alias` **不在 Plan 阶段展开**（每步之间要重新 Resolve，提前展开会把「此刻的 nodeId」固化成「声明时的 nodeId」）。`emit` 的 `gameplay.` 前缀在 Build 与 Evaluate 两处都拦——Evaluate 是独立入口，不能假设 step 一定出自 Build。
- T6.5 桥侧 invoke：`GameAgentInvoke.cs`。状态机由主线程泵逐帧推进，**不在 act / wait 的延迟回执回调里直接启动下一步**（那会让 Pending 列表边遍历边增长）；回调只记结果，下一步由自己的 Tick 启动，每步之间天然隔一帧，正好满足「每步之间重新 Resolve / 取状态」。macro 内部不用外部 `expectSeq`（只用于 invoke 整体前置校验）。**dryRun 必须把 `dryRun: true` 透传给 act 请求**——不带的话 act 会真的注入，「零注入」就是一句空话。
- T6.6 manifest / describe：`GameAgentQuery.cs` + `GameAgentMain.lua`。默认只回 id + 一句话，`detail=true` 才带 schema；`describe` 额外回 `execKind`（`macro` / `handler`），否则 Agent 分不清 `steps` 是「待执行的声明」还是「已经在 Lua 里跑完了」。别名条目用 `entryId` 兜底读 `decl.alias`（`RegisterAlias(alias, nodeId, title)` 存的是 `alias` 字段，直接读 `decl.id` 会让整个 aliases 段没有 id）。`gm` 未开启时 manifest 不可见、describe / query / plan 一律 `POLICY_DENIED`。
- T6.7 首个 Pack：`Pack/LianLianPack.lua`（别名表 3 条 / query `lianlian.guide` / macro `lianlian.openQuick` / handler `lianlian.echo` / summary / state provider / hints provider / 事件类型 / playbook）。`flow` 由窗口栈推导并如实标 `machine = "window-stack"`——本工程没有业务状态机，别让 Agent 误以为有。全部 `pcall` 判空：引导管理器在本工程是存根，取不到就回 `null`，不编造。
- 验收夹具（不进 Pack、不进 manifest）：`GameAgent.TestRegisterFixture / TestUnregister / TestSwapHints`。数组分页必须靠夹具才验得到（内建 `core.*` 全回对象）；`hints` 必须换探针才验得到（Pack 的 hints 在本工程恒为空，「空数组」与「没接上提供者」在快照里长得一模一样）。`TestSwapHints` 探针验证时两次 `observe` 要用不同 `detail`——桥对 observe 有单槽 100ms 节流缓存，同参数连读两次只会拿到同一份快照。
- 实现踩坑（已修）：① `runQuery` 原来靠中文消息前缀反推错误码，`string.sub(err, 1, 9)` 按字节切只拿到「参数不」，永远匹配不上「参数不符」——改为直接返回 code；② `M6PackHarness` 的 Lua 文件通道用 `GameAgentJson.From(string)` 塞 ack，那造的是「字符串节点」不解析，客户端读 `ack.json.ok` 永远是 undefined——改为 `TryParse` 后再塞；③ `RunDryRun` 调 `RecordStepResult` 前没对齐 `pending.Index`，dryRun 的每一步都被记成第 0 步的形状。

### 8.1 M6 遗留（进 M7 / M8 / M9）

- `screenshot` 仍未实现，回 `UNSUPPORTED`（M9 的 T9.1，需前置 spike）。M2 / M4 冒烟里「未实现方法仍回 UNSUPPORTED」的断言已从 `query` 换成 `screenshot`。
- 虚拟列表（`UILoopListView2` 等）cell 键、页签 / `UIScrollPage` 的 `select` 仍只在 M5 的夹具里有基础覆盖，T5.4 的 cellKey 提取器留到夹具二期。
- 策略闸目前只按 Pack 声明的 `risk` 与 `ProjectSettings/game-agent-policy.json` 的 deny 规则判；完整五级风险分级、限流（30 req/s、120 动作/min）与审计落盘在 M8（T8.1 / T8.2）。
- `Registry.RegisterPolicy` 已实现但首个 Pack 未使用；`requireConfirmRisk` 的「需用户确认后带 `confirm` 重试」语义要等网关侧（T7.5）才闭环。
- 单元测试套件（`Assets/Editor/GameAgent/Tests/`）待 M8 的 T8.3；本轮 M6 的 Lua 侧逻辑靠隔离自测（Schema / Registry / Plan 60 项、Pack 注册 28 项、`GameAgentMain` 入口 52 项）兜底。

## 9. M7 网关 game-mcp（3–4 人日，可与 M2–M6 并行）

| # | 任务 | 产出 | 依赖 | 验收 |
|---|---|---|---|---|
| T7.1 | 工程骨架（**已定放本仓库，Q3**） | `Tools/game-mcp/`：Node ≥ 18（实测 v22）、TypeScript、`@modelcontextprotocol/sdk`、打包单文件 `dist/game-mcp.js`；`.gitignore` 补 `node_modules` / `dist` | M0 冻结协议 | `node dist/game-mcp.js` 可启动 |
| T7.2 | 桥客户端 | `src/bridge/*`：读 `session.json`、按 `projectPath` 匹配、`GAME_AGENT_SESSION=<pid>` 覆盖、多候选报 `BRIDGE_BUSY` 列 pid；WS 连接、`hello` 握手、重连、5s `ping`、请求超时 | T7.1 | 桥未起时回 `BRIDGE_UNREACHABLE` 且不挂起 |
| T7.3 | 13 工具 | `src/tools/*`：`game_help / manifest / describe / observe / query / events / screenshot / wait / click / input / set / drag / invoke`；参数 schema 固定；`expectSeq` / `dryRun` 透传 | T7.2 | 工具面恒定 13 个，与设计草案 §5.1 一致 |
| T7.4 | 渲染器 | `src/render/*`：紧凑文本（头部 `flow/state + seq + flags(含 paused)`、窗口列表、控件行 ≤ 120 字符、`hints` 段、`gameplay` 单行 JSON）+ `structuredContent` 双通道；按 token 预算（`screen` ≈ 800）分级丢弃（label 细节 → 次要控件 → 非 primary gameplay），必须保留 `truncated` 与 `more`；错误结果 `isError: true`，首行 `✗ <code> <message>`、次行 `hint` | T7.3 | 纯文本客户端仅靠 text 即可完成任务 |
| T7.5 | 策略与审计 | `src/policy/*`：`policy.json` + 桥侧 `GameAgent.Policy()` 双侧校验（桥为准）；`denyActions / denyRisk / denyNodes / allowGm / requireConfirmRisk / maxStepsPerMinute`；命中 `requireConfirmRisk` 时**不自动拒绝**而是回 `POLICY_DENIED` + hint「需用户确认后带 `confirm: true` 重试」（`confirm` 不进桥协议）；审计写 `Logs/game-agent/<日期>.jsonl` | T7.3 | `external` / `irreversible` 未确认被拒；审计可还原一次完整操作链 |
| T7.6 | `init` / `doctor`（**短桩落点已定，Q1**） | `bin/game-mcp`：`init [--agent claude-code\|codex\|workbuddy\|antigravity\|generic\|all]` 幂等写 MCP 配置；**短桩只写仓库根 `CLAUDE.md`** 的带标记块（`<!-- game-agent:begin/end -->`，可重复运行、可 `--remove`），**不创建也不写 `AGENTS.md`**——其他客户端只写 MCP 配置并输出可人工粘贴的短桩片段；`doctor` 检查 Play 状态、`session.json`、端口 / token、`hello`、`gapVersion`、策略文件、根 `CLAUDE.md` 标记块是否存在、各客户端配置路径，输出可执行修复建议 | T7.2 | 重复 `init` 幂等且不产生重复块；`doctor` 在「没进 Play」时明确提示先进入 Play；`init --agent codex` 不触碰 `AGENTS.md` |
| T7.7 | 守则文本 | 12 条守则 + 反模式，单一真源，三层送达（server instructions / `game_help` / 根 `CLAUDE.md` 短桩） | T7.3 | 守则文本只存一份，三处同源 |
| T7.8 | mock 桥（并行用） | 一个 Node 侧 mock 桥，按冻结协议回假快照 / 回执 | M0 冻结协议 | 网关在桥未完成时也能跑协议回归 |

**M7 验收（整体）**：**Claude Code 端到端**跑通设计草案 P0 的四条验收（首个 Agent 已定，Q4）；同一任务在第二个 Agent 上行为一致（回执结构、错误码、守则生效）。

### 9.1 落地结果（已完成，未提交）

**验收结论**：`m7-gateway-verdict.json` = `{"pass":true,"failures":0}`；`gateway-smoke.mjs` 打**真实桥** 38 项全绿；`test/gateway-regress.mjs` 打 **mock 桥**协议回归 87 项全绿。验收方式与 M1–M6 不同：客户端不再直连桥的裸 WebSocket，而是用 MCP SDK 客户端拉起 `dist/game-mcp.js` 走 stdio——验的是 Agent 真正看到的那一层（工具面、双通道输出、错误码、守则、策略闸、审计）。

**新增文件**

- 网关 `Tools/game-mcp/`：`package.json` / `tsconfig.json` / `build.mjs` / `.gitignore`；`src/{index,server,gateway,tools,rules,types,errors,paths,version}.ts`、`src/bridge/{ws,session,client}.ts`、`src/policy/{policy,audit}.ts`、`src/render/text.ts`、`src/cli/{agents,init,doctor}.ts`；打包产物 `dist/game-mcp.js`（约 860KB，`.gitignore` 已排除）。
- 验收：`Assets/Editor/GameAgent/Spikes/M7GatewayHarness.cs`、`Tools/game-mcp/scripts/gateway-smoke.mjs`、`Tools/game-mcp/test/{mock-bridge,gateway-regress}.mjs`。

**关键设计决策**

- **传输自研最小 RFC6455 客户端**（握手 / 客户端掩码 / 分片重组 / ping-pong / close / UTF-8 校验 / 帧与消息上限），不依赖 Node ≥ 22 的全局 `WebSocket`——`engines.node >= 18` 才名副其实。
- **已写进 socket 的请求绝不自动重试**：动作重放等于二次注入；只有「连接还没建立」才允许重来。握手期必须能识别 `id` 为 null 的 unsolicited 错误帧（桥是单连接的，第二个连接会收到 `BRIDGE_BUSY` 后被关）。
- **`confirm` 是纯网关侧语义，不进桥协议**——进了协议就等于允许 Agent 自己绕过确认。命中 `requireConfirmRisk` 时回 `POLICY_DENIED` + hint「需用户确认后带 `confirm: true` 重试」。
- **策略双侧合并**：网关 `policy.json`（`--policy` / `GAME_AGENT_POLICY` / `<工程根>/Tools/game-mcp/policy.json`）+ 桥侧 `ProjectSettings/game-agent-policy.json`，deny 规则取**并集**、`allowGm` 取**与**——网关不能替用户打开 gm。网关额外镜像桥侧的 `external / debug` 硬闸，只为早一步给出可执行 hint，最终裁决仍在桥。
- **`observe` 的 `filter` 桥未实现 → 网关侧实现**（kind / tag / text），并在结果里标 `_gatewayFilter` 与文本说明，不假装是桥能力。`sinceSeq` 落成「不返回更旧的快照」（落后则等 150ms 重试一次，仍落后回 `NODE_STALE`）；`view=diff` 的基线是「上一次 observe」而非 `sinceSeq`，文本里如实说明。
- **`game_set` 必须显式给 `kind`**（桥契约要求），与设计草案表格的 `node, value` 有偏差，已在工具描述里写明。
- **渲染截断按 token 预算分级丢弃**（L0 全量 → L1 缩短 label → L2 丢非交互控件 → L3 gameplay 只留标量 → 硬截断），头部 / `truncated` / `…` 说明必须保留，且**丢弃说明自身计入预算**。
- **守则单一真源**（`src/rules.ts`）：12 条 + 反模式，三层送达（server instructions / `game_help` / 根 `CLAUDE.md` 短桩）。server instructions 开头必须自成一段——Codex 只读前 512 字符。
- **`game_help` 在桥不可用时仍回守则**（能力目录段如实报「桥未连上」），不把 Editor 状态问题伪装成游戏问题。

**实现踩坑（都已修）**

1. `M7GatewayHarness` 里留了一句不存在的 `ServiceControlChannel()` 调用 → batchmode 直接 `Scripts have compiler errors` abort（CS0103），改名为 `ServiceLuaChannel` / `ServiceControlRequest` 后通过。
2. 冒烟断言写成 `receipt.target.id`，真实桥回执的 target 字段是 **`node`**（`{node, label, alias}`），只有 observe 的 control 才用 `id`——`clickNode` 因此假失败一次（动作本身成功、窗口也开了）。
3. mock 回归里用 `spawnSync` 跑 CLI 会卡住同进程 mock 桥的事件循环，`doctor` 假报 `BRIDGE_UNREACHABLE` → `runCli` 改为异步 `spawn`。
4. 默认 30 req/s 是给 Agent 的，冒烟连发几十条会把自己打满 → G1/G2 用临时 `--policy` 放宽，限流另在 mock 回归里单独验。
5. 桥对 `observe` 有 100ms 单槽节流缓存 → 取 `diff` 基线前先取一份不同 `detail` 的快照，不依赖时序。
6. 桥是**单连接**：G1（功能）→ G2（策略）→ `doctor` 必须顺序跑，`doctor` 拿到 `BRIDGE_BUSY` 时重试。
7. 夹具必须**后开**：先在 DemoMain 独占栈顶时跑 observe / query / click / invoke，再通过控制通道请求「打开 `DemoAgentFixture` + 缩放到屏幕内」跑 input / set / drag；先开夹具会让 DemoMain 被遮住、click 回 `NODE_OCCLUDED`。

### 9.2 M7 遗留（进 M8 / M9 / P1）

- **「Claude Code 端到端 + 第二个 Agent 行为一致」尚未做**：本轮用 MCP SDK 客户端驱动网关（不经 LLM 的端到端），能断言回执结构 / 错误码 / 守则生效，但没验真实客户端的接入与模型侧行为。按 Q4 留到 M9 / P1。
- **根 `CLAUDE.md` 尚未创建**（按 Q1 由 T7.6 的首次 `game-mcp init` 创建）：本轮未执行 `init` 写仓库根文件，`doctor` 如实报 `!` 并给修复建议。
- 网关策略文件 `Tools/game-mcp/policy.json` 与桥侧 `ProjectSettings/game-agent-policy.json` 均未落地，当前按缺省（`requireConfirmRisk=[irreversible,external]`、30 req/s、120 动作/min）。
- **Streamable HTTP 传输未做**（P0 只要 stdio）。
- `screenshot` 仍 `UNSUPPORTED`（M9 T9.1）；网关与 `doctor` 都如实报告，不让 Agent 以为截图可用。
- 网关侧已有滑动窗口限流，但令牌桶与「单请求主线程预算 ≤ 16ms、超时降级」属 M8 T8.2。

## 10. M8 安全与工程化（2–3 人日）

| # | 任务 | 产出 | 依赖 | 验收 |
|---|---|---|---|---|
| T8.1 | 风险分级与策略闸 | 五级 `safe / state_changing / irreversible / external / debug`；`external` 与 `gm.*` 默认拒绝；桥二次校验；`gm` 开关只走 Editor 菜单 / `EditorPrefs`（**不从网络侧设置**） | T6.1、T7.5 | 未开 `allowGm` 时 `gm.*` 在 manifest 里不可见也不可调 |
| T8.2 | 限流与预算 | 令牌桶 30 req/s、120 动作/min（超限 `POLICY_DENIED` + hint「放慢节奏」）；单请求主线程预算 ≤ 16ms，超时降级返回 partial + `truncated`；预分配 `PointerEventData` 与 results 列表复用；**桥自身不使用 `_ToID` 驻留**（避免污染驻留表） | T1.2 | 压测下 Editor 不卡；超预算走降级而非硬等 |
| T8.3 | 测试套件 | `Assets/Editor/GameAgent/Tests/`（零 asmdef，沿用 `UIRecognize/Tests` 已验证方案）：纯函数单测（nodeId 生成、digest、裁剪、schema 校验、policy 匹配、帧编解码若走备选）+ PlayMode 集成（遮挡、`expectSeq` 过期、`stopClicking`、输入回读、拖拽滚动、`dryRun`、macro 失败即停、事件不漏、`wait` 四条件、超时、`GAME_PAUSED`、退出播放态 `BRIDGE_UNREACHABLE`）；**生命周期专项**：两种域重载配置各跑一遍进出播放态 | M1–M6 | 技术实现 §10.1 用例全绿 |
| T8.4 | 结构门禁 | CI 断言：`Assets/Editor/GameAgent/**` 之外无桥源文件；`Assembly-CSharp` 中无 `GameAgent` 类型引用；Scripting Define Symbols 无桥相关宏；打包机无 `Temp/game-agent/session.json` | T8.3 | 四条断言可执行 |

### 10.1 落地结果（已完成，未提交）

- **T8.1**：五级风险与双侧策略闸在 M6/M7 已落地并验收（`gmHiddenInManifest`、`registerRejectsGm`、external/debug 硬闸、deny 并集 / allowGm 与）；本轮补齐 `GameAgentPolicy.cs` 过期注释与纯函数单测。
- **T8.2**：
  - 网关 `RateLimiter` 由滑动窗口改为**令牌桶**（容量=突发上限、连续补充；30 req/s + 120 动作/min，超限 `POLICY_DENIED` + hint「放慢节奏」），mock 回归新增「1.1s 后令牌补回」断言。
  - 桥 `GameAgentObserve.RequestBudgetMs = 16.0`：`EnrichControls` 每 4 个控件查一次预算，超预算立即停止富化、未核验控件标 `rect: null`，快照返回 `partial: true` + `truncated{shown,total,more}`，且不进节流缓存；`GameAgentPump` 记录单请求耗时超预算诊断。网关渲染器已能透出 `truncated:` 行。
  - `GameAgentInput` 为射线专用 `PointerEventData` 建按 `EventSystem` 索引的复用池（`HasReachablePoint` / `TryRaycastFirst`），`RaycastResults` 与 `WorldCorners` 早有复用；click/drag 的带状态 `PointerEventData` 不进池。桥侧 `_ToID` 零使用。
- **T8.3**：
  - `Assets/Editor/GameAgent/Tests/GameAgentEngineeringTests.cs`（10 项）：五级风险、`RiskOf`、gm / external / debug 硬闸、策略文件缺失时 gm 仍拒、预算常量、`Truncated` 契约形状、两项预算降级路径单测。
  - 修正 2 项 M1 遗留过期单测（`observe` 已实现、`act` 暂停校验在管线第 6 步），全工程 EditMode **312 通过 / 5 失败**；5 项失败全部在无关包 `UIRecognize` / `UnitySkills`（既有基线，桥侧用例 100% 通过）。
  - §10.1 的 PlayMode 集成用例由 M2–M7 冒烟覆盖（遮挡、expectSeq、stopClicking、输入回读、拖拽滚动、dryRun、macro 失败即停、事件不漏、wait 四条件、超时、GAME_PAUSED、退出播放态 BRIDGE_UNREACHABLE），本轮复跑 M7 真实桥 38/38 全绿。
  - 生命周期专项 `M8LifecycleHarness.cs`：默认域重载 / 关闭域重载两种配置各跑一遍进出播放态，`bridgeUp` 与 `cleanExit` 全绿，设置已还原。
- **T8.4**：`Tools/game-mcp/scripts/structure-gate.mjs`（`npm run gate`），4/4 通过；扫描 1201 个 `.cs`，运行时程序集零引用、无桥编译宏、无 `session.json` 残留。
- **执行器**：`M8EditModeHarness.cs` 用 `TestRunnerApi`（本机 Unity 2022.3.62f3c1 的 `-runTests` 命令行未触发执行），`M8LifecycleHarness.cs` 验两种域重载。

### 10.2 M8 遗留

- 全工程 EditMode 的 5 项无关包失败属既有基线，未在本里程碑修（不在桥范围内）。
- 真实客户端（Claude Code / Codex）接入与「第二个 Agent 行为一致」仍留 M9 / P1；根 `CLAUDE.md`、`policy.json` 仍未落地。
- 单请求 16ms 预算降级路径已有纯函数单测，真实大控件量场景下的触发频率尚未做压测量化（P1）。

## 11. M9 增强（P1 / P2，2–4 人日）

| # | 任务 | 说明 | 依赖 | 验收 |
|---|---|---|---|---|
| T9.1 | 截图 | `GameAgentCapture.cs`：主线程发起 → 帧末抓取（`WaitForEndOfFrame` 协程或 `RenderTexture` + UI 相机重绘）→ 降采样 → JPEG → base64；`annotate` 画 nodeId 框；唯一天然异步的工具 | **前置 spike**：URP + `EditorApplication.update` 时序（技术实现 R5）；失败则长期标 `UNSUPPORTED` | 多模态客户端可核对布局；纯文本路径不受影响 |
| T9.2 | 操作录制 → 回放 | 把 Agent 成功走过的动作序列固化为脚本，Editor 内重放并在断言点校验（快照断言 + 事件断言） | M3–M6 | 无 Agent 参与下可重放 |
| T9.3 | 第二款游戏验证 | 只写 Pack，工具面 / 守则 / 网关零改动 | M6、M7 | 证明「换游戏零改动」 |

## 12. 关键路径、并行与提交策略

- **关键路径**：M0 → M1 → M2 → M3 → M4 → M5 → M6 → M8。M7 靠协议冻结 + mock 桥并行，不占关键路径。
- **可提前并行**：M0 的 S1–S4 可分给不同人同时验；T5.0（夹具窗口）可与 M2 并行；T2.6（映射表回填）随手做。
- **协议冻结是分水岭**：M0 出口必须产出 `gap-v1` 契约文件，之后桥与网关各自按契约推进，接口变更走「只增不改」。
- **提交策略**：继续在 `feature/mcp` 上按里程碑提交，一个里程碑一个可验收 commit（消息前缀 `feat(game-agent):`）；每完成一个里程碑回填技术实现文档对应章节（尤其 §4.2 映射表、§12 风险结论）；网关单独目录 `Tools/game-mcp/`（本仓库内，Q3）。
- **根 `CLAUDE.md` 由 `game-mcp init` 维护**（Q1）：M0–M6 期间**不手写**短桩（此时 `game_help` 尚不存在，写了会指向不存在的工具）；M7 的 T7.6 首次 `init` 时创建该文件并写入带标记块，之后只做幂等替换 / `--remove`。
- **不要做的事**：不改 `Global/Global.lua`、不改 `GenConfig` / 不重新生成 XLua wrap、不改 `UIWindowNames / UIConfig`（除 T5.0 夹具登记）、不包装 `UIUtil / UIManager` 业务函数、不新建 Lua 顶层目录、不为桥加编译宏或构建门禁（Editor 程序集结构性保证）、**不创建 / 不写 `AGENTS.md`**（Q1）。

## 13. 粗估工作量（单人、熟悉本工程）

| 阶段 | 估算（人日） | 备注 |
|---|---|---|
| M0 探针 | 0.5–1 | 含协议冻结 |
| M1 桥骨架 | 2.5–3.5 | 生命周期与清理占一半；因 S1 回退，手写 RFC6455 帧编解码 +0.5–1 |
| M2 观察 | 3–4 | nodeId 与裁剪最费时 |
| M3 动作 | 2–3 | |
| M4 事件与等待 | 1.5–2 | 实际用掉的部分主要在两处计划外：error 限流 / 射线熔断 / 泵兜底（坏预制体刷爆事件环 + 请求挂死），以及给 `state` 补 `transitioning` 让 stable 超时可诊断 |
| M5 动词 + 夹具 | 3–4 | 夹具窗口 1–1.5 |
| M6 Pack | 3–4 | |
| M7 网关 | 3–4 | 可并行，不计入关键路径时长 |
| M8 安全与工程化 | 2–3 | 测试占一半 |
| **P0 小计（M0–M6 + M7 最小）** | **约 17–23** | 含 S1 回退带来的手写 RFC6455（+0.5–1） |
| M9 增强 | 2–4 | P1 / P2 |
| **全量** | **约 22–31** | 估算，非承诺；实际受夹具与真实玩法接入影响 |

## 14. 已决策事项（Q1–Q6 定稿）

六项已全部拍板，计划按此执行；后续如需推翻，改本文并在两份文档同步。

| # | 事项 | 决策 | 落地影响 |
|---|---|---|---|
| Q1 | 网关 `init` 的短桩写到哪里 | **新建仓库根 `CLAUDE.md` 作为唯一短桩落点；不建、不写 `AGENTS.md`**（使用者在外部自行解决） | T7.6 只对根 `CLAUDE.md` 写带标记块；其他客户端只写 MCP 配置 + 输出可粘贴片段；`doctor` 检查根 `CLAUDE.md` 标记块；M0–M6 不手写短桩（见 §12） |
| Q2 | 是否允许新增 `DemoAgentFixture` 测试窗口 | **允许** | T5.0 照原计划执行：新增 `UI/Demo/DemoAgentFixture/` + prefab，并登记 `UIWindowNames.lua` / `UIConfig.lua`；这是 `UIWindowNames / UIConfig` 的**唯一**允许改动点（§12） |
| Q3 | 网关放仓库内还是独立仓库 | **放本仓库 `Tools/game-mcp/`**（版本与协议同步，稳定后再议拆分） | T7.1；`.gitignore` 补 `Tools/game-mcp/node_modules`、`dist`；协议契约文件落 `Tools/game-mcp/protocol/gap-v1.json` |
| Q4 | 首个端到端 Agent | **Claude Code**（本仓库已有 `.claude/` 与 `Assets/CLAUDE.md` 体系），第二个再接 Codex / WorkBuddy / Antigravity | M7 验收以 Claude Code 为准；其余客户端在 M9 / P1 补齐一致性验证 |
| Q5 | 协议冻结时机 | **M0 出口即冻结**（只增不改） | M7 可与 M2–M6 并行；T7.8 mock 桥按冻结契约实现；接口变更走「只增不改」并回填两份文档 |
| Q6 | Lua provider 落点 | **接受 `Assets/Main/LuaScripts/Util/GameAgent/`** | 不新建 Lua 顶层目录、不改 `Global/Global.lua`、懒加载；技术实现无需改动 |

### 14.1 决策引出的后续动作（已并入任务表）

- **根 `CLAUDE.md` 的创建时机**：由 T7.6 的首次 `game-mcp init` 创建（幂等、可 `--remove`）。在此之前不手写——否则短桩会指向尚不存在的 `game_help`。
- **`AGENTS.md` 边界**：网关任何子命令都**不创建、不修改** `AGENTS.md`；`doctor` 若发现其他客户端缺规则文件，只输出建议文本，不代写。
- **夹具窗口的隔离**：`DemoAgentFixture` 只从开发态入口打开（不进正式流程的窗口路由），避免污染现有 Demo 流程与自动化冒烟路径。

[PROTOCOL]: 变更时更新此头部，然后检查 Docs/CLAUDE.md 成员清单；范围变更（尤其是否扩展到 Player 构建 / 设备）需同步设计草案 §1.3、§9 决策表。
