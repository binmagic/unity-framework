# TapTap 小游戏平台实现 · 细化计划

> 状态：🟡 进行中（2026-12-25：D1/D3 已拍板并落地，T1 平台层已完成并编译通过；D2/D4 等 T2 完成后定） · 制定日期：2026-12-25
> 依据：`com.taptap.minigame` 2.0.22（2026-12-09 发布，已随 `taptap` 集合真实安装并编译通过）
> 上游：[minigame_plan.md](./minigame_plan.md) §1.4 / §4.3（14 小节）/ 附录 B.2；[minigame_technical_design.md](./minigame_technical_design.md) §4.4 / §12.4 / §15.4
> 台账：[minigame_progress.md](./minigame_progress.md)
> 标记：✅ 完成 · 🟡 进行中 · ⛔ 阻塞 · ❌ 未开始 · ⏳ 待定

---

## 0. 现在到哪一步了

**一句话**（2026-12-25 更新）：TapTap 的「方案文档 + Package 集合 + 插件安装编译 + 平台层（T1）」都已完成——`PlatformTapTap.cs` 已落、`SDKManager` 已有 TapTap 装配分支、`PlatformWebGL` 不再兜底、WebGL 宏已写入 `TAPTAP_MINIGAME;MINIGAME` 且批处理编译 0 error；**构建器 / 产物校验（T2）** 与真机仍是缺口。决策点 D1（登录回调口径 + 日志脱敏）与 D3（配置资产入库策略）已拍板并落地；D2（tap 专属能力暴露方式）与 D4（是否收编统一层）等 T2 做完再定。当前工作区停在 `taptap` 集合上。

### 0.1 已完成

| 项 | 状态 | 证据 / 位置 |
|---|---|---|
| 方案与设计文档 | ✅ | `minigame_plan.md` §1.4（14 条硬约束）+ §4.3（14 小节）+ 附录 B.2（28 条官方链接）；`minigame_technical_design.md` §4.4 / §12.4 / §15.4 |
| Package 集合 | ✅ | `Packages/minigame/manifest.taptap.json` = base + `com.taptap.minigame` 锁 tag `2.0.22`；切换脚本 `Packages/minigame/switch_package_set.sh taptap` |
| 插件真实安装 + 编译 | ✅ | 2026-12-25 批处理实跑：`Library/PackageCache/com.taptap.minigame@8edb2ec9aa`，自动带 `com.unity.nuget.newtonsoft-json 3.2.1`；产出 `taptap.runtime.dll` / `TapTapMiniGame.dll` / `TapMiniGameTools.Debug.dll`；`exit=0`，0 error；wx SDK 已从解析结果移除 |
| 平台枚举 | ✅ | `IPlatformNative.cs`：`GamePlatform.TapTap = 5`、`LoginPlatform.TapTap = 6` |
| 构建前集合校验 | ✅ | `PackageSetValidator.ValidateFor("taptap")`（要求有 `com.taptap.minigame`、不得有 wx/minihost） |
| `PlatformTapTap.cs`（T1.1 / D1-a） | ✅ | `Assets/Main/Scripts/Framework/SDKManager/PlatformTapTap.cs`：`Tap.Login(LoginOption)` 取 `code`；`UID = code`、`_lastCode` 私有字段；回调 `{uid,isBind,platform:"taptap",loginType:"code"}`；失败归一化 `TAPTAP_LOGIN_CANCEL / TAPTAP_LOGIN_FAILED`；`SignOut` 只清本地；`Pay` 等留白打日志；**无 `Tick()`**（不走 `OnUpdate`） |
| `SDKManager` 装配 + fallback 收口（T1.2） | ✅ | `Initialize` 在 `#elif UNITY_WEBGL` 前插 `#elif UNITY_WEBGL && TAPTAP_MINIGAME`；`PlatformWebGL` 守卫收窄为 `#if UNITY_WEBGL && !MINIGAME_4399 && !TAPTAP_MINIGAME` |
| 日志脱敏（D1） | ✅ | `SDKManager.HandleEvent` 打日志前经 `MaskSensitiveLogData`：`code/token/sign/session_key/sessionKey/payCode` 打码，TapTap 的 `onSignInCallback` 额外把 `uid` 打码（uid 即 code）；回调原始 data 不变 |
| WebGL 宏（T1.3 部分） | 🟡 | `ProjectSettings.asset` WebGL 宏已写 `TAPTAP_MINIGAME;MINIGAME` 并批处理编译通过；Editor 注入方法留到 T2.1 `TapTapBuildInfo.ApplyDefineSymbols()` |
| 配置资产入库策略（D3-a / T2.4 部分） | 🟡 | `.gitignore` 忽略 `Assets/TapTapMiniGame/Runtime/minigame-default/images/`（含 `images.meta`）；`Packages/minigame/README.md` 已加说明；`MiniGameConfig.asset` 本体待插件首次 `Init()` 生成后入库 |

### 0.2 未开始 / 缺口

| 项 | 状态 | 说明 |
|---|---|---|
| `TapTapBuildInfo` / 构建器 / 产物校验（T2） | ❌ | `Assets/Editor/PlatformBuild/` 仍只有 4399 与 PackageSetValidator；T2.1~T2.4 未动 |
| `Assets/TapTapMiniGame/` 配置 | ❌ | 插件首次 `TapTapUtil.Init()` 才会生成（`Editor/MiniGameConfig.asset` + 背景图），当前目录不存在；D3 已定好入库边界 |
| D2（`CheckSession` / `GetFileSystemManager` 等 tap 专属能力暴露方式） | ⏳ | 等 T2 做完再定；本轮 `GetDataFromNative` 只保留通用键 |
| D4（是否收编进 `PlatformServices/AuthService` 统一层） | ⏳ | 等 T2 做完再定；当前 `PlatformTapTap : IPlatformNative` 是按 a 形态落的最小可编译实现 |
| 自研 jslib | ✅ 不需要 | 见 §1：TapTap 插件自带 `Tap.*` 完整 C# 封装 + `TapSDK.jslib` + 自己的回调宿主 `TapExtManagerHandler`，这块和微信/4399 完全不同 |
| 真机 / Dev Test Tools / 产物 | ⛔ | 被 P0（WebGL 基线链接缺 XLua C 扩展源码）挡着，一条 `game.zip` 都还没产出 |

---

## 1. 从 TapTap 包 2.0.22 读到的事实（做计划的前提）

全部来自已安装的 `Library/PackageCache/com.taptap.minigame@8edb2ec9aa`：

| 事实 | 位置 | 对实现的影响 |
|---|---|---|
| `Tap` 命名空间是 `TapTapMiniGame`，文件首行守卫 `#if (UNITY_WEBGL \|\| UNITY_MINIGAME \|\| WEIXINMINIGAME) && !(UNITY_EDITOR && TAP_DEBUG_ENABLE)` | `Runtime/Scripts/Tap.cs`（2339 行）、`TapExt.cs`（422 行） | 我们的 `PlatformTapTap` 也必须用 `#if UNITY_WEBGL && TAPTAP_MINIGAME` 包住；Editor 下没有 `Tap` 类型，编译校验要照 4399 一样临时放宽再还原 |
| 官方 C# 覆盖很全：`Tap.Login(LoginOption)`、`Tap.CheckSession(CheckSessionOption)`、`Tap.GetFileSystemManager()`、`Tap.GetSystemInfoSync/GetDeviceInfo/GetLaunchOptionsSync/GetAccountInfoSync`、`Tap.OnShow/OnHide/OnMemoryWarning/OnWindowResize`、`Tap.RequirePrivacyAuthorize/GetPrivacySetting/OpenPrivacyContract`、`Tap.GetMenuButtonBoundingClientRect`、`Tap.RequestPaymentGameItem`、`Tap.ReportEvent/LogEvent/LogPurchasedEvent` | `Tap.cs` 反射可见的 `public static` 方法 | **不自研 jslib**，平台层直接调 `Tap.*`；确实缺封装的能力才考虑补 |
| 回调宿主：`TapSDK.jslib` 用 `SendMessage("TapExtManagerHandler","HandleJSCallback",json)`，而 `TapExtManagerHandler.dll` 里带 `GameObject` + `DontDestroyOnLoad`（自建同名 GameObject） | `Runtime/Plugins/TapSDK.jslib`、`TapExtManagerHandler.dll` | 与本工程 `WeChatJsLib.jslib` 的 `SendMessage("SDKManager",...)`（同名 GameObject 不存在 → 断链）不同，TapTap 这条大概率能通；但真机要专门验一次（R3） |
| `LoginOption` 字段含 `success / fail / complete / force / timeout / withCredentials`（`LoginOption` / `CheckSessionOption` 定义在预编译 dll 里，无源码） | `minihost-plugin.taptap.runtime.dll` strings | 写 `PlatformTapTap` 时按这个拼 option；字段名不对编译器会直接报错（T1.1 里验证） |
| 构建入口有**可批处理的 public static**：`TapTapBuildWindowHelper.BuildTapTapMiniGame(bool validateFields = true)`、`ValidateRequiredFields()`、`UpdateWebGL2()`；底层是 `TapTapConvertCore.DoExport(config, isSupportWasmSplit)` | `Editor/Scripts/BuildWindow/TapTapBuildWindowHelper.cs:48`、`Editor/Scripts/TapTapConvertCore.cs:15` | 构建器可以走 `-executeMethod`，不用点菜单；`isSupportWasmSplit = 后端是 IL2CPP` |
| 导出末尾 `PostProcess()` 会改 `game.json`（写 `convertToolVersion`、`isWasmSplitSupport`）并打两个包：`game_wasm_split.zip`（全量）、`game.zip`（忽略 `webgl.wasm.symbols.unityweb`） | `TapTapConvertCore.cs:35` | 产物校验要按这两个 zip 与 `game.json` 字段写 |
| 插件配置落在工程里：`Assets/TapTapMiniGame/Editor/MiniGameConfig.asset`，首次 `TapTapUtil.Init()` 自建目录并从包里拷 `background.png` 到 `Assets/TapTapMiniGame/Runtime/minigame-default/images/` | `Editor/Scripts/TapTapUtil.cs` | 要定入库/忽略策略（T2.4）；`Init()` 会触发 `AssetDatabase.Refresh()` |
| `TapTapMiniGameSettings` / `TapProjectConf` 包在 `#if TUANJIE_1_5_OR_NEWER` 里 | `Editor/Scripts/BuildProfile/TapTapMiniGameSettings.cs`、`TapProjectConf.cs` | 2022.3.62f3c1 用不到新版 BuildProfile 集成，只能走旧 `MiniGameConfig.asset` + `TapTapBuildWindowHelper` |
| 配置字段（序列化名）：`Appid / DST / CDN / Orientation / buildVersion / assetLoadType / compressDataPackage / MemorySize / fbslim / ScriptDebugging / bgImageSrc / texturesPath` … | `TapTapBuildWindowHelper.cs` 的 `FindPropertyRelative` | `TapTapBuildInfo` 字段照这套挑，避免自造名词 |
| 菜单入口：`TapTap小游戏/构建`（`TapTapBuildWindow`） | `Editor/Scripts/BuildWindow/TapTapBuildWindow.cs:9` | 人工兜底仍可用它 |
| 插件同时附带 `WeChatWASM.WX` 兼容层（`Runtime/Scripts/WX.cs` 2337 行 + `minihost-plugin.wxadaptor.runtime.dll`） | `Runtime/Scripts/WX.cs` | 只是迁移兼容用，**业务代码不要碰**（否则和微信包语义纠缠） |

---

## 2. 范围与边界

**本轮（T1 + T2，不依赖 P0）**
- TapTap 平台层 `PlatformTapTap`（`IPlatformNative` 实现）+ `SDKManager` 装配 + 宏/守卫收口。
- TapTap 构建器与产物校验（对齐 4399 的 `MiniGame4399Builder` 形态，菜单 + 静态 CLI 入口）。

**延后（T3 起，依赖 Blocker）**
- 真机/Dev Test Tools 联调、`game.zip` 实产。
- 服务端 `jscode2session` / `/auth/platform/login`（code 换 openid）。
- `PlatformServices` / `AuthService` / `IAuthProvider` / `MiniGameBridge` 统一层（四端一起做）。
- 支付 / 广告 / 分享 / TapDB / 云存档 / 排行榜（本期范围外，只在接口上留白）。
- 上传/CI：`taptap-cli package upload`、Wasm 分包采集。

---

## 3. 任务分解

### T1 · 平台层（估 1 ~ 1.5 人日）

| ID | 任务 | 产出 | 验收 | 状态 | 依赖 |
|---|---|---|---|---|---|
| T1.1 | 新建 `PlatformTapTap.cs`，实现 `IPlatformNative`：`ID => GamePlatform.TapTap`；`InitPlatform` 用 `Tap.GetSystemInfoSync()/GetDeviceInfo()` 探活并把 SDK 版本写日志，回 `onSDKInit`（沿用 4399 的 `{"1":false}` 让 `HelpManager.init()` 跑起来）；`SignIn(json)` 解析 `isBind` → `Tap.Login(new LoginOption{success,fail,complete})`，成功只取 `code` 存私有字段 `_lastCode`，回 `onSignInCallback`（字段见 D1），失败按 `errMsg` 归一化 `errorNo`（用户取消 / 其他）后回 `errorNo`；`SignOut` 清本地状态回 `onSignOutCallback{code:"1"}`（TapTap 无 logout）；`Pay/QueryPurchaseOrder/ConsumeProduct` 留空打日志；`GetDataFromNative` 支持 `PF_DisplayName` 与 `TAPTAP_SYSINFO:<key>`；`GetPermissionByType` 返回 `Tap.GetPrivacySetting` 结果或兜底 `"1"` | `Assets/Main/Scripts/Framework/SDKManager/PlatformTapTap.cs`（头部 4 段注释按工程规范） | 批处理编译 0 error；`LoginOption` 字段名与编译一致；回调 JSON 里不出现 `code` 之外的凭据 | ✅ 已落（2026-12-25）。与计划的偏差：D1-a 定为 `uid=code`，`_lastCode` 存私有字段；D2 延后 → 未加 `TAPTAP_SYSINFO`；隐私先固定兜底 `"1"`；`PM_getVersionCode` 回 `Application.version` | 无 |
| T1.2 | `SDKManager` 装配 + fallback 收口：`Initialize()` 在 `#elif UNITY_WEBGL` **之前**插入 `#elif UNITY_WEBGL && TAPTAP_MINIGAME → new PlatformTapTap()`；同时把 `PlatformWebGL` 的守卫收窄（`#if UNITY_WEBGL && !TAPTAP_MINIGAME && !MINIGAME_4399`，或引入 `WECHAT_MINIGAME`），避免新平台掉进 `wx_*` | `SDKManager.cs`、`PlatformWebGL.cs` | 枚举/分支代码 review 通过；`PlatformWebGL` 不再是其他 WebGL 平台的默认实现 | ✅ 已落（2026-12-25）：`SDKManager.Initialize` 增加 `#elif UNITY_WEBGL && TAPTAP_MINIGAME`；`PlatformWebGL` 守卫收窄为 `#if UNITY_WEBGL && !MINIGAME_4399 && !TAPTAP_MINIGAME`；`HandleEvent` 日志脱敏（D1） | T1.1 |
| T1.3 | 宏与编译校验：提供 Editor 方法（放 T2 的 `TapTapMiniGameBuilder` 或 `TapTapBuildInfo`）设置 WebGL 脚本宏 `TAPTAP_MINIGAME;MINIGAME`；`-batchmode -quit` 编译 0 error。**坑**：Unity 每次编译都会往 WebGL 宏回写 `MOREMOUNTAINS_NICEVIBRATIONS`，提交前 `git diff ProjectSettings/ProjectSettings.asset` 要检查并还原 | 宏设置方法 + 编译记录写进台账 §1.6 | `exit=0`，0 error；`git status` 干净（除预期文件） | 🟡 部分（2026-12-25）：`ProjectSettings.asset` 的 WebGL 宏已写入 `TAPTAP_MINIGAME;MINIGAME` 并批处理编译验证（`exit=0`，见台账 §1.6）；Editor 注入方法留到 T2.1 的 `TapTapBuildInfo.ApplyDefineSymbols()` | T1.1 |
| T1.4 | `OnUpdate` 挂钩确认：只用官方回调时**不需要** `Tick()`（4399 是因为自建 jslib 轮询）；确认 `Tap.Login` 的 `success/fail` 回调在主线程到 `SendDataToGame` → `HandleEvent` | 结论写注释/台账 | 与 4399 的 `OnUpdate` 分支做区分说明 | ✅ 结论已落（2026-12-25）：`PlatformTapTap` 不加 `Tick()`，`SDKManager.OnUpdate` 不挂 TapTap 分支；回调线程安全性随 T3.3 真机验证 | T1.2 |

**T1 不做**：`Tap.CheckSession` 的对外接口（`IPlatformNative` 没有这个方法，见 D2）、`Tap.GetFileSystemManager()` 封装（等资源层 D3）、`Tap.OnShow/OnHide` 转发到生命周期（等 `IPlatformLifecycleListener`，四端一起）。

### T2 · 构建器与产物校验（估 1 ~ 1.5 人日）

| ID | 任务 | 产出 | 验收 | 估时 | 依赖 |
|---|---|---|---|---|---|
| T2.1 | `TapTapBuildInfo`（ScriptableObject，菜单 `Create > MiniGame > TapTap Build Info`）：`appVersion / orientation / cdn / dst / compressDataPackage / memorySize / scriptDebugging / buildVersion` 等，字段名对齐 `FindPropertyRelative` 那套；`ApplyDefineSymbols()` 负责写/清 `TAPTAP_MINIGAME` | `Assets/Editor/PlatformBuild/TapTapBuildInfo.cs` | 能在 Project 窗口创建 asset；序列化字段齐全 | 0.25 天 | 无 |
| T2.2 | `TapTapMiniGameBuilder`：菜单 `Build/TapTap/1.校验（集合+宏）`、`2.构建并导出（调 TapTapBuildWindowHelper.BuildTapTapMiniGame）`、`3.校验产物`；静态入口 `Validate() / BuildAll() / ValidateArtifact(path)` 供 `-executeMethod` 与 CI 调用；入口先跑 `PackageSetValidator.ValidateFor("taptap")`（不通过直接失败），再把 `TapTapBuildInfo` 写进 `Assets/TapTapMiniGame/Editor/MiniGameConfig.asset`（或提示人工在 `TapTap小游戏 > 构建` 面板填一次） | `Assets/Editor/PlatformBuild/TapTapMiniGameBuilder.cs` | 菜单出现；非 taptap 集合时直接报错退出；CLI 可调用（注意 `TapTapConvertCore.DoExport` 末尾可能在无头模式抛 `ExitGUIException`，需要 try/catch 识别为成功） | 0.5 ~ 0.75 天 | T1.3、T2.1 |
| T2.3 | 产物校验 `ValidateArtifact`：导出目录下必须有 `game.zip` + `game_wasm_split.zip` + `game.json`；`game.json` 检查 `convertToolVersion`、`isWasmSplitSupport`、`deviceOrientation`、`networkTimeout`；zip 内不得含 `webgl.wasm.symbols.unityweb`（`game.zip` 应剔除、`game_wasm_split.zip` 全量）；扫描产物文本禁 `localhost`、`ws://`、明文 `http://`（CDN 白名单域名除外）、且不得出现 `wx.` / `tt.` / `gamebox.` 业务直调（TapTap 运行时是 `tap.`） | 同 T2.2 文件或独立 `TapTapArtifactValidator.cs` | 校验函数对空目录/缺 zip 能明确报错；对 4399 产物也能复用扫描思路 | 0.5 天 | T2.2 |
| T2.4 | `Assets/TapTapMiniGame/` 入库策略：建议入库 `Editor/MiniGameConfig.asset`（配置版本化、与 `TapTapBuildInfo` 对应），忽略自动复制的 `Runtime/minigame-default/images/background.png`；同步 `.gitignore` 与 `Packages/minigame/README.md` 的一行说明 | `.gitignore`、README | 切集合后首次打开不再产生未跟踪脏文件 | 🟡 策略已落（2026-12-25，D3-a）：`.gitignore` 已忽略 `Assets/TapTapMiniGame/Runtime/minigame-default/images/`（含 `images.meta`）；README 已补一行；`MiniGameConfig.asset` 本体待插件首次 `Init()` 生成后随 T2 入库 | T2.2 |

**说明**：T2.2 的「把 BuildInfo 写进 `MiniGameConfig.asset`」需要读 `TJEditorScriptObject` 的字段（在 `minihost-plugin.editor.dll` 里，无源码）——如果反射写入太绕，退一步：BuildInfo 只做「版本号 / 输出路径 / 校验项」，AppID 与 CDN 由人工在 `TapTap小游戏 > 构建` 面板填一次并存进 `MiniGameConfig.asset`（资产入库），构建器只读不写。

### T3 · 真机与产物（⛔ 被 P0 阻塞，解封后估 0.5 ~ 1 天）

| ID | 任务 | 验收 | 依赖 |
|---|---|---|---|
| T3.1 | 切 `taptap` 集合 → `Build/TapTap/2`（或先 `Build WebGL`）→ 出 `game.zip` / `game_wasm_split.zip` | 两个 zip 存在且过 T2.3 校验 | P0（XLua 自定义 C 扩展源码） |
| T3.2 | TapTap 开发者工具 / Dev Test Tools 导入 `game.zip`，模拟器跑起主界面 | 首屏 10s 内（按机型）；日志无 `wx is not defined` 之类错误 | T3.1 + T1.2 |
| T3.3 | 真机（TapTap 客户端 Android / iOS）：`Tap.Login` 拿到 code、`Tap.CheckSession` 通过、`SignOut` 后重登正常；验证 `TapExtManagerHandler` 自建 GameObject 回调链路（R3） | §4.3.14 登录/会话相关项全过 | T3.2 |
| T3.4 | 包体与分包：首包压缩 < 60MB；`*.wasm.br` > 6MB 记风险、> 10MB 必须开 Wasm 分包（要 IL2CPP 才产 `game_wasm_split.zip`，分包采集 iOS/Android 各 2 台） | 记录实际体积；超限进风险表 | T3.1 |

### T4 · 网络 / 资源 / 上传（延后，不排期）

- 网络：TapTap 有 `tap.connectSocket` 与 `Tap.CreateTCPSocket`（`TapTapMiniGame` 里 TCP 回调类型可见）→ Step 0 现场验二进制帧/SFS 兼容性；否则走 WSS↔TCP 网关。HTTP 走 `tap.request`。
- 资源：首包/CDN + `StreamingAssets`（Addressables/AB 按导出相对位置部署）。
- 上传：`taptap-cli package upload`（版本号 `x.y.z` 严格递增）。

### T5 · 统一层与后端（延后，四端一起）

- `PlatformServices / AuthService / IAuthProvider / IAuthBackend / MiniGameBridge`（设计文档 §3 有，代码 0 行）。
- 服务端：`GET https://cloud-miniapp.tapapis.cn/auth/v1/jscode2session`（`appid/secret/js_code/grant_type`）→ `openid/unionid` → `platform_identity` → account；`session_key` 不进客户端。

---

## 4. 建议执行顺序（本轮，先不碰 P0）

```
T1.1 PlatformTapTap.cs                                          ✅ 2026-12-25（含 D1-a + 日志脱敏）
  → T1.2 SDKManager 分支 + PlatformWebGL 收窄（最高优先）        ✅ 2026-12-25
  → T1.3 宏与编译验证                                             🟡 宏已写入 WebGL + 编译通过；Editor 注入方法留 T2.1
  → T2.1 TapTapBuildInfo                                          ⬜ 下一个
  → T2.2 TapTapMiniGameBuilder（校验 + 构建 + CLI）               ⬜
  → T2.3 产物校验                                                 ⬜
  → T2.4 入库策略                                                 🟡 D3-a 已落 .gitignore / README；asset 待生成后入库
  → D2 / D4 决策复核（T2 完成后）                                  ⏳
  → 等 P0 → T3 真机                                               ⛔
```

合计 **2 ~ 3 人日**（不含 P0 与真机）。做完后 TapTap 与 4399 的「架构骨架」深度一致：平台层可编译、构建器可调用、产物校验可跑；差真机联调与后端口径。

---

## 5. 阻塞与依赖

| 阻塞 | 影响 | 谁能解 |
|---|---|---|
| **P0：WebGL 基线链接失败**（`xlua_webgl.cpp` 缺 cutils / pbnode / protobuf / rapidjson / lpeg / mpack / split / native 源码，20+ undefined symbol） | 挡 T3 全部；挡 `game.zip` 实产；挡任何 TapTap 真机验证 | 引擎侧找母工程 / 预编译库源码 |
| TapTap 开放平台小游戏 AppID（`TapProjectConf.Appid`）、CDN 域名是否已申请 | 挡 T2.2 的「构建并导出」真跑（代码可先写） | 运营/发行 |
| 服务端 `/auth/platform/login` + `jscode2session` 未实现 | 挡 T5；不影响 T1 的 code 探测 | 服务端 |

---

## 6. 风险

| 级别 | 风险 | 应对 |
|---|---|---|
| P0 | TapTap 运行时没有 `wx.*`，若 `PlatformTapTap` 未接或分支顺序写错，会掉进 `PlatformWebGL` 直接崩 | T1.2 与 T1.1 同批提交；`PlatformWebGL` 守卫收窄 |
| P0 | `Tap` 类型只在 `UNITY_WEBGL / UNITY_MINIGAME` 且非 `(UNITY_EDITOR && TAP_DEBUG_ENABLE)` 时编译 | 守卫写 `#if UNITY_WEBGL && TAPTAP_MINIGAME`；编译校验临时放宽（同 4399） |
| P0 | 插件回调靠 `TapSDK.jslib` → `SendMessage("TapExtManagerHandler")`，依赖 DLL 自建 GameObject | T3.3 真机专门验；若不通再补 jslib（兜底方案：在 `PlatformTapTap` 初始化时检测并 `new GameObject("TapExtManagerHandler")`） |
| P1 | 插件与 wx SDK/minihost 冲突；切换脚本会删 `packages-lock.json`（本次已踩到 spine 漂移） | 只能用 `taptap` 集合构建；`manifest.taptap.json` 已锁 `#2.0.22`；新加 git 依赖一律锁 commit sha |
| P1 | `TapTapUtil.Init()` 首次会往 `Assets/TapTapMiniGame/` 写 `MiniGameConfig.asset` + 背景图，并 `AssetDatabase.Refresh()` | T2.4 定入库/忽略；避免在批处理里反复触发 |
| P1 | 2022.3.62f3c1 上 `TapTapMiniGameSettings/TapProjectConf` 不参与编译（`#if TUANJIE_1_5_OR_NEWER`） | 走旧 `MiniGameConfig.asset`；不要照 Unity 6 文档写 BuildProfile 代码 |
| P1 | 无头调 `TapTapConvertCore.DoExport` 可能在末尾 `GUIUtility.ExitGUI()` 抛异常 | T2.2 里 try/catch 识别 `ExitGUIException` 视为成功，再以产物是否存在为准 |
| P1 | `Tap.Login` 的 `code` 5 分钟、一次性；而 `SDKManager.HandleEvent` 会把回调 JSON 整体打日志 | D1 定字段口径；日志脱敏（不要把 code 直接塞进会打日志的字段而不处理） |
| P1 | 包体：首包 < 60MB、`wasm.br` > 6MB 建议分包 / > 10MB 必须分包（需 IL2CPP + 双端各 2 台采集） | T3.4 记录实际体积；排期留采集窗口 |
| P2 | TapTap 附带 `WeChatWASM.WX` 兼容层，容易被误用 | 规则里明确业务/平台层只用 `TapTapMiniGame.Tap.*` |

---

## 7. 决策点（需要拍板）

| 编号 | 问题 | 选项 | 结论 |
|---|---|---|---|
| D1 | `Tap.Login` 只回 `code`，没有 openid；而 `OnLoginCallBack` 要 `result["uid"]`（`Platform.UID = (string)result["uid"]`，缺 key 有风险） | a) `uid = code`，其他非敏感字段照 4399 格式（`platform:"taptap"`、`loginType:"code"`），code 同时留一份私有字段；b) 改 `OnLoginCallBack` 容错 + 回调只带非敏感字段、code 走私有字段/`GetDataFromNative`；c) 本期不接 `onSignInCallback`，`SignIn` 只把 code 放进 `GetDataFromNative("TAPTAP_LAST_CODE")` | **✅ 已定：a（2026-12-25）**。已落 `PlatformTapTap.cs`（`UID = code`、`_lastCode` 私有字段、回调 `uid/platform/loginType/isBind`）＋ `SDKManager.HandleEvent` 日志脱敏（`code/token/sign/session_key/sessionKey/payCode` 一律打码；TapTap 的 `onSignInCallback` 连 `uid` 一起打码，因为 uid 即 code）。长期接服务端时再评估 b |
| D2 | `IPlatformNative` 没有 `CheckSession/GetFileSystemManager` 这类 tap 专属能力，怎么暴露 | a) 新增可选接口 `ITapTapNative`（`PlatformTapTap` 额外实现，调用方 `as` 取）；b) 走 `GetDataFromNative("TAPTAP_xxx")` 命令串（同工程 `PM_getVersionCode` 风格）；c) 扩 `IPlatformNative` | **⏳ 等 T2 做完再定**。本轮不动：`GetDataFromNative` 只保留通用键（`PM_getVersionCode/PF_DisplayName/...`），不新增 `TAPTAP_*` 命令串；`CheckSession` / `GetFileSystemManager` 暂不封装 |
| D3 | `Assets/TapTapMiniGame/Editor/MiniGameConfig.asset` 是否入库 | a) 入库（配置版本化，AppID 不算 secret）；b) 只入库不用、靠人工填；c) 整体 gitignore | **✅ 已定：a（2026-12-25）**。`.gitignore` 只忽略插件首次 `TapTapUtil.Init()` 自动拷贝的 `Assets/TapTapMiniGame/Runtime/minigame-default/images/`（含 `images.meta`）；`Editor/MiniGameConfig.asset` 入库；`Packages/minigame/README.md` 已加说明。asset 本体待插件首次 `Init()` 生成后随 T2 一起入库 |
| D4 | TapTap 的 `PlatformTapTap` 是否也照 4399 直接落 `IPlatformNative`（跳过 `PlatformServices/AuthService`） | a) 直接 `IPlatformNative`（与 4399 一致）；b) 先搭统一层再实现 | **⏳ 等 T2 做完再定**。本轮 `PlatformTapTap : IPlatformNative` 是按 a 形态落的最小可编译实现（统一层目前 0 行，没有可接的东西）；是否收编进 `PlatformServices/AuthService` 留到 T2 完成后与四端统一层一起复核 |

---

## 8. 进度回写规则

- 每完成一个 T 编号，在 `Docs/minigame_progress.md` 的 §2.2「TapTap 平台实现」行与 §1.6 验证记录里回写（带日期与提交号）。
- 本文档头部「状态」改为实际状态，并在 §0.2 表里把对应行改成 ✅。
- 代码相关：`Assets/Main/Scripts/Framework/SDKManager/*`、`Assets/Editor/PlatformBuild/*`、`ProjectSettings/ProjectSettings.asset`（注意 Unity 回写噪声）都在主仓；切集合/宏改动不要和代码改动混在一个提交里。
