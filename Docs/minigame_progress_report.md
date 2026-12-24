# 多平台小游戏（微信 / 抖音 / TapTap / 4399）进度汇报

> 汇报日期：2026-12-24 · 分支：`feature/minigame-step0` · 工程：`unity-framework`（Unity 2022.3.62f3c1）
> 详细台账：[minigame_progress.md](./minigame_progress.md) · 计划与技术设计：[minigame_plan.md](./minigame_plan.md) / [minigame_technical_design.md](./minigame_technical_design.md)
> **本期口径：只做架构，不做 4399 实际对接**（不拿 SDK 文件、不联调登录/上报/支付/广告/分享）

---

## 一、总体结论

| 事项 | 状态 | 说明 |
|---|---|---|
| 四平台方案与设计 | 🟢 完成 | 4399 已按「一套代码、构建隔离、差异只在平台层」三原则纳入，成为第四平台 |
| 4399 架构骨架 | 🟢 完成 | 平台层 + JS 桥接 + 构建/注入/校验，编译 0 error |
| WebGL 基线构建 | 🔴 阻塞 | 卡在自定义 XLua C 扩展源码缺失，原生链接 20+ undefined symbol；**四端产物一个都还没产出** |
| 微信 / 抖音 / TapTap 平台层 | ⚪ 未开始 | 微信 `PlatformWebGL` 仍是半成品且回调断链；抖音、TapTap 未动 |

一句话：**文档与 4399 的架构路线已定且可编译，但“能跑的小游戏包”还差 WebGL 链接这一道硬门槛。**

---

## 二、本期完成

### 2.1 规划与技术设计（文档）

| 交付 | 内容 |
|---|---|
| `Docs/minigame_plan.md`（1579 行） | 四平台矩阵、能力对照（17 项）、4399 平台明细（接入形态 / 构建产物 / 登录支付 / 广告上报 / 网络域名 / 生命周期 / 评审要点）、改造清单、四平台流水线、合规与测试矩阵、风险登记、里程碑（含 Phase 4b）、附录 C 4399 API 速查 |
| `Docs/minigame_technical_design.md`（1479 行） | `PlatformKind` / `MiniGame4399BuildInfo` / 4.5 4399 Runtime / 12.5 4399 构建与产物校验 / Step 0–11 开发步骤 / 15.5 4399 验收 / 附录文件清单 |
| `Docs/minigame_progress.md`（115 行） | 进度台账：已完成 / 未完成（P0/P1/P2）/ 验证记录 / 决策记录 / 下一步 |

### 2.2 Step 0 自动化诊断

- 诊断工具 `Assets/Editor/MiniGameStep0/Step0Diagnostics.cs`（548 行，菜单 + 批处理 `MiniGame.Step0.Step0Diagnostics.RunAll`），已产出环境报告 / 构建报告 / 发现清单 4 份。
- XLua 的 WebGL 适配已修（GenConfig WebGL-safe、`UnityPing` 降级、`NetProxy` 屏蔽），并从上游补齐 XLua Lua 核心源码 77 个文件到 `WebGLPlugins/`（现 66 个文件）。

### 2.3 4399 架构骨架（只架构，不联调）

| 交付 | 内容 |
|---|---|
| `Packages/minigame/manifest.4399.json` | 4399 的 Package 集合 = `base`，不装任何小游戏 Unity 包 |
| `Assets/Plugins/WebGL/MiniGame4399JsLib.jslib` | 操作 `window.__DH_SDK__`：`dh_available / dh_get_version / dh_get_system_info / dh_call / dh_poll / dh_register_lifecycle` |
| `PlatformMiniGame4399.cs`（437 行） | `IPlatformNative` 实现：探测句柄（缺失即失败，不降级游客）、`SignIn`/`SignOut`、`UploadRoleInfo`（四个 type）、`TrackEvent`、`Pay` 透传、设备/版本信息；`token/sign/code` 只存私有字段，**不进日志与回调** |
| 枚举与装配 | `GamePlatform`/`LoginPlatform` 补 `Douyin/TapTap/MiniGame4399`；`SDKManager` 增加 `UNITY_WEBGL && MINIGAME_4399` 分支，`OnUpdate` 每帧轮询 |
| `MiniGame4399BuildInfo.cs` | BuildProfile（SDK 版本/文件、`gameAppId`、`appId`、`packageName`、渠道号、4 个 requests 域名） |
| `MiniGame4399Builder.cs`（314 行） | 菜单 `Build/4399/1.构建 WebGL` · `2.注入 SDK 到已转换产物` · `3.校验产物`；注入 `game.js` 顶部、拷贝单文件 SDK、写 `dh-sdk-version.txt`（版本 + sha256） |
| `Templates/minigame4399.game.js.template` | DHMiniSDK 注入模板（占位符 `__DH_SDK_OPTIONS__` / `__DH_SDK_JS_FILE__`） |
| 产物校验 | 注入段在最前、`__DH_SDK__` 存在、占位符无残留、无 `wx./tt./tap.`、SDK 文件与版本/校验和一致 |

### 2.4 验证情况

- ✅ Unity 2022.3.62f3c1 批处理编译：`exit=0`、0 error（`PlatformMiniGame4399` 用临时放宽宏的方式单独验证过一次，验完已还原）。
- ❌ 未验证：真机 / 模拟器 / WASM 链接 / jslib 实际编译；构建器注入与校验未实跑（缺 SDK 文件与已转换产物）。

---

## 三、关键决策（需团队知悉）

1. **4399 接入形态与前三家完全不同**：无 Unity 插件、无 C# SDK，只有一份单文件 JS（`DHMiniSDK` 2.0.1）；必须在产物入口 `game.js` **最前面**初始化并挂 `window.__DH_SDK__`；运行时 API 是 `gamebox.*`，**不能出现 `wx./tt./tap.`**。
2. **4399 当前只做架构，不做实际对接**：API、桥接、构建流程、产物校验都就位；不拿 SDK 文件、不联调登录/上报/支付/广告/分享，`uploadRoleInfo` 只备了接口、不接玩家流程。
3. **4399 的 JS→C# 响应走「队列 + 轮询」**，替代文档里的 `SendMessage`：现工程没有名为 `SDKManager` 的 GameObject，`SendMessage` 写法实际是断链的（微信链路正因此不通）。
4. **凭据不落日志**：`SDKManager.HandleEvent` 会把回调 JSON 整体打日志，因此 4399 登录回调只回 `uid/displayName/accountId/region/expireTimestamp`，`token/sign/code` 留在平台层内部。
5. **构建必须隔离 Package 集合**：TapTap 插件与 wx SDK / minihost SDK 不能共存；4399 只能用 base。同一 workspace 同时装多个平台插件不成立。

---

## 四、阻塞与风险

| 级别 | 事项 | 影响 | 需要谁 |
|---|---|---|---|
| P0 | WebGL 基线链接失败：缺 `cutils / pbnode / protobuf / rapidjson / lpeg / mpack / split / native` 等自定义 XLua C 扩展源码（仓库只有 Android/iOS 预编译库） | 四端产物全部产不出，后续所有真机验证无法开始 | 引擎/客户端（找母工程源码或备份） |
| P0 | 4399 转换工具形态、产物结构、包体上限、是否有上传 CLI 均未知（官方转换文档抓取被 514 限流） | 4399 工期无法估，目前只能「手动转换 → 自动注入 → 自动校验」 | 运营/发行向 4399 对接人确认 |
| P0 | `dh-mini-sdk-for-4399-*.js` 未入库 | 构建器第 2 步会直接报错（按当前口径暂不阻塞） | 运营/发行索取 |
| P1 | 微信 `PlatformWebGL` 半成品：`SignIn` 回调到不存在的 `OnWxLoginCallback`，`SendMessage` 依赖的 GameObject 不存在 | 微信链路即使包能出也登录不通 | 客户端 |
| P1 | `PlatformServices / AuthService / MiniGameBridge` 统一层未落，4399 目前直接挂在 `PlatformMiniGame4399 : IPlatformNative` 上 | 与设计分层有差距，后续收编需要一次重构 | 客户端 |
| P1 | 4399 激励视频/分享未实现、支付仅透传、心跳与生命周期无消费方、隐私授权 API 未确认 | 属 Phase 4b 真机联调范围 | 客户端 + 4399 对接人 |

---

## 五、下阶段计划

1. **解 P0**：补齐自定义 XLua C 扩展源码到 `WebGLPlugins/` 并加入 `xlua_webgl.cpp` include，重跑 base WebGL 构建，把构建报告跑成 `Succeeded`。（投入最小、解锁最多）
2. 基线通后：按设计补 `PlatformServices / AuthService / MiniGameBridge` 统一层。
3. 微信纵切（登录 → 进游戏 → 资源 → 断线重连）；通了之后 4399 的登录/上报调用点照同一套接。
4. 拿到 4399 的 SDK 文件与转换/包体规则后，再启动 Phase 4b 真机联调（登录验签 `Check_Login_DH_V2.aspx` → `resultCode=10000`、四个 `uploadRoleInfo`、心跳）。

---

## 六、需要团队配合的事项

- **引擎/客户端**：确认自定义 XLua C 扩展（pbnode / protobuf / rapidjson / lpeg / mpack / split / native / cutils）的母工程源码位置或备份，这是当前唯一 P0 技术阻塞。
- **运营/发行**：向 4399 对接人索取 ① `dh-mini-sdk-for-4399-2.0.1.js` ② 转换/发布指南与产物结构、包体上限 ③ 4 个 `requests` 域名 ④ 是否有自动化上传 CLI。
- **服务端**：4399 登录验签接口、支付回调（签名 `MD5(accountId+areaId+orderPrice+orderId+orderTimestamp+itemId+channelId+appkey)`、`repeat` 幂等、`{"status":"ok"}` 应答）后续需排期。
