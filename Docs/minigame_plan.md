# 多平台小游戏开发计划（微信 / 抖音 / TapTap / 4399）

> 状态：技术计划，待决策项见第 13 节；进度见 [minigame_progress.md](./minigame_progress.md)（当前口径：只做架构，不做 4399 实际对接）
> 日期：2026-12-24（原 2026-12-15；本次新增 4399 小游戏）
> 适用工程：`unity-framework`，Unity 2022.3.62f3c1（中国版）
> 目标：**一套代码、四套构建 Profile、四个平台产物**；平台登录、资源加载、网络、构建发布全部打通。
> 依据：TapTap 小游戏官方文档、4399 小游戏 SDK 文档（https://docs.open.17m3.com/v2/ ，见附录 B.3/C）；微信/抖音以接入时的官方文档为准。

---

## 0. 结论先行

1. **四个平台都是 WebGL/WASM 小游戏运行时**，不是“三个小游戏 + 一个安卓 APK”。
2. **不能合并成一个包。** 四端共享 `UNITY_WEBGL`，但导出插件、运行时 API、包结构、域名策略、登录接口都不同，必须分别构建。
3. **TapTap 官方插件不能与 wx SDK、minihost SDK 共存。** 这是硬约束，意味着四平台构建必须做**插件集合隔离**：同一份源码，按目标切换 Package 集合，分别构建，不能在一个 Editor 会话里同时装四套插件。4399 不提供 Unity 编辑器插件（走 JS-SDK），它的 Package 集合就是 `base`，不新增 Unity 包依赖。
4. **登录不是客户端按钮，而是三段：平台授权 → 服务端换身份 → 游戏会话。** 客户端只拿短时效 code，`session_key`/`sessionKey`/AppSecret 永远只在服务端。
5. **当前工程的 WebGL 链路是半成品，不能直接加平台。** `PlatformWebGL` 把“WebGL”等同于“微信”，JS→C# 回调链路是断的，SFS-over-WebSocket 帧解析也没有真正实现。先修地基，再谈四端。
6. **TapTap 的核心数字：** 首包压缩后 `< 60MB`（优秀 `< 10MB`）；`*.wasm.br` 建议 `< 10MB`，`> 6MB` 建议 Wasm 分包，`> 10MB` 必须分包；不支持多线程、原生插件、`System.Net`、LuaJIT、FMOD/Wwise；性能约为原生的 1/3；iOS 内存是主要瓶颈。
7. **抖音的新包体格式是硬变更：** 旧 zip 格式后续不再维护；新格式要求 **TTSDK 6.6.3+**、开发者工具 **4.4.3+**、基础库 **3.77.0.0+**、调试客户端 **35.0.0+**；产物是目录，`game.json`/`project.config.json` 与产物同目录；低版本抖音（<35.0.0）不兼容。四端构建必须优先确认这一条。
8. **4399 的接入形态与前三家根本不同：** 前三家是“Unity 插件/转换工具主导”，4399 小游戏是**第三方聚合 JS-SDK 主导**——在导出的 `game.js` 入口里 `import DHMiniSDK` 并 `new DHMiniSDK(options)` 初始化，之后所有能力都是 `sdkInstance.*`。**不装任何 Unity 包**，C# 不直接调 4399。
9. **4399 运行时 API 是 `gamebox.*`，不是 `wx.*`。** 支付底层是 `gamebox.requestMgPayment()`、登录底层是 `gamebox.login`、系统信息是 `gamebox.getSystemInfoSync()`。现有 `PlatformWebGL` 的“WebGL = 微信”假设在 4399 包上必然失败，必须独立 adapter（`MiniGame4399Runtime`）。
10. **4399 登录是“三段式 + 本地/服务端验签”：** `sdkInstance.login` 返回 `{code, data:{accountId, loginType, token, sign, expireTimestamp, userExtraInfo:{openId, code}}}`；玩家身份以 4399 `openId`（即 uid）为准，**`token/sign` 由游戏服务端按 4399《登录验证》验签**，`userExtraInfo.code` 留给支付。客户端不持有 `Security Key`。
11. **4399 SDK 版本基线：** 2.0.0（2026-07-13 首发）、**2.0.1（2026-11-25，当前最新）**；文档要求“接入 SDK 2.0.0 及以上”。SDK 文件是单文件 JS（`dh-mini-sdk-for-4399-x.x.x`），随构建产物一起进 `game.js` 所在目录，需纳入版本管理/校验和。
12. **4399 的转换/包体规则尚未拿到硬数字。** `docs.open.17m3.com` 只管 SDK 接入，转换与发布指向 4399 开发者文档（`mga.5054399.net/docs/developer/`，抓取被限流）；README 级事实只有“4399 游戏盒小游戏工具 1.0.478 起支持 Unity 转盒子小游戏”。**包体上限、产物结构、转换工具链属于 Step 0 必须现场确认项**（见第 13 节）。

---

## 1. 平台定义与总表

### 1.1 四个必须分开的概念

| 概念 | 取值 | 用途 |
|---|---|---|
| `RuntimeKind` | Editor / Android / iOS / WeChatMiniGame / DouyinMiniGame / TapTapMiniGame / MiniGame4399 | 运行时形态 |
| `AuthProviderKind` | Guest / WeChat / Douyin / TapTap / 4399 / Google / Apple / Facebook | 登录授权方式 |
| `DistributionChannel` | Official / WeChat / Douyin / TapTap / 4399 / GooglePlay / AppStore | 分发渠道 |
| `ClientForm` | MiniGame / APK / IPA | 客户端形态 |

TapTap 未来如果同时上小游戏和 APK：`DistributionChannel=TapTap` 不变，`RuntimeKind` 和 `ClientForm` 不同；账号体系共用 `platform=taptap`，不能拆成两套。

### 1.2 构建矩阵

| 目标 | BuildTarget | 平台 define | 导出链路 | 产物 |
|---|---|---|---|---|
| 微信小游戏 | WebGL | `UNITY_WEBGL;MINIGAME;WECHAT_MINIGAME` | `com.qq.weixin.minigame` 官方转换 | 微信小游戏工程 |
| 抖音小游戏 | WebGL | `UNITY_WEBGL;MINIGAME;DOUYIN_MINIGAME` | 抖音官方 Unity 插件 / 团结引擎构建目标 | 新包体格式目录（旧 zip 不再维护） |
| TapTap 小游戏 | WebGL | `UNITY_WEBGL;MINIGAME;TAPTAP_MINIGAME` | TapTap Unity 插件 `TapTap 小游戏 > 构建` | `game.zip` / `game_wasm_split.zip` |
| 4399 小游戏 | WebGL | `UNITY_WEBGL;MINIGAME;MINIGAME_4399` | 4399 转换工具（开发者文档，Step 0 确认）+ 构建期注入 `game.js` / `DHMiniSDK` | 4399 小游戏项目（`game.js` 入口 + `dh-mini-sdk-for-4399`） |

`UNITY_WEBGL` 只代表 WebGL 运行时家族，**不能用来判断平台**。

### 1.3 能力总矩阵

| 能力 | 微信小游戏 | 抖音小游戏 | TapTap 小游戏 | 4399 小游戏 |
|---|---|---|---|---|
| 登录 | `wx.login` | `tt.login` | `TapTapMiniGame.Tap.Login` | `sdkInstance.login()`（DHMiniSDK；底层 `gamebox.login`） |
| 服务端换身份 | 微信 `jscode2session` | 抖音 `jscode2session` | TapTap `code2Session` | 4399《登录验证》：提交 `accountId/loginType/token/sign` 验签，得到 4399 身份 |
| 会话检查 | `wx.checkSession` | `tt.checkSession` | `Tap.CheckSession` / 服务端 `checkSessionKey` | 无 checkSession；按 `token/expireTimestamp` 判断过期，过期重新 `login` |
| 网络 | `wx.connectSocket` | `tt.connectSocket` | `tap.connectSocket` / `tap.createTCPSocket` | `gamebox.connectSocket`（Step 0 核对二进制/帧能力） |
| HTTP | `wx.request` / `downloadFile` | `tt.request` / `downloadFile` | `tap.request` / `downloadFile` / `uploadFile` | `gamebox.request` / `gamebox.downloadFile` |
| 文件 | `wx.getFileSystemManager` | `tt.getFileSystemManager` | `Tap.GetFileSystemManager()` / `tap.getFileSystemManager` | `gamebox.getFileSystemManager`（Step 0 核对） |
| 存储 | `wx.setStorageSync` | `tt.setStorageSync` | `tap.setStorageSync`（单 key 1MB，总 10MB） | `gamebox.setStorageSync`（Step 0 核对） |
| 生命周期 | `wx.onShow/onHide` | `tt.onShow/onHide` | `tap.onShow/onHide` | `gamebox.onShow/onHide`（SDK 内已接 `launchOptions`） |
| 隐私 | `wx.requirePrivacyAuthorize` | `tt.requirePrivacyAuthorize` | `tap.requirePrivacyAuthorize` | 4399 文档“暂无说明”；先按自有隐私弹窗 + 不采集兜底，Step 0 向对接人确认 |
| 支付 | `wx.requestMidasPayment` | `tt.requestGamePayment` | `Tap.RequestPaymentGameItem` | `sdkInstance.pay()` → `gamebox.requestMgPayment()`（虚拟支付） |
| 广告 | 激励视频/Banner/插屏 | 激励视频/Banner/插屏 | `Tap.CreateBannerAd` / `Tap.CreateRewardedVideoAd` | `sdkInstance.createRewardedVideoAd()`（激励视频，全局单例，仅 `onComplete` 发奖） |
| 分享 | `wx.shareAppMessage` | `tt.shareAppMessage` | `Tap.ShowShareboard` / `tap.onShareMessage` | `sdkInstance.share()`（无参数，无自定义分享内容） |
| 分析 | `wx.reportAnalytics` / 自有 | `tt.reportAnalytics` / 自有 | TapDB / 自有 | `sdkInstance.trackEvent()` + `uploadRoleInfo()`（LOGIN_GAME/CREATE_ROLE/LEVEL_UP/PAY_SUCCESS）+ 60s 心跳 |
| 包体 | 首包 + 分包 + 压缩纹理 | 首包 + 分包 + 压缩纹理 | ZIP + Wasm 分包 | **待 Step 0 确认**（开发者工具能显示主包/分包大小） |
| 域名 | request/socket/download 白名单 | 同左 | HTTPS 白名单，wss；不能 IP/localhost；不带端口 | 4399 开放平台后台「域名白名单（request 合法域名）」，需加登录/支付/数据上报/日志上报 4 类域名 |
| CI | 微信开发者工具 CLI | 抖音开发者工具 CLI | `taptap-cli package upload` | 4399 开发者工具（Win/macOS）+ 上传提审；CLI 能力 **待确认** |
| 审核 | 微信小游戏审核 | 抖音小游戏审核 | TapTap 小游戏审核 | 4399 开放平台审核（提审前在对接群周知运营） |

### 1.4 TapTap 官方硬约束（P0）

来自 TapTap Unity WebGL 适配、引擎建议、Wasm 分包、网络与 API 文档：

- **插件版本**：推荐 Unity 2022.3+ 或团结引擎 1.2.0+；插件通过 `https://github.com/taptap/minigame-sdk-unity.git` 安装；`2.0.6`、`2.0.5` 已不支持；`2.0.7+` 支持 Git URL。
- **插件冲突**：TapTap 小游戏插件**无法与 wx SDK、minihost SDK 插件兼容**，必须在 Package Manager 中卸载 `wx sdk` 和 `minihost sdk`。
- **多线程**：实质上不支持 `System.Threading` 命名空间中的任何内容。
- **原生插件**：仅支持托管 DLL 和 C# 源码插件；C++ 等非托管 DLL/SO、依赖 Android/iOS 原生插件的模块不能转换。
- **Lua**：支持标准 Lua 与常见 binding（xLua、toLua），**不支持 LuaJIT**。
- **音频**：支持 Unity Audio 基础能力；暂不支持 FMOD、Wwise。
- **网络**：不支持 `System.Net`；HTTP 用 `UnityWebRequest`；WebSocket 走 `tap.connectSocket`；TCP/UDP 走 TAP SDK。
- **文件系统**：不能直接用 `System.IO.File` 访问宿主机磁盘，使用 `Tap.GetFileSystemManager()` / `tap.getFileSystemManager()`。
- **资源**：支持 Addressable、AssetBundle 网络异步加载；Unity 适配插件托管资源按需缓存与更新。
- **性能**：约为原生版本的 1/3；iOS 内存限制明显，代码分包是必要优化。
- **包体**：首包压缩后 `< 60MB`，优秀 `< 10MB`；`converted/game/wasmcode/...wasm.br` 建议 `< 10MB`，`> 6MB` 建议 Wasm 分包，`> 10MB` 必须启用。
- **调试**：不支持在 Visual Studio 等 IDE 中直接断点调试 WebGL；使用 TapTap 调试工具、Dev Test Tools、日志。
- **上传包结构**：Unity/Cocos/Laya/Egret 包必须含 `game.js`、`game.json`；H5 包必须含 `index.html`；两条上传通道不能混用。

### 1.5 微信/抖音官方硬约束（P0）

**微信小游戏：**

- 兼容范围：理论上 Unity 2018~2022 与团结引擎，基于 WebAssembly；当前工程 2022.3.62f3c1 在范围内，但仍需真机验证。
- 仅 WebGL 1.0（约 OpenGL ES 2.0）稳定，WebGL 2.0 处于 Beta。
- 不支持多线程、LuaJIT、Wwise、`System.IO.File`、原生 Socket；HTTP 用 `UnityWebRequest`，TCP/UDP 用 WX SDK 或 WebSocket。
- 原生插件只支持与平台无关的 C 原生插件；平台相关插件不支持。
- 首包资源放小游戏包内时总上限 **20MB**；放 CDN 时需部署 `webgl/Assets`、`webgl/StreamingAssets` 和首包资源。
- 文件存储上限 **200MB**（最高可开通 1GB）。
- WX SDK 初始化：`WX.InitSDK`，回调完成后再跑主逻辑；C# 接口大体按 `wx.*` → `WX.*` 首字母大写映射。
- 上线必须在 MP 后台配置 request/download/socket 安全域名；HTTPS/WSS 证书有效；iOS 高性能模式需申请。

**抖音小游戏：**

- 方案选择：**Native 方案**仅 Android、APK 格式；**WebGL/WASM 方案**支持 Android/iOS。本工程应选 WebGL/WASM。
- 首包限制：两种方案均 `< 100MB`；优秀参考 Native 约 20MB、WebGL 约 10MB。
- Native 限制：C++ 插件必须源码；禁止 Java/JNI；删除 `Assets/Plugins/Android` 下 java/jar/aar。
- WebGL 限制：iOS wasm 未优化可能负向，建议先 Android；不支持多线程/原生插件/`System.Net` 等 WebGL 通病。
- **新包体格式（硬变更）**：旧 zip 不再维护；TTSDK **6.6.3+**；开发者工具 **4.4.3+**；IDE 调试基础库 **3.77.0.0+**；调试客户端 **35.0.0+**。
- 新格式产物是**目录**，`game.json`、`project.config.json` 与产物同目录；旧格式是 zip。
- 新格式支持鸿蒙、可控 `gameManager.startGame()` 启动时机、动态预下载列表、完整 `tt` API、自定义构建模板、File 接口读包内文件、`tt-minigame-ide-cli >= 2.1.1` 命令行构建。
- 新格式低版本抖音（<35.0.0）不兼容，会显示兜底升级页；部分宿主暂不支持。
- 创建游戏时必须选择“Unity 引擎”，创建后不能与普通小游戏引擎互转。

### 1.6 4399 小游戏官方硬约束（P0）

来源：`https://docs.open.17m3.com/v2/client/4399minigame/*`（适用于 SDK 2.0.0+，当前最新 2.0.1）。

- **SDK 形态**：单文件 JS（`dh-mini-sdk-for-4399-x.x.x`），`import DHMiniSDK from "..."`；**没有 Unity 包、没有 C# 封装**。Unity 侧只能走 jslib 调 JS，或由构建期注入的 `game.js` 直接调用。
- **必须最早初始化**：在 `game.js` 中、其它初始化与资源加载之前执行 `new DHMiniSDK(options)`；否则丢失早期埋点（运营要求，非 SDK 限制）。
- **初始化参数全部必填**：`requests.{login,pay,log,errorLog}` 四个服务接口地址、`gameAppId`（4399 侧 AppID）、`appId`（SDK 开放平台侧 AppID）、`appVersion`、`packageName`、`channel`（默认 3556）、`mainChannel`（101446）、`secondChannel`（101447）、`heartbeatEnable`（可选，默认 true，60s 一次心跳）。
- **域名白名单**：4399 开放平台后台 → 管理中心 > 4399 小程序 > 游戏列表 > 管理 > 基本信息 → 「域名白名单（request 合法域名）」，必须加入 SDK 的 4 个 requests 域名，否则 SDK 自身服务端请求被拦。域名按发行主体区分，**不可跨主体复用**，需向运营索取。
- **登录**：`sdkInstance.login({success,fail,complete})`；成功时 `code == 0`，返回 `data.{accountId, accountName, accountView, region, loginType, loginTimestamp, expireTimestamp, token, sign, userExtraInfo.{openId, code}}`。`openId` 是 4399 侧唯一标识（uid），`code` 供支付使用，`token + sign` 交服务端验签；失败 `code != 0`。
- **支付**：`sdkInstance.pay({...})`，仅登录后可用；`itemPrice` 单位**分**、`rate` 游戏币汇率、`memo` 透传业务订单号、`remark` 备用透传；`success` **仅表示接口调用成功**，发货必须等服务端支付回调；底层 `gamebox.requestMgPayment()`。需在 4399 后台「充值信息」开通虚拟支付，并向运营提供支付回调接口。低版本基础库调用会弹升级提示、不报错。
- **广告**：仅激励视频 `sdkInstance.createRewardedVideoAd({adPlatform:"4399", adPosition, onLoad, onClose, onComplete, onError})`，返回实例 `load/show/destroy`；**全局单例**不要重复创建；低版本返回 `undefined` 必须判空；`onComplete` 才代表用户看完可发奖。
- **分享**：`sdkInstance.share({success,fail,complete})`，无参数、不支持自定义内容。
- **角色上报（必接）**：`sdkInstance.uploadRoleInfo(params, cb)`，`type` ∈ `LOGIN_GAME / CREATE_ROLE / LEVEL_UP / PAY_SUCCESS`；必填 `areaId/areaName/roleId/roleName/roleLevel`；`PAY_SUCCESS` 另需 `itemId/itemName/orderId/orderPrice(分)`。涉及 SDK 心跳与第三方数据上报，必须真实有效。
- **统计**：`sdkInstance.trackEvent`（行为日志/事件）；`heartbeatEnable` 默认开。
- **实例属性**：`version / libVersion / system / deviceId（随机串 + 缓存，禁用真实设备号语义）/ deviceOS（minigame_android / minigame_ios）/ launchOptions / gameAppId / appId / appVersion / packageName / channel / mainChannel / secondChannel / userInfo`。
- **实例方法**：`login / getAccountId / getOpenId / getToken / getCode / isRegister / getUserInfo（选接）/ pay / createRewardedVideoAd / share / uploadRoleInfo / trackEvent`（**没有 logout**）。
- **错误码**：`fail/complete` 返回 `code/message`；2.0.1 起能力不支持时返回 `unsupported`，由游戏侧自行兜底提示。
- **升级纪律**：SDK 任意版本间可能有初始化参数/回调/上报变更，**禁止只覆盖文件升级**，需逐版本读 changelog 并回归登录/支付/广告/上报。
- **端区分（最容易踩）**：`docs.open.17m3.com` 的「4399 小游戏 SDK」、`open.4399.cn/docs` 的「4399 游戏盒小游戏（boxmini，`gamebox.*` 运行时 API）」、`mga.5054399.net/docs/developer/`（SDK 文档指定的转换/发布指南）是三处不同文档。Step 0 必须向 4399 对接人确认三者关系、转换工具与产物规范。

---

## 2. 现有工程现状

### 2.1 已有基础

- `GameEntry.Sdk` 持有 `SDKManager`。
- `IPlatformNative` 平台契约 + `PlatformAndroid / PlatformIOS / PlatformWebGL / PlatformEditor / PlatformStandalone`。
- `Packages/manifest.json` 已装 `com.qq.weixin.minigame`。
- XAssetPro、XLua、MessageFactory、NetworkManager 已有 `UNITY_WEBGL` 分支。
- `Assets/Plugins/WebGL/WeChatJsLib.jslib` 有微信登录/支付/WebSocket 的雏形。

### 2.2 必须修正的问题

| 问题 | 位置 | 影响 |
|---|---|---|
| `UNITY_WEBGL` 被当成微信 | `SDKManager.cs:28`、`PlatformWebGL.cs:18` | 抖音/TapTap/4399 会走微信逻辑 |
| jslib 直接调用 `wx.*` | `Assets/Plugins/WebGL/WeChatJsLib.jslib` | 4399/抖音/TapTap 运行时没有 `wx` 对象，调用即崩 |
| 导出产物无 4399 SDK 注入点 | 无对应文件 | 4399 要求 `game.js` 最先 `new DHMiniSDK`，当前导出链路无处注入 |
| `IPlatformNative` 是 God Interface | `IPlatformNative.cs:11` | 加平台要改所有实现 |
| 自定义微信转换器是假的 | `Assets/Editor/WeChatMiniGameBuilder.cs:17` | 只复制 WebGL 产物，不做官方转换 |
| 手写微信模板不完整 | `Assets/WebGLTemplates/WeChatMiniGame/` | `unity-namespace.js` 不存在，入口不可用 |
| `webGLTemplate` 仍是 Default | `ProjectSettings.asset:633` | 官方模板未启用 |
| JS→C# 回调链路断裂 | `PlatformWebGL.cs:51`、`WeChatJsLib.jslib` | `SendMessage` 到普通 C# 类，收不到回调 |
| `WebSocketNetProxy` 不是 MonoBehaviour | `WebSocketNetProxy.cs:86` | `SendMessage` 无法回调 |
| SFS-over-WS 帧解析缺失 | `WebSocketNetProxy.cs:217` | 原始 payload 直接分发，协议不成立 |
| `ws://` 硬编码 | `WebSocketNetProxy.cs` | 正式环境必须 `wss://` |
| 线程/文件 IO 未裁剪 | `PostEventLog.cs:650`、`QueuedThread.cs:38`、`ResourceManager` 等 | WebGL 运行时失败或不可用 |
| 登录流程被注释 | `Loading/LoadingState/LoginState.lua`、`AppStartupLoading.lua:338` | 没有平台登录链路 |
| 原生登录字段硬套小游戏 | `LoginMessage.cs` | WebGL 落到 `platform=2/pf=Store`，无平台身份 |

### 2.3 结论

当前 WebGL 链路只能算“演示壳”，不是可发布链路。四端接入前必须先完成：

1. 平台身份与构建隔离；
2. MiniGameBridge 回调链路；
3. 登录/账号服务端契约；
4. 资源与网络适配；
5. WebGL 线程/文件/插件裁剪。

---

## 3. 目标架构

### 3.1 分层

```
业务层（Lua / C# 玩法）
        │ 只依赖 GameEntry.Sdk 的稳定门面
        ▼
PlatformServices（组合根，按构建目标装配）
  ├─ AuthService       ── Guest / WeChat / Douyin / TapTap / 4399 / Google / Apple
  ├─ MiniGameBridge    ── wx / tt / tap / gamebox 统一消息协议
  ├─ NetworkTransport  ── TCP(SFS) / WS(SFS) / TAP TCP
  ├─ ResourceProvider  ── Local / HTTP+平台文件系统
  ├─ Lifecycle         ── OnShow / OnHide / 内存警告 / 断线重连
  └─ Pay / Share / Ad  ── 首期只留接口，按需实现
        │
        ▼
平台实现层（唯一允许出现 #if 的地方）
  ├─ WeChatMiniGame
  ├─ DouyinMiniGame
  ├─ TapTapMiniGame
  ├─ MiniGame4399      ── 4399 专用：入口在 game.js 的 DHMiniSDK 单例，C# 侧经 jslib 取句柄
  └─ NativeAndroid / iOS / Editor
```

4399 的特别之处：它的 SDK 初始化不在 Unity 运行时里，而在**产物入口 `game.js`** 中先于 Unity 执行。因此 4399 的平台层多一段“构建期注入 + 运行时桥接”的组合：

```
导出产物 game.js
  ├─ [构建期注入] import DHMiniSDK + new DHMiniSDK({requests, gameAppId, appId, ...})
  ├─ [构建期注入] window.__DH_SDK__ = sdkInstance（供 jslib 取用）
  └─ [转换器生成] 原有 Unity loader（WASM 加载、canvas 初始化）
         │
         ▼  Unity 启动后
MiniGame4399Runtime ── jslib ── window.__DH_SDK__.login()/pay()/share()/uploadRoleInfo()/trackEvent()
         │
         ▼
  MiniGameBridge（seq/envelope）──► AuthService / 业务层
```

### 3.2 平台身份与构建隔离

- 平台身份用编译期 define 决定，不靠运行时嗅探。
- `#if` 只允许出现在平台实现层；业务代码禁止出现 `UNITY_WEBGL`、`WECHAT`、`DOUYIN`、`TAPTAP`。
- **构建隔离**：TapTap 插件与 wx SDK/minihost SDK 冲突，四端必须使用不同的 Package 集合。
  - 建议仓库维护 `Packages/manifest.base.json`、`manifest.wechat.json`、`manifest.douyin.json`、`manifest.taptap.json`、`manifest.4399.json`（4399 = 纯 base，不含任何小游戏 Unity 包）。
  - 构建脚本按目标生成本次构建的 `Packages/manifest.json`，清理 `Library`/`packages-lock.json`，再打开 Editor 或跑批处理。
  - CI 使用独立 workspace/job，每个目标只安装自己的插件。
  - 构建脚本启动时校验“当前 package 集合是否匹配目标”，不匹配直接失败。
- 构建 Profile 字段至少包含：平台标识、define、BuildTarget、AppID/ClientID、导出插件、产物目录、CDN、AB 变体、纹理压缩、内存、方向、画质、Wasm 分包开关、域名白名单、隐私配置；4399 额外需要 `dhMiniSdkVersion`、`gameAppId`、`appId`、`packageName`、`channel/mainChannel/secondChannel`、`requests.{login,pay,log,errorLog}`。

### 3.3 SDK 抽象

首期只拆需要的接口：

- `IPlatformRuntime`：初始化、AppID、运行时信息。
- `IAuthProvider`：登录、登出、静默登录、是否需用户手势。
- `IPlatformLifecycle`：OnShow/OnHide/内存警告/网络变化/退出。
- `INetworkTransport`：TCP / WebSocket / TAP TCP。
- `IResourceProvider`：本地/HTTP/缓存/版本。
- `IDeviceInfoProvider`：设备、网络、屏幕、安全区。
- 支付/广告/分享/分析：首期只留接口占位。

`SDKManager` 保留为门面，内部按构建目标装配具体实现。

### 3.4 MiniGameBridge（JS ↔ C#）

- 一个 `MiniGameBridge` MonoBehaviour，`DontDestroyOnLoad`，作为 JS→C# 唯一入口。
- 统一 envelope：`seq / type / payload / error`。
- pending callback 表按 `seq` 回调；支持超时、取消、错误码、日志。
- 平台 adapter：`wx`、`tt`、`tap`、`gamebox`（4399）。4399 的 adapter 还要额外暴露一个 `dhSdk` 对象句柄（由 `game.js` 注入到 `window.__DH_SDK__`），即 `adapter = { dhSdk: window.__DH_SDK__ }`，桥内统一 `call(seq, method, payload)`。
- 二进制优先 ArrayBuffer + 内存拷贝；退而求其次 base64，但避免逐帧。
- 禁止 `SendMessage` 到普通 C# 类；禁止每个 API 自造回调方法名。
- C# 侧 `DllImport("__Internal")` 必须用 `#if UNITY_WEBGL && !UNITY_EDITOR` 包裹。
- 未提供 C# 封装的 `tap.*`，统一通过 `.jslib` 透传，不在业务层直接写 JS。

### 3.5 登录与账号

客户端状态机：

```
Boot
 → 隐私授权
 → 平台 SDK 初始化
 → 平台登录（静默/显式）
 → 获取 authCode
 → 游戏服登录
 → 实名/防沉迷检查
 → 选服
 → 进入游戏
```

各平台“平台 SDK 初始化”的差异：

| 平台 | 初始化动作 | 失败处理 |
|---|---|---|
| 微信 | `WX.InitSDK(cb)`，回调后再登录 | 回退游客 + 记录 `WX_INIT_FAILED` |
| 抖音 | TTSDK 初始化 | 回退游客 + 错误 UI |
| TapTap | 探测 `Tap` 可用性 | 回退游客 + 错误 UI |
| 4399 | **不初始化**（`game.js` 已 `new DHMiniSDK`）→ 只探测 `window.__DH_SDK__` 是否存在、读 `version/libVersion` | 句柄缺失视为构建注入失败：直接报错，不允许静默回退（否则埋点/心跳全丢） |

服务端接口：

- `/auth/platform/login`
- `/auth/session/refresh`
- `/auth/guest/upgrade`
- `/auth/bind`
- `/auth/unbind`
- `/auth/logout`
- `/auth/account/delete`
- `/auth/realname/status`

账号表：

- `account`：游戏账号。
- `platform_identity`：`platform / app_id / open_id / union_id / account_uid / client_form`。
- `session`：token、设备、过期时间、踢下线状态。
- `bind_log`：绑定/解绑/合并记录。
- `consent_log`：隐私协议版本、时间。
- `realname_status`：实名、年龄、防沉迷状态。

唯一约束：`(platform, app_id, open_id)`。`union_id` 用于跨应用/跨形态识别。

安全底线：

- AppSecret / ClientSecret 只在服务端。
- authCode 一次性、短时效、防重放。
- 客户端传来的 openid 一律不可信。
- 服务端按 platform + appId 校验 code。
- 登录接口限流、风控、日志。
- session token 短期 + 刷新机制。
- 禁止把 `session_key` / `sessionKey` 下发客户端。

### 3.6 网络

四端共同点：

- 正式环境 `wss://` / HTTPS。
- 域名白名单/证书校验。
- 超时、心跳、重连、退避。
- 前后台切换后的连接恢复。
- 主服/跨服多连接。
- 二进制帧解析。

SFS-over-WebSocket 是 P0。二选一：

1. 客户端移植 SFS 的 WebSocket 帧解析；
2. 服务端加 WS→TCP 网关，定义更简单的协议。

TapTap 另有 `tap.createTCPSocket`（仅 Android/iOS），如果 `onMessage` 支持 ArrayBuffer，可作为 SFS TCP 的直接适配路径；但需核对禁止端口（1024 以下、8000–8100、8443、8888 等）和每 5 分钟 20 个连接的限制。

微信有 `WX.CreateTCPSocket`（基础库 ≥3.1.1）和 `WX.CreateUDPSocket`，也可以承载 SFS TCP；如果 WX C# 封装的二进制/回调满足要求，优先于 WebSocket 代理。抖音走 `tt.connectSocket`，需确认二进制支持；否则用服务端 WSS↔TCP 网关。

4399 运行时是 `gamebox.*`（对应 `gamebox.connectSocket` / `gamebox.request` / `gamebox.downloadFile`），**不要调用 `wx.*`**；SDK 2.0.x 文档未提供 TCP Socket 封装，默认按 **WebSocket + 服务端 WSS↔TCP 网关** 走（Step 0 核对 `gamebox.connectSocket` 是否支持 ArrayBuffer/二进制帧）；4399 的域名白名单在 4399 开放平台后台配置，且 SDK 自身的 4 个 requests 域名也必须在白名单里。


### 3.7 资源与存储

- 首包只放引擎 wasm、核心 UI、字体、首屏资源。
- 大 AB、活动资源、音频放 CDN 或 Wasm/分包。
- 平台文件系统缓存：微信/抖音 FS；TapTap `Tap.GetFileSystemManager()`；4399 `gamebox.getFileSystemManager`（Step 0 核对 API 名与能力）。
- 资源版本与包版本分离，CDN 路径按 `platform/appVersion/resVersion` 隔离。
- 不支持加密 AB 的 offset 读取，不要照搬原生加密方案。
- 轻量设置用平台 Storage；大文件用 FS；敏感数据以服务端为准。

### 3.8 生命周期与设备

- OnShow / OnHide / 内存警告 / 网络切换 / 音频中断 / 退出。
- 安全区、胶囊/菜单按钮、横竖屏、键盘、触摸。
- 振动、剪贴板、视频、音频解锁。
- 低端机降画质/降帧。

### 3.9 分析、广告、支付、分享

首期只做登录 + 玩法。支付/广告/分享/分析按平台能力逐项接入，不要在第一版全部承诺。

- 分析：平台分析 API + 自有 HTTP 打点。4399 特例：**`uploadRoleInfo`（LOGIN_GAME/CREATE_ROLE/LEVEL_UP/PAY_SUCCESS）是必接项**，且 `heartbeatEnable` 默认开；这块不是“首期可延后”，要在接 4399 登录时一起接。
- 广告：微信/抖音激励视频/Banner；TapTap `Tap.CreateBannerAd` / `Tap.CreateRewardedVideoAd`；4399 仅激励视频 `sdkInstance.createRewardedVideoAd()`（全局单例，`onComplete` 发奖）。
- 支付：微信 `wx.requestMidasPayment`；抖音 `tt.requestGamePayment`；TapTap `Tap.RequestPaymentGameItem`；4399 `sdkInstance.pay()`（`itemPrice` 单位分，`memo` 透传订单号，发货以服务端回调为准）。
- 分享：微信/抖音 `shareAppMessage`；TapTap `Tap.ShowShareboard`；4399 `sdkInstance.share()`（无参数）。
- 4399 适配提示：4399 SDK 的 `modal.message` 也是 `sdkInstance.modal.message(msg)`，支付/广告失败兜底可用；4399 无 `logout` API，登出只能清本地会话。
- 客服/社区：按需。

### 3.10 安全

- 客户端不存 AppSecret / ClientSecret / 支付 Key / session_key。
- 登录 code 一次性；服务端校验 appId、platform、code。
- 支付签名服务端生成；发货以服务端订单查询/异步通知为准。
- 关键接口限流、幂等、防重放。
- 日志脱敏，禁止打印 token、session_key、支付签名。
- 代码裁剪与 link.xml 防止反射类型被剥离。

---

## 4. 四平台明细

### 4.1 微信小游戏

#### 4.1.0 官方接入流程与兼容性

微信官方把 Unity 接入分成五个阶段：

| 阶段 | 目标 | 关键工作 |
|---|---|---|
| 一、兼容性评估 | 判断项目能否转换 | 兼容性、引擎版本、案例、QA |
| 二、项目转换 | 得到可运行的小游戏项目 | 转换工具、资源分包、网络适配、CDN 部署、错误排查 |
| 三、平台能力接入 | 使用微信开放能力 | WX SDK、屏幕/输入法、关系链、启动数据上报 |
| 四、体验调优 | 达到可上线体验 | 首场景、预下载、运行/内存/渲染、纹理压缩、WASM 分包、启动封面 |
| 五、发布与监控 | 上线并排查现网问题 | MP 审核发布、运行数据、现网错误日志 |

兼容性结论：

- 推荐中轻度 2D/3D：休闲、动作、棋牌、卡牌/回合/策略；重度 MMO/FPS 需单独评估。
- 引擎：Unity 2018~2022、团结引擎；当前 2022.3.62f3c1 在范围内。
- 渲染：标准管线、URP 支持；仅 WebGL 1.0 稳定，WebGL 2.0 Beta。
- 资源：Addressable、AssetBundle 网络异步加载支持。
- Lua：标准 Lua + xLua/toLua 支持；**不支持 LuaJIT**。
- 音频：基础能力、FMOD 支持；**不支持 Wwise**；长音频优先 UnityAudio。
- 第三方插件：大部分 C# 插件和与平台无关的 C 原生插件；平台相关原生插件不支持。
- 多线程：**不支持**。
- 文件：**不支持 `System.IO.File`**，改用 WX SDK 存储/文件缓存。
- 网络：HTTP 用 `UnityWebRequest`；TCP/UDP 用 WX SDK 或 WebSocket；不支持原生 Socket。
- 文件存储：200MB（最高可开通 1GB）。

#### 4.1.1 构建与打包

- SDK：`com.qq.weixin.minigame`，确认版本兼容 Unity 2022.3.62f3c1。
- BuildTarget：WebGL；define：`WECHAT_MINIGAME;MINIGAME`。
- 导出：`微信小游戏 → 转换小游戏`，使用官方 `WXConvertCore`；不要用自写 `WeChatMiniGameBuilder`。
- 模板：SDK 自带 `WXTemplate2022`；不要用手写模板。
- 构建场景：建议只勾选 Loading 场景，其余场景用 AssetBundle/Addressable 按需加载。
- 转换必填：游戏 AppID（勿用测试 AppID）、游戏资源 CDN、导出路径。
- 转换可选：项目名、首包资源加载方式（CDN 或小游戏包内，包内总上限 20MB）、加载视频 URL、启动封面、方向、缓存排除扩展名、Bundle Hash 长度、预下载列表、好友关系链、调试编译选项。
- 产物目录：`minigame/`（小游戏项目）与 `webgl/`（WebGL 资源与代码）；`webgl` 内含 `Build/`、`Assets/`、`StreamingAssets/AssetBundles/`、`index.html`、`texture-config.js`、首包资源文件。
- 部署：`webgl/Assets`、`webgl/StreamingAssets`、首包资源按相对位置上传 CDN；MP 后台配置安全域名；iOS 高性能模式需申请。
- 预览：微信开发者工具稳定版（非小游戏版）导入 `minigame/`；真机用预览扫码，不要用“真机调试”。
- 脚本集成：修改 `Assets/WX-WASM-SDK/Editor/MiniGameConfig.asset`，调用 `new WXEditorWindow().DoExport()`。
- 插件授权：首次使用报“插件未授权”，去 MP 后台 → 能力地图 → 生产提效包 → 快适配，开通使用。
- 上传：微信开发者工具 / CLI；体验版、审核版分开。

#### 4.1.2 资源、CDN 与 WASM 分包

- 资源按场景主次拆分，选择 Addressable、AssetBundle 或 Instant Game。
- 首包资源：`*.webgl.data.unityweb.bin.txt`，包含 Unity builtin、导出勾选场景和 Resources；包内总上限 20MB，CDN 方式需上传。
- `Assets`：纹理压缩时自动生成，需部署服务器。
- `StreamingAssets`：AB/Addressable 目录；Addressables 默认在此，AB 自定义目录需手动移入。
- CDN：`txt` 启用 Brotli/Gzip；下载并发 10；单文件最大 100MB、默认超时 60s，建议单文件 2–5MB。
- 缓存：每个版本换 CDN 路径（如 `version1/`、`version2/`）；不带 hash 的 `setting.json`/`catalog.json`/AB 配置要设 `no-cache`；不要删除旧版本资源。
- 纹理压缩：纹理从 bundle 分离，按 GPU 支持格式下载；减小 bundle、降低内存、GPU 硬解、加快渲染。
- WASM 分包：稳定版开发者工具 ≥ `1.05.2104251`；安装 `wasmCodeSplit` 插件；上传代码包 → 预处理 → Android 收集 → iOS 收集 → 生成 profile/release。
- 分包产物：`wasmcode`（首包）、`wasmcode1`（Android 子包）、`wasmcode2`（可选 iOS 子包）、`webgl.wasm.symbols.unityweb` 符号文件。
- 分包规模参考：首包约 3–5MB，子包约 7–15MB，合计约 10–25MB；原始 wasm 约 30MB，压缩后约 6MB。
- 首包函数覆盖率：上线前建议 ≥30%，常见 35% 左右，33% 以上通常可接受；新增收集函数 >50 考虑重新分包，>100 建议重新生成并提审。
- **Profile 包严禁上线**，上线必须 release 分包；“新增收集函数个数”清零。
- iOS 高性能模式：不加载子包，按函数按需加载；分包可降低约 200–300MB 内存压力。
- 启动优化：首场景、预下载、加载封面、Loader、启动数据上报；上线后关注 `wait for func`/`fetch js`。

#### 4.1.3 网络与 SFS 适配

- 不支持原生 Socket / `System.Net`；WebGL 单线程，禁止同步等待。
- HTTP：`UnityWebRequest.Get/Post`；协程 `yield return SendWebRequest()`；检查 `isHttpError`/`isNetworkError`；禁止 `while(!www.isDone){}`。
- TCP：
  - WX SDK `WX.InitSDK` → `WX.CreateTCPSocket()` → `OnConnect/OnError/OnMessage` → `Connect` → `Write`。
  - 要求基础库 ≥3.1.1；`OnMessage(needInfo)` 第一次设置决定后续行为；读 `res.message`。
  - 另一条路是 WebSocket（如 UnityWebSocket）；服务端若原本是 TCP，需加 WSS↔TCP 代理（Nginx、websockify）或改造服务端。
  - WebSocket 有粘包问题，由游戏服务器自行处理。
- UDP：`WX.CreateUDPSocket()` → `OnMessage` → `Bind` → `Send`。
- 安全域名：MP 后台配置 `request`、`download`、`socket` 合法域名；正式环境 HTTPS/WSS，证书有效；真机默认校验，调试模式可跳过。
- 对 SFS：优先评估 `WX.CreateTCPSocket` 直接承载 SmartFox TCP；若 WX C# 封装不支持二进制/回调，则走 WebSocket + SFS 帧解析/网关。

#### 4.1.4 WX SDK 平台能力

- 初始化：`WX.InitSDK`，回调完成后再运行主逻辑。
- C# 映射：`wx.*` → `WX.*` 首字母大写（如 `wx.createBannerAd` → `WX.CreateBannerAd`）；SDK 跟随 `lib.wx.api.d.ts` 更新。
- 逃生口：类型定义滞后时用 `WX.CallJSFunction` / `WX.CallJSFunctionWithReturn`。
- Unity 特供 API：
  - 基础：`InitSDK`、`CanIUse`、`SetDevicePixelRatio`、`GetWXFont`
  - 广告：`CreateFixedBottomMiddleBannerAd`
  - 社交：`CreateMiniGameChat`
  - 开放数据：`ShowOpenData`、`HideOpenData`
  - 音频：`PreDownloadAudios`
  - 云测试：`IsCloudTest`
  - 隐私：`PrivacyAuthorizeResolve`
  - 存储：`StorageSetIntSync/GetIntSync/SetStringSync/SetFloatSync/GetFloatSync/DeleteAllSync/DeleteKeySync/HasKeySync`
  - 文件缓存：`CleanAllFileCache`、`CleanFileCache`、`RemoveFile`、`GetCachePath`
  - 性能：UnityHeap 内存、AB 数量/体积、`OpenProfileStats`、`ProfilingMemoryDump`
  - 日志/上报：`WriteLog`、`WriteWarn`、`LogManager*`、`ReportUserBehaviorBranchAnalytics`、`UncaughtException`、`ReportGameSceneError`
  - 配置：`SetDataCDN`、`SetPreloadList`
  - 启动：`GetLaunchOperaHandler`、`ReportGameStart`、`HideLoadingPage`、`PreloadConcurrent`、`OnLaunchProgress`
- 广告：`WX.CreateBannerAd` + `OnLoad/OnError`；错误类型 `WXADErrorResponse`；广告主需上线后累计 UV >1000 才可开通。
- 开放数据域：只提供 `ShowOpenData`/`HideOpenData`；好友/群托管数据、群信息、可能好友、指定好友分享等暂不支持。
- WX SDK 暂未支持：`wx.loadSubpackage`、接力、`wx.setWindowSize`、WebSocket 发送/监听/关闭、异步/同步 Storage、`wx.createBufferURL`、`wx.createImage`、`wx.encode/decode` 等。
- 分享：可用 `WX.CallJSFunction("wx","shareAppMessageToGroup",...)`；`wx.shareMessageToFriend` 暂不支持。
- 登录/支付/生命周期：WX_SDK 页面未展开，按 `WX.cs` 注释和微信 API 文档接入。

#### 4.1.5 登录与账号

- 客户端：`wx.login` 拿 code；Unity 侧 `WX.Login`（按 WX.cs 当前签名）。
- 服务端：`https://api.weixin.qq.com/sns/jscode2session?appid=...&secret=...&js_code=...&grant_type=authorization_code`，换 `openid`、`session_key`、`unionid`。
- code 短时效、一次性；`session_key` 只留服务端；`openid` 当前小游戏唯一，`unionid` 需绑定开放平台。
- 会话：`wx.checkSession`；过期重新 login。
- 用户信息：按当前微信规范使用头像昵称组件/授权；不要依赖旧接口。
- 隐私：`WX.PrivacyAuthorizeResolve` / `wx.requirePrivacyAuthorize`，先授权再采集。
- 账号：游戏账号为主键，微信身份为绑定；游客升级、绑定/解绑、跨端合并按第 6 节。
- 异常：code 过期、用户取消、封禁、维护、未成年人限制。

#### 4.1.6 发布与监控

- MP 后台提审、发布；体验版/审核版分开。
- 运行数据看微信公众平台；现网错误日志上报与排查。
- Unity Loader 提供基础启动/留存数据；游戏内关键节点自行上报。
- 启动封面：封面图/视频、加载文案、进度条、自动隐藏时机。
- 上线后持续关注首包函数、`wait for func`、`fetch js`、内存与崩溃。

#### 4.1.7 合规与审核

- 小游戏备案。
- 版号（内购/虚拟支付）。
- 类目资质。
- 实名认证/防沉迷。
- 隐私保护指引、用户协议。
- 未成年人保护、广告合规。
- 审核素材、截图、类目、关键词。

#### 4.1.8 测试与验收

- iOS 微信、Android 微信、低端机。
- 首次登录、静默登录、取消、过期、换账号。
- 弱网、切网、后台恢复、杀进程。
- 首包大小、分包加载、CDN 缓存。
- 支付沙箱、广告、分享。
- 隐私弹窗顺序。
- 审核包/体验包一致性。
- 分包后关注首包函数覆盖率、`wait for func`、iOS 内存。

#### 4.1.9 支付、分享、分析与其他能力

- 支付：`wx.requestMidasPayment` / `WX.RequestMidasPayment`（以 WX.cs 当前签名为准）；虚拟支付需版号/开通，iOS 有额外限制；发货以服务端订单/回调为准。
- 分享：`wx.shareAppMessage`、`wx.onShareAppMessage`、`wx.showShareMenu`；群分享可用 `WX.CallJSFunction("wx","shareAppMessageToGroup",...)`；`wx.shareMessageToFriend` 暂不支持。
- 广告：Banner、激励视频、插屏；`WX.CreateBannerAd`、`WX.CreateRewardedVideoAd` 等按 WX.cs；错误类型 `WXADErrorResponse`；广告主需 UV >1000。
- 分析：`wx.reportAnalytics`、`WX.ReportGameStart`、`WX.ReportUserBehaviorBranchAnalytics`、`WX.UncaughtException`、`WX.ReportGameSceneError`；关键节点自有上报。
- 设备/系统：`wx.getSystemInfoSync`、`wx.getDeviceInfo`、`wx.getWindowInfo`、`wx.getAppBaseInfo`、网络状态、电量。
- 生命周期：`wx.onShow/onHide/onMemoryWarning/onError`；Unity 侧按 WX SDK/JS 回调接入。
- 音频/视频：`wx.createInnerAudioContext`、`wx.createVideo`；长音频优先 UnityAudio。
- 振动/剪贴板：`wx.vibrateShort`、`wx.setClipboardData`。
- 文件/存储：`WX.Storage*`、`WX.GetCachePath`、`WX.CleanFileCache`；不要用 `System.IO.File`。
- 性能：`WX.OpenProfileStats`、`WX.ProfilingMemoryDump`、UnityHeap/AB 统计。


---

### 4.2 抖音小游戏

#### 4.2.0 方案选择与包体格式硬约束

抖音 Unity 小游戏有两条方案：

| 项目 | Native 方案 | WebGL/WASM 方案 |
|---|---|---|
| 游戏来源 | Unity/UE 原生游戏 | Unity WebGL / 其他引擎 wasm |
| 支持平台 | 仅 Android，APK 格式 | Android / iOS |
| 首包限制 | < 100MB | < 100MB |
| 优秀参考 | 约 20MB | 约 10MB |
| 特点 | 字节独有能力 | 需 WebGL/WASM 优化 |
| 主要限制 | C++ 插件须源码；禁 Java/JNI；删除 `Assets/Plugins/Android` 下 java/jar/aar | iOS wasm 未优化可能负向；建议先 Android |

**本工程选 WebGL/WASM**：需要 Android/iOS，且现有引擎/代码是 Unity WebGL 路线。Native 方案会引入 APK、Java/JNI 限制，不是本项目的目标形态。

包体格式硬变更：

- 旧格式：zip 压缩包，`game.json`/`project.config.json` 在 zip 内；后续不再维护。
- 新格式：产物文件目录，两个配置文件和产物同目录；是平台统一小游戏链路和“引擎切换”的基础。
- 要求：TTSDK **6.6.3+**；抖音开发者工具 **4.4.3+**；IDE 调试基础库 **3.77.0.0+**；调试客户端 **35.0.0+**。
- 新格式优势：鸿蒙支持；控制 `gameManager.startGame()` 启动时机；动态预下载列表（平均降低 TTI 约 200ms）；JS 可编辑调试；自定义构建模板；自定义加载图；File 接口读包内文件；完整 `tt` API；`tt-minigame-ide-cli >= 2.1.1` 命令行构建。
- 新格式限制：抖音 <35.0.0 不兼容（兜底升级页）；部分宿主暂不支持；依赖未公开内部全局对象可能报错。
- 创建游戏时必须选“Unity 引擎”，创建后不能与普通小游戏引擎互转。

#### 4.2.1 构建与打包

- 导出链路：抖音 BGDT + TTSDK + 构建工具；或团结引擎内置抖音小游戏构建目标。
- BuildTarget：WebGL；define：`DOUYIN_MINIGAME;MINIGAME`。
- 工具链：BGDT（Byte Game Develop Tools）→ 登录后右上角显示 `cp` → 安装 TTSDK 最新版。
- 构建面板：`ByteGame → TTSDKTools → Build Tool`；**取消勾选“采用旧格式打包”**，生成新格式目录。
- 配置：AppID、CDN、包名/版本、方向、内存、压缩、纹理、分包、域名。
- 产物：新包体格式目录；`game.json`、`project.config.json` 与产物同目录；旧 zip 不再作为主产物。
- Native 产物（如果未来启用）：固定放在 `tt-minigame/native`，文件名/文件夹不可改；上传时勾选“Android 端使用 Native 方式渲染”。
- 包体大小：IDE 上传限制以实际报错为准；建议开启压缩；平台有预下载/预解压，压缩一般不会明显拖慢启动；Wasm 分包按 `max(AndroidWasm, iOSWasm) + 其他包` 计算。
- 不要复用微信的 `game.js`/`game.json`/WXTemplate。
- 上传：抖音开发者工具/开放平台；体验版、审核版。

#### 4.2.2 登录

- 客户端：`tt.login` 拿 code，可能同时有 `anonymousCode`/`isLogin`。
- 服务端：抖音 `jscode2session` 换 openid / session_key / unionid。
- 静默登录；用户信息接口需要用户手势/授权。
- 隐私：抖音隐私授权 API，先授权再采集。
- 账号：openid/unionid，绑定/游客升级/解绑。
- 异常：取消、过期、封禁、维护、未成年限制。
- TTSDK C# 登录/用户信息接口以 TTSDK 当前版本文档为准；不要在业务层直接写 `tt.*`。

#### 4.2.3 运行时能力

- 网络：`tt.request`、`tt.connectSocket`、`tt.downloadFile`、`tt.uploadFile`。
- 域名：request/upload/download/connectSocket 白名单；开发者工具取消“不校验合法域名”，用模拟器/真机跑完整流程。
- 存储：`tt.setStorageSync`、`tt.getStorageSync`、`tt.getFileSystemManager`。
- 生命周期：`tt.onShow`、`tt.onHide`、`tt.onMemoryWarning`、`tt.onError`。
- 设备：`tt.getSystemInfoSync`、`tt.getDeviceInfo`、网络、电量。
- UI：安全区、菜单按钮、键盘、方向。
- 音频/视频：`tt.createInnerAudioContext`、`tt.createVideo`。
- 振动/剪贴板。
- 分享：`tt.shareAppMessage`、`tt.onShareAppMessage`。
- 广告：激励视频、Banner、插屏；TTSDK 已封装多数能力。
- 支付：`tt.requestGamePayment`（道具直购，需资质/开通）。
- 分析：`tt.reportAnalytics` + 自有打点。
- 平台运营差异：视频是分发载体，游戏入口挂在视频锚点；游戏数据影响视频推荐评分；不支持接入其他平台商业化 SDK。

#### 4.2.4 目录、缓存与资源

- 游戏文件目录：`Application.persistentDataPath`；存放下载资源、APK 解压资源、Shader 缓存；上限 **1GB**；不保证长期存在，不要放存档。
- 临时目录：`Application.temporaryCachePath`；随时可能清空；不要放重要数据。
- 玩家数据目录：长期存档；开发者不能直接取路径；通过 StarkSDK Save/Load 或 PlayerPrefs；上限 **50MB**；达到上限写入失败，需删除旧存档。
- 磁盘清理：
  - 临时目录：退出后随时可能清空。
  - 磁盘缩减：游戏总占用 >280MB 定期检查；宿主磁盘高；退出账号。
  - 删除游戏：持久化上限 5 款，LRU 删除；连续 14 天未打开；卸载宿主清空。
- 首包 <100MB；优秀约 10MB；开启压缩；必要时 Data CDN（会绕开平台预下载/预解压，可能拖慢启动）。
- 路径/缓存细节以抖音“目录说明与缓存策略”文档为准。

#### 4.2.5 网络与域名

- 新格式下未申请域名的请求会被拦截；使用 IP 请求需勾选“不校验合法域名”（仅开发期）。
- 上线前扫描 `request`、`upload`、`download`、`connectSocket` 等调用，全部配置域名白名单。
- 正式环境 HTTPS/WSS；证书有效；TLS 版本按平台要求。
- WebGL/WASM 不支持原生 Socket；HTTP 用 `UnityWebRequest`/`tt.request`；WebSocket 用 `tt.connectSocket`。
- 对 SFS：评估 `tt.connectSocket` 二进制支持；若只支持文本，需 base64 或服务端网关；SFS 帧解析仍是 P0。

#### 4.2.6 启动与性能

- 首包越小，下载/加载越快，取消率越低。
- 优化：Wasm 分包工具、Unity 2021+ ASTC 纹理压缩、尽早 Unload AB、精简初始场景、减少 `Start/Awake` 逻辑、分帧/延迟加载。
- 新格式性能模式：包含 Unity 产物的游戏必须运行在性能模式；构建工具自动把 `game.json` 的 `enableIOSHighPerformanceMode` 设为 `true`；高性能+ 需在构建面板勾选。
- 自定义启动图：`disableLoadingPage`、`hideAfterCallMain`、`designWidth/designHeight`、`scaleMode`、`textConfig`（firstStartText/downloadingText/compilingText/initText/completeText）、`barConfig`、`iconConfig`、`materialConfig`（背景图/logo）。
- iOS wasm 未优化可能负向，建议先 Android 验证，再上 iOS。
- Android 清晰度下降：检查 `SetPreferredDevicePixelRatio` 双端参数一致。

#### 4.2.7 发布与 CI

- 发布前：TTSDK 6.6.3+、开发者工具 4.4.3+、基础库 3.77.0.0+、调试客户端 35.0.0+；构建面板取消旧格式。
- 构建：`ByteGame → TTSDKTools → Build Tool`；生成新格式目录；按发布文档提审。
- CLI：`tt-minigame-ide-cli >= 2.1.1` 支持与普通小游戏相同的命令行构建；CI 构建 FAQ 见发布文档。
- 测试：开发者工具模拟器 + 真机；取消“不校验合法域名”跑完整流程；验证鸿蒙/低版本兜底页。
- 上传：抖音开发者工具/开放平台；体验版/审核版；Native 需在详情页勾选 Native 渲染。
- 运营：视频锚点、Feed、直播、微端等分发能力按运营文档接入；首期不做。

#### 4.2.8 合规与审核

- 抖音小游戏资质。
- 版号/备案。
- 实名/防沉迷。
- 隐私政策、用户协议。
- 未成年人保护。
- 广告/支付合规。
- 审核素材与类目。
- 创建游戏时选 Unity 引擎；创建后不可与普通小游戏引擎互转。

#### 4.2.9 测试与验收

- 抖音 App 内真机、低端 Android、鸿蒙（如目标）。
- 登录、静默登录、取消、换账号。
- 弱网、切网、后台恢复。
- 首包/分包、CDN、压缩、预下载。
- 支付、广告、分享。
- 隐私授权顺序。
- 新格式低版本兜底页、宿主兼容性。
- 启动图/性能模式/清晰度。

#### 4.2.10 支付、广告、分享、分析与其他能力

- 支付：`tt.requestGamePayment`；TTSDK 封装/回调以当前 C# SDK 文档为准；需资质/开通；发货以服务端订单/回调为准。
- 广告：激励视频、Banner、插屏；TTSDK 已封装多数普通小游戏广告能力；按平台广告位/审核要求接入。
- 分享：`tt.shareAppMessage`、`tt.onShareAppMessage`；视频锚点/Feed/直播/微端属于运营分发能力，首期不做。
- 分析：`tt.reportAnalytics` + 自有打点；游戏数据会影响视频推荐评分，需和运营确认。
- 设备/系统：`tt.getSystemInfoSync`、`tt.getDeviceInfo`、网络状态、电量。
- 生命周期：`tt.onShow/onHide/onMemoryWarning/onError`。
- 音频/视频：`tt.createInnerAudioContext`、`tt.createVideo`。
- 振动/剪贴板：`tt.vibrateShort`、`tt.setClipboardData`。
- 文件/存储：`tt.getFileSystemManager`、`tt.setStorageSync`；存档用 StarkSDK Save/Load 或 PlayerPrefs；不要依赖临时目录。
- 性能：`SetPreferredDevicePixelRatio`、ASTC、Wasm 分包、早期 Unload AB。

---

### 4.3 TapTap 小游戏

#### 4.3.1 官方定位与构建隔离

- TapTap 小游戏是 WebGL/WASM 运行时，免安装；不打包 APK，不走 Android Gradle、TapSDK AAR、签名。
- Unity 导出插件生成 `game.zip` / `game_wasm_split.zip`，上传到 TapTap 平台。
- **插件不能与 wx SDK、minihost SDK 共存**；构建前必须卸载。四平台构建必须隔离 Package 集合。
- 推荐 Unity 2022.3+ 或团结引擎 1.2.0+；插件：`https://github.com/taptap/minigame-sdk-unity.git`；2.0.6/2.0.5 已不支持；2.0.7+ 支持 Git URL。
- 插件安装后菜单出现 `TapTap 小游戏`。

#### 4.3.2 构建与导出

1. 菜单 `TapTap 小游戏 > 构建`，打开构建工具面板。
2. 填写 AppID、CDN、导出路径、压缩/分包等配置。
3. 点击“生成 TapTap 小游戏”。
4. 导出目录中获取 `game.zip`、`game_wasm_split.zip`。
5. `minigame` 是构建中间产物，可忽略；`webgl` 是 Unity WebGL 资源与代码目录；`converted/game` 是转换后的游戏目录。

产物规则：

- Unity/Cocos/Laya/Egret 包必须包含 `game.js`、`game.json`；走“Unity/Cocos/Laya/Egret”包体通道。
- H5 包必须包含 `index.html`；走 H5 包体通道；两条通道不能混用。
- 上传包版本号格式 `x.y.z`，严格递增，不能与已上线或审核中的版本重复。

#### 4.3.3 包结构与 CDN

- 首包资源：`*.webgl.data.unityweb.bin.br` 或 `.txt`；由“压缩首包资源”选项决定。
- `首包资源加载方式`：包内或 CDN；包内仅建议测试，会增大包体、拖慢启动。
- `Assets`：使用纹理压缩时自动生成，部署到服务器。
- `StreamingAssets`：Addressables / AssetBundle 资源目录，部署到服务器。
- 按导出时的相对位置上传；示例 `game1/version1/` 下放首包资源、`Assets`、`StreamingAssets`。
- 转换工具中的 `游戏资源CDN` 设为 `CDN_ROOT/game1/version1/` 形式。
- Addressables 默认构建到 `StreamingAssets`；自定义 AB 输出目录需要移入 `StreamingAssets`。
- CDN 使用内容哈希文件名 + 强缓存；版本目录隔离，不要覆盖线上旧路径。
- `game.json` 支持：`deviceOrientation`（`portrait`/`landscape`）、`showStatusBar`、`networkTimeout`（request/connectSocket/uploadFile/downloadFile，默认 60000ms）、`workers`（仅 postMessage，不支持 SharedArrayBuffer）、`subpackages`（name/root）。

#### 4.3.4 包体与 Wasm 分包

- 首包压缩后准入 `< 60MB`，优秀 `< 10MB`。
- `*.wasm.br` 建议 `< 10MB`。
- `> 6MB` 建议开启 Wasm 分包；`> 10MB` 必须开启。
- `game_wasm_split.zip` 上传后，在平台点击【开启分包】；平台上的【启用代码分包】只是采集准备，不等于正式分包。
- 采集要求：iOS、Android 各至少 2 台设备；覆盖全部场景，必须包含新手教学和最初关卡；观察【首包函数】，每次采集增量 `< 10` 再生成。
- 生成后状态变为【已分包】，必须点击【提交】才生效。
- 验收：首包函数建议达到总函数的 30%；新增分包函数不超过 10；上线后新增超过 100 要及时重新生成。
- iOS 代码约 30MB 时，分包可降低约 150MB 内存占用。
- 增量分包：已分包版本可“引用历史分包”；大范围重构或换引擎不适用。

#### 4.3.5 登录与会话

客户端：

- `tap.login({ success, fail })`；Unity：`TapTapMiniGame.Tap.Login(LoginOption)`。
- 成功返回 `res.code`，**有效期 5 分钟，只能使用一次**。
- `tap.checkSession()`；Unity：`Tap.CheckSession(CheckSessionOption)`；失败后重新 `tap.login`。
- `tap.getUserInfo` 需要 `scope.userInfo`；`withCredentials` 决定是否携带登录态；返回 `userInfo`、`rawData`、`signature`、`encryptedData`、`iv`、`cloudID`。
- `scope.userInfo` 用 `tap.createUserInfoButton` 获取授权，`tap.authorize({scope:"scope.userInfo"})` 不会弹窗。
- 隐私：`tap.requirePrivacyAuthorize`，可配合 `tap.onNeedPrivacyAuthorization` 自定义弹窗；未注册监听时平台统一弹窗。

服务端：

- 国内：`GET https://cloud-miniapp.tapapis.cn/auth/v1/jscode2session`
- 国际：`GET https://cloud-miniapp.tapapis.com/auth/v1/jscode2session`
- 参数：`appid`、`secret`、`js_code`、`grant_type=authorization_code`。
- 返回：`errcode`、`errmsg`、`openid`、`session_key`、`unionid`（小游戏绑定开放平台账号时才有）。
- `session_key` 不得下发客户端；`secret` 只在服务端。
- `errcode=1040029` 表示 code 无效或过期；`-1` 为通用错误。
- 会话校验：`GET https://cloud-miniapp.tapapis.cn/auth/v1/checksession`，参数 `openid`、`access_token`、`signature`、`sig_method=hmac_sha256`；`1087009` 表示签名无效或 session_key 失效。
- 开发者服务端生成自定义登录态，不要直接把 `session_key` 当登录态。

账号流程：

1. 客户端 `tap.checkSession` 成功 → 继续本地业务登录态。
2. 失败 → `tap.login` → code → 游戏服 `/auth/platform/login`。
3. 服务端 `code2Session` → openid/unionid → 查 `platform_identity` → account。
4. 新用户创建；老用户恢复；游客升级/绑定。
5. 返回游戏 session token、服务器列表、实名状态。

#### 4.3.6 支付

- Unity：`TapTapMiniGame.Tap.RequestPaymentGameItem(RequestPaymentGameItemOption)`；仅 Unity 开放，支持 Android/iOS/PC，中国大陆。
- 基础虚拟支付要求基础库 2.8.0；点券/直购切换 180 天冷却，切换后最低 2.20.0。
- 参数：`signData`、`paySig`、`signature`。
- `signData` 字段：`mode="goods"`、`offerId`（Client ID）、`buyQuantity`、`env`（0 正式/1 沙箱）、`currencyType="CNY"`、`platform`、`zoneId`、`productId`、`goodsPrice`（分）、`outTradeNo`（全局唯一，<=32 字符）、`attach`。
- `paySig`：`HMAC-SHA256(paymentKey, "requestPaymentGameItem&" + signData)`，小写十六进制；支付 Key 分沙箱/线上。
- `signature`：服务端生成，不能下发支付 Key / session_key。
- 回调字段是 `errno` + `errMsg`（没有 `errCode`）；取消码跨平台不一致（Android `-2`、iOS 通常 `-1`、PC `1`）。
- iOS 直购错误码：`-15003` 订单号重复、`-15006` 币种、`-15009` 未成年人防沉迷、`-15010` 沙箱/白名单、`-15012` signature、`-15014` paySig、`-15016` 价格不一致。
- 发货：客户端成功回调只更新展示，不能直接发道具；服务端按异步发货通知或订单查询确认。
- 订单查询：`POST https://cloud-miniapp.tapapis.cn/order/v1/detail?access_token=...&sig_method=hmac_sha256&pay_sig=...`；Body：`openid`、`offer_id`、`ts`、`env`、`out_trade_no`、`biz_id=2`；返回 `pay_state`（1 未支付/2 已支付）、`deliver_state`（1 未发货/2 已发货）、`pay_finish_time`、`attach`。
- `outTradeNo` 只能使用一次；`goodsPrice` 必须与后台一致；沙箱 `env=1`，上线改 `env=0`。

#### 4.3.7 广告、分享、分析、云存档、排行榜

广告：

- Banner：`Tap.CreateBannerAd(new TapCreateBannerAdParam{...})`；固定底部：`Tap.CreateFixedBottomMiddleBannerAd(adUnitId, refreshSeconds, height)`；`OnLoad/OnError/Show/Hide/Destroy`。
- 激励视频：`Tap.CreateRewardedVideoAd(new TapCreateRewardedVideoAdParam{...})`；`OnLoad/OnError/OnClose`；`Load()` 成功后 `Show()`；`result.isEnded` 为 true 才发奖。
- 广告需要 IAA 广告位 ID；不要在无库存/无网络时反复重试。

分享：

- `Tap.ShowShareboard(new ShowShareboardOption{ templateId, sceneParam, success, fail })`；`templateId` 必传且需审核通过。
- 分享结果通过 `tap.onShareMessage` 监听；`sceneParam` 可通过 `tap.onShow` 的 `query.sceneParam` 回收。
- 分享回调是“面板打开”，不是“分享成功”。

分析：

- `tap.getTapDBDataAnalysisManager()`；Unity 未提供独立 C# 封装，需 `.jslib`。
- `initialize`、`setUser`、`setUserID`、`logEvent`、`logPurchasedEvent`；属性必须是扁平原始类型。
- 错误码：1001 参数非法、1002 未初始化、1003 环境不支持、1004 内部错误。

云存档：

- `tap.getCloudSaveManager()`；基础库 2.0.0；全局单例；Unity 通过 `.jslib` 调用。
- 能力：创建/更新/删除/查询/获取文件/封面；具体容量和冲突策略以云存档教程为准。

排行榜：

- `tap.getLeaderboardManager()`；基础库 1.8.0；Unity 通过 `.jslib` 调用。
- 能力：打开、提交、读取、当前用户分数、附近分数。
- 好友关系相关能力需要在小游戏后台“隐私保护指引”增加“好友关系”信息类型。

成就：

- `tap.createAchievementManager()`；Unity C# 有封装（`Tap` 高频能力列表包含成就）。

#### 4.3.8 网络

HTTP：

- `tap.request`：HTTPS；默认/最大超时 60 秒；`request/downloadFile/uploadFile` 最大并发 10；`referer`、`user-agent` 不能设置；收到响应即走 success，业务状态自行判断 `statusCode`。
- 域名白名单：仅 HTTPS；不能配置 IP（局域网 IP 除外）或 localhost；不能带端口；域名需 ICP 核准。
- 证书：系统信任根证书、域名匹配、有效期内、信任链完整；iOS 不支持自签名，需满足 ATS；TLS 1.2+。
- `tap.request` 支持 `responseType: "arraybuffer"`、`enableHttp2`、`enableCache`、`enableChunked`、`enableQuic` 等；高性能模式仅 Android。

WebSocket：

- `tap.connectSocket({ url: "wss://..." })`；1.7.0+ 最多 5 个并发连接；低于 1.7.0 只允许 1 个。
- `SocketTask`：`send`、`close`、`onOpen`、`onMessage`、`onClose`、`onError`。
- 支持 `tcpNoDelay`（2.4.0+）、`perMessageDeflate`（2.8.0+）、`timeout`（2.10.0+）。
- 二进制发送/接收细节需看 SocketTask 子页；若不支持 ArrayBuffer，需用 base64 或走 TCP。

TCP/UDP：

- `tap.createTCPSocket()`：Android/iOS；Unity/Cocos/Laya/Egret；H5/PC 不支持。
- `write(string | ArrayBuffer)`；`connect`、`close`、`onConnect/onClose/onError/onMessage`。
- 禁止 1024 以下端口，以及 1099、1433、1521、3306、3389、5432、6379、8000–8100、8443、8888、9200、11211、27017–27019 等；每 5 分钟最多创建 20 个 TCPSocket。
- 可连局域网非本机 IP 和已配置服务器域名；`onMessage` 数据类型与分包规则需实测/查子页。
- 如果 SFS TCP 端口落在允许范围且 onMessage 支持二进制，可优先走 TCP；否则走 WebSocket + SFS 帧解析/网关。

Unity C#：

- 网络 API 不在官方高频 C# 封装列表内，统一用 `.jslib` 桥接 `tap.*`。
- 禁止 `System.Net`；HTTP 用 `UnityWebRequest` 或 `tap.request`；WebSocket/TCP 用 TAP SDK。
- `.jslib` 必须 `#if UNITY_WEBGL && !UNITY_EDITOR`；避免逐帧跨边界调用。

#### 4.3.9 文件与存储

- `Tap.GetFileSystemManager()` / `tap.getFileSystemManager()`；沙箱目录 `tap.env.USER_DATA_PATH`。
- 支持 `readFile`、`writeFile`、`access`、`mkdir`、`unlink`、`unzip` 等；Unity WebGL 不能用 `System.IO.File` 访问宿主机磁盘。
- Unity 适配插件自动托管游戏资源的按需缓存与更新。
- `tap.setStorageSync`：单 key 1MB，总缓存 10MB；只支持原生类型、Date、可 JSON 序列化对象；启动期频繁同步读写会拖慢启动。

#### 4.3.10 生命周期、设备、UI、音频视频

- `tap.onShow`：`scene` 固定 1001；`query.sceneParam` 用于分享回流；`tap.onHide` 处理后台。
- `tap.onMemoryWarning`：Android 返回 level 5/10/15；收到后释放资源。
- `tap.getSystemInfoSync`：brand/model/pixelRatio/system/platform/language/version/tapSDKVersion/screen/window/statusBar/safeArea/授权状态/theme/host/enableDebug/deviceOrientation 等；`safeArea` 部分机型没有，要兼容。
- `tap.getDeviceBenchmarkInfo`：`benchmarkLevel`（iOS 固定 -1，Android 固定 32）、`modelLevel`（0 未知/1 高档/2 中档/3 低档）；档位会随时间变化，谨慎使用。
- `tap.getMenuButtonBoundingClientRect`：菜单/胶囊按钮位置，适配右上角安全区。
- `tap.getNetworkType`：wifi/2g/3g/4g/5g/unknown/none；`weakNet` 3.5.3+。
- 音频：`tap.createInnerAudioContext`、`tap.createWebAudioContext`、`tap.createMediaAudioPlayer`；长音频优先 InnerAudio 降内存。
- 视频：`tap.createVideo`、`tap.createVideoDecoder`；Unity 视频播放能力需按插件支持情况验证。
- 振动：`tap.vibrateShort` / `vibrateLong`；剪贴板：`tap.setClipboardData`。
- 屏幕：`tap.setKeepScreenOn`、亮度、录屏状态等按需。
- 账号信息：`tap.getAccountInfoSync` 返回 `miniProgram.appId`、`envVersion`（`develop`/`trial`/`release`）、`version`（仅正式版）；插件场景还有 `plugin.appId/version`。
- 更新：`tap.getUpdateManager()` 获取全局更新管理器；具体 `onUpdateReady/applyUpdate` 以 UpdateManager 文档为准。
- 评价：`tap.requestReview`；互导：`tap.navigateToMiniProgram` / `navigateBackMiniProgram`；重启：`tap.restartMiniProgram`。
- 桌面快捷方式：`tap.createHomeScreenWidget` / `tap.hasHomeScreenWidgetAndPinned`。
- 性能：`tap.getPerformance`、`tap.reportPerformance`、`tap.triggerGC`；Worker：`tap.createWorker`，`game.json` 的 `workers` 目录仅支持 postMessage 复制，不支持 SharedArrayBuffer。
- 成就：`tap.createAchievementManager`；Unity C# 有封装。

#### 4.3.11 调试

- `TapTap 小游戏 > Tools > 调试工具`：勾选 `Enable TapSDK Debug`；运行项目；首次下载调试客户端；用 Tap 客户端扫码连接。
- Unity 与 Tap 客户端必须在同一局域网、同网段；防火墙放行。
- 可测试登录、分享、排行榜、成就等 API；支持断点调试与分享测试。
- `TapTap 小游戏 > Tools > Dev Test Tools`：本地 HTTP 服务器 + 调试二维码 + 网络/下载测试；同局域网。
- 生产环境不要启用调试模式。
- WebGL 不支持在 Visual Studio 等 IDE 直接断点调试。

#### 4.3.12 上传与发布

- CLI：`taptap-cli package upload --app-id <appId> --file ./dist/minigame-v1.0.0.zip --version 1.0.0`；先 `--dry-run` 预检。
- `taptap-cli package list --app-id <appId>` 查看包体与开发版本。
- `taptap-cli package status --app-id <appId>` 查询解析状态、自测二维码/入口。
- 版本号 `x.y.z`，严格递增，不能与已上线/审核中版本重复。
- 上传后在开发者中心“包体管理 → 开发版本”提审；补全商店资料；选择 Android/iOS/PC 发布平台；设置上线时间；提交审核。
- 审核中不可编辑资料，可撤销；审核通过后按设定时间上线。
- 测试账号：虚拟支付沙箱、成就/排行榜白名单需先配置。

#### 4.3.13 H5 兜底

- 纯 Web 构建 + `index.html` 打 ZIP，走 H5 包体通道。
- 适合自定义引擎/框架，或 Unity 插件不可用时兜底；Unity 项目优先用官方插件。
- H5 与 Unity 包体通道不能混用；H5 可能受平台能力/发布范围限制。
- H5 的登录/支付/分享能力与 Unity 小游戏可能不同，需单独确认。

#### 4.3.14 TapTap 测试与验收

- `game.zip` 与 `game_wasm_split.zip` 分别跑。
- TapTap 客户端真机、低端 Android、iOS。
- 登录、服务端换身份、进入游戏。
- 首屏、内存、Wasm 分包、代码分包。
- CDN/CORS/wss/域名白名单。
- 后台恢复、弱网、重连。
- 支付沙箱/发货、广告、分享、TapDB。
- 审核包/体验包一致。

---

### 4.4 4399 小游戏

> 依据：`https://docs.open.17m3.com/v2/client/4399minigame/*`（SDK 2.0.0+，当前 2.0.1）；服务端 `v2/server/logincheck.html`、`v2/server/paynotify.html`。
> 目标形态：Unity WebGL 导出 → 4399 转换工具 → 注入 `DHMiniSDK` 的 `game.js` 入口 → 4399 开发者工具调试 → 提审。

#### 4.4.1 接入形态与运行时

- 唯一客户端依赖：`dh-mini-sdk-for-4399-x.x.x`（单文件 JS），放在 `game.js` 同级目录。
- 初始化必须在 `game.js` 最前面：`import DHMiniSDK from "./dh-mini-sdk-for-4399-2.0.1"` → `new DHMiniSDK(options)` → `globalThis.__DH_SDK__ = sdkInstance`。
- Unity 运行时通过 `window.__DH_SDK__` 拿到同一个单例；C# 侧 `DllImport("__Internal")` 调 jslib，再 `EM_ASM`/`JS` 访问该对象。
- 引擎侧不新增任何 Unity 包依赖；Package 集合 = `base`。
- 运行时能力以 `gamebox.*` 为准，**绝对不能出现 `wx.*` / `tt.*` / `tap.*`**。

`game.js` 注入模板（构建期由 `MiniGame4399Builder` 生成，模板文件入库，凭据不入库）：

```js
// ===== BEGIN DH MiniSDK (injected by MiniGame4399Builder) =====
import DHMiniSDK from "./dh-mini-sdk-for-4399-2.0.1.js";
const __sdkOptions = __DH_SDK_OPTIONS__; // 构建期从 BuildProfile 注入，占位符不得留在产物中
const __sdk = new DHMiniSDK(__sdkOptions);
globalThis.__DH_SDK__ = __sdk;
// ===== END DH MiniSDK =====
// 以下为 4399 转换工具生成的 Unity loader 代码（不要改动）
```

占位符 `__DH_SDK_OPTIONS__` 由构建脚本按 Profile 写入：`requests.{login,pay,log,errorLog}`、`gameAppId`、`appId`、`appVersion`、`packageName`、`channel`、`mainChannel`、`secondChannel`、`heartbeatEnable`。

#### 4.4.2 构建、转换与产物

- define：`UNITY_WEBGL;MINIGAME;MINIGAME_4399`（+ `MOCK_BACKEND`，若本期用 Mock）。
- 导出：4399 转换工具（Step 0 确认是命令行还是仅 GUI；文档里“转换或发布指南”指向 `mga.5054399.net/docs/developer/`，抓取被限流，必须现场确认）。
- 已知线索：**4399 游戏盒小游戏工具 1.0.478 起“支持 unity 转盒子小游戏功能”**，并提供“从其它小游戏平台迁移普通小游戏”（导入代码 → 编译 → 预览）。需确认它是否能直接吃 Unity WebGL 产物、是否自动生成 `game.js` wrapper。
- 产物必须：`game.js`（含 SDK 注入）、`game.json`、`dh-mini-sdk-for-4399-x.x.x.js`、Unity WebGL 产物目录（`Build/`、`index.html` 等，具体形态 Step 0 记录）。
- 包体上限、主包/分包规则、是否支持 Wasm 分包：**Step 0 现场确认**，开发者工具可显示主包/分包大小。
- `DHMiniSDK` 版本随产物固化：构建产物里记录 `dh-sdk-version.txt` 与校验和，禁止手工替换。

#### 4.4.3 登录与会话

客户端：

```js
sdkInstance.login({
  success(res) { /* res.code===0 时 res.data 为登录信息 */ },
  fail(err)    { /* err.code / err.message */ },
});
// 成功后：sdkInstance.getAccountId() / getOpenId() / getToken() / getCode() / isRegister()
```

- `data`：`accountId / accountName / accountView / region / loginType / loginTimestamp / expireTimestamp / token / sign / userExtraInfo.{openId, code}`。
- 业务身份用 `userExtraInfo.openId`（4399 侧 uid）；`userExtraInfo.code` 供支付用；`token` 用于服务端验签。
- 会话过期按 `expireTimestamp` 判断；**无 `checkSession`**，过期只能重新 `login`。
- 时序要求：先 `login` 成功，再展示选服/“开始游戏”（4399 文档明确要求）；与现有状态机天然吻合。

服务端（4399《登录验证》，域名由发行/运营提供）：

- `POST https://<登录域名>/Wbsrv/Check_Login_DH_V2.aspx`，`Content-Type: application/x-www-form-urlencoded`。
- 参数：`appId`、`accountId`、`token`、`timestamp`（秒级 unix，**30 分钟内有效**）、`sign`。
- 成功：`resultCode == 10000`，`datum` 返回账号信息（含 `userExtraInfo.openId / channelId / channelUid`）。
- 失败：`resultCode` 非 10000（如 11042 签名错误）。

#### 4.4.4 支付

客户端 `sdkInstance.pay(options)`（仅登录后可用）：

| 字段 | 必填 | 说明 |
|---|---|---|
| `areaId` / `areaName` | 否 | 默认 1 / 1 |
| `roleId` / `roleName` / `roleLevel` | 否 | 默认同 accountId / 1 |
| `itemId` / `itemName` | 是 | 商品 ID / 名称 |
| `itemNum` | 否 | 默认 1 |
| `itemPrice` | 是 | **单位分** |
| `currency` / `rate` | 否 / 是 | 默认 CNY；`rate` 为 1 人民币 = N 游戏币，无概念传 1 |
| `memo` / `remark` | 否 | 透传；`memo` 建议放业务订单号 |
| `success` / `fail` / `complete` | 否 | `success` **不等于发货成功**；`fail` 里 `error.code === "cancel"` 可静默 |

服务端支付回调（**必须提供，发货以此为准**）：

- 输入 JSON：`accountId / areaId / orderId / orderTimestamp / orderPrice(分) / channelId / itemId / itemName / memo / remark / region / currency / sandbox / sign / itemNum / couponPrice / payPrice / gameMoney`。
- 签名：`MD5(accountId + areaId + orderPrice + orderId + orderTimestamp + itemId + channelId + appkey)`（`appkey` 与登录同一把，仅在服务端）。
- 必须校验：商品 ID 与金额一致、`sign` 正确、`memo` 订单号匹配、同一 `orderId` 幂等；返回 `{"status":"ok"}`（`repeat` 也视为成功，其它错误重试）。
- 开通前置：4399 开放平台后台「充值信息」申请虚拟支付；回调地址由运营配置进 SDK 开放平台后台。

#### 4.4.5 广告、分享、数据上报

- 广告：`createRewardedVideoAd` 全局单例；低版本基础库返回 `undefined` 必须判空；仅 `onComplete` 发奖；`show` 失败先 `load` 再重试。
- 分享：`sdkInstance.share({success,fail,complete})`；无自定义文案/图片参数。
- **角色上报（必接）**：`uploadRoleInfo({type, areaId, areaName, roleId, roleName, roleLevel, ...})`，`type` ∈ `LOGIN_GAME / CREATE_ROLE / LEVEL_UP / PAY_SUCCESS`；`PAY_SUCCESS` 需 `itemId/itemName/orderId/orderPrice`。
- 统计：`trackEvent`；`heartbeatEnable: true`（默认）后每 60s 心跳一次。
- 失败兜底：2.0.1 起能力不支持返回 `unsupported`，游戏侧自行提示。

#### 4.4.6 网络与域名

- HTTP：`gamebox.request` / `gamebox.downloadFile`（不用 `UnityWebRequest` 直连宿主机网络，需走平台 adapter）。
- WebSocket：`gamebox.connectSocket`（Step 0 核对二进制帧 / ArrayBuffer 支持）；无 TCP 封装，SFS 默认走“WS + 服务端 WSS↔TCP 网关”。
- 域名白名单：4399 开放平台后台「域名白名单（request 合法域名）」，**4 类 SDK 域名 + 游戏自有登录/支付/资源域名**都要加；域名按发行主体提供，不可混用。
- 正式环境必须 HTTPS/WSS。

#### 4.4.7 生命周期、设备与隐私

- 生命周期：`gamebox.onShow/onHide`（若未暴露，由 `sdkInstance.launchOptions` + 桥接兜底）。
- 设备信息：`sdkInstance.system`（等价 `gamebox.getSystemInfoSync()`）、`deviceOS`（`minigame_android` / `minigame_ios`）；**`deviceId` 是随机串+本地缓存，不是真实设备号**，只能做弱标识，禁止用于风控/唯一键。
- 隐私：4399 文档“用户隐私保护指引设置：暂无说明”；本期先沿用自有隐私弹窗 + 不采集兜底，Step 0 向对接人确认是否要求平台侧隐私授权 API。
- 版本信息：`sdkInstance.version / libVersion`，上报到日志用于排查。

#### 4.4.8 上传与发布

- 发布链路：4399 开发者工具（Win/macOS）→ 打开/导入项目 → 模拟器 → 真机预览（4399 游戏盒扫码）→ 真机调试 → 上传 → 提审（提审前在对接群周知运营）。
- 开发者工具内“主账号设置”管子账号、域名白名单、资料上传；上传有 `gamebox.login` 前置限制（工具 1.0.404 起）。
- CLI/自动上传能力：**待确认**（现阶段按 GUI 上传，CI 只产出可上传目录 + 校验报告）。

#### 4.4.9 4399 测试与验收

- 4399 开发者工具模拟器 + 4399 游戏盒真机（Android/iOS 各一台）。
- 产物中 `game.js` 首行注入顺序正确、`__DH_SDK__` 存在、`dh-mini-sdk` 版本正确。
- `sdkInstance.login` 成功且日志不含 `token/sign/code`。
- 服务端验签 `resultCode == 10000`；过期后重新登录。
- 支付：沙箱订单（`sandbox=1`）走通，服务端回调验签、幂等、补单。
- 广告：实例判空、单例复用、`onComplete` 发奖、失败重试。
- `uploadRoleInfo` 四个 type 各上报一次；心跳正常。
- 无 `wx.*`/`tt.*`/`tap.*` 调用；无 `localhost`。

#### 4.4.10 4399 待确认（Step 0 必须清掉）

1. 4399 小游戏（`mga.5054399.net` / 17m3 SDK）与 4399 游戏盒小游戏（`open.4399.cn` boxmini）是否同一运行时、同一转换工具、同一后台。
2. Unity 导出后的转换路径：是 GUI 工具、CLI、还是“从其它小游戏平台迁移”导入 Unity 产物；是否自动生成带 `game.js` 的 wrapper。
3. 产物结构、包体上限、是否支持主包/分包/Wasm 分包。
4. `gamebox.connectSocket` 是否支持二进制帧；有无 TCP 能力。
5. 隐私授权是否有平台 API 要求。
6. 4399 域名白名单的 4 个 `requests` 域名由谁提供（运营/发行），开发期是否可用测试域名。
7. 是否有自动化上传 CLI。

---

## 5. 本仓库改造清单

### 5.1 删除/废弃

- `Assets/Editor/WeChatMiniGameBuilder.cs:17`：假的微信转换器，删除。
- `Assets/WebGLTemplates/WeChatMiniGame/`：手写模板，废弃，改用 WX SDK 官方模板。
- `Assets/Plugins/WebGL/WeChatJsLib.jslib`：当前回调链路断裂，不能作为主桥接；由统一 `MiniGameBridge` + 官方 SDK 替代。
- `PlatformWebGL` 中“WebGL = 微信”的假设。

### 5.2 新增

```
Assets/Main/Scripts/Framework/Platform/
  PlatformKind.cs
  PlatformServices.cs
  BuildInfo.cs
  Auth/
    IAuthProvider.cs
    AuthModels.cs
    AuthService.cs
    Providers/
      GuestAuthProvider.cs
      WeChatAuthProvider.cs
      DouyinAuthProvider.cs
      TapTapAuthProvider.cs
      MiniGame4399AuthProvider.cs
  MiniGame/
    MiniGameBridge.cs
    IMiniGameRuntime.cs
    WeChatRuntime.cs
    DouyinRuntime.cs
    TapTapRuntime.cs
    MiniGame4399Runtime.cs
    MiniGame4399SdkOptions.cs
  Network/
    INetworkTransport.cs
  Resource/
    IResourceProvider.cs
  Lifecycle/
    IPlatformLifecycle.cs
```

编辑器侧：

- 四个 Build Profile / ScriptableObject。
- `WeChatMiniGameBuilder`：调用官方 `WXConvertCore`，不是自己复制文件。
- `DouyinMiniGameBuilder`：调用 BGDT/TTSDK 构建工具，取消“采用旧格式打包”，生成新格式目录。
- `TapTapMiniGameBuilder`：调用 `TapTap 小游戏 > 构建` 的导出 API/批处理。
- `MiniGame4399Builder`：调 4399 转换工具产出基础工程 → 注入 `DHMiniSDK` 到 `game.js` 顶部 + 拷贝 `dh-mini-sdk-for-4399-x.x.x.js` → 写 `dh-sdk-version.txt` → 产物校验。
- `Assets/Editor/PlatformBuild/Templates/minigame4399.game.js.template`：SDK 注入模板（占位符不允许残留）。
- 产物校验脚本：ZIP 根目录、入口文件、资源路径、`wss`、无 localhost；4399 额外校验 `game.js` 首段为 SDK 注入、`__DH_SDK__` 赋值存在、占位符已替换、无 `wx.`/`tt.`/`tap.`。
- Package 集合切换脚本：`manifest.base.json` + 各平台 `manifest.*.json`（含 `manifest.4399.json` = base）；构建前校验。

### 5.3 修改

- `Packages/manifest.json`：拆成基础包 + 平台包；TapTap 构建时移除 wx/minihost；抖音构建时使用 BGDT/TTSDK 6.6.3+ 的新格式包。
- `ProjectSettings/ProjectSettings.asset:633`：`webGLTemplate` 按平台切换；不要固定 Default。
- `SDKManager.cs:28`：按 `WECHAT_MINIGAME/DOUYIN_MINIGAME/TAPTAP_MINIGAME/MINIGAME_4399` 装配。
- `IPlatformNative.cs:11`：拆分能力接口；补 Douyin/TapTap/4399 枚举。
- `PlatformWebGL.cs:18`：拆成四个平台实现；`PlatformWebGL` 只作为共享基类或删除。
- `Assets/Plugins/WebGL/WeChatJsLib.jslib`：保留为 `wx` 专用；另建 `MiniGame4399.jsLib.jslib`（操作 `window.__DH_SDK__`，统一 `dh_call(seq, method, payloadJson)` + `dh_register_callback` 回调到 `MiniGameBridge`）。
- `LoginMessage.cs`：WebGL 分支补平台身份字段；不要把 native 的 packageSign/deviceId 逻辑硬套小游戏。
- `NetworkManager.cs` / `WebSocketNetProxy.cs:86,217`：wss、SFS 帧解析、平台 socket adapter、多连接。
- `MessageFactory.cs` / `XLua/Editor/GenConfig.cs`：平台注册与裁剪，避免 `!UNITY_WEBGL` 一刀切。
- `XAssetPro` 的 WebGL 文件：平台 FS/HTTP/CDN 参数化。
- `ApplicationLaunch.cs`：启动顺序改为“隐私 → 平台 SDK → 登录 → 资源”。
- `GameEntry.cs`：初始化顺序与平台服务装配。
- Lua：`AppStartupLoading.lua`、`LoginState.lua`、`Net/NetworkManager.lua` 恢复登录链路，平台无关。

### 5.4 审计（WebGL 不可依赖）

- 线程：`Common/Log/PostEventLog.cs:650`、`Common/Other/QueuedThread.cs:38`、`DatabaseManager`。
- 文件 IO：`ResourceManager`、`LocalizationManager`、`UploadImageManager`、`DynamicResourceManager`、`XLuaManager`。
- 原生插件：SQLite、AVProVideo、NiceVibrations、EmulatorDetect、任何非托管 DLL/SO。
- `System.Net` / SmartFox TCP 相关代码。
- IL2CPP 裁剪：`link.xml`、`[Preserve]`、XLua 生成代码。
- 音频/视频格式与平台 API 差异。

### 5.5 配置

- 四套 AppID/ClientID。
- 四套 CDN/资源版本。
- 四套域名白名单（4399 还多一组 SDK 自带的 4 个 requests 域名）。
- 四套隐私配置。
- 四套构建 define。
- 四套产物路径。
- CI 密钥与签名。
- 4399 额外一组：`gameAppId`、`appId`、`packageName`、`channel=3556`、`mainChannel=101446`、`secondChannel=101447`、`dhMiniSdkVersion`、`requests.{login,pay,log,errorLog}`（域名由运营/发行提供，按主体区分）。

### 5.6 文档

- 功能设计：平台矩阵（含 4399）、登录流程、账号模型、合规、发布。
- 技术设计：模块边界、接口、Bridge、网络、资源、构建管线、风险。
- GEB：L1/L2/L3 同步。

---

## 6. 登录与账号端到端

### 6.1 统一契约

客户端只提交：

- `platform`：`wechat` / `douyin` / `taptap` / `4399` / `guest`
- `authCode`
- `appId`
- `channel`
- `deviceId`
- `clientVersion` / `resVersion`
- `extra`：场景、邀请码、分享参数等

服务端返回：

- `code`
- `uid`
- `token` / `expireAt`
- `serverList`
- `isNewUser`
- `needBind`
- `needRealName`
- `minorStatus`

### 6.2 平台差异

| 平台 | 客户端获取 | 服务端校验 | 会话 |
|---|---|---|---|
| 微信 | `wx.login` code | `jscode2session` | `wx.checkSession` |
| 抖音 | `tt.login` code | 抖音 `jscode2session` | `tt.checkSession` |
| TapTap | `Tap.Login` code（5 分钟） | `https://cloud-miniapp.tapapis.cn/auth/v1/jscode2session` | `Tap.CheckSession` / 服务端 `checksession` |
| 4399 | `sdkInstance.login()` → `accountId/openId/token/sign` | `POST /Wbsrv/Check_Login_DH_V2.aspx`（`appId/accountId/token/timestamp/sign`，timestamp 30 分钟内有效） | 服务端返回 `expireTimestamp`；无 checkSession，过期重登 |

### 6.3 账号绑定

- 游戏账号为主键；平台身份为绑定关系。
- 同一账号可绑定微信/抖音/TapTap/4399；解绑需二次确认。
- 游客账号升级：平台登录成功后合并/升级，冲突策略提前定义。
- TapTap 小游戏与未来 APK 共用 `platform=taptap` 身份，`client_form` 区分。
- 账号冲突、封禁、重复登录、设备异常都要有明确错误码。

### 6.4 安全

- code 一次性、短时效、防重放。
- AppSecret/ClientSecret/支付 Key/session_key 只在服务端。
- 登录、支付、绑定接口限流、幂等、审计日志。
- 客户端不信任任何平台返回的 openid/unionid，以服务端校验为准。

---

## 7. 构建、CI、发布

### 7.1 四平台流水线

| 步骤 | 微信 | 抖音 | TapTap | 4399 |
|---|---|---|---|---|
| 1 | 拉代码/恢复缓存 | 同左 | 同左 | 同左 |
| 2 | 切换 Package 集合（WX） | 切换 Package 集合（抖音） | 切换 Package 集合（TapTap，移除 wx/minihost） | 切换 Package 集合（4399 = base，不含任何小游戏 Unity 包） |
| 3 | 设置 define/Profile | 同左 | 同左 | 同左 + 注入 `DHMiniSDK` 配置 |
| 4 | 构建平台 AB | 同左 | 同左 | 同左 |
| 5 | Build WebGL | 同左 | 同左 | 同左 |
| 6 | WX 官方转换 | 抖音插件转换 | TapTap 插件导出 | 4399 转换工具（Step 0 确认形态）+ 构建期注入 `game.js` / `dh-mini-sdk` |
| 7 | 校验产物 | 同左 | 同左 | 同左 + SDK 注入校验 |
| 8 | 上传/提审 | 同左 | 同左 | 4399 开发者工具上传（CLI 待确认，先人工） |

产物命名：

```
wechat/<appVersion>/<resVersion>/minigame.zip
douyin/<appVersion>/<resVersion>/tt-minigame/          # 新包体格式目录
taptap/<appVersion>/<resVersion>/game.zip
taptap/<appVersion>/<resVersion>/game_wasm_split.zip
4399/<appVersion>/<resVersion>/4399minigame/           # 目录，内含 game.js（已注入 SDK）+ dh-mini-sdk-for-4399-x.x.x.js
4399/<appVersion>/<resVersion>/dh-sdk-version.txt      # SDK 版本 + sha256，便于审计
```

抖音旧 zip 只作为历史兼容，不作为新流水线产物。4399 产物是**目录不是压缩包**（上传由开发者工具打包）。

### 7.2 构建隔离规则

- 同一 workspace 不允许同时安装 TapTap 插件与 wx SDK/minihost SDK。
- 构建前清理 `Library`、`Packages/packages-lock.json`、旧产物、旧 jslib 缓存。
- 构建脚本检查当前插件集合与目标一致，不匹配立即失败。
- 四套 WebGL 后处理器不要同时启用；构建后校验入口与目录结构。
- 4399 构建必须校验：`manifest.4399.json` 中无 `com.qq.weixin.minigame` / TTSDK / TapTap 插件；产物 `game.js` 顶部是 SDK 注入段且 `__DH_SDK_OPTIONS__` 已替换。
- CI 每个目标独立 job/workspace；产物归档、校验和、版本号。

### 7.3 版本与回滚

- 包版本与资源版本分离。
- CDN 路径按平台/版本隔离；资源可回滚。
- TapTap 版本号 `x.y.z` 严格递增，不能与审核中/已上线重复。
- 微信/抖音按平台规则管理体验版/审核版。
- 账号数据兼容：新客户端兼容旧服务端字段，旧客户端不崩。

### 7.4 密钥

- 微信/抖音 AppSecret、TapTap secret、4399 `Security Key` / `appkey`、支付 Key、session_key 只在服务端/CI。
- 客户端只放公开 AppID。
- CI 签名/上传密钥不写仓库。
- 日志脱敏。

---

## 8. 合规与发布

| 项目 | 微信 | 抖音 | TapTap | 4399 |
|---|---|---|---|---|
| 备案 | 小游戏备案 | 小游戏备案/资质 | 小游戏上架规范 | 4399 开放平台要求（Step 0 向对接人确认） |
| 版号 | 内购必需 | 内购必需 | 内购必需 | 内购必需（虚拟支付） |
| 软著 | 按平台要求 | 按平台要求 | 按平台要求 | 按平台要求 |
| 实名/防沉迷 | 平台 + 服务端 | 平台 + 服务端 | 平台 + 服务端 | 待确认（4399 SDK 未见实名 API，按服务端兜底） |
| 隐私政策 | 必需 | 必需 | 必需 | 必需（4399 文档“隐私指引暂无说明”，先按自有弹窗） |
| 用户协议 | 必需 | 必需 | 必需 | 必需 |
| 未成年人保护 | 必需 | 必需 | 必需 | 必需 |
| 广告合规 | 必需 | 必需 | 按广告能力确认 | 按激励视频能力确认（需向运营开通） |
| 支付合规 | 必需 | 必需 | 必需 | 必需（需后台开通虚拟支付 + 服务端回调验签） |
| 数据删除/导出 | 建议/必需 | 建议/必需 | 建议/必需 | 建议/必需 |

---

## 9. 测试矩阵

| 类别 | 用例 | 微信 | 抖音 | TapTap | 4399 |
|---|---|---|---|---|---|
| 启动 | 冷启动、首屏、低端机 | 必须 | 必须 | 必须 | 必须 |
| 登录 | 首次、静默、取消、过期、换号 | 必须 | 必须 | 必须 | 必须（含服务端验签 resultCode=10000） |
| 账号 | 绑定、解绑、游客升级、冲突 | 必须 | 必须 | 必须 | 必须 |
| 网络 | 弱网、切网、断线重连、后台恢复 | 必须 | 必须 | 必须 | 必须 |
| 资源 | 首包、CDN、缓存、分包 | 必须 | 必须 | 必须 | 必须 |
| 隐私 | 授权顺序、拒绝授权 | 必须 | 必须 | 必须 | 必须（平台 API 待确认，先自有弹窗） |
| 实名 | 未实名、未成年、限制 | 必须 | 必须 | 必须 | 必须（服务端兜底） |
| 支付 | 沙箱、取消、失败、补单 | 按需 | 按需 | 按需 | 按需（`sandbox=1` + 回调验签 + `repeat` 幂等） |
| 广告 | 激励视频、失败、重复 | 按需 | 按需 | 按需 | 按需（单例复用、低版本 undefined 判空） |
| 分享 | 分享成功/取消/回流 | 按需 | 按需 | 按需 | 按需（无参数分享） |
| 角色上报 | LOGIN_GAME/CREATE_ROLE/LEVEL_UP/PAY_SUCCESS | — | — | — | **必须**（4399 强制） |
| 包体 | 首包/总包/Wasm 分包 | 必须 | 必须 | 必须 | 必须（上限 Step 0 确认） |
| 审核 | 体验包、审核包、素材 | 必须 | 必须 | 必须 | 必须 |

验收底线：

- 包能在对应平台客户端启动。
- 登录拿到游戏 session。
- 首屏/内存达标。
- AB/CDN 加载成功。
- 断线可恢复。
- 无未处理的 JS/C# 异常。
- 隐私/实名流程符合平台要求。

---

## 10. 风险登记

**P0**

1. TapTap 插件与 wx SDK/minihost SDK 冲突，必须构建隔离；现有“一个 Editor 装三套插件”的方案不成立。
2. TapTap 登录/服务端 `code2Session`、`checkSessionKey`、`getUserInfo` 的接入顺序与错误码。
3. SFS-over-WebSocket 帧解析或 WS→TCP 网关未定。
4. 当前 `PlatformWebGL` 的 `wx_*` 硬编码会在抖音/TapTap/4399 包中崩溃。
5. MiniGameBridge 回调链路不可用。
6. 抖音导出链路在 Unity 2022.3 下的可用性。
7. 抖音新包体格式：TTSDK 6.6.3+、开发者工具 4.4.3+、基础库 3.77.0.0+、客户端 35.0.0+；旧 zip 不再维护，迁移窗口必须确认。
8. **4399 转换/发布文档抓不到**（`mga.5054399.net` 514 限流）：转换工具形态（GUI/CLI/迁移导入）、产物结构、包体上限、分包规则、是否有自动化上传 CLI 全是未知，**工期不可估，Step 0 必须现场确认**。
9. **4399 无 C# SDK**：必须走“构建期注入 `game.js` + jslib 取 `window.__DH_SDK__`”这条自研链路；注入顺序或打包遗漏会导致整包无埋点/无心跳（4399 运营要求最早初始化），且容易被审核打回。
10. **`gamebox.*` 与 `wx.*` 不通用**：`WeChatJsLib.jslib` 与 `PlatformWebGL` 在 4399 包上必然失败；4399 独立 jslib 与 adapter 不能复用微信代码。
11. **4399 SDK 单文件 JS 无版本管理机制**：手工覆盖升级会导致初始化参数/回调不兼容；必须固版本 + 校验和 + 逐版本回归。

**P1**

12. TapTap 包体/首包 60MB、`wasm.br` 10MB、Wasm 分包采集与验收。
13. TapTap 插件与项目内其他 WebGL 后处理器/第三方包的兼容性。
14. WebGL 线程/文件 IO/原生插件裁剪。
15. 账号绑定/合并/游客升级策略。
16. 隐私授权顺序与审核。
17. TapTap 网络：`tap.request` 白名单、`tap.connectSocket` 二进制、`tap.createTCPSocket` 端口限制。
18. 支付/广告/分享在 TapTap 的可用性。
19. 4399 域名白名单要同时加 4 类 SDK 域名 + 自有域名，域名由运营/发行按主体提供，联调可能被阻塞。
20. 4399 `deviceId` 是随机串+缓存，不是真实设备号，不能做风控/唯一键。
21. 4399 无 `logout`、无 `checkSession`：登出只能清本地会话，过期只能重登。
22. 4399 运行时基础库版本差异（低版本 `pay/share/createRewardedVideoAd` 行为不同，`unsupported` 需兜底）。

**P2**

23. CI 自动导出/上传；TapTap CLI 版本号与审核状态；4399 是否有 CLI。
24. 低端机性能、包体优化。
25. 热更/动态代码审核政策。
26. 分析/客服/社区能力（4399 的 `uploadRoleInfo`/`trackEvent`/心跳已属必接，不属于可延后项）。

---

## 11. 里程碑

| 阶段 | 时间 | 内容 | 验收 |
|---|---|---|---|
| Phase 0 | 1~2 周 | 四平台最小包 spike；TapTap 两种 ZIP；Package 集合隔离验证；SFS WS/TCP 验证；抖音 BGDT/TTSDK 6.6.3+ 新格式目录与 35.0.0 客户端验证；**4399 转换工具/产物结构/包体规则/`gamebox.connectSocket` 现场确认 + 最小包跑通** | 四端能启动、登录、连服 |
| Phase 1 | 2 周 | 平台身份/Profile/SDK 拆分/Bridge/Auth 契约（含 4399 `game.js` 注入 + `__DH_SDK__` 桥接骨架） | Editor/Android 不回归 |
| Phase 2 | 3~4 周 | 微信纵切：登录→进游戏→资源→重连 | 微信真机完整跑通 |
| Phase 3 | 2 周 | 抖音适配与构建 | 抖音真机完整跑通 |
| Phase 4 | 2~3 周 | TapTap 适配、两种 ZIP、登录、包体 | TapTap 真机完整跑通 |
| Phase 4b | 1~2 周 | 4399 适配：`game.js` 注入、4399Runtime/jslib、登录验签、角色上报/心跳；可选支付/广告 | 4399 游戏盒真机跑通登录+上报 |
| Phase 5 | 2~3 周 | 包体/性能/合规/CI/审核 | 可提审 |

总计约 **13~18 周**（1~2 人，服务端另算）。TapTap 单独看 2~3 周，4399 单独看 1~2 周（前提是 Step 0 把转换工具和包体规则问清楚；如果 4399 只有 GUI 工具无 CLI，CI 自动化要额外算人工上传窗口）。

---

## 12. 开发规则

### 12.1 代码规则

- 业务 C#/Lua 禁止出现 `UNITY_WEBGL`、`WECHAT_MINIGAME`、`DOUYIN_MINIGAME`、`TAPTAP_MINIGAME`、`MINIGAME_4399`。
- 平台 API 只能在平台实现层/adapter 层出现。
- 一个平台差异只允许一个入口；禁止在 UI/玩法里写 `if (platform == ...)`。
- 平台回调必须走统一 `MiniGameBridge`/`AuthService`，禁止各自 `SendMessage`。
- 禁止在 WebGL 运行路径使用 `System.Threading`、`System.Net`、`System.IO.File`、原生插件。
- 禁止在客户端保存 AppSecret/ClientSecret/支付 Key/session_key。
- 所有新增平台文件必须有 L3 头注释；模块变更同步 L2/L1。
- 平台差异必须有测试/验证记录，不能只靠“应该可以”。

### 12.2 构建规则

- 一次构建只装一个平台的插件集合；4399 构建只能用 `base`，不装任何小游戏 Unity 包。
- 构建前清理旧产物、`Library`、`packages-lock.json`。
- 构建后校验：ZIP 入口、`game.js`/`game.json` 或 `index.html`、资源路径、`wss`、无 localhost；4399 还要校验 `game.js` 顶部 SDK 注入段、`__DH_SDK_OPTIONS__` 已替换、`dh-mini-sdk` 文件存在且版本匹配。
- 四端产物独立命名、独立 CDN 路径、独立版本号。
- TapTap 首包/`wasm.br` 超阈值必须处理，不能带病提审。

### 12.3 Git/CI 规则

- 一套代码，不做四平台分支。
- Build Profile/Package 集合/构建脚本进仓库；产物不进仓库。
- CI 四目标独立 job；密钥只在 CI 密钥库。
- 每次平台相关改动跑对应最小验证；发版前跑全矩阵。

### 12.4 文档规则

- 本文件是总计划；实现细节另开功能设计/技术设计。
- TapTap 官方文档更新后，同步本文件第 4.3 节；4399 SDK 更新后（当前 2.0.1），同步第 4.4 节与附录 C。
- GEB：`Assets/CLAUDE.md`、`Framework/CLAUDE.md`、`Manager/CLAUDE.md`、`Net/CLAUDE.md`、`Loading/CLAUDE.md` 随实现同步。

---

## 13. 待确认项

1. TapTap Unity 插件版本与工程内其他插件/第三方包的兼容性；是否需要团结引擎。
2. TapTap 审核/发布资质：版号、备案、软著、实名/防沉迷、隐私。
3. TapTap 是否允许外部 CDN；域名白名单/CORS/证书要求。
4. SFS 走 WebSocket 帧解析，还是 WS→TCP 网关；TapTap 是否可用 `tap.createTCPSocket` 直连。
5. 四端账号是否互通/合并；游客升级策略。
6. 首期是否只做登录 + 玩法；支付/广告/分享/分析延后。
7. 是否保留 TapTap APK 形态；若保留，账号/资源/构建如何共用。
8. 抖音 BGDT/TTSDK 当前版本、Unity 2022.3.62f3c1 兼容性、新格式目录的实际产物结构；目标宿主是否覆盖抖音极速版/火山版/鸿蒙。
9. 微信插件授权（MP 后台“能力地图 → 生产提效包 → 快适配”）与 AppID/测试号是否就绪。

**4399 专项（Step 0 必须清掉，见 4.4.10）**

10. 4399 小游戏（`mga.5054399.net` / 17m3 SDK）与 4399 游戏盒小游戏（`open.4399.cn` boxmini）是否同一运行时/同一转换工具/同一后台。
11. Unity 导出后的转换路径：GUI 工具 / CLI / “从其它小游戏平台迁移”；是否自动生成带 `game.js` 的 wrapper；产物结构、包体上限、是否支持主包/分包/Wasm 分包。
12. `gamebox.connectSocket` 是否支持二进制；有无 TCP 能力；`gamebox.getFileSystemManager/setStorageSync` 的确切 API 名。
13. 4399 域名白名单的 4 个 `requests` 域名由谁提供（运营/发行），开发期是否有测试域名；自有 CDN/WS 域名是否也要进白名单。
14. 4399 是否提供隐私授权 API、实名/防沉迷是否由平台承担。
15. 4399 是否有自动化上传 CLI；开发者工具是否支持 macOS 自动化调用。

**账号/首期范围相关（四端通用）**

16. 4399 的 `openId`（4399 uid）与现有账号体系如何映射；`accountId` 与 `openId` 哪个作为 `platform_identity.open_id`（建议 `openId`，`accountId` 存 `account_uid`）。

---

## 附录 A：TapTap API 速查

### A.1 客户端

| 能力 | JS/TS | Unity C# |
|---|---|---|
| 登录 | `tap.login` | `TapTapMiniGame.Tap.Login(LoginOption)` |
| 检查会话 | `tap.checkSession` | `Tap.CheckSession(CheckSessionOption)` |
| 用户信息 | `tap.getUserInfo` / `tap.createUserInfoButton` | 通过 `.jslib` 或官方封装 |
| 隐私 | `tap.requirePrivacyAuthorize` | 通过 `.jslib` |
| 支付 | `tap.requestPaymentGameItem` | `Tap.RequestPaymentGameItem(RequestPaymentGameItemOption)` |
| Banner | `tap.createBannerAd` | `Tap.CreateBannerAd` / `Tap.CreateFixedBottomMiddleBannerAd` |
| 激励视频 | `tap.createRewardedVideoAd` | `Tap.CreateRewardedVideoAd` |
| 分享 | `tap.showShareboard` | `Tap.ShowShareboard(ShowShareboardOption)` |
| 文件系统 | `tap.getFileSystemManager` | `Tap.GetFileSystemManager()` |
| 网络 | `tap.request` / `tap.connectSocket` / `tap.createTCPSocket` | `.jslib` 桥接 |
| 分析 | `tap.getTapDBDataAnalysisManager` | `.jslib` |
| 云存档 | `tap.getCloudSaveManager` | `.jslib` |
| 排行榜 | `tap.getLeaderboardManager` | `.jslib` |
| 成就 | `tap.createAchievementManager` | `Tap` 封装 |
| 生命周期 | `tap.onShow/onHide/onMemoryWarning` | `.jslib` |

### A.2 服务端

| 能力 | 地址/说明 |
|---|---|
| code2Session | `GET https://cloud-miniapp.tapapis.cn/auth/v1/jscode2session` |
| checkSessionKey | `GET https://cloud-miniapp.tapapis.cn/auth/v1/checksession` |
| 订单查询 | `POST https://cloud-miniapp.tapapis.cn/order/v1/detail` |
| 国际域名 | `https://cloud-miniapp.tapapis.com/...` |

### A.3 TapTap 关键限制

- code 5 分钟、一次性。
- session_key 不下发客户端。
- 首包 `< 60MB`，优秀 `< 10MB`。
- `wasm.br` `< 10MB`；`> 6MB` 建议分包，`> 10MB` 必须分包。
- 不支持多线程、原生插件、`System.Net`、LuaJIT、FMOD/Wwise。
- HTTP 默认/最大 60 秒；并发 10；域名白名单仅 HTTPS、不能 IP/localhost、不带端口、需 ICP。
- WebSocket 1.7.0+ 最多 5 个连接。
- TCP 仅 Android/iOS；禁止 1024 以下及 8000–8100 等端口；每 5 分钟最多 20 个。
- 存储单 key 1MB，总 10MB。
- 版本号 `x.y.z` 严格递增。

---

## 附录 B：参考链接

- TapTap 接入指南：https://developer.taptap.cn/minigameapidoc/dev/engine/unity-adaptation/guide/
- TapTap Unity WebGL 适配：https://developer.taptap.cn/minigameapidoc/dev/engine/unity-adaptation/unity-webGL/
- TapTap 引擎建议：https://developer.taptap.cn/minigameapidoc/dev/engine/unity-adaptation/engine-suggestions/
- TapTap 资源：https://developer.taptap.cn/minigameapidoc/dev/engine/unity-adaptation/resource/
- TapTap 调试：https://developer.taptap.cn/minigameapidoc/dev/engine/unity-adaptation/unity-debug/
- TapTap 工具：https://developer.taptap.cn/minigameapidoc/dev/engine/unity-adaptation/unity-tools/
- TapTap 广告：https://developer.taptap.cn/minigameapidoc/dev/engine/unity-adaptation/unity-ad/
- TapTap API 总览：https://developer.taptap.cn/minigameapidoc/dev/api/overview/
- TapTap login：https://developer.taptap.cn/minigameapidoc/dev/api/open-api/login/tap.login/
- TapTap checkSession：https://developer.taptap.cn/minigameapidoc/dev/api/open-api/login/tap.checkSession/
- TapTap code2Session：https://developer.taptap.cn/minigameapidoc/dev/server/login/code2Session/
- TapTap checkSessionKey：https://developer.taptap.cn/minigameapidoc/dev/server/login/checkSessionKey/
- TapTap getUserInfo：https://developer.taptap.cn/minigameapidoc/dev/api/open-api/user-info/tap.getUserInfo/
- TapTap 支付：https://developer.taptap.cn/minigameapidoc/dev/api/payment/tap.requestPaymentGameItem/
- TapTap 订单：https://developer.taptap.cn/minigameapidoc/dev/server/payment/order/
- TapTap 分享：https://developer.taptap.cn/minigameapidoc/dev/api/open-api/share/tap.showShareboard/
- TapTap 网络：https://developer.taptap.cn/minigameapidoc/dev/api/network/request/tap.request/
- TapTap WebSocket：https://developer.taptap.cn/minigameapidoc/dev/api/network/websocket/tap.connectSocket/
- TapTap TCP：https://developer.taptap.cn/minigameapidoc/dev/api/network/tcp/tap.createTCPSocket/
- TapTap 文件：https://developer.taptap.cn/minigameapidoc/dev/api/file/tap.getFileSystemManager/
- TapTap 存储：https://developer.taptap.cn/minigameapidoc/dev/api/storage/tap.setStorageSync/
- TapTap Wasm 分包：https://developer.taptap.cn/minigameapidoc/dev/tutorial/performance/launch/wasm-subpackage/
- TapTap 包体优化：https://developer.taptap.cn/minigameapidoc/dev/tutorial/performance/common/package-assets/
- TapTap CLI 上传：https://developer.taptap.cn/minigameapidoc/dev/engine/cli-guide/package-upload/
- TapTap 发布：https://developer.taptap.cn/minigameapidoc/quick-start/guide/game-publish/version/
- TapTap 登录态教程：https://developer.taptap.cn/minigameapidoc/dev/tutorial/open-capabilities/login-management/
- TapTap 网络教程：https://developer.taptap.cn/minigameapidoc/dev/tutorial/basic/network/
- TapTap 分包教程：https://developer.taptap.cn/minigameapidoc/dev/tutorial/basic/subpackage/

### B.1 微信小游戏

- Unity 接入指南：https://developers.weixin.qq.com/minigame/dev/guide/game-engine/unity-webgl-transform/Design/Guide
- WX SDK 平台能力适配：https://developers.weixin.qq.com/minigame/dev/guide/game-engine/unity-webgl-transform/Design/WX_SDK.html
- 兼容性评估：https://developers.weixin.qq.com/minigame/dev/guide/game-engine/unity-webgl-transform/Design/Evaluation.html
- 快速开始/转换：https://developers.weixin.qq.com/minigame/dev/guide/game-engine/unity-webgl-transform/Design/Transform.html
- 资源按需加载：https://developers.weixin.qq.com/minigame/dev/guide/game-engine/unity-webgl-transform/Design/ResourcesLoading.html
- 网络通信适配：https://developers.weixin.qq.com/minigame/dev/guide/game-engine/unity-webgl-transform/Design/UsingNetworking.html
- 资源部署与缓存：https://developers.weixin.qq.com/minigame/dev/guide/game-engine/unity-webgl-transform/Design/DataCDN.html
- 文件缓存：https://developers.weixin.qq.com/minigame/dev/guide/game-engine/unity-webgl-transform/Design/FileCache.html
- iOS 高性能模式：https://developers.weixin.qq.com/minigame/dev/guide/game-engine/unity-webgl-transform/Design/iOSOptimization.html
- WASM 分包：https://developers.weixin.qq.com/minigame/dev/guide/game-engine/unity-webgl-transform/Design/WasmSplit.html
- 压缩纹理：https://developers.weixin.qq.com/minigame/dev/guide/game-engine/unity-webgl-transform/Design/CompressedTexture.html
- 启动优化：https://developers.weixin.qq.com/minigame/dev/guide/game-engine/unity-webgl-transform/Design/StartupOptimization.html
- 启动封面：https://developers.weixin.qq.com/minigame/dev/guide/game-engine/unity-webgl-transform/Design/CustomLoading.html
- 现网错误日志：https://developers.weixin.qq.com/minigame/dev/guide/game-engine/unity-webgl-transform/Design/IssueForProduction.html
- wx.login：https://developers.weixin.qq.com/minigame/dev/api/open-api/login/wx.login.html

### B.2 抖音小游戏

- Unity 小游戏接入指南：https://developer.open-douyin.com/docs/resource/zh-CN/mini-game/develop/guide/game-engine/rd-to-SCgame/unity-game-access/install-connect/sc_access_guide
- Unity 包体格式更新：https://developer.open-douyin.com/docs/resource/zh-CN/mini-game/develop/guide/game-engine/rd-to-SCgame/unity-game-access/install-connect/unity-new
- 安装 TTSDK/BGDT：https://developer.open-douyin.com/docs/resource/zh-CN/mini-game/develop/guide/game-engine/rd-to-SCgame/unity-game-access/install-connect/install-sdk
- 目录说明与缓存策略：https://developer.open-douyin.com/docs/resource/zh-CN/mini-game/develop/guide/game-engine/rd-to-SCgame/unity-game-access/install-connect/sc_path_and_cache
- Unity C# SDK：https://developer.open-douyin.com/docs/resource/zh-CN/mini-game/develop/guide/game-engine/rd-to-SCgame/unity-game-access/sc_stark_sdk
- WebGL 方案兼容性：https://developer.open-douyin.com/docs/resource/zh-CN/mini-game/develop/guide/game-engine/rd-to-SCgame/open-capacity/overview-and-compatibility/sc_webgl_compatibility
- 发布文档：https://developer.open-douyin.com/docs/resource/zh-CN/mini-game/develop/guide/game-engine/rd-to-SCgame/unity-game-access/sc_publish
- Wasm 分包工具：https://developer.open-douyin.com/docs/resource/zh-CN/mini-game/develop/guide/game-engine/rd-to-SCgame/open-capacity/performance-optimization/start-up/code-upload/sc_webgl_split
- FAQ：https://developer.open-douyin.com/docs/resource/zh-CN/mini-game/develop/guide/game-engine/rd-to-SCgame/unity-game-access/install-connect/sc_faq

### B.3 4399 小游戏

- SDK 文档总入口：https://docs.open.17m3.com/v2/
- 介绍：https://docs.open.17m3.com/v2/client/4399minigame/introduction.html
- 准备工作（域名白名单 / AppID / Security Key）：https://docs.open.17m3.com/v2/client/4399minigame/groundwork.html
- 初始化：https://docs.open.17m3.com/v2/client/4399minigame/init.html
- 实例属性与方法：https://docs.open.17m3.com/v2/client/4399minigame/instance.html
- 登录：https://docs.open.17m3.com/v2/client/4399minigame/login.html
- 支付：https://docs.open.17m3.com/v2/client/4399minigame/pay.html
- 广告（激励视频）：https://docs.open.17m3.com/v2/client/4399minigame/ad.html
- 分享：https://docs.open.17m3.com/v2/client/4399minigame/share.html
- 上报角色信息：https://docs.open.17m3.com/v2/client/4399minigame/uploadRoleInfo.html
- 数据统计：https://docs.open.17m3.com/v2/client/4399minigame/analytics.html
- 更新日志（SDK 版本）：https://docs.open.17m3.com/v2/client/4399minigame/changelog.html
- 服务端登录验证：https://docs.open.17m3.com/v2/server/logincheck.html
- 服务端支付回调：https://docs.open.17m3.com/v2/server/paynotify.html
- 4399 小游戏开发者文档（转换/调试/发布，intro 里指定；抓取被限流）：https://mga.5054399.net/docs/developer/
- 4399 游戏盒小游戏开发者文档（boxmini，`gamebox.*` 运行时 API）：https://open.4399.cn/docs/
- 4399 开放平台：https://open.4399.cn/ （管理中心 > 4399 小程序 > 游戏列表 > 管理）
- Unity 接入 Skill 说明：https://docs.open.17m3.com/v2/skills/unity.html
- 小游戏接入 Skill 说明（含 4399 小游戏 JS-SDK）：https://docs.open.17m3.com/v2/skills/minigame.html



---

## 附录 C：4399 小游戏 API 速查

### C.1 客户端（DHMiniSDK 2.0.x）

| 能力 | 调用 | 关键参数/返回 |
|---|---|---|
| 初始化 | `new DHMiniSDK(options)` | `requests.{login,pay,log,errorLog}`、`gameAppId`、`appId`、`appVersion`、`packageName`、`channel`、`mainChannel`、`secondChannel`、`heartbeatEnable` |
| 登录 | `sdkInstance.login({success,fail,complete})` | `code===0` → `data.{accountId,accountName,accountView,region,loginType,loginTimestamp,expireTimestamp,token,sign,userExtraInfo.{openId,code}}` |
| 快捷取值 | `getAccountId() / getOpenId() / getToken() / getCode() / isRegister()` | 未登录返回空 / false |
| 用户信息（选接） | `getUserInfo()` | 4399 用户信息 |
| 支付 | `sdkInstance.pay(options)` | `itemId,itemName,itemPrice(分),rate,areaId,areaName,roleId,roleName,roleLevel,itemNum,currency,memo,remark`；`success` 不代表发货 |
| 激励视频 | `sdkInstance.createRewardedVideoAd({adPlatform:"4399",adPosition,onLoad,onClose,onComplete,onError})` | 返回实例 `load/show/destroy`；全局单例；低版本返回 `undefined`；`onComplete` 发奖 |
| 分享 | `sdkInstance.share({success,fail,complete})` | 无参数 |
| 角色上报 | `sdkInstance.uploadRoleInfo(params, callback)` | `type`: `LOGIN_GAME` / `CREATE_ROLE` / `LEVEL_UP` / `PAY_SUCCESS`；`areaId,areaName,roleId,roleName,roleLevel` 必填 |
| 事件上报 | `sdkInstance.trackEvent(...)` | 行为日志/事件 |
| 弹窗 | `sdkInstance.modal.message(msg)` | 支付/广告失败兜底提示 |

### C.2 实例属性

| 属性 | 说明 |
|---|---|
| `version` / `libVersion` | SDK 版本 / 基础库版本 |
| `system` | 等价 `gamebox.getSystemInfoSync()`；`system.platform` 设备类型 |
| `deviceId` | **随机串 + 缓存，非真实设备号** |
| `deviceOS` | `minigame_android` / `minigame_ios` |
| `launchOptions` | 启动参数，等价 `gamebox.getLaunchOptionsSync()` |
| `gameAppId` / `appId` / `appVersion` / `packageName` | 4399 侧 AppID / SDK 平台侧 AppID / 版本 / 包名 |
| `channel` / `mainChannel` / `secondChannel` | 渠道 ID / 主渠道 / 次渠道（默认 3556 / 101446 / 101447） |
| `userInfo` | 登录后可用：`accountId, accountName, accountView, region, loginType, loginTimestamp, expireTimestamp, token, sign, userExtraInfo.{openId,code}` |

### C.3 服务端

| 能力 | 接口/规则 |
|---|---|
| 登录验证 | `POST https://<登录域名>/Wbsrv/Check_Login_DH_V2.aspx`，`application/x-www-form-urlencoded`；参数 `appId, accountId, token, timestamp(秒, 30 分钟内), sign`；成功 `resultCode == 10000`，`datum` 返回账号信息 |
| 登录验证失败 | `resultCode != 10000`（如 `11042 Signature error`） |
| 支付回调（游戏服提供） | JSON：`accountId, areaId, orderId, orderTimestamp, orderPrice(分), channelId, itemId, itemName, memo, remark, region, currency, sandbox, sign, itemNum, couponPrice, payPrice, gameMoney` |
| 支付回调签名 | `MD5(accountId + areaId + orderPrice + orderId + orderTimestamp + itemId + channelId + appkey)`，`appkey` 与登录同一把，只在服务端 |
| 支付回调应答 | `{"status":"ok"}`；`repeat` 视为成功；`paramerror`/`othererror` 会重推 |

### C.4 4399 关键限制

- SDK 2.0.0 起步，当前最新 **2.0.1（2026-11-25）**；接入方不得只覆盖文件升级。
- `game.js` 中必须**最先**执行 `new DHMiniSDK`。
- 4 个 `requests` 域名必须加入 4399 后台「域名白名单（request 合法域名）」，且按发行主体区分，不可混用。
- 无 `logout`、无 `checkSession`；`deviceId` 非真实设备号。
- 支付、广告（激励视频）、分享均为“登录后可用”；低版本基础库会弹升级提示或返回 `undefined`。
- 能力不支持时 2.0.1 起返回 `unsupported`，需游戏侧兜底。
- 包体/分包上限：文档未给出（Step 0 确认，见 4.4.10）。


---

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
