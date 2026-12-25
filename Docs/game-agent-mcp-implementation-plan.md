# 游戏智能体协议（GAP v1）与 game-mcp 实施计划

> 对应设计：[game-agent-mcp-design.md](./game-agent-mcp-design.md)
> 对应技术实现：[game-agent-mcp-technical-design.md](./game-agent-mcp-technical-design.md)
> 状态：**只排计划，不写代码**。范围与词汇以设计草案为准，落点与代码约束以技术实现为准，本文只负责「先做什么、谁依赖谁、怎么算做完」。
> **运行环境：仅 Unity Editor（Play 模式）**。桥代码全部落 `Assets/Editor/`，运行时程序集零改动。

## 0. 计划基线：已核实的环境事实

本节是排期依据，开工前不必重查；与两份文档冲突时以本文的实测为准，并回填技术实现文档。

### 0.1 传输与进程

| 事实 | 依据 | 对计划的影响 |
|---|---|---|
| Editor 编译引用 `unity-4.8-api/System.dll`，其中含 `AcceptWebSocketAsync` / `HttpListenerWebSocketContext` | `Library/Bee/artifacts/*/Assembly-CSharp-Editor.rsp` | HttpListener + WS **编译期可用**，M0 只需做运行期 spike（技术实现 R1 降级为「实测项」） |
| 另有 `Facades/System.Net.WebSockets.dll`、`System.Net.Sockets.dll` | 同上 | 备选 TcpListener + RFC6455 具备编译条件 |
| Unity 2022.3.62f3c1 LTS；`apiCompatibilityLevel: 6`、`allowUnsafeCode: 1` | `ProjectSettings/ProjectVersion.txt`、`ProjectSettings.asset` | 桌面 Mono，无 IL2CPP 约束 |
| `Assets/Editor/` 下**无 asmdef** | 全工程 asmdef 清单 | 桥进 `Assembly-CSharp-Editor`，天然不进 Player 包（技术实现 §0.17 成立） |
| 已有编辑器泵先例 | `Assets/Editor/UIRecognize/Provider/EditorHttpPump.cs:33-42` | 生命周期钩子写法可直接照抄 |

### 0.2 C# ↔ Lua 调用面（桥只用这些）

| 能力 | 位置 | 备注 |
|---|---|---|
| `XLuaManager.Env`（`LuaEnv`） | `Assets/Main/Scripts/XLua/XLuaManager.cs:104` | 桥经 `GameEntry.Lua.Env` 取；`GameEntry.Lua` 在 `Framework/GameEntry.cs:48` |
| `LuaEnv.Global`（`LuaTable`） | `Assets/Main/Scripts/3rdParty/XLua/Src/LuaEnv.cs:218` | 取全局表 `GameAgent` |
| `LuaTable.Get<T>(object key)` / `GetInPath<T>(string path)` | `LuaTable.cs:318` / `:135` | 取函数用 `GetInPath<LuaFunction>("GameAgent.Observe")` |
| `LuaFunction.Call<T>(params object[])` | `XLuaManager.cs:2125`（工程自带 partial 扩展，`#if true`） | **只取第一个返回值；无返回值返回 `default`**——Lua 侧必须恰好返回一个 JSON 字符串 |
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

> **待回填**：技术实现 §4.2 的「组件类 → kind」表缺 `UIToggle`、`UITMPInput`、`UITMPDropdown`、`UIUnlimitedScrollView`、`UIScrollViewExclusive`、`UIText`。M2 开工时一并补齐（见 T2.6）。

### 0.6 测试与环境

- `com.unity.test-framework: 1.1.33`、`com.unity.ugui: 1.0.0`、`com.unity.textmeshpro: 3.0.9`（`Packages/manifest.json`）。
- **零 asmdef 测试方案已被验证**：`Assets/Editor/UIRecognize/Tests/SmokeTest.cs` 证明 `Assembly-CSharp-Editor` 能被 Test Runner 收集并执行 NUnit。→ 桥测试直接放 `Assets/Editor/GameAgent/Tests/`，不必建 asmdef。
- 现有夹具：`UI/Demo/{DemoLoading,DemoMain,DemoQuick,DemoSecond}` + `UI/UICommonMessageBar`（prefab 在 `Assets/Main/Prefabs/UI/Demo/`），窗口名与路由登记在 `UI/Config/UIWindowNames.lua:15-21`、`UI/Config/UIConfig.lua`。
- **夹具缺口**：四个 Demo 视图只用了 `UIImage / UITextMeshProUGUIEx / UIButton`（`DemoMainView.lua:16-19`、`DemoQuickView.lua:16-20`、`DemoSecondView.lua:16-19`）——**没有** input / toggle / slider / dropdown / scroll / 长列表 / 同名兄弟节点。M5 的动词验收必须先补夹具（见 T5.0）。
- 菜单惯例为 `Tools/...`（`Tools/UI/识图生成 UI`、`Tools/Create New Scene In Root`）→ 桥菜单用 `Tools/Game Agent/...`；开关走 `EditorPrefs`（先例 `UIRecognize.HttpLog`）。
- 网关环境：本机 Node **v22.23.4** / npm 10.9.9（要求 ≥ 18）。仓库**无 `Tools/` 目录**；`.gitignore` 已忽略 `/Temp/`、`/Logs/`（`session.json` 与审计日志不入库），未忽略 `Tools/`——建网关时需补 `Tools/game-mcp/node_modules`、`dist`。
- **仓库根没有 `CLAUDE.md` / `AGENTS.md`**（只有 `Assets/CLAUDE.md`、`Docs/CLAUDE.md`、`.claude/settings.local.json`）→ 网关 `init` 的短桩落点需拍板（见 §7 待确认）。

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

## 2. M0 探针（前置，0.5–1 人日）

目的：在写任何正式代码前，把「可能推翻架构」的四个假设各花半天验掉。**每条都有明确的失败回退**，不通过就不进 M1。

| # | 探针 | 做法 | 通过判据 | 失败回退 |
|---|---|---|---|---|
| S1 | HttpListener + WS 服务端在 Editor Mono 下可用 | Editor 程序集起 `HttpListener`（前缀 `http://127.0.0.1:43110/game-agent/`），`AcceptWebSocketAsync` 升级，Node 脚本发一条文本帧并收一条 | 握手成功、文本帧双向通、`ping/pong` 正常 | 退回 `TcpListener` + 最小 RFC6455（握手 / 帧编解码 / 掩码 / 分片 / ping-pong / close），接口层保持不变 |
| S2 | Editor 程序集调 XLua 的实际行为 | 播放态下 `GameEntry.Lua.Env.Global.GetInPath<LuaFunction>("...")` + `Call<string>("...")`，验证：单返回值、无返回值、参数为 `string`、Lua 抛错时的异常类型 | 返回值与异常行为符合 §0.2 预期 | 若 `Call<T>` 行为不符，改用 `LuaFunction.Func<string,string>` / 自建栈封装（`Assets/Main/Scripts/XLua/Support/LuaFunction.cs` 已有先例） |
| S3 | Lua 懒加载命中 | 播放态执行 `require "Util.GameAgent.GameAgentMain"`（先放一个只返回 `{}` 的桩文件） | 无需登记即可加载，`package.loaded` 复用生效 | 若加载器路径不符，改为桥侧 `SafeDoString` 显式 require 一次 |
| S4 | 组件 `transform` 回溯路径 | 遍历 `DemoMain` 的 `view.components`，从组件 `transform` 回溯到 `window.View.gameObject` 拼路径 | `Content/QuickBtn` 等路径稳定、与 `AddComponent` 入参一致 | 若组件不在窗口根子树内（技术实现 R2），改为「窗口根 `GetComponentsInChildren` 全扫 + 组件表只作语义补充」 |

附带记录（不阻塞，但顺手做）：`EditorApplication.update` 在**默认域重载**与**关闭域重载**两种 Enter Play Mode Options 配置下的触发时序（技术实现 R8），供 M1 写钩子。

**M0 出口**：一份 spike 结论（可直接回填技术实现 §12 的 R1 / R2 / R8），以及**冻结的桥协议**——method 表、错误码、`Snapshot` / `Receipt` 的字段清单，落成 `Tools/game-mcp/protocol/gap-v1.json`（或等价契约文件）。协议冻结是 M7 能并行的前提。

## 3. M1 桥骨架（2–3 人日）

目标：能握手、能发现、生命周期干净。**不做任何 UI 能力**。

| # | 任务 | 产出 | 依赖 | 验收 |
|---|---|---|---|---|
| T1.1 | 菜单与开关 | `Assets/Editor/GameAgent/GameAgentMenu.cs`：`Tools/Game Agent/启用`（`EditorPrefs`，默认关）、`查看端口与会话`、`允许 gm.*`、`导出 manifest 快照` | — | 菜单可开关；默认关闭时不监听端口 |
| T1.2 | 主线程泵 | `GameAgentPump.cs`：`EditorApplication.update` 泵 + `playModeStateChanged` / `AssemblyReloadEvents.beforeAssemblyReload` / `afterAssemblyReload` / `EditorApplication.quitting`；`ConcurrentQueue<Request>` FIFO；`deadlineMs` 过期即回 `TIMEOUT` 不执行；`requestId` 幂等缓存（TTL 30s / 256 条） | S1、S2 | 暂停时只读方法仍可执行、动作方法回 `GAME_PAUSED` |
| T1.3 | 传输 | `GameAgentServer.cs`：单连接（第二个连接回 `BRIDGE_BUSY`）、文本帧、单帧 ≤ 1MB、单消息 ≤ 8MB、`NoDelay`、token 鉴权、10s 无消息断开 | S1 | 超限回 close 1009；断线后端口释放 |
| T1.4 | 会话文件 | `GameAgentSession.cs`：端口 43110 起 +20 退避；写 `<工程>/Temp/game-agent/session.json`（600 权限，字段含 `pid/port/token/gameId/projectPath/mode/startedAt/gapVersion/allowGm`）；四种清理时机（退出播放态 / `beforeAssemblyReload` / `quitting` / 下次启动判陈旧） | T1.2 | 退出播放态后文件消失、端口关闭；两种域重载配置都测 |
| T1.5 | 协议层 | `GameAgentProtocol.cs`：JSON-RPC 精简版编解码（LitJson）、method 分发、GAP 错误码 → JSON-RPC 三类码映射（`-32602` / `-32000` / `-32001`）、`error.data` 带 `code / hint / snapshot` | M0 冻结协议 | `hello` / `ping` 往返正常；`gapVersion` 不匹配有明确错误 |
| T1.6 | Lua 桥接封装 | `GameAgentLua.cs`：`GameEntry.Lua.Env` 取表、函数缓存、`Call<string>` 统一包装（异常 → `GAME_ERROR`，traceback 截断 ≤ 1KB） | S2、S3 | Lua 未就绪时回 `BRIDGE_UNREACHABLE`，不抛未捕获异常 |

**M1 验收（整体）**：Node 脚本能完成 `hello` + `ping`；关闭桥开关 / 退出播放态 / 域重载 / 退出 Editor 四种情况下端口关闭且 `session.json` 清理干净。

## 4. M2 观察（只读，3–4 人日）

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

## 5. M3 动作（click 先行，2–3 人日）

| # | 任务 | 产出 | 依赖 | 验收 |
|---|---|---|---|---|
| T3.1 | 统一前置管线 | 解析目标 → 存在性（`NODE_NOT_FOUND`）→ 可见性（`NODE_NOT_VISIBLE`）→ 可用性（`NODE_DISABLED`，含 `stopClicking`）→ `expectSeq`（`NODE_STALE` + 最新 screen 快照）→ 策略（`POLICY_DENIED`）→ `isPaused`（`GAME_PAUSED`）→ `dryRun` | T2.8 | 每一步的失败码与 hint 正确；`dryRun` 只校验不执行 |
| T3.2 | click 注入 | `GameAgentInput.cs`：`RectTransform` 中心 → Canvas 相机投影 → `PointerEventData` → `EventSystem.RaycastAll` 命中校验（首个结果非目标或其子节点 → `NODE_OCCLUDED`，回执附遮挡者）→ `ExecuteEvents` 依次 `pointerEnter / pointerDown / pointerUp / pointerClick / pointerExit`；无原生 `Button` 时按 handler 接口派发；仍无响应走 `direct` 兜底（`UIButton:Click()` / `onClick.Invoke()`）并标 `bypassUi: true` | T3.1 | 「打开 DemoQuick → 点 Mask 关闭 → 回到 DemoMain」全链路成功 |
| T3.3 | 回执组装 | `effects`（到下一帧泵为止进入事件环的 `window.opened/closed / toast / error / flow.changed`，去重截断 10 条）、`state` level-0 摘要、`digestBefore / digestAfter`、`atSeq`、`elapsedMs`、`risk`、`bypassUi`、`dryRun` | T3.2、T4（effects 依赖事件环，M3 可先给空数组） | 每步动作都有可复核回执 |
| T3.4 | 幂等与并发 | `requestId` 幂等（重复返回首次回执 + `replayed: true`）；命令串行执行；`expectSeq` 语义落地 | T1.2 | 两个 Agent 同时点同一按钮不产生竞态 |

**M3 验收（整体）**：遮挡返回 `NODE_OCCLUDED` 不穿透；置灰 / 连点保护返回 `NODE_DISABLED`；`expectSeq` 过期返回 `NODE_STALE`；Editor 暂停时动作回 `GAME_PAUSED` 而只读仍可用。

## 6. M4 事件与等待（1.5–2 人日）

| # | 任务 | 产出 | 依赖 | 验收 |
|---|---|---|---|---|
| T4.1 | Lua 事件缓冲 | `Provider/EventBuffer.lua`：512 条环形缓冲 `{ lseq, t, type, data }`；订阅 `EventId.OpenUI / CloseUI / BeforeCloseUI`、Lua `Logger.LogError`、Pack `PushEvent`；`toast` 不改 `UIUtil`，改为命中 `UICommonMessageBar` 时读 `Panel/msgItem1 / msgItem2` 文本 | T2.1 | 开关窗口、报错、toast 都能进缓冲 |
| T4.2 | 桥侧拉取与 seq | `GameAgentPump` 每帧（及每次 `observe / events` 前）调 `GameAgent.DrainEvents(lastLseq)`，映射为**桥统一分配的全局 `seq`** 并入桥事件环（512 条 / 1MB / 单条 ≤ 4KB）；`Application.logMessageReceived` 的 Error / Exception 并入 `error` 类型 | T4.1 | `observe` 的 `seq` ≥ 已发生事件；`events.since` 游标不漏事件 |
| T4.3 | `events` | 桥方法 `events`（`since / type / limit`）→ `{ events, lastSeq }` | T4.2 | 连续拉取不重不漏 |
| T4.4 | `wait` | `stable`（连续 150ms digest 未变且 `flags.busy == false`）、`node`（`visible / enabled / gone`）、`event`（基于桥事件环游标）、`ms`（硬上限 5000ms）；`timeoutMs` 默认 5000 / 上限 60000；超时回 `TIMEOUT` + 当前 `state`；暂停时立即回 `GAME_PAUSED` 不空等 | T4.2、T2.7 | 四种条件各自收敛或超时；超时必带快照摘要 |

## 7. M5 其余动词 + 测试夹具（3–4 人日）

| # | 任务 | 产出 | 依赖 | 验收 |
|---|---|---|---|---|
| T5.0 | **补测试夹具窗口** | 新增 `Assets/Main/LuaScripts/UI/Demo/DemoAgentFixture/`（`Config.lua` + `View.lua`）+ `Assets/Main/Prefabs/UI/Demo/DemoAgentFixture.prefab`，并登记 `UIWindowNames.lua` / `UIConfig.lua`；覆盖：输入框、Toggle、Slider、Dropdown、ScrollRect、长列表（含虚拟列表）、同名兄弟节点、置灰按钮、长按按钮 | M2 | 夹具只在开发态入口打开，不影响现有 Demo 流程；`observe(window)` 能完整列出各类控件 |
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

## 9. M7 网关 game-mcp（3–4 人日，可与 M2–M6 并行）

| # | 任务 | 产出 | 依赖 | 验收 |
|---|---|---|---|---|
| T7.1 | 工程骨架 | `Tools/game-mcp/`：Node ≥ 18（实测 v22）、TypeScript、`@modelcontextprotocol/sdk`、打包单文件 `dist/game-mcp.js`；`.gitignore` 补 `node_modules` / `dist` | M0 冻结协议 | `node dist/game-mcp.js` 可启动 |
| T7.2 | 桥客户端 | `src/bridge/*`：读 `session.json`、按 `projectPath` 匹配、`GAME_AGENT_SESSION=<pid>` 覆盖、多候选报 `BRIDGE_BUSY` 列 pid；WS 连接、`hello` 握手、重连、5s `ping`、请求超时 | T7.1 | 桥未起时回 `BRIDGE_UNREACHABLE` 且不挂起 |
| T7.3 | 13 工具 | `src/tools/*`：`game_help / manifest / describe / observe / query / events / screenshot / wait / click / input / set / drag / invoke`；参数 schema 固定；`expectSeq` / `dryRun` 透传 | T7.2 | 工具面恒定 13 个，与设计草案 §5.1 一致 |
| T7.4 | 渲染器 | `src/render/*`：紧凑文本（头部 `flow/state + seq + flags(含 paused)`、窗口列表、控件行 ≤ 120 字符、`hints` 段、`gameplay` 单行 JSON）+ `structuredContent` 双通道；按 token 预算（`screen` ≈ 800）分级丢弃（label 细节 → 次要控件 → 非 primary gameplay），必须保留 `truncated` 与 `more`；错误结果 `isError: true`，首行 `✗ <code> <message>`、次行 `hint` | T7.3 | 纯文本客户端仅靠 text 即可完成任务 |
| T7.5 | 策略与审计 | `src/policy/*`：`policy.json` + 桥侧 `GameAgent.Policy()` 双侧校验（桥为准）；`denyActions / denyRisk / denyNodes / allowGm / requireConfirmRisk / maxStepsPerMinute`；命中 `requireConfirmRisk` 时**不自动拒绝**而是回 `POLICY_DENIED` + hint「需用户确认后带 `confirm: true` 重试」（`confirm` 不进桥协议）；审计写 `Logs/game-agent/<日期>.jsonl` | T7.3 | `external` / `irreversible` 未确认被拒；审计可还原一次完整操作链 |
| T7.6 | `init` / `doctor` | `bin/game-mcp`：`init [--agent claude-code\|codex\|workbuddy\|antigravity\|generic\|all]` 幂等写 MCP 配置 + 带标记短桩块（`<!-- game-agent:begin/end -->`，可 `--remove`）；`doctor` 检查 Play 状态、`session.json`、端口 / token、`hello`、`gapVersion`、策略文件、各客户端配置路径，输出可执行修复建议 | T7.2 | 重复 `init` 幂等；`doctor` 在「没进 Play」时明确提示先进入 Play |
| T7.7 | 守则文本 | 12 条守则 + 反模式，单一真源，三层送达（server instructions / `game_help` / 仓库短桩） | T7.3 | 守则文本只存一份，三处同源 |
| T7.8 | mock 桥（并行用） | 一个 Node 侧 mock 桥，按冻结协议回假快照 / 回执 | M0 冻结协议 | 网关在桥未完成时也能跑协议回归 |

**M7 验收（整体）**：Claude Code 端到端跑通设计草案 P0 的四条验收；同一任务在第二个 Agent 上行为一致（回执结构、错误码、守则生效）。

## 10. M8 安全与工程化（2–3 人日）

| # | 任务 | 产出 | 依赖 | 验收 |
|---|---|---|---|---|
| T8.1 | 风险分级与策略闸 | 五级 `safe / state_changing / irreversible / external / debug`；`external` 与 `gm.*` 默认拒绝；桥二次校验；`gm` 开关只走 Editor 菜单 / `EditorPrefs`（**不从网络侧设置**） | T6.1、T7.5 | 未开 `allowGm` 时 `gm.*` 在 manifest 里不可见也不可调 |
| T8.2 | 限流与预算 | 令牌桶 30 req/s、120 动作/min（超限 `POLICY_DENIED` + hint「放慢节奏」）；单请求主线程预算 ≤ 16ms，超时降级返回 partial + `truncated`；预分配 `PointerEventData` 与 results 列表复用；**桥自身不使用 `_ToID` 驻留**（避免污染驻留表） | T1.2 | 压测下 Editor 不卡；超预算走降级而非硬等 |
| T8.3 | 测试套件 | `Assets/Editor/GameAgent/Tests/`（零 asmdef，沿用 `UIRecognize/Tests` 已验证方案）：纯函数单测（nodeId 生成、digest、裁剪、schema 校验、policy 匹配、帧编解码若走备选）+ PlayMode 集成（遮挡、`expectSeq` 过期、`stopClicking`、输入回读、拖拽滚动、`dryRun`、macro 失败即停、事件不漏、`wait` 四条件、超时、`GAME_PAUSED`、退出播放态 `BRIDGE_UNREACHABLE`）；**生命周期专项**：两种域重载配置各跑一遍进出播放态 | M1–M6 | 技术实现 §10.1 用例全绿 |
| T8.4 | 结构门禁 | CI 断言：`Assets/Editor/GameAgent/**` 之外无桥源文件；`Assembly-CSharp` 中无 `GameAgent` 类型引用；Scripting Define Symbols 无桥相关宏；打包机无 `Temp/game-agent/session.json` | T8.3 | 四条断言可执行 |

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
- **提交策略**：继续在 `feature/mcp` 上按里程碑提交，一个里程碑一个可验收 commit（消息前缀 `feat(game-agent):`）；每完成一个里程碑回填技术实现文档对应章节（尤其 §4.2 映射表、§12 风险结论）；网关单独目录 `Tools/game-mcp/`。
- **不要做的事**：不改 `Global/Global.lua`、不改 `GenConfig` / 不重新生成 XLua wrap、不改 `UIWindowNames / UIConfig`（除 T5.0 夹具登记）、不包装 `UIUtil / UIManager` 业务函数、不新建 Lua 顶层目录、不为桥加编译宏或构建门禁（Editor 程序集结构性保证）。

## 13. 粗估工作量（单人、熟悉本工程）

| 阶段 | 估算（人日） | 备注 |
|---|---|---|
| M0 探针 | 0.5–1 | 含协议冻结 |
| M1 桥骨架 | 2–3 | 生命周期与清理占一半 |
| M2 观察 | 3–4 | nodeId 与裁剪最费时 |
| M3 动作 | 2–3 | |
| M4 事件与等待 | 1.5–2 | |
| M5 动词 + 夹具 | 3–4 | 夹具窗口 1–1.5 |
| M6 Pack | 3–4 | |
| M7 网关 | 3–4 | 可并行，不计入关键路径时长 |
| M8 安全与工程化 | 2–3 | 测试占一半 |
| **P0 小计（M0–M6 + M7 最小）** | **约 16–22** | |
| M9 增强 | 2–4 | P1 / P2 |
| **全量** | **约 21–30** | 估算，非承诺；实际受夹具与真实玩法接入影响 |

## 14. 待确认事项

| # | 事项 | 建议 |
|---|---|---|
| Q1 | 仓库根没有 `CLAUDE.md` / `AGENTS.md`，网关 `init` 的短桩写到哪里 | 建议新建根 `AGENTS.md`（Codex / 通用）与根 `CLAUDE.md`（Claude Code），各写 3–5 行带标记短桩；或首版只写 MCP 配置、短桩手工贴 |
| Q2 | 是否允许新增 `DemoAgentFixture` 测试窗口（会动 `UIWindowNames` / `UIConfig` 并新增 prefab） | 建议允许——没有它，M5 的 input / set / drag 无法验收 |
| Q3 | 网关放仓库内 `Tools/game-mcp/` 还是独立仓库 | 建议先放仓库内（版本与协议同步），稳定后再拆 |
| Q4 | 首个端到端 Agent 选哪个 | 建议 Claude Code（本仓库已有 `.claude/` 与 `Assets/CLAUDE.md` 体系），第二个再接 Codex / WorkBuddy / Antigravity |
| Q5 | M0 之后是否先冻结协议再并行，还是等桥跑通再定 | 建议 M0 出口即冻结（只增不改），否则网关无法并行 |
| Q6 | 是否接受 Lua provider 落 `Util/GameAgent/`（`Util` = 业务工具类，可热更） | 技术实现已如此定；确认后不需改 |

[PROTOCOL]: 变更时更新此头部，然后检查 Docs/CLAUDE.md 成员清单；范围变更（尤其是否扩展到 Player 构建 / 设备）需同步设计草案 §1.3、§9 决策表。
