# Docs/

> L2 | 父级: [../Assets/CLAUDE.md](../Assets/CLAUDE.md)

设计文档目录。存放功能设计与技术实现文档，不含代码。

文档采用**功能设计 / 技术实现成对**的组织方式：功能设计锁「做什么、交互如何、验收标准」，技术实现锁「现有代码约束、架构决策、数据模型、流水线、测试」。两者冲突时，功能范围以功能设计为准，实现方式以技术实现为准。这个分工让需求讨论与实现讨论不互相污染——改交互只动前者，换实现只动后者。

## 成员清单

cowart-recognize-ui-functional-design.md: 识图生成 UI 组件功能设计（Cowart 版，Web / tldraw 画布 + Harness Agent）。选中画布截图 → 视觉 LLM → 43 种封闭 stencil 白名单映射 → 原子落盘成可编辑线框。本工程的移植来源，非本工程实现。

cowart-recognize-ui-technical-design.md: 上者的技术实现文档。核心价值在流水线定义、噪声过滤阈值（面积 0.001 / 短边 8px / 上限 80）、错误码语义划分（`MalformedResponse` 与 `RecognitionEmpty` 不可混用）——这三组约束被 Unity 版原样继承。

game-agent-mcp-design.md: 游戏智能体协议（GAP v1）与 game-mcp 设计草案（契约与范围侧）。**仅支持 Unity Editor（Play 模式）**，不面向任何 Player 构建/真机/小游戏。游戏侧轻量桥 + Pack，无状态 MCP 网关，固定 13 工具面与统一操作守则；让 Claude Code / Codex / WorkBuddy / Antigravity 能识别当前界面与可操作项、操作 UI、读玩法数据、调自定义动作。决策表 D1–D13（含 D11 短桩单一落点根 `CLAUDE.md`、D12 网关同仓、D13 允许 `DemoAgentFixture` 夹具）。只写设计，不写代码。

game-agent-mcp-technical-design.md: 上者的技术实现文档（含 M0 实测结论：传输定为 `TcpListener` + 最小 RFC6455、窗口根名仍是窗口名、`Call<T>` 语义、`Temp` 会被清空等，见 §0.19；M1 实测：Editor 侧**不能用 LitJson**——微信小游戏包内置 `LitJson.dll` 与源码版撞名致 CS0433，桥改用自带 `GameAgentJson.cs`，见 §0.8；M2 实测：batchmode 须先切 `launcher.unity`、连接线程不能读 `EditorPrefs`、节流缓存不能存整条响应、组件表键是 gameObject id 而非 transform id、自带 JSON 会丢数字键、`CS["A.B.C"]` 取不到类型、Lua 5.3 十六进制字面量溢出，见 §0.20；M3 实测：只点 rect 中心点不到「全屏遮罩 + 居中面板」这类部分遮挡控件（改选点语义并让 observe 遮挡判定同源）、batchmode 分辨率固定 640x480 使验收用例失真、幂等重放同样不能沿用首次信封 id，见 §0.21；M4 实测：订阅 `EventId.OpenUI / CloseUI` 会静默丢事件（`EventManager:Broadcast` 在 CS 侧持有引用时不派发 Lua messenger，且 `Messenger` 监听表是弱键）故窗口开关改轮询 diff、一个坏预制体就能每帧抛异常把 512 条事件环刷爆（error 必须限流 + 射线要熔断 + 泵要兜底，否则请求挂死到超时）、`wait(until=stable)` 等不到收敛时光看 `flags.busy` 无从判断是谁（补 `state.transitioning` 并在 TIMEOUT message 里点名），见 §0.22）。§0 逐条核实现有代码约束并附行号（窗口根名经 `_ToID`/`SetName` 往返后仍是窗口名、组件表按 InstanceID、Find(int) 扩展、旧输入栈只能走 EventSystem 注入、GuideManager 为存根、Lua 顶层目录不可新增、无 WebSocket 服务端库、Editor 程序集边界）；落点为 C# `Assets/Editor/GameAgent/`（Editor 程序集，运行时零改动、无编译宏与构建门禁）+ Lua `LuaScripts/Util/GameAgent/` + 网关 `Tools/game-mcp/`（同仓，含 `protocol/gap-v1.json`）；C#→Lua 单向调用、事件拉取式、macro 由 Lua 出计划桥执行；传输定为 `TcpListener` + 最小 RFC6455（M0 实测：`HttpListener` 普通 HTTP 可用，但 `AcceptWebSocketAsync` 抛 `NotImplementedException`）；新增 `GAME_PAUSED`；测试夹具含新增 `DemoAgentFixture`；含桥接协议、nodeId 生成、动作管线、性能预算、UTF 测试门禁与 T1–T10 实施顺序。

game-agent-mcp-implementation-plan.md: 上两者的实施计划（**Q1–Q6 已全部拍板，见 §14 决策记录；M0 探针已完成，见 §2；M1 桥骨架已完成并通过端到端验收，见 §3；M2 观察已完成并通过端到端验收，见 §4；M3 动作（click 先行）已完成并通过端到端验收，见 §5；M4 事件与等待已完成并通过端到端验收，见 §6**）。M1 产出：`Assets/Editor/GameAgent/` 下 `WebSocketCodec / GameAgentServer / GameAgentPump / GameAgentProtocol / GameAgentSession / GameAgentLua / GameAgentMenu / GameAgentLog / GameAgentJson`，单测 `Tests/WebSocketCodecTests.cs`（77 项全绿），验收执行器 `Spikes/M1BridgeHarness.cs` + 外部冒烟 `Tools/game-mcp/scripts/bridge-smoke.mjs`（Node ≥ 22 零依赖）；未做：关闭域重载配置、`quitting` 单独验证。M2 产出：Lua provider `GameAgentMain.lua` + `Provider/{Json,NodeId,WindowProvider,Tree,KindMap,ControlProvider,Digest,Snapshot}.lua`、桥侧 `GameAgentObserve.cs`、验收 `Spikes/M2ObserveHarness.cs` + `Tools/game-mcp/scripts/observe-smoke.mjs`（第一轮 21 项 + 第二轮 2 项全绿，`m2-observe-verdict.json` 为 `pass: true`）；与原计划的偏差（补扫改 Lua 侧、rect/遮挡改桥侧、节流只缓存 result、`@alias` 留 M6）见 §4.2，遗留见 §4.3。M3 产出：桥侧 `GameAgentAct.cs`（act 分发 + 契约前置 7 步 + 回执延后一帧）、`GameAgentInput.cs`（选点 + 射线命中校验 + `ExecuteEvents` 派发 + direct 兜底）、`GameAgentPolicy.cs`（风险分级 + gm 闸 + `ProjectSettings/game-agent-policy.json` deny 规则），Lua 侧 `NodeIdOfInstance` / `DirectClick` 与测试钩子 `TestSetStopClicking` / `TestSetInteractable` / `TestSetRectSize`，验收 `Spikes/M3ActHarness.cs` + `Tools/game-mcp/scripts/act-smoke.mjs`（24 项全绿，`m3-act-verdict.json` 为 `pass: true`）；与原计划的偏差（click 增加选点语义与可选 `point`、observe 遮挡判定同步改多点、验收用例依赖设计分辨率）见 §5.2，遗留（`effects` 空数组、`input/set/drag`、`@alias`、审计限流）见 §5.3。 M4 产出：Lua 侧 `Provider/EventBuffer.lua`（512 条环形缓冲、窗口开关轮询 diff、toast 文本轮询、`Logger.LogError` 透传包装、`PushEvent`），桥侧 `GameAgentEvents.cs`（桥事件环 512 条 / 1MB / 单条 ≤4KB、Lua 增量拉取、`logMessageReceived` 并入、`events` 方法、`CollectSince / CollectEffects`）、`GameAgentWait.cs`（`stable / node / event / ms` 四条件逐帧判定、延迟响应、超时附快照、暂停即回 `GAME_PAUSED`），泵每帧顺序改为「先拉事件 → 再推进 act 延迟回执 → 再推进 wait」，验收 `Spikes/M4EventsHarness.cs` + `Tools/game-mcp/scripts/events-smoke.mjs`（26 项全绿，`m4-events-verdict.json` 为 `pass: true`；同轮复跑 M2 21+2 项与 M3 24 项回归均 `pass: true`）；与原计划的偏差（窗口开关不订阅事件、toast 读 `doTween/Text`、error 限流、射线熔断、泵兜底、`state.transitioning`、verdict 分 `messages` 与 `knownIssues`）见 §6.2，遗留（**`UIUtil.ShowTips` 因预制体缺 `doTween/Text` 节点全线不可用**、`input/set/drag`、`@alias`、审计限流）见 §6.3。冻结契约落 `Tools/game-mcp/protocol/gap-v1.json`；探针代码保留在 `Assets/Editor/GameAgent/Spikes/` + `LuaScripts/Util/GameAgent/GameAgentSpike.lua`（临时），报告写 `Logs/game-agent/spike-report.json`。§0 记录本轮新核实的环境事实（Editor 编译引用含 `AcceptWebSocketAsync`/`HttpListenerWebSocketContext`、`XLuaManager.cs:2125` 已有 `LuaFunction.Call<T>` 只取首返回值、Editor 下 Lua 走原始文件加载使懒加载成立、零 asmdef 测试方案已被 `UIRecognize/Tests/SmokeTest.cs` 验证、现有 Demo 夹具缺 input/toggle/slider/scroll 故补 `DemoAgentFixture`、仓库根原无 `CLAUDE.md`/`AGENTS.md`）；M0 探针 → 冻结协议 → M1 桥骨架 / M2 观察 / M3 动作 / M4 事件与等待 / M5 其余动词 / M6 Pack / M7 网关（mock 桥并行）/ M8 安全与工程化 / M9 增强；含任务表、验收判据与关键路径。定稿要点：短桩只写根 `CLAUDE.md`（不写 `AGENTS.md`）、网关放本仓库、首个 Agent 为 Claude Code、M0 出口冻结协议、provider 落 `Util/GameAgent/`。

unity-recognize-ui-functional-design.md: 识图标注功能设计。识别后不落盘 prefab/Lua。左栏原图绿框可点选、可拖动/缩放，右栏树拖拽改父子级。一次标注存成 Assets 下的 .uirecognize 项目文件，双击恢复原图、框、层级和选中项。

unity-recognize-ui-technical-design.md: 上者的技术设计。当前流程见 §13（包含关系建树、框的绘制矩形、拖拽改 parentId）。§1–§12 的生成 prefab/Lua 方案已废止，窗口不再调用。

unity-style-reference-generate-functional-design.md: 风格参考生图功能设计。识图窗口「模型」后增加「参考图」，弹出窗口带布局原图、一张风格参考图和当前树快照，生成组件布局不变、风格跟随参考图的新 UI 图。生成图可另存，「写回识别界面」则存成同目录新 png 并换到识图窗口，同时清空框。不替代 Tools/UI/生图。

unity-style-reference-generate-technical-design.md: 上者的技术实现。新窗口自持请求，打 OpenAI `/v1/images/edits`（两张 png + 提示词），不走 `EditorHttpPump`（全局单请求，关窗会掐掉别人）也不走 `IVisionProvider`。节点框是 0–1 归一化，进清单前换算成像素。Endpoint、Model、ApiKey 取生图配置；Protocol 只作闸，不换实现，非 OpenAI 拒绝发送。

unity-slice-ui-assets-functional-design.md: 切 UI 组件图片资源的功能设计。识图窗口增加「切图」，先按框切出组件，再逐张重绘成去掉边缘杂物和残留投影的资源。按组件会不会被拉伸决定九宫格或整图；阴影单独识别、单独切、单独重绘，宿主框裁剪时收紧。文字不提取。不改原图，不改 .uirecognize，不生成 prefab。只写设计，不写代码。

unity-slice-ui-assets-technical-design.md: 上者的技术实现。`ui-shadow` 加进 catalog 即进识别提示词。分组、收紧、文件名是纯函数，不改 `RecognizeNode`；`RecognizeTree.Contains` 是私有的，宿主关系改走 `parentId`。原图不可读，切图侧自己读源文件。重绘复用 `/v1/images/edits` 但只发一张切图，自有泵逐张排队，失败回退到切图原样。Sprite 与 RawImage 的导入设置分开写。

unity-hd-art-functional-design.md: 美术资源高清档位功能设计。资源分 SD / HD 两档，HD 是覆盖集（只放有高清版的资源）。手机包只带 SD，平板包内置 HD，小游戏单包在平板上运行时按需下载 HD。换图不改界面，按逻辑路径统一分发。只写设计，不写代码。

unity-hd-art-technical-design.md: 上者的技术实现。档位改写挂在 `Versions.GetActualPath` 之后的唯一出口，`OnReadAsset` 顺带登记 HD 索引；失败回退 SD 只在 `ResourceManager.LoadSprite` 改一处语义；新增 `gameres_hd` 清单，平板包内置、小游戏 CDN 按需下载；prefab 烘焙引用现存 9 处，改成路径加载，不做重绑机制。

STG/: 空目录（仅含 `.DS_Store`），用途待定。

Mahjong星牌_遗留问题与待办.md: 星牌已落地口径（自成一类、整张星牌面、只和星牌配对、星牌数需偶数）+ 遗留项（棋盘清空但牌槽非空的死局、Debug 单张替换的奇偶局限、Editor 实机验证、事件监听等小项）。

Mahjong连击倍率与星级结算_设计.md: 按 4 格牌槽现状重设计并已实现连击（无时间窗、连续消对数、撤销回退、判负清零）、倍率（1/2/3 连 ×1.0/×1.5/×2.0 + 4 连起每连 +40、单对封顶 600）与星级（base_total=开局对数×240、ratio 1.05/1.20/1.45、通关保底 1 星、100 关实测校准、mk_mahjong_stars 存档、胜利弹窗 3 星标）；暂不考虑模式/有相分支，仅预留 GM 开关 gm_mode_switch 默认 0；mahjong_config 追加 7 键已按官方链路导出，含代码落点与校验点。

mahjong-challenge-functional-design.md: 周期挑战模式功能重设计（已按此落地 v1：4 变体日历 + 独立存档 + 规则闸 + 挑战日历窗）。对齐现有 4 格牌槽/特殊牌/PlayerPrefs 存档，砍掉 CSV 运行时表、主题牌自动配对、限时与云同步；v1 为日历+当月补做+4 变体轮换+每日奖杯/月度全勤徽章+独立道具矩阵与星级质量条件，主线进度与库存严格隔离。

mahjong-challenge-technical-design.md: 挑战关卡程序化生成技术实现（已落地：2 张新表 + 11 个 config 键 + 生成器/存档/规则闸 + 离线门禁 verify.mjs + 挑战胜利界面）。日期+变体+版本 → FNV1a32/Xorshift32 纯整数跨平台 PRNG → 验证过的骨架+保格变换 → 构造性拆除序保证 100% 可解 → 24 候选按 pmDensity/开局可消对/零可消对带筛选；2 张新 xlsx + 11 个 config 键 + 离线门禁（365 天×4 变体）实现零周更与全玩家同盘。v1.1 增补：单局挑战计时（realtimeSinceStartup），榜单分 = 积分 + 时间奖励（标准用时 = 基准 + 每对秒数 × 对数，越早完成奖励越高，封顶），daily 记录保存最佳榜单分与对应用时；新增 MahjongChallengeWin 专属胜利弹窗展示榜单分构成/用时/星级/奖杯徽章/历史最佳，可再挑战一次或返回日历。

法则: 成员完整·一行一文件·父级链接·技术词前置

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
