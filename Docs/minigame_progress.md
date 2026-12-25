# 多平台小游戏进度台账

> 对应计划：[minigame_plan.md](./minigame_plan.md) · [minigame_technical_design.md](./minigame_technical_design.md)
> 分支：`feature/minigame-step0` · 更新：2026-12-25
> **当前口径：只做架构，不做 4399 实际对接。** 4399 只落「平台接口 + JS 桥接 + 构建/注入/校验流程」，不联调真实登录、不接上报调用点、不接支付/广告/分享真机。
> 标记：✅ 完成 · 🟡 骨架/部分 · ⛔ 阻塞 · ❌ 未开始

---

## 0. 一句话现状

四平台的**文档规划**与**4399 的架构骨架**已完成，代码可通过 Unity 批处理编译（0 error）；但**一条 WebGL 产物都还没产出**——基线卡在自定义 XLua C 扩展源码缺失（原生链接阶段），微信/抖音/TapTap 的平台层也还没动。

---

## 1. 已完成

### 1.1 文档（✅）

| 项 | 位置 | 提交 |
|---|---|---|
| 四平台总计划（含 4399 明细 10 小节、四平台矩阵、流水线、风险、里程碑 Phase 4b、附录 B.3/C） | `Docs/minigame_plan.md` | `68847e0`、`8eca32b` |
| 四平台技术设计（`MiniGame4399` 枚举/`MiniGame4399BuildInfo`/4.5 Runtime/12.5 构建/Step 0-11/15.5 验收） | `Docs/minigame_technical_design.md` | `68847e0`、`8eca32b`、`02c5bba`（同步落点） |
| Step 0 清单/发现/环境报告/构建报告 | `Docs/minigame_step0_{spike,findings,report,build}.md` | `6b83341` |

### 1.2 Step 0 自动化诊断（✅）

| 项 | 位置 |
|---|---|
| 诊断工具（菜单 + 批处理 `MiniGame.Step0.Step0Diagnostics.RunAll`，548 行） | `Assets/Editor/MiniGameStep0/Step0Diagnostics.cs` |
| XLua 的 WebGL 适配（GenConfig WebGL-safe、`UnityPing` 降级、`NetProxy` 屏蔽） | `eb66b55` |
| 从上游补入 XLua Lua 核心源码（77 个文件） | `WebGLPlugins/` |

### 1.3 4399 架构骨架（✅ 仅架构，未联调）

| 项 | 位置 | 说明 |
|---|---|---|
| Package 集合 | `Packages/minigame/manifest.4399.json` | = `base`，无任何小游戏 Unity 包 |
| JS 桥接 | `Assets/Plugins/WebGL/MiniGame4399JsLib.jslib` | `dh_available / dh_get_version / dh_get_system_info / dh_call / dh_poll / dh_register_lifecycle`；响应走**队列 + 轮询**（现工程无 `SDKManager` 同名 GameObject，`SendMessage` 写法断链） |
| 平台实现 | `Assets/Main/Scripts/Framework/SDKManager/PlatformMiniGame4399.cs` | `IPlatformNative` 实现，宏 `UNITY_WEBGL && MINIGAME_4399`；`InitPlatform` 探测 `window.__DH_SDK__`，缺失即失败不静默游客 |
| 平台能力 | 同上 | `SignIn`（login 探测，业务身份取 `openId`，`accountId` 另存）、`SignOut`（4399 无 logout，只清本地）、`UploadRoleInfo`（四个 type）、`TrackEvent`、`Pay`（透传，发货以服务端为准）、`GetDataFromNative`（版本/包名/deviceId）；`token/sign/code` 只存私有字段，不进日志与回调 |
| 枚举与装配 | `IPlatformNative.cs` / `SDKManager.cs` | `GamePlatform`、`LoginPlatform` 补 `Douyin / TapTap / MiniGame4399`；`Initialize` 增加 `#elif UNITY_WEBGL && MINIGAME_4399`；`OnUpdate` 每帧 `Tick()` 轮询 |
| BuildProfile | `Assets/Editor/PlatformBuild/MiniGame4399BuildInfo.cs` | ScriptableObject（`Create > MiniGame > 4399 Build Info`）：SDK 版本/文件、`gameAppId`、`appId`、`packageName`、渠道号、4 个 requests 域名 |
| 构建器 | `Assets/Editor/PlatformBuild/MiniGame4399Builder.cs` | 菜单 `Build/4399/1.构建 WebGL` · `2.注入 SDK 到已转换产物` · `3.校验产物`；注入 `game.js` 顶部 SDK 段、拷贝单文件 SDK、写 `dh-sdk-version.txt`（版本 + sha256）、幂等跳过 |
| 注入模板 | `Assets/Editor/PlatformBuild/Templates/minigame4399.game.js.template` | 占位符 `__DH_SDK_OPTIONS__` / `__DH_SDK_JS_FILE__` |
| 产物校验 | `MiniGame4399Builder.Validate` | 注入段在最前、`__DH_SDK__` 存在、占位符无残留、无 `wx./tt./tap.`、SDK 文件存在、`dh-sdk-version.txt` sha256 与版本一致 |
| 文档同步 | `Docs/minigame_technical_design.md` 4.5 / 12.5 | jslib 实际入口、`Platform*` 落点、凭据不落日志约定 |

### 1.4 Package 集合（四平台构建隔离）（🟡 文件齐、未真机验证）

| 项 | 位置 | 说明 |
|---|---|---|
| 集合清单 | `Packages/minigame/manifest.{base,wechat,douyin,taptap,4399}.json` | `taptap` = base + `com.taptap.minigame`（git tag `#2.0.22`，官方仓库最新）；`douyin` = base（BGDT/TTSDK 走 `.unitypackage` 进 `Assets/`，不走 UPM）；`4399` = base |
| 切换脚本 | `Packages/minigame/switch_package_set.sh <set> [--clean]` | 校验目标合法 + 拒冲突（wx 与 taptap 同包）→ 检查 Unity 未运行 → 复制 manifest → 删 `packages-lock.json` → `--clean` 删 `Library/`；已幂等（同内容跳过） |
| 编辑器切换 | `Build/Package Set/Switch To/` 下五个菜单项（Base / WeChat / Douyin / TapTap / 4399） | `PackageSetValidator.SwitchTo`，只写 manifest + 删 lock，需重启 Unity |
| 编辑器校验 | `Assets/Editor/PlatformBuild/PackageSetValidator.cs` | `DetectCurrent()` 推断当前集合；`ValidateFor(target)` 返回问题列表（wx/tap 互斥、minihost 存在、缺必需包） |
| 构建前守卫 | `MiniGame4399Builder.BuildWebGL` | 非 4399/base 集合直接失败 |
| 包说明 | `Packages/minigame/README.md` | 五集合表 + 两种切换方式 + 注意事项 |

验证：Unity 2022.3.62f3c1 批处理编译 0 error；`switch_package_set.sh wechat` 幂等实测通过；**TapTap 插件未实际安装/解析，`manifest.taptap.json` 未跑过真实 Package 还原**（需切集合后开 Unity 验证）。

### 1.5 验证记录

| 验证 | 结果 |
|---|---|
| Unity 2022.3.62f3c1 批处理编译（`-batchmode -quit`，2026-12-24） | ✅ `exit=0`，0 error |
| `PlatformMiniGame4399.cs` 的编译覆盖 | ✅ 用「临时把宏放宽为 `UNITY_EDITOR \|\| (UNITY_WEBGL && MINIGAME_4399)`」编过一次后已还原（该文件在 Editor 下不参与编译） |
| 真机 / 模拟器 / WASM 链接 / jslib 实际编译 | ❌ 未验证（缺 SDK 文件与 WebGL 产物，且按当前口径不对接） |
| 构建器注入与校验的实跑 | ❌ 未跑（没有 `dh-mini-sdk-for-4399-*.js`，也没有已转换的 `game.js`） |

---

## 2. 未完成

### 2.1 P0 · 阻塞

| 项 | 状态 | 说明 |
|---|---|---|
| WebGL 基线链接 | ⛔ | 20+ undefined symbol，全部来自项目自定义 C 扩展：`BinToStackTable`、`ZLibCompress*`、`InitProfileDelegate`、`RegisterUnityLogger`、`loadPbSchemeBinary`/`pbn_*`、`luaopen_pb/pbnode/rapidjson/lpeg/mpack/split/native`、`xluaL_loadfile`。`xlua_webgl.cpp` 的 include 只有 Lua 核心 + `i64lib` + `perflib` + `xlua.c`，缺 cutils / pbnode / protobuf / rapidjson / lpeg / mpack / split / native 的 C 源码；仓库只有 Android/iOS 预编译库 |
| WebGL 最终产物 | ❌ | 基线不通，四端产物一个都没有 |
| `dh-mini-sdk-for-4399-*.js` | ❌ | 需 4399 侧提供。目前 `dhMiniSdkFile` 未指定，构建器第 2 步会直接失败（按“只做架构”口径，暂不需要拿到） |
| 4399 转换工具形态/产物结构/包体上限/是否有 CLI | ❌ | `mga.5054399.net/docs/developer/` 抓取被 514 限流，全部未知；当前按「手动转换 → 注入 → 校验」半自动 |
| 抖音 TTSDK/BGDT、TapTap 插件 | ❌ | manifest 已备（`manifest.douyin.json`/`manifest.taptap.json`），但插件本身未安装、未真实解析；TapTap 需先卸载微信 SDK 再切集合 |

### 2.2 P1 · 平台层与架构后续

| 项 | 状态 | 说明 |
|---|---|---|
| `PlatformWebGL`（微信） | 🟡 | 半成品：`InitPlatform` 只打日志；`SignIn` 调 `wx_Login("SDKManager","OnWxLoginCallback")`，而 `SDKManager` 里**没有** `OnWxLoginCallback` 方法（回调断链）；`SendMessage("SDKManager",...)` 依赖场景同名 GameObject，当前不存在 |
| `PlatformServices` / `AuthService` / `IAuthProvider` / `IAuthBackend` / `MiniGameBridge` 统一层 | ❌ | 设计文档有，代码一行未落；当前 4399 直接落在 `PlatformMiniGame4399 : IPlatformNative` 上，与设计的分层还有距离 |
| 抖音平台实现 | ❌ | 未开始 |
| TapTap 平台实现 | ❌ | 未开始 |
| 4399 激励视频 / 分享 | ❌ | 接口留白，未实现（`createRewardedVideoAd` 全局单例、`share` 无参数） |
| 4399 支付 | 🟡 | 仅 `dh_call("pay")` 透传；未接服务端回调验签（`MD5(accountId+areaId+orderPrice+orderId+orderTimestamp+itemId+channelId+appkey)`）、未做幂等/补单 |
| 4399 `uploadRoleInfo` 调用点 | 🟡 | API 已备（四个 type），**尚未接入玩家流程**（登录/建角/升级/支付后各上报一次） |
| 4399 心跳 | 🟡 | `heartbeatEnable=true` 由注入参数下发；心跳实际是否发出未验证 |
| 4399 生命周期事件 | 🟡 | jslib 转 `onMiniGame4399Lifecycle` 到 `SendDataToGame`，**无消费方**，未接 `IPlatformLifecycleListener`（该接口尚未建） |
| 4399 隐私授权 | ❌ | 4399 文档“隐私指引暂无说明”，先按自有弹窗兜底，待向对接人确认 |
| WebSocket/SFS 网络适配 | 🟡 | `WebSocketNetProxy` 存在，但同样依赖 `SendMessage("SDKManager",...)`，且帧解析未验证 |
| 资源加载 HTTP 化 | ❌ | 未开始 |

### 2.3 P2 · 纵切与发布

- ❌ 四端纵切（平台登录 → 进游戏 → 资源 → 断线重连）
- ❌ 包体/分包（微信 20MB、抖音 100MB、TapTap 60MB + Wasm 分包、4399 上限待确认）
- ❌ CI 四目标流水线、产物归档/校验和
- ❌ 合规材料（备案、版号、实名/防沉迷、隐私政策）与提审
- ❌ 4399 角色上报/支付/广告的服务端侧（登录验签 `Check_Login_DH_V2.aspx`、支付回调）——本期不接真实服务端

---

## 3. 决策记录

| 日期 | 决策 | 影响 |
|---|---|---|
| 2026-12-24 | 4399 作为第四平台纳入规划 | 四平台矩阵、`MINIGAME_4399` define、`manifest.4399.json`、Phase 4b |
| 2026-12-24 | **4399 当前只做架构，不做实际对接** | 代码只落接口/桥接/构建/校验；不拿 SDK 文件、不联调登录与上报、不接支付/广告/分享；`uploadRoleInfo` 调用点后置 |
| 2026-12-24 | 4399 的 JS→C# 响应改「队列 + 轮询」 | 替代文档里的 `SendMessage("MiniGameBridge",...)`；规避现工程无同名 GameObject 的断链问题 |
| 2026-12-24 | 4399 凭据不落日志 | `token/sign/code` 只存私有字段，`onSignInCallback` 只回非敏感字段（`SDKManager.HandleEvent` 会整体打日志） |
| 2026-12-25 | Package 集合改为脚本 + 编辑器双通道，构建前强校验 | `manifest.taptap.json` 锁 `com.taptap.minigame` 标签 `2.0.22`；`manifest.douyin.json` = base（TTSDK 不走 UPM）；`MiniGame4399Builder` 构建前校验集合 |

---

## 4. 下一步（建议顺序）

1. **解 P0**：补齐自定义 XLua C 扩展源码到 `WebGLPlugins/` 并加入 `xlua_webgl.cpp` include，重跑 base WebGL 构建，把 `minigame_step0_build.md` 跑成 `Succeeded`。
2. 基线通了再谈平台：按设计补 `PlatformServices` / `AuthService` / `MiniGameBridge` 统一层，把 4399 的 `PlatformMiniGame4399` 收编为 `MiniGame4399Runtime`（现落点保留即可）。
3. 微信纵切（纵切通了，4399 的登录/上报调用点照同一套接上）。
4. 等 4399 侧给 SDK 文件与转换工具/包体规则，再启动 Phase 4b 真机联调。
