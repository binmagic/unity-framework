# TapTap 小游戏平台实现 · 细化计划

> 状态：🟢 T1/T2 完成 + T3.1 预演出包 + opt1 减包过红线（2026-12-25：平台层 T1、构建器/产物校验 T2 全部落地并编译 0 error；批处理实跑 `BuildAll` 产出真实产物，下午优化轮 1 关 `profilingFuncs` → `game.zip` 16.14MB / `game_wasm_split.zip` 19.02MB / `wasm.br` 8.05MB，校验 Errors:0，见 [taptap_export_report.md](./taptap_export_report.md) §6；D2-b/D4-a 已落地 · 官方文档复核见 §1.1 · 分包机制与代码组织审计见 §2.3） · 制定日期：2026-12-25
> 依据：`com.taptap.minigame` 2.0.22（2026-12-09 发布，已随 `taptap` 集合真实安装并编译通过）+ 官方文档 `developer.taptap.cn/minigameapidoc`（2026-12-25 复核）
> 上游：[minigame_plan.md](./minigame_plan.md) §1.4 / §4.3（14 小节）/ 附录 B.2；[minigame_technical_design.md](./minigame_technical_design.md) §4.4 / §12.4 / §15.4
> 台账：[minigame_progress.md](./minigame_progress.md)
> 标记：✅ 完成 · 🟡 进行中 · ⛔ 阻塞 · ❌ 未开始 · ⏳ 待定

---

## 0. 现在到哪一步了

**一句话**（2026-12-25 下午更新）：TapTap「方案文档 + Package 集合 + 插件安装编译 + 平台层（T1）+ 构建器 / 产物校验（T2）」全部落地，**批处理实跑产出真实产物并完成优化轮 1 减包**——`game.zip` 16.14MB、`game_wasm_split.zip` 19.02MB、`wasm.br` 8.05MB（占位 AppID `taptap_minigame_test`，见 [taptap_export_report.md](./taptap_export_report.md) §6）；**原唯一硬门槛 `wasm.br` 10.36MB > 10MB 已靠关 `profilingFuncs` 消除，校验 Errors:0**，平台 Wasm 分包降级为可选优化（>6MB 建议线）。P0 的 20+ undefined symbol 被插件自带的 `-s ERROR_ON_UNDEFINED_SYMBOLS=0` 绕过链接（**运行时地雷仍在**）。决策点 D1–D4 全部落地。真机、上传、提审未做（等 AppID + 登录授权；**D11：云存档/排行榜/成就暂不接，只接广告**，统一服务层设计见 [minigame_services_design.md](./minigame_services_design.md)）。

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
| WebGL 宏（T1.3） | ✅ | `ProjectSettings.asset` WebGL 宏已写 `TAPTAP_MINIGAME;MINIGAME`；Editor 注入/清除方法 `TapTapBuildInfo.ApplyDefineSymbols()/ClearDefineSymbols()` 已落（幂等、保留其他宏）。**坑**：每次构建后 Unity 会回写 `MOREMOUNTAINS_NICEVIBRATIONS`，提交前要还原 |
| 配置资产入库策略（D3-a / T2.4） | ✅ | `.gitignore` 忽略 `Assets/TapTapMiniGame/Runtime/minigame-default/images/`（含 `images.meta`）与插件导出时自建的 `Assets/TJ-WASM-SDK-V2/`；`Assets/TapTapMiniGame/Editor/MiniGameConfig.asset` 已由插件首次 `Init()` 生成并入库（Appid 已清空、DST 为本机绝对路径） |
| `TapTapBuildInfo`（T2.1） | ✅ | `Assets/Editor/PlatformBuild/TapTapBuildInfo.cs`：`ScriptableObject`（`Create > MiniGame > TapTap Build Info`），字段与插件 `TJProjectConf`/`CompileOptions` 对齐（appId/appVersion/buildDescription/orientation/assetLoadType/cdn/compressDataPackage/memorySize/dst/developBuild/scriptDebugging），`Validate()` 含插件硬限制（memorySize < 1024、CDN 模式必填 cdn） |
| `TapTapMiniGameBuilder`（T2.2） | ✅ | `Assets/Editor/PlatformBuild/TapTapMiniGameBuilder.cs`：菜单 `Build/TapTap/1.校验`·`2.构建并导出`·`3.校验产物...`；静态入口 `Validate()/ApplyBuildInfo()/BuildAll()/ValidateArtifact()`；**插件类型全部走反射**（`AppDomain` 找 `TapTapMiniGame.TapTapUtil/TapTapBuildWindowHelper/TapTapConvertCore`、`minihost.editor.UnityUtil`）→ 非 taptap 集合也能编译；自己校验 Profile（插件 `ValidateRequiredFields` 读 GUI 表单数据，无头下为空，故传 `validateFields=false`）；`BuildAll` 支持 `-tapTapDst/-tapTapAppId/-tapTapCdn` 内存覆盖（不落盘）；失败时 `EditorApplication.Exit(1)` |
| 产物校验（T2.3） | ✅ | `Assets/Editor/PlatformBuild/TapTapArtifactValidator.cs`：定位 `converted/game|根|≤3 层子目录` 的 zip；zip 根三件套 `game.js/game.json/project.config.json` + 符号文件归属（`game.zip` 剔除、split 全量）；`deviceOrientation ∈ {portrait,landscape}` 且与 Profile 一致；`showStatusBar`/`networkTimeout` 缺失只记 NOTE、写了才校验；`wasm.br` > 6MB WARN / > 10MB ERROR；`game.zip` > 60MB ERROR / > 20MB WARN；文本扫描（localhost/ws:///http:///wx.）统一 WARN；`isWasmSplitSupport` 从 split zip 内 game.json 读真实值 |
| 导出实跑（T3.1 预演 + opt1 减包） | 🟢 | 第 1 次卡 XLuaGen 过期（需 WebGL 目标下重生成 `CSObjectWrapEditor.Generator.GenAll`）；第 2/3 次 `Build Finished, Result: Success`；**opt1（2026-12-25 下午关 `profilingFuncs`）产出 `../TapTapBuild/{game.zip 16.14MB, game_wasm_split.zip 19.02MB}`，`wasm.br` 8.05MB，校验 `Errors:0 / Warnings:5`（8.05MB>6MB 仅建议分包；其余全是引擎/兼容层自带文本）**。详见 [taptap_export_report.md](./taptap_export_report.md) §6 |
| D2-b 专属能力命令串（2026-12-25 下午） | ✅ | `PlatformTapTap` 落 `TAPTAP_*` 命令串（契约见 §2.1）：异步 `TAPTAP_CheckSession / TAPTAP_GetPrivacySetting / TAPTAP_RequirePrivacyAuthorize` → `onTapTap*` 事件 + 结果缓存；同步 `TAPTAP_SDK_AVAILABLE / TAPTAP_SESSION_VALID / TAPTAP_PRIVACY_NEED_AUTH / TAPTAP_SYSINFO[:key] / TAPTAP_DEVICEINFO / TAPTAP_ACCOUNTINFO / TAPTAP_LAUNCHOPTIONS`；`GetPermissionByType` 接隐私缓存；`SDKManager.HandleEvent` 加三个 `onTapTap*` 占位 case（不新增 EventId——`EventComponent.Fire` 无订阅者会抛异常） |
| D4-a 架构形态（2026-12-25 下午） | ✅ | 维持 `PlatformTapTap : IPlatformNative` 直接实现（与 4399 一致），不引入 `PlatformServices/AuthService` 统一层；统一层四端一起做时再复核收编（T5） |

### 0.2 未开始 / 缺口

| 项 | 状态 | 说明 |
|---|---|---|
| 正式 AppID 构建 | ❌ | 实跑用的是占位 `taptap_minigame_test`；`MiniGameConfig.asset` 里 Appid 已清空，等运营/发行给正式小游戏 AppID 后填上重跑 `BuildAll` |
| `wasm.br` 10.36MB 超 10MB | ✅ 已消除 | opt1 关 `profilingFuncs` 重构建 → 8.05MB（−22.3%），Errors:0；symbols 不受影响（`debugSymbolMode=External` 无条件生成），平台分包能力保留；>6MB 建议线仍在，分包降级为可选优化（§2.2/§2.3） |
| 缺失符号运行时验证（R1） | ⛔ | 链接被 `ERROR_ON_UNDEFINED_SYMBOLS=0` 放行，但 `luaopen_pb/pbnode/rapidjson/lpeg/mpack/split/native`、`ZLibCompress*`、`xluaL_loadfile`、`Tap_ContactBattleCallback`/`Tap_ContactCloudSaveCallback` 等一被调用就会崩；需在模拟器/真机验启动链 |
| T2.5 上传与自测入口（CLI） | 🟡 | `Tools/taptap_upload.sh` 已落（预检 + `--dry-run` 实跑通过：CLI 侧 archive_preflight 69 条目、entrypoint=game.json、0 violations/0 warnings）；`taptap-cli` 已装但**未登录**（`hasAccessToken=false`），真实上传等用户设备码授权 + 正式 AppID |
| 真机 / 模拟器 / 调试 | ❌ | 产物有了，一条都没在 TapTap 客户端/Dev Tools 里跑过（T3.2–T3.4） |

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

### 1.1 官方文档对齐（2026-12-25 复核 `developer.taptap.cn/minigameapidoc`）

入口：[小游戏文档指引](https://developer.taptap.cn/minigameapidoc/quick-start/document-guide/)；本文复核了文档指引、[Unity 适配指南](https://developer.taptap.cn/minigameapidoc/dev/engine/unity-adaptation/guide/)、[Unity WebGL 适配方案](https://developer.taptap.cn/minigameapidoc/dev/engine/unity-adaptation/unity-webGL/)、[开发概览](https://developer.taptap.cn/minigameapidoc/dev/tutorial/overview/)、[登录态管理](https://developer.taptap.cn/minigameapidoc/dev/tutorial/open-capabilities/login-management/)、[auth.code2Session](https://developer.taptap.cn/minigameapidoc/dev/server/login/code2Session/)、[CLI 安装](https://developer.taptap.cn/minigameapidoc/dev/engine/cli-guide/cli-setup/)、[包体上传与自测](https://developer.taptap.cn/minigameapidoc/dev/engine/cli-guide/package-upload/)、[Wasm 分包](https://developer.taptap.cn/minigameapidoc/dev/tutorial/performance/launch/wasm-subpackage/)、[小游戏配置](https://developer.taptap.cn/minigameapidoc/dev/dev-support/config/)、[真机调试](https://developer.taptap.cn/minigameapidoc/dev/dev-support/debugging/)、[能力矩阵](https://developer.taptap.cn/minigameapidoc/dev/engine/capability-matrix/)。

**上线流程（官方 5 阶段）**：入驻建游拿 `appId` → 引擎适配开发（`@taptap/cli` 联调发包）→ 调试优化 → 备案与提审 → 运营变现。我们当前在阶段 2 的「导出 + 上传自测」之前。

| 官方事实 | 出处 | 对我们的影响 / 修正 |
|---|---|---|
| 小游戏最小结构：`game.js`（入口）+ `game.json`（小游戏配置）+ `project.config.json`（工程配置） | 开发概览 | **T2.3 校验补 `project.config.json`**；zip 根目录三件套齐全 |
| `game.json` 官方字段只有：`deviceOrientation`（`"portrait"`/`"landscape"`）、`showStatusBar`、`networkTimeout{request,connectSocket,uploadFile,downloadFile}`（ms，默认 60000）、`workers`、`subpackages`（兼容 `subPackages`）；**没有** `convertToolVersion` / `isWasmSplitSupport` | 小游戏配置 | **修正 T2.3**：`convertToolVersion` / `isWasmSplitSupport` 是插件 `PostProcess` 自己写的非文档字段，只做记录/提示，不做硬校验；硬校验改为 `deviceOrientation` 合法值 + `showStatusBar` 布尔 + `networkTimeout` 各键为正数 |
| 导出入口：菜单 `TapTap 小游戏 > 构建` → 面板填必要信息与配置、设导出路径 → 「生成 TapTap 小游戏」→ 导出目录里 `game.zip` 与 `game_wasm_split.zip`；wasm 文件在 `converted/game/wasmcode/*.unityweb.wasm.br` | Unity WebGL 适配方案 / Wasm 分包 | T2.2 产物定位：`<导出根>/converted/game/` 下找两个 zip；`TapTapBuildWindowHelper.BuildTapTapMiniGame` 对应「生成」按钮 |
| 插件版本：2.0.5 / 2.0.6「不再支持」，文档只给 latest；推荐 Unity 2022.3+ 或团结 1.2+；**插件与 wx sdk / minihost sdk 不兼容，必须手动卸载** | Unity WebGL 适配方案 | 我们锁的 2.0.22 在支持范围内；Package 集合切换 + 构建前校验已覆盖互斥要求 |
| 限制：无多线程（`System.Threading` 不支持）；无法 IDE 断点调试；WebGL 图形 API ≈ GLES2/3.0 | Unity WebGL 适配方案 | 列风险：XLua / 网络 / 数据层里任何 `Thread`/`Task.Run`/`System.Threading` 用法在 TapTap 产物上都会炸，T3 前先扫一遍 |
| 包体：整包 ≤ 60M；首包压缩后 < 60M（优秀线 20M）；`*.wasm.br` > 6M 建议开 Wasm 分包、> 10M 必须开 | 开发概览 / 适配指南 / Wasm 分包 | **修正 T3.4**：阈值就是官方的 6M/10M；开启分包**不是构建开关**，是上传后在平台侧做「扫码采集函数 → 生成分包 → 提交」（Android/iOS 各 ≥2 台真机、覆盖新手与首关、首包函数 ≥ 总函数 30%、新增分包函数 ≤ 10）——属 QA/运营流程，要排采集窗口 |
| 登录：`tap.login()` 拿一次性 `code`（5 分钟）→ 服务端 `GET https://cloud-miniapp.tapapis.cn/auth/v1/jscode2session?appid&secret&js_code&grant_type=authorization_code` → `{errcode, errmsg, openid, session_key, unionid?}`；错误码 `0` 成功、`-1` 通用异常、`1040029` code 无效/过期；网关只透传 `1000000~1999999` 业务码，其余折叠成 `-1`；`session_key` 严禁下发客户端；`tap.checkSession()` 校验登录态 | 登录态管理 / code2Session | T5 服务端按这套字段定；**`1040029` 应回到客户端触发重新 `SignIn`**（`-1` 视为服务端/配置错误不可重试）；`unionid` 可选，不能当必填。D1 的 `uid = code` 仍是「服务端换 openid 前的临时身份」，落地 T5 后必须以 `openid` 为业务身份。回调字段官方口径是 `errno + errMsg` → T3.3 真机核对 `RequestFailCallbackErr` 的 errno 值，再细化 `TAPTAP_LOGIN_CANCEL` |
| 上传：`@taptap/cli`（`taptap-cli`，Node ≥ 16）`npm i -g @taptap/cli`；`taptap-cli auth login`（浏览器授权）→ `auth status` → `identity list-games` 拿 `appId`；`package list --app-id`；`package upload --app-id <id> --file <.zip> --version x.y.z [--dry-run]`；`package status --app-id` 查解析状态与自测二维码；版本号 `x.y.z` 三段整数严格递增；**Unity 包是「先传包体、再绑版本触发平台解析」两步**；H5 包体与引擎小游戏包体是不同通道，不可混用 | CLI 指南 / 包体上传 | **新增 T2.5**：构建产物之后的「上传 + 取自测码」用 CLI 串起来（菜单第 4 步或独立脚本 `taptap_upload.sh`），CI 也走 `--dry-run` 预检；上传文件用 `game_wasm_split.zip`（要开启分包时）或 `game.zip` |
| 调试：VS Code 插件 `TapTap MiniGame Debugger`（VS Code 打开目录须是小游戏包根目录、手机与电脑同局域网、TapTap 账号有该游戏测试权限）；Android 用 Chrome `chrome://inspect` + `adb forward tcp:9229 tcp:9229` + 游戏内右上角「开发调试 → 打开调试」；iOS 用 Safari 网页检查器 / vConsole / 设备日志（子系统 `com.taptap.instantGame`）；PC 用 TapTap PC 客户端打开开发版；测试账号在「商店→小游戏管理→包体管理→设置自测用户」加 | 真机调试 | T3.2/T3.3 的验收路径照这套写；PC 客户端也进验收范围（新增一列） |
| 能力矩阵：登录全端支持；虚拟支付**仅 Unity**；激励视频全端；Banner/插屏/原生模板在 PC 不支持（`errno=100`）；TapDB PC 部分支持；云存档全端；离线模式仅 Android/iOS 引擎包；**TCP/UDP Socket、Worker 等底层能力只在 Android/iOS 运行时提供，PC 端没有对应 `tap.*` 桥接** | 能力矩阵 | T4 网络：**WSS↔TCP 网关方案比直连 `tap` TCP Socket 更稳**（PC 端没有 TCP 桥接，直连方案会把 PC 端排除）；支付只对 Unity 开放 → 我们的 Unity 产物可做 IAP，但本期仍不做 |
| 运行时：Android 基于 V8、iOS 基于 WKWebView（高性能模式）、PC 支持 WebGL 2.0；Android/iOS wasm 支持 JIT（以真机为准） | Unity WebGL 适配方案 | T3 记录真机表现时的对照口径 |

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

### 2.1 D2-b：TAPTAP_* 命令串契约（2026-12-25 落地）

不扩 `IPlatformNative`，沿用工程 `PM_getVersionCode` 命令串风格。Lua 侧直接 `CS.GameEntry.Sdk:SendDataToNative(cmd, "")` / `CS.GameEntry.Sdk:GetDataFromNative(cmd, "")`。

**异步命令（`SendDataToNative`）**：结果经 `SendDataToGame → HandleEvent` 回传（日志自动脱敏），同时缓存到 `PlatformTapTap`；**不新增 EventId**（`EventComponent.Fire` 无订阅者会抛异常），业务侧用下面的同步缓存键读取。

| 命令 | 底层 API | 回传事件 | 事件 payload | 缓存键 |
|---|---|---|---|---|
| `TAPTAP_CheckSession` | `Tap.CheckSession` | `onTapTapCheckSession` | `{valid:bool, errorNo:""或errMsg}` | `TAPTAP_SESSION_VALID` |
| `TAPTAP_GetPrivacySetting` | `Tap.GetPrivacySetting` | `onTapTapPrivacySetting` | 成功 `{needAuthorization:bool, privacyContractName:string, errorNo:""}`；失败 `{errorNo:errMsg}`（不动缓存） | `TAPTAP_PRIVACY_NEED_AUTH` |
| `TAPTAP_RequirePrivacyAuthorize` | `Tap.RequirePrivacyAuthorize` | `onTapTapPrivacyAuthorize` | `{ok:bool, errorNo:""或errMsg}` | — |

**同步键（`GetDataFromNative`）**：

| 键 | 返回 |
|---|---|
| `TAPTAP_SDK_AVAILABLE` | `"1"/"0"`（InitPlatform 探活结果） |
| `TAPTAP_SESSION_VALID` / `TAPTAP_PRIVACY_NEED_AUTH` | `"1"/"0"`，`""`=未检查/未知 |
| `TAPTAP_SYSINFO` / `TAPTAP_DEVICEINFO` / `TAPTAP_ACCOUNTINFO` / `TAPTAP_LAUNCHOPTIONS` | 官方同步接口结果整体 JSON（`JsonMapper.ToJson`，异常返回 `""`） |
| `TAPTAP_SYSINFO:<key>` | 系统信息单字段（如 `brand/model/system/platform`），字符串原值、其他类型 JSON 标量 |

`GetPermissionByType`：查过隐私设置按缓存回答（`needAuthorization → "0"`），未查过兜底 `"1"`。

**边界**：插件 C# 封装没有 `GetFileSystemManager` / `env.USER_DATA_PATH`（只在 WX 兼容层有，业务不碰），文件系统能力本期不暴露，需要时另评估；一次性登录 `code` 仍只存 `_lastCode` 私有字段，不经命令串外泄。

### 2.2 分包策略（2026-12-25 分析；下午全文吸收官方 Wasm 分包页 + opt1 减包落地）

**现状体积**（opt1 后：zip 压缩 16.14MB；基线 T3.1 预演为未压缩 30.1MB / zip 18.42MB）：

| 构成 | 体积 | 红线 |
|---|---|---|
| `data-package/*.webgl.data.unityweb.bin.txt`（首包资源） | 16.9MB | 整包 ≤60MB / 首包压缩 <60MB（优秀线 20MB）→ 当前 16.14MB，已低于优秀线 |
| `wasmcode/*.wasm.br`（代码，原始 wasm 46.5MB） | **8.05MB**（opt1 后；基线 10.36MB） | >10MB 必须分包 → **已突破**；>6MB 建议 → 仍在（可选优化） |
| 框架/SDK/背景图等 | ~2.3MB | — |

**路线 A · 先减包（无需 AppID，优先试）**：`MiniGameConfig.asset` 原 `profilingFuncs: 1`（插件据此加 `--profiling-funcs`，保留函数名段、增大 wasm）→ **2026-12-25 下午已改 0 并重构建**（结果见 [taptap_export_report.md](./taptap_export_report.md) §6）。安全性已核实：symbols 文件由 `debugSymbolMode=External` 无条件生成，与 `--profiling-funcs` 无关，减包不破坏平台分包能力（§2.3）。`Il2CppOptimizeSize` 已 =1（无余地）；`fbslim: 0` 可试开（面板「首包瘦身」类选项，语义以面板为准）；再不够查 `managedStrippingLevel`（提高裁剪等级需 link.xml 保 XLua 反射，风险高放最后）。代价：关 profiling-funcs 后崩溃堆栈/性能分析少函数名（调试包可再开）。

**路线 B · 平台侧 Wasm 分包（opt1 已解除强制项；现为 >6MB 建议线 / 启动 / 内存的可选优化）**：
- **官方背景与机制**（2026-12-25 下午官方页全文吸收）：典型小游戏 wasm ≈30MB、Brotli 后 br ≈6MB；本工程 opt1 后 46.5MB / 8.05MB，代码量偏重（XLua C 运行时 + 完整 C# 框架），仍在「建议分包」区间。机制：把 wasm 拆成**主包（启动加载）+ 子包（延迟异步加载）**，先加载较小首包进主场景，再异步加载其余。收益三条：① 首包变小 → 下载/编译更快 → 启动优化；② iOS 内存下降、支持更多低端机（官方例：30MB 代码约省 150MB）；③ 编译时间减少 → **降低游戏前期发烫**。
- **前提 0（隐藏依赖）**：采集要真机把游戏玩起来——R1 缺失符号（`luaopen_pb/lpeg/mpack` 等）会让 Lua 启动崩，**必须先解 P0/R1**，否则采集无从谈起。
- **前提 1**：正式 AppID + 建游 + CLI 登录；在「小游戏包上传平台」上传 **`game_wasm_split.zip`**（含 `webgl.wasm.symbols.unityweb`，服务端对 Wasm 做函数预处理；普通自测上传才用 `game.zip`，`taptap_upload.sh --zip game_wasm_split.zip`）。
- 流程：后台【开启分包】（只是采集准备，不是真分包）→ 扫采集码（**Android/iOS 各 ≥2 台**，尽量覆盖全场景、**必须覆盖新手教学 + 首关**——否则玩家启动过程就触发子包函数加载，产生负向效果）→ 关注【首包函数】**每轮采集新增 <10**（数字 1 分钟刷新，期间别离开分包界面）→【生成分包】等 3~5 分钟至【已分包】→**【提交】才真正生效**；可【编辑】再采集、【自测】扫开发版二维码验证，多次重复，观察【新增分包函数】**>100 就再【生成分包】**直到不涨。
- 提审验收：**【首包函数】≥【包含的总函数】30%、【新增分包函数】≤10**，否则继续采集/扫码自测并生成新分包；用**未参与采集的设备（iOS 和 Android 都需要）**自测，流畅无明显卡顿。
- 增量分包：适用于**无较大代码修改（大范围重构、更换引擎不适用）**；【开启分包】→【引用历史分包】选已分包历史版本→【确认使用】→**此时【首包函数】不会立即更新、仍显示 0，不必等，直接【生成分包】**→ 忽略提示点【继续分包】→【分包中】等完成 →**【提交】才正式完成**；提审前仍需自测验证新增内容，关注【新增分包函数】按需再生成。
- 上线后监控：**【新增分包函数】>100 要及时重新【生成分包】**，避免影响线上用户体验。
- **当前定位（opt1 后）**：8.05MB 落在 6~10MB 建议区间，分包不再是上线强制项；做不做取决于启动时长 / iOS 低端机覆盖要求。成本 = QA 采集窗口 + R1 前置；收益侧本工程代码量大于官方示例，iOS 内存/发烫收益预期更明显；且 Lua 热更不改 wasm（§2.3），增量分包维护成本低于一般 Unity 项目。

**路线 C · 资源侧（与 A/B 并行，不冲突）**：`assetLoadType` 0=CDN / 1=包内（当前 1）→ 改 0 把 16.9MB 首包资源移出包（**需要 CDN 地址**，到位再动）；`compressDataPackage=1` 首包资源 Brotli 压缩（启动约 +200ms，官方建议配合分包加载用）；`texturesPath/needCacheTextures` 纹理缓存、`StreamCDN` 流式资源后续按需。

**执行顺序**：A（2026-12-25 下午已执行，wasm.br 8.05MB 已过强制线，见 [taptap_export_report.md](./taptap_export_report.md) §6）→ B 为可选优化，等 AppID + R1 到位后评估（做则按 §2.3 采集覆盖清单走）→ CDN 到位后做 C。

### 2.3 分包机制深读与代码组织（2026-12-25，依据「学所以然」《Unity转换微信小游戏优化(7)——小游戏分包逻辑》+ 本插件源码核对）

> 原文：https://mp.weixin.qq.com/s/OSwJRoAnCDoJLdKyyRT2bA（2024-05-15）。讲的是微信分包插件，但函数级拆分 / 扫码采集 / 增量继承的机制与 TapTap 平台侧分包同构，以下逐条对照本工程核实。

**机制对照（文章说法 → 本工程事实）**：

| 文章要点 | 本工程核实 / 落地 |
|---|---|
| 拆分按函数粒度，与 Symbols 文件对应 | ✅ 且** symbols 与 `--profiling-funcs` 无关**：插件 `TJExtDef.cs:191` 无条件设 `PlayerSettings.WebGL.debugSymbolMode = External` 生成 `webgl.wasm.symbols.unityweb`；`profilingFuncs` 只控制 wasm 内函数名段（`TJExtDef.cs:336-338`）。**这是路线 A 减包不破坏路线 B 分包能力的安全依据** |
| wasm 哈希变化 → 新版本；不变 → 沿用旧版本分包数据 | ✅ 产物文件名即哈希：`wasmcode/<md5后16位>.webgl.wasm.code.unityweb.wasm.br`。基线 wasm md5 `2ad27a29bc3d558c881aaee8f86d8033` → 前缀 `bc3d558c881aaee8`。**每次构建把 wasm md5 记进导出报告，作为【引用历史分包】的版本台账** |
| 上传时填「版本描述」，后续继承分包靠它查找 | ✅ `MiniGameConfig.asset` 有 `buildDescription` 字段，已定命名约定：`<分支阶段>-<优化轮次>-<日期>`（当前 `step0-opt1-profiling-off-20261225`） |
| 真机采集**不要求**连开发者工具，任何扫当前版本二维码运行的真机都算 | ✅ TapTap 对应「自测用户」扫码：QA 只需被加进自测用户名单，扫码玩即可，无需接调试器。**采集人力可以放宽到整个 QA 组** |
| 从零采集的首轮真机运行可能卡顿，属正常 | ✅ 未收集函数按需从服务器以 JS 片段加载，首轮卡顿是机制使然；写进 QA 预期，别当 bug 报 |
| 迭代采集：发布分包 → 真机跑 → 新增函数累积 → 重新生成 → 直到新增不涨 | ✅ 与 TapTap【生成分包】→【新增分包函数】>100 再生成的口径一致（§2.2 路线 B）；微信「收集到一定比例即可发布」对应 TapTap 提审线「首包函数 ≥30%」 |
| 增量分包：按版本描述继承，工具自动对比 symbols 确定继承函数 | ✅ TapTap【引用历史分包】同构；**本工程 Lua 热更不改 wasm（见下），继承收益比一般 Unity 项目更大** |
| Profile / Release 两档：Profile 多调试数据可继续迭代，Release 终发 | TapTap 对应自测包 / 正式包；采集行为一致，正式提审前用未参与采集的设备验流畅度 |
| 分包收益根源：未收集函数不进首包实例化 → 初始化内存大降（iOS 强杀问题） | ✅ 与官方「30MB 代码约省 150MB iOS 内存」一致。**注意两平台机制差异**：微信把未收集函数编译成 JS 片段存服务器按需加载；TapTap 是拆主/子两个 wasm 包、子包异步加载（官方页口径）——都降低首包实例化内存。本工程 `MemorySize=496MB` 已贴近插件 500MB 告警线，iOS 启动失败时优先怀疑内存，分包是解法之一 |

**代码组织三原则 · 本工程审计结论**：

1. **函数复用 / 统一上报**（文章：同类功能写成带参数的单一函数，别一功能一函数）→ ✅ 已符合：C# 侧 `AnalyticsEvent` 集中定义事件名常量，统一走 `SDKManager.LogEvent` 入口（Firebase/AppsFlyer 语义层）。**后续新增 C# 打点/上报沿用此结构，禁止一事件一函数**。
2. **数据驱动优于多态**（文章：玩法多样性用参数/数据控制，别一类一 class）→ ✅ **本工程天然符合，且比文章场景更优**：业务逻辑在 Lua（261 个文件），**Lua 函数不是 wasm 函数**——wasm 函数集 = IL2CPP 编译的 C# + XLua C 运行时 + 引擎。Lua 的 `BaseClass` 继承、一 UI 一类都不增加 wasm 函数数；玩法走配置表（`GetTableData`）数据驱动。
3. **核心逻辑集中 + 采集覆盖**（文章：核心函数放同一命名空间，测试尽量覆盖核心逻辑）→ 本工程 wasm 函数大头是 **XLuaGen 350 个 Wrap**（每个暴露给 Lua 的 C# API 都是 wasm 函数）+ C# 框架（`UnityGameFramework.*` / `GameEntry`）。它们跨 Lua 内容更新**稳定不变** → **Lua 热更不改 wasm 哈希 → 分包数据可全量继承**，这是本工程对增量分包最大的架构红利。新增 C# API（新 Wrap）时才需要针对性补采集。

**采集覆盖清单（T3.4 采集时 QA 按单走，确保核心 wasm 函数进首包）**：

| 段 | 必覆盖路径 | 对应 wasm 函数群 |
|---|---|---|
| 启动链 | 冷启动 → `GameEntry`/`ApplicationLaunch` → XLua 初始化 → `GameMain.lua` → `Global.lua` 全量加载 → Loading | 框架初始化、XLua C 运行时、Wrap 注册 |
| 登录 | TapTap 登录 → 服务端校验 → 进主城（含断线重连一次） | SDKManager/PlatformTapTap、SFS 网络、pb 协议（**R1 修复后**） |
| 核心玩法 | 新手教学全程 + 首关/首场战斗 + 主城高频操作（建筑/升级/收菜类） | 高频 Wrap（UI/配置表/资源/音频） |
| 通用系统 | 开闭 3~5 个典型 UI、切场景、音频开关、设置、一次打点上报 | UI 框架 Wrap、SceneManager、AnalyticsEvent |
| 边界 | 后台切回（OnShow/OnHide）、弱网一次、低内存机型各 1 台 | 生命周期回调、网络超时路径 |

> 采集设备：Android/iOS 各 ≥2 台（官方硬要求），其中至少 1 台低端机；首轮卡顿属正常（见上表）。每轮采集后盯【首包函数】新增 <10 再生成。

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

> **状态（2026-12-25 实跑后）**：T2.1 ✅ · T2.2 ✅ · T2.3 ✅ · T2.4 ✅ · T2.5 🟡（`Tools/taptap_upload.sh` 已落、dry-run 通过；未登录/未真传）。与下表的实现偏差：① 产物落在 `<DST>/` 根（`webgl/`+`minigame/`+两个 zip），不是 `converted/game/`（校验器两种都认）；② `showStatusBar`/`networkTimeout` 插件 2.0.22 不写 → 校验改为缺省记 NOTE；③ 文本扫描全部降为 WARN（命中项均为引擎/兼容层自带）；④ 构建入口走反射调 `TapTapConvertCore.DoExport`（不调 `BuildTapTapMiniGame`，因为后者会先跑读 GUI 表单的 `ValidateRequiredFields`）；⑤ 实跑先重生成 XLuaGen，再产出 18.42MB/21.31MB 两个 zip，见 [taptap_export_report.md](./taptap_export_report.md)

| ID | 任务 | 产出 | 验收 | 估时 | 依赖 |
|---|---|---|---|---|---|
| T2.1 | `TapTapBuildInfo`（ScriptableObject，菜单 `Create > MiniGame > TapTap Build Info`）：`appVersion / orientation / cdn / dst / compressDataPackage / memorySize / scriptDebugging / buildVersion` 等，字段名对齐 `FindPropertyRelative` 那套；`ApplyDefineSymbols()` 负责写/清 `TAPTAP_MINIGAME` | `Assets/Editor/PlatformBuild/TapTapBuildInfo.cs` | 能在 Project 窗口创建 asset；序列化字段齐全 | 0.25 天 | 无 |
| T2.2 | `TapTapMiniGameBuilder`：菜单 `Build/TapTap/1.校验（集合+宏）`、`2.构建并导出（调 TapTapBuildWindowHelper.BuildTapTapMiniGame）`、`3.校验产物`；静态入口 `Validate() / BuildAll() / ValidateArtifact(path)` 供 `-executeMethod` 与 CI 调用；入口先跑 `PackageSetValidator.ValidateFor("taptap")`（不通过直接失败），再把 `TapTapBuildInfo` 写进 `Assets/TapTapMiniGame/Editor/MiniGameConfig.asset`（或提示人工在 `TapTap小游戏 > 构建` 面板填一次） | `Assets/Editor/PlatformBuild/TapTapMiniGameBuilder.cs` | 菜单出现；非 taptap 集合时直接报错退出；CLI 可调用（注意 `TapTapConvertCore.DoExport` 末尾可能在无头模式抛 `ExitGUIException`，需要 try/catch 识别为成功） | 0.5 ~ 0.75 天 | T1.3、T2.1 |
| T2.3 | 产物校验 `ValidateArtifact`（**2026-12-25 按官方文档修正**，见 §1.1）：`<导出根>/converted/game/` 下必须有 `game.zip` + `game_wasm_split.zip`；zip 根目录三件套 `game.js` / `game.json` / `project.config.json` 齐全；`game.json` 硬校验 `deviceOrientation ∈ {portrait,landscape}`、`showStatusBar` 为 bool、`networkTimeout` 四键为正数（插件写的 `convertToolVersion`/`isWasmSplitSupport` 非官方字段，只记录不硬校验）；zip 内不得含 `webgl.wasm.symbols.unityweb`（`game.zip` 应剔除、`game_wasm_split.zip` 全量）；扫描产物文本禁 `localhost`、`ws://`、明文 `http://`（CDN 白名单除外）、不得出现 `wx.` / `tt.` / `gamebox.` 业务直调；体积：`game.zip` ≤ 60MB、`*.wasm.br` > 6MB 警告 / > 10MB 报错级提示 | 同 T2.2 文件或独立 `TapTapArtifactValidator.cs` | 校验函数对空目录/缺 zip 能明确报错；对 4399 产物也能复用扫描思路 | 0.5 天 | T2.2 |
| T2.4 | `Assets/TapTapMiniGame/` 入库策略：建议入库 `Editor/MiniGameConfig.asset`（配置版本化、与 `TapTapBuildInfo` 对应），忽略自动复制的 `Runtime/minigame-default/images/background.png`；同步 `.gitignore` 与 `Packages/minigame/README.md` 的一行说明 | `.gitignore`、README | 切集合后首次打开不再产生未跟踪脏文件 | 🟡 策略已落（2026-12-25，D3-a）：`.gitignore` 已忽略 `Assets/TapTapMiniGame/Runtime/minigame-default/images/`（含 `images.meta`）；README 已补一行；`MiniGameConfig.asset` 本体待插件首次 `Init()` 生成后随 T2 入库 | T2.2 |
| T2.5 | **（2026-12-25 落）上传与自测入口**：`Tools/taptap_upload.sh`（bash），两阶段：`upload-mini-app-package <dst>/game.zip`（artifact，不可自测）→ 解析 artifactId/taskId → `package-management +create-mini-app-version --artifact-id --task-id --version-name --qr-output <dst>/self-test-<ver>.png --yes`（package_id 读回）。`--preflight`（离线，zip 根入口检查）/`--dry-run`（CLI 预演，占位 app-id/dev-id 即可）/`--yes`（真实写入）；`--version` 三段数字校验；`--idempotency-key` 固定为 `taptap-miniapp-<ver>-<artifactId>`；脚本 cd 到包体父目录以满足 CLI「路径须在 cwd 内」；真实上传用 `game.zip` 不用 split | `Tools/taptap_upload.sh` | 预检 + dry-run 已跑通；真实上传待登录 + 正式 AppID | 0.25 天 | T2.2 |

> **T2.5 实跑事实（2026-12-25）**：① 口语里的 `package upload` 在 CLI 里不存在，实际是 `upload-mini-app-package <dir|zip>` + `package-management +create-mini-app-version`（见内置 skill `taptap-package-management` 的 `references/mini-app-version-workflow.md`）；② 上传路径必须在 cwd 内（绝对路径/`..` 越界被拒），故脚本先 cd 到包体父目录；③ `upload-mini-app-package --dry-run` 仍强制 `--app-id/--dev-id`，占位 1 即可离线出 `archive_preflight`；④ 本项目 game.zip 预检：69 条目、entrypoint=game.json、violations=[]、warnings=[]（`game.json`/`game.js` 已在根级，无单层嵌套）；⑤ 上传后不得再调 `complete-mini-app-package-upload`；`artifact_only` 不是失败；⑥ CLI 分包固定关闭（`enable_split=false`），分包须去开发者后台。

**说明**：T2.2 的「把 BuildInfo 写进 `MiniGameConfig.asset`」需要读 `TJEditorScriptObject` 的字段（在 `minihost-plugin.editor.dll` 里，无源码）——如果反射写入太绕，退一步：BuildInfo 只做「版本号 / 输出路径 / 校验项」，AppID 与 CDN 由人工在 `TapTap小游戏 > 构建` 面板填一次并存进 `MiniGameConfig.asset`（资产入库），构建器只读不写。

### T3 · 真机与产物（🟡 T3.1 预演已产出 zip；T3.2–T3.4 待正式 AppID + 登录授权）

> **2026-12-25 实跑结论**：T3.1 ✅（占位 AppID 出包，`isWasmSplitSupport=true`；**opt1 减包后校验 Errors:0，`wasm.br` 8.05MB 已过 10MB 红线**）；T3.2 ✅ 不需要真机就能做的前一半（CLI 已装、未登录）；T3.3/T3.4 ❌。**新增前置**：真机前必须先验证 R1（缺失符号运行时是否阻断启动链）。

| ID | 任务 | 验收 | 依赖 |
|---|---|---|---|
| T3.1 | 切 `taptap` 集合 → `Build/TapTap/2`（或先 `Build WebGL`）→ 出 `game.zip` / `game_wasm_split.zip` | 两个 zip 存在且过 T2.3 校验 | P0（XLua 自定义 C 扩展源码） |
| T3.2 | `Build/TapTap/4`（`taptap-cli package upload` + `package status`）上传并用 TapTap 客户端扫码跑起主界面（Android ≥ 2.83.0 / iOS ≥ 4.55.0；测试账号在「商店→小游戏管理→包体管理→设置自测用户」加）；PC 端用 TapTap PC 客户端打开开发版 | 首屏 10s 内（按机型）；日志无 `wx is not defined` 之类错误；三端（Android/iOS/PC）各起一次 | T3.1 + T2.5 |
| T3.3 | 真机（TapTap 客户端 Android / iOS，可选 PC）：`Tap.Login` 拿到 code、`Tap.CheckSession` 通过、`SignOut` 后重登正常；验证 `TapExtManagerHandler` 自建 GameObject 回调链路（R3）；调试用 VS Code 插件 `TapTap MiniGame Debugger`（同局域网 + 包根目录）或 Android Chrome `chrome://inspect`（`adb forward tcp:9229 tcp:9229`）/ iOS Safari 检查器 + vConsole；顺带核对失败回调的 `errno`（官方口径 `errno + errMsg`） | §4.3.14 登录/会话相关项全过；`TAPTAP_LOGIN_CANCEL` 判定按真机 errno 修正 | T3.2 |
| T3.4 | 包体与分包（策略详见 §2.2，机制与采集清单见 §2.3）：整包 ≤ 60MB、首包压缩 < 60MB；`*.wasm.br` > 6MB 建议 / > 10MB 必须开 Wasm 分包。**路线 A 减包已执行**（2026-12-25 下午关 `profilingFuncs` 重构建，结果见导出报告 §6）；仍超限再走平台侧流程：上传 `game_wasm_split.zip` →「开启分包 → 扫码采集（Android/iOS 各 ≥ 2 台，**按 §2.3 采集覆盖清单走**，每轮首包函数新增 <10）→ 生成分包（3~5 分钟）→ 提交」，验收首包函数 ≥ 总函数 30%、新增分包函数 ≤ 10；**采集前提是真机能玩（R1 先解）**；QA 扫码即可采集（无需接调试器），首轮卡顿属正常；属 QA/运营流程，排采集窗口 | 记录实际体积与分包采集结果；超限进风险表 | T3.1 |

### T4 · 网络 / 资源 / 上传（延后，不排期）

- 网络：TapTap 有 `tap.connectSocket` 与 `Tap.CreateTCPSocket`（`TapTapMiniGame` 里 TCP 回调类型可见）→ Step 0 现场验二进制帧/SFS 兼容性；否则走 WSS↔TCP 网关。HTTP 走 `tap.request`。
- 资源：首包/CDN + `StreamingAssets`（Addressables/AB 按导出相对位置部署）。
- 上传：`taptap-cli package upload`（版本号 `x.y.z` 严格递增）。

### T5 · 统一层与后端（延后，四端一起）

- **能力层 S1 已落地（2026-12-25 傍晚，D11 只接广告）**：`MiniGameServices` 路由器 + `IAdService` + Mock + `TapTapAdService`（dll 广告签名反射核实后 typed 实现）+ Lua `MiniGameManager` 骨架，编译 0 error、冒烟 25/25；云存档/排行榜/成就暂不接（预留设计）。详见 [minigame_services_design.md](./minigame_services_design.md) §9.1 与台账 §1.8；S2 起 Lua 广告 UI + 配置表。
- `PlatformServices / AuthService / IAuthProvider / IAuthBackend / MiniGameBridge`（设计文档 §3 有，代码 0 行）——身份层仍随本阶段。
- 服务端：`GET https://cloud-miniapp.tapapis.cn/auth/v1/jscode2session`（`appid/secret/js_code/grant_type`）→ `openid/unionid` → `platform_identity` → account；`session_key` 不进客户端。
- 服务端契约：本期只有广告发奖风控 `/mg/ad/grant`（services_design §7.2）；云存档/成就/全局榜降级 API 为预留草案（services_design §10.6，D11 暂不接），随本阶段或口径解除后实现。

---

## 4. 建议执行顺序（本轮，先不碰 P0）

```
T1.1 PlatformTapTap.cs                                          ✅ 2026-12-25（含 D1-a + 日志脱敏）
  → T1.2 SDKManager 分支 + PlatformWebGL 收窄（最高优先）        ✅ 2026-12-25
  → T1.3 宏与编译验证                                             ✅ 2026-12-25（宏 + ApplyDefineSymbols/ClearDefineSymbols）
  → T2.1 TapTapBuildInfo                                          ✅ 2026-12-25
  → T2.2 TapTapMiniGameBuilder（校验 + 构建 + CLI，反射调插件）    ✅ 2026-12-25
  → T2.3 产物校验（TapTapArtifactValidator）                       ✅ 2026-12-25
  → T2.4 入库策略                                                 ✅ 2026-12-25（MiniGameConfig.asset 入库、TJ-WASM-SDK-V2/ 忽略）
  → T3.1 预演出包（重生成 XLuaGen → BuildAll）                    ✅ 2026-12-25（opt1 后 game.zip 16.14MB / split 19.02MB / wasm.br 8.05MB，Errors:0）
  → T2.5 上传与自测入口（Tools/taptap_upload.sh）                  🟡 2026-12-25（脚本+dry-run 通过，等登录授权实传）
  → 正式 AppID → 重新 BuildAll → 上传自测码 → 模拟器/真机跑主界面  ⬜
  → R1 缺失符号运行时验证                                          ⛔（wasm.br 10MB 红线已由 opt1 消除；平台分包为可选优化）
  → D2 / D4 决策复核                                               ✅ 2026-12-25（D2-b 命令串落地 + D4-a 维持直接实现，见 §2.1）
```

T1 + T2 + T3.1 预演 + D2/D4 已完成；剩 T2.5 实传（等登录授权）与真机验证。

---

## 5. 阻塞与依赖

| 阻塞 | 影响 | 谁能解 |
|---|---|---|
| **P0：自定义 XLua C 扩展源码缺失**（20+ undefined symbol） | TapTap 链接阶段被插件 `-s ERROR_ON_UNDEFINED_SYMBOLS=0` 绕过 → 出包不再被挡；但真机启动/调用即崩（R1），**真机验证前必须验这条** | 引擎侧找母工程 / 预编译库源码 |
| TapTap 开放平台正式小游戏 AppID（`TapProjectConf.Appid`） | 当前只用占位 `taptap_minigame_test` 出包；上传/建游/提审都要正式 AppID | 运营/发行（开发者中心建游后拿） |
| `taptap-cli` 登录授权（设备码） | 挡 T2.5 上传、自测码、建游/提审全链路 | 用户点授权链接（`taptap-cli auth login --no-wait --json` 给出的 `verification_url`） |
| ~~云存档 / 排行榜 / 成就接入选择~~ | 发布手册硬性要求：Tap 小游戏首次打包上传前必须向开发者正式询问一次（全接 / 只接部分 / 先不接） | **✅ 已拍板（2026-12-25，D11）：先不接，只接广告**；上传时按此口径答复平台 |
| Tap 小游戏 ICP 备案 | 发布手册：Tap 小游戏始终需要 ICP 备案（`taptap-cli schema qualification save-mini-app-filing`），涉证件原件需后台办理 | 运营/发行 |
| 服务端 `/auth/platform/login` + `jscode2session` 未实现 | 挡 T5；不影响 T1 的 code 探测 | 服务端 |

---

## 6. 风险

| 级别 | 风险 | 应对 |
|---|---|---|
| P0 | **R1 缺失符号是运行时地雷**（实跑新发现）：插件 `TJExtDef.PerformBuild` 给 WebGL 加 `-s ERROR_ON_UNDEFINED_SYMBOLS=0`，链接放行但 wasm 里是报错桩。缺失清单：业务扩展 `luaopen_pb/pbnode/rapidjson/lpeg/mpack/split/native`、`loadPbSchemeBinary`/`pbn_*`、`ZLibCompress*`、`BinToStackTable`/`StackTopToBin`/`CopyAndFreeStackTopBuf`/`GetStackTopBufLen`、`WriteBufferToFile`、`InitProfileDelegate`、`RegisterUnityLogger`、`xluaL_loadfile`；插件 `Tap_ContactBattleCallback`/`Tap_ContactCloudSaveCallback` | 上真机前在模拟器/Dev Tools 把启动链（Lua 入口 → 登录 → 进大厅）跑一遍；`require "pb"`/压缩/云存档回调一调用就暴露；根治仍是补 P0 源码 |
| P0 | TapTap 运行时没有 `wx.*`，若 `PlatformTapTap` 未接或分支顺序写错，会掉进 `PlatformWebGL` 直接崩 | T1.2 与 T1.1 同批提交；`PlatformWebGL` 守卫收窄 |
| P0 | `Tap` 类型只在 `UNITY_WEBGL / UNITY_MINIGAME` 且非 `(UNITY_EDITOR && TAP_DEBUG_ENABLE)` 时编译 | 守卫写 `#if UNITY_WEBGL && TAPTAP_MINIGAME`；编译校验临时放宽（同 4399） |
| P0 | 插件回调靠 `TapSDK.jslib` → `SendMessage("TapExtManagerHandler")`，依赖 DLL 自建 GameObject | T3.3 真机专门验；若不通再补 jslib（兜底方案：在 `PlatformTapTap` 初始化时检测并 `new GameObject("TapExtManagerHandler")`） |
| P1 | 插件与 wx SDK/minihost 冲突；切换脚本会删 `packages-lock.json`（本次已踩到 spine 漂移） | 只能用 `taptap` 集合构建；`manifest.taptap.json` 已锁 `#2.0.22`；新加 git 依赖一律锁 commit sha |
| P1 | `TapTapUtil.Init()` 首次会往 `Assets/TapTapMiniGame/` 写 `MiniGameConfig.asset` + 背景图，并 `AssetDatabase.Refresh()` | T2.4 定入库/忽略；避免在批处理里反复触发 |
| P1 | 2022.3.62f3c1 上 `TapTapMiniGameSettings/TapProjectConf` 不参与编译（`#if TUANJIE_1_5_OR_NEWER`） | 走旧 `MiniGameConfig.asset`；不要照 Unity 6 文档写 BuildProfile 代码 |
| P1 | 无头调 `TapTapConvertCore.DoExport` 可能在末尾 `GUIUtility.ExitGUI()` 抛异常 | T2.2 里 try/catch 识别 `ExitGUIException` 视为成功，再以产物是否存在为准 |
| P1 | `Tap.Login` 的 `code` 5 分钟、一次性；而 `SDKManager.HandleEvent` 会把回调 JSON 整体打日志 | D1 定字段口径；日志脱敏（不要把 code 直接塞进会打日志的字段而不处理） |
| P1 | 包体：首包 < 60MB、`wasm.br` > 6MB 建议分包 / > 10MB 必须分包（需 IL2CPP + 双端各 2 台采集） | ✅ **opt1 已解除强制项**：关 `profilingFuncs` 后 `wasm.br` 10.36→8.05MB（Errors:0）；>6MB 建议线仍在，平台分包为可选优化（启动/iOS 内存），采集流程与覆盖清单见 §2.2/§2.3 |
| P1 | **XLuaGen 必须按 WebGL 目标重生成**（实跑新发现）：`Assets/Main/Scripts/XLuaGen/` 不入库，本机旧文件（2026-12-23 16:26 生成）包了 Editor-only API，玩家编译 CS1061 一片 | 每次干净构建/换机先跑 `-executeMethod CSObjectWrapEditor.Generator.GenAll`（激活目标必须 WebGL）；本次已重生成，备份在 `.workbuddy/backups/xlua_gen_20261225_before_webgl_regen` |
| P1 | 插件导出会改写 `ProjectSettings.asset`（`webGLDataCaching/webGLDebugSymbols/webGLEmscriptenArgs/webGLTemplate/webGLCompressionFormat` + 宏回写 `MOREMOUNTAINS_NICEVIBRATIONS`）并在 `Assets/` 自建 `TJ-WASM-SDK-V2/`、刷新 TMP 字体/Sirenix meta | 构建后 `git checkout` 还原副作用（本次已还原）；`TJ-WASM-SDK-V2/` 已进 `.gitignore`；提交前查 `git status` |
| P1 | `game.json` 的 `productName=MyUnity` / `companyName=DefaultCompany` / `productVersion=0.1` 来自 PlayerSettings | 正式包前改 `PlayerSettings.productName/companyName/bundleVersion`，否则商店/运行时显示 MyUnity |
| P1 | ~~`game_wasm_split.zip` 21.31MB > 发布手册 mini_app 上传上限 20MB~~ | ✅ opt1 后 split 19.02MB、game.zip 16.14MB，双双在上限内；上传前仍用 CLI 预检确认 |
| P2 | TapTap 附带 `WeChatWASM.WX` 兼容层，容易被误用 | 规则里明确业务/平台层只用 `TapTapMiniGame.Tap.*` |

---

## 7. 决策点（需要拍板）

| 编号 | 问题 | 选项 | 结论 |
|---|---|---|---|
| D1 | `Tap.Login` 只回 `code`，没有 openid；而 `OnLoginCallBack` 要 `result["uid"]`（`Platform.UID = (string)result["uid"]`，缺 key 有风险） | a) `uid = code`，其他非敏感字段照 4399 格式（`platform:"taptap"`、`loginType:"code"`），code 同时留一份私有字段；b) 改 `OnLoginCallBack` 容错 + 回调只带非敏感字段、code 走私有字段/`GetDataFromNative`；c) 本期不接 `onSignInCallback`，`SignIn` 只把 code 放进 `GetDataFromNative("TAPTAP_LAST_CODE")` | **✅ 已定：a（2026-12-25）**。已落 `PlatformTapTap.cs`（`UID = code`、`_lastCode` 私有字段、回调 `uid/platform/loginType/isBind`）＋ `SDKManager.HandleEvent` 日志脱敏（`code/token/sign/session_key/sessionKey/payCode` 一律打码；TapTap 的 `onSignInCallback` 连 `uid` 一起打码，因为 uid 即 code）。长期接服务端时再评估 b |
| D2 | `IPlatformNative` 没有 `CheckSession/GetFileSystemManager` 这类 tap 专属能力，怎么暴露 | a) 新增可选接口 `ITapTapNative`（`PlatformTapTap` 额外实现，调用方 `as` 取）；b) 走 `GetDataFromNative("TAPTAP_xxx")` 命令串（同工程 `PM_getVersionCode` 风格）；c) 扩 `IPlatformNative` | **✅ 已定：b（2026-12-25 下午落地）**。`TAPTAP_*` 命令串契约见 §2.1：异步 `TAPTAP_CheckSession/GetPrivacySetting/RequirePrivacyAuthorize` → `onTapTap*` 事件 + 缓存；同步 `TAPTAP_SDK_AVAILABLE/SESSION_VALID/PRIVACY_NEED_AUTH/SYSINFO[:key]/DEVICEINFO/ACCOUNTINFO/LAUNCHOPTIONS`；`GetPermissionByType` 接隐私缓存。不新增 EventId（Fire 无订阅者会抛异常）；插件无 `GetFileSystemManager` C# 封装，文件系统本期不暴露 |
| D3 | `Assets/TapTapMiniGame/Editor/MiniGameConfig.asset` 是否入库 | a) 入库（配置版本化，AppID 不算 secret）；b) 只入库不用、靠人工填；c) 整体 gitignore | **✅ 已定：a（2026-12-25）**。`.gitignore` 只忽略插件首次 `TapTapUtil.Init()` 自动拷贝的 `Assets/TapTapMiniGame/Runtime/minigame-default/images/`（含 `images.meta`）；`Editor/MiniGameConfig.asset` 入库；`Packages/minigame/README.md` 已加说明。asset 本体待插件首次 `Init()` 生成后随 T2 一起入库 |
| D4 | TapTap 的 `PlatformTapTap` 是否也照 4399 直接落 `IPlatformNative`（跳过 `PlatformServices/AuthService`） | a) 直接 `IPlatformNative`（与 4399 一致）；b) 先搭统一层再实现 | **✅ 已定：a（2026-12-25 下午）**。维持 `PlatformTapTap : IPlatformNative` 直接实现（与 4399 一致），不搭 `PlatformServices/AuthService` 统一层——现在搭只服务 1 家；统一层四端一起做（T5）时再复核收编，类注释已写明 D4-a 口径。**2026-12-25 傍晚 D5 细化（经 D11 收窄）**：「能力层」先行统一（`MiniGameServices`，见 [minigame_services_design.md](./minigame_services_design.md)），**本期只接广告**，云存档/排行榜/成就暂不接（预留设计 §10）；登录/身份层仍维持 D4-a |

---

## 8. 进度回写规则

- 每完成一个 T 编号，在 `Docs/minigame_progress.md` 的 §2.2「TapTap 平台实现」行与 §1.6 验证记录里回写（带日期与提交号）。
- 本文档头部「状态」改为实际状态，并在 §0.2 表里把对应行改成 ✅。
- 代码相关：`Assets/Main/Scripts/Framework/SDKManager/*`、`Assets/Editor/PlatformBuild/*`、`ProjectSettings/ProjectSettings.asset`（注意 Unity 回写噪声）都在主仓；切集合/宏改动不要和代码改动混在一个提交里。
