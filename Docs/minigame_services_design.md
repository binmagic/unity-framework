# 小游戏统一服务层设计：广告（云存档 / 排行榜 / 成就预留）

> 状态：设计定稿（待评审）· **S1+S2 已落地（2026-12-25，S1 编译 0 error + Mock 冒烟 25/25；S2 playmode 全流程 13/13，见 §9.1/§9.2）** · **2026-12-28 合并 master（LianLian→Demo）后广告入口迁 DemoMain，playmode 9/9，见 §9.3** · 日期：2026-12-25 · **同日范围收窄：本期只接广告，云存档/排行榜/成就暂不接（用户拍板，D11）**
> 范围：四平台（微信 / 抖音 / TapTap / 4399）× **广告**；云存档/排行榜/成就的事实核查与设计要点保留在 §10「预留设计」，后续接入时按 §8 扩展 SOP 走，架构零改动
> 上游：[minigame_plan.md](./minigame_plan.md) §1.3 能力矩阵 / §4 平台明细；[minigame_technical_design.md](./minigame_technical_design.md) §3 PlatformServices 构想
> 关联：[taptap_implementation_plan.md](./taptap_implementation_plan.md) T4/T5、D4 决策；台账 [minigame_progress.md](./minigame_progress.md)
> 本文所有 TapTap API 事实均已在 `com.taptap.minigame@2.0.22` 包内核实（源码 / dll 字符串）；抖音事实来自官方文档（2026-12-25 检索）。

---

## 0. 一句话结论

**建一个「能力服务层」`MiniGameServices`：平台无关的服务接口 + 统一命令串契约 + 按平台装配的适配器 + Mock 降级。本期只落一个服务接口 `IAdService`（广告）**；云存档/排行榜/成就的契约、数据模型与平台事实已核查完毕，作为预留设计保留（§10），将来接入 = 加接口 + 加适配器实现 + 加 Lua 薄封装，**路由器、事件链路、caps 机制、Lua 入口全部复用，零架构改动**。

Lua 业务只认一套 `MG_*` 命令；接新平台 = 写一个适配器文件 + 填能力表/配置表，Lua 与契约零改动。登录/身份层维持现状（`IPlatformNative`），不在本次范围。

这是 D4「统一层延后、四端一起做」的**第一个落地切片**：先统一「能力层」且从广告起步（D5，经 D11 收窄）；身份层（AuthService）仍按原计划随 T5。

---

## 1. 四端广告能力现状（设计的事实基础）

### 1.1 广告能力矩阵

| 能力 | 微信 | 抖音 | TapTap | 4399 |
|---|---|---|---|---|
| **激励视频** | ✅ `WX.CreateRewardedVideoAd`（广告主需 UV>1000） | ✅ `tt.createRewardedVideoAd`（TTSDK 封装待装包核实） | ✅ `Tap.CreateRewardedVideoAd`（dll 封装，已核实方法存在） | ✅ 仅激励视频，**全局单例**，`onComplete` 才发奖 |
| **Banner / 插屏** | ✅ | ✅（另有 GridGamePanel） | ✅ 移动端；**PC 端不支持**（`errno=100`） | ❌ |
| **发奖判定** | `onClose{isEnded}` | `onClose{isEnded}` | `OnClose{isEnded}` | **`onComplete`**（看完才回调） |

**决定架构的差异点：**

1. **发奖信号不同名**：三端是 `onClose.isEnded`，4399 是独立的 `onComplete` 回调——统一契约必须归一成一个 `ended` 布尔，平台差异收进适配器。
2. **4399 激励视频是全局单例**：重复创建会出问题，低版本返回 `undefined` 必须判空——适配器内做单例管理 + 判空，caps 用 `rewardSingleton` 声明。
3. **能力面不齐**：4399 只有激励视频；TapTap PC 无 Banner/插屏——caps 如实声明，Lua 按 caps 决定入口显隐，**绝不按平台名分支**。

### 1.2 TapTap 已核实的广告 API（2.0.22 包内，S1.5 反射 dump 全量核实）

| 项 | 事实 |
|---|---|
| 入口 | 广告方法在 **`TapBase`（dll 封装）**，`Tap : TapBase` 继承静态访问：`Tap.CreateRewardedVideoAd/CreateBannerAd/CreateInterstitialAd/CreateCustomAd/CreateFixedBottomMiddleBannerAd`。Editor 下类型来自 `minihost-plugin.taptap.editor.dll`，构建时来自 runtime dll（方法名已 strings 核实一致） |
| 激励视频 | `CreateRewardedVideoAd(TapCreateRewardedVideoAdParam{adUnitId:string, multiton:bool})` → `TapRewardedVideoAd`。**无 adIntervals 字段**（此前 strings 猜测有误）。`Load(Action<TapTextResponse> success, Action<TapADErrorResponse> failed)`；`Show(Action<TapTextResponse>, Action<TapTextResponse>)`（继承 TapBaseAd）；`OnClose(Action<TapRewardedVideoAdOnCloseResponse{isEnded:bool, callbackId, errMsg}>)`；`OnLoad(Action<TapADLoadResponse{rewardValue, shareValue, callbackId, errMsg}>)`；`OnError(Action<TapADErrorResponse{errCode:int, callbackId, errMsg}>)`；`Destroy()` |
| Banner | `CreateBannerAd(TapCreateBannerAdParam{adUnitId, adIntervals:int, style:Style, styleRaw})` → `TapBannerAd`；**`Style{left,top,width,height:int}` 是顶层类型**；`Show(success,failed)` 继承；`Hide()` 同步无回调；`OnResize/OnError/OnLoad`；`Destroy()` |
| 插屏 | `CreateInterstitialAd(TapCreateInterstitialAdParam{adUnitId})` → `TapInterstitialAd`；`Load(Action<TapTextResponse>, Action<TapADErrorResponse>)`；`OnClose(Action)`（无参）；`Show` 继承 |
| 回调链路 | JS 侧 `ad.js → tj.create*Ad → ADOnLoad/ADOnError/ADOnVideoCloseCallback`（callbackId 机制）→ `TapExtManagerHandler`（主线程），**无需 Tick 轮询** |
| PC 判定 | `Tap.GetSystemInfoSync().platform`（string）；`pc/windows/mac` 时 caps 关 Banner/插屏 |
| 前置 | 需 IAA 广告位 ID（后台申请）；广告位 id 走 `MiniGameAdConfig` 配置表（S2），禁止硬编码 |
| 勘察工具 | `Assets/Editor/PlatformBuild/TapTapAdApiDump.cs`（菜单 Build/TapTap/Dump Ad API，跨程序集反射 dump 方法/字段/泛型回调/嵌套类型，只读） |

### 1.3 微信 / 抖音 / 4399 关键事实

- **微信**：`WX.CreateRewardedVideoAd` 等全套；`onClose{isEnded}` 判发奖；**广告主需上线后累计 UV>1000 才可开通**，广告位 id 需后台申请并审核。
- **抖音**：`tt.createRewardedVideoAd/createBannerAd/createInterstitialAd`（另有 GridGamePanel）；TTSDK（StarkSDK）C# 封装覆盖面**待装包核实**（抖音集合当前未安装，TTSDK 走 `.unitypackage` 进 Assets），缺则 jslib。
- **4399**：仅激励视频 `sdkInstance.createRewardedVideoAd({adPlatform:"4399", adPosition, onLoad, onClose, onComplete, onError})`，返回实例 `load/show/destroy`；**全局单例不要重复创建**；低版本返回 `undefined` 必须判空；**`onComplete` 才代表看完可发奖**。当前口径「只做架构」→ 4399 适配器只做接口 + mock，不实接。

---

## 2. 架构总览

```
┌─────────────────────────────────────────────────────────────────┐
│ Lua 业务层（UI / 玩法，全部平台无关）                              │
│   DataCenter.MiniGameManager（唯一 Lua 入口）                     │
│   · 发起：CS.GameEntry.Sdk:SendDataToNative("MG_*", json)         │
│   · 同步读：GetDataFromNative("MG_CAPS" / "MG_LAST_RESULT:<id>")  │
│   · 订阅：EventId.SDK_MiniGameService → EventManager:Broadcast    │
└──────────────────────────┬──────────────────────────────────────┘
                           ▼
┌─────────────────────────────────────────────────────────────────┐
│ SDKManager（现有门面，只加 MG_ 前缀路由，不含业务）                │
└──────────────────────────┬──────────────────────────────────────┘
                           ▼
┌─────────────────────────────────────────────────────────────────┐
│ MiniGameServices（静态路由器，Assets/Main/Scripts/Framework/      │
│                   MiniGameServices/）                             │
│   · 能力表（caps）· reqId 管理 · 错误归一化 · 结果缓存             │
│   · 事件回传（复用 SendDataToGame → HandleEvent 链路，同 D2-b）    │
│   · 登录态前置检查（未登录 → MG_ERR_NOT_LOGIN）                   │
└──────────────────────────┬──────────────────────────────────────┘
                           ▼
                      IAdService（本期唯一服务接口）
                           │ 按编译宏装配（与 SDKManager.Initialize 同处，#if 分支）
┌──────────────┬──────────────┬──────────────┬──────────────────┐
│ TapTapAdService│ WeChatAdService│ DouyinAdService│ MiniGame4399AdService│
│ dll Tap.*Ad  │ WX.*Ad 封装   │ TTSDK 优先    │ __DH_SDK__ jslib   │
│ (字段编译验证)│              │ 缺则 jslib    │ 队列+轮询(已有模式) │
│              │              │              │ 激励视频全局单例    │
└──────┬───────┴──────┬───────┴──────┬───────┴────────┬───────────┘
       └──────────────┴──────┬───────┴────────────────┘
                             ▼
              MockAdProvider（Editor / 无 SDK 环境，可配 ended）
```

> 预留：`ICloudSaveService / ILeaderboardService / IAchievementService` 三个接口**本期不建文件**，设计保留在 §10；将来接入时挂到同一路由器下，架构图只是多三个并列分支。

**分层纪律：**

| 层 | 职责 | 禁止 |
|---|---|---|
| Lua `MiniGameManager` | 业务编排、UI 触发、发奖流程、事件广播 | 出现任何平台名/平台 API |
| `SDKManager` | `MG_` 前缀路由到 MiniGameServices；`onMiniGameService` 回传分发 | 写服务业务逻辑 |
| `MiniGameServices` | 契约、能力表、reqId、错误归一化、缓存 | 直接调平台 SDK |
| 平台适配器 | 官方 C# 封装 → 缺则 jslib；把平台回调翻译成统一模型 | 向上暴露平台类型/字段名 |
| Mock | Editor / 无 SDK 环境的同契约替代（可配 ended/延迟/错误） | 改变契约语义 |

**与现有代码的关系：**
- 登录/会话/隐私维持 `IPlatformNative` + D2-b 命令串，不动。
- `PlatformTapTap` 等平台类不膨胀：服务适配器是独立文件，装配点同在 `SDKManager.Initialize` 的宏分支。
- technical_design 里的 `PlatformServices/AuthService/MiniGameBridge` grand 设计**不提前搭**；本层就是其中「能力服务」部分的具体化，jslib 桥复用 4399 已验证的队列+轮询模式。
- 云存档/排行榜/成就暂不接（D11）→ **不建对应接口/适配器方法/Lua UI/配置表**，避免死代码；服务端降级 Provider（server/local）机制一并延后，本期只有 Mock。

---

## 3. 统一契约

### 3.1 命令串（沿用 D2-b 风格，Lua 直调）

**异步命令**（`SendDataToNative(cmd, json)`，json 必带 `reqId`，结果经事件回传）：

| 服务 | 命令 | 入参（json） | 结果 payload |
|---|---|---|---|
| 广告 | `MG_AD_REWARD_PREPARE` | `{unitId}` | `{ready}` |
| | `MG_AD_REWARD_SHOW` | `{unitId, sceneTag?}` | `{ended, unitId, sceneTag}` |
| | `MG_AD_BANNER_CREATE` | `{unitId, style:{left,top,width,height}}` | `{adId}` |
| | `MG_AD_BANNER_SHOW/HIDE/DESTROY` | `{adId}` | `{ok}` |
| | `MG_AD_INTERSTITIAL_SHOW` | `{unitId}` | `{closed}` |

> 预留命令前缀（本期不实现，调用回 UNSUPPORTED）：`MG_CLOUD_*` / `MG_RANK_*` / `MG_ACHV_*`，契约草案见 §10.3。

**同步键**（`GetDataFromNative(key)`）：

| 键 | 返回 |
|---|---|
| `MG_CAPS` | 能力表 JSON（见 3.2），启动后即可读 |
| `MG_LAST_RESULT:<reqId>` | 该请求最近一次结果 JSON（含 `errCode`），读后不清理，Lua 按需覆盖 |
| `MG_AD_REWARD_READY:<unitId>` | `"1"/"0"/""`（未 prepare） |

### 3.2 能力表 `MG_CAPS`

```json
{
  "platform": "taptap",
  "ad": { "reward": true, "banner": true, "interstitial": true, "rewardSingleton": false }
}
```

- 本期 caps 只有 `platform` + `ad` 两段；`cloud/rank/achv` 字段**预留不输出**（将来接入时加段，Lua 读不到即视为 none）。
- 4399 示例：`ad={reward:true, banner:false, interstitial:false, rewardSingleton:true}`。
- TapTap PC 运行时：`ad.banner/interstitial=false`（能力矩阵：PC 无 Banner/插屏）。
- 微信广告未开通（UV≤1000）时：`ad.reward=false` + 可选 `ad.pendingReason`，UI 可提示「广告未开通」。
- **Lua 按 caps 决定 UI 形态与降级提示，绝不按平台名分支**。

### 3.3 统一数据模型

```
AdRewardResult { ended(bool), unitId, sceneTag?, errCode }
```

- `sceneTag` 由 Lua 传入、原样透传回，用于「哪个场景发的奖」；C# 不解释其语义。
- 预留模型（Archive/RankEntry/Achievement）见 §10.3，本期不建类型。

### 3.4 错误归一化

| errCode | 含义 | 典型来源 |
|---|---|---|
| 0 | OK | — |
| 1 | UNSUPPORTED | caps 为 false/none 仍调用（含预留命令） |
| 2 | NOT_LOGIN | 未登录/会话失效 |
| 3 | NETWORK | 网络错误 |
| 4 | CANCEL | 用户取消（广告中途关闭，ended=false） |
| 5 | NO_FILL | 广告无库存 |
| 6 | LIMIT | 频率超限（预留：容量/个数超限） |
| 7 | CONFIG | 广告位 id 未配置或后台未审核（预留：榜单/成就 id） |
| 8 | SERVER | 服务端错误（预留：T5 发奖风控/降级 Provider） |
| 9 | UNKNOWN | 其他 |

- 结果 JSON 统一附 `platformCode/platformMsg` 供诊断；**凭据类字段（code/token/sign/openid 全量）沿用 `MaskSensitiveLogData` 脱敏后才进日志**。
- 平台原始错误码映射表放在各适配器内，路由器不认平台码。

### 3.5 事件回传与 reqId

- 回传链路复用现有：适配器回调 → `MiniGameServices` 归一化 → `SendDataToGame("onMiniGameService", json)` → `SDKManager.HandleEvent` 新增 case → `GameEntry.Event.Fire(EventId.SDK_MiniGameService, json)`。
- **新增一个 EventId：`SDK_MiniGameService`**。`EventComponent.Fire` 无订阅者会抛异常（D2-b 已验证），因此 **Lua `MiniGameManager` 在启动注册时即订阅**（先于任何服务调用），保证订阅者恒存在。
- payload：`{service:"ad", action:"...", reqId, errCode, data:{...}, platformCode?, platformMsg?}`（`service` 枚举预留 `cloud|rank|achv`）。
- 主动事件（无 reqId）：广告 onLoad/onError（预备状态变化）→ `reqId=""`，Lua 按 service+action 分发。
- 每个异步结果同时写 `MG_LAST_RESULT:<reqId>` 缓存，Lua 可事件驱动也可轮询兜底（与 D2-b 一致的双通道）。

---

## 4. 广告服务设计要点（`IAdService`）

- **激励视频统一生命周期**：`PREPARE(unitId)`（创建+load，结果写 `MG_AD_REWARD_READY`）→ `SHOW(unitId, sceneTag)` → 结果 `{ended}`。
  - **发奖纪律（D6）**：`ended==true` 才发奖——TapTap/微信/抖音 `onClose.isEnded`，4399 `onComplete`；中途关闭/无库存/低版本 undefined 一律不发奖。`sceneTag` 透传回 Lua 用于「哪个场景发的奖」。
  - **4399 全局单例**：适配器内只创建一次并复用（`rewardSingleton=true` 写进 caps），PREPARE 幂等；低版本返回 undefined → NO_FILL/UNSUPPORTED 明确报错。
  - **TapTap multiton**：默认单例模式（与微信一致），`multiton` 参数不暴露给 Lua。
  - **风控预留**：发奖时 Lua 同步上报服务端（`ad_reward_grant` 事件，T5 接服务端校验/限频/去重）；一期客户端发奖 + 埋点，服务端权威发奖随后端上线切换。
- **Banner**：Create（style 由 Lua 传屏幕坐标）/Show/Hide/Destroy；`adId` 路由器分配；TapTap PC / 4399 caps=false，Lua 不创建。
- **插屏**：Show 一次性；TapTap PC / 4399 不支持。
- **广告位 id 管理**：全部走配置表（按平台列或按平台表），**禁止硬编码**（工程硬约束）；微信广告主 UV>1000 门槛、各平台广告位审核状态写进 caps 的 `ad.pendingReason`（可选），UI 可提示「广告未开通」。
- **重试纪律**：无库存/无网络不自动重试（官方要求），由 Lua 按场景决定下次 PREPARE 时机。

---

## 5. 平台适配器装配矩阵

| 适配器 | 广告实现 | 编译宏 |
|---|---|---|
| `TapTapAdService` | native（dll `Tap.*Ad`，字段编译验证；兜底 jslib） | `UNITY_WEBGL && TAPTAP_MINIGAME` |
| `WeChatAdService` | native（`WX.*Ad`） | `UNITY_WEBGL && WECHAT_MINIGAME` |
| `DouyinAdService` | native（TTSDK 优先，缺则 jslib） | `UNITY_WEBGL && DOUYIN_MINIGAME` |
| `MiniGame4399AdService` | reward only（jslib 全局单例；**按口径只架构+mock**） | `UNITY_WEBGL && MINIGAME_4399` |
| `MockAdProvider` | mock（可配 ended/延迟/错误码） | `UNITY_EDITOR && MOCK_BACKEND`（或无平台宏的 WebGL） |

- 装配点：`MiniGameServices.Initialize()` 由 `SDKManager.Initialize` 在现有平台分支处调用，`#if` 择一 new 适配器（或 Mock）。
- 适配器允许**部分实现**：未实现的方法统一回 UNSUPPORTED，caps 如实声明——新增平台可以先只接激励视频，Banner/插屏后补，不阻塞。
- 文件位置：`Assets/Main/Scripts/Framework/MiniGameServices/`（`IAdService` + 路由器 + 模型 + 各适配器各一文件，头部四段注释按工程规范）。
- 预留能力接入时：适配器文件内加对应接口实现（或独立文件），装配点不动。

---

## 6. Lua 侧设计

- **`DataCenter/MiniGame/MiniGameManager.lua`**（DataCenter 两步注册：`Managers` 表 + `---@field`；懒加载单例）：
  - `MiniGameManager:Init()` 订阅 `SDK_MiniGameService` → `EventManager:Broadcast("MiniGameServiceHandle", payload)`；读 `MG_CAPS` 缓存。
  - 本期薄封装方法：`AdRewardPrepare/AdRewardShow/AdBannerCreate/AdBannerShow/AdBannerHide/AdBannerDestroy/AdInterstitialShow`，reqId 自增管理，pending 表登记回调（可选 Promise 风格）。
  - 发奖流程：`AdRewardShow(unitId, sceneTag)` → 事件回 `ended==true` → 业务发奖 + 埋点（`ad_reward_grant`，T5 接服务端风控）。
  - 方法风格统一 `function MiniGameManager:Method()`，`__init/__delete` 字段一一对应（工程硬约束）。
- **UI**：广告入口/「看视频得奖励」按钮/无库存与未开通提示，全部 Lua UI，放 `LuaScripts/UI/`（或 `Slg/UI/`），`UIWindowNames`+`UIConfig` 注册；按 caps 显隐。
- **配置表**（DataTable，`GetTableData` 系列读取，表名走 `TableName` 常量）：
  - `MiniGameAdConfig`：平台 × 广告类型 × unitId × 开关。**本期唯一一张服务配置表**。
  - 预留：`MiniGameRankConfig` / `MiniGameAchievementConfig`（§10.4），本期不建。
- **业务零平台分支**：所有差异经 caps 驱动；这是「方便扩展微信/抖音/4399」在 Lua 侧的兑现。

---

## 7. 配置与后端前置

### 7.1 各平台后台配置清单（运营/对接人）

| 平台 | 必须配置 | 备注 |
|---|---|---|
| TapTap | IAA 广告位（激励视频/Banner/插屏） | 广告位审核状态影响 caps |
| 微信 | 广告主开通（**UV>1000 门槛**）、广告位 id | 未开通期间 caps `ad.reward=false` |
| 抖音 | 广告位申请 | TTSDK 装包后核实 C# 覆盖面 |
| 4399 | 广告位申请（adPosition） | 当前「只做架构」口径，实接等口径解除 |

> 预留能力的后台配置（TapTap 排行榜/成就项与「好友关系」隐私指引、抖音排行榜 key 登记等）见 §10.5，本期不需要运营动作。

### 7.2 服务端契约（T5 后端排期，先定契约可 mock）

```
POST /mg/ad/grant   {uid, unitId, sceneTag, ended} → {ok}   # 风控：限频/去重/权威发奖
```

- 身份：依赖 T5 的 `jscode2session/code2Session` 身份映射（平台 openid → 游戏 uid）；**在此之前不接真实后端**（与 step0「不接真实服务端」口径一致），一期客户端发奖 + 埋点。
- 传输走现有 BestHTTP/平台 request 通道（WebGL 下 `System.Net` 不可用，沿用网络层适配结论）。
- 预留：云存档/成就/全局榜的降级 API 契约草案见 §10.6。

---

## 8. 扩展指南（SOP）

**新增一个平台（如未来快手小游戏）：**
1. 写 `XxxAdService.cs`：实现 `IAdService` 中该平台支持的部分，其余回 UNSUPPORTED；平台回调 → 统一模型翻译。
2. 无 C# 封装的能力 → jslib 桥（复用 4399 队列+轮询模式，或官方回调宿主）。
3. `MiniGameServices.Initialize` 加 `#elif` 装配分支；填 caps 默认表。
4. `MiniGameAdConfig` 配置表加该平台列/行。
5. 批处理编译 0 error + Mock 回归 + 真机按能力逐项验收。
**Lua、契约、路由器、其他适配器：零改动。**

**接入一个预留能力（云存档/排行榜/成就，口径解除后）：**
1. 按 §10 的契约草案建 `IXxxService` 接口 + 统一模型 + `MG_XXX_*` 命令 + caps 字段（路由器只加路由分支）。
2. 各适配器按 §10.1/§10.2 已核实的平台 API 实现（可部分实现）；无原生能力的平台按 §10.3 走 server/local Provider。
3. Lua `MiniGameManager` 加薄封装 + UI + 配置表（§10.4）。
**广告能力与已有链路不受影响。**

**新增一个全新能力（如分享/订阅消息）：**
1. 加 `IXxxService` 接口 + 统一模型 + `MG_XXX_*` 命令 + caps 字段。
2. 各适配器按平台能力实现（可部分实现）。
3. Lua `MiniGameManager` 加薄封装 + UI。
**已有能力不受影响。**

---

## 9. 分期落地

| 阶段 | 内容 | 依赖 | 验收 |
|---|---|---|---|
| **S1 契约+骨架+TapTap 广告适配器** ✅ 2026-12-25 完成 | `IAdService`/模型/路由器/caps/错误码/EventId/MockAdProvider/TapTapAdService（dll 字段反射 dump 后 typed 编译验证）/Lua MiniGameManager 骨架 | 无（taptap 集合已在位） | ✅ 批处理编译 0 error；Mock 冒烟 25/25（命令→适配器→缓存全链路）；事件回传运行时链路留 S2 playmode/T3 |
| **S2 Lua 广告 UI 与配置表** ✅ 2026-12-25 完成 | 广告入口/发奖流程/降级提示 + `MiniGameAdConfig` | S1 | ✅ Mock 下广告 UI 全流程可玩（playmode **PASS=13/FAIL=0**）；caps 驱动显隐与提示正确；Fire→Lua 运行时段全链路打通（§9.2） |
| **S3 微信广告适配器** | `WX.*Ad` 激励视频/Banner/插屏；UV 门槛 caps 处理 | 切 wechat 集合 + P0 解 | 微信开发者工具跑通激励视频发奖 |
| **S4 抖音广告适配器** | TTSDK 覆盖面核实 → C# 或 jslib | douyin 集合 + TTSDK 装包 + P0 解 | 抖音开发者工具跑通激励视频发奖 |
| **S5 4399 广告适配器** | 激励视频单例 jslib；**按当前口径只做架构+mock，不实接** | 口径解除 + SDK 文件 | 架构编译通过；实接验收另排 |
| **服务端发奖风控** | `/mg/ad/grant` 实现 + 身份映射 | T5 后端排期 | 客户端发奖切服务端权威发奖无契约变更 |
| ~~S6+ 云存档/排行榜/成就~~ | **暂不排期（D11）**；口径解除后按 §8 SOP + §10 预留设计接入 | 用户拍板 + 后端（server Provider） | — |

- 真机验证（含广告真实库存）仍被 **R1 缺失符号 + 正式 AppID** 阻塞，与 T3 同门槛；S1/S2 不受影响。
- 估时：S1 约 1~1.5 人日，S2 约 1 人日，S3/S4 各约 1 人日（不含 P0），S5 架构 0.5 人日。（较四能力版本明显缩减）

### 9.1 S1 执行排期（2026-12-25 开工，合计 7.5~10h ≈ 1~1.5 人日）

| 子任务 | 内容 | 产出 | 估时 | 状态 |
|---|---|---|---|---|
| S1.1 | 契约层：`IAdService` 接口 + `AdCaps`/`AdResult` + `MiniGameServiceError`（0~9） | `Assets/Main/Scripts/Framework/MiniGameServices/IAdService.cs` | 0.5h | ✅ 2026-12-25 |
| S1.2 | 路由器：Initialize 按宏装配（Editor→Mock、WebGL+TAPTAP_MINIGAME→TapTapAdService，其余 null→UNSUPPORTED 不 mock 生产）、caps/reqId/缓存/错误归一化/Complete 回传/EmitAdEvent/Tick | `MiniGameServices.cs` | 1.5h | ✅ 2026-12-25 |
| S1.3 | SDKManager 接线（Initialize/SendDataToNative/GetDataFromNative 的 MG_ 路由、HandleEvent `onMiniGameService` case、OnUpdate Tick、Shutdown）+ EventId 双侧 `SDK_MiniGameService = 6135`（6061~6134 已被 Lua 侧占用，cs/lua 编号不同步，取双侧空闲号） | `SDKManager.cs`、`EventId.cs`、`EventId.lua` | 0.5h | ✅ 2026-12-25 |
| S1.4 | MockAdProvider：全能力 mock，Tick 帧驱动延迟队列（WebGL 无线程）；旋钮 `MockEnded/MockPrepareErr/MockShowErr/MockDelaySec` | `MockAdProvider.cs` | 0.5h | ✅ 2026-12-25 |
| S1.5 | TapTapAdService：先反射 dump dll 广告签名（`TapTapAdApiDump.Dump`，菜单 Build/TapTap/Dump Ad API）→ 按签名填 typed 实现 → 编译验证；兜底 jslib | `TapTapAdService.cs`、`Assets/Editor/PlatformBuild/TapTapAdApiDump.cs` | 2~3h（含 2 轮编译） | ✅ 2026-12-25：dump 核实广告方法在 TapBase（dll）、`TapCreateRewardedVideoAdParam{adUnitId,multiton}`（无 adIntervals）、`Style{left,top,width,height:int}`、`OnClose.isEnded`；typed 实现一次编过（§1.2） |
| S1.6 | Lua 骨架：`MiniGameManager.lua`（Init 订阅→Broadcast "MiniGameServiceHandle"、reqId 自增+pending、广告薄封装、GetCaps/IsAdRewardReady/GetLastResult）+ DataCenter 两步注册 + GameMain.Start/Exit 点火 | `DataCenter/MiniGame/MiniGameManager.lua`、`DataCenter.lua`、`GameMain.lua` | 1h | ✅ 2026-12-25 |
| S1.7 | 批处理编译 0 error + Mock 全链路验证 + 还原 Unity 副作用 + 文档回写 | 编译日志、台账/计划回写 | 1~1.5h | ✅ 2026-12-25：编译 0 error；`MiniGameServicesSmokeTest.Run` **PASS=25/FAIL=0**（caps/prepare/show ended/cancel/no-fill/banner 生命周期/插屏/预留 UNSUPPORTED/reqId 容错/缓存键）；事件回传运行时链路（Fire→Lua）留 S2 playmode/T3 真机；ProjectSettings 宏噪声已还原 |

**S1 实现期核实的事实（修正/细化设计）：**
- **事件桥全链路已核实**：C# `GameEntry.Event.Fire(EventId, string)` → `EventComponent.HandleEvent` → **无条件** `GameEntry.Lua.DispatchCSEvent(id, userData)` → Lua `GameMain.DispatchCSEvent` → `EventManager:DispatchCSEvent` → messenger 广播。且 `GameEntry.Event = new EventComponent(AllowNoHandler | AllowMultiHandler)`（GameEntry.cs:78）——**无 C# handler 不抛异常**。D2-b 时「Fire 无订阅者抛异常」的担忧对 GameEntry.Event 不成立（当时看的是 GameFramework EventPool 的默认模式）；D9「Lua 启动即订阅」仍保留为防御性纪律。
- **MOCK_BACKEND 宏当前未定义**：Mock 装配改为 `UNITY_EDITOR` 恒 Mock（Editor 即开发环境）；生产 WebGL 未装配平台适配器时回 UNSUPPORTED，**不 mock 生产**。
- **DataCenter 懒加载即单例**：`__index` 元表 require+New+缓存（GuideManager 同款 `BaseClass("XxxManager")` 不带 Singleton），MiniGameManager 沿用；方法风格①（local function + 末尾导出）。
- **Lua JSON 用 rapidjson**（DataConfig/NetworkManager 同款）；Lua 调 SDK 用 `CS.GameEntry.Sdk:SendDataToNative/GetDataFromNative(key, "")`。
- **广告不做登录前置拦截**（四端广告皆不强制登录）；`NotLogin` 错误码预留，§2 架构图该职责标注延后。

### 9.2 S2 执行排期（2026-12-25 开工，合计 ~7h ≈ 1 人日）

| 子任务 | 内容 | 产出 | 估时 | 状态 |
|---|---|---|---|---|
| S2.1 | conventions 摸底：UI MVC/Toast/配置表格式/事件桥/启动链 | 事实清单（见下） | 0.5h | ✅ 2026-12-25 |
| S2.2 | `MiniGameAdConfig` 配置表（mock/taptap/wechat/douyin/4399 × reward/banner/interstitial × unitId × 开关）+ `TableName` 常量 + MiniGameManager 配置读取（GetAdConfig/GetAdUnitId/IsAdEnabled）+ `RequestRewardAd` 编排（未就绪先 prepare→show，ended==true 时 `PostEventLog.Record("ad_reward_grant")` 埋点） | `minigame_ad_config.lua`、`EnumType.lua`、`MiniGameManager.lua` | 1.5h | ✅ 2026-12-25 |
| S2.3 | 广告入口接线：`LianLianReviveCtrl` 补 WatchVideo/Share/CloseSelf（View 已在调但 Ctrl 缺失——修复断链）；发奖走 RequestRewardAd(sceneTag=lianlian_revive)，ended 才 Broadcast `LianLian_Revive`；CANCEL/NO_FILL/CONFIG/NETWORK 降级提示走 LianLianToast；View OnEnable 按 caps+配置显隐 VideoBtn 并预热 prepare；`LianLianPlayView/Ctrl` 补 `LianLian_Revive` 监听→`LianLianManager:revive()`（原广播无消费者，断链） | Revive Ctrl/View、Play View/Ctrl | 1.5h | ✅ 2026-12-25 |
| S2.4 | playmode 全流程验证工具：launcher 场景进 playmode→等启动完成→DoString 驱动（开 Revive 窗→WatchVideo→断言 revive_times/hp/窗口销毁；cancel 不发奖；no-fill 提示；caps=false 隐藏按钮）；覆盖 S1 遗留的 Fire→DispatchCSEvent→Lua 运行时段 | `MiniGameAdFlowPlaymodeTest.cs`（菜单+批处理） | 2.5h | ✅ 2026-12-25：playmode PASS=13/FAIL=0 |
| S2.5 | 批处理编译 0 error + luac -p + 还原 Unity 副作用 + 文档回写 | 编译日志、台账/设计稿回写 | 1h | ✅ 2026-12-25：编译 0 error、luac 全过、宏噪声已还原 |

**S2.1 摸底核实的事实：**
- **广告入口现成**：`LianLianRevive`（复活弹窗，Dialog 层，prefab 已在）View 调 `ctrl:WatchVideo/Share/CloseSelf`，但 Ctrl 只有 `ReviveByVideo/ReviveByShare/GiveUp`（TODO 占位）——方法名断链，S2 修复并接广告。
- **复活事件断链**：`LianLian_Revive` 广播全工程无监听者；`LianLianManager:revive()` 已存在（revive_times+1、hp 回满、广播 HpUpdate）。S2 在 LianLianPlayView 补监听→PlayCtrl:Revive()。
- **Ctrl 无状态纪律**：UIBaseCtrl 空基类，调试模式强制 Ctrl 不存变量——广告 pending 状态全部放 MiniGameManager.pending（S1 已有），Ctrl 只传闭包。
- **配置表格式**：`Assets/Main/DataTable/Lua/LuaDatatable/*.lua`（index 列映射 + data 行数组，Theme_Config 同款）；CustomLoader Editor 根路径含 `/Main/DataTable/Lua/`；`LocalController:instance():visitTable(TableName.X, function(id, lineData) ... return true 停止 end)`，lineData 经元表 `lineData.列名` 直读。
- **caps.platform="mock"（Editor）**：配置表必须含 mock 平台行，否则 Editor 下 IsAdEnabled 恒 false。
- **Toast**：`UIManager:OpenWindow(UIWindowNames.LianLianToast, {desc=..., duration=1.5})` 自动关闭。
- **埋点**：`PostEventLog.Record(action, p1, p2)` 全局可用（Global.lua 加载，委托 CS.PostEventLog.Record）。
- **事件链时延**：`SendDataToGame` 入队 → `Sdk.OnUpdate`（GameEntry.Update 每 0.25s 慢逻辑）才 HandleEvent→Fire→Lua；playmode 断言必须跨帧轮询，不能同步断言。
- **启动链可批处理 playmode**：AppStartupLoading 简化版十状态直通（ConnectGame/Login 直接标记完成，PushInit 走 MockServer），末态开 LianLianMain+LianLianDebug，无后端依赖；launcher 场景 `Assets/launcher.unity`。
- **窗口访问**：`UIManager:GetWindow(name)` → window.View.ctrl；窗口创建异步（LoadResAsync），断言前需等 View.activeSelf。

> ⚠️ 上述 S2.1 事实中 LianLian 相关条目（广告入口/复活事件/Toast/启动链末态）已随 master 合并失效，见 §9.3；其余（Ctrl 无状态/配置表格式/caps.platform/埋点/事件链时延/窗口访问）仍有效。

### 9.3 master 合并与广告入口 Demo 迁移（2026-12-28）

**背景**：master `b4dfe6f`（12-24）用 Demo 演示流程整体替换 LianLian 模块（521 文件，-48712 行），启动链末态改开 `DemoLoading`（1.5s→`DemoMain`）；S2（12-25）广告入口恰落在 LianLianRevive。合并 origin/master 6 提交（merge `b885210`，含美术规范文档×2、数据表规范+xlsx2json 工具×3），接受 LianLian 删除，广告入口迁 Demo。**服务层（C# MiniGameServices/MiniGameManager/配置表/EventId/SDKManager）零改动**。

| 项 | 落点 | 说明 |
|---|---|---|
| 广告入口 | `UI/Demo/DemoMain/DemoMainView.lua` + `DemoMain.prefab` | prefab 克隆 QuickBtn 子树加 `Content/AdBtn`（锚点 y=0.22，绿底，文案"看视频得奖励"）；Demo View-only 惯例（Ctrl=nil）：OnEnable 按 `IsAdEnabled("reward")` 显隐 + 预热 prepare；`OnAdClick`→`RequestRewardAd("reward","demo_main",cb)`，ended==true→DemoTips 奖励文案，否则 `GetAdErrorDesc` 降级 |
| 通用降级文案 | `MiniGameManager:GetAdErrorDesc(errCode)` | 错误码 0~9→文案映射收进管理器（0 返回 nil，99 等未知码兜底"广告播放失败"），业务侧不再各自维护——兑现 S2 提交说明中"第二个广告场景出现时再抽"的约定 |
| DemoTips | `UI/Demo/DemoTips/`（Config+View+prefab，Dialog 层，UIWindowNames/UIConfig 已注册） | 轻量提示弹窗：读 userdata.desc，1.5s 自动关闭，点遮罩提前关闭；prefab 克隆 DemoQuick |
| playmode 验收 | `MiniGameAdFlowPlaymodeTest.cs` | 改驱动 DemoMain.OnAdClick；钩子捕获 OpenWindow(DemoTips)/PostEventLog.Record/MiniGameServiceHandle；**PASS=9/FAIL=0、0 异常**（发奖/cancel/no-fill/caps 显隐+恢复） |

**合并冲突处理**：`.gitignore`/`Assets/CLAUDE.md` 内容冲突（前者两段都留；后者目录树根名保 `unity-framework/`、美术规范示例取 master 新版 `_Art_Demo`）；4 个 LianLian 文件 modify/delete 接受删除；`GameMain.lua`/`EnumType.lua` 自动合并正确（MiniGameManager Init/Delete 与 TableName.MiniGameAdConfig 保留，LianLianManager 引用随 master 删除）。

**发现的坑（重要）**：
- **UICommonMessageBar 不可用**：4 个嵌套 prefab guid（`dfc88739…`/`33d7bcc7…`/`24bec883…`/`2a036c05…`）在 master 与分叉点均不存在（SLG 组件早删），开窗即 `MissingComponentException`（占位节点有 Graphic 无 CanvasRenderer，GraphicRaycaster 每帧报错）+ BarItem AddComponent 失败。迁移初版用 `UIUtil.ShowAlHelpTips` 降级提示，playmode 暴露后改自建 DemoTips。**将来修复通用消息条需先重建嵌套 prefab**。
- **数据表新规范**：master 引入 `Assets/.claude/datatable-pipeline.md` + `Tools/xlsx2json`（excel 源→导出流水线，生成物禁止手改），但仓库尚无 `excel/` 源目录（来源分支名 datatable-rules-only）。`minigame_ad_config.lua` 目前手写，格式与生成物完全一致（c_sound.lua 同款 index+data），流水线就绪后补 excel 源走工具导出即可无缝替换。
- **Unity 副作用**：playmode 渲染回写字体图集（NotoSansSC-Bold SDF.asset）与 ProjectSettings 宏噪声，均已还原；master 带入的 CLAUDE.md 文件由 Unity 补生成 meta 后入库。

---

## 10. 预留设计：云存档 / 排行榜 / 成就（本期不实现，D11）

> 本节保留 2026-12-25 已完成的事实核查与设计结论，**将来接入时直接消费，不必重新调查**。命令前缀 `MG_CLOUD_* / MG_RANK_* / MG_ACHV_*` 已预留，本期调用回 UNSUPPORTED。

### 10.1 能力矩阵（已核实）

| 能力 | 微信 | 抖音 | TapTap | 4399 |
|---|---|---|---|---|
| **云存档（完整存档）** | ❌ 无原生 API | 🟡 仅 KV 云存储（value ≤1KB，装不下完整存档） | ✅ **原生存档管理**（创建/更新/列表/数据/封面/删除） | ❌ 无 |
| **排行榜** | 🟡 仅好友/群榜，**开放数据域 sharedCanvas 渲染，数据不可出域** | 🟡 三路径：平台通用组件（免开发）/ `tt.setImRankData+getImRankList`（宿主页）/ 开放数据域好友榜 + 数据分组 | ✅ **数据型 API**（提交/读取/我的/附近排名，可拿数据自绘 UI） | ❌ 无 |
| **成就** | ❌ 无 | ❌ 无 | ✅ 原生成就管理器（解锁/递增/展示面板/Toast） | ❌ 无 |

**三个决定将来架构的差异点（结论保留）：**

1. **排行榜有两种根本不同的形态**：TapTap 是「数据 API」（分数可回传 Lua 自绘 UI）；微信/抖音好友榜是「开放数据域视图」（关系链数据封闭在独立 JS 域，只能渲染到 sharedCanvas 上屏，**一个字节都拿不出来**）。统一接口必须同时容纳 `data` 与 `nativeView` 两种模式（原 D10）。
2. **云存档只有 TapTap 有原生完整能力**。微信/4399 必须走自有服务端降级；抖音 KV 只够放排行榜分数和轻量进度（key≤128B、key+value≤1024B、单用户≤128 对，官方口径）。→ 云存档接口必须带 **Provider 切换**（native / server / local / mock，原 D7）。
3. **成就只有 TapTap 有原生面板**。四端一致的成就判定只能放在 Lua（数据驱动）/服务端，平台层只负责「解锁记录与展示」；需要 **游戏成就 id ↔ 平台成就 id 映射表**（原 D8）。

### 10.2 TapTap 已核实的 C# API（2.0.22 包内，源码封装）

| 服务 | 入口 | 关键类型 / 字段 |
|---|---|---|
| 云存档 | `TapCloudSave.Setup/CreateArchive/UpdateArchive/GetArchiveList/GetArchiveData/GetArchiveCover/DeleteArchive`（`TapExt.cs`） | `CloudSaveCallback<T>{onSuccess:Action<T>, onFailure:Action<int,string>}`；`CloudArchive{archiveId(UUID), fileId, name, description, data(string), cover(base64), createTime/modifyTime(long), size(int)}`；失败 `CloudSaveFailureResponse{code, message{errno,errMsg}}`。运行时 `tap.getCloudSaveManager()`，基础库 2.0.0，全局单例 |
| 排行榜 | `Tap.GetLeaderBoardManager/OpenLeaderboard/SubmitScore/LoadLeaderboardScores/LoadCurrentPlayerLeaderboardScore/LoadPlayerCenteredScores` | `SubmitScoreOption{scores:List<ScoreItem{leaderboardId, score:long}>, callback}`；`LoadLeaderboardScoresOption{leaderboardId, nextPage?, collection, periodToken?, callback}`；`LeaderboardCallback<T>{onSuccess, onFailure(int,string)}`；`SubmitScoresResponse.Item{leaderboardId, openid, periodToken, scoreResult{newBest, rawScore, scoreDisplay}, unionid}`。基础库 1.8.0；**好友关系需在后台「隐私保护指引」增加「好友关系」信息类型** |
| 成就 | `TapAchievement.Setup/RegisterCallBack/UnRegisterCallBack/Unlock/Increment/ShowAchievements/SetToastEnable` | `AchievementManagerOption{enableToast}`；`AchievementListener{success:Action<{code, result:AchievementResult{achievementId, achievementName, achievementType(NORMAL/PLATINUM), currentStep}}>, fail:Action<{achievementId, errorCode, errorMsg}>}`；错误码 80000 未初始化 / 80001 区域不支持 / 80002 未登录 / 80010 无权限 / 80020 非法请求 / 80030 网络 / 80100 未知；成功 70001 解锁 / 70002 递增 |

### 10.3 契约草案（接入时按此建接口，细节以届时官方教程复核为准）

**命令**：

| 服务 | 命令 | 入参（json） | 结果 payload |
|---|---|---|---|
| 云存档 | `MG_CLOUD_SETUP` | `{}` | `{ok}` |
| | `MG_CLOUD_LIST` | `{}` | `{archives:[Archive]}` |
| | `MG_CLOUD_GET` | `{archiveId, withCover?}` | `{archive:Archive, data}` |
| | `MG_CLOUD_CREATE` | `{name, desc?, data, cover?}` | `{archive:Archive}` |
| | `MG_CLOUD_UPDATE` | `{archiveId, data, name?, desc?, cover?, expectUpdatedAt?}` | `{archive:Archive, conflict?}` |
| | `MG_CLOUD_DELETE` | `{archiveId}` | `{ok}` |
| 排行榜 | `MG_RANK_SUBMIT` | `{boardId, score, extra?}` | `{newBest, scoreDisplay, rank?}` |
| | `MG_RANK_LOAD` | `{boardId, period?, page?, pageSize?}` | `{entries:[RankEntry], nextPage?}` |
| | `MG_RANK_LOAD_MINE` | `{boardId, period?}` | `{entry:RankEntry}` |
| | `MG_RANK_LOAD_AROUND` | `{boardId, period?, count?}` | `{entries:[RankEntry]}` |
| | `MG_RANK_SHOW_VIEW` | `{boardId, view:{x,y,w,h}}` | `{ok}`（nativeView 模式） |
| | `MG_RANK_HIDE_VIEW` | `{}` | `{ok}` |
| | `MG_RANK_SET_GROUP` | `{groupId}` | `{ok}`（抖音分组榜，须在 SUBMIT 前） |
| 成就 | `MG_ACHV_SETUP` | `{enableToast?}` | `{ok}` |
| | `MG_ACHV_UNLOCK` | `{achievementId}` | `{ok, native?}` |
| | `MG_ACHV_INCREMENT` | `{achievementId, steps}` | `{currentStep}` |
| | `MG_ACHV_SHOW` | `{}` | `{ok}`（TapTap 原生面板；其他平台由 Lua 自绘） |
| | `MG_ACHV_TOAST` | `{enabled}` | `{ok}` |

**数据模型**：

```
Archive   { id, name, desc, data(string,JSON), cover?(base64), updatedAt(ms), size }
RankEntry { rank, uid, nickname?, avatar?, score(long), display?, extra?(json string) }
Achievement { id, name, type("normal"|"platinum"), unlocked(bool), currentStep, totalStep? }
```

**caps 预留段**：`cloud.mode: native|server|local|mock|none`；`rank.mode: data|nativeView|both|none`；`achv.mode: native|server|local|mock|none`。

**设计要点（结论保留）**：
- 云存档：TapTap 直译 `TapCloudSave.*`（Setup 幂等）；微信/4399 走 ServerProvider（后端未就绪用 LocalProvider，UI 明示「仅本机」）；抖音轻量进度可走 KV、完整存档走 server；更新带 `expectUpdatedAt` 乐观锁，冲突回 `conflict=true` 由 Lua 弹「覆盖/合并/取消」；存档内容 C# 不解析不落日志；单存档默认上限 256KB。
- 排行榜：`data` 模式（TapTap）Lua 自绘；`nativeView` 模式（微信/抖音好友榜）只支持 SUBMIT（写 KV）+ SHOW_VIEW/HIDE_VIEW（`WX.ShowOpenData/HideOpenData` 上屏 sharedCanvas），Load 系回 UNSUPPORTED；抖音 value 自动包 `{"ttgame":{"score":...,"update_time":...}}` 固定格式（适配器负责），分组榜 `tt.setUserGroup` 必须在 SUBMIT 前；**开放数据域 JS 目录 + game.json `openDataContext` 由构建管线注入**（微信/抖音构建器任务）；涉及奖励的排名以服务端结算为准。
- 成就：判定统一 Lua 数据驱动（配置表：id/条件/目标/奖励/平台映射 id），平台只记录/展示；TapTap 需后台先配置成就项并过审，映射缺失回 CONFIG；已解锁重复 Unlock 幂等视为成功。

### 10.4 Lua 预留

- 薄封装：`CloudCreate/CloudList/RankSubmit/RankShowView/AchvUnlock/...`；成就判定引擎（读配置表 → 监听玩法事件累计进度 → 达标调 Unlock/Increment）。
- UI：云存档列表/排行榜（data 自绘 + nativeView 按钮）/成就墙，`UIWindowNames`+`UIConfig` 注册。
- 配置表：`MiniGameRankConfig`（boardId × 平台 id/key × period 映射 × 模式）、`MiniGameAchievementConfig`（游戏成就 id × 条件 × 目标 × 奖励 × TapTap 映射 id）。

### 10.5 后台配置预留（运营）

| 平台 | 配置 |
|---|---|
| TapTap | 排行榜项（leaderboardId）、成就项（achievementId）、云存档开通；**隐私保护指引加「好友关系」**；成就/排行榜白名单测试账号先配 |
| 微信 | 好友榜无需后台榜单配置，KV key 自定义；开放数据域目录随包 |
| 抖音 | 后台「运营能力-排行榜配置」登记 key（value 必须 ttgame 格式）、数据分组配置（如走分组榜） |
| 4399 | 云存档/排行榜/成就走自有服务端 |

### 10.6 服务端降级 API 契约草案（T5+）

```
POST /mg/archive/list      {uid}                    → {archives:[Archive]}
POST /mg/archive/get       {uid, archiveId}         → {archive, data}
POST /mg/archive/create    {uid, name, desc, data, cover?} → {archive}
POST /mg/archive/update    {uid, archiveId, data, expectUpdatedAt?} → {archive, conflict?}
POST /mg/archive/delete    {uid, archiveId}         → {ok}
POST /mg/achv/progress     {uid, achievementId, steps} → {currentStep, unlocked}
POST /mg/achv/unlock       {uid, achievementId}     → {ok}
POST /mg/rank/submit       {uid, boardId, score}    → {rank, newBest}
POST /mg/rank/load         {boardId, period, page}  → {entries:[RankEntry]}
```

### 10.7 预留风险（接入时再处理）

- 微信/抖音开放数据域是独立 JS 运行时，构建管线要注入目录与 game.json 字段；`WX.ShowOpenData` 在 Unity WebGL 的实际渲染路径需先核实。
- TapTap 云存档容量/冲突策略、排行榜 period 语义未逐条核实官方教程，接入时核实回填 caps。
- KV 1KB 限制装不下完整存档（已分流 server/local）。
- 成就/排行榜后台配置与审核周期（运营侧），未配置回 CONFIG。

---

## 11. 风险与待确认（本期广告）

| # | 风险/待确认 | 应对 |
|---|---|---|
| R-A | ~~TapTap 广告参数类型在 dll 中无源码，字段全貌未知~~ **已解除（S1.5）**：反射 dump 全量核实签名（§1.2），typed 实现编译 0 error；注意 Editor 用 editor dll、构建用 runtime dll，BuildAll 时再验一次 | 兜底 jslib 直调运行时 `tap.createRewardedVideoAd` 保留（ad.js 已证实运行时能力存在） |
| R-C | 抖音 TTSDK C# 覆盖面未知（集合未安装） | S4 装包后核实，缺则 jslib；契约不变 |
| R-F | 客户端判 ended 发奖有作弊面 | 一期埋点+限频，T5 服务端权威发奖（契约已预留 `/mg/ad/grant`） |
| R-G | 4399「只做架构」口径 | S5 只落接口+mock，不实接；口径解除再排 |
| R-H | 广告位后台配置与审核周期（运营侧）；微信 UV>1000 门槛 | §7.1 清单先行提交运营；未配置回 CONFIG / caps=false，UI 明示 |

> 预留能力的风险见 §10.7。

---

## 12. 决策记录

| 编号 | 决策 | 状态/理由 |
|---|---|---|
| **D5** | 统一层从 `MiniGameServices` 起步；登录/AuthService 维持现状随 T5。**经 D11 收窄：本期只落广告一个服务** | ✅ D4-a 的细化：能力层四端差异最大、收益最直接；身份层动土成本高且被后端阻塞 |
| **D6** | 广告发奖只认 `ended==true`（TapTap/微信/抖音 isEnded、4399 onComplete）；一期客户端发奖+埋点，T5 切服务端权威发奖 | ✅ 官方口径一致；防作弊留口 |
| **D7** | 云存档 Provider 四态切换 `native/server/local/mock` | ⏸ **预留**（D11 暂不接）：只有 TapTap 有原生完整云存档；契约先行、后端可后接，见 §10 |
| **D8** | 成就判定统一 Lua 数据驱动，平台只记录/展示；游戏成就 id ↔ 平台 id 映射表 | ⏸ **预留**（D11 暂不接）：四端 UI/逻辑一致；符合工程数据驱动规范，见 §10 |
| **D9** | 新增 `EventId.SDK_MiniGameService`，Lua MiniGameManager 启动即订阅；结果双通道（事件+`MG_LAST_RESULT` 缓存） | ✅ Fire 无订阅者抛异常（D2-b 已验证）；双通道与现有风格一致 |
| **D10** | 排行榜双模式 `data / nativeView` 一等公民，caps 驱动 Lua UI 形态 | ⏸ **预留**（D11 暂不接）：微信/抖音关系链数据不可出域是平台硬约束，见 §10 |
| **D11** | **范围收窄（2026-12-25 用户拍板）：云存档/排行榜/成就暂不接，本期只接广告**。三能力的事实核查/契约草案/设计要点保留在 §10，命令前缀预留（调用回 UNSUPPORTED），不建接口/适配器方法/Lua UI/配置表，避免死代码；将来按 §8 SOP 接入，架构零改动 | ✅ 分期从「四能力 S1~S5」缩减为「广告 S1~S5」，S1 估时 2~3 → 1~1.5 人日 |