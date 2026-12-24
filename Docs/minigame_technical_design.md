# 多平台小游戏客户端技术实现文档（无服务器版）

> 对应总计划：[minigame_plan.md](./minigame_plan.md)
> 状态：可执行技术设计
> 日期：2026-12-24（原 2026-12-15；本次新增 4399 小游戏）
> 进度：[minigame_progress.md](./minigame_progress.md)
> 适用工程：`unity-framework`，Unity 2022.3.62f3c1（中国版）
> 目标平台：微信小游戏、抖音小游戏、TapTap 小游戏、4399 小游戏（DHMiniSDK 2.0.1）
> 本期范围：**只做客户端；不接真实游戏服务端；不做 code2Session、openid、支付、广告、排行榜、云存档、真实 SmartFox 连接。**
> 4399 例外：`game.js` 注入 `DHMiniSDK`、`__DH_SDK__` 桥接属本期必做（架构已落，见 4.5）。**当前口径：只做架构，不做实际对接**——`login` 探测/`uploadRoleInfo` 的 API 已备齐但不接玩家流程、不做真机联调、不接支付/广告/分享。进度见 [minigame_progress.md](./minigame_progress.md)。

---

## 0. 结论与边界

### 0.1 本期要做什么

- 四个平台（微信/抖音/TapTap/4399）都能构建、启动、进入连连看主界面。
- 四个平台都能真实调用平台登录 SDK，拿到短时效凭据（微信/抖音/TapTap 拿 code；4399 拿 `openId/token/sign` 并服务端验签），用于验证 SDK 链路。
- 账号、会话、玩家数据、PushInit 全部走本地 Mock，不依赖服务端。
- 建立平台抽象、MiniGameBridge、登录状态机、构建隔离，为后续接真实服务端留好接口。
- 编辑器下可以完整跑通“启动 → 登录 → 进入游戏 → 退出登录 → 再登录”。

### 0.2 本期不做什么

- 不做 `jscode2session` / `code2Session` / `checkSessionKey`。
- 不保存 openid / unionid / session_key / sessionKey。
- 不做真实账号绑定、跨端互通、游客升级、防沉迷服务端校验。
- 不连接 SmartFox，不做真实 TCP/WebSocket 业务通信。
- 不做支付、广告、分享、TapTap 云存档/排行榜、抖音视频锚点/直播。
- 不做 4399 的支付回调/广告发奖联调（但 `uploadRoleInfo` / 心跳 / `login` 探测要做，见 4.5、15.5）。
- 不做 CDN 热更；资源先打进包内或使用本地开发服务器。
- 不做服务端审核/合规接口。

### 0.3 关键设计决策

| 决策 | 内容 | 原因 |
|---|---|---|
| 登录后端可替换 | `IAuthBackend` + `MockAuthBackend` | 现在不接服务端，后续替换为 `RemoteAuthBackend` 不动 UI/状态机 |
| 平台登录只探测 | 调真实平台 SDK 拿 code，但不兑换、不持久化 | 验证平台 SDK 可用；避免无服务端时伪造身份 |
| 本地身份 | `PlayerPrefs` 生成一次 `local_uid` | 无服务端时仍能区分本地玩家；卸载即丢失，可接受 |
| 网络 Mock | `INetworkTransport` + `MockNetworkTransport` | 不连 SmartFox；保留接口，后续换真实实现 |
| PushInit Mock | 复用 `Loading/MockServer.lua` | 现有工程已有单机模拟数据链路 |
| 构建隔离 | 四平台不同 Package 集合 | TapTap 插件不能与 wx SDK/minihost 共存；4399 只能用 base |
| 业务零平台宏 | 平台宏只在 Platform 层 | 避免 `UNITY_WEBGL` 被当成微信 |

### 0.4 重要警告

- 本期登录**不是生产登录**：没有服务端校验，`local_uid` 可被本地篡改。
- 平台 code 只用于探测，**禁止写入日志、PlayerPrefs、文件、埋点**。
- 正式上线前必须实现 `RemoteAuthBackend`，否则无法做账号、防沉迷、支付、跨端。
- 无服务端时资源打进包内，包体必须控制在平台限制内；超限时再做 CDN。

---

## 1. 现有工程约束

### 1.1 启动链路

```
launcher.unity
  → ApplicationLaunch.Awake
    → GameEntry.Init()
      → SDKManager.Initialize()
    → GameEntry.Resource.Initialize(OnResourcesInitialized)
    → InitGame()
      → GameEntry.Lua.Initialize()
      → GameEntry.Lua.StartGame()
        → GameMain.Start()
          → LuaEntry:Init()
          → AppStartupLoading:Startup()
            → Permission → CheckResVersion → DownloadManifest → LoadDataTable
            → GetServerList → ConnectGame → Login → PushInit
            → LoadScene → EnterGame
```

关键文件：

- `Assets/Main/Scripts/Application/ApplicationLaunch.cs:150`：资源初始化。
- `Assets/Main/Scripts/Application/ApplicationLaunch.cs:314`：`GameEntry.Lua.StartGame()`。
- `Assets/Main/Scripts/XLua/XLuaManager.cs:198`：Lua 启动入口。
- `Assets/Main/LuaScripts/GameMain.lua`：Lua 主入口。
- `Assets/Main/LuaScripts/Loading/AppStartupLoading.lua:74`：十个加载状态注册。
- `Assets/Main/LuaScripts/Loading/AppStartupLoading.lua:338`：当前简化版 `LoginState`。
- `Assets/Main/LuaScripts/Loading/AppStartupLoading.lua:380`：`PushInitState`，已有 MockServer 分支。
- `Assets/Main/LuaScripts/Loading/MockServer.lua`：本地模拟 push_init。

### 1.2 当前平台/SDK 结构

- `GameEntry.Sdk` 持有 `SDKManager`。
- `SDKManager.Initialize` 按 `UNITY_EDITOR/UNITY_ANDROID/UNITY_IOS/UNITY_WEBGL/UNITY_STANDALONE` 择一注入 `Platform*`。
- `IPlatformNative` 是 13 个成员的 God Interface。
- `PlatformWebGL` 把 `UNITY_WEBGL` 等同于微信，内部硬编码 `wx_*`。
- `LoginMessage` 是原生登录组包，WebGL 落到 `platform=2/pf=Store`，没有平台身份。
- `NetworkManager` / `WebSocketNetProxy` 是 SmartFox 传输，WebGL 分支未真正完成 SFS 帧解析。
- `PostEventLog.cs:650`、`QueuedThread.cs:38` 直接 `new Thread`；WebGL 不可用。
- `ResourceManager`、`LocalizationManager`、`UploadImageManager`、`DynamicResourceManager` 有 `System.IO.File/Directory`；WebGL 不可依赖。
- `Assets/Editor/WeChatMiniGameBuilder.cs` 是假的微信转换器；`Assets/WebGLTemplates/WeChatMiniGame/` 是手写模板；都要废弃。

### 1.3 必须绕开的现有逻辑

| 现有逻辑 | 本期处理 |
|---|---|
| `LoginMessage` 发送真实登录 | 不调用；由 `AuthService` + `MockAuthBackend` 替代 |
| `NetworkManager.Connect` 连 SmartFox | 不调用；`ConnectGameState` 用 `MockNetworkTransport` |
| `AppStartupLoading.LoginState` 等 `GameOnConnectOK` | 改为等 `AuthService` 回调 |
| `PushInitState` 依赖 `App.IsDebug() or not Network` | 改为 `SDKManager.IsMockBackend()` 或 `MOCK_BACKEND` |
| `PlatformWebGL` 的 `wx_*` | 拆成平台 Runtime；业务不直接调用 |
| `UNITY_WEBGL` 判断平台 | 改用 `WECHAT_MINIGAME/DOUYIN_MINIGAME/TAPTAP_MINIGAME` |

### 1.4 平台硬约束（本期相关）

- **TapTap 插件不能与 wx SDK、minihost SDK 共存**，必须构建隔离。
- **抖音新包体格式**：TTSDK 6.6.3+；旧 zip 不再维护；产物是目录；低版本抖音 <35.0.0 不兼容。
- 微信：不支持多线程、LuaJIT、Wwise、`System.IO.File`、原生 Socket；首包包内总上限 20MB。
- 抖音：WebGL/WASM 方案；首包 <100MB；不支持多线程/原生插件/`System.Net`。
- TapTap：首包压缩 <60MB；`wasm.br` >6MB 建议分包、>10MB 必须分包；不支持多线程/原生插件/`System.Net`。

---

## 2. 总体架构

### 2.1 分层

```
业务层（Lua / C# 玩法）
        │ 只依赖 GameEntry.Sdk 的稳定门面
        ▼
PlatformServices（组合根）
  ├─ IPlatformRuntime        平台初始化/设备/生命周期
  ├─ IAuthProvider           平台登录探测（WX/DY/TapTap/Editor）
  ├─ IAuthBackend            身份兑换（本期 Mock，后续 Remote）
  ├─ IPrivacyProvider        隐私授权
  ├─ INetworkTransport       本期 Mock，后续 TCP/WS
  └─ IResourceProvider       本地/包内资源，后续 CDN
        │
        ▼
平台实现层（唯一允许 #if 的地方）
  ├─ WeChatMiniGameRuntime
  ├─ DouyinMiniGameRuntime
  ├─ TapTapMiniGameRuntime
  └─ EditorRuntime
```

### 2.2 模块职责

| 模块 | 职责 | 不做什么 |
|---|---|---|
| `PlatformKind` | 平台枚举与构建信息 | 不判断业务 |
| `PlatformServices` | 按构建目标装配 Runtime/Auth/Backend/Privacy/Network/Resource | 不写业务逻辑 |
| `IPlatformRuntime` | 初始化 SDK、设备信息、生命周期 | 不做登录兑换 |
| `IAuthProvider` | 调平台登录，拿 code | 不保存 code、不换 openid |
| `IAuthBackend` | 用凭证换本地/远程会话 | 本期只 Mock |
| `AuthService` | 登录状态机、超时、会话恢复、登出 | 不管 UI 布局 |
| `MiniGameBridge` | 没有 C# 封装的平台 API 桥 | 不替代官方 C# SDK |
| `MockNetworkTransport` | 假连接成功 | 不实现协议 |
| `LoginState`（Lua） | 启动状态机中的登录节点 | 不直接调 `wx/tt/tap` |
| `UILogin`（Lua） | 登录展示、重试、游客入口 | 不判断平台宏 |

### 2.3 运行时数据流

```
AppStartupLoading
  → LoginState
    → GameEntry.Sdk.Auth.Login(Auto)
      → PrivacyProvider.EnsureConsent
      → Runtime.Initialize
      → AuthProvider.Login
        → 平台 SDK 返回 code（只探测）
      → MockAuthBackend.Exchange
        → local_uid + local token
      → SessionStore.Save
    → OnLogin(session)
  → PushInitState
    → MockServer.SimulatePushInit()
  → LoadScene
  → EnterGame
    → LianLianManager + LianLianMain
```

---

## 3. 平台身份与构建 Profile

### 3.1 `PlatformKind`

```csharp
public enum PlatformKind
{
    Editor = 0,
    Android = 1,
    IOS = 2,
    WeChatMiniGame = 10,
    DouyinMiniGame = 11,
    TapTapMiniGame = 12,
    MiniGame4399 = 13,
}
```

### 3.2 `PlatformBuildInfo`

建议用 ScriptableObject 或构建时生成的资源：

```csharp
[Serializable]
public sealed class PlatformBuildInfo
{
    public PlatformKind kind;
    public string appId;          // 平台公开 AppID / ClientID
    public string appVersion;
    public string resVersion;
    public bool useMockBackend;   // 本期 true
    public bool showLoginUI;      // 平台包 true，Editor 可 false
    public bool usePlatformLogin; // true: 先探测平台登录；false: 直接游客
    public string clientForm;     // minigame / apk / ipa
    public string abVariant;      // wechat / douyin / taptap / 4399 / android
}

/// <summary>4399 独有构建信息（DSH: DHMiniSDK 无 Unity 包，全部参数走构建期注入 game.js）</summary>
[Serializable]
public sealed class MiniGame4399BuildInfo
{
    public string dhMiniSdkVersion;   // 如 2.0.1
    public string gameAppId;          // 4399 侧 AppID
    public string appId;              // SDK 开放平台侧 AppID
    public string packageName;        // 如 com.dianhun.abc
    public int channel = 3556;
    public int mainChannel = 101446;
    public int secondChannel = 101447;
    public bool heartbeatEnable = true;
    public string reqLogin;           // requests.login
    public string reqPay;             // requests.pay
    public string reqLog;             // requests.log
    public string reqErrorLog;        // requests.errorLog
}
```

### 3.3 构建宏

| 目标 | 宏 |
|---|---|
| 微信 | `UNITY_WEBGL;MINIGAME;WECHAT_MINIGAME;MOCK_BACKEND` |
| 抖音 | `UNITY_WEBGL;MINIGAME;DOUYIN_MINIGAME;MOCK_BACKEND` |
| TapTap | `UNITY_WEBGL;MINIGAME;TAPTAP_MINIGAME;MOCK_BACKEND` |
| 4399 | `UNITY_WEBGL;MINIGAME;MINIGAME_4399;MOCK_BACKEND` |
| Editor | `UNITY_EDITOR;MOCK_BACKEND` |

`MOCK_BACKEND` 只影响平台层/启动流程，不影响业务。

### 3.4 Package 集合隔离

TapTap 与 wx/minihost 冲突，抖音工具链也与其他 WebGL 后处理器冲突。构建必须使用不同 Package 集合：

```
Packages/
  manifest.base.json
  manifest.wechat.json
  manifest.douyin.json
  manifest.taptap.json
  manifest.4399.json     # = base（DHMiniSDK 无 Unity 包依赖）
  manifest.json          # 构建时生成
```

规则：

- `manifest.base.json`：URP、TextMeshPro、Spine、DOTween、Odin、xLua 等公共依赖。
- `manifest.wechat.json`：`com.qq.weixin.minigame`。
- `manifest.douyin.json`：BGDT/TTSDK，TTSDK 6.6.3+。
- `manifest.taptap.json`：TapTap 小游戏插件，**不包含** wx SDK/minihost。
- `manifest.4399.json`：与 `manifest.base.json` 等价，不包含任何小游戏 Unity 包；4399 的 SDK 以 JS 文件形式放在产物里，不进 Unity 包。
- 构建脚本先合并 base + target，写入 `Packages/manifest.json`，删除 `Library` 与 `packages-lock.json`，再启动 Editor/批处理。
- 构建前校验：目标为 TapTap 时，若检测到 `com.qq.weixin.minigame` 直接失败；目标为 4399 时，若检测到任一平台小游戏包直接失败。

---

## 4. 平台运行时适配

### 4.1 `IPlatformRuntime`

```csharp
public interface IPlatformRuntime
{
    PlatformKind Kind { get; }
    bool IsAvailable { get; }

    void Initialize(Action<PlatformInitResult> callback);
    PlatformDeviceInfo GetDeviceInfo();
    void AddLifecycleListener(IPlatformLifecycleListener listener);
    void RemoveLifecycleListener(IPlatformLifecycleListener listener);
}
```

`PlatformInitResult`：

```csharp
public sealed class PlatformInitResult
{
    public bool ok;
    public string errorCode;
    public string errorMessage;
}
```

### 4.2 WeChatMiniGameRuntime

职责：

- 调 `WX.InitSDK`，回调完成后再允许登录。
- 提供 `CanIUse("login")` 能力检查。
- 设备信息优先用 WX SDK 的 `GetSystemInfoSync`/`GetWindowInfo`；取不到再用 `SystemInfo`。
- 生命周期通过 JS bridge 监听 `wx.onShow/onHide/onMemoryWarning`；如果 WX C# 封装可用则优先封装。

初始化伪代码：

```csharp
WX.InitSDK(code =>
{
    var ok = code == 0;
    callback(new PlatformInitResult { ok = ok, errorCode = ok ? "" : "WX_INIT_FAILED" });
});
```

注意：

- `WX.InitSDK` 只初始化 SDK，不做登录。
- 不要在 `GameEntry.Init` 阶段调用登录；登录放到隐私授权之后。
- `WX.Login` 的 code 只交给 `AuthService`，不落盘。

### 4.3 DouyinMiniGameRuntime

职责：

- 通过 TTSDK/BGDT 初始化抖音小游戏 SDK。
- 调抖音登录（`tt.login` 或 TTSDK 封装），拿 code。
- 设备/生命周期/隐私优先用 TTSDK 封装。
- 构建产物必须是 TTSDK 6.6.3+ 的新包体格式目录。

适配原则：

- TTSDK C# API 名称以工程内实际版本为准；用 `DouyinSdk` 包装类隔离，业务不直接引用 TTSDK 类型。
- 若 TTSDK 没有 C# 登录封装，走 `MiniGameBridge` 调 `tt.login`。
- 初始化失败时 `AuthProvider` 回退游客，但 UI 要显示“平台登录不可用”。

### 4.4 TapTapMiniGameRuntime

职责：

- 使用 `TapTapMiniGame` 命名空间。
- 初始化：确认 TapTap SDK 可用；登录：`Tap.Login(LoginOption)`；会话：`Tap.CheckSession(CheckSessionOption)`。
- 文件系统：`Tap.GetFileSystemManager()`。
- 隐私/生命周期/安全区：官方未提供 C# 封装的，走 `.jslib` 桥接 `tap.*`。

注意：

- TapTap 插件与 wx/minihost 冲突，构建前必须卸载。
- `Tap.Login` 的 code 只探测，不兑换。
- 不使用 `Tap.RequestPaymentGameItem` 等本期范围外 API。

### 4.5 MiniGame4399Runtime

> 已落地（2026-12-24）：实现类为 `Assets/Main/Scripts/Framework/SDKManager/PlatformMiniGame4399.cs`（`IPlatformNative` 实现，宏 `UNITY_WEBGL && MINIGAME_4399`），由 `SDKManager.Initialize` 注入、`SDKManager.OnUpdate` 每帧调 `Tick()` 轮询响应。下文 `MiniGame4399Runtime` 为设计时的抽象名，落点沿用工程现有 `Platform*` 约定，不再新建 `Runtime/` 目录。

4399 的 SDK 不在 Unity 里初始化，而是在产物入口 `game.js` 中先于 Unity 执行。因此 Runtime 的职责是“探测句柄 + 走 jslib 调 JS”。

职责：

- `Initialize`：不调任何 SDK 初始化；只探测 `window.__DH_SDK__` 是否存在，读 `sdkInstance.version` / `libVersion` 写入 `BuildInfo` 与日志。
- 句柄缺失 / 版本与 `dhMiniSdkVersion` 不一致 → 直接失败（不允许静默游客，否则埋点与心跳全丢）。
- `GetDeviceInfo`：读 `sdkInstance.system`（等价 `gamebox.getSystemInfoSync()`）、`deviceOS`、`platform`；**不要用 `deviceId` 做唯一键**（随机串+缓存）。
- 生命周期：`gamebox.onShow/onHide` 经 jslib 转发到 `IPlatformLifecycleListener`；拿不到时用 `launchOptions` + 轮询兜底并在日志标 `LIFECYCLE_DEGRADED`。
- 能力调用统一走 jslib：`dh_call(seq, method, payloadJson)`，JS 侧 `window.__DH_SDK__[method](...)` 把结果按 `seq` 回传。

jslib 约定（`Assets/Plugins/WebGL/MiniGame4399JsLib.jslib`，已落地）：

```c
dh_available()                      // window.__DH_SDK__ 是否存在（1/0）
dh_get_version()                    // "2.0.1|基础库版本"
dh_get_system_info(key)             // deviceOS / deviceId / appVersion / appId / gameAppId / packageName / system
dh_call(seq, method, payloadJson)   // 调 sdkInstance[method](payload)，success/fail 由 jslib 接管并连同 seq 入队
dh_poll()                           // 取一条响应 JSON（空队列返回 ""），C# 每帧最多取 8 条
dh_register_lifecycle()             // 绑 gamebox.onShow/onHide，事件以 seq=0 + event 字段入队
```

响应通道选**队列 + 轮询**而不是 `SendMessage`：现工程的 `SendMessage("SDKManager", ...)` 写法依赖场景里存在同名 GameObject（当前并不存在，wx 链路正因此断链），轮询不依赖任何 GameObject，也不受主线程命名影响。`dh_poll` 复用同一块 HEAP 内存（只增不缩），避免每帧轮询 malloc 泄漏。

注意：

- 这是新增的独立 jslib，**不要**在 `WeChatJsLib.jslib` 里复用 `wx.*` 代码。
- 4399 无 `logout`、无 `checkSession`：登出只清本地会话；会话过期按 `expireTimestamp` 判断后重新 `login`。
- 4399 文档要求 `login` 成功后才展示选服/开始游戏，与现有状态机顺序一致，不要提前进入选服。
- `pay/share/createRewardedVideoAd` 低版本行为不同（弹升级提示或返回 `undefined`），Runtime 层统一判空并转成 `PLATFORM_UNSUPPORTED`。
- **凭据不落日志**：`token / sign / userExtraInfo.code` 只保存在 `PlatformMiniGame4399` 私有字段里；`SDKManager.HandleEvent` 会把回调 JSON 整体打日志，所以 `onSignInCallback` 只回 `uid/displayName/accountId/region/expireTimestamp`，不回任何凭据。后续服务端验签由 `PlatformMiniGame4399` 内部取用（`_token/_sign/_payCode`）。
- 已实现：`login` 探测、`uploadRoleInfo`（四个 `type`）、`trackEvent`、`pay` 透传、设备/版本信息；未接：激励视频与分享（接口留白）。

### 4.6 EditorRuntime

- `Initialize` 立即成功。
- `AuthProvider` 返回 `EditorMock` code（例如 `"editor_mock_code"`），不持久化。
- 用于编辑器完整跑通登录/会话/进入游戏。
- 不模拟网络延迟；可选 100ms 延迟验证 loading UI。

---

## 5. 登录与会话（Mock）

### 5.1 接口

```csharp
public enum AuthProviderKind
{
    Guest = 0,
    WeChat = 1,
    Douyin = 2,
    TapTap = 3,
    EditorMock = 4,
}

public sealed class AuthCredential
{
    public AuthProviderKind provider;
    public string code;        // 只存在内存，兑换后置空
    public long issuedAtUnix;
    public string rawJson;     // 可选，不落盘
}

public sealed class AuthSession
{
    public string uid;
    public string displayName;
    public string token;
    public long expireAtUnix;
    public bool isGuest;
    public AuthProviderKind provider;
    public string clientForm;
}
```

```csharp
public interface IAuthProvider
{
    AuthProviderKind Kind { get; }
    bool SupportsSilentLogin { get; }
    bool RequiresUserGesture { get; }

    void Login(Action<PlatformAuthResult> callback);
    void CheckSession(Action<bool> callback);
    void Logout();
}

public interface IAuthBackend
{
    void Exchange(AuthCredential credential, Action<AuthExchangeResult> callback);
}
```

`PlatformAuthResult`/`AuthExchangeResult` 至少包含：

```csharp
public sealed class PlatformAuthResult
{
    public bool ok;
    public AuthCredential credential;
    public string errorCode;
    public string errorMessage;
}

public sealed class AuthExchangeResult
{
    public bool ok;
    public AuthSession session;
    public string errorCode;
    public string errorMessage;
}
```

### 5.2 `MockAuthBackend`

行为：

1. 从 `PlayerPrefs` 读取 `minigame.local.uid`；没有则生成 `local_<16 hex>` 并写入。
2. `displayName`：游客为“本地玩家”，平台探测成功为“微信玩家/抖音玩家/TapTap玩家”（仅展示，不代表真实身份）。
3. `token`：`Guid.NewGuid().ToString("N")`。
4. `expireAtUnix`：当前时间 + 7 天。
5. `clientForm`：来自 `PlatformBuildInfo`。
6. **不保存 code**；兑换后将 `credential.code` 置空。

伪代码：

```csharp
var uid = PlayerPrefs.GetString("minigame.local.uid", "");
if (string.IsNullOrEmpty(uid))
{
    uid = "local_" + Guid.NewGuid().ToString("N").Substring(0, 16);
    PlayerPrefs.SetString("minigame.local.uid", uid);
    PlayerPrefs.Save();
}

var session = new AuthSession
{
    uid = uid,
    displayName = BuildDisplayName(credential.provider),
    token = Guid.NewGuid().ToString("N"),
    expireAtUnix = DateTimeOffset.UtcNow.AddDays(7).ToUnixTimeSeconds(),
    isGuest = credential.provider == AuthProviderKind.Guest,
    provider = credential.provider,
    clientForm = buildInfo.clientForm,
};
```

### 5.3 `AuthService`

职责：

- 选择 provider：`Auto` / `PlatformProbe` / `Guest` / `Manual`。
- 先隐私授权，再初始化 runtime，再登录。
- 超时、取消、错误码。
- 会话恢复/保存/清除。
- 主线程回调；不创建线程。

接口：

```csharp
public sealed class AuthService
{
    public AuthSession Current { get; }
    public bool IsLoggedIn { get; }

    public void Initialize(PlatformServices services);
    public void Restore(Action<AuthResult> callback);
    public void Login(AuthLoginMode mode, Action<AuthResult> callback);
    public void Logout();
    public void Update(float deltaTime);
}
```

`AuthLoginMode`：

| 模式 | 行为 | 使用场景 |
|---|---|---|
| `Auto` | 平台支持静默登录则探测；否则回退游客 | 微信/抖音 |
| `PlatformProbe` | 必须调平台登录；失败回退游客 | 调试平台 SDK |
| `Manual` | 等用户点击后调平台登录 | TapTap |
| `Guest` | 不调平台，直接本地游客 | 编辑器/平台不可用 |

状态机：

```
Idle
 → PrivacyChecking
 → RuntimeInitializing
 → ProviderLoggingIn
 → BackendExchanging
 → Authenticated
 → Failed
```

超时：

- 隐私授权：30s。
- runtime 初始化：5s。
- 平台登录：15s（TapTap 用户手势等待不计入，点击后 15s）。
- Mock 兑换：1s。

### 5.4 会话存储

- Key：`minigame.auth.session.v1`。
- 格式：JSON（`JsonUtility` 或 LitJson）。
- 字段：uid、displayName、token、expireAtUnix、isGuest、provider、clientForm。
- 不存 code、openid、session_key。
- 启动时 `Restore()`：解析、校验过期、校验 `clientForm`；失败则清除。
- 登出：清除 key + `PlayerPrefs.Save()` + 重置 `AuthService.Current`。
- Editor 下可用 `minigame.auth.clear` 菜单/调试按钮清空。

### 5.5 平台登录探测细节

| 平台 | 调用 | 成功 | 失败 |
|---|---|---|---|
| 微信 | `WX.Login` | 拿 code，交给 `MockAuthBackend` | 回退游客；记录 `WX_LOGIN_FAILED` |
| 抖音 | TTSDK/`tt.login` | 拿 code，交给 `MockAuthBackend` | 回退游客；记录 `DY_LOGIN_FAILED` |
| TapTap | `Tap.Login` | 拿 code，交给 `MockAuthBackend` | 用户取消→游客；其他→错误 UI |
| 4399 | `sdkInstance.login` | 拿 `userExtraInfo.openId`+`token`+`sign`，交给 `MockAuthBackend`（正式走服务端验签） | 句柄缺失→直接失败；用户取消→游客；错误 UI 带 `code/message` |
| Editor | `EditorAuthProvider` | 固定 mock code | 不会失败 |

安全规则：

- code 只在内存存在，兑换后置空。
- 日志只打印 `provider`、`code.Length`、耗时；不打印 code 内容。
- 不把 code 写入 `PlayerPrefs`、文件、埋点、崩溃日志。
- 不做 `jscode2session`/`code2Session`；不产生 openid。
- 4399 额外禁止打印 `token` / `sign` / `userExtraInfo.code`（这三个都能换身份或下单）。

### 5.6 `RemoteAuthBackend`（预留，不实现）

```csharp
public sealed class RemoteAuthBackend : IAuthBackend
{
    public void Exchange(AuthCredential credential, Action<AuthExchangeResult> callback)
    {
        // 本期不实现。
        // 后续：POST /auth/platform/login
        // body: platform, appId, authCode, deviceId, clientVersion, resVersion
        // 服务端校验 code，返回 uid/token/serverList
        callback(AuthExchangeResult.Fail("SERVER_NOT_CONFIGURED"));
    }
}
```

替换点只有 `PlatformServices` 里 `new MockAuthBackend()` 改成 `new RemoteAuthBackend()`；UI、状态机、平台 Provider 不变。

---

## 6. MiniGameBridge

### 6.1 使用原则

- 官方有 C# 封装的 API 优先用官方封装：登录、广告、支付、分享、文件系统等。
- 没有 C# 封装的 `tap.*` / `wx.*` / `tt.*`，才走 `MiniGameBridge`。
- 业务层不直接写 `SendMessage`、不直接调 JS。

### 6.2 Host

新增一个 MonoBehaviour：

```csharp
public sealed class PlatformBridgeHost : MonoBehaviour
{
    public static PlatformBridgeHost Instance { get; private set; }

    private void Awake()
    {
        if (Instance != null) { Destroy(gameObject); return; }
        Instance = this;
        DontDestroyOnLoad(gameObject);
    }

    // JS → C# 唯一入口
    public void OnPlatformMessage(string json) { MiniGameBridge.Dispatch(json); }
}
```

- 在 `GameEntry.Init()` 或 `ApplicationLaunch` 里创建，保证早于任何平台调用。
- 名字固定，例如 `__PlatformBridge`。
- `SendMessage` 的目标必须是这个 GameObject 上的组件。

### 6.3 消息协议

```json
{
  "seq": 1,
  "api": "privacy.authorize",
  "ok": true,
  "payload": { },
  "error": { "code": "", "message": "" }
}
```

C# 侧：

```csharp
public static class MiniGameBridge
{
    public static void Dispatch(string json);
    public static void Call(string api, string payloadJson, Action<MiniGameResponse> callback, float timeoutSeconds);
    public static void Cancel(int seq);
    public static void Update(float deltaTime);
}
```

规则：

- `seq` 自增，`PendingRequest` 表按 seq 回调。
- 超时返回 `MINIGAME_TIMEOUT`。
- JS 侧统一 `mg_invoke(api, payloadJson, seq)`，内部按平台分派 `wx/tt/tap`。
- 二进制消息：MVP 用 base64；后续换 ArrayBuffer + 内存拷贝。禁止逐帧调用。

### 6.4 本期桥接范围

| 能力 | 方式 |
|---|---|
| 登录 | 官方 C# 封装优先；没有则 bridge |
| 隐私授权 | bridge（WX/TapTap/Douyin 原始 API） |
| 生命周期 | bridge（onShow/onHide/onMemoryWarning） |
| 安全区/菜单按钮 | bridge |
| 系统信息 | 官方封装优先，bridge 兜底 |
| 存储/文件 | 官方封装优先 |
| 网络 | 本期 Mock，不桥接 |

---

## 7. 启动流程改造

### 7.1 新状态表

保留现有十个状态，减少改动：

| 状态 | 本期行为 |
|---|---|
| Permission | 调 `PrivacyProvider.EnsureConsent`；拒绝则 `LoadingError` |
| CheckResVersion | 本地资源版本检查；无服务端时直接通过 |
| DownloadManifest | 本地/包内 manifest；无服务端时直接通过 |
| LoadDataTable | 保留现有本地表加载 |
| GetServerList | 返回一个本地服务器条目 `{ id=1, name="本地测试服" }` |
| ConnectGame | `MockNetworkTransport.Connect`，立即成功 |
| Login | `AuthService.Login(Auto)` |
| PushInit | `MockServer.SimulatePushInit()` |
| LoadScene | 保留 |
| EnterGame | 打开 `LianLianMain` / `LianLianDebug` |

### 7.2 `PermissionState`

```
OnEnter:
  GameEntry.Sdk.Privacy.EnsureConsent(result =>
    if result.ok -> Transition(CheckResVersion)
    else -> LoadingError(PRIVACY_DENIED)
  )
```

- 平台包必须真实调隐私 API；Editor 用 `MockPrivacyProvider` 自动同意。
- 隐私未同意前，不初始化会采集设备信息的 SDK。

### 7.3 `ConnectGameState`

```
OnEnter:
  GameEntry.Sdk.Network.Connect(result =>
    if result.ok -> Transition(Login)
    else -> LoadingError(NETWORK_MOCK_FAILED)
  )
```

- `MockNetworkTransport.Connect` 立即回调成功。
- 不调用 `NetworkManager.Connect`，不创建 socket。
- 保留 `EventId.GameOnConnectOK` 广播，兼容旧监听者。

### 7.4 `LoginState`

当前 `LoginState` 监听 `GameOnConnectOK` 是错的；改为 `AuthService`：

```
OnEnter:
  self._done = false
  GameEntry.Sdk.Auth.Login(AuthLoginMode.Auto, function(result)
    self._result = result
    self._done = true
  end)

OnUpdate:
  if self._done then
    if result.ok then
      AppStartupLoading:OnLogin(result.session)
      Transition(PushInit)
    else
      ShowLoginError(result)
      -- 允许重试/游客
    end
  end
  timeout 15s -> error
```

`OnLogin` 改为保存 `AuthSession`，不再依赖 `LoginMessage`。

### 7.5 `PushInitState`

当前判断：

```lua
if App.IsDebug() or not Network then
    MockServer.SimulatePushInit()
end
```

改为：

```lua
if GameEntry.Sdk.IsMockBackend() then
    MockServer.SimulatePushInit()
end
```

- `MOCK_BACKEND` 构建下 `IsMockBackend()` 为 true。
- 非 Mock 时等待真实 `PUSH_INIT_OK`（本期不会发生）。

### 7.6 `EnterGameState`

保持现有：

```lua
local LianLianManager = require "Game.LianLian.DataCenter.LianLianManager"
LianLianManager:GetInstance()
UIManager:GetInstance():OpenWindow(UIWindowNames.LianLianMain)
UIManager:GetInstance():OpenWindow(UIWindowNames.LianLianDebug)
self._loading:Shutdown()
```

- 本期不改玩法。
- 登录失败时不要进入此状态。

---

## 8. 登录 UI

### 8.1 文件

```
Assets/Main/LuaScripts/UI/Login/
  Config.lua
  UILoginView.lua
  UILoginCtrl.lua
Assets/Main/Prefabs/UI/Login/UILogin.prefab
```

注册：

- `Assets/Main/LuaScripts/Global/EnumType.lua` 的 `UIWindowNames.UILogin = "UILogin"`。
- `Assets/Main/LuaScripts/UI/Config/UIConfig.lua` 增加 `[UIWindowNames.UILogin] = "UI.Login.Config"`。

### 8.2 展示模型

`AuthService` 提供给 Lua 的展示数据：

```csharp
public sealed class AuthPresentation
{
    public string title;          // 平台名或“本地登录”
    public string subtitle;       // 状态文案
    public string primaryText;    // “开始游戏”/“TapTap 登录”
    public bool showGuestButton;
    public bool autoLogin;
    public bool showRetry;
}
```

Lua 不判断平台宏，只读展示数据。

### 8.3 行为

| 模式 | UI |
|---|---|
| 微信/抖音 Auto | 显示 loading，成功后自动进游戏；失败显示重试 + 游客 |
| TapTap Manual | 显示“TapTap 登录”按钮 + 游客；点击后调 `Tap.Login` |
| Editor Mock | 默认不显示 UI，直接进游戏；调试开关可显示 |
| 失败 | 显示错误码/文案 + 重试 + 游客 |

### 8.4 隐私

- 隐私弹窗优先用平台原生 API。
- 自定义隐私 UI 只在平台允许时使用。
- 拒绝隐私 → 不初始化平台 SDK 的设备能力，不进入游戏。

---

## 9. 资源、存储、生命周期

### 9.1 资源（无服务端）

- 本期不做 CDN 热更；资源打进包内。
- WeChat：首包放包内总上限 20MB；超出必须拆包/减资源，或后续接 CDN。
- 抖音：首包 <100MB；建议压缩；不开 Data CDN。
- TapTap：首包压缩 <60MB；`wasm.br` 控制在 10MB 内；必要时 Wasm 分包。
- `StreamingAssets` 放 AB；Addressable 默认输出到 `StreamingAssets`。
- 资源版本固定为 `PlatformBuildInfo.resVersion`；不做远程版本比较。
- 启动时只加载 Loading + 首屏；其余按需。

### 9.2 存储

- 会话：`PlayerPrefs` JSON，key `minigame.auth.session.v1`。
- 本地 UID：`PlayerPrefs`，key `minigame.local.uid`。
- 平台存储：
  - 微信：`WX.Storage*` 或 `PlayerPrefs`（WX SDK 会适配）。
  - 抖音：`tt.setStorageSync` / `PlayerPrefs`。
  - TapTap：`tap.setStorageSync` / `PlayerPrefs`。
- 不存 code、token 以外的敏感信息；token 仅本地演示用。
- WebGL 下禁止依赖 `System.IO.File`；必须走平台存储或 `PlayerPrefs`。

### 9.3 生命周期

- 平台 `onShow/onHide` 转发到 `IPlatformLifecycleListener`。
- `GameMain.OnApplicationPause`/`OnApplicationFocus` 继续由 `XLuaManager` 调用。
- `OnHide`：暂停计时器、保存会话、停止音频。
- `OnShow`：恢复音频、校时、可选刷新登录态（本期不刷新）。
- 内存警告：释放非必要资源、清空 UI 缓存、`Resources.UnloadUnusedAssets`（谨慎）。

### 9.4 安全区/屏幕

- 微信：`WX.GetWindowInfo`/`GetSystemInfoSync` 的 `safeArea`、胶囊按钮。
- 抖音：`tt.getSystemInfoSync` / 菜单按钮。
- TapTap：`tap.getSystemInfoSync` / `tap.getMenuButtonBoundingClientRect`。
- 统一成 `PlatformSafeArea { left, top, right, bottom }` 给 UI 层。
- 不修改现有 CanvasScaler 基准；UI 层用安全区偏移。

---

## 10. 网络（Mock）

### 10.1 接口

```csharp
public interface INetworkTransport
{
    bool IsConnected { get; }
    void Connect(Action<NetworkResult> callback);
    void Disconnect();
    void Send(byte[] data, int length);
    event Action<byte[]> OnMessage;
    void Update(float deltaTime);
}
```

### 10.2 `MockNetworkTransport`

- `Connect`：立即 `callback(NetworkResult.Ok)`；不创建 socket。
- `Send`：记录日志（长度），不发送。
- `OnMessage`：不触发。
- `Update`：空。
- 保留 `INetworkTransport`，后续替换为 `SfsWebSocketTransport`/`SfsTcpTransport`。

### 10.3 `ConnectGameState`

- 调 `GameEntry.Sdk.Network.Connect`。
- 成功后广播 `EventId.GameOnConnectOK`，兼容旧代码。
- 失败进入 `LoadingError`。

### 10.4 本期不做

- 不实现 SFS 帧解析。
- 不连接 SmartFox。
- 不处理断线重连/心跳/跨服。
- 不调用 `LoginMessage`。

---

## 11. 错误码与日志

### 11.1 错误码

| 错误码 | 含义 | 处理 |
|---|---|---|
| `PRIVACY_DENIED` | 用户拒绝隐私授权 | 提示后退出/重试 |
| `PLATFORM_INIT_FAILED` | 平台 SDK 初始化失败 | 回退游客/重试 |
| `PLATFORM_LOGIN_CANCELED` | 用户取消登录 | 回退游客 |
| `PLATFORM_LOGIN_TIMEOUT` | 平台登录超时 | 重试/游客 |
| `PLATFORM_LOGIN_FAILED` | 平台登录失败 | 重试/游客 |
| `AUTH_BACKEND_FAILED` | Mock/远程兑换失败 | 重试 |
| `SESSION_EXPIRED` | 本地会话过期 | 重新登录 |
| `NETWORK_MOCK_FAILED` | Mock 连接失败 | 重试 |
| `MINIGAME_BRIDGE_MISSING` | JS 桥未就绪 | 记录并回退 |
| `MINIGAME_TIMEOUT` | 桥调用超时 | 重试/回退 |

### 11.2 日志规则

- 允许：平台、provider、耗时、错误码、code 长度。
- 禁止：code 内容、token 内容、session_key、AppSecret、UserInfo 原文。
- 崩溃日志上报前脱敏。
- `MOCK_BACKEND` 日志明确标记 `[MOCK]`，避免误判为真实登录。

---

## 12. 构建与产物

### 12.1 构建 Profile

| 字段 | 微信 | 抖音 | TapTap | 4399 |
|---|---|---|---|---|
| BuildTarget | WebGL | WebGL | WebGL | WebGL |
| define | `WECHAT_MINIGAME;MINIGAME;MOCK_BACKEND` | `DOUYIN_MINIGAME;MINIGAME;MOCK_BACKEND` | `TAPTAP_MINIGAME;MINIGAME;MOCK_BACKEND` | `MINIGAME_4399;MINIGAME;MOCK_BACKEND` |
| AppID | 微信小游戏 AppID | 抖音 AppID | TapTap ClientID | `gameAppId` + `appId`（SDK 平台侧） |
| 资源 | 包内/开发服务器 | 包内（不开 Data CDN） | 包内 | 包内（上限 Step 0 确认） |
| 产物 | `minigame/` + `webgl/` | 新格式目录 | `game.zip` / `game_wasm_split.zip` | 目录（`game.js` 已注入 SDK） |
| 分包 | 可选 WASM 分包 | 可选 Wasm 分包 | 可选 Wasm 分包 | Step 0 确认 |

### 12.2 微信构建

1. 切 Package 集合到 `manifest.wechat.json`，清理 Library。
2. 设置 `WECHAT_MINIGAME;MINIGAME;MOCK_BACKEND`。
3. Build WebGL（只勾 Loading 场景）。
4. 菜单 `微信小游戏 → 转换小游戏`：
   - AppID；
   - 资源 CDN（无服务端时用本地开发服务器或包内）；
   - 首包加载方式：包内（总上限 20MB）；
   - 方向、项目名、预下载等。
5. 产物 `minigame/` + `webgl/`。
6. 微信开发者工具导入 `minigame/`，预览扫码。
7. 验收：`WX.InitSDK` 成功、`WX.Login` 返回 code、进入主界面。

### 12.3 抖音构建

1. 切 Package 集合到 `manifest.douyin.json`，安装 BGDT/TTSDK 6.6.3+。
2. 设置 `DOUYIN_MINIGAME;MINIGAME;MOCK_BACKEND`。
3. Build WebGL。
4. `ByteGame → TTSDKTools → Build Tool`：
   - 取消勾选“采用旧格式打包”；
   - 生成新格式目录；
   - 开启压缩；
   - 性能模式开启。
5. 产物：`game.json`、`project.config.json` 与产物同目录。
6. 开发者工具 4.4.3+、基础库 3.77.0.0+、客户端 35.0.0+ 验证。
7. 验收：TTSDK 初始化、`tt.login` 返回 code、进入主界面；低版本兜底页符合预期。

### 12.4 TapTap 构建

1. 切 Package 集合到 `manifest.taptap.json`，**卸载 wx SDK/minihost**。
2. 设置 `TAPTAP_MINIGAME;MINIGAME;MOCK_BACKEND`。
3. Build WebGL。
4. `TapTap 小游戏 → 构建`，生成 `game.zip` / `game_wasm_split.zip`。
5. 校验 ZIP 根目录、`game.js`、`game.json`、资源路径。
6. TapTap 开发者中心/Dev Test Tools 验证。
7. 验收：`Tap.Login` 返回 code、`Tap.CheckSession` 可用、进入主界面。

### 12.5 4399 构建

> 已落地：`Assets/Editor/PlatformBuild/MiniGame4399BuildInfo.cs`（BuildProfile ScriptableObject，菜单 `Create > MiniGame > 4399 Build Info`）、`MiniGame4399Builder.cs`（菜单 `Build/4399/1|2|3`：构建 WebGL / 注入 SDK / 校验产物）、`Templates/minigame4399.game.js.template`。构建步骤中的「调 4399 转换工具」目前手动执行，注入与校验已自动化。

1. 切 Package 集合到 `manifest.4399.json`（= base，无任何小游戏 Unity 包），清理 Library。
2. 设置 `MINIGAME_4399;MINIGAME;MOCK_BACKEND`。
3. Build WebGL（只勾 Loading 场景）。
4. 调 4399 转换工具（形态 Step 0 确认）得到基础工程；
5. `MiniGame4399Builder` 后处理：
   - 把 `Templates/minigame4399.game.js.template` 渲染后插到 `game.js` 顶部（占位符 `__DH_SDK_OPTIONS__` 用 `MiniGame4399BuildInfo` 替换）；
   - 拷贝 `dh-mini-sdk-for-4399-<version>.js` 到 `game.js` 同级；
   - 写 `dh-sdk-version.txt`（版本 + sha256）。
6. 校验：`game.js` 首段是 SDK 注入、`__DH_SDK__` 赋值存在、无 `wx.`/`tt.`/`tap.`、无 `__DH_SDK_OPTIONS__` 残留。
7. 4399 开发者工具导入 → 模拟器 → 真机预览/调试 → 上传提审。
8. 验收：`__DH_SDK__` 存在且版本匹配、`sdkInstance.login` 返回 `openId/token/sign`、服务端验签 10000、`uploadRoleInfo` 四个 type 上报正常。

### 12.6 产物校验清单

- 微信：`minigame/game.js`、`game.json`、`project.config.json`、`webgl` 目录；无本地绝对路径。
- 抖音：新格式目录；`game.json`/`project.config.json` 与产物同目录；非 zip；TTSDK 版本正确。
- TapTap：ZIP 内含 `game.js`/`game.json`；非 H5 的 `index.html` 通道；`game_wasm_split.zip` 按需。
- 4399：目录含 `game.js`（顶部 SDK 注入）、`game.json`、`dh-mini-sdk-for-4399-x.x.x.js`、`dh-sdk-version.txt`；`game.js` 内 `__DH_SDK__ = ` 存在；占位符无残留；无 `wx.`/`tt.`/`tap.`。
- 四端：无 `wx`/`tt`/`tap`/`gamebox` 业务直调；无 code/token 日志；无 `localhost` 资源地址（开发服务器除外）。

---

## 13. 测试计划

| 类别 | 用例 | 期望 |
|---|---|---|
| Editor 登录 | 首次启动 | Mock 登录成功，进入主界面 |
| 4399 注入 | `game.js` 顶部 SDK 注入 | `__DH_SDK__` 存在，版本与 `dhMiniSdkVersion` 一致 |
| 4399 句柄缺失 | 去掉注入重跑 | 启动即失败并报 `MINIGAME4399_SDK_MISSING`，不静默游客 |
| 4399 登录 | 真机 `login` | 拿 `openId/token/sign`，服务端验签 `resultCode=10000` |
| 4399 上报 | 四个 `uploadRoleInfo` type | 各上报一次，无异常 |
| Editor 会话 | 重启 Editor | 复用本地会话，不重复登录 |
| Editor 登出 | 清会话后重启 | 重新生成/登录 |
| 平台探测 | 微信/抖音/TapTap 真机 | 平台登录返回 code，日志不含 code |
| 平台失败 | 取消/断网/拒绝隐私 | 回退游客或错误 UI，不崩溃 |
| 本地数据 | 修改/删除 PlayerPrefs | 会话失效时重新登录，不崩溃 |
| 启动 | 四端冷启动 | 10s 内进入主界面（按机型） |
| 包体 | 微信 20MB/抖音 100MB/TapTap 60MB/4399（Step 0 确认） | 不超限或明确记录 |
| 构建隔离 | TapTap 包检查 wx SDK | 不存在 wx/minihost |
| 抖音格式 | 新格式目录、低版本客户端 | 正常启动/兜底页 |
| WebGL | 无线程/文件 API 调用 | 无异常 |
| 回归 | Android/iOS 原流程 | 不受影响 |

---

## 14. 开发步骤

### Step 0：基线冻结与四端 spike（1~2 周）

任务：

1. 复制工程到临时分支/目录，确认 Unity 2022.3.62f3c1 四端插件兼容性。
2. 微信：只装 wx SDK，导出 `minigame/`，最小场景跑起来。
3. 抖音：装 BGDT/TTSDK 6.6.3+，取消旧格式，生成新格式目录，35.0.0+ 客户端跑起来。
4. TapTap：卸载 wx/minihost，装 TapTap 插件，导出 `game.zip`，Dev Test Tools 跑起来。
5. 4399：确认转换工具形态（GUI/CLI/迁移导入）、产物结构、包体上限、`gamebox.connectSocket` 能力；导出一个最小包，在 `game.js` 顶部手写 `new DHMiniSDK` 注入，验证 `__DH_SDK__` 可被 Unity 侧 jslib 读到，且 `sdkInstance.login` 能返回 `openId/token/sign`。
6. 记录四端实际产物结构、SDK 初始化 API、登录 API、包体大小。

验收：

- 四端各有一个能启动的最小包。
- 四端各能调一次平台登录，拿到凭据（不兑换）。
- 确认 TapTap 与 wx 不能共存；确认抖音新格式产物。
- 4399：确认转换工具、产物结构、包体上限、`game.js` 注入可行、`__DH_SDK__` 跨 JS↔Unity 可读。

风险：

- 插件版本不兼容 → 调整引擎/插件版本。
- 抖音新格式要求不满足 → 升级 TTSDK/客户端。

### Step 1：平台身份与构建信息（1~2 天）

任务：

1. 新增 `PlatformKind`、`PlatformBuildInfo`、`BuildInfo` 资源。
2. 修改 `SDKManager.Initialize`，按三个小游戏宏注入 `PlatformServices`；原生平台保持原逻辑。
3. 增加 `SDKManager.Kind`、`IsMockBackend()`、`Auth` 属性。
4. 增加 `MOCK_BACKEND` 宏。

验收：

- Editor 下 `GameEntry.Sdk.Kind == Editor`。
- 三个 WebGL 构建 define 能正确选择平台。
- Android/iOS 编译不回归。

### Step 2：Auth 接口与 Mock 后端（2~3 天）

任务：

1. 新增 `IAuthProvider`、`IAuthBackend`、`AuthCredential`、`AuthSession`、`AuthResult`。
2. 新增 `MockAuthBackend`、`LocalIdentity`、`SessionStore`。
3. 新增 `AuthService`，实现 `Restore/Login/Logout/Update`。
4. 新增 `GuestAuthProvider`、`EditorAuthProvider`。
5. `PlayerPrefs` key 与 JSON 序列化。

验收：

- Editor 登录成功，生成 `local_uid` 和 7 天会话。
- 重启 Editor 能恢复会话。
- 登出后会话清除。
- 全程无网络请求。

### Step 3：平台 Runtime 与登录 Provider（3~5 天）

任务：

1. `IPlatformRuntime` + `WeChatMiniGameRuntime`。
2. `DouyinMiniGameRuntime`（TTSDK 封装）。
3. `TapTapMiniGameRuntime`（`Tap` 封装）。
4. `WeChatAuthProvider` / `DouyinAuthProvider` / `TapTapAuthProvider`。
5. 统一 `PlatformAuthResult`；code 只在内存。
6. 平台初始化失败/登录失败回退游客。

验收：

- 四端真机各能初始化 SDK、返回凭据（4399 为 `openId/token/sign`）。
- code 不出现在日志/PlayerPrefs。
- 失败可回退游客，不崩溃。

### Step 4：SDKManager/GameEntry 集成（2 天）

任务：

1. `SDKManager` 持有 `PlatformServices`。
2. `GameEntry.Sdk.Auth` / `Kind` / `IsMockBackend` 暴露给 C#/Lua。
3. `SDKManager.OnUpdate` 驱动 `AuthService.Update`。
4. 旧 `IPlatformNative` 保持原生平台使用，不强行删除。

验收：

- Lua 可 `CS.GameEntry.Sdk:IsMockBackend()`。
- Editor/Android/iOS 不回归。
- 四端 WebGL 编译通过。

### Step 5：启动状态机改造（2~3 天）

任务：

1. `AppStartupLoading.PermissionState` 调隐私。
2. `ConnectGameState` 调 `MockNetworkTransport.Connect`。
3. `LoginState` 调 `AuthService.Login`，处理成功/失败/超时。
4. `PushInitState` 用 `IsMockBackend()` 判断 MockServer。
5. `OnLogin` 改存 `AuthSession`。
6. 新增错误 UI/重试路径。

验收：

- Editor 从启动到 `LianLianMain` 全流程。
- 登录失败不会进入游戏。
- 旧 `GameOnConnectOK` 监听者不崩。

### Step 6：登录 UI（2~3 天）

任务：

1. `UIWindowNames.UILogin`、`UIConfig` 注册。
2. `UILoginView`/`UILoginCtrl`/`Config`。
3. `UILogin.prefab`：标题、状态、主按钮、游客、重试、隐私。
4. `AuthPresentation` 从 C# 传给 Lua。
5. 自动/手动/失败/游客四种状态。

验收：

- 微信/抖音自动登录 loading。
- TapTap 手动按钮。
- 失败可重试/游客。
- Editor 可跳过 UI。

### Step 7：MiniGameBridge 与生命周期（3~5 天）

任务：

1. `PlatformBridgeHost` + `MiniGameBridge`。
2. 统一 envelope、seq、超时、回调表。
3. 平台 jslib：隐私、onShow/onHide、safeArea、系统信息。
4. 安全区数据传给 UI。
5. 前后台切换：暂停/恢复音频、计时器、会话保存。

验收：

- JS→C# 回调可达。
- 超时/错误有日志。
- 四端前后台切换不崩。

### Step 8：WebGL 运行时硬化（3~5 天）

任务：

1. 排查并裁掉 WebGL 路径的 `new Thread`（`PostEventLog`、`QueuedThread`、`DatabaseManager`）。
2. 替换 `System.IO.File` 路径（`ResourceManager`、`LocalizationManager`、`UploadImageManager`、`DynamicResourceManager`、`XLuaManager`）。
3. 排除/替换原生插件（SQLite、AVProVideo、NiceVibrations、EmulatorDetect）。
4. 检查 `System.Net`/SmartFox TCP 编译路径。
5. 确保 Lua 指针模式在 WebGL 关闭。

验收：

- 四端 WebGL 编译通过。
- 启动/登录/进游戏无 `NotSupportedException`。
- 无后台线程。

### Step 9：构建 Profile 与 Package 隔离（3~5 天）

任务：

1. `PlatformBuildProfile` ScriptableObject。
2. `Packages/manifest.base.json` + 四平台 manifest（含 `manifest.4399.json` = base）。
3. `PackageSetSwitcher`：合并、清理 Library、校验。
4. 四个 Editor Builder：微信、抖音、TapTap、4399（含 `game.js` 注入 + SDK 拷贝 + `dh-sdk-version.txt`）。
5. `ArtifactValidator`：入口/目录/文件/大小/无本地路径。
6. 构建前检查 TapTap 不含 wx/minihost；4399 不含任何小游戏 Unity 包。

验收：

- 一条命令/菜单生成四端产物。
- 构建隔离可重复。
- 产物校验失败会阻断。

### Step 10：四端导出与 CI（3~5 天）

任务：

1. 微信：调用官方 `WXConvertCore`/`WXEditorWindow` 导出。
2. 抖音：调用 BGDT/TTSDK Build Tool，新格式，不开旧格式。
3. TapTap：调用插件构建，产出 `game.zip`/`game_wasm_split.zip`。
4. 4399：调转换工具 + 注入 SDK + 产物校验；上传若无 CLI 则人工，CI 只出可上传目录与校验报告。
5. CI：四 job，独立 workspace，产物归档。
5. 版本号/产物命名/CDN 路径（本期无 CDN，保留字段）。

验收：

- 四端 CI 产物可重复构建。
- 产物命名符合计划。
- 抖音产物是目录，不是旧 zip。

### Step 11：真机测试与回归（1~2 周）

任务：

1. 微信 iOS/Android、抖音 Android/iOS、TapTap Android/iOS、4399 游戏盒 Android/iOS。
2. 登录/会话/登出/游客/失败/超时。
3. 前后台、弱网、杀进程、重启。
4. 包体/启动/内存/安全区。
5. Android/iOS 原生回归。

验收：

- 四端主流程通过。
- 无 P0/P1 缺陷。
- 登录 code 无泄漏。

### Step 12：发布前检查（2~3 天）

任务：

1. 确认 `MOCK_BACKEND` 只用于本期，正式上线前替换 `RemoteAuthBackend`。
2. 检查隐私/实名/备案/版号材料。
3. 检查包体/资源/日志/错误上报。
4. 更新 GEB L1/L2/L3 文档。
5. 输出测试报告与已知限制。

验收：

- 发布清单全绿，或明确记录例外。

---

## 15. 验收标准

### 15.1 通用

- 四端都能启动、登录、进入 `LianLianMain`。
- 登录失败有明确错误码/重试/游客路径。
- 会话可恢复、可登出、可清除。
- 代码中无业务层平台宏。
- 无 code/token 日志。
- 无 WebGL 不支持的线程/文件/原生插件调用。

### 15.2 微信

- `WX.InitSDK` 成功。
- `WX.Login` 返回 code（不兑换）。
- `minigame/` 在微信开发者工具/真机可启动。
- 首包/总包不超限。

### 15.3 抖音

- TTSDK 6.6.3+ 初始化成功。
- 新格式目录在开发者工具 4.4.3+/客户端 35.0.0+ 可启动。
- `tt.login` 返回 code（不兑换）。
- 低版本兜底页符合预期。

### 15.4 TapTap

- TapTap 插件构建成功，无 wx SDK/minihost。
- `Tap.Login` 返回 code（不兑换）。
- `game.zip` 可上传/Dev Test Tools 可跑。
- `game_wasm_split.zip` 按需验证。

### 15.5 4399

- 转换产物含 `game.js`，顶部为 `DHMiniSDK` 注入，`__DH_SDK__` 存在且版本与 Profile 一致。
- 无任何小游戏 Unity 包残留（`manifest.4399.json` = base）。
- `sdkInstance.login` 返回 `openId/token/sign`，服务端验签 `resultCode == 10000`。
- 日志不出现 `token`/`sign`/`code` 明文。
- `uploadRoleInfo` 四个 type 各上报一次；心跳生效（`heartbeatEnable=true`）。
- 若接支付：`sandbox=1` 订单走通，服务端回调验签、幂等（`repeat`）、金额校验；若接广告：单例复用、`onComplete` 发奖、低版本判空。

---

## 16. 风险与回退

| 风险 | 影响 | 回退 |
|---|---|---|
| 平台插件不可用 | 无法构建/登录 | 回退 Editor Mock；调整插件/引擎版本 |
| TapTap 与 wx 冲突 | 同工程无法共存 | Package 集合隔离；独立 workspace |
| 抖音新格式不兼容 | 无法提审 | 升级 TTSDK/客户端；临时旧格式仅内部验证 |
| 登录 code 换取失败 | 本期不兑换，影响小 | 回退游客 |
| 包体超限 | 无法上传 | 减资源/WASM 分包；后续接 CDN |
| 线程/文件 API 崩溃 | 启动失败 | 裁掉/替换；真机验证 |
| 会话被篡改 | 本地演示可接受 | 上线前接真实后端 |
| 隐私授权拒绝 | 无法登录 | 提示退出/重试；不采集 |
| 4399 转换工具/包体规则未知 | 无法估算与排期 | Step 0 现场确认；先按 GUI 手工出包 |
| 4399 `game.js` 注入丢失/顺序错 | 无埋点/无心跳、审核打回 | 构建期强制注入 + 产物校验 + `__DH_SDK__` 缺失即失败 |
| 4399 SDK 升级不兼容 | 登录/支付/上报异常 | 固版本（2.0.1）+ sha256 + 逐版本回归 |
| 4399 域名白名单缺失 | 请求被拦 | 联调前向运营拿齐 4 类域名 + 自有域名 |

---

## 17. 后续接服务端

替换点：

1. `MockAuthBackend` → `RemoteAuthBackend`。
2. `MockNetworkTransport` → `SfsTcpTransport` / `SfsWebSocketTransport`。
3. `AuthService` 增加 `session refresh`、`bind/unbind`、`guest upgrade`。
4. `LoginState` 成功后增加 `realname/anti-addiction` 检查。
5. `ConnectGameState` 接真实 `NetworkManager.Connect`。
6. `PushInitState` 等待真实 `PUSH_INIT_OK`。
7. 资源接 CDN/版本更新。
8. 支付/广告/分享/分析按平台接入。

不需要改：

- `UILoginView`（只读 `AuthPresentation`）。
- `AuthService` 对 UI 的回调契约。
- 平台 Runtime/Provider 的 code 获取。
- 业务层。

---

## 附录 A：新增/修改文件清单

### 新增

```
Assets/Main/Scripts/Framework/Platform/
  PlatformKind.cs
  PlatformBuildInfo.cs
  PlatformServices.cs
  Runtime/IPlatformRuntime.cs
  Runtime/WeChatMiniGameRuntime.cs
  Runtime/DouyinMiniGameRuntime.cs
  Runtime/TapTapMiniGameRuntime.cs
  Runtime/MiniGame4399Runtime.cs
  Runtime/EditorRuntime.cs
  Auth/IAuthProvider.cs
  Auth/IAuthBackend.cs
  Auth/AuthModels.cs
  Auth/AuthService.cs
  Auth/Providers/GuestAuthProvider.cs
  Auth/Providers/EditorAuthProvider.cs
  Auth/Providers/WeChatAuthProvider.cs
  Auth/Providers/DouyinAuthProvider.cs
  Auth/Providers/TapTapAuthProvider.cs
  Auth/Providers/MiniGame4399AuthProvider.cs
  Auth/Backend/MockAuthBackend.cs
  Auth/Backend/RemoteAuthBackend.cs
  Auth/SessionStore.cs
  Auth/LocalIdentity.cs
  MiniGame/PlatformBridgeHost.cs
  MiniGame/MiniGameBridge.cs
  MiniGame/MiniGameMessage.cs
  Network/INetworkTransport.cs
  Network/MockNetworkTransport.cs
  Privacy/IPrivacyProvider.cs
  Privacy/MockPrivacyProvider.cs
  Privacy/PlatformPrivacyProvider.cs
  Lifecycle/IPlatformLifecycleListener.cs

Assets/Editor/PlatformBuild/
  PlatformBuildProfile.cs
  PlatformBuildMenu.cs
  PackageSetSwitcher.cs
  ArtifactValidator.cs
  WeChatMiniGameBuilder.cs
  DouyinMiniGameBuilder.cs
  TapTapMiniGameBuilder.cs
  MiniGame4399Builder.cs
  MiniGame4399BuildInfo.cs
  Templates/minigame4399.game.js.template

Assets/Plugins/WebGL/
  MiniGame4399JsLib.jslib        # 新增：操作 window.__DH_SDK__，dh_available / dh_get_version / dh_call
  dh-mini-sdk-for-4399-2.0.1.js  # 新增：4399 官方单文件 SDK（版本随 Profile，升级需评审）

Assets/Main/LuaScripts/UI/Login/
  Config.lua
  UILoginView.lua
  UILoginCtrl.lua
Assets/Main/Prefabs/UI/Login/UILogin.prefab
```

### 修改

- `Assets/Main/Scripts/Framework/GameEntry.cs`：暴露平台服务/Auth。
- `Assets/Main/Scripts/Framework/SDKManager/SDKManager.cs`：平台装配、Auth、IsMockBackend。
- `Assets/Main/Scripts/Framework/SDKManager/IPlatformNative.cs`：保留原生，补平台枚举（可选）。
- `Assets/Main/LuaScripts/Loading/AppStartupLoading.lua`：Permission/Connect/Login/PushInit。
- `Assets/Main/LuaScripts/Global/EnumType.lua`：`UIWindowNames.UILogin`。
- `Assets/Main/LuaScripts/UI/Config/UIConfig.lua`：注册登录窗口。
- `Packages/manifest.json`：改为生成文件；增加四平台 manifest（含 `manifest.4399.json`）。
- `ProjectSettings/ProjectSettings.asset`：`MINIGAME_4399` 构建时 `webGLTemplate` 按 4399 要求切换（Step 0 确认）。
- `ProjectSettings/ProjectSettings.asset`：WebGL 模板/define/内存/压缩。
- `Assets/Main/Scripts/Manager/WebSocketNetProxy.cs`：本期不启用；保留。
- `Assets/Main/Scripts/Network/LoginMessage.cs`：本期不调用；保留。
- GEB 文档：`Assets/CLAUDE.md`、`Framework/CLAUDE.md`、`Manager/CLAUDE.md`、`Net/CLAUDE.md`、`Loading/CLAUDE.md`。

### 删除/废弃

- `Assets/Editor/WeChatMiniGameBuilder.cs`（假转换器）。
- `Assets/WebGLTemplates/WeChatMiniGame/`（手写模板）。
- `Assets/Plugins/WebGL/WeChatJsLib.jslib`（主桥接废弃，按需替换）。

---

## 附录 B：事件与配置键

### 事件

| 事件 | 用途 |
|---|---|
| `EventId.GameOnConnectOK` | Mock/真实连接成功，兼容旧监听 |
| `EventId.PUSH_INIT_OK` | MockServer/真实 push_init 完成 |
| `AuthService` 回调 | Lua 登录状态机 |
| `IPlatformLifecycleListener.OnShow/OnHide` | 前后台 |

### PlayerPrefs Key

| Key | 用途 |
|---|---|
| `minigame.local.uid` | 本地 UID |
| `minigame.auth.session.v1` | 本地会话 JSON |
| `minigame.auth.clear` | 调试清空标记（可选） |

### 构建宏

| 宏 | 用途 |
|---|---|
| `MINIGAME` | 四端小游戏通用 |
| `WECHAT_MINIGAME` | 微信平台 |
| `DOUYIN_MINIGAME` | 抖音平台 |
| `TAPTAP_MINIGAME` | TapTap 平台 |
| `MINIGAME_4399` | 4399 小游戏平台 |
| `MOCK_BACKEND` | 本期本地登录/网络 |

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
