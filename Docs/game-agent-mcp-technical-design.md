# 游戏智能体协议（GAP v1）与 game-mcp 技术实现文档

> 对应设计：[game-agent-mcp-design.md](./game-agent-mcp-design.md)
> 状态：**只写实现约束，不写代码**。范围与词汇以设计草案为准，实现方式与落点以本文为准。
> **运行环境：仅 Unity Editor（Play 模式）**。桥代码全部落在 `Assets/Editor/`，运行时程序集零改动，不进任何 Player 构建。

## 0. 已探明的现有代码约束

本节每条都经代码核实并附位置，开工前逐条读完；与设计草案冲突时以本文的落点为准。

### 0.1 UI 状态全在 Lua 侧，窗口身份不能读 GameObject 名

`UIManager`（`Assets/Main/LuaScripts/Framework/UI/UIManager.lua`）持有全部运行时窗口状态：`self.windows`（存活窗口表，`:42`）、`self.windowsConfig`、`self.layers`（`:45`）、`self.windowStack` / `self.otherWindowStack`（`:63`）。窗口数据结构是 `UIWindow`（`Framework/UI/UIWindow.lua:17-32`）：`Name / Layer / Ctrl / View / PrefabPath / State / OpenOptions / CloseTimer / InstanceRequest`；状态枚举 `WindowState = { Create, Loading, Open, Close, Destroying }`（`UIManager.lua:32`）。

**已更正（M0 实测）**：窗口根节点的名字**仍是窗口名**。`trans:SetName(_ToID(window.Name))`（`UIManager.lua:540`，`InnerCreateWindow`（`:522`）内）里 `_ToID` 是字符串驻留表（`Global/Global.lua:32` → `StringLookupTable.Get` → `Common/Opti/LuaStringLookupTable.cs:29` 的 `Add` 返回自增 **int**），但 `SetName` 的 int 重载（`Common/Opti/UnityExtension.cs:830`）会用 `LuaStringLookupTable.Get(nameId)`（`:36`）把 id **换回原字符串**再赋给 `obj.name` —— 是一次往返，**不是**改成数字串。M0 探针 S4 对 `DemoMain` 实测：`view.gameObject.name == window.Name == "DemoMain"`。

**影响**：
- nodeId 的窗口段取 `UIWindow.Name`（与根节点名等价，但语义上仍以 Lua 数据为准，不依赖 GameObject 名）。
- 定位窗口根统一走 Lua 返回的 `window.View.gameObject`；`GameObject.Find(窗口名)` 虽然名字对得上，但找不到未激活对象、同名多实例有歧义，桥不用它。

### 0.2 组件表以 InstanceID 为键，路径经驻留 id 解析

视图通过 `self:AddComponent(UIButton, "Content/QuickBtn")` 绑定组件（示例 `UI/Demo/DemoMain/DemoMainView.lua:16-19`）。实现（`Framework/UI/Base/UIBaseContainer.lua:181-215`）：字符串路径先 `self.transform:Find(_ToID(var_arg))`，命中后以 `gameObject:GetInstanceID()` 为键登记到 `self.components[id][component_class]`（`:32` 建表、`:145` `RecordComponent`、`:138` `AddNewRecordIfNeeded`）。`Find(int)` 是扩展重载（`Assets/Main/Scripts/Common/Opti/UnityExtension.cs:756`），把驻留 id 换回字符串再查；另有 `FindChildEx`（`:639`）/ `FindChildIdEx`（`:652`）。容器提供 `Walk(callback, component_class)`（`:121`）、`GetComponent`（`:230`）、`GetComponents`（`:264`）、`GetComponentsCount`（`:281`）。

组件实例字段（`Framework/UI/Base/UIBaseComponent.lua:35-55`，`__init` 起）：`view / holder / transform / gameObject / rectTransform / __name / instanceId / activeSelf`。

**影响**：
- 「已注册控件」的一等来源是遍历 `window.View.components`，无需猜 prefab 结构；未绑定 Lua 组件但挂了 UGUI 交互组件的节点，由 C# 侧 `GetComponentsInChildren` 补扫。
- nodeId 的路径段**不要**复用 `AddComponent` 的入参（已被驻留成 id，且组件表按 InstanceID 存），改为**从组件 `transform` 回溯到窗口根**拼接名称，同名兄弟加 `[n]` 消歧。

### 0.3 窗口生命周期有现成事件可挂

- 打开完成：`UIManager:OnCreateWindow`（`:703`）置 `State = Open` 并广播 `EventId.OpenUI`（`:707`）。
- 关闭：`EventId.CloseUI`（`:700`），另有 `BeforeCloseUI`（`Framework/UI/Message/EventId.lua:1720`）、`PlayCloseUIAnim`（`:1428`）；`OpenUI = 767`（`:763`）、`CloseUI = 821`（`:816`）；`OpenUIFormSuccess / CloseUIForm` 在 `:12` / `:14`。
- 事件总线：`Framework/UI/Message/EventManager.lua`（`AddListener / RemoveListener / Broadcast`，全局单例，`Global.lua:41` 注入）。

**影响**：`window.opened / window.closed` 事件由 Lua provider 订阅 `EventId.OpenUI / CloseUI` 写入自己的事件缓冲，桥拉取（§4.5）。不改 UIManager。

### 0.4 层级与排序是确定的，遮挡可判定

`UILayer.lua:20-79` 定义 10 层（World / Scene / Background / UIResource / Normal / Info / Dialog / Guide / TopMost / TopCanvas），每层有容器节点名、`PlaneDistance`、`OrderInLayer`（相邻层差 5000）；`UIManager` 按 `LayerOrder`（`UIManager.lua:26`）建层并 `overrideSorting`（`:68-95`），窗口挂在对应层容器下。

**影响**：`Control.layer` 直接取 `window.Layer:GetName()`；遮挡判定用「Canvas sortingOrder + EventSystem 射线命中」双重确认，不靠层名硬编码顺序。

### 0.5 输入走旧 Input Manager，指针注入只能走 EventSystem

`ProjectSettings/ProjectSettings.asset:773` `activeInputHandler: 0`（旧输入），即 `StandaloneInputModule`；`Input.mousePosition` 不可写，无法「伪造输入设备」。

**影响**：点击实现为——`EventSystem.RaycastAll(PointerEventData)` 校验最上层命中 → `ExecuteEvents` 依次派发 `pointerEnter / pointerDown / pointerUp / pointerClick`（必要时 `pointerExit`）。这是「与玩家同通路」的可实现上限：**走同一套事件与射线，但不是同一套硬件输入**。这些 API 都在 `UnityEngine.UI` / `UnityEngine.EventSystems`，Editor 程序集可直接调用。

### 0.6 UIButton 有虚拟点击与防连点语义

`Framework/UI/Component/UIButton.lua`：容器类（`:18`），根节点取原生 `Button`（`GetComponent_Button`，`UnityExtension.cs:1115/1120`）；提供 `Click()` 虚拟点击（`:61`，直接调 Lua 回调）、`SetOnClick`（`:68`）、`SetInteractable/SetEnabled`、`safeClickMode` 与 `stopClicking`（`:56-57`，连点保护，触发时 `UIUtil.ShowTipsId` 并 return）。另有 `ComponentExt/UIButton_LongPress.lua`。

**影响**：`strict` 注入（射线 + ExecuteEvents）为主路径；`direct` 兜底（`unity_uibutton.onClick.Invoke()` 或 `UIButton:Click()`）必须在回执里标 `bypassUi: true`（表示未过射线）。**必须尊重 `stopClicking`**：命中连点保护时回执 `ok=false`、错误码 `NODE_DISABLED`（附 hint「连点保护中」），不能当成功。

### 0.7 C#→Lua 有强类型代理先例，但桥**不能**用它

`Assets/Main/Scripts/XLua/LuaScriptInterface.cs:12-18` 定义 `LuaScriptInterface.UIManager { OpenWindow / DestroyWindow / IsWindowOpen }`，`XLuaManager.UIManager`（`XLua/XLuaManager.cs:110`）返回该代理；`XLuaManager.Env`（`:104`）暴露 `LuaEnv`。

**影响**：桥在 Editor 程序集（§0.18），而接口代理需要在运行时程序集里生成 wrap（`Assets/Main/Scripts/XLuaGen/`，见 §0.15）——**运行时程序集不能引用 Editor 类型**，所以桥**不新增** `LuaScriptInterface.IGameAgent`、不改 `GenConfig`、不重新生成 wrap。改为直接用 `Env.Global.Get<LuaTable>("GameAgent")` 取全局表，再 `LuaFunction.Call<string>(args...)` 调函数（参数与返回值都是字符串，跨语言成本可接受）。Lua 侧因此**不依赖任何桥类型**。

### 0.8 JSON：Lua 用 rapidjson，C# 侧**不能用 LitJson**（M1 实测）

- Lua：`rapidjson` 是 XLua 内建模块（`XLuaManager.cs:149` `AddBuildin("rapidjson", ...)`），工程已在用（`DataCenter/Global/DataConfig.lua:6`）。
- C# 运行时：`Assets/Main/Scripts/3rdParty/LitJson/JsonMapper.cs`（进 `Assembly-CSharp`）。
- **C# Editor 侧踩坑（M1 实测）**：微信小游戏包内置了 `LitJson.dll`（`Library/PackageCache/com.qq.weixin.minigame@*/Runtime/Plugins/LitJson.dll`），它被 `Assembly-CSharp-Editor` 自动引用，与源码版 LitJson 的 `JsonData / JsonWriter` 撞名 → Editor 代码里写 `using LitJson` 直接 **CS0433 类型冲突**（运行时程序集不引用该 DLL，所以只有 Editor 代码会踩到）。此外 `JsonData` 的取值访问器是显式接口实现、整数可能是 Int/Long/Double、`ToJson()` 对 `JsonType.None` 会写出空串（非法 JSON）。
- **处置**：桥自带最小 JSON 编解码 `Assets/Editor/GameAgent/GameAgentJson.cs`（对象/数组/字符串/数字/布尔/null，递归下降解析 + 序列化，成员保序，数字保留原始字面量以便精确回显 id，深度上限 64）。不依赖任何第三方 JSON 库，可在任意线程调用。

**影响**：桥内部消息统一 JSON 文本；Lua provider 负责把 Lua 表编码为 JSON 字符串返回，C# 侧不再解析 Lua 表。

### 0.9 日志、提示、错误有现成出口

- Lua 日志：`Framework/Logger/Logger.lua`（`Debug:58 / Log:87 / LogError:111 / LogWarning:139 / GetLogLevel:155`）。
- C# 日志：`GameFramework.Log`（`Framework/GameEntry.cs` 体系），可挂 `Application.logMessageReceived` 统一收集。
- Toast：`UIUtil.ShowTipsWithOffset`（`Util/UIUtil.lua:258`）、`ShowTipsIdParams:304`、`ShowTipsId:318`，落到 `UICommonMessageBar` 窗口（`UI/UICommonMessageBar/View/UICommonMessageBarView.lua:11-30`，两条 item：`Panel/msgItem1`、`Panel/msgItem2`）。

**影响**：`core.logs` 走 `Application.logMessageReceived`（C# 侧）+ Lua Logger 侧缓冲；`toast` 事件**不改 UIUtil**（避免动业务函数），改为 Lua provider 订阅 `EventId.OpenUI` 命中 `UICommonMessageBar` 时读 item 文本写入事件缓冲，或由 Pack 显式 `GameAgent.PushEvent("toast", ...)`。

### 0.10 状态机有两套，flow 由 Pack 指名

`Common/FSMachine.lua`（`Create / Add / Switch / Update / Reset / Dispose`，`currStateName / prevStateName`）与 `Framework/Common/FSM.lua` + `FSMStateBase.lua` 并存；加载流程用状态机组织（`Loading/AppStartupLoading.lua`、`Loading/LoadingState/*`）。

**影响**：`flow` provider 不做全局猜测——Pack 用 `GameAgent.RegisterStateProvider(fn)` 明确返回 `{ machine, state, since }`；未注册时 `flow` 为空，观察仍可用（设计草案已允许）。

### 0.11 引导在本工程是存根

`DataCenter/GuideManager/GuideManager.lua:24-41`：连连看简化流程下 `__init` 只留字段桩（`guideId / isNoOpenUI / curWaitGuideId / waitingMessage` 等），逻辑整体注释；但 `UIManager:OpenWindow` 里有闸门 `DataCenter.GuideManager:IsCanOpenUI(ui_name)`（`UIManager.lua:361`）。

**影响**：`hints` provider 必须全判空；P0 只实现「无引导」降级（`hints: []`），并保留 `IsCanOpenUI` 结果作为 `blocking` 提示来源；完整引导接入留到引导逻辑恢复后。

### 0.12 Lua 顶层目录不可新增

`Assets/.claude/rules.md:429-434`：LuaScripts 允许的顶层目录固定（`Common / DataCenter / Framework / Global / Loading / Net / Scene / Slg / UI / Util`），新增 UI 模块只能落 `UI/` 或 `Slg/UI/`。`Assets/CLAUDE.md` 同样写明「顶层目录固定 9 个，不可新建」。

**影响**：Lua provider 与 Pack 注册 API 落 `Assets/Main/LuaScripts/Util/GameAgent/`（Util = 业务工具类，可热更），**不新建顶层目录**；也**不写进 `Global/Global.lua` 的 require 顺序**（该文件是唯一加载入口且有依赖顺序），改为桥首次请求时 `require "Util.GameAgent.GameAgentMain"` 懒加载。

### 0.13 没有 WebSocket 服务端库，但 Editor-only 让这件事变简单

工程内 `WebSocket` 相关 C# 都是**客户端**（`Scripts/Manager/WebSocketNetProxy.cs`、SmartFox 的 `AsyncTCPSocketLayer.cs`）；`Assets/Plugins` 下无 websocket-sharp / SuperSocket 等服务端库。Unity 2022.3.62f3c1 LTS，`ProjectSettings.asset:772` `apiCompatibilityLevel: 6`、`:689` `allowUnsafeCode: 1`。

**影响（M0 已实测，结论已定）**：Editor Mono（`4.0.30319.42000`）下 `HttpListener` **普通 HTTP 可用**（探针 S1b 通过），但 `HttpListenerContext.AcceptWebSocketAsync` 抛 `NotImplementedException`（S1c；跳过 `IsWebSocketRequest` 直接升级也一样，S1d），且 `IsWebSocketRequest` 对合法的 `Upgrade: websocket` 请求返回 false。原始 TCP 回环可用（S1a）。→ **传输定为 `TcpListener` + 最小 RFC6455**（握手、帧编解码、客户端掩码、分片、ping/pong、close），不需要为 IL2CPP / Android / iOS 做兼容。

### 0.14 入口与 Editor 生命周期先例

启动链：`ApplicationLaunch`（`Scripts/Application/ApplicationLaunch.cs:17-44`，MonoBehaviour 单例、DontDestroyOnLoad，持有框架 prefab 引用）→ `GameEntry.Init()`（`Framework/GameEntry.cs:75`，含 `Event / Resource / Lua / Timer / UIContainer` 等静态属性）→ `XLuaManager` 拉起 Lua 虚拟机；`FrameworkEnv.cs` 提供 `UIRoot / UIContainerPath / UICameraPath`。

编辑器侧已有同类先例：`Assets/Editor/UIRecognize/Provider/EditorHttpPump.cs:33-42`——非播放态没有 MonoBehaviour，用 `EditorApplication.update` 泵，并在 `AssemblyReloadEvents.beforeAssemblyReload` 与 `playModeStateChanged` 时主动中止。

**影响**：桥**不建 MonoBehaviour 宿主**，直接用 `EditorApplication.update` 做主线程泵（Play 模式下每帧回调），生命周期挂 `EditorApplication.playModeStateChanged`、`AssemblyReloadEvents.beforeAssemblyReload / afterAssemblyReload`、`EditorApplication.quitting`。这些钩子上必须关闭端口、删除 `session.json`。

### 0.15 XLua 白名单：本次**不需要**改

`Assets/Main/Scripts/XLua/Editor/GenConfig.cs`：`[GenPath]` 在 `:14`；`[CSharpCallLua]` 列表在 `:18` 起（`typeof(LuaScriptInterface.UIManager)` 在 `:60`）；`[LuaCallCSharp] + [ReflectionUse]` 列表在 `:96` 起；生成产物在 `Assets/Main/Scripts/XLuaGen/`（**运行时程序集**）。

**影响**：桥不新增运行时类型、不进任何白名单、不重新生成 wrap（理由见 §0.7、§0.18）。若后续确实需要 Lua 回调 C#，只能把该类型放进运行时程序集并重新生成——首版明确避免这条路。

### 0.16 截图

工程内没有统一的截图工具。`ScreenCapture.CaptureScreenshotAsTexture()` 需在帧末调用，而 `EditorApplication.update` 无法保证帧末时序，需在 Play 模式用 `WaitForEndOfFrame` 协程（Editor 程序集可起协程）或 `RenderTexture` + UI 相机重绘替代。

**影响**：截图走「主线程发起 → 帧末抓取 → 降采样 → JPEG → base64 / 二进制帧回传」，异步回执（`game_screenshot` 是唯一天然异步的工具）。URP 下的可用性仍需一次 spike（§12 R5），P0 不做。

### 0.17 Player 构建零残留是**结构性**保证

`Assets/Editor/` 下的脚本进 `Assembly-CSharp-Editor`（工程无 Editor asmdef，已核实），Player 构建天然不含；因此**不需要**编译宏门控、`link.xml` / `[Preserve]`、发布包符号扫描这一整套。

**影响**：只保留一条轻门禁——CI 断言「桥源文件没有离开 `Assets/Editor/`，运行时程序集里不出现 `GameAgent` 引用」（§10.3）。

### 0.18 Editor 程序集边界（本次架构的关键约束）

- Editor 程序集**可以**引用运行时程序集（`Assembly-CSharp`、`UnityEngine.UI`、xLua 等），反之**不行**。
- xLua 生成的 wrap 在运行时程序集（`Assets/Main/Scripts/XLuaGen/`），**不能**引用 Editor 类型；Lua 侧通过 `CS.xxx` 能拿到的也只有运行时类型。

**影响（决定了整体架构）**：
1. 桥 C# 全部在 Editor 程序集；Lua provider **不引用任何桥类型**。
2. 调用方向单向：**C#（桥）→ Lua**。Lua 想要「上报事件」不能回调 C#，改为写进 Lua 侧自己的事件缓冲，由桥每帧**拉取**（§4.5）。
3. `invoke` 的 macro 不由 Lua 直接执行，而是 Lua 返回**步骤计划**，由桥逐步执行注入原语、逐步回调 Lua 评估条件（§5.5）。
4. 桥需要的运行时 API（`EventSystem`、`ExecuteEvents`、`ScreenCapture`、`RectTransform`、`Canvas`、`GameEntry.Lua`）都在运行时程序集 / UnityEngine，Editor 侧可直接调用 ✓。

### 0.19 M0 探针实测踩坑（实现时直接避开）

探针代码保留在 `Assets/Editor/GameAgent/Spikes/`（`GameAgentSpikeRunner.cs` + `SpikeReport.cs`）与 `Assets/Main/LuaScripts/Util/GameAgent/GameAgentSpike.lua`（临时模块，M2 的 `GameAgentMain` 落地后删除）。重跑方式：菜单 `Tools/Game Agent/Spikes/Run M0 Spikes`，或 batchmode `-executeMethod GameAgentSpikeRunner.RunBatch`（**不要加 `-quit`**）。

| 坑 | 现象 | 处置 |
|---|---|---|
| 全局 `Task` 遮蔽 | 工程有 `public class Task`（`Scripts/Common/Other/TaskManager.cs:11`），`using System.Threading.Tasks` 后 `Task.Run` 报 CS0117 | 涉及 `Task` 一律写全限定名 `System.Threading.Tasks.Task` |
| `AcceptWebSocketAsync` 重载 | .NET Framework 只有 `(subProtocol)` / `(subProtocol, keepAliveInterval)`，没有 `CancellationToken` 重载 | 用 `TimeSpan`（本方案已改走 TcpListener，此条仅备查） |
| `Temp/` 会被清空 | Editor 启动 / 退出时清 `Temp`，放里面的报告与日志会被删 | 会话文件按设计放 `Temp/game-agent/session.json`（本就短命）；审计日志与要留存的文件一律放 `Logs/game-agent/` |
| batchmode 可进 Play | `-batchmode -executeMethod`（不带 `-quit`）+ `EditorApplication.EnterPlaymode()` + `EditorApplication.update` 状态机可跑通全流程 | 自动化验收可用 batchmode；但状态必须放 `SessionState`（跨域重载存活），不能只放静态字段 |
| 子进程占住 stdout | `Unity.ILPP.Runner` 继承 stdout，`Unity … \| tail` 的管道不会关闭，命令看似挂住 | 不要用管道接 Unity 输出；重定向到文件，或跑完 `pkill -f Unity.ILPP.Runner` |
| `Call<T>` 实际语义（S2） | 单返回值；无返回值给 `default`；多返回值只取第一个；Lua `error()` 抛 `XLua.LuaException`（带 traceback）；`Call<string>` 遇 Lua number 会转成字符串（`42` → `"42"`） | Lua 侧每个入口恰好返回一个 JSON 字符串；桥侧统一捕获异常转 `GAME_ERROR`（traceback 截断 ≤ 1KB） |
| 组件回溯路径（S4） | 组件 `transform` 均为窗口根后代；`GetInstanceID()` 比较可用；回溯路径与 `AddComponent` 入参一致；字符串 `Find` 可反查同一节点 | nodeId 路径段按 §4.1 回溯生成即可（`DemoMain` 实测：`Bg` / `Content/Title` / `Content/QuickBtn` / `Content/NextBtn` 全部命中，`notDescendant=0`、`findMismatch=0`） |
| 窗口就绪判定 | `window.View ~= nil` 时 `view.gameObject` / `view.transform` 可能仍是 nil（窗口尚未 Open） | 判定「可观察」须同时满足 `window.State == WindowState.Open(2)` 且 `view.transform ~= nil and view.gameObject ~= nil` |
| `require` 懒加载（S3） | `require "Util.GameAgent.*"` 免登记命中，重复 require 复用 `package.loaded`；模块不存在时抛 Lua 错误（`no such file … in CustomLoaders!`） | 桥首次请求时懒加载；加载失败按 `GAME_ERROR` 处理，不静默 |

### 0.20 M2 观察实测踩坑（实现时直接避开）

M2 验收执行器：`Assets/Editor/GameAgent/Spikes/M2ObserveHarness.cs`（batchmode `-executeMethod M2ObserveHarness.RunBatch`，**不要加 `-quit`**）+ 外部冒烟 `Tools/game-mcp/scripts/observe-smoke.mjs`；产物落 `Logs/game-agent/`（`m2-observe-ready.json` / `m2-observe-node.json` / `m2-observe-node.json.2` / `m2-observe-verdict.json`）。

| 坑 | 现象 | 处置 |
|---|---|---|
| batchmode 起的是空场景 | `EditorApplication.EnterPlaymode()` 后 `ApplicationLaunch` 不跑，Lua 虚拟机永远起不来，`observe` 回 `BRIDGE_UNREACHABLE` | 验收执行器进 Play 前先 `EditorSceneManager.OpenScene("Assets/launcher.unity")`（只切场景，下一帧再进 Play）；交互式运行且当前场景有未保存改动时先问用户 |
| 连接线程读 `EditorPrefs` | 读循环 / 写失败路径打 `VerboseLog` → `EditorPrefs.GetBool` 抛 `UnityException: GetBool can only be called from the main thread`，连接被拆 | `GameAgentLog.Verbose` 只读内存镜像，`RefreshVerbose()` 在主线程（泵 `Initialize`）同步一次 |
| 节流缓存存了整条响应 | 同参数第二次请求命中缓存，回放的信封里还是上一次请求的 `id`，客户端等不到自己的 id → 10s 后撞上 `serverIdleTimeoutMs` 被拆连接 | 缓存只存 `result` 本体，每次用当次 `request.Id` 重新包信封；命中时在 result 上标 `cached: true`，未命中显式 `cached: false` |
| 客户端不发心跳 | 契约 `clientPingIntervalMs=5000 / serverIdleTimeoutMs=10000`，只要有一次超过 10s 无帧就被拆 | 客户端 hello 成功后每 4s 发一次 `ping`（hello 前不能发——桥要求首帧必须是 hello） |
| 组件表键 ≠ transform id | `view.components` 的键是 `gameObject:GetInstanceID()`，树按 `transform:GetInstanceID()` 建索引 → 组件表永远匹配不到树节点，`_nodeName` 变 `?`、`_depth` 恒 0、label 取不到 | 树同时给 `byId`（transform）与 `byGoId`（gameObject）两份索引；控件条目的 `instanceId` 一律用 gameObject 的 id |
| 自带 JSON 丢数字键 | 对象分支只收字符串键，纯数组表（`{a, b, c}`）编码成 `{}`，字段"凭空消失" | 数组必须 `Json.Array{}` 包装；编码器另加兜底：普通表若只有连续整数键则按数组编码（空表仍按对象） |
| `CS["A.B.C"]` 取不到类型 | XLua 的 `CS` 表按整名索引拿不到嵌套类型，`typeof` 失败 → 原生组件探测全空、补扫 0 命中 | 先按点分路径逐级取字段（`CS.UnityEngine.UI.Button`），失败再退回整名索引；`typeof` 不可用时直接把类型对象给 `GetComponent` |
| Lua 5.3 十六进制字面量溢出 | `0xcbf29ce484222325` / `0xFFFFFFFFFFFFFFFF` 超过 2^63 退化成 float，与 `&` 同用直接报错 | digest 用 FNV-1a 32 位 |
| `EditorApplication.isBatchMode` 不存在 | 2022.3 编译报 CS0117 | 用 `Application.isBatchMode` |
| provider 未被 `Global.lua` 加载 | `GameAgent.*` 取不到，桥回 `GAME_ERROR: Lua 函数不存在` | 桥侧懒加载：`GameAgent.*` 首次取不到时 `pcall(require, "Util.GameAgent.GameAgentMain")` 并校验 `_G.GameAgent`；**不改 `Global.lua`**（运行时零影响） |

### 0.21 M3 动作实测踩坑（实现时直接避开）

M3 验收执行器：`Assets/Editor/GameAgent/Spikes/M3ActHarness.cs`（batchmode `-executeMethod M3ActHarness.RunBatch`，**不要加 `-quit`**；含 lua / pause / resume 三个文件通道，交互式运行不退出编辑器）+ 外部冒烟 `Tools/game-mcp/scripts/act-smoke.mjs`；产物落 `Logs/game-agent/`（`m3-act-ready.json` / `m3-act-node.json` / `m3-act-verdict.json`）。

| 坑 | 现象 | 处置 |
|---|---|---|
| 只点 rect 中心点不到「部分遮挡」的控件 | `DemoQuick` 是全屏遮罩 `Mask` + 居中 `Panel` 的典型弹窗，点中心必然被 `Panel` 挡住 → 永远 `NODE_OCCLUDED`，而人类点的是面板外的遮罩区域 | `act` 支持可选 `point`（rect 内归一化 `[nx, ny]`，左上原点，0..1）；不给则中心优先，中心被挡时在 rect 内按离中心由近到远采样，取第一个命中目标自身或其后代的点，全部候选点都被挡才回 `NODE_OCCLUDED`（绝不穿透）。实际点随回执 `hitPoint` / `pointAdjusted` 返回（契约已按「只增不改」补这两个可选字段） |
| observe 的遮挡判定只测中心点 | 与上一条同源：`screen` 视图按「中心点是否被挡」剔除控件，`Mask` 这类中心被挡但四周可点的控件会从 `screen` 视图消失，Agent 看不到实际点得到的控件 | 遮挡判定改为与 click 选点同源（`GameAgentInput.HasReachablePoint`）：只要 rect 内存在命中目标自身或其后代的点就算未遮挡 |
| batchmode 分辨率固定 640x480 | `Screen.SetResolution` 与 `-screen-width/-screen-height` 在 batchmode + `-nographics` 下都不生效；Demo UI 按 750x1624 竖屏设计，`620x640` 的居中 `Panel` 在 640x480 下物理上盖满全屏，遮罩无处可点 | 验收执行器把实际分辨率写进 `m3-act-ready.json`；「点遮罩关闭弹窗」用例改用 Lua 测试钩子 `GameAgent.TestSetRectSize` 把 `Panel` 缩到 300x200，让遮罩露出可点区域（不改游戏资产，只在验收运行时改） |
| 幂等重放带错信封 id | `InjectReplayed` 重放缓存里的首次响应，信封 `id` 是第一次请求的 → 客户端等不到自己的 id（与 §0.20 节流缓存同一个坑） | 重放按当次 `request.Id` 重新包信封；延迟回执也要进幂等缓存（泵里用 wrapper send 存） |
| `CS.UnityEngine.Vector2` 也被 Lua 覆盖 | `Common/Tools/UnityEngine/Vector2.lua:327` 把 `CS.UnityEngine.Vector2` 换成纯 Lua 表，不能构造后赋给 `sizeDelta` | 测试钩子改用 `RectTransform:SetSizeWithCurrentAnchors(axis, float)`（不需构造向量） |
| `GameAgentJson` 没有 `AsFloat` | 只有 `AsDouble / AsLong / AsInt` | 需要 float 时 `(float)node.AsDouble(0d)`；写回用 `GameAgentJson.From((double)v)` |

### 0.22 M4 事件与等待实测踩坑（实现时直接避开）

M4 验收执行器：`Assets/Editor/GameAgent/Spikes/M4EventsHarness.cs`（batchmode `-executeMethod M4EventsHarness.RunBatch`，**不要加 `-quit`**；含 lua / pause / resume / unity-error 四个文件通道，交互式运行不退出编辑器）+ 外部冒烟 `Tools/game-mcp/scripts/events-smoke.mjs`；产物落 `Logs/game-agent/`（`m4-events-ready.json` / `m4-events-node.json` / `m4-events-verdict.json`）。

| 坑 | 现象 | 处置 |
|---|---|---|
| 订阅 `EventId.OpenUI / CloseUI` 会静默丢事件 | `EventManager:Broadcast` 在「CS 侧持有该 eventId 引用」时只走 `EventNotify.Fire*`，**不派发到 Lua 的 messenger**（`EventManager.lua:44-50`）；且 `Messenger` 的监听表是弱键（`Messenger.lua:57` `__mode="k"`），回调没有别的强引用会被 GC 掉 | 窗口开关改为**轮询 diff**：`WindowProvider.Collect()` 本来每帧就要读，比对「就绪窗口集合」的前后差异产出 `window.opened / window.closed`；零侵入、零丢事件，语义还更准（以「是否 Open 且 View 已绑节点」为准） |
| toast 不能改 `UIUtil` | `UIUtil.ShowTips` 是业务函数，包一层就等于改业务 | 改为轮询读 `UICommonMessageBar` 的 `Panel/msgItem{1,2}/doTween/Text` 当前文本，文本变化即产出 `toast`（本工程只有这一个提示条窗口） |
| 桥连上时窗口已经开着 | 首次轮询会把所有既有窗口当成「刚打开」灌进事件环 | 首次轮询**只记基线**不产出事件（窗口与 toast 各一份基线标记） |
| Lua 报错要订阅 `Logger.LogError` | 直接替换会吞日志 / 改行为 | 装**透传包装**：先原样调用原函数（异常照旧抛），再写缓冲；带重入保护，包装自身绝不打日志；`GameAgent.Reset()` 原样还原 |
| 一条 Lua 报错会进两次事件环 | `Logger.LogError` 既被 Lua 包装记一条（`source=lua`），又经 `CS.GameFramework.Log.Error` 触发 `Application.logMessageReceived` 记一条（`source=unity`） | 两条都保留，靠 `data.source` 区分；桥自己的日志（前缀 `[GameAgent]`）在 `logMessageReceived` 侧过滤掉，否则「拉取失败 → 记日志 → 又成一条 error」会自激 |
| `wait` 被队列 deadline 误杀 | 泵的默认 `deadlineMs=5000` 只管「排队多久没轮到」，却会把 `timeoutMs=60000` 的等待砍掉 | `wait` 跳过队列 deadline 判定，收敛上限只由自己的 `timeoutMs` 决定 |
| `events` 截断时游标会跳过事件 | `limit` 截断后若仍把 `lastSeq` 推到全局 seq，客户端下次拉取会漏掉剩余事件 | 截断时 `lastSeq` 只推进到**已返回的最后一条**，并回 `more: true`；未截断才推进到全局 seq。另回累计 `evicted`，客户端据此判断「可能漏过事件」 |
| observe 的节流缓存会给出落后于事件的 seq | 100ms 节流窗口内直接回缓存，但期间可能已有新事件入环 | 缓存建立时记下事件入环计数，计数变化即作废重采（契约要求「快照 seq ≥ 已发生事件」） |
| 全量快照不能每帧取 | `wait(until=stable)` 逐帧取 screen 快照会吃掉 8ms 帧预算 | `stable / node` 按 50ms 轮询；`event` 只读事件环，逐帧查（不取快照） |
| `ms > timeoutMs` 会永远不收敛 | 两个上限打架时让 timeout 悄悄赢掉，Agent 以为条件写错了 | 明确回 `INVALID_ARGS`，不静默截断 |
| **一个坏预制体就能刷爆事件环** | `UICommonMessageBar` 里有「Placeholder for referenced MonoBehaviour in Prefab instance」占位对象缺 `CanvasRenderer`，`GraphicRaycaster.Raycast`（`GraphicRaycaster.cs:323`）每次射线都抛 `MissingComponentException`。首轮验收一次跑了 **12457 条**，512 条环被刷爆（`evicted=3683`），`window.opened` / `toast` 全被淘汰，25 项里挂了 16 项 | error 事件**必须限流**：Unity 侧同键（`logType + message`）1000ms 内只记一条 + 全局每秒 20 条上限；Lua 侧同消息连续出现只记前 3 条。被抑制的条数累加，随下一条真正入环的 error 以 `data.suppressed` 带出（不静默丢弃）；`stackTrace` 截断到 1024 字符并标 `stackTruncated` |
| **桥自己的射线采样在制造异常** | observe 每帧对每个节点采 25 个候选点，每次 `es.RaycastAll` 都会触发上面那条异常 —— 等于桥自己每帧造几百条报错 | `GameAgentInput.SafeRaycastAll` 吞掉异常 + 熔断 30 帧；射线不可信时按「打不到任何元素」的保守语义处理（`TryClick` 落 direct 兜底，`HasReachablePoint` 视为未遮挡），绝不把异常冒出主线程泵 |
| **实现层抛异常会让请求挂死** | `observe` 20s 无响应，Node 侧只看到「请求超时」，完全无从判断是桥挂了还是环境坏了 | 泵的 `Tick` 三段（事件 / act / wait）各自兜底；`Process` 整体兜底，任何异常都回一条 `GAME_ERROR` 回执（含异常类型与 message）。**请求永不挂死** |

## 1. 模块边界与落位

```
Assets/Editor/GameAgent/                     C# 桥（Editor 程序集，天然不进包）
  GameAgentServer.cs      TcpListener + 最小 RFC6455（M0 已定），单连接，token 鉴权
  WebSocketCodec.cs       握手 / 帧编解码 / 客户端掩码 / 分片 / ping-pong-close（纯函数，可单测）
  GameAgentJson.cs        桥自带最小 JSON 编解码（**不用 LitJson**，原因见 §0.8）
  GameAgentPump.cs        EditorApplication.update 主线程泵 + 生命周期钩子 + 幂等/deadline/hello 门禁
  GameAgentProtocol.cs    JSON-RPC 精简版信封、method 表、GAP 错误码 → 三类码映射、hello/ping 分发
  GameAgentSession.cs     session.json 写入/清理、端口退避、陈旧判定
  GameAgentLog.cs         统一日志出口（Verbose 开关、token 掩码；Verbose 只读内存镜像，连接线程不碰 EditorPrefs）
  GameAgentObserve.cs     observe 分发、Lua 快照富化、归一化 rect、遮挡过滤（与 click 选点同源）、100ms 节流缓存、seq 分配、seq→digest 历史〔M2/M3〕
  GameAgentAct.cs         act 分发 + 契约前置 7 步 + click 执行 + 回执组装 + 回执延后一帧 + effects 收集〔M3/M4〕
  GameAgentInput.cs       选点（中心优先 / 显式 point / 被挡采样）+ 射线命中校验 + ExecuteEvents 注入 + direct 兜底 + 屏幕点射线查询〔M3/M5〕
  GameAgentFieldAct.cs    input / set 写入 + 回读校验 + 值未变补发回调（noop）+ 密码框拒绝〔M5〕
  GameAgentDrag.cs        drag 状态机（pointerDown → beginDrag → 逐帧 OnDrag → endDrag/pointerUp）、scroll/gesture 模式、中止带完成比例〔M5〕
  GameAgentPolicy.cs      风险分级 + gm 闸 + `ProjectSettings/game-agent-policy.json` deny 规则〔M3〕
  GameAgentEvents.cs      桥侧事件环（512 条 / 1MB / 单条 ≤4KB）、Lua 增量拉取、`logMessageReceived` 并入、`events` 方法、`CollectSince / CollectEffects`〔M4〕
  GameAgentWait.cs        `wait` 四条件（stable / node / event / ms）逐帧判定、延迟响应、超时附快照、暂停即回 GAME_PAUSED〔M4〕
  GameAgentQuery.cs       `query` / `manifest` / `describe` 三个只读 method：参数转发、gm 闸同步、atSeq 补齐、数组分页（cursor/limit）〔M6〕
  GameAgentInvoke.cs      `invoke`：Lua 出计划 → 桥逐步执行（复用 M3/M5 原语 + Evaluate 回调）、每步之间重新 Resolve、失败即停、dryRun 零注入〔M6〕
  GameAgentCapture.cs     帧末截图、降采样〔M9〕
  GameAgentLua.cs         LuaEnv.Global.GetInPath<LuaFunction> + Call<string> 统一包装；`GameAgent.*` 首次取不到时懒加载 provider
  GameAgentMenu.cs        菜单：开关、端口查看、导出 manifest 快照、allowGm 开关（EditorPrefs）
  Spikes/                 M0 探针执行器、M1 桥验收执行器、M2 观察验收执行器、M3 动作验收执行器、M4 事件验收执行器、M5 动词验收执行器（含夹具构建）、M6 Pack 验收执行器（可重跑）
  Tests/                  帧编解码 / JSON / 协议层 / 契约一致性的 EditMode 单测

Assets/Main/LuaScripts/Util/GameAgent/       Lua provider + Pack 注册 API（不新建顶层目录）
  GameAgentMain.lua       唯一入口：懒加载、请求分发、错误包装（全局表 GameAgent）
  Provider/Json.lua       自带 JSON 编解码（数组 / 对象 / null 显式表达，键序稳定；不用 rapidjson）
  Provider/NodeId.lua     nodeId 单一真源：生成 / 解析 / 反查 / 缓存
  Provider/WindowProvider.lua  窗口枚举与排序、层名、就绪判定
  Provider/Tree.lua       单次遍历 UGUI 树 + 原生交互 / 文本探测 + label 查找
  Provider/KindMap.lua    组件类 → kind / actions / 状态读取器（`Component/` 39 类 + `ComponentExt/` 4 类全覆盖）
  Provider/ControlProvider.lua  两路采集（Lua 组件表 + UGUI 补扫）与控件组装
  Provider/Digest.lua     规范化串 + FNV-1a 32 位
  Provider/Snapshot.lua   五视图组装与裁剪
  Provider/EventBuffer.lua  事件环 Lua 半边：512 条环形缓冲、窗口开关轮询 diff、toast 文本轮询、Logger.LogError 透传包装、PushEvent〔M4〕
  Registry.lua            Pack 注册 API：RegisterQuery / RegisterAction / RegisterAlias / RegisterSummary / RegisterStateProvider / RegisterHintsProvider / RegisterPolicy / RegisterPlaybook / RegisterEventType；注册期校验（必填字段、保留前缀、schema 合法性）、能力目录查询、别名解析〔M6〕
  Schema.lua              参数校验（类型/必填/范围/枚举/嵌套）与 describe 输出；另含注册期声明校验 CheckDeclaration〔M6〕
  Plan.lua                动作计划生成（macro 展开、`{{param}}` 代入、步骤校验）与条件评估（flow.expect / query.check / emit）〔M6〕
  CoreQueries.lua         内建 core.* 查询注册（core.session / flow / logs / errors / config），全部判空〔M6〕
  Pack/（可选）            本游戏 Pack：LianLianPack.lua 等（换游戏只重写这里，桥与网关零改动）

Tools/game-mcp/                             网关（独立 Node 工程，同仓但非 Unity 资产；已定不拆独立仓库）
  src/bridge/*            会话发现、WS 客户端、重连、协议映射
  src/tools/*             13 个 MCP 工具定义与参数 schema
  src/render/*            紧凑文本渲染器、截断/分页、双通道组装
  src/policy/*            风险闸、deny 规则、审计落盘
  src/clients/*           客户端适配表（配置写入方式）
  protocol/gap-v1.json    M0 冻结的协议契约（method / 错误码 / Snapshot / Receipt 字段）
  scripts/bridge-smoke.mjs   M1 桥冒烟（Node ≥ 22，零依赖）
  scripts/observe-smoke.mjs  M2 观察冒烟（Node ≥ 22，零依赖，带契约心跳）
  scripts/act-smoke.mjs      M3 动作冒烟（Node ≥ 22，零依赖，带契约心跳 + lua/pause/resume 文件通道）
  scripts/events-smoke.mjs   M4 事件与等待冒烟（Node ≥ 22，零依赖，带契约心跳 + lua/pause/resume/unity-error 文件通道）
  scripts/verbs-smoke.mjs    M5 动词冒烟（input / set / drag，29 项；带 lua/pause/resume 文件通道）
  scripts/pack-smoke.mjs     M6 Pack 冒烟（manifest / describe / query / 注册期校验 / alias / invoke，38 项；带 lua 文件通道）
  bin/game-mcp            init / doctor 子命令
```

- C# 落 `Assets/Editor/GameAgent/`：与既有 `Assets/Editor/UIRecognize/`、`Assets/Editor/VEngine/` 同级，不触碰运行时目录，也就不存在「C# 目录是否合规则」的争议。
- 网关放**本仓库** `Tools/game-mcp/`（母工程曾有 `Tools/`，本工程未包含；已定同仓，协议与桥同步演进），Node ≥ 18 + 官方 `@modelcontextprotocol/sdk`，构建产物单文件可分发；不引入运行时重依赖。`.gitignore` 需补 `Tools/game-mcp/node_modules`、`dist`。
- 守则短桩**只写仓库根 `CLAUDE.md`**（带标记块，幂等 / 可 `--remove`）；**不创建也不修改 `AGENTS.md`**。
- 桥开关：`Tools/Game Agent/Enabled`（EditorPrefs，默认关），端口与 `allowGm` 也走 EditorPrefs；不需要命令行参数（Editor-only）。

## 2. 运行时架构与线程模型

```
[game-mcp 网关]  ──WS──▶  GameAgentServer（socket 线程）
                             │ 解析 JSON-RPC、鉴权、限流、打时间戳
                             ▼  ConcurrentQueue<Request>
                        GameAgentPump（EditorApplication.update，主线程）
                             │ 1) 拉取 Lua 事件缓冲  2) 取快照（Lua）  3) 校验  4) 执行注入  5) 组回执
                             ▼
                        Lua 全局表 GameAgent（Util/GameAgent）── 读 UIManager / 组件表 / DataCenter
                             │  字符串进、字符串出（JSON）
                             ▼  结果 JSON 字符串
                        socket 线程写回（按 requestId 配对）
```

约束：

- **只有主线程碰 Unity API 与 Lua**；socket 线程只做 IO 与 JSON 解析。
- 泵在 `EditorApplication.update` 里跑：Play 模式下每帧一次；**`EditorApplication.isPaused` 为真时跳过动作执行**（只允许只读方法），并在回执 / 错误里回 `GAME_PAUSED`。
- 每个请求带 `requestId` 与 `deadlineMs`；执行前检查是否过期，过期直接回 `TIMEOUT`（不执行）。
- 命令串行执行（队列 FIFO），因此不存在「两个 Agent 同时点」的竞态；跨请求一致性靠 `seq`（§4.4）。
- 桥对同一 `requestId` 做幂等缓存（短 TTL），网关重试不重复执行动作。
- 生命周期：进入播放态 → 初始化 Lua provider（懒加载）→ 起 socket → 写 `session.json`；退出播放态 / `beforeAssemblyReload` / `quitting` → 关 socket、删文件、清队列（未完成请求回 `BRIDGE_UNREACHABLE`）。

## 3. 桥接协议（Bridge Protocol）

- 传输：WebSocket **文本帧**，单连接（第二个连接拒绝并回 `BRIDGE_BUSY`）。
- 消息：JSON-RPC 2.0 精简版——请求 `{ id, method, params }`，响应 `{ id, result | error: { code, message, data } }`；`error.data` 携带 GAP 错误码与 `hint`、可选 `snapshot`。
- 首帧必须是 `hello`：`{ token, gapVersion, client }`；校验失败立即关闭。响应 `{ gapVersion, capabilities: [...], game: {...}, session: { mode: "editor", paused } }`。
- 心跳：网关每 5s `ping`，桥 10s 内无消息即主动断开并清 `session.json`。

方法表（桥侧 method ↔ 设计草案能力）：

| method | params 摘要 | result 摘要 |
|---|---|---|
| `hello` | token, gapVersion | gapVersion, capabilities, game, session |
| `observe` | view, window?, node?, filter?, sinceSeq?, detail? | Snapshot |
| `query` | id, params?, cursor?, limit? | `{ atSeq, data, truncated? }` |
| `events` | since?, type?, limit? | `{ events: [...], lastSeq }` |
| `act` | verb(`click`/`input`/`set`/`drag`), node/alias, 动词参数, expectSeq?, requestId? | Receipt |
| `invoke` | id, params?, dryRun?, expectSeq? | Receipt（含 macro 每步子回执） |
| `wait` | until, timeoutMs, 条件参数 | `{ converged, waitedMs, state }` |
| `screenshot` | node?, annotate?, maxWidth? | `{ mime, base64, rect? }` |
| `describe` | kind, id | 声明详情 |
| `manifest` | section? | 能力目录 |
| `ping` | — | `{ timeMs, seq, paused }` |

错误码到 JSON-RPC 的映射：GAP 码放 `error.data.code`；JSON-RPC `code` 只用三类（`-32602` 参数错、`-32000` 业务失败、`-32001` 桥不可用），便于网关统一处理。新增 `GAME_PAUSED`（Editor 播放暂停）。

## 4. 数据模型落地

### 4.1 nodeId 生成算法（Lua provider 内）

1. 窗口段 = `UIWindow.Name`（§0.1）。
2. 路径段 = 从组件 `transform` 向上回溯到窗口根（`window.View.gameObject.transform`），逐级取 `name`，用 `/` 连接，**不含根名**；同名兄弟按 `GetSiblingIndex` 顺序加 `[n]`（n 从 2 起，仅冲突时加）。
3. 动态单元（列表 cell）：路径后追加 `[<key>]`；无业务键时用 `[#<index>]`。`key` 取自组件 `GetParam()` 或 Pack 注册的 cellKey 提取器。
4. 结果缓存：以 `InstanceID + 窗口实例` 为键缓存路径，组件销毁时失效；窗口重开则重新计算（窗口根相同则复用）。
5. 反查：`nodeId → (window, transform)` 先按窗口段定位窗口，再按路径 `Transform.Find`（**用字符串重载，不用 `_ToID` 驻留**），失败回退到「扫描窗口组件表匹配缓存」。

稳定性承诺：同一 prefab 内 nodeId 稳定；跨 prefab 改版可能变化——由 Pack 的 alias 屏蔽（设计草案 §3.1）。

### 4.2 Control 采集：两路来源

| 来源 | 遍历方式 | 优先级 |
|---|---|---|
| Lua 组件表 | `window.View.components`（`UIBaseContainer.lua:145` 登记）按 InstanceID → 组件类 | 高（业务已认领的控件，语义明确） |
| UGUI 补扫 | **Lua 侧**单次遍历窗口 UGUI 树（`Provider/Tree.lua`），逐节点探测 `Button / Toggle / Slider / InputField / TMP_InputField / ScrollRect / Dropdown / TMP_Dropdown` 及实现 `IPointerClickHandler` 的组件，仅补 Lua 未认领的节点 | 低（仅补 Lua 未绑定的） |

> **M2 落地修正**：原计划把补扫放桥 C# 侧，实际放在 Lua 侧——nodeId 路径算法只有 Lua 一份实现（`Provider/NodeId.lua`），补扫命中的节点必须与组件表命中的节点走同一套路径规则，否则同一控件会出现两种 id。桥侧只负责几何与命中（rect / 遮挡），因为 `Common/Tools/UnityEngine/Vector3.lua:699` 把 `CS.UnityEngine.Vector3` 覆盖成纯 Lua 表，Lua 侧 `typeof` 与 `GetWorldCorners` 的 `Vector3[]` 都用不了。

**instanceId 语义（易踩）**：UI 框架组件表的键是 `gameObject:GetInstanceID()`，而 `transform:GetInstanceID()` 是另一个值。树索引必须同时给两份（`byId` / `byGoId`），控件条目上的 `instanceId` 一律用 **gameObject 的 id**——桥侧 `EditorUtility.InstanceIDToObject(id)` 要能取到 GameObject 才能算 rect。

**冗余去重**：仅靠 `IPointerClickHandler` 命中、且祖先已被 Lua 组件表认领的节点不单独成控件（按钮里的文字 / 图标常带转发点击的处理器，单列会出现「同一控件两个 id」，Agent 不知道该点哪个）；祖先被认领但自身有原生交互组件的（真按钮嵌在 cell 里）照常保留。计数进 `stats.skippedRedundant`。

组件类 → `kind` 映射（Lua 侧组件目录 `Framework/UI/Component/` 39 类 + `ComponentExt/` 4 类，**M2 T2.6 已全量落地**，真源 `Provider/KindMap.lua`）：

| Lua 组件（`__cname`） | kind | 可用 actions | 标签 / 状态来源 |
|---|---|---|---|
| `UIButton` | `button` | `ui.click` | `unity_uibutton.interactable`、`stopClicking`（进 `hint`）、`safeClickMode` → `safeClick` |
| `ComponentExt/UIButton_LongPress` | `button` | `ui.click`、`ui.longPress` | `longPress` |
| `UIEventTrigger` | `button` | `ui.click` | `eventTrigger`；`unity_event_trigger.enabled` |
| `UIToggle` | `toggle` | `ui.set` | `unity_uitoggle.interactable / isOn` |
| `UIInput` / `UITMPInput` | `input` | `ui.input`、`ui.clear` | `text`、`interactable`、`characterLimit`；密码框打 `password` 标签并进 `hint`（动作侧一律 `POLICY_DENIED`） |
| `UISlider` | `slider` | `ui.set` | `value`、`min/max` |
| `UIDropdown` / `UITMPDropdown` | `select` | `ui.set`（按 value / index） | `value`、选项文本 |
| `UIScrollPage` | `tab` | `ui.set`、`ui.drag` | 页位读内部 `ScrollRect.horizontalNormalizedPosition`（`currentPageIndex` 是 private） |
| `UIScrollRect` | `scroll` | `ui.drag`、`ui.scroll` | `normalizedPosition`、内容尺寸 |
| `UIScrollView` / `UIScrollViewEx` / `UnlimitedScrollView` / `UILoopListView2` / `GridInfinityScrollView` / `HorizontalInfinityScrollView` | `list` | `ui.drag`、`ui.scroll` | `loop` / `dataDriven` / `unlimited` / `virtual` / `grid` / `horizontal` 标签 |
| `UIScrollViewExclusive` | `scroll` | `ui.drag` | `exclusive` |
| `UIText` / `UINewText` / `UITextMeshProUGUI` / `UITextMeshProUGUIEx` / `NewTMPText` / `UITweenNumberText` | `label`（只读） | — | 文本内容 |
| `UIImage` / `UIRawImage` / `UICanvas` / `UICanvasGroup` / `UIShadow` / `UIOutline` / `UILayoutElement` / `UIHorizontalOrVerticalLayoutGroup` / `UIAnimator` / `UISimpleAnimation` / `UISpine` / `CircleImage` / `UIPlayerHead` / `UIPlayerHeadNew` / `UICommonHead` / `UIBoxCollider2D` / `UILayerComponent` / `ComponentExt/UIEmpty4Raycast` / `ComponentExt/GetHDRIntensity` | 不进 controls | — | — |

> 两个 `__cname` 与文件名不一致的类：`UIUnlimitedScrollView.lua` → `UnlimitedScrollView`、`UINewTMPText.lua` → `NewTMPText`（映射表按 `__cname` 查）。
> 未登记的组件类不猜 `kind`，只进 `_unknownClasses` 供映射表完备性检查（技术实现 R3）。

- `label` 文本读取要**去富文本标签**、截断（默认 40 字符）、保留原始值在 `view=node` 详情里。
- `rect`：**桥侧**按 `instanceId` 取 `RectTransform` → `GetWorldCorners` → 目标 Canvas 相机投影到屏幕 → 归一化到 `[0,1]`（以 `Screen.width/height` 为准，左上原点）；面积为 0 / 对象已销毁的 `rect` 留 `null` 且不进 `screen` 视图。遮挡同样在桥侧用 `EventSystem.RaycastAll` 判定（命中自身或后代算未遮挡）。
- 列表虚拟化（`UILoopListView2` 等）只存在可见 cell：cell 的 `nodeId` 带 `[key]`；不可见项通过 `ui.scroll` / `ui.drag` 滚出后再观察。
- 排序：`screen` 视图按「层级 OrderInLayer 降序 → 窗口栈顶优先 → 视觉从上到下、从左到右」排序，让 Agent 先看到最上层。

### 4.3 Snapshot 组装

- `screen`：`flow` + `windows`（自顶向下）+ `controls`（可操作项，上限 40）+ `gameplay`（Pack summary）+ `hints` + `flags`。
- `window`：指定窗口全量控件（含 `label`、禁用项 + 禁用原因、`rect`、`value`、`cell`）。
- `node`：单控件全字段 + 所属窗口 / 列表上下文 + 父子链（最多 3 层）。
- `tree`：窗口原始 UGUI 层级（深度与节点数上限裁剪）；可参考既有 `UIManager:DumpUIHierarchy()`（`UIManager.lua:1195`，仅深度 2，桥自己实现更深的版本）。
- `diff`：与 `sinceSeq` 比较，返回增删改的窗口 / 控件 / flow / flags。
- `flags.busy`：由「窗口处于 `Loading`、有 `CloseTimer`、正在播开关动画（`PlayMoveInAnim/PlayMoveOutAnim`）、Pack 声明的异步流程」任一为真推出；`inTransition` 同源。
- `session.paused`：来自 `EditorApplication.isPaused`；`flags` 里同步给一个 `paused` 位，便于 Agent 一眼看到。
- 裁剪：超限按 §4.2 排序截断，返回 `truncated: { more, shown, total }`；`gameplay` 摘要超长时只保留 Pack 标记为 `primary` 的字段。

### 4.4 seq 与 digest

- `seq`：**由桥（C#）统一分配**的单调计数器。Lua 侧事件缓冲带自己的本地序号 `lseq`；桥每帧拉取新事件并映射为全局 `seq`，`observe` 前先拉一次，保证「快照的 seq ≥ 已发生事件」。`events.since` 用全局 seq。
- `digest`：对「`flow` + 窗口栈（id/state/layer）+ 每个控件的（id + 状态位 + value 摘要）+ flags」规范化排序后做 FNV-1a。**M2 落地用 32 位**（`0x811c9dc5 / 0x01000193 / 0xFFFFFFFF`）：Lua 5.3 的十六进制整数字面量超过 2^63 会退化成 float，64 位 FNV 的 `0xcbf29ce484222325` 与 `&` 一起用会直接报错。用途：`game_wait.until=stable` 与 `diff` 的廉价比较。digest 由 Lua provider 计算（它最清楚状态来源），桥只做透传与比较。
- 控件状态变化检测：不做全量轮询。来源三路——`EventId.OpenUI/CloseUI`（窗口级）、组件 `OnEnable/OnDisable` 与 `SetActive` 的**观察钩子**（在 provider 层包一层，见 §6）、Pack 显式事件。无法挂钩的变化（如纯数据驱动的文本刷新）由 `screen` 视图按需重算，不保证逐帧一致——这正是 `digest` 只覆盖关键状态的原因。

### 4.5 事件环（拉取式）

- **Lua 侧**（`Provider/EventBuffer.lua`）：512 条环形缓冲，条目 `{ lseq, type, data }`（`t` 由桥补，避免 Lua 侧取时间）。三路来源：
  - `window.opened / window.closed`：**轮询 diff**（`WindowProvider.Collect()` 的就绪窗口集合前后比对），不订阅 `EventManager`——原因见 §0.22；
  - `toast`：读 `UICommonMessageBar` 的 `Panel/msgItem{1,2}/doTween/Text` 当前文本，变化即产出（不改 `UIUtil`）；
  - `error`：`Logger.LogError / LogErrorFormat` 的**透传包装**（`data.source = "lua"`）；
  - `gameplay.*`：`GameAgent.PushEvent(type, dataJson)`（Pack 与验收钩子）。
  - **首次轮询只记基线**，不把既有窗口 / 已在显示的提示当成新事件。单条 `data` 编码后超 4KB 时改存 `{ truncated, originalBytes, preview }`，不丢事件。
- **桥侧**（`GameAgentEvents.cs`）：每帧（及每次 `observe` / `events` 前）调 `GameAgent.DrainEvents(lastLseq)` 拉增量，**用与快照同源的 `GameAgentObserve.NextSeq()` 分配全局 `seq`** 并入桥事件环（512 条 / 1MB / 单条 ≤ 4KB）；`Application.logMessageReceived` 的 Error / Exception / Assert 直接入环（`data.source = "unity"`，过滤桥自己 `[GameAgent]` 前缀的日志防自激）。
- `events(since, type, limit)` → `{ events, lastSeq, more, evicted }`：返回前强制拉一次 Lua 缓冲；`limit` 截断时 `lastSeq` 只推进到已返回的最后一条并回 `more: true`；`evicted` 是累计淘汰数，客户端据此发现「可能漏过事件」。
- observe 的节流缓存建立时记下事件入环计数，计数变化即作废——保证契约要求的「快照 seq ≥ 已发生事件」。
- 内置事件类型：`window.opened / window.closed / toast / error / flow.changed`；Pack 自定义 `gameplay.<name>`。
- 延迟上限：拉取式意味着事件最多晚一帧；`game_wait.until=event` 基于桥侧事件环游标，不会漏事件。
- 泵的固定顺序：**先拉事件 → 再推进 act 延迟回执 → 再推进 wait**（act 的 `effects` 要收「到下一帧泵为止」的事件，wait 的事件游标靠它）。

### 4.6 回执（Receipt）组装

- `effects` 收集窗口：动作执行后**到下一帧泵**为止，期间进入桥事件环的 `window.opened/closed`、`toast`、`error`、`flow.changed` 全部并入回执 `effects`（去重、截断 10 条）。
- `state`：回执内置 level-0 摘要（`flow` + 窗口 id 列表 + flags + `paused`），避免 Agent 为确认结果再调一次 `observe`。
- `digestBefore / digestAfter`、`atSeq`、`elapsedMs`、`risk`、`bypassUi`、`dryRun` 按设计草案 §3.7 填。
- click 额外带 `hitPoint`（rect 内归一化 `[nx, ny]`）与 `pointAdjusted`（是否偏离中心），见 §5.1 选点。

## 5. 动作执行管线

统一前置（每个动作都走）：

1. 解析目标：`nodeId` 或 `@alias` →（窗口, transform, 组件）——由 `GameAgent.Resolve` 返回（含 `rect`、`kind`、状态）。
2. 存在性：窗口不在 `UIManager.windows` 或 `State ~= Open` → `NODE_NOT_FOUND`；路径找不到 → `NODE_NOT_FOUND`。
3. 可见性：`activeInHierarchy` 为假或 `rect` 面积为 0 → `NODE_NOT_VISIBLE`。
4. 可用性：原生 `interactable` 为假或 `stopClicking` → `NODE_DISABLED`（附原因）。
5. `expectSeq` 校验：不一致 → `NODE_STALE` + 最新 `screen` 快照，不执行。
6. 风险与策略：risk 等级 + policy deny 规则 + `gm` 开关（§8.3）二次校验 → `POLICY_DENIED`。
7. `EditorApplication.isPaused` → `GAME_PAUSED`（只读方法不受影响）。
8. `dryRun`：只做 1–7 与「将执行什么」的描述，返回 `executed: false`。

### 5.1 click

1. **选点**：目标 `RectTransform` 上取点 —— 显式 `point`（rect 内归一化 `[nx, ny]`，左上原点，0..1）优先；不给则先取中心，中心被更高层元素挡住时在 rect 内按「离中心由近到远」采样（中心 + 三档内缩 3x3 网格，共 25 个候选点）。选点只影响「点哪里」，不影响遮挡语义：全部候选点都被别的元素挡住 → `NODE_OCCLUDED`，绝不穿透。
2. 屏幕点：`RectTransform.GetWorldCorners` 插值 → 目标 Canvas 相机（`UIManager:GetUICamera()`，`UIManager.lua:1134`；`Canvas.renderMode = ScreenSpaceCamera`）投影为屏幕点。
3. 构造 `PointerEventData`（`position`、`button = Left`、`clickCount = 1`、`pointerId = PointerInputModule.kMouseLeftId`、`pressPosition`），`EventSystem.current.RaycastAll(ped, results)`。
4. 命中校验：首个结果若不是目标节点或其子节点 → `NODE_OCCLUDED`（回执附遮挡者 nodeId / 窗口，便于 Agent 先关弹窗）。
5. 派发：`ExecuteEvents` 依次 `pointerEnterHandler`、`pointerDownHandler`、`pointerUpHandler`、`pointerClickHandler`、`pointerExitHandler`（按需）。
6. 若目标无原生 `Button`（如 `UIEventTrigger`），按其 handler 接口派发；仍无响应则 `direct` 兜底（`UIButton:Click()` / `onClick.Invoke()`），回执标 `bypassUi: true`。
7. 尊重 `stopClicking`（§0.6）：命中保护 → 失败回执 + toast 事件。
8. 回执带上实际点击点：`hitPoint`（rect 内归一化）与 `pointAdjusted`（是否偏离中心），Agent 可据此判断是否点到了预期位置。

### 5.2 input

1. 目标须为 `UIInput`（原生 `InputField` / `TMP_InputField`）。
2. 激活输入框（`ActivateInputField`），写入 `text`（走 `SetText` / value 赋值 + 触发 `onValueChanged`），按需 `submit: true` 触发 `EndEdit`（`onEndEdit`）。
3. 限制：旧输入栈下 IME / 中文输入不可控，**`text` 只接受已合成字符串**；超 `characterLimit` 截断并在回执 `hint` 说明；密码框（`contentType = Password`）一律 `POLICY_DENIED`。
4. 校验：写入后回读 `text`，与期望不一致 → `GAME_ERROR`（附实际值）。

### 5.3 set

- `toggle`：`isOn` 赋值 + `onValueChanged.Invoke`（若值未变则仍派发一次，回执标注 `noop: true`）。
- `slider`：`value` 赋值 + `onValueChanged`；`min/max` 越界 → `INVALID_ARGS`。
- `select`（Dropdown / 页签 / `UIScrollPage`）：按 `value`（文本）或 `index` 定位；选项不可见时先滚动到可见（`ui.scroll` 内部实现），失败 → `NODE_NOT_VISIBLE`。
- 统一「写入后回读」校验，结果进回执 `valueAfter`。

### 5.4 drag

1. `from` / `to` 可为 nodeId、`@alias` 或归一化点 `{x, y}`；解析为屏幕点。
2. 派发 `pointerDown`（from 命中对象）→ 按 `durationMs`（默认 300ms，上限 3000ms）**逐帧插值** `IDragHandler.OnDrag`（每帧更新 `ped.position`、`delta`，由 `EditorApplication.update` 泵驱动）→ `pointerUp` / `IEndDragHandler`。
3. 滚动列表优先用 `ScrollRect` 语义（`normalizedPosition` 变化 + `onValueChanged`），手势型玩法走真实拖拽事件；两者在回执里标 `mode: "scroll" | "gesture"`。
4. 中途目标被销毁 / 失活、或 Editor 被暂停 → 中止并回 `GAME_ERROR` / `GAME_PAUSED`（附已完成比例）。

**M5 落地补充（实现时踩到的三件事）**

1. `input` / `set` 不走指针注入：直接写原生组件的值，由组件自己派发 `onValueChanged` / `onEndEdit`。
   因此回执 `bypassUi` 恒为 `true`——与玩家点击走的是同一段组件代码，但不是同一段输入通路，别把它读成「与玩家完全同通路」。
2. Unity 的 `InputField.SetText` / `Toggle.isOn` / `Dropdown.Set` 在**值未变时会静默早退**，不派发回调。
   桥统一补发一次并回执标 `noop: true`，否则「写入成功但监听者没反应」会被误判成桥坏了。
3. `ScrollRect.OnBeginDrag / OnDrag` 读的是 `eventData.position` 与 `eventData.pressEventCamera`，
   而 `pressEventCamera` 由 `pointerPressRaycast.module` 推导——起点射线结果必须原样挂到 `PointerEventData` 上，
   自己造一个空 `RaycastResult` 会让滚动列表一帧都不动。滑条同理（`Slider.OnDrag` 用 `pressEventCamera` 换算本地坐标）。

### 5.5 invoke（自定义动作：Lua 出计划，桥执行）

- **不做 Lua→C# 回调**（§0.18）。流程：
  1. 桥调 `GameAgent.Plan(id, paramsJson, dryRun)` → 返回 `{ kind: "macro"|"handler", steps: [...], risk, precondition }`；`handler` 型直接返回 `{ kind: "handler", result }`（Lua 内部执行完，纯数据返回）。
  2. `macro`：桥逐步执行——`ui.click / ui.input / ui.set / ui.drag / ui.wait` 由桥用 §5.1–5.4 的注入原语执行；`flow.expect`、`query.check`、`emit` 由桥回调 `GameAgent.Evaluate(stepJson, stateJson)` 判定 / 执行（仍是 C#→Lua 单向）。
  3. 每步之间重新 `Resolve` / 取状态（不假设上一步之后的界面），因此 macro 内部不使用外部 `expectSeq`。
- 步骤参数支持 `@alias` 与 `{{param}}` 占位（由 `Plan` 阶段代入）。
- 失败即停：任一步失败则终止，返回已完成步骤列表 + 失败步详情（`stepIndex`、`nodeId`、`code`、`hint`）。
- `dryRun`：逐步做「可解析 + 前置校验」，不执行注入，返回将执行的步骤序列与风险。
- handler：Pack 注册的 Lua 函数，签名 `(params) → result`，在 `Plan` 内用 `xpcall` 执行；错误文本与 `debug.traceback` 截断（≤ 1KB）后回 `GAME_ERROR`；`bypassUi` 按声明回填。

### 5.6 wait

`wait` 是只读方法但天然异步：请求进 `GameAgentWait` 的 Pending 队列，由主线程泵每帧推进，响应经泵的 `deferredSend` 发出（延迟响应同样进幂等缓存）。

- `stable`：按 50ms 轮询取 screen 快照比对 `digest`；连续 150ms 未变且 `flags.busy == false` → 收敛（`busy` 期间重置稳定计时）。
- `node`：按 50ms 轮询 `observe(node)`；`visible` = 控件可见，`enabled` = 可见且可用，`gone` = `NODE_NOT_FOUND`。
- `event`：从注册时的全局 `seq` 起，逐帧查桥事件环（不取快照），按 `type` 与可选 `where`（对 `data` 字段做等值过滤）匹配；不漏事件。
- `ms`：纯延时，硬上限 5000ms，且不得大于 `timeoutMs`（否则回 `INVALID_ARGS`，不静默截断）。
- 全部带 `timeoutMs`（默认 5000，上限 60000）；超时回 `TIMEOUT` 并附当时 screen 快照。
- Editor 暂停时 `wait` 不可能收敛 → 立即回 `GAME_PAUSED`（不空等；请求时与等待中都判）。
- `wait` 跳过泵的队列 deadline 判定：队列 deadline 只管「排队多久没轮到」，收敛上限由 `timeoutMs` 决定。

### 5.7 幂等与并发

- `requestId` 幂等缓存（TTL 30s，容量 256）：重复请求返回首次回执（标 `replayed: true`）。重放必须按**当次** `request.Id` 重新包信封（缓存里的信封 id 属于首次请求），延迟回执同样进缓存。
- `expectSeq` 语义见 §5 前置步骤 5。

## 6. Lua Provider 契约（全局表 `GameAgent`）

桥通过 `Env.Global.Get<LuaTable>("GameAgent")` 取表，函数用 `LuaFunction.Call<string>(...)` 调用；**参数与返回值一律 JSON 字符串**（`nil` 表示无结果）。

| 函数 | 说明 |
|---|---|
| `Hello()` | game 元信息、capabilities、Pack 概览 |
| `Manifest(section)` | 能力目录（`all\|queries\|actions\|playbooks\|states\|events\|aliases`） |
| `Describe(kind, id)` | 单项详情（参数 schema、前置、风险、示例） |
| `Observe(view, argsJson)` | 快照（nodeId 生成、控件采集、裁剪、digest 都在 Lua 侧） |
| `Query(id, argsJson)` | 只读查询 |
| `Resolve(nodeIdOrAlias)` | 供桥注入前解析目标（窗口、transform 路径、组件信息、`rect`、状态、kind） |
| `Plan(id, argsJson, dryRun)` | 自定义动作：返回 macro 步骤计划或 handler 结果 |
| `Evaluate(stepJson, stateJson)` | macro 中非注入类步骤的判定 / 执行（`flow.expect` / `query.check` / `emit`） |
| `DrainEvents(lastLseq)` | 拉取 Lua 侧事件缓冲新增条目 |
| `Policy()` | Pack 声明的策略段（deny 列表、risk 覆盖） |

Pack 注册 API（模块 `Util.GameAgent.Registry`，单文件 `Registry.lua`；Pack 文件 `require` 它，或由 `GameAgentMain` 把表传给 Pack 的注册函数）：

- `Registry.RegisterQuery{ id, title, summary, params, result, cost, fn }`；内建 `core.*` 走 `RegisterBuiltinQuery`（绕过保留前缀检查）
- `Registry.RegisterAction{ id, title, summary, params, result, risk, availableIn, kind = "macro"|"handler", steps | fn, bypassUi, examples }`
- `Registry.RegisterAlias("@nav.shop", "Main#Panel/BtnShop", "打开商店")`
- `Registry.RegisterSummary(fn)`、`RegisterStateProvider(fn | { id, title, fn })`、`RegisterHintsProvider(fn)`、`RegisterPolicy{...}`、`RegisterPlaybook{ id, title, steps }`、`RegisterEventType{ id, title, summary, data }`
- `GameAgent.PushEvent(type, data)`（写入 Lua 事件缓冲，供桥拉取）
- 声明校验：注册时即校验必填字段与 id 命名空间（禁占用 `ui./core./gm.` 保留前缀，除非 `gm.` 且桥 `allowGm` 打开）；`risk` 缺省按 `state_changing`（设计草案 §3.4）；`bypassUi` 缺省按 kind 推（handler `true` / macro `false`，与 `Plan.Build` 保持一致）；自定义事件类型必须 `gameplay.` 前缀（否则 Pack 可以伪造 `window.opened` / `toast`）。
- `params` schema 用受限子集：`string / int / number / bool / enum / array / object`，字段含 `required / default / min / max / values / desc`，供 `Schema.lua` 做校验与 `describe` 输出。

M6 落地补充（实现与设计草案的差异 / 踩坑）：

- **`query` 的参数分层**：`params` 是查询自己的参数（参与 schema 校验），`cursor / limit` 是桥侧数组分页，**不下发给 Lua**。混在一起会让 `core.logs` 这种自己声明了 `limit` 的查询把分页参数当成自己的参数。
- **步骤形状**：动词参数收进 `params` 子对象，桥按 `verbParams.<verb>` 组装 act 请求。原因是步骤自身的 `kind`（`ui.set`）与 set 动词的 `kind` 参数（`toggle/slider/select`）同名，平铺必然撞车。`until` 是 Lua 关键字，Pack 必须写 `["until"] = "stable"`。
- **`@alias` 不在 Plan 阶段展开**：macro 每步之间要重新 Resolve，提前展开会把「此刻的 nodeId」固化成「声明时的 nodeId」，窗口一改版就全错。
- **invoke 的推进位置**：下一步由 `GameAgentInvoke.Tick` 启动，**不在 act / wait 的延迟回执回调里启动**（那会让 Pending 列表边遍历边增长）；回调只记录结果。
- **invoke dryRun 必须把 `dryRun: true` 透传给 act 请求**，否则 act 会真的注入，「零注入」不成立。
- **错误码不靠中文消息前缀反推**：`runQuery` 直接返回 code。`string.sub(err, 1, 9)` 按字节切只拿到「参数不」，永远匹配不上「参数不符」（UTF-8 下 4 个汉字是 12 字节）。
- **验收文件通道**：`GameAgentJson.From(string)` 造的是「字符串节点」不解析，ack 里要先 `TryParse` 再塞，否则客户端读 `ack.json.ok` 永远是 `undefined`。
- **observe 节流缓存**：单槽、key = `view/window/node/detail`、100ms、事件环新增即作废。验收里连读两次同参数快照只会拿到同一份（探针类断言必须换 key）。

加载与容错：

- 懒加载：桥首次请求时 `require "Util.GameAgent.GameAgentMain"`；`package.loaded` 命中即复用。
- 每个入口用 `xpcall` 包裹；错误统一 `Logger.LogError`（进 `core.errors`）并回 `GAME_ERROR`（截断 traceback ≤ 1KB）。
- 全部读操作判空：`DataCenter.GuideManager`（存根）、`LuaEntry.Player`（登录前可能为 nil，见 `Assets/CLAUDE.md`）、Pack 未注册时的 `flow / gameplay`。
- 不改 `Global.lua`、不改 `UIWindowNames / UIConfig`、不包装 `UIUtil` / `UIManager` 业务函数；事件只订阅不拦截。

## 7. 传输实现约束（Editor-only）

### 7.1 传输：`TcpListener` + 最小 RFC6455（HttpListener 的 WS 升级已实测不可用）

- **已定**：`TcpListener` 监听 `127.0.0.1:<port>`，自行完成 WebSocket 握手（`Sec-WebSocket-Key` + GUID → SHA1 → base64）、帧解析与**客户端掩码解码**、分片重组、ping / pong / close、UTF-8 校验、Origin 校验。
- **不采用 `HttpListener`**：M0 实测其普通 HTTP 可用，但 `AcceptWebSocketAsync` 在 Editor Mono 下抛 `NotImplementedException`（详见 §0.13）。契约与选型已写入 `Tools/game-mcp/protocol/gap-v1.json` 的 `transport` 段。
- 通用约束：单连接、文本帧、单帧 ≤ 1MB、单消息 ≤ 8MB（截图独立上限 16MB，超限 close 1009）；`NoDelay = true`；不做 permessage-deflate；accept 线程 + 单连接读线程 + 发送锁。
- 端口：43110 起逐个试探至 +20；被占用则退避；实际端口写进 `session.json`。

### 7.2 平台矩阵

| 平台 | 支持 | 备注 |
|---|---|---|
| Unity Editor（macOS / Windows）Play 模式 | ✅ 唯一目标 | P0 全部验收在此完成 |
| Android / iOS / PC 独立包 / WebGL / 微信小游戏 | ❌ 不支持 | 桥在 Editor 程序集，Player 构建不含；设计草案已列为非目标 |

### 7.3 会话文件

- 路径：`<工程根>/Temp/game-agent/session.json`；字段 `{ pid, port, token, gameId, projectPath, mode: "editor", startedAt, gapVersion, allowGm }`；权限 600。
- 写入时机：进入播放态、桥就绪（Lua provider 加载成功）后一次性写入；端口变更重写。
- 清理：`playModeStateChanged(ExitingPlayMode)`、`AssemblyReloadEvents.beforeAssemblyReload`、`EditorApplication.quitting`、Editor 崩溃后下次启动（按 `pid` + `startedAt` 判陈旧）——四种情况都要覆盖。
- `allowGm` 由 Editor 菜单开关（`EditorPrefs`）决定，**不**从网络侧设置。

## 8. 网关实现（game-mcp）

### 8.1 选型与形态

- Node ≥ 18 + `@modelcontextprotocol/sdk`；TypeScript；打包为单文件（`dist/game-mcp.js`）便于各客户端以 `node <path>` 启动；无其他运行时依赖。
- 两种传输：stdio（默认）与 Streamable HTTP（本机端口 + token）。二者共用同一套工具与桥客户端。
- 无状态：进程内只缓存「当前桥连接 + 最近一次快照摘要（用于 diff / 截断判断）」，不作为事实来源。

### 8.2 工具 → 桥方法映射

| 工具 | 桥方法 | 备注 |
|---|---|---|
| `game_help` | `manifest`（section=all）+ 网关内置守则文本 | 守则文本随网关版本走，`quickstart` 段来自 Pack |
| `game_manifest` | `manifest` | 裁剪：默认只回 id + 一句话，`detail=true` 才带 schema |
| `game_describe` | `describe` | 原样透传 + 风险等级高亮 |
| `game_observe` | `observe` | 渲染为紧凑文本 + structuredContent |
| `game_query` | `query` | 分页游标透传 |
| `game_events` | `events` | 默认 `since` = 上次调用返回的 `lastSeq`（会话内记忆，仅为省 token） |
| `game_screenshot` | `screenshot` | 转 MCP image content block；失败降级为文本说明 |
| `game_wait` | `wait` | — |
| `game_click` / `game_input` / `game_set` / `game_drag` | `act` | 动词参数映射；`expectSeq` 透传 |
| `game_invoke` | `invoke` | `dryRun` 透传；macro 子回执在文本里逐条列出 |

### 8.3 策略闸与审计

- 策略来源：网关侧 `policy.json`（可放在工程根 `Tools/game-mcp/policy.json`）＋ 桥侧 `GameAgent.Policy()`（双侧校验，桥为准）。
- 规则：`denyActions`（id 或前缀）、`denyRisk`（等级集合）、`denyNodes`（nodeId / alias 模式）、`allowGm`（默认 false）、`requireConfirmRisk`（默认 `["irreversible","external"]`）、`maxStepsPerMinute`（默认 120）。
- 确认机制：网关在 `requireConfirmRisk` 命中时**不自动拒绝**，而是返回 `POLICY_DENIED` 且 `hint` 明确「需用户确认后带 `confirm: true` 重试」；`confirm` 不进入桥协议（纯网关侧语义），避免 Agent 自行绕过。
- 审计：`Logs/game-agent/<YYYY-MM-DD>.jsonl`（网关写），每条 `{ ts, session, tool, actionId, target, params(脱敏), risk, ok, code, seqBefore, seqAfter, elapsedMs }`；`gm.*` 与 `bypassUi` 打标。

### 8.4 输出渲染

- 文本渲染模板（`screen` 视图示例结构）：头部一行 `flow/state + seq + flags(含 paused)`；窗口列表（层 + 标题 + modal 标记）；控件按排序输出 `id · kind · label · state`（每行 ≤ 120 字符）；`hints` 单独段；`gameplay` 摘要单行 JSON。
- 截断：按 token 预算（`screen` ≈ 800）优先丢弃 `label` 文本细节、其次丢弃次要控件，最后 `gameplay` 非 primary 字段；必须保留 `truncated` 提示与 `more` 游标。
- 双通道：`content[0].text` 为上述渲染结果；`structuredContent` 为原始对象（含 `schema: "gap/1"`）。
- 错误结果：`isError: true`，文本首行 `✗ <code> <message>`，次行 `hint`，必要时附 `state` 摘要。

### 8.5 会话发现、init 与 doctor

- 发现：读 `<cwd 或 --project>/Temp/game-agent/session.json`；按 `projectPath` 匹配；多候选报 `BRIDGE_BUSY` 并列 pid；`GAME_AGENT_SESSION=<pid>` 覆盖。
- `game-mcp init [--agent claude-code|codex|workbuddy|antigravity|generic|all]`：按内置客户端适配表写 MCP 配置（幂等替换同名 server）；**带标记的短桩块只写仓库根 `CLAUDE.md`**（`<!-- game-agent:begin/end -->`，可重复运行、`--remove` 清除）——**不创建也不修改 `AGENTS.md`**（使用者在外部自行处理），其他客户端仅输出可人工粘贴的短桩片段。适配表路径与键名以各客户端官方文档为准，作为可更新数据文件维护。
- `game-mcp doctor`：检查 Editor 是否在 Play 模式（`session.json` 存在且 `pid` 存活）、端口 / token 是否通、`hello` 握手、`gapVersion` 兼容、策略文件、各客户端配置是否指向本工程、根 `CLAUDE.md` 标记块是否存在；输出可执行的修复建议（如「请先进入 Play 模式」），对缺失的其他客户端规则文件只给建议、不代写。

### 8.6 落地补充（M7 已实现，尚未提交）

**形态**：Node ≥ 18（实测 v22）+ TypeScript（strict + `noUncheckedIndexedAccess`）+ `@modelcontextprotocol/sdk` 1.32.3 + zod 3.25.76，esbuild 打包单文件 `dist/game-mcp.js`（约 860KB，ESM + `#!/usr/bin/env node`）。本轮只做 **stdio**；Streamable HTTP 未做。stdout 只走 MCP，任何日志走 stderr（`GAME_MCP_DEBUG=1`）；stdin `end`/`close`、SIGINT/SIGTERM、exit 都主动断桥——否则会在 Editor 里留一条僵尸连接占住单连接名额。

**桥客户端**（`src/bridge/*`）

- 传输自研最小 RFC6455 客户端（握手校验 `101` 与 `Sec-WebSocket-Accept`、客户端掩码、分片重组、ping/pong、close、文本帧 `TextDecoder(fatal)` 校验、帧 1MB / 消息 8MB 上限，超限 close 1009），不依赖 Node ≥ 22 的全局 `WebSocket`。
- **已写进 socket 的请求绝不自动重试**（动作重放 = 二次注入）；只有连接未建立才允许重来。握手期必须能识别 `id` 为 null 的 unsolicited 错误帧并收敛所有在途请求。
- 超时：`params.timeoutMs` 存在 → `timeoutMs + 10000`（上限 120s）；`wait` / `invoke` 默认 45s，其余 20s。心跳 5s 发 ping，连续 12s 无入站数据判死。
- 会话发现：主根（`--project` / `GAME_AGENT_PROJECT` / cwd / 网关所在仓库向上找 `ProjectSettings/ProjectVersion.txt`）→ 扫主根下一层「像 Unity 工程」的目录（上限 64）；多存活候选回 `BRIDGE_BUSY` 并列 pid，`GAME_AGENT_SESSION=<pid>` 覆盖；pid 判活用 `process.kill(pid, 0)`（`EPERM` 视为存活）；陈旧会话回 `BRIDGE_UNREACHABLE` 并列候选。

**工具面**（`src/tools.ts`，恒定 13 个）

- 每个工具都有 zod `inputSchema` + `annotations`（只读 `readOnlyHint: true`，动作 `readOnlyHint: false`）。
- `game_help` 带 `topic: rules | quickstart`（缺省两者都给），**桥不可用时仍回守则**，能力目录段如实报「桥未连上」。
- `game_click` 支持 `wait: "stable"`：网关侧便利——动作成功后再追加一次 `wait(until=stable)`，文本里附等待结果。
- 失败一律 `isError: true`：网关级错误 `structuredContent = { ok:false, error:{ code, message, hint, retryable, snapshot?, jsonRpcCode } }`；回执级失败（`receipt.ok === false`）`structuredContent` 仍是回执本身（`error.code` 可读）。文本首行 `✗ <code> <message>`、次行 `hint:`。
- 桥回给只读方法的不是对象时，网关显式回 `GAME_ERROR`（「桥回给 X 的结果不是对象」）——不让下游解引用炸成对 Agent 毫无意义的 `Cannot read properties of null`。

**策略与审计**（`src/policy/*`）

- 载入顺序：`--policy` / `GAME_AGENT_POLICY` > `<工程根>/Tools/game-mcp/policy.json` > 网关目录 `policy.json`；桥侧固定读 `<工程根>/ProjectSettings/game-agent-policy.json`。deny 规则取**并集**，`allowGm` 取**与**。规则匹配与桥同构：精确相等或 `*` 结尾前缀。
- 风险推导与桥侧 `GameAgentPolicy.RiskOf` 同构（`gm.*`→`debug`、`core.*`→`safe`、其余 `state_changing`）；`invoke` 先 `describe(kind=action)`（60s 缓存）取声明的 `risk` / `bypassUi`，拿不到就按 `state_changing` 高估。
- 网关镜像桥侧硬闸：`external` / `debug` 在 `allowGm && session.allowGm` 不成立时直接拒，hint 指向「菜单 Tools/Game Agent」。
- `confirm` 只在网关消费、**不下发桥**；命中 `requireConfirmRisk` 时回 `POLICY_DENIED` + hint「先向用户说明并取得明确同意，再带 `confirm: true` 重试；不要自行确认」。
- 限流：请求与动作各一个滑动窗口（缺省 30 req/s、120 动作/min），超限回 `POLICY_DENIED` + hint「放慢节奏」。
- 审计 `Logs/game-agent/<YYYY-MM-DD>.jsonl`，字段 `{ ts, session, tool, actionId, target, params(脱敏), risk, ok, code, seqBefore, seqAfter, elapsedMs, gm, bypassUi, dryRun, confirmed }`。**只审计动作与被拒操作，不审计只读**（审计要能还原操作链，而不是复述观察）。脱敏：`game_input` 的 `text` 只记 `{ length }`；键名命中 `password / passwd / secret / token / credential / auth / apikey / api_key` 一律 `<redacted>`；写失败只失败一次，不拖垮操作。

**渲染**（`src/render/text.ts`）

- 快照头部：`[gap/1] <title> · flow=<state>(machine=…) · seq=N · digest=xxxxxxxx · flags{…}`（暂停 / cached / scene 追加在尾部）；窗口段 `windows(N 自顶向下):`；控件行 `id alias · kind · 「label」 · state verbs=…`（≤ 120 字符）；另有 `chain:` / `tree:` / `diff:` / `hints(N):` / `gameplay:` / `truncated:` 各段。
- 截断按预算分级（L0 → L1 缩短 label → L2 只留可交互控件 → L3 gameplay 只留标量 → 硬截断）；硬截断先从后往前丢控件行、再丢其它非必须行，头部 / `truncated:` / `…` 必须保留，**丢弃说明自身计入预算**。
- token 估计：CJK 约 1 token/字，其余约 4 字符/token（只用于分级，不追求精确）。`screen` 预算 800，其余视图 1200。
- `filter` 是网关侧过滤（桥未实现），结果标 `_gatewayFilter: { applied, kept, total, filter }` 并在文本末尾说明；`view=diff` + `sinceSeq` 时文本明确「桥侧 diff 的基线是上一次 observe，不是 sinceSeq」。

**init / doctor**（`src/cli/*`）

- 客户端适配表（可更新数据）：Claude Code 项目级 `<root>/.mcp.json`（`mcpServers`，stdio `command`/`args`）、用户级 `~/.claude.json`；Codex `~/.codex/config.toml` 或项目级 `.codex/config.toml`（`[mcp_servers.game-mcp]` + `command`/`args`/`startup_timeout_sec = 20`/`tool_timeout_sec = 180`）；WorkBuddy `~/.workbuddy/mcp.json`（**不是** `.mcp.json`）；Antigravity 全局 `~/.gemini/config/mcp_config.json`、工作区 `<workspace>/.agents/mcp_config.json`；`generic` 只打印不写文件。
- `init` 幂等（重复运行不产生重复块）、`--dry-run` / `--remove` / `--scope` / `--no-claude-md`；根 `CLAUDE.md` 标记块不完整时**拒绝覆盖**并要求人工检查；**不创建也不修改 `AGENTS.md`**，只打印可粘贴短桩片段。
- `doctor` 会**实测一次 `screenshot`** 并如实报告 `UNSUPPORTED`（声明与实现不一致会骗到 Agent）；有阻断项时 exit 1。

**验收**：`M7GatewayHarness.cs`（batchmode，`-executeMethod M7GatewayHarness.RunBatch`，不加 `-quit`）+ `Tools/game-mcp/scripts/gateway-smoke.mjs`（MCP SDK 客户端驱动网关打真实桥，38 项全绿）；`Tools/game-mcp/test/gateway-regress.mjs` + `test/mock-bridge.mjs`（mock 桥协议回归，87 项全绿）。桥是单连接的，冒烟按 G1（功能）→ G2（策略）→ `doctor` 顺序跑；夹具通过 harness 的控制通道**后开**（先开会让 DemoMain 被遮住、click 回 `NODE_OCCLUDED`）。

## 9. 性能与稳定性预算（Editor 放宽）

| 项 | 预算 | 手段 |
|---|---|---|
| `observe(screen)` 主线程耗时 | ≤ 8ms（40 控件内） | 组件表遍历 + 缓存 nodeId 路径；文本去富文本；rect 按需计算 |
| 单请求主线程预算 | ≤ 16ms | 超时降级返回 partial + truncated |
| `observe` 最小间隔 | 100ms | 桥侧节流，重复请求返回缓存快照 + `cached: true` |
| 事件环 | 桥 512 条 / Lua 512 条 / 1MB | 超限淘汰最旧；单条 data ≤ 4KB |
| 日志缓冲（`core.logs`） | 500 条 | 按级别过滤，Error 优先保留 |
| 内存 | 桥常驻 ≤ 4MB | 复用缓冲区；**桥自身不使用 `_ToID` 驻留**（避免污染驻留表） |
| GC | 稳态每帧低分配 | 预分配 `PointerEventData` 与 results 列表复用 |
| 限流 | 默认 30 req/s、120 动作/min | 令牌桶；超限回 `POLICY_DENIED`（`hint: 放慢节奏`） |

Editor 没有移动端帧预算压力，但**不能卡编辑器**：超预算时降级（返回 partial）而不是硬等。

## 10. 测试与验收

### 10.1 桥侧（Editor 内，Unity Test Framework 1.1.33）

- 夹具：现有 Demo 四窗口（`DemoLoading / DemoMain / DemoQuick / DemoSecond`）+ `UICommonMessageBar` 覆盖普通窗口、模态弹窗（遮罩）、返回、toast；**另新增 `DemoAgentFixture`（已获批）** 覆盖 input / Toggle / Slider / Dropdown / ScrollRect / 长列表（含虚拟列表）/ 同名兄弟节点 / 置灰按钮 / 长按按钮——落 `Assets/Main/LuaScripts/UI/Demo/DemoAgentFixture/`（`Config.lua` + `View.lua`）+ `Assets/Main/Prefabs/UI/Demo/DemoAgentFixture.prefab`，登记 `UIWindowNames.lua` / `UIConfig.lua`（这是这两个文件唯一允许的桥相关改动），只在开发态入口打开。
- 用例：nodeId 稳定性（重开窗口后不变）、同名兄弟消歧、遮挡（`DemoQuick` 打开时点 `DemoMain` 按钮 → `NODE_OCCLUDED`）、`expectSeq` 过期（观察后先开弹窗再点）、`stopClicking`、输入框写入回读、拖拽滚动、`dryRun`、macro 失败即停、事件不漏（`since` 游标）、`wait` 四种条件、超时、暂停（`GAME_PAUSED`）、退出播放态后 `BRIDGE_UNREACHABLE`。
- 单元层：nodeId 生成、digest、裁剪、schema 校验、policy 匹配、RFC6455 帧编解码（若走备选方案）用纯函数测。
- 生命周期专项：**默认域重载**与**关闭域重载（Enter Play Mode Options）**两种配置都要跑一遍进入 / 退出播放态。

### 10.2 网关侧

- Node 脚本直连桥（不经 LLM）跑协议回归：13 工具 × 正常 / 错误路径；渲染器快照测试（文本长度、截断、排序）。
- 端到端：桥 + 网关 + 脚本化「任务剧本」，断言回执与事件；后续把 Agent 成功路径固化为回放脚本（P2）。

### 10.3 门禁（轻）

- 结构断言（CI）：`Assets/Editor/GameAgent/**` 之外不得出现桥源文件；运行时程序集（`Assembly-CSharp`）中不得出现 `GameAgent` 类型引用。
- 宏断言：工程 Scripting Define Symbols 不新增任何与桥相关的宏（本方案不需要宏）。
- 端口断言：CI / 打包机不启动桥（无 `Temp/game-agent/session.json` 即视为通过）。

### 10.4 M8 落地补充（2026-12-28）

- **令牌桶（网关 `src/policy/policy.ts`）**：`TokenBucket` 容量=突发上限、按 `refillPerSecond` 连续补充；请求桶 `30 req/s`，动作桶 `120/60 = 2 动作/s`。相比滑动窗口避免窗口边界 2× 放行，内存 O(1)。超限仍回 `POLICY_DENIED` + hint「放慢节奏」。
- **单请求主线程预算（桥 `GameAgentObserve`）**：`RequestBudgetMs = 16.0`（`GameAgentPump.FrameBudgetMs = 8.0` 是一帧处理请求队列的预算，两者不冲突）。`EnrichControls(controls, view, startedTicks, budgetMs, out degraded, out shown, out total)` 每 4 个控件查一次耗时；超预算停止富化，未核验控件 `rect: null`，`screen` 视图不纳入 `controls`，快照返回 `partial: true` + `truncated{shown,total,more}` 且**不进节流缓存**。`digest` 由 Lua provider 在富化前计算，不受降级影响，`expectSeq` 语义保持。网关渲染器 `renderTruncated` 已透出该行。
- **GC 热点**：`GameAgentInput.RaycastPedByEs` 按 `EventSystem` 复用射线专用 `PointerEventData`（`Reset()` 后复用，只供 `HasReachablePoint` / `TryRaycastFirst`）；click/drag 的带状态 `PointerEventData` 不复用。`RaycastResults`、`WorldCorners` 早已复用；桥侧 `_ToID` 零使用。
- **执行器**：`M8EditModeHarness.cs` 用 `TestRunnerApi`（本机 Unity 2022.3.62f3c1 的 `-runTests` 命令行未触发执行）；`M8LifecycleHarness.cs` 状态全落 `SessionState` 以跨域重载续跑，覆盖默认域重载与 `DisableDomainReload | DisableSceneReload` 两种配置，最后还原 `EditorSettings`。
- **门禁**：`Tools/game-mcp/scripts/structure-gate.mjs`（`npm run gate`）四条断言静态扫描 1201 个 `.cs` + `ProjectSettings.asset` + `Temp/game-agent/session.json`，4/4 通过。

## 11. 实施顺序（每步可独立验收）

| # | 任务 | 验收 |
|---|---|---|
| T1 | Editor 泵 + `TcpListener` + 最小 RFC6455（M0 已定）+ `session.json` + 生命周期钩子 + `ping/hello` | 脚本可握手；退出播放态 / 域重载后端口关闭、文件清理干净（两种域重载配置都测）｜**已完成（2026-12-25）**：77 项单测全绿 + Node 冒烟 7 项全绿 + 生命周期 4 项全绿；两种域重载配置仍只测了默认配置 |
| T2 | Lua provider（`Observe(screen/window/node)` + `Resolve` + nodeId 生成 + 组件表采集 + digest） | 对 Demo 四窗口输出稳定 nodeId 与控件清单｜**已完成（2026-12-25）**：`observe` 五视图 + nodeId + 控件清单 + digest + 节流全部端到端通过（Node 冒烟 21 + 2 项全绿，`m2-observe-verdict.json` 为 `pass: true / failures: 0`）；实测踩坑见 §0.20，与原计划的偏差见实施计划 §4 |
| T3 | 注入原语 `click`（射线校验、遮挡、`stopClicking`、`direct` 兜底）+ 回执 + `GAME_PAUSED` | 「打开 DemoQuick → 关闭」全链路成功；遮挡与置灰返回正确错误码｜**已完成（2026-12-25）**：`act` 前置 7 步 + click 选点/注入 + 回执 + 幂等全部端到端通过（Node 冒烟 24 项全绿，`m3-act-verdict.json` 为 `pass: true / failures: 0`）；实测踩坑见 §0.21，与原计划的偏差见实施计划 §5 |
| T4 | 事件拉取（`DrainEvents`）+ 全局 seq + `events` + `wait` | 事件不漏、`stable` 收敛、超时带快照｜**已完成（2026-12-28）**：桥事件环 + Lua 事件缓冲 + `events` / `wait` 四条件全部端到端通过（Node 冒烟 26 项全绿，`m4-events-verdict.json` 为 `pass: true / failures: 0`）；同轮复跑 M2（21+2）与 M3（24）回归均 `pass: true`。实测踩坑见 §0.22（含 error 限流 / 射线熔断 / 泵兜底 / `state.transitioning`），与原计划的偏差见实施计划 §6；**遗留**：`UIUtil.ShowTips` 因预制体缺 `doTween/Text` 节点全线不可用，toast 轮询来源在本工程无法验证（已记入 verdict 的 `knownIssues`） |
| T5 | `input / set / drag` + 写入回读（**前置：补 `DemoAgentFixture` 夹具窗口**，已获批） | 输入框 / 开关 / 滑条 / 滚动各自通过用例 |
| T6 | Pack 注册 API + `query` + `invoke`（`Plan` + 桥逐步执行 + `Evaluate`）+ alias + describe / manifest | 新增一条 query 与一条 macro 只改 Pack 文件 |
| T7 | 风险分级、policy 双侧校验、`gm` 开关（EditorPrefs）、审计、限流、幂等 | `external` / `gm` 默认不可用；审计可还原操作链 |
| T8 | 网关 13 工具 + 渲染器 + stdio + init / doctor + 客户端适配表（短桩只写根 `CLAUDE.md`） | **首个 Agent（Claude Code）端到端通过**；Codex / WorkBuddy / Antigravity 在 P1 补齐同一任务行为一致 |
| T9 | 截图（帧末抓取、降采样、标注） | 多模态客户端可核对布局；纯文本路径不受影响 |
| T10 | 测试套件（UTF PlayMode）+ 结构门禁 | §10 全部用例通过；运行时程序集无桥引用 |

## 12. 风险与待实测项

| # | 项 | 说明 | 处置 |
|---|---|---|---|
| R1 | ~~`HttpListener` + WebSocket 运行期可用性~~ | **已结论（M0 实测）**：普通 HTTP 可用；`AcceptWebSocketAsync` 抛 `NotImplementedException`，`IsWebSocketRequest` 对合法 Upgrade 返回 false | 传输定为 `TcpListener` + 最小 RFC6455；已写入 `Tools/game-mcp/protocol/gap-v1.json` 的 `transport` 段 |
| R2 | ~~组件 `transform` 回溯取路径的正确性~~ | **已结论（M0 S4）**：`DemoMain` 的 4 个组件全部是窗口根后代，回溯路径与 `AddComponent` 入参一致，字符串 `Find` 可反查同一节点 | 按 §4.1 回溯生成 nodeId 路径；M2 只需补上同名兄弟 `[n]` 与列表 cell `[key]` 的实现与用例 |
| R3 | 未绑定 Lua 组件的 UGUI 交互节点 | 补扫可能漏自定义交互脚本 | T2 输出「补扫命中但无 Lua 组件」的清单，人工确认是否需要 Pack 适配 |
| R4 | 虚拟化列表（`UILoopListView2` 等）cell 键提取 | 无统一业务键 | Pack 提供 cellKey 提取器；缺省用 `[#index]`，稳定性随滚动变化，回执标注 |
| R5 | 帧末截图在 URP + `EditorApplication.update` 时序下的可用性 | 未验证 | T9 前置 spike；失败则长期标 `UNSUPPORTED` |
| R6 | 状态变化检测不完备（纯数据驱动刷新） | 无法全量挂钩 | digest 只覆盖关键状态；`diff` 语义在文档中明确「非逐帧」 |
| R7 | 引导存根 | `hints` 无真实数据 | P0 降级空 hints + `IsCanOpenUI` 结果；引导恢复后再接 |
| R8 | ~~域重载 / Enter Play Mode Options 两种配置~~ | **已结论（M8 `m8-lifecycle-verdict.json`）**：默认域重载与关闭域重载各跑一遍进出播放态，`bridgeUp=true` 且 `cleanExit=true`，设置已还原 | T1 / T10 专项覆盖；钩子按 §7.3 四种清理时机实现 |
| R9 | Editor 暂停 / 失焦 / 最小化 | 暂停时动作无效；失焦时 update 频率可能下降 | `GAME_PAUSED` + `flags.paused`；`ping` 回报帧间隔，必要时提示用户保持 Editor 可见 |
| R10 | 客户端 MCP 能力随版本变化 | instructions / structuredContent / 图片支持会变 | 「只把 tools 当契约」；适配表按版本维护，`doctor` 提示不匹配 |
| R11 | Lua 侧无法回调 C# 带来的表达力限制 | 事件与 macro 条件都要走拉取 / 评估 | 已在 §4.5、§5.5 定型；若后续确需回调，只能把类型放进运行时程序集并重新生成 wrap（首版不做） |

[PROTOCOL]: 变更时更新此头部，然后检查 Docs/CLAUDE.md 成员清单；范围变更（尤其是否扩展到 Player 构建 / 设备）需同步设计草案 §1.3、§9 决策表。
