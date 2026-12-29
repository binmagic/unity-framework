# 游戏智能体协议（GAP v1）与 game-mcp 设计草案

> 状态：草案（只写设计，不写代码）。本文锁契约与范围；实现落点、现有代码约束与实施顺序见对应技术实现文档。
> 对应技术实现：[game-agent-mcp-technical-design.md](./game-agent-mcp-technical-design.md)
> 范围：让 Claude Code、Codex、WorkBuddy、Antigravity 等支持 MCP 的智能体，能识别游戏当前状态与可操作项、操作 UI、读取玩法数据、调用各游戏自定义的查询与动作。
> **运行环境：仅 Unity Editor（Play 模式）**。不面向任何 Player 构建（真机、PC 独立包、WebGL / 微信小游戏）。

## 0. 一句话

游戏侧只实现一份轻量**桥接 + 语义包（Game Pack）**；中间是一个**无状态的 MCP 网关（game-mcp）**；Agent 侧拿到的是一套**固定的工具面 + 一份统一操作守则**。换游戏只写 Pack，换 Agent 只换配置。

## 1. 问题与目标

### 1.1 现状痛点

- Agent 只有代码上下文，看不见运行中的游戏：当前停在哪个界面、有哪些按钮能点、点了会发生什么。
- 各游戏 UI 形态、玩法状态、可执行操作都不一样；各 Agent 客户端的 MCP 配置、传输、支持的能力也不一样。
- 如果每个按钮、每个玩法都做一个 MCP tool → 工具爆炸、上下文膨胀、换一个游戏全部重来。

### 1.2 目标

1. **识别游戏逻辑**：当前场景/流程状态、窗口栈、可操作控件清单、玩法摘要、引导与阻断提示。
2. **操作 UI**：点击、输入、开关/滑条、拖拽；走玩家真实事件通路，结果可验证、可追溯。
3. **承载玩法**：读玩法状态的 Query；执行玩法动作的 Action（含组合宏）；每个游戏可声明自定义项。
4. **跨 Agent 通用**：同一套工具面、同一份守则、同一套兜底输出，不依赖某个客户端的专属能力。
5. **可控**：风险分级、策略闸、审计日志。
6. **只在 Editor 里存在**：桥是编辑器工具，随工程走、不进任何 Player 构建；Agent 面对的是「开发中的游戏」，不是发布产物。

### 1.3 非目标

- **不支持任何 Player 构建**：真机（Android / iOS）、PC 独立包、WebGL / 微信小游戏一律不接；桥只存在于 Unity Editor 的 Play 模式。
- 不是「AI 自动通关 / 外挂」；不面向线上正式服。
- 不做纯视觉方案（截图识别像素找按钮）——文本结构优先，截图只作可选增强。
- 不替代单元测试；不暴露任意反射 / 执行任意 Lua 的入口。
- 不改游戏业务逻辑：桥接是旁挂层，只读取既有管理器状态、沿用既有输入事件。
- 不做 Edit 模式（未进入 Play）的静态分析；首版只服务 Play 模式（可作为后续可选项）。

## 2. 总体架构：一个契约，三层分离

```
┌──────────── Agent 侧（可并存，任选其一接入） ─────────────┐
│  Claude Code · Codex · WorkBuddy · Antigravity · 其他       │
│  ① 仓库短桩（指向 game_help）  ② MCP 工具面（唯一必需通道）   │
└───────────────────────────┬───────────────────────────────┘
                            │ MCP：stdio 或 Streamable HTTP
                     ┌──────▼───────┐
                     │  game-mcp    │ 无状态网关：工具定义 · 输出裁剪/双通道
                     │              │ 会话发现 · 多端兼容 · 策略前置校验
                     └──────┬───────┘
                            │ Bridge 协议：WebSocket，127.0.0.1 + 随机 token
              ┌─────────────▼──────────────────────────────┐
              │  GameAgentBridge（Unity Editor 内，仅 Play 模式）│
              │   ├ Editor 程序集 + EditorApplication.update 泵 │
              │   ├ 命令队列（串行执行，唯一事实来源）           │
              │   ├ 自动能力：UI 扫描 · 事件注入 · 事件环 · 截图 │
              │   └ Game Pack：query · action · macro · alias │
              └─────────────┬──────────────────────────────┘
                            │ 单向调用 C# → Lua（旁挂读取，不改业务）
   UIManager 窗口栈 · UIWindowNames/UIConfig · GuideManager · FSMachine · DataCenter · DataTable
```

| 层 | 是什么 | 不是什么 |
|---|---|---|
| 契约 **GAP v1** | 与引擎、客户端无关的词汇表与规则：Node / Snapshot / Action / Query / Event / Receipt / 错误码 / 守则 | 不是某个库，不是代码接口 |
| 桥 **GameAgentBridge** | Editor 内唯一的**有状态**组件：扫描界面、执行动作、登记 Pack、缓存快照与事件；代码全在 `Assets/Editor/`，运行时程序集零改动 | 不承载 Agent 策略，不硬编码任何游戏玩法，不进任何 Player 构建 |
| 网关 **game-mcp** | 唯一的**无状态**适配层：固定工具面、裁剪渲染、会话路由、策略前置拦截 | 不保存会话状态，不持有游戏数据 |

由此推出的性质：

- **多 Agent 并存**：网关无状态 → 每个 Agent 各起一个进程也安全，命令统一进桥里的队列串行执行，无并发竞态。
- **换游戏零改动**：工具面固定，游戏能力走 Pack 注册表动态发现（`game_manifest` / `game_describe`）。
- **换 Agent 零改动**：只换「怎么告诉这个客户端有个 MCP 可连」的配置适配器（§7.3）。
- **只在 Editor**：桥不参与编译进包，因此不需要编译宏、IL2CPP 裁剪白名单、发布构建门禁这一整套；风险面只剩「本机端口 + 正在运行的游戏」。

## 3. GAP v1：词汇与模型

### 3.1 标识体系（三级）

| 标识 | 形式 | 例 | 说明 |
|---|---|---|---|
| **nodeId**（物理） | `<窗口名>#<prefab 节点路径>`，动态项追加 `[键]` | `Main#Panel/BtnShop`、`Shop#List/Item[3]` | 由 UGUI 层级自动生成；同一构建内稳定、可读、可回溯到 prefab |
| **alias**（语义，可选） | `@<名字>` | `@nav.shop`、`@dialog.confirm` | Pack 声明的别名 → nodeId。macro / playbook 只用别名，UI 改名只改别名表 |
| **id**（能力） | `<命名空间>.<名字>` | `ui.click`、`shop.buy`、`player.summary` | 保留命名空间：`ui.*` `core.*` `gm.*`；游戏自定义不得占用保留前缀 |

动作参数里传 nodeId 或 `@alias` 都可以；回执与快照始终回报解析后的真实 nodeId。

### 3.2 Control（可操作控件）

观察结果的最小单位，只描述**玩家看得见、点得到**的东西：

| 字段 | 说明 |
|---|---|
| `id` | nodeId；有别名时附 `alias` |
| `kind` | `button / tab / toggle / slider / input / list / cell / scroll / label(只读) / custom:<x>` |
| `label` | 玩家可见文本（本地化后的当前值）；图标按钮无文本时可由 Pack 补 `hint` |
| `state` | `visible / enabled / selected / checked / editable / focus` 六个布尔 |
| `actions` | 该控件支持的核心动作，如 `["ui.click"]`、`["ui.input","ui.clear"]` |
| `rect` | 归一化 `[x, y, w, h]`（0–1，当前画布），仅用于高亮、截图标注与兜底，**不是点击依据** |
| `window` / `layer` | 所属窗口与 UI 层级（Scene→…→TopCanvas） |
| `cell` | 列表单元时带 `{list, index, key}`（key 为业务键，如道具 id） |
| `value` | 输入框内容 / 开关值 / 滑条值 / 进度 |
| `tags` | 业务语义标签，如 `["nav","shop"]`；Pack 或别名声明 |
| `hint` | 一句话用途说明（来自 Pack 的 alias 注解或 prefab 注释，可选） |

生成规则：自动扫描只收录「有交互行为」的对象（Button、Toggle、Slider、InputField、ScrollRect、挂了 PointerClick 的自定义组件、列表单元），装饰图、纯文本不进入控件清单（需要时用 `view=tree` 看全量）。

### 3.3 Snapshot（观察快照）

```
Snapshot {
  schema: "gap/1", game: { id, title, version },
  session: { id, mode: "editor", paused, readOnly },   // 固定 editor；paused = Editor 播放暂停中
  seq, timeMs, digest,             // seq 单调递增；digest 为状态指纹
  scene:   { unity: "launcher" },                           // 引擎场景（弱信息）
  flow:    { state: "Lobby", sinceSeq, machine }            // 业务流程状态（强信息）
  windows: [ { id, title, layer, modal, focus, closable } ] // 当前打开窗口栈，自顶向下
  controls:[ Control ... ]          // 当前可操作项（默认只含「玩家此刻点得到」的）
  gameplay:{ ... }                  // 玩法摘要（Pack 的 summary provider）
  hints:   [ { kind: "guide"|"blocking"|"notice", text, target? } ]
  flags:   { busy, inTransition, needsLogin, offline }
  truncated?: { more: <cursor>, shown, total }              // 超限截断提示
}
```

- **flow 是主坐标**：`scene` 回答「Unity 在哪」，`flow` 回答「玩家在哪一步」（来自 FSMachine 业务状态机或 Pack 的 stateMapping）。两者都可能为空，不假定必有。
- **controls 只列此刻点得到的**：`visible && enabled`，且未被更高层 modal 遮罩覆盖。被引导层锁住 / 被弹窗挡住时，对应控件不出现，`hints` 里给出「现在该点哪 / 为什么不能点」。
- **观察视图**（`game_observe.view`）分级披露，控制 token：

| view | 内容 | 典型用途 |
|---|---|---|
| `screen`（默认） | flow + windows + controls（仅可操作项，最多 40 条）+ gameplay 摘要 + hints | 「当前在哪、有哪些按钮」 |
| `window` | 指定窗口的完整控件（含只读 label、禁用项及禁用原因） | 表单、详情页 |
| `node` | 单个控件全字段 + 所属列表上下文 | 精细判断 |
| `tree` | 指定窗口的原始 UGUI 层级（裁剪后） | 排查「为什么没扫到」 |
| `diff` | 相对 `sinceSeq` 的增量（增删改的控件/窗口/flow） | 轮询确认变化 |

- **token 预算**：`screen` 目标 ≤ 800 tokens；超限先截断 gameplay 细节与次要控件，并给出 `truncated.more`。

### 3.4 Action（动作）

**核心动词固定**（由工具直接暴露，§5）：`ui.click / ui.input / ui.clear / ui.set / ui.drag`。它们由桥的自动能力实现，任何游戏零配置可用。

**游戏自定义动作**由 Pack 声明，两种实现形态：

| 形态 | 做法 | 适合 |
|---|---|---|
| `macro`（推荐） | 声明式步骤数组，由核心动词 + 别名编排，如「关弹窗 → 点 @nav.stage → 点 @stage.start → 等 flow=Stage」 | 有真实 UI 路径的一切玩法操作；天然测试玩家路径 |
| `handler` | Pack 注册的 Lua/C# 函数，返回结果对象 | 无 UI 路径的查询型重活、GM、或 macro 无法表达的原子操作 |

每个动作声明必须包含：

| 字段 | 说明 |
|---|---|
| `id` / `title` / `summary` | 命名与一句话说明（给 Agent 看） |
| `params` | 参数表（类型、必填、默认值、取值范围、中文说明） |
| `result` | 返回结构说明 |
| `risk` | `safe` / `state_changing` / `irreversible` / `external` / `debug`；**未声明按 `state_changing` 处理** |
| `availableIn` | 在哪些 `flow.state` 下可用（可选，不满足返回 `PRECONDITION_FAILED`） |
| `bypassUi` | `macro` 为 false；`handler` 若绕过 UI 直接改数据必须为 true（审计可见，GM 与测试用） |
| `examples` | 1–2 个调用示例 |

**风险分级语义**：

| risk | 例 | 默认策略 |
|---|---|---|
| `safe` | 切换页签、打开弹窗、读取提示 | 自由执行 |
| `state_changing` | 消耗体力开一局、使用道具、购买 | 可执行；回执标明，失败不改状态 |
| `irreversible` | 出售、分解、删除存档、重置账号 | 需 Agent 先向用户确认；支持 `dryRun` |
| `external` | 真实支付、实名、跳转外部应用/分享、绑定账号 | **默认拒绝**，策略文件显式放行才可调 |
| `debug` | `gm.*`（改等级、发道具、设随机种子、调时间倍率） | 默认不列出、不可调；Editor 菜单开关（`EditorPrefs`）打开后才启用 |

**执行语义**：

- 动作在**当前主线程帧内**串行执行；`ui.*` 走 EventSystem 真实指针注入（与玩家点按同一通路），执行前做射线命中校验，被遮挡 → `NODE_OCCLUDED`，不穿透硬点。
- 桥对每个对象维护一个 `seq` 对应的状态版本；传 `expectSeq` 且已过期 → `NODE_STALE` + 最新 `screen` 快照，**不执行**（乐观并发，防「看着旧界面点新弹窗」）。
- 每个动作返回**回执**（§3.7）；`ui.click` 这类按的是一次「玩家动作」，不代表动画/网络已完成；异步结果用 `game_wait` / `game_events`。
- 同一 `requestId` 重复提交按幂等处理（网络重试不重复点击）。

### 3.5 Query（数据视图，只读）

- 语义：**读玩法世界，不改变世界**。实现必须无副作用（只做字段序列化）。
- `core.*` 强制内置：`core.session`、`core.flow`、`core.logs`（按级别取最近日志）、`core.errors`（最近异常/错误提示）、`core.config`（读 DataTable 某表若干行，分页裁剪）。
- 自定义：命名空间不保留，如 `player.summary`、`gameplay.board`、`bag.items`、`quest.list`。声明含 `id/title/params/result/cost(cheap|heavy)`。
- 统一约定：`params` + `cursor/limit`；结果超限按 `truncated` 分页；每个结果带 `atSeq`（数据对应的状态版本）。

### 3.6 Event（事件环）

- 桥维护环形缓冲（默认 512 条），`seq` 与快照同源递增：`{ seq, t, type, data }`。
- 内置事件类型：`flow.changed`、`window.opened`、`window.closed`、`toast`（含 UICommonMessageBar 提示）、`error`（Lua 报错/网络失败）、`guide.step`、`network.reply`（可选，仅关键业务回包）。
- 自定义：Pack 可发 `gameplay.<名字>`（如 `gameplay.stage.end`），供 `game_wait` 与 `game_events` 使用。

### 3.7 Receipt（动作回执）与错误码

```
Receipt {
  ok, actionId: "act_9f3a", tool: "game.click",
  target: { node: "Main#Panel/BtnShop", label: "商店", alias: "@nav.shop" },
  executed: true, dryRun: false, risk: "state_changing", bypassUi: false,
  atSeq, digestBefore, digestAfter,
  effects: [ { type: "window.opened", window: "Shop" }, { type: "toast", text: "购买成功" } ],
  state: { flow: "Lobby", windows: [...], flags: {...} },   // 轻量摘要（= screen 的 level 0）
  elapsedMs,
  error?: { code, message, hint, retryable, snapshot? }
}
```

错误码（模型不需要背，但每个都带 `hint` 告诉 Agent 下一步）：

| code | 含义 | 建议下一步 |
|---|---|---|
| `NODE_NOT_FOUND` | 当前界面不存在此控件 | 重新 `game_observe`，用 `filter` 找 |
| `NODE_NOT_VISIBLE` / `NODE_DISABLED` | 控件不可见 / 置灰 | 看 `hints` 与 `window` 视图确认原因 |
| `NODE_OCCLUDED` | 被更高层元素挡住 | 先处理挡住的弹窗/引导 |
| `NODE_STALE` | `expectSeq` 过期 | 用返回的新快照重新决策 |
| `INVALID_ARGS` | 参数不符 schema | 看 `game_describe` |
| `PRECONDITION_FAILED` | 不在 `availableIn` 状态 | 看 `flow` / `hints` |
| `POLICY_DENIED` | 被策略或风险闸拒绝 | 报告用户，不绕过 |
| `UNSUPPORTED` | 桥未开启该能力（如 gm、截图） | 报告，不伪造结果 |
| `TIMEOUT` | `game_wait` 超时 | 附带当时快照，由 Agent 决策 |
| `BRIDGE_UNREACHABLE` | 未进入 Play / 桥未起 / 域重载中 | 提示用户进入 Play 模式（必要时先 `game_help` 看当前工程是否已接入） |
| `GAME_PAUSED` | Editor 处于播放暂停（Pause） | 提示用户取消暂停后再执行动作；只读查询仍可用 |
| `GAME_ERROR` | 游戏自身报错 | 附 `core.errors` 最近一条，不带入死循环 |

### 3.8 Wait（等待）

`game_wait.until` 四选一：

- `stable`：`digest` 连续 150ms 不变且 `flags.busy=false`（默认）
- `node`：`{ id|alias, state: "visible"|"enabled"|"gone" }`
- `event`：`{ type, where?: 字段等值过滤 }`（基于事件 `since` 游标，不漏事件）
- `ms`：显式短等待（≤ 5000ms，仅保底）

返回 `{ converged, waitedMs, snapshot摘要 }`；超时 `ok=false, code=TIMEOUT` 但同样带当前快照。

### 3.9 Session（会话发现）

桥在**进入 Play 模式**时启动：监听 `127.0.0.1` 空闲端口（43110 起递增），生成随机 token，写 `<工程>/Temp/game-agent/session.json`：`{ pid, port, token, gameId, projectPath, mode: "editor", startedAt, gapVersion, allowGm }`（文件 600 权限）。**退出播放态、域重载、`EditorApplication.quitting` 时必须关闭端口并删除该文件**。

game-mcp 按当前工作目录匹配 `projectPath` 找到会话；同一工程同时只有一个 Play 实例；多个 Unity 工程各开一个 Editor 时会得到多个候选，此时明确报错列出候选 pid，由环境变量 `GAME_AGENT_SESSION=<pid>` 指定。

## 4. 游戏接入：自动能力 + Game Pack

### 4.1 零配置即得（自动能力）

| 能力 | 来源 | 说明 |
|---|---|---|
| 窗口栈 | `UIManager` 已打开窗口列表 + 层级 | 与 `UIWindowNames`/`UIConfig` 对名字，得到稳定 windowId |
| 控件扫描 | UGUI 层级（Button/Toggle/Slider/InputField/ScrollRect/自定义 Pointer 组件） | 节点路径 → nodeId；Text/TMP 文本 → label；交互组件状态 → state |
| 点击/输入/拖动 | EventSystem 指针事件注入 | 先射线命中校验；输入框走 InputField 激活 + 文本写入 |
| 截图 | `ScreenCapture` 帧末抓取、降采样 | Editor Play 下可用；返回图片内容块（可选增强） |
| 事件 | 窗口开关钩子、toast 出现、日志错误捕获、flow 变化 | 进入事件环 |
| 核心查询 | `core.session/flow/logs/errors/config` | DataTable 只读分页 |

非 UGUI 或自绘界面：首版不支持自动扫描，由该游戏 Pack 注册一个 **自定义节点提供器** 或在 Pack 中标记降级（详见 §11 未决项）。

### 4.2 Pack 声明（按需，全部可选）

建议目录 `Assets/Main/LuaScripts/Util/GameAgent/`（provider 与注册 API 同目录，Pack 落其下的 `Pack/`）——Lua 顶层目录不可新增，所以不另起 `GameAgent/` 顶层目录；桥 C# 在 `Assets/Editor/GameAgent/`，Pack 不需要任何 C# 侧文件：

| 组成 | 回答什么 | 例 |
|---|---|---|
| pack 元数据 | 我是谁、flow 状态从哪映射 | `gameId: "lianlian"`, stateMachine: "FSMachine 实例名" |
| summary provider | 「一眼看懂局面」的玩法摘要 | `{ level, gold, stamina, stage, boardSummary }` |
| queries | 玩法数据视图 | `gameplay.board`、`player.summary`、`shop.offers` |
| actions | 玩法动作（macro / handler） | `stage.start`、`shop.buy`、`board.hint` |
| aliases | 语义别名与用途注解 | `@nav.shop → Main#Panel/BtnShop`「打开商店」 |
| policy | 策略覆盖/追加禁用 | 禁点某活动入口、禁外部跳转 |
| playbook | 编排好的流程（多个 macro 的命名序列，供 Agent 一键或逐步执行） | `flow.playOneRound` |

### 4.3 示例（假设连连看玩法；仅示意声明形态，非实现）

```
query gameplay.board → { rows, cols, tiles:[{r,c,kind,id}], timeLeftMs, score, targets, hintCount }
query player.summary → { level, gold, stamina, nickname }
action stage.start { stageId }  risk=state_changing  kind=macro
   steps: [ ui.click @dialog.close?, ui.click @nav.stage, ui.wait flow=StageSelect,
            ui.set @stage.list stageId, ui.click @stage.start, ui.wait flow=Playing ]
   precondition: flow in [Lobby, StageSelect]
action board.hint               risk=safe            kind=handler  bypassUi=false
playbook flow.playOneRound { stageId } → [stage.start, wait gameplay.stage.end, ui.click @dialog.confirm]
alias @nav.stage → Main#Panel/BtnStage「进入关卡选择」
```

关键：macro 里只有 `@别名` 与核心动词——UI 改版只改别名表；单个动作失败时 Agent 拿到的是「第几步、哪个 nodeId、什么错误码」，能定位也能绕开。

### 4.4 不做什么

- Pack 不写业务逻辑，只**声明与转接**；action handler 内不做跨模块流程编排（编排用 macro/playbook）。
- 游戏代码不感知 game-mcp、不引用任何桥类型（桥在 Editor 程序集，Lua 侧拿不到它）；只调用 `GameAgent` 全局表的注册函数，桥未启用时该表不存在、业务判空即可。
- 调用方向单向：**桥（C#）→ Lua**。Lua 不回调 C#：事件写进 Lua 侧缓冲由桥拉取，macro 由 Lua 出步骤计划、桥逐步执行。

## 5. MCP 工具面（固定 13 个）

### 5.1 工具清单

| 组 | 工具 | 作用 | 关键参数 |
|---|---|---|---|
| 认知 | `game_help` | 返回操作守则 + 本游戏最短上手（set 阶段必调） | `topic?: "rules"\|"quickstart"` |
| 认知 | `game_manifest` | 能力目录：game 信息、flow 状态表、queries/actions/playbooks 列表、别名表 | `section?, detail?` |
| 认知 | `game_describe` | 单项详情：参数 schema、前置条件、风险、示例 | `kind, id` |
| 观察 | `game_observe` | 观察快照 | `view?, window?, node?, filter?, sinceSeq?, detail?` |
| 观察 | `game_query` | 玩法数据（只读） | `id, params?, cursor?, limit?` |
| 观察 | `game_events` | 事件流 | `since?, type?, limit?` |
| 观察 | `game_screenshot` | 截图（可选增强） | `node?, annotate?` |
| 观察 | `game_wait` | 等落定/等节点/等事件 | `until, timeoutMs?` |
| 操作 | `game_click` | 点击 | `node, expectSeq?, wait?` |
| 操作 | `game_input` | 输入文本 | `node, text, submit?, expectSeq?` |
| 操作 | `game_set` | 开关/滑条/选项/页签赋值 | `node, value, expectSeq?` |
| 操作 | `game_drag` | 拖动/滑动手势 | `from, to, durationMs?, expectSeq?` |
| 操作 | `game_invoke` | 执行游戏自定义动作（含 playbook） | `id, params?, dryRun?, expectSeq?` |

### 5.2 设计原则

- **固定工具面 + 开放能力目录**：不为每个玩法加工具。理由：① 工具数与描述长度恒定（每个客户端每次会话都要为工具列表付 token）；② 客户端对 `tools/list` 的缓存/刷新行为不一，动态工具易错乱；③ 换游戏只换 manifest，Agent 侧提示词不变。代价：自定义动作多一次 `game_manifest/describe` 认知跳转——由 `game_help` 与守则引导消化。
- **双通道输出**：每个结果同时给 `content: [{ type: "text", text: <紧凑文本> }]` 与 `structuredContent: <对象>`。只吃文本的客户端读 text；支持结构化的客户端两者都拿。**文本必须自足可读**（不依赖 JSON 美化或图片）。
- **截图是增强不是前提**：纯文本客户端靠 `observe` 完全够用；多模态客户端可叠加 `game_screenshot(annotate=true)` 核对布局。
- **动作默认不等落定**：回执给出即时的 `effects` 与 `state` 摘要；需要等动画/网络时传 `wait: "stable"` 或后续 `game_wait`。
- **分页与上限**：所有列表类输出带 `limit/cursor/truncated`，防止大棋盘、长列表挤爆上下文。

## 6. 通用操作守则（Agent 行为规则）

送达渠道（三层，任一可用即生效，文本同源只存一份）：

1. MCP `initialize` 的 **server instructions**（支持该字段的客户端自动获得）；
2. `game_help` 工具的返回值（所有客户端兜底）；
3. 仓库短桩（被 Agent 自动读入的 3–5 行）：本仓库**只维护根 `CLAUDE.md`** 一个落点，只写「操作游戏前先调 game_help 并遵守」；`AGENTS.md` 等其他客户端的规则文件由使用者在外部自行处理，网关不创建也不改写。

守则正文（12 条）：

1. **先看后动**：新会话或每次状态明显变化后先 `game_observe`，不凭记忆猜界面。
2. **只认 id，不猜坐标**：控件用 observe 返回的 nodeId/alias 指定；坐标仅最后手段。
3. **一动作一确认**：每次操作读回执；`ok=false` 按 `code/hint` 处理，同一失败最多重试 1 次。
4. **用 wait 不用 sleep**：用 `game_wait`（stable/node/event）等落定，不靠盲等。
5. **异步结果看 events**：回执没体现的变化（到账、匹配成功、报错 toast）查 `game_events`。
6. **只调清单里的动作**：自定义动作只调 manifest 里声明过的 id；参数按 `game_describe` 的 schema。
7. **风险确认**：`irreversible`/`external` 先征得用户明确同意；`gm.*` 默认不用，除非用户明说在调试环境。
8. **有界执行**：单任务有步数与时长上限；连续两次卡住即停，交现场（快照摘要 + 错误码 + actionId）。
9. **以最新快照为准**：动作带 `expectSeq`；`NODE_STALE` 就重新 observe，不合并过期信息。
10. **不越权不顺手**：只做被要求的事——不顺手领奖励、清红点、关无关弹窗、点广告或活动入口。
11. **可追溯汇报**：结论带 nodeId / actionId / seq / 错误码，让用户能复核。
12. **未知即问**：找不到控件或能力时，扩范围 observe → `game_describe` → 仍无则报告「该游戏未暴露此能力」，不硬点、不编造。

常见反模式（写入守则末尾，供模型自检）：

- 拿旧快照套新界面连点；背坐标硬点；吞掉 `ok=false` 继续往下做；
- 用 `gm.*` 改数据冒充「操作验证通过」；把「点过了」当「成功了」；
- 任务外的点击（关弹窗、领奖励）改变游戏状态；
- 把 `BRIDGE_UNREACHABLE` / `GAME_PAUSED` 当游戏 bug 反复重试——这是 Editor 状态问题（没进 Play、已暂停、域重载中），先告知用户处理。

## 7. 多 Agent 接入

### 7.1 传输选择

| 方式 | 何时用 | 说明 |
|---|---|---|
| **stdio**（默认推荐） | 绝大多数客户端零配置可用 | 每个客户端各起一个 game-mcp 进程；无状态，均只读 `session.json` 连同一桥 |
| **Streamable HTTP** | 客户端只支持 HTTP、或多 Agent 想共用一个网关 | 网关监听本机端口（随机会话 token 校验）；stdio 行为完全一致 |

版本协商：`session.json` 带 `gapVersion`，另在握手回 `{ gapVersion, capabilities[] }`；schema 只增不改，Agent 按返回字段判断能力有无（feature detection）。

上表是**网关 ↔ Agent** 的传输；**网关 ↔ 桥**只有一条通路：Unity Editor 内的本机 WebSocket 服务（§3.9），不存在设备/远端通路。

### 7.2 客户端差异与兜底

| 维度 | 常见差异 | 本方案兜底 |
|---|---|---|
| MCP 传输 | stdio / HTTP 支持度不同 | 两种都提供，默认 stdio |
| 工具调用 | 事实标准，均支持 | 唯一必需通道 |
| server instructions | 有的注入、有的忽略 | 不依赖：`game_help` 返回全文 |
| resources / prompts | 支持度参差 | 不作为载体，文档一律走工具返回 |
| `structuredContent` | 新旧协议不一 | 双通道，text 始终自足 |
| 图片内容块 | 多模态模型能看，纯文本模型不能 | `game_screenshot` 可选，observe 文本自足 |

结论：**只把「tools」当契约**，其他都算锦上添花。

### 7.3 接入与配置注入（`game-mcp init` / `doctor`）

- 一份真源：网关自己的「客户端适配表」（claude-code / codex / workbuddy / antigravity / 通用 JSON），记录：MCP 配置方式（文件位置或 CLI 命令）、配置文件格式、本客户端的全局规则文件名（如 `CLAUDE.md`、`AGENTS.md`）——路径与键名由各客户端官方文档确定，适配表按客户端版本可更新，不写死在文档里。
- `game-mcp init [--agent <名字>|all]`：① 写入/合并该客户端的 MCP 配置条目（同一 server 名幂等替换）；② **短桩只写仓库根 `CLAUDE.md`** 的带标记块（`<!-- game-agent:begin --> … <!-- game-agent:end -->`，可重复运行、可 `--remove` 清除）——**不创建也不修改 `AGENTS.md`**（使用者在外部自行解决），其他客户端仅输出可人工粘贴的短桩片段；③ 输出人工可复制的 JSON 片段，供未知客户端手贴。
- `game-mcp doctor`：检查 Editor 是否处于 Play 模式、`session.json` 是否可读、端口/token 是否通、协议版本是否兼容、策略文件、各客户端配置是否指对路径、根 `CLAUDE.md` 标记块是否存在；对缺失的其他客户端规则文件只给建议，不代写。

## 8. 安全、权限与边界

- **只在 Editor 里存在**：桥代码全部落在 `Assets/Editor/`（Editor 程序集），**运行时程序集零改动**——不需要编译宏、IL2CPP 裁剪白名单、发布构建扫描；Player 构建在结构上就不可能带上它。端口只在 Play 模式期间打开。
- **本机 + token**：只绑 `127.0.0.1`；每次进入 Play 生成随机 token；`session.json` 600 权限；网关 HTTP 模式同样校验 token 与 Origin。
- **策略闸**（`policy` 文件 + Pack policy 段，网关前置校验、桥二次校验）：
  - 默认拒绝 `external` 与 `gm.*`；`deny: ["shop.buy"]`、`denyRisk: ["irreversible"]`、`denyNode: [...]`、`denyPattern` 可按需配；
  - `dryRun: true` 只做「可解析 + 前置校验 + 将发生什么」，不执行。
- **审计**：网关与桥双侧记录（任务 ID、tool、actionId、目标、参数摘要、结果、seq 前后、耗时）到 `Logs/game-agent/<日期>.jsonl`；`gm.*` 与 `bypassUi=true` 标星。
- **限流**：每会话每秒命令上限 + 单次快照大小上限，防止 Agent 循环把 Editor 卡住。
- **环境边界**：只面向本地开发环境（本地 MockServer / 测试服）；不连线上正式服；UI 操作永远走真实事件通路，不做「绕过校验改内存」的事。
- **Play 模式专属提醒**：Editor 暂停（Pause）时动作无法生效，桥回 `GAME_PAUSED`；退出播放态或域重载时桥主动下线并清理会话文件。

## 9. 关键决策与取舍

| # | 决策 | 取舍 |
|---|---|---|
| D1 | 文本结构优先、截图为辅 | 放弃「像素级通用」的幻想；换来稳定、可测、纯文本模型可用 |
| D2 | 固定 13 工具 + `game_invoke` 通用入口 | 工具面恒定；代价是多一次认知跳转（守则消化） |
| D3 | 自定义能力走 Pack 注册表，不给任意反射/Lua 执行 | 安全、可审计；代价是新玩法要写声明（且声明很短） |
| D4 | 动作走真实 UI 事件通路，macro 优先于 handler | 贴合玩家路径、可验证可用；代价是慢一点、要求 UI 可达 |
| D5 | 桥有状态、网关无状态 | 多 Agent 共享同一游戏无竞态；代价是桥内要有命令队列 |
| D6 | nodeId 物理路径 + alias 语义别名双层 | 可读、可回溯代码；又能在改版时只改别名表 |
| D7 | 回执与结果双通道（text + structured） | 一份结果适配所有客户端；代价是渲染层多做一次序列化 |
| D8 | 契约与实现分文档 | 本文锁契约与范围，落点与代码约束在技术实现文档；两者冲突时范围以本文为准、实现以技术实现为准 |
| D9 | **仅支持 Unity Editor（Play 模式）** | 放弃真机/小游戏/独立包，换来：桥落 Editor 程序集、运行时零改动、无编译宏与构建门禁、无 IL2CPP 与平台 socket 风险；代价是只能在开发机用 |
| D10 | 桥对 Lua **单向调用** + 事件**拉取** | 桥在 Editor 程序集，不能被运行时程序集引用，所以 Lua 不依赖任何桥类型；Lua 侧自己维护事件缓冲，由桥拉取合并。代价是事件不是推送式（延迟 ≤ 一帧） |
| D11 | 守则短桩**单一落点：仓库根 `CLAUDE.md`**；不创建也不写 `AGENTS.md` | 短桩同源、只维护一份、幂等可清除；代价是其他客户端的规则文件由使用者在外部自行处理（网关只输出可粘贴片段） |
| D12 | 网关放**本仓库 `Tools/game-mcp/`**，不拆独立仓库 | 协议契约与桥同仓同步演进、一次提交即可对齐；代价是仓库多一个 Node 工程（`node_modules` / `dist` 需 ignore） |
| D13 | 允许新增 `DemoAgentFixture` 测试夹具窗口 | 没有它 input / set / drag 等动词无验收载体；代价是动了 `UIWindowNames` / `UIConfig`（这是唯一允许的改动点），夹具只在开发态入口打开、不进正式流程 |

## 10. 分期落地与验收

### P0 骨架（Unity Editor Play，单游戏，单 Agent 端到端）

范围：桥（Editor 程序集 + `EditorApplication.update` 泵）+ 自动扫描 + 核心动词（click/input/set/drag/wait）+ `core.*` 查询 + 事件环 + 网关 stdio + `game_help/manifest/describe/observe/click/input/wait/events/query/invoke` + 守则 + 首个 Agent（Claude Code）接入 + `init/doctor`（短桩写根 `CLAUDE.md`）+ 测试夹具窗口 `DemoAgentFixture`。

验收：
1. 新会话不读代码，仅凭 MCP 回答「你现在在哪个界面、有哪些按钮能做什么」。
2. 10 步内完成「打开快捷弹窗 → 点关闭 → 回到原界面」，每步有回执，结束 `seq` 与观察一致。
3. 控件被弹窗挡住时返回 `NODE_OCCLUDED` 而不穿透；`expectSeq` 过期返回 `NODE_STALE`。
4. 未进入 Play 时调用返回 `BRIDGE_UNREACHABLE`，不挂起；退出播放态 / 域重载后端口关闭、`session.json` 被清理。
5. Editor 暂停时动作返回 `GAME_PAUSED`，只读查询仍可用。

### P1 扩展与多 Agent

范围：截图、Pack 完整形态（query/action/macro/alias/playbook/policy）、风险分级 + 策略闸 + 审计、`gm.*` 开关（Editor 菜单 / `EditorPrefs`）、Codex / WorkBuddy / Antigravity 接入。

验收：
1. 同一 Pack 在 4 个 Agent 上行为一致（同一任务、同一回执结构、同一守则生效）。
2. `external`/`irreversible` 未确认被拒；`gm.*` 未开开关不可见。
3. 新增一条自定义 query + action，只改 Pack 与别名表，网关与 Agent 侧零改动。
4. 审计日志可还原一次完整任务的操作链。

### P2 工程化

范围：操作录制→回放→冒烟回归（把 Agent 成功走过的动作序列固化为脚本，CI 在 Editor 里重放）、网关 HTTP 多会话（可选）、第二款游戏只写 Pack 验证通用性、**可选：Edit 模式（非播放）静态能力**（读窗口注册表 / prefab 结构，不在首版）、守则回归。

验收：
1. 录制任务在无 Agent 参与下可在 Editor 中重放并在断言点校验（快照断言 + 事件断言）。
2. 第二款游戏接入只新增 Pack，工具面/守则/网关零修改。

## 11. 风险与未决项

| 项 | 说明 | 倾向 |
|---|---|---|
| 域重载 / Enter Play Mode Options | 进入播放态默认触发域重载，会重建 Editor 程序集；关闭域重载时行为不同 | 桥在 `beforeAssemblyReload` 下线并清理，进入播放态 / `afterAssemblyReload` 重新初始化；两种模式都要测 |
| Editor 暂停（Pause） | 暂停时游戏时间停止，动作不生效、`wait` 不收敛 | 回 `GAME_PAUSED`，只读仍可用；守则要求遇此码先告知用户 |
| Editor 失焦 / 最小化 | 播放态更新与 `EditorApplication.update` 频率可能下降 | 实测；必要时在 `flags` 里暴露帧率/卡顿，提示用户保持 Editor 可见 |
| 多开 Editor / 多工程 | 出现多个 `session.json` 候选 | `projectPath` 匹配 + `GAME_AGENT_SESSION` 指定；同工程不允许多个 Play 实例 |
| Editor 性能 | 快照与注入占主线程，可能卡 Editor | 预算 + 限流 + 超时降级（见技术实现 §9） |
| 非 UGUI / 自绘 UI | 自动扫描覆盖不到 | 首版只支持 UGUI；其余由 Pack 注册自定义节点提供器或标记降级 |
| 长列表 / 大棋盘 token 占用 | observe 截断策略需实测 | P0 后用真实数据压 token 预算再定阈值 |
| 「可点」定义与强引导/动效期 | GuideManager 存根、动画途中点击被吞 | 明确：只有 enabled 且射线命中最上层才进 controls；引导层进 hints |
| 客户端 MCP 能力随版本变化 | instructions/structuredContent/图片支持会变 | 「只把 tools 当契约」的兜底不变，适配表随版本维护 |
| 是否需要 Edit 模式静态能力 | 有人会期待「不运行也能查界面结构」 | 明确不在首版；P2 作为可选项评估 |

[PROTOCOL]: 变更时更新此头部与 §9 决策表；范围变更（尤其是否扩展到 Player 构建 / 设备）需同步技术实现文档与 Docs/CLAUDE.md 成员清单。
