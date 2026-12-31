# 多平台小游戏进度台账

> 对应计划：[minigame_plan.md](./minigame_plan.md) · [minigame_technical_design.md](./minigame_technical_design.md)
> 分支：`feature/minigame-step0` · 更新：2026-12-30（第 1 档 `android_official` 补齐切平台 + 打包链路，详见 §1.13；未实跑）
> **集合 × 活动目标配对（2026-12-29 新增硬规则）**：装了 `com.taptap.minigame` / `com.qq.weixin.minigame` 时活动构建目标只能是 WebGL，否则编辑器报 `TapTouchInputOverride.cs CS0103: 'Tap' does not exist`（包内两个文件守卫不一致，见 [platform_build_config_design.md](./platform_build_config_design.md) §9.5）。一键配对切换：`Tools/switch_platform.sh <targetKey> --open`。
> **当前口径：只做架构，不做 4399 实际对接。** 4399 只落「平台接口 + JS 桥接 + 构建/注入/校验流程」，不联调真实登录、不接上报调用点、不接支付/广告/分享真机。
> 标记：✅ 完成 · 🟡 骨架/部分 · ⛔ 阻塞 · ❌ 未开始

---

## 0. 一句话现状

四平台的**文档规划**、**4399 的架构骨架**、TapTap 的**平台层（T1）+ 构建器/产物校验（T2）**均已完成；**2026-12-28 落地配置驱动打包（单一配置源 + Runner + 7 档位，见 [platform_build_config_design.md](./platform_build_config_design.md)），并以第一档 `taptap_minigame` 用正式 AppID `1224861` 经 Runner 真实出包**：`../TapTapBuild/game.zip` 16.14MB、`game_wasm_split.zip` 19.03MB、`wasm.br` 8.05MB（`isWasmSplitSupport=true`，**校验 Errors:0 / Warnings:5**，`build-manifest.json` 含 sha256）；`taptap-cli` 已登录（developer `583342`「星轺工作室」，游戏 `1224861`「小满配对」未发布）。P0 的 20+ undefined symbol 被插件 `-s ERROR_ON_UNDEFINED_SYMBOLS=0` 绕过链接；**2026-12-28 17:10 新增 `Tools/wasm_symbol_check.py` 做符号体检，实测扫出 13 个缺失符号（含网络层直接调用的 `pbn_decode`），当前包不可上传、不可上真机；17:22 已把「不可上传」落成上传侧硬门禁（`taptap_upload.sh` 预检 `[1c/4] R1 符号门禁`，绕过需显式 `--skip-symbol-check`），当前口径是先跳过补源码**。仍未做：补齐扩展源码、正式包上传/自测码、真机/模拟器、可选 Wasm 分包优化（>6MB 建议线）；**其余三端（微信/抖音/4399）的语言层与 WebGL 常规构建仍卡在 P0（无该豁免，链接直接失败）**。

---

## 1. 已完成

### 1.1 文档（✅）

| 项 | 位置 | 提交 |
|---|---|---|
| 四平台总计划（含 4399 明细 10 小节、四平台矩阵、流水线、风险、里程碑 Phase 4b、附录 B.3/C） | `Docs/minigame_plan.md` | `68847e0`、`8eca32b` |
| 四平台技术设计（`MiniGame4399` 枚举/`MiniGame4399BuildInfo`/4.5 Runtime/12.5 构建/Step 0-11/15.5 验收） | `Docs/minigame_technical_design.md` | `68847e0`、`8eca32b`、`02c5bba`（同步落点） |
| Step 0 清单/发现/环境报告/构建报告 | `Docs/minigame_step0_{spike,findings,report,build}.md` | `6b83341` |
| 统一服务层设计（**本期只接广告**；云存档/排行榜/成就预留，2026-12-25 定稿待评审，D11 收窄） | `Docs/minigame_services_design.md` | 未提交 |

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
| JS 桥接 | `Assets/Plugins/WebGL/MiniGame4399JsLib.jslib` | `dh_available / dh_get_version / dh_get_system_info / dh_call / dh_poll / dh_register_lifecycle`；响应走**队列 + 轮询**（现工程无 `SDKManager` 同名 GameObject，`SendMessage` 写法断链）。12-28：`dh_register_lifecycle` 改为返回已绑定总数（0~2）并按 `onShow`/`onHide` 分别记位，支持 C# 侧重试（原实现绑定前就置标志位，`gamebox` 晚就绪则永不重绑） |
| 平台实现 | `Assets/Main/Scripts/Framework/SDKManager/PlatformMiniGame4399.cs` | `IPlatformNative` 实现，宏 `UNITY_WEBGL && MINIGAME_4399`；`InitPlatform` 探测 `window.__DH_SDK__`，缺失即失败不静默游客 |
| 平台能力 | 同上 | `SignIn`（login 探测，业务身份取 `openId`，`accountId` 另存）、`SignOut`（4399 无 logout，只清本地）、`UploadRoleInfo`（四个 type）、`TrackEvent`、`Pay`（透传，发货以服务端为准）、`GetDataFromNative`（版本/包名/deviceId）；`token/sign/code` 只存私有字段，不进日志与回调。**12-28 按官方 d.ts 修 4 处契约缺陷**：①`trackEvent` 是**位置参数** `(eventId, eventParams)` 且 2.0.1 已移除 callback，原实现把 `eventName` 塞进单 options 对象 → SDK 会把整个对象当 `eventId`；②`Pay` 补官方必填校验（`itemId`/`itemName`/`itemPrice`/`rate`，`itemPrice` 单位为分）；③`UploadRoleInfo` 的 `areaName` 由 `"1"` 改为 `"1区"`（官方要求大区名称而非 ID）+ `PAY_SUCCESS` 四个必填字段前置校验；④登录解析改为显式判 `code`（官方 success 回调仍可能带非 0 code）+ 结构不符时拒 `MINIGAME4399_LOGIN_BAD_SHAPE`，不再只信 jslib 的 `ok` |
| 枚举与装配 | `IPlatformNative.cs` / `SDKManager.cs` | `GamePlatform`、`LoginPlatform` 补 `Douyin / TapTap / MiniGame4399`；`Initialize` 增加 `#elif UNITY_WEBGL && MINIGAME_4399`；`OnUpdate` 每帧 `Tick()` 轮询 |
| BuildProfile | `Assets/Editor/PlatformBuild/MiniGame4399BuildInfo.cs` | ScriptableObject（`Create > MiniGame > 4399 Build Info`）：SDK 版本/文件、`gameAppId`、`appId`、`packageName`、渠道号、4 个 requests 域名。**12-28：降级为参数载体**——单一事实源改为 `BuildTargetConfig` 的 4399 段（`m4399*` 字段，字段名对齐官方 `dh-mini-sdk-for-4399-2.0.1.d.ts` 的 `Options`），经 `ToMiniGame4399BuildInfo()` 映射；Runner 新增双源守卫（旧 asset 的 `gameAppId`/`appId` 与配置源不一致即拒绝构建） |
| 构建步骤 | `Assets/Editor/PlatformBuild/MiniGame4399Step.cs` | **12-28 新增**：`IBuildStep` 实现，`ResolveStep` 已注册 `MiniGame4399`。只覆盖 WebGL 段（复用 `MiniGame4399Builder.BuildWebGL`），**注入/校验段显式标注为断点**（需外部 4399 转换工具先产出含 `game.js` 的工程）；配置未就绪时返回明确说明而非伪装成功 |
| 构建器 | `Assets/Editor/PlatformBuild/MiniGame4399Builder.cs` | 菜单 `Build/4399/1.构建 WebGL` · `2.注入 SDK 到已转换产物` · `3.校验产物`；注入 `game.js` 顶部 SDK 段、拷贝单文件 SDK、写 `dh-sdk-version.txt`（版本 + sha256）、幂等跳过。**12-28**：产物校验新增 `new DHMiniSDK(` / `globalThis.DHMiniSDK` / `_dhSdk` 三项（官方 Unity 适配模式 + 静态检测器别名） |
| 注入模板 | `Assets/Editor/PlatformBuild/Templates/minigame4399.game.js.template` | 占位符 `__DH_SDK_OPTIONS__` / `__DH_SDK_JS_FILE__`。**12-28**：按官方 Unity 适配模式补挂 `globalThis.DHMiniSDK`（类）+ `globalThis._dhSdk`（实例别名），原 `__DH_SDK__` 保留供 C# jslib 读取 |
| 产物校验 | `MiniGame4399Builder.Validate` | 注入段在最前、`__DH_SDK__` / `_dhSdk` / `DHMiniSDK` 存在、`new DHMiniSDK(` 已执行、占位符无残留、无 `wx./tt./tap.`、SDK 文件存在、`dh-sdk-version.txt` sha256 与版本一致 |
| 文档同步 | `Docs/minigame_technical_design.md` 4.5 / 12.5 | jslib 实际入口、`Platform*` 落点、凭据不落日志约定 |

### 1.4 Package 集合（四平台构建隔离）（🟢 TapTap 集合已实测解析；其余集合仅编译验证）

| 项 | 位置 | 说明 |
|---|---|---|
| 集合清单 | `Packages/minigame/manifest.{base,wechat,douyin,taptap,4399}.json` | `taptap` = base + `com.taptap.minigame`（git tag `#2.0.22`，官方仓库最新）；`douyin` = base（BGDT/TTSDK 走 `.unitypackage` 进 `Assets/`，不走 UPM）；`4399` = base |
| 切换脚本 | `Packages/minigame/switch_package_set.sh <set> [--clean]` | 校验目标合法 + 拒冲突（wx 与 taptap 同包）→ 检查 Unity 未运行 → 复制 manifest → 删 `packages-lock.json` → `--clean` 删 `Library/`；已幂等（同内容跳过） |
| 编辑器切换 | `Build/Package Set/Switch To/` 下五个菜单项（Base / WeChat / Douyin / TapTap / 4399） | `PackageSetValidator.SwitchTo`，只写 manifest + 删 lock，需重启 Unity |
| 编辑器校验 | `Assets/Editor/PlatformBuild/PackageSetValidator.cs` | `DetectCurrent()` 推断当前集合；`ValidateFor(target)` 返回问题列表（wx/tap 互斥、minihost 存在、缺必需包） |
| 构建前守卫 | `MiniGame4399Builder.BuildWebGL` | 非 4399/base 集合直接失败 |
| 包说明 | `Packages/minigame/README.md` | 五集合表 + 两种切换方式 + 注意事项 |

验证（2026-12-25 切到 `taptap` 集合实跑 Unity 批处理）：

- `com.taptap.minigame` **2.0.22 已成功拉取并编译**：`Library/PackageCache/com.taptap.minigame@8edb2ec9aa`，依赖 `com.unity.nuget.newtonsoft-json 3.2.1` 自动装上；产出程序集 `taptap.runtime.dll` / `TapTapMiniGame.dll` / `TapMiniGameTools.Debug.dll`；`exit=0`，0 编译错误。
- `com.qq.weixin.minigame` 已从解析结果移除（lock 中不存在）；包 `package.json` 要求 `unity 2019.4.29f1+`，对 2022.3.62f3c1 无版本告警。
- **坑：删 lock 会让 `#分支` 依赖漂移**。本次清 lock 后 spine 的 `#4.3` 解析到新提交 `a58210a5f2`（4.3.128），其中 `SkeletonAnimation.UsedExternalDeltaTime` 被 `#if USE_THREADED_ANIMATION_UPDATE` 包住，`Assets/Main/Scripts/XLuaGen/Spine_Unity_SkeletonAnimationWrap.cs:414` 引用它 → CS1061 编译失败（与 TapTap 无关）。已把 5 份 manifest 的 spine 锁到原提交 `ce7b5d96fddccf09add094894fed235fb3e8ab97`（即旧 lock 的 hash），重跑后 0 error。
- 另：`com.besty.unity-skills` 的 main 分支也从 `d5637d60` 漂到 `5392f98a`，编译无影响，暂未锁。

### 1.5 TapTap 平台层（T1，✅ 已落，2026-12-25）

> 细化计划与决策：[taptap_implementation_plan.md](./taptap_implementation_plan.md)。当前口径：**D1–D4 全部拍板并落地**（D1-a/D3-a 于 2026-12-25 上午，D2-b/D4-a 于 2026-12-25 下午 T2 完成后补落）。

| 项 | 位置 | 说明 |
|---|---|---|
| 平台实现（T1.1） | `Assets/Main/Scripts/Framework/SDKManager/PlatformTapTap.cs` | `IPlatformNative` 实现，宏 `UNITY_WEBGL && TAPTAP_MINIGAME`；不自研 jslib，直接调官方 `TapTapMiniGame.Tap.*`（插件自带 `TapSDK.jslib` + `TapExtManagerHandler` 回调宿主）；**无 `Tick()`**，不走 `SDKManager.OnUpdate` |
| 登录口径（D1-a） | 同上 | `SignIn` → `Tap.Login(new LoginOption{success,fail,complete})`；成功取 `code`：`_lastCode = code`（私有）、`UID = code`（`OnLoginCallBack` 要 `result["uid"]`）、`HasSignedIn = true`；回 `onSignInCallback{uid,isBind,platform:"taptap",loginType:"code"}`；失败归一化 `TAPTAP_LOGIN_CANCEL`（errMsg 含 cancel）/ `TAPTAP_LOGIN_FAILED` / `TAPTAP_LOGIN_EXCEPTION`（调用异常）/ `TAPTAP_LOGIN_EMPTY_CODE` |
| 其余能力 | 同上 | `InitPlatform`：`Tap.GetSystemInfoSync()` 探活 + 回 `onSDKInit {"1":false}`；`SignOut`：TapTap 无 logout，只清本地回 `onSignOutCallback{code:"1"}`；`Pay/QueryPurchaseOrder/ConsumeProduct`：留白打日志；`GetDataFromNative`：通用键 `PM_getVersionCode`（`Application.version`）/`PF_DisplayName`（暂空，待服务端换 openid）/`PAY_CheckPayEnv`→"0" + D2 的 `TAPTAP_*` 键（下行） |
| D2-b 专属能力命令串（2026-12-25 下午） | 同上 + `SDKManager.HandleEvent` | 不扩 `IPlatformNative`：异步 `SendDataToNative("TAPTAP_CheckSession"/"TAPTAP_GetPrivacySetting"/"TAPTAP_RequirePrivacyAuthorize")` → `Tap.*` 回调 → `onTapTapCheckSession/onTapTapPrivacySetting/onTapTapPrivacyAuthorize` 事件 + 结果缓存；同步 `GetDataFromNative` 读 `TAPTAP_SDK_AVAILABLE/TAPTAP_SESSION_VALID/TAPTAP_PRIVACY_NEED_AUTH`（"1"/"0"/""=未知）与 `TAPTAP_SYSINFO[:key]/TAPTAP_DEVICEINFO/TAPTAP_ACCOUNTINFO/TAPTAP_LAUNCHOPTIONS`（JSON）；`GetPermissionByType` 接隐私缓存（未查过兜底 "1"）；`HandleEvent` 加三个占位 case，**不新增 EventId**（`EventComponent.Fire` 无订阅者会抛异常）。契约详见计划 §2.1 |
| D4-a 架构形态（2026-12-25 下午） | `PlatformTapTap.cs` 类注释 | 维持直接 `IPlatformNative`（与 4399 一致），不搭 `PlatformServices/AuthService` 统一层；四端统一层（T5）时再复核收编 |
| SDKManager 装配（T1.2） | `SDKManager.cs` / `PlatformWebGL.cs` | `Initialize` 在 `#elif UNITY_WEBGL` 前插 `#elif UNITY_WEBGL && TAPTAP_MINIGAME → new PlatformTapTap()`；`PlatformWebGL` 守卫收窄为 `#if UNITY_WEBGL && !MINIGAME_4399 && !TAPTAP_MINIGAME`——TapTap 产物不会再掉进 `wx_*` |
| 日志脱敏（D1） | `SDKManager.HandleEvent` | 打日志前 `MaskSensitiveLogData`：`code/token/sign/session_key/sessionKey/payCode` 值打码成 `********`；TapTap 的 `onSignInCallback` 额外把 `uid` 打码（uid 即一次性 code）；只影响日志文本，回调原始 data 不变 |
| WebGL 宏（T1.3 部分） | `ProjectSettings/ProjectSettings.asset` | WebGL 脚本宏：`…;TAPTAP_MINIGAME;MINIGAME`（Unity 回写的 `MOREMOUNTAINS_NICEVIBRATIONS` 已抹掉）；Editor 注入方法（`ApplyDefineSymbols`）留到 T2.1 |
| 配置资产入库策略（D3-a / T2.4 部分） | `.gitignore` / `Packages/minigame/README.md` | `Assets/TapTapMiniGame/Editor/MiniGameConfig.asset` 入库；仅忽略插件首次 `TapTapUtil.Init()` 自动拷贝的 `Assets/TapTapMiniGame/Runtime/minigame-default/images/`（含 `images.meta`）。asset 本体待插件首次 `Init()` 生成后随 T2 入库 |

### 1.6 验证记录

| 验证 | 结果 |
|---|---|
| Unity 2022.3.62f3c1 批处理编译（`-batchmode -quit`，2026-12-24） | ✅ `exit=0`，0 error |
| 切 `taptap` 集合后 Unity 包解析 + 编译（2026-12-25） | ✅ `exit=0`，0 error；`com.taptap.minigame@2.0.22` 已安装，wx SDK 已移除 |
| TapTap 平台层（T1.1/T1.2 + D1 脱敏）批处理编译（2026-12-25，WebGL 宏含 `TAPTAP_MINIGAME;MINIGAME`） | ✅ `exit=0`，日志 0 条 `error CS`；`Assembly-CSharp.dll` 内确认含 `PlatformTapTap` / `MaskSensitiveLogData`（`Tap.Login/LoginOption/LoginSuccessCallbackResult.code/RequestFailCallbackErr.errMsg` 字段名编译通过）；Unity 回写的 `MOREMOUNTAINS_NICEVIBRATIONS` 已手工抹掉，`ProjectSettings.asset` 仅保留 `TAPTAP_MINIGAME;MINIGAME` 一处改动 |
| `PlatformMiniGame4399.cs` 的编译覆盖 | ✅ 用「临时把宏放宽为 `UNITY_EDITOR \|\| (UNITY_WEBGL && MINIGAME_4399)`」编过一次后已还原（该文件在 Editor 下不参与编译） |
| 真机 / 模拟器 / WASM 链接 / jslib 实际编译 | ❌ 未验证（缺 SDK 文件与 WebGL 产物，且按当前口径不对接） |
| 构建器注入与校验的实跑 | ❌ 未跑（没有 `dh-mini-sdk-for-4399-*.js`，也没有已转换的 `game.js`） |
| TapTap 构建器 T2 批处理编译（2026-12-25） | ✅ `exit=0`，`error CS` 0 条（TapTapBuildInfo / TapTapMiniGameBuilder / TapTapArtifactValidator 三个文件） |
| TapTap XLuaGen 按 WebGL 重生成（2026-12-25） | ✅ `CSObjectWrapEditor.Generator.GenAll`：712 个文件重写，`MaterialWrap.IsChildOf` / `QualitySettingsWrap.IsPlatformIncluded` / `SkeletonAnimationWrap.UpgradeTo43` 计数归零；旧文件备份 `.workbuddy/backups/xlua_gen_20261225_before_webgl_regen` |
| TapTap 导出 `BuildAll` 第 2 次（2026-12-25） | ✅ `Build Finished, Result: Success.`（`webgl.wasm` 60,061,702B）；⚠️ `isWasmSplitSupport` 曾判成 false（`selectedBuildTargetGroup` 批处理下取到 Standalone） |
| TapTap 导出 `BuildAll` 第 3 次（2026-12-25） | ✅ `isSupportWasmSplit=True`；产出 `../TapTapBuild/{game.zip 18.42MB, game_wasm_split.zip 21.31MB}`；校验 `Errors:1 / Warnings:4 / Notes:10`（唯一 ERROR：`wasm.br` 10.36MB > 10MB 须分包；4 条 WARN 全是 Unity loader / emscripten 框架 / 微信兼容层自带文本） |
| TapTap 优化轮 1 `BuildAll`（2026-12-25 下午，关 `profilingFuncs`） | ✅ `EXIT=0`、`Build Finished, Result: Success.`（14 分 41 秒）；`wasm.br` 10.36→**8.05MB**（−22.3%）、`game.zip` 18.42→16.14MB、split 21.31→19.02MB（破 20MB 上传上限）；校验 **Errors:0** / Warnings:5；symbols 13MB 保留（分包能力不受影响）；wasm md5 `9e26aeb178e333b3113b432ec96e523f`。见导出报告 §6 |
| TapTap `ValidateArtifact` 单独复跑（2026-12-25） | ✅ 同口径：`game_wasm_split.zip isWasmSplitSupport=True`，磁盘 `game.json` 的 false 属 `PostProcess` 正常行为 |
| R1 符号体检 `Tools/wasm_symbol_check.py`（2026-12-28） | ✅ 新增：纯 Python 解析 wasm import 段（无需 emcc/wasm-objdump/llvm-nm），识别未静态链接的 `luaopen_*` / `xluaL_*` / `pbn_*`；对现有正式包实测扫出 **13 个缺失符号**（`luaopen_lpeg`/`mpack`/`native`/`pb`/`pbnode`/`rapidjson`/`split`、`xluaL_loadfile`、`pbn_decode`/`pbn_global_clear`/`pbn_loadPbSchemeBinary`/`pbn_ud_parse`、`loadPbSchemeBinary`），清单落 `../TapTapBuild/symbol-report.json`；已接入 `build_platform.sh` 构建后自动执行（默认告警，`--strict-symbol-check` 阻断；`--validate-only` 不体检，避免扫到上一版残留产物）。**结论：当前包不可上传、不可上真机** |
| 产物归档首次真实触发（2026-12-28 17:45） | ✅ 新增 `PlatformBuildRunner.ArchiveOnlyFromCommandLine` + 菜单 `Build/Platform/4` + `build_platform.sh --archive-only`（不切集合、不构建），实跑后**发现并修 3 处缺陷**：①`PruneArchives` 按目录名 ordinal 排序会退化成按版本号排（`0.10.0` < `0.2.0`），**删掉较新归档保留旧的** → 改为解析目录名尾部时间戳排序；②`outputDir` 为空时 `Path.GetFullPath("")` 回落工程根，**归档会搬走整个工程** → 加空值拒绝 + 工程根/文件系统根/`Assets`/`Packages`/`ProjectSettings`/`Library`/`Temp`/`Logs` 守卫；③同秒重复归档撞名 → 加冲突序号。同时修掉 `--archive-only` 缺副作用还原、`--validate-only` 误跑符号体检。回归：6 份跨版本历史归档 + 1 份产物、`keep=3` 实跑保留的正是时间最新 3 份；三守卫均拒绝且目录未被搬走；空目录不归档、`keep=0` 跳过且产物保留。**真实 `../TapTapBuild` 未被动过** |
| 配置源 drift 消除（2026-12-28 17:45） | ✅ 新增 `Tools/build_targets_query.py`，把 `build_platform.sh` 三处 shell 硬编码（档位→集合 case、枚举序号→档位名字典、符号体检目录写死 `../TapTapBuild`）全部改为从 `BuildTargets.asset` + `BuildTargetConfig.cs` 的 `enum BuildTargetKey` 读；`detect_current_set` 集合清单改读实际存在的 manifest。回归：`--all-ready` 读出 `TapTapMiniGame`；下划线/枚举名两种 key 均解析；未知档位 `exit=1` 并列出 7 档；坏 `--config-path` `exit=1`；`taptap_app` 回退 base 带告警；相对 `--output-dir` 体检命中正确目录 |
| `taptap-cli` 安装与登录（2026-12-25 / 12-28） | ✅ `npm i -g @taptap/cli` → `taptap-cli version 2026.12.25`；12-28 完成设备码授权，`auth status`: `hasAccessToken=true`（keychain）；`overview` 确认 developer `583342`（星轺工作室）、游戏 `1224861`（小满配对，未发布） |
| `Tools/taptap_upload.sh`（T2.5，2026-12-25 / 12-28 加固） | ✅ 新增：`--preflight`（zip 根级 game.json+game.js，69 条目 19MB）与 `--dry-run` 均跑通；CLI 侧 `archive_preflight`：entrypoint=game.json、violations=[]、warnings=[]。**12-28 加固**：预检强制与 `build-manifest.json` 对账（zip sha256 + 字节数 + `result==SUCCESS` + `--app-id`/`--version` 与 manifest 一致），实测错 appId / 错版本 / 篡改 zip / 缺 manifest 四种情况全部 `exit=2`，正常包对账通过；`--skip-manifest-check` 可显式绕过（带告警）。**12-28 17:22 补 R1 符号门禁**（`[1c/4]`）：优先现场重扫包目录；无未压缩 `.wasm` 才回退读 `symbol-report.json` 并四重校验（`missing` 空 / `r1_resolved` 不为 false / 扫描文件在当前包目录内 / 报告不早于 manifest）；有 wasm 但重扫失败直接拒绝不兜底；`--symbol-report` / `--skip-symbol-check`。实测：真实包（13 缺失）`exit=2` 并列出全部符号；报告回退五种场景（含「报告比 manifest 旧」「报告指向别的产物」「无报告」）全部按预期拒绝；干净报告与显式绕过 `exit=0`。真实上传仍待 P0 解开 |
| D2-b/D4-a（TAPTAP_* 命令串）批处理编译（2026-12-25 下午，WebGL 宏含 `TAPTAP_MINIGAME;MINIGAME`） | ✅ `exit=0`，日志 0 条 `error CS`（约 4 分钟）；`Assembly-CSharp.dll` 内确认含 `CheckSessionAsync`/`GetSystemInfoField` 等新方法（`CheckSessionOption/GetPrivacySettingOption/RequirePrivacyAuthorizeOption` 的 success/fail/complete 与 `needAuthorization/privacyContractName/errMsg` 字段名编译通过）；Unity 回写的 `MOREMOUNTAINS_NICEVIBRATIONS` 已 `git checkout` 还原 |
| 统一服务层 S1（广告）批处理编译 + Mock 冒烟（2026-12-25 傍晚） | ✅ 编译 `exit=0`、0 条 `error CS`（`TapTapAdService` typed 实现按反射 dump 签名一次编过）；`MiniGameServicesSmokeTest.Run` **PASS=25 / FAIL=0**（caps/prepare/show ended/cancel/no-fill/banner 生命周期/插屏/预留命令 UNSUPPORTED/reqId 容错/缓存键）；事件回传段（Fire→Lua）批处理下 GameEntry 未初始化仅验证到缓存，运行时链路留 S2 Editor  playmode / T3 真机 |
| 统一服务层 S2（广告 UI + 配置表）批处理编译 + playmode 全流程（2026-12-25 晚） | ✅ 编译 `exit=0`、0 条 `error CS`；`MiniGameAdFlowPlaymodeTest.Run`（launcher 场景真 playmode）**PASS=13 / FAIL=0**：启动链/配置表读取（mock_reward_001）/ended=true 发奖（revive_times+1、hp 回满、窗口销毁）/cancel 不发奖/no-fill 降级/caps=false 隐藏按钮；**S1 遗留的 Fire→DispatchCSEvent→Lua 运行时段全链路打通**（日志见 onMiniGameService→mg_N 回调→`ad_reward_grant` 埋点）；luac -p 全过；ProjectSettings 宏噪声已还原 |
| master 合并 + 广告入口 Demo 迁移（2026-12-28 上午） | ✅ merge origin/master 6 提交（`b885210`，LianLian→Demo 替换+美术/数据表规范+xlsx2json）；广告入口迁 DemoMain（AdBtn+DemoTips+GetAdErrorDesc），服务层零改动；编译 `exit=0`、0 error CS；playmode **PASS=9/FAIL=0、0 异常**（初版用 UICommonMessageBar 暴露其嵌套 prefab 早已缺失，改自建 DemoTips 后清零）；luac 全过；字体图集/宏噪声已还原。见 §1.10 |

### 1.7 TapTap 构建器 / 产物校验 / 导出实跑（T2 + T3.1 预演，✅ 2026-12-25）

> 细化：[taptap_implementation_plan.md](./taptap_implementation_plan.md) · 实跑报告：[taptap_export_report.md](./taptap_export_report.md)

| 项 | 位置 | 说明 |
|---|---|---|
| BuildProfile（T2.1） | `Assets/Editor/PlatformBuild/TapTapBuildInfo.cs` | `ScriptableObject`（`Create > MiniGame > TapTap Build Info`），字段对齐插件 `TJProjectConf`/`CompileOptions`；`ApplyDefineSymbols()/ClearDefineSymbols()` 管 WebGL 宏 `TAPTAP_MINIGAME;MINIGAME` |
| 构建器（T2.2） | `Assets/Editor/PlatformBuild/TapTapMiniGameBuilder.cs` | 菜单 `Build/TapTap/1.校验`·`2.构建并导出（生成 game.zip）`·`3.校验产物...`；静态入口 `Validate()/ApplyBuildInfo()/BuildAll()/ValidateArtifact()`；**插件类型全部反射访问**（非 taptap 集合也能编译）；`BuildAll` 接受 `-tapTapDst/-tapTapAppId/-tapTapCdn` 内存覆盖（不落盘）、失败 `EditorApplication.Exit(1)` |
| 产物校验（T2.3） | `Assets/Editor/PlatformBuild/TapTapArtifactValidator.cs` | 两个 zip + zip 根三件套 + 符号文件归属 + `deviceOrientation` 硬校验（与 Profile 一致）+ `wasm.br`/`game.zip` 体积阈值 + 文本扫描（WARN）；`isWasmSplitSupport` 读 split zip 内 game.json 真实值 |
| 配置资产（T2.4 / D3-a） | `Assets/TapTapMiniGame/Editor/MiniGameConfig.asset` | 插件首次 `Init()` 已生成；入库前把占位 Appid 清空（DST 是本机绝对路径）；`.gitignore` 追加忽略插件导出自建的 `Assets/TJ-WASM-SDK-V2/` |
| 实跑产物（T3.1 预演 + opt1） | `../TapTapBuild/`（仓库外） | **opt1 后**：`game.zip` 16.14MB（剔符号）、`game_wasm_split.zip` 19.02MB（全量、`isWasmSplitSupport=true`）、最大 `wasm.br` 8.05MB；`game.json`：`deviceOrientation=portrait`、`productName=MyUnity`、`productVersion=0.1`、`convertToolVersion=2.0.22`（基线 18.42/21.31/10.36MB 见导出报告 §2） |
| 实跑修掉的问题 | 见报告 §3 F1–F8 | XLuaGen 需 WebGL 重生成（F1）；P0 链接被插件 `ERROR_ON_UNDEFINED_SYMBOLS=0` 绕过但成运行时地雷（F2/R1）；`BuildTargetGroup.WebGL` 显式判后端（F3）；`showStatusBar/networkTimeout` 缺失改 NOTE（F4）；文本扫描降 WARN（F5）；split zip 读真实分包标志（F6）；构建副作用还原 + `TJ-WASM-SDK-V2/` 忽略（F7/F8） |

### 1.8 统一服务层 S1（广告，✅ 2026-12-25 傍晚，D11 收窄后首切片）

> 设计：[minigame_services_design.md](./minigame_services_design.md) §9.1 排期与实现期核实事实。

| 项 | 落点 | 说明 |
|---|---|---|
| 契约层（S1.1） | `Assets/Main/Scripts/Framework/MiniGameServices/IAdService.cs` | `IAdService`（RewardPrepare/RewardShow/Banner*/InterstitialShow/Tick/Shutdown）+ `AdCaps` + `AdResult` + `MiniGameServiceError`（0~9） |
| 路由器（S1.2） | `MiniGameServices.cs` | 按宏装配（Editor→Mock、WebGL+TAPTAP_MINIGAME→TapTapAdService，其余 null→UNSUPPORTED 不 mock 生产）；MG_CAPS/reqId/MG_LAST_RESULT/MG_AD_REWARD_READY 缓存；SHOW 前就绪守卫（契约级，各适配器统一）；Complete→`SendDataToGame("onMiniGameService")`；预留命令 MG_CLOUD_*/MG_RANK_*/MG_ACHV_* 回 UNSUPPORTED |
| SDKManager 接线（S1.3） | `SDKManager.cs`、`EventId.cs`、`EventId.lua` | Initialize/Shutdown/OnUpdate(Tick) + SendDataToNative/GetDataFromNative 的 MG_ 路由 + HandleEvent `onMiniGameService`→`Fire(EventId.SDK_MiniGameService=6135)`（6061~6134 被 Lua 侧占用，取双侧空闲号） |
| Mock（S1.4） | `MockAdProvider.cs` | 全能力 mock，Tick 帧驱动延迟队列；旋钮 MockEnded/MockPrepareErr/MockShowErr/MockDelaySec |
| TapTap 适配器（S1.5） | `TapTapAdService.cs`、`Assets/Editor/PlatformBuild/TapTapAdApiDump.cs` | 反射 dump 核实 dll 签名（广告方法在 TapBase；`TapCreateRewardedVideoAdParam{adUnitId,multiton}` 无 adIntervals；`Style{left,top,width,height:int}`；OnClose.isEnded）→ typed 实现一次编过；激励视频按 unitId 缓存实例、PC caps 关 Banner/插屏 |
| Lua 骨架（S1.6） | `DataCenter/MiniGame/MiniGameManager.lua`、`DataCenter.lua`、`GameMain.lua` | Init 订阅 SDK_MiniGameService→Broadcast "MiniGameServiceHandle"；reqId 自增+pending 回调；广告薄封装 7 个；GetCaps/IsAdRewardReady/GetLastResult；DataCenter 两步注册 + GameMain.Start/Exit 点火；luac -p 语法全过 |
| 验收（S1.7） | `Assets/Editor/PlatformBuild/MiniGameServicesSmokeTest.cs` | 批处理编译 0 error + 冒烟 **PASS=25/FAIL=0**；事件回传运行时链路留 S2/T3 |

**未完成（S3 起）**：微信/抖音/4399 广告适配器（S3~S5）；真实广告位验证（等 AppID + R1）；服务端发奖风控 `/mg/ad/grant`（T5）。

### 1.9 统一服务层 S2（广告 UI + 配置表，✅ 2026-12-25 晚，playmode 13/13）

> 设计：[minigame_services_design.md](./minigame_services_design.md) §9.2 排期与摸底事实。

| 项 | 落点 | 说明 |
|---|---|---|
| 配置表（S2.2） | `Assets/Main/DataTable/Lua/LuaDatatable/minigame_ad_config.lua`、`EnumType.lua` | `TableName.MiniGameAdConfig`；mock/taptap/wechat/douyin/4399 × reward/banner/interstitial × unitId × 开关（13 行）；mock 行 enabled=1（Editor 开发），正式平台 unit_id 空+enabled=0 待后台申请；**业务禁止硬编码广告位 id** |
| Lua 配置读取 + 编排（S2.2） | `MiniGameManager.lua` | `GetAdConfig/GetAdUnitId/IsAdEnabled`（caps × 配置表双重判定，visitTable 命中即停+缓存）；`RequestRewardAd(adType, sceneTag, cb)` 一站式：启用检查（合成 errCode=1/7）→未就绪先 prepare→show→**ended==true 时 `PostEventLog.Record("ad_reward_grant")` 埋点**→回调；prepare 失败原样上抛不自动重试 |
| 广告入口接线（S2.3） | `LianLianReviveCtrl/View.lua` | 修复 View↔Ctrl 方法名断链（WatchVideo/Share/CloseSelf）；WatchVideo 走 RequestRewardAd(sceneTag=lianlian_revive)，ended 才 Broadcast `LianLian_Revive`+关窗，CANCEL/NO_FILL/CONFIG/NETWORK 分别 Toast 降级；View OnEnable 按 caps×配置显隐 VideoBtn + 预热 prepare；Share 本期未开放明确提示；Ctrl 无状态（pending 全在 Manager） |
| 复活消费链（S2.3） | `LianLianPlayView/Ctrl.lua` | 补 `LianLian_Revive` 监听（原广播全工程无消费者）→ `PlayCtrl:Revive()` → `LianLianManager:revive()`（revive_times+1、hp 回满、广播 HpUpdate） |
| playmode 验收（S2.4） | `Assets/Editor/PlatformBuild/MiniGameAdFlowPlaymodeTest.cs` | 菜单 `Build/MiniGame Services/S2 Ad Flow Test (Playmode)` + 批处理 `-executeMethod`；SessionState 跨域重载 + InitializeOnLoad 挂 update 驱动步骤机；launcher 真 playmode 启动→DoString 驱动 UI→跨帧轮询断言（事件链有 ≤0.25s 队列时延，不能同步断言）；**PASS=13/FAIL=0** |

**S2 打通的运行时链路**（S1 遗留验证项）：Lua `SendDataToNative` → SDKManager MG_ 路由 → Mock → `SendDataToGame` 队列 → `Sdk.OnUpdate` HandleEvent → `Fire(6135)` → `DispatchCSEvent` → Lua EventManager → MiniGameManager pending 回调 → Broadcast → PlayView 消费 → `revive()`；埋点 `ad_reward_grant` 已在日志确认（param0=unitId、param1=sceneTag）。

### 1.10 master 合并 + 广告入口 Demo 迁移（✅ 2026-12-28 上午，playmode 9/9）

> 设计：[minigame_services_design.md](./minigame_services_design.md) §9.3。背景：master `b4dfe6f`（12-24）整体删除 LianLian 换 Demo 演示流程，S2 广告入口（12-25 落在 LianLianRevive）需迁移。

| 项 | 落点 | 说明 |
|---|---|---|
| 合并 | merge `b885210`（origin/master 6 提交） | LianLian→Demo 替换（521 文件 -48712 行）+ 美术资源规范文档×2 + 数据表编写规范/xlsx2json 工具×3；冲突：.gitignore/CLAUDE.md 内容冲突按"两段都留/取新规范"解，4 个 LianLian 文件 modify/delete 接受删除；GameMain/EnumType 自动合并正确 |
| 广告入口迁移 | `DemoMainView.lua` + `DemoMain.prefab` | AdBtn（克隆 QuickBtn 子树）；View-only 惯例：IsAdEnabled 显隐+预热，OnAdClick→RequestRewardAd(sceneTag=demo_main)，ended 才发奖（DemoTips 提示）；**服务层零改动** |
| GetAdErrorDesc | `MiniGameManager.lua` | 错误码→降级文案映射收进管理器（第二个广告场景出现，兑现 S2 约定），业务侧不再各自维护 |
| DemoTips | `UI/Demo/DemoTips/`（Dialog 层） | 轻量提示弹窗（userdata.desc，1.5s 自动关）；**UICommonMessageBar 嵌套 prefab 早已缺失不可用**（4 guid 在 master/分叉点均无，开窗每帧 MissingComponentException），故自建 |
| playmode | `MiniGameAdFlowPlaymodeTest.cs` | 改驱动 DemoMain；**PASS=9/FAIL=0、0 异常**；编译 0 error、luac 全过 |
| 数据表规范核对 | `minigame_ad_config.lua` | master 新规范（datatable-pipeline.md）要求 excel 源→工具导出、生成物禁手改；仓库尚无 excel/ 源（rules-only），本表手写但格式与生成物一致，流水线就绪后补源走导出无缝替换 |

### 1.11 配置驱动打包（7 档位）+ TapTap 小游戏第一档（✅ 2026-12-28）

> 设计：[platform_build_config_design.md](./platform_build_config_design.md)。目标：Android / iOS / TapTap 平台游戏 / 微信 / 抖音 / TapTap 小游戏 / 4399 七档全部通过配置实现。

| 项 | 落点 | 说明 |
|---|---|---|
| 单一配置源 | `Assets/Editor/PlatformBuild/BuildTargetConfig.cs` / `BuildTargetCatalog.cs` / `BuildTargets.asset` | 7 档位全部建档（`ready` + `blockers`）；`taptap_minigame` 唯一 ready，AppID `1224861` / developer `583342` / version `0.1.0` / 竖屏 / 包内资源 / 496MB / `../TapTapBuild` |
| 统一入口 | `PlatformBuildRunner.cs` + `IBuildStep.cs` + `BuildContext.cs` | 菜单 `Build/Platform/*` 与 `-buildTargetKey` 批处理；校验配置与集合 → PlayerSettings 快照/应用/还原 → Step 调度 → `build-manifest.json`（含 sha256，用 `JsonUtility` 规避 LitJson CS0433）；命令行覆盖只改内存副本；版本号参数用 `-buildVersion`（`-version` 与 Unity 内置冲突） |
| TapTap 第一档 Step | `TapTapMiniGameStep.cs` | 复用已验证的 `TapTapMiniGameBuilder.Validate/ApplyBuildInfo/Build`，原菜单与 `BuildAll` 保持兼容 |
| 外部编排 | `Tools/build_platform.sh` | 按档位 `packageSet` 自动切集合（同集合跳过）+ 独立 Unity 进程；`--validate-only` / `--all-ready` / `--dry-run` |
| 验证 | 批处理 + 实跑 | 编译 0 error；`taptap_minigame -validateOnly` 通过、`wechat_minigame -validateOnly` 按预期返回 P0 blockers；`Tools/build_platform.sh taptap_minigame --app-id 1224861 --version 0.1.0` 13m18s 成功，`Build Finished, Result: Success`，`game.zip` 16.14MB / `game_wasm_split.zip` 19.03MB / `wasm.br` 8.05MB，产物校验 **Errors:0 / Warnings:5**；构建副作用（字体/Sirenix meta/ProjectSettings/UnityConnectSettings/MiniGameConfig.asset）已按既定清单 `git checkout` 还原 |

**未落地**：P2 其余 WebGL 三档（等 P0/SDK）；P3 原生三档（Android/iOS 签名与 TapSDK 插件）；正式包上传与自测码（CLI 已登录，未执行真实上传）。

### 1.12 Windows 官方独立客户端接入（🟢 链路已落，2026-12-29，未实跑）

> 设计：[platform_build_config_design.md](./platform_build_config_design.md) §9 · 流程：[BuildPakcage.md](../BuildPakcage.md) §2

| 项 | 落点 | 说明 |
|---|---|---|
| 配置模型 | `BuildTargetConfig.cs` | 追加 `BuildTargetKey.WindowsOfficial = 8` / `RuntimeKind.StandaloneWindows = 20` / `ClientForm.Executable = 3`（只追加不改值）+ Windows 段 `Validate()`（目标名 / runtimeKind / clientForm / 渠道 / packageSet=base / outputDir 非空） |
| 配置资产 | `BuildTargetCatalog.cs` / `BuildTargets.asset` | 第 8 档：`StandaloneWindows64` / `base` / 无专属宏 / `../WindowsBuild` / `ready=true` |
| Runner | `PlatformBuildRunner.cs` | `GetBuildTargetGroup` → `TryGetBuildTargetGroup`（Standalone 显式映射，**未知目标报错不再回落 WebGL**）；`SettingsSnapshot` 增 Standalone 宏与 identifier；`ResolveStep` 注册 `WindowsBuildStep`；manifest 按 `clientForm` 扫描产物并新增 `buildTargetName`/`clientForm`；菜单文案动态化 + 新增 `Build/Platform/5`；`ParseKey` 增 `windows/win/win64/pc` |
| 构建步骤 | `WindowsBuildStep.cs`（新增） | 前置校验（构建支持 / 对应架构 `xlua.dll` / 启用场景）→ 切活动目标 → `BuildPipeline.BuildPlayer` → 非 `Succeeded` 即失败并附错误摘要 → 产物校验（exe 非空 / `UnityPlayer.dll` / `*_Data` 非空） |
| 外部编排 | `Tools/build_targets_query.py` / `Tools/build_platform.sh` | 新增 `build-target <key>`；R1 wasm 符号体检**仅对 WebGL 目标执行**；`find_unity` 增 Windows Hub 路径 |
| 运行时 | `PlatformStandalone.cs` / `SDKManager.cs` | 占位实现 → **受控降级**：`Pay`/`SignOut` 不再抛 `NotImplementedException`（改回失败回调），`SignIn` 回 `errorNo`，`SendDataToNative` 按命令名只告警一次，`GetDataFromNative` 提供 `PAY_CheckPayEnv`/`PM_getVersionCode`/`STANDALONE_CAPS`；`SDKManager` 补 `UNITY_STANDALONE` 非 Editor 的 `VersionCode` 分支 |

**未验证 / 待办**：Windows 构建机实跑（`-validateOnly` → 出包 → 核对 exe/`*_Data`/manifest）；按 Standalone 目标重生成 XLuaGen；渠道版（TapTap PC / Steam）需另建档位 + 独立集合 + 桌面平台适配器。
（桌面 PlayerSettings 已按档位配置化，见设计文档 §13.2；原生 PlayerSettings（横竖屏 / Team ID / keystore + alias）、`appVersion` → `bundleVersion`、4399 平台资产同步、构建前置宏门禁、脚本与菜单集合口径对齐见 §14。）
**口径**：Windows 官方独立客户端**不含第三方平台 SDK**，登录/支付/账号/广告一律显式不支持——能出 EXE ≠ 平台功能完整。

### 1.13 Android 官方包接入（🟢 链路已落，2026-12-30，实跑见 §1.14）

> 设计：[platform_build_config_design.md](./platform_build_config_design.md) §16 · 流程：[BuildPakcage.md](../BuildPakcage.md) §3
> 口径：**无第三方平台 SDK 的 Android 官方原生 APK**；TapTap 平台游戏（`taptap_app`，Android+iOS 双端 + TapSDK）不是本档位。

| 项 | 落点 | 说明 |
|---|---|---|
| 配置模型 | `BuildTargetConfig.cs` | `Validate()` 新增 Android 段：`buildTargetName=Android`、`runtimeKind=Android`、`clientForm=APK`、`distributionChannel=Official`、`packageSet=base`、`bundleId` 合法非空、`outputDir` 非空；包名校验复用 `AndroidBuildStep.IsAndroidPackageName` |
| 配置资产 | `BuildTargetCatalog.cs` / `BuildTargets.asset` | 第 1 档：`Android` / `base` / 无专属宏 / `../AndroidBuild` / `ready=false` / `blockers`=缺正式包名 bundleId / 发布 keystore（androidKeystoreName + androidKeyaliasName + 密码环境变量）/ Android Build Support 模块 |
| Runner | `PlatformBuildRunner.cs` | `ResolveStep` 注册 `AndroidBuildStep`；`CollectArtifacts` 新增 `ClientForm.APK` 分支（`*.apk` / `*.aab` / `*.zip`）；`NativePlayerSettings` 原已覆盖 Android 横竖屏 / keystore / 密码环境变量 / `useCustomKeystore` |
| 构建步骤 | `AndroidBuildStep.cs`（新增） | 档位/集合/目录/目标守卫 → `IsBuildTargetSupported(Android)` → 包名（合法性 + 拒绝 `com.DefaultCompany.*` + PlayerSettings identifier 一致）→ 发布签名（keystore/alias 成对 + 文件存在 + `useCustomKeystore` + 密码环境变量）→ 后端×架构（Mono 只支持 ARMv7）+ 每 ABI `libxlua.so` → 切活动目标 → `XAssetResourceBuild.Prepare` → `BuildPlayer`（临时关 `buildAppBundle`）→ APK `ZipArchive` 产物校验（`lib/<abi>/libxlua.so`、`assets/AssetBundles` 非空、首包清单含 Lua 入口）→ `finally` 复位活动目标与 `buildAppBundle` |
| 资源桥接 | `XAssetResourceBuild.cs` | 新增 `FindMissingLuaAssetsInManifests(IEnumerable<string>)`，APK 内 `assets/AssetBundles/` 清单文本复用同一解析口径（原 `FindMissingLuaAssets(streamingDir)` 委托它） |
| 平台钩子 | `Tools/platform_hooks/AndroidOfficial.py`（新增） | 只读复核：目标/集合、Android 组无小游戏宏泄漏、Android `applicationIdentifier` 非空且非占位包名、`androidUseCustomKeystore`；提示 Build Support / 密码环境变量 / 产物目录 / 运行时风险；只告警返回 0 |
| 外部编排 | `Tools/build_platform.sh` | 头部说明补 Android 档位（Build Support、密码环境变量、`../AndroidBuild/*.apk`、R1 体检自动跳过非 WebGL）；逻辑原已通用（`unity_cli_target("Android")` 已支持） |

**未验证 / 待办**（已由 §1.14 实跑更新：本机 Build Support 实测已安装，配置已填齐并出包成功）：原记录「本机 Unity `2022.3.62f3c1` 缺 Android Build Support 模块，未编译未出包；`android_official` 仍 `ready=false`……」已过时；仍待办：AAB 未做；运行时 `PlatformAndroid` 依赖原生类 `com.sdkmanager.SdkListener`（仓库未包含），登录/支付/广告不可用，需补受控降级或自有账号体系。
**口径**：Android 官方包**不含第三方平台 SDK**，能出 APK ≠ 平台功能完整。

### 1.14 Android 官方包 IL2CPP + ARM64 实跑（🟢 已出包，2026-12-30）

> 实跑记录：`D:/Unity Projects/AndroidOfficial-build.log`、产物 `D:/Unity Projects/AndroidBuild/MyUnity.apk`（61,040,031 B）+ `build-manifest.json`（`result: SUCCESS`，耗时 440.4s）。

- **配置**：`android_official` 翻 `ready=true`，`bundleId=com.readygo.lm`，`androidKeystoreName=D:/Unity Projects/LastZ/readygo_lm.keystore`，`androidKeyaliasName=survival`（密码走环境变量，不入库）；`BuildTargetCatalog` 默认档位同步。
- **后端 / 架构**：`ProjectSettings.asset` 改 `scriptingBackend.Android=1`（IL2CPP）、`AndroidTargetArchitectures=2`（仅 ARM64）、`AndroidMinSdkVersion=22→26`（AVPro Video 构建期强制要求 API 26+）。本机 Android Build Support 实测已安装（AndroidPlayer/NDK 23.1.7779620 / SDK 34.0.0 / OpenJDK / il2cpp 变体）。
- **Lua 5.3.4 字节码**：并发工作把 Android `libxlua.so` 换成 Lua 5.3.4 后，`Tools/LuaC/luac.exe`（5.4.6）编出的字节码头为 5.4，运行时 `luaL_loadbuffer` 会 `version mismatch`。已用本机 MSVC + `lua-5.3.4` 源码自编 `Tools/LuaC/luac534.exe`（`Lua 5.3.4`），`XLuaMenu` 按活动构建目标选编译器：Android/Win64/WSA → `luac534.exe`，iOS/macOS/Linux → `luac.exe`，WebGL/Win32 仍走源码拷贝。APK 内 `assets/AssetBundles/` 的 `LuaTxt` 字节码头 `1b4c7561 53 00 1993`（Lua 5.3）。
- **产物校验**：APK `lib/` 仅 `arm64-v8a`（`libil2cpp.so`、`libxlua.so` 6,377,072 B、`libunity.so` 等），`aapt2 dump badging` → `package name='com.readygo.lm' versionCode='1' versionName='0.1.0' sdkVersion:'26' targetSdkVersion:'35'`；`apksigner verify --print-certs` → 证书 SHA-256 `622bb0bf…12a4`，与 `readygo_lm.keystore` 别名 `survival` 指纹一致（发布签名，非调试签名）。
- **副作用**：构建把 7 个 `Assets/AVProVideo/Runtime/Plugins/Android/libs/x86/*.meta` 重写成 Unity 2022 格式（非白名单），已 `git checkout` 还原；`Assets/StreamingAssets/AssetBundles/` 构建产物由脚本还原删除（保留已跟踪的 `AssetBundles.meta`）。
- **仍待办**：真机安装冒烟；`PlatformAndroid` 受控降级（`com.sdkmanager.SdkListener` 仓库未包含）；AAB 出包；`bundleId` 如需 `com.readygo.lm.debug` 改档位配置即可。
- **调试签名（仅测试不发布，2026-12-30 追加）**：默认口径不变（必须发布 keystore + 环境变量密码，绝不静默回落）。新增显式 opt-in：批处理 `--allow-debug-signing` → `-allowDebugSigning`；编辑器菜单 `Build/环境配置/4. 调试签名（仅测试，Android 官方包）` 或 `Build/切换平台/9. 平台档位面板…` 勾选「调试签名」（`PlatformBuildRunner.DebugSigningEnabled`，`SessionState` 会话级）。开启后 `ApplySettings` 清空发布 keystore/alias 并置 `useCustomKeystore=false`、不读密码环境变量；`AndroidBuildStep` 跳过发布签名守卫；APK 名加 `-debug` 后缀（`MyUnity-debug.apk`），`build-manifest.json` 记 `signingMode=debug`；仅测试、不可上架、不可覆盖安装发布包。**尚未在 Unity 实跑验证**（本轮按项目规则未启动 Unity，待用户编译后验证）。

**口径**：Android 官方包**不含第三方平台 SDK**，能出 APK ≠ 平台功能完整。

---

## 2. 未完成

### 2.1 P0 · 阻塞

| 项 | 状态 | 说明 |
|---|---|---|
| WebGL 基线链接 | ✅ 已解决（2026-12-30） | 20+ undefined symbol，全部来自项目自定义 C 扩展：`luaopen_pb/pbnode/rapidjson/lpeg/mpack/split/native`、`loadPbSchemeBinary`/`pbn_*`、`ZLibCompress*`、`BinToStackTable`/`StackTopToBin`/`CopyAndFreeStackTopBuf`/`GetStackTopBufLen`、`WriteBufferToFile`、`InitProfileDelegate`、`RegisterUnityLogger`、`xluaL_loadfile`；`xlua_webgl.cpp` 缺 cutils / pbnode / protobuf / rapidjson / lpeg / mpack / split / native 源码。**2026-12-25 新发现**：TapTap 插件的 `PerformBuild` 会加 `-s ERROR_ON_UNDEFINED_SYMBOLS=0`，链接放行 → TapTap 能出包，但缺失符号成运行时报错桩（R1）；普通 WebGL / 4399 / 微信 / 抖音路径无此豁免，仍链接失败。**2026-12-30 已补齐并编译通过**：`WebGLPlugins/` 从 66 → 123 个文件（补 compat 8、SFS 6、protobuf 2、lpeg 11、mpack 10、rapidjson 36、zlib 1.3.1 22、md5/AES 4），`Assets/Plugins/WebGL/` 拆 8 个翻译单元（`xlua_webgl.cpp` / `_pb` / `_lpeg` / `_zlib` / `_inflate` / `_infback` / `_inffast` / `_cxx`）；Lua 统一 5.3.4、`LUA_IDSIZE=120`；emcc 静态库 779,442B / 618 符号；139 个 C# P/Invoke 符号强制引用全解析；运行时冒烟 10/10；`wasm_symbol_check.py` 两份 wasm 均 `missing=0` exit=0。详见 `WebGLPlugins/README.md` |
| WebGL 最终产物 | 🟡 | **TapTap 已出包（opt1 减包后）**：`../TapTapBuild/game.zip` 16.14MB + `game_wasm_split.zip` 19.02MB（占位 AppID，2026-12-25，Errors:0）；微信 / 抖音 / 4399 仍无产物 |
| `dh-mini-sdk-for-4399-*.js` | ❌ | 需 4399 侧提供。**12-28 已定位官方下载地址**：`https://docs.open.17m3.com/v2/jssdk/4399/dh-mini-sdk-for-4399-2.0.1.zip`（含同版本 `.js` + `.d.ts`）；**最新版本 2.0.1（2026-11-25）**，与代码里的 `ExpectedSdkVersion = "2.0.1"` 一致，且该版本「对外接口及参数契约无变化」。目前 `m4399SdkFile` 未指定，构建器第 2 步会直接失败（按“只做架构”口径，暂不下载） |
| 4399 转换工具形态/产物结构/包体上限/是否有 CLI | ❌ | **12-28 核实结论**：官方 V2 文档站（`docs.open.17m3.com/v2/`）**未提供 Unity→4399 小游戏的转换工具说明**；`/v2/skills/unity.html` 的 `dh-sdk-unity-integration` Skill 面向 **Android/iOS 原生导出**（"检查 Android 或 iOS 导出工程"），不解决 WebGL 转小游戏；`@4399ywkf/aigame` npm 工具链（v1.1.1）**只交付 Godot 模板**（README 明确"当前只交付 `godot/minimal`，为 Cocos 预留扩展方式"，全文未提及 Unity），`publish` 也只服务 Godot H5 包。`mga.5054399.net/docs/developer/` 抓取仍被 514 限流。**当前仍按「手动转换 → 注入 → 校验」半自动，`MiniGame4399Step` 已在返回消息里显式标注该断点** |
| 4399 SDK 契约权威来源 | ✅ | **12-28 新增**：官方 `dh-sdk-minigame-integrator` Skill 包（`https://docs.open.17m3.com/v2/skills/dh-sdk-minigame-integrator.zip`，v1.6.29）内含**全平台全版本 `.d.ts` 快照**（4399 有 2.0.0 / 2.0.1）+ 文档快照 + AST 静态检测器。已据此修 4 处契约缺陷（见 §1.3 平台能力行）。注意：`platform-runtime-map.json` 确认 4399 运行时全局对象是 `gamebox`；静态检测器识别 `window._dhSdk` / `window.DHMiniSDK` 别名，缺别名会降级为「待人工复核」 |
| 抖音 TTSDK/BGDT | ❌ | `manifest.douyin.json` 已备（= base，TTSDK/BGDT 走 `.unitypackage` 进 `Assets/`），插件未装 |
| TapTap 插件 | ✅ | `com.taptap.minigame` 2.0.22 已随 `taptap` 集合真实安装并编译通过（当前工作区即 taptap 集合，wx SDK 已卸）；**已用它真实导出过 `game.zip` / `game_wasm_split.zip`（2026-12-25，占位 AppID）** |

### 2.2 P1 · 平台层与架构后续

| 项 | 状态 | 说明 |
|---|---|---|
| `PlatformWebGL`（微信） | 🟡 | 半成品：`InitPlatform` 只打日志；`SignIn` 调 `wx_Login("SDKManager","OnWxLoginCallback")`，而 `SDKManager` 里**没有** `OnWxLoginCallback` 方法（回调断链）；`SendMessage("SDKManager",...)` 依赖场景同名 GameObject，当前不存在 |
| `PlatformServices` / `AuthService` / `IAuthProvider` / `IAuthBackend` / `MiniGameBridge` 统一层 | 🟡 | **能力层 S1+S2 已落地**（2026-12-25，[minigame_services_design.md](./minigame_services_design.md)，D11 只接广告，见 §1.8/§1.9）：`MiniGameServices` 路由器 + `IAdService` + Mock + TapTap 广告适配器（typed，dll 签名反射核实）+ Lua `MiniGameManager`（配置读取/RequestRewardAd 编排/埋点）+ `MiniGameAdConfig` 配置表 + DemoMain 广告入口（12-28 合并 master 后自 LianLianRevive 迁入，见 §1.10）；编译 0 error、S1 冒烟 25/25、**S2 playmode 13/13 → Demo 迁移后 9/9（Fire→Lua 运行时段已打通）**；**S3 起**：微信/抖音/4399 适配器；**云存档/排行榜/成就暂不接**（预留设计 §10，命令前缀预留回 UNSUPPORTED）；**身份层（AuthService 等）代码仍 0 行**，随 T5；4399/TapTap 登录维持直接 `IPlatformNative`（D4-a/D5） |
| 抖音平台实现 | ❌ | 未开始 |
| TapTap 平台实现 | ✅ T1+T2+D2/D4+opt1 | **T1 平台层 + T2 构建器/产物校验已完成**（2026-12-25，见 §1.5/§1.7）：`PlatformTapTap.cs` + `SDKManager` 分支 + `PlatformWebGL` 守卫收窄 + 日志脱敏 + `TapTapBuildInfo`/`TapTapMiniGameBuilder`/`TapTapArtifactValidator` + `MiniGameConfig.asset` 入库 + `BuildAll` 实跑出包。**D2-b/D4-a 已落**（2026-12-25 下午）：`TAPTAP_*` 命令串（CheckSession/隐私/系统信息）+ 维持直接 `IPlatformNative`。**opt1 减包已落**（2026-12-25 下午）：关 `profilingFuncs` → wasm.br 8.05MB 过 10MB 红线、split 19.02MB 过 20MB 上限，Errors:0，symbols 保留。**已完成（12-28）**：正式 AppID `1224861` 经配置化 Runner 出包（Errors:0，`build-manifest.json`）、`taptap-cli` 登录（developer `583342`）；**未完成**：T2.5 真实上传/自测码、可选 Wasm 分包优化（>6MB 建议线）、R1 缺失符号运行时验证、真机（T3.2–T3.4）。细化计划见 [taptap_implementation_plan.md](./taptap_implementation_plan.md)，实跑报告 [taptap_export_report.md](./taptap_export_report.md) |
| 4399 激励视频 / 分享 | ❌ | 接口留白，未实现。**12-28 核实官方签名**：`createRewardedVideoAd(options)` **返回广告实例对象**（`load`/`show`/`destroy`；基础库过低时返回 `undefined`，官方要求判空），`share(options)` 是 options 对象含 `success`/`fail`/`complete`。jslib 的 `dh_call` 通用分支按「单 options + success/fail」调用，对 `createRewardedVideoAd` 会**丢弃返回值、语义完全错位**，故已显式回 `unsupported:returns_instance` 防止误用（本期不接广告） |
| 4399 支付 | 🟡 | `dh_call("pay")` 透传，**12-28 已补官方必填字段前置校验**（`itemId`/`itemName`/`itemPrice`/`rate`，缺项直接回失败回调而非静默无响应；注意 `itemPrice` 单位为**分**、`rate` 为游戏币兑换汇率）；未接服务端回调验签（`MD5(accountId+areaId+orderPrice+orderId+orderTimestamp+itemId+channelId+appkey)`）、未做幂等/补单。**待确认**：官方 pay 示例用 `sdkInstance.modal.message(...)`，但 `instance` 文档的属性表未列 `modal`（d.ts 中确实存在 `modal.loading/message/success/error/confirm`），属文档遗漏 |
| 4399 `uploadRoleInfo` 调用点 | 🟡 | API 已备（四个 type），**尚未接入玩家流程**（登录/建角/升级/支付后各上报一次）。**12-28 已补 `PAY_SUCCESS` 四个必填字段校验**（`itemId`/`itemName`/`orderId`/`orderPrice`，单位为分）+ `areaName` 改为 `"1区"`。**两处待真机核对**：①官方 d.ts 的 `UploadRoleInfoOptions` **没有 `accountId` 字段**，当前多传可能是兼容旧后台口径，也可能是冗余；②回调返回格式官方文档与 d.ts 均未定义（d.ts 为 `(result: any) => void`），jslib 按「`code` 存在且非 0 视为失败」处理属推测 |
| 4399 心跳 | 🟡 | `heartbeatEnable=true` 由注入参数下发；心跳实际是否发出未验证 |
| 4399 生命周期事件 | ✅ 消费方已补齐（2026-12-28） | **原缺口**：`PlatformMiniGame4399` 已 `SendDataToGame("onMiniGame4399Lifecycle")`，但 `SDKManager.HandleEvent` 的 switch **无对应 case**，事件进 `m_Events` 队列后被 `OnUpdate` 末尾的 `Clear()` 静默丢弃（`onMiniGame4399SdkMissing` 同坑，SDK 未注入这种致命错误也只留一行日志）。**已落地**：新增 `MiniGameLifecycleDispatcher`（C#）+ `EventId.SDK_MiniGameLifecycle = 6136`（C#/Lua 双端）+ Lua `MiniGameManager` 订阅并广播 `MiniGameLifecycleHandle`、缓存 `IsInBackground()`；payload 契约 `{platform, event, pause}`，`event` 取值 `show`/`hide`/`sdkMissing`。**未建 `IPlatformLifecycleListener`**：判定为不需要——现有链路已能覆盖（`ApplicationLaunch.OnApplicationPause` 统一驱动 `GlobalData.isInBackGround` + Lua `GameMain.OnApplicationPause` + `APP_PAUSE`/`APP_RESUME` 埋点，Lua 侧经 `EventId` 广播），再加一层接口属过度设计。**顺带修 3 处缺陷**：①`ApplicationLaunch.OnApplicationPause` 加 `m_LastPauseState` 幂等（WebGL 下 Unity `visibilitychange` 与 `gamebox.onHide/onShow` 会对同一次切换各回调一次，否则 Lua 重复收到、埋点重复）；②`SDKManager.OnUpdate` 改为「锁内快照 + 锁外派发」（原实现边遍历 `Dictionary` 枚举器边回调 Lua，Lua 侧再 `SendDataToGame` 会让枚举器失效抛 `InvalidOperationException`，并连带丢掉本帧剩余事件）；③jslib `dh_register_lifecycle` 的 `lifecycleBound` 在**尝试绑定前**就置真 → `InitPlatform` 早于 `gamebox` 就绪时永不重绑、生命周期静默失效；改为按 `onShow`/`onHide` 分别记位、返回已绑定总数（0~2），C# 侧 `Tick` 里重试至绑完。编译 `exit=0`、0 error；Lua/jslib 语法通过。**未验证**：真机/模拟器运行时链路（4399 档位 `ready=false` 且无 SDK 文件） |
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
| 2026-12-25 | TapTap 平台层走官方 `TapTapMiniGame.Tap.*` C# API，不自研 jslib | 插件自带 `TapSDK.jslib` 与 `TapExtManagerHandler` 回调宿主（DLL 自建 GameObject + DontDestroyOnLoad），与微信 `SendMessage("SDKManager",...)` 断链不同；Tap.Login/CheckSession/GetFileSystemManager/OnShow/OnHide/RequirePrivacyAuthorize 均有 C# 封装 |
| 2026-12-25 | Package 集合改为脚本 + 编辑器双通道，构建前强校验 | `manifest.taptap.json` 锁 `com.taptap.minigame` 标签 `2.0.22`；`manifest.douyin.json` = base（TTSDK 不走 UPM）；`MiniGame4399Builder` 构建前校验集合 |
| 2026-12-25 | **D1-a**：TapTap 登录回调 `uid = code`（`_lastCode` 另存私有字段），回调字段 `{uid,isBind,platform:"taptap",loginType:"code"}`；`SDKManager.HandleEvent` 日志脱敏（`code/token/sign/session_key/sessionKey/payCode` 打码，TapTap `onSignInCallback` 连 `uid` 一起打码） | 一次性 code 不落明文日志；`OnLoginCallBack` 的 `result["uid"]` 有值，不改公共回调逻辑；长期接服务端换 openid 时再评估「回调只带非敏感字段」 |
| 2026-12-25 | **D3-a**：`Assets/TapTapMiniGame/Editor/MiniGameConfig.asset` 入库，`.gitignore` 只忽略插件自动拷贝的 `Runtime/minigame-default/images/` | 配置版本化、AppID 不算 secret；切集合后不会产生脏文件 |
| 2026-12-25 | **D2 / D4 延期到 T2 之后再定** | 本轮不加 `TAPTAP_*` 专属命令串、不封装 `CheckSession`/`GetFileSystemManager`；`PlatformTapTap` 暂以 `: IPlatformNative` 最小形态存在，统一层是否收编随 T2 后复核 |
| 2026-12-25 | **D5–D10：统一服务层设计定稿**（初版四能力确认要接；**同日 D11 收窄为只接广告**，[minigame_services_design.md](./minigame_services_design.md)） | D5 能力层先统一（`MiniGameServices`）、身份层随 T5；D6 广告只认 `ended==true` 发奖（4399 `onComplete`），T5 切服务端权威发奖；D7 云存档 Provider 四态 native/server/local/mock（仅 TapTap 原生，微信/4399 走 server）；D8 成就判定统一 Lua 数据驱动 + 平台 id 映射表；D9 新增 `EventId.SDK_MiniGameService`、Lua 启动即订阅 + `MG_LAST_RESULT` 双通道；D10 排行榜双模式 data/nativeView（微信/抖音好友榜数据不可出域是硬约束）。TapTap 四能力 C# 封装已核实（广告在 dll，方法名存在）；分期 S1 契约+TapTap 适配器可立即开工。**D7/D8/D10 随 D11 转预留** |
| 2026-12-25 | **D11：范围收窄——云存档/排行榜/成就暂不接，本期只接广告**（用户拍板，[minigame_services_design.md](./minigame_services_design.md)） | 设计文档重构为「广告 × 四平台」：只建 `IAdService` + MG_AD_* 命令 + 四平台广告适配器 + Mock；三能力的事实核查/契约草案/设计要点保留在 §10 预留（命令前缀 `MG_CLOUD_*/MG_RANK_*/MG_ACHV_*` 预留，调用回 UNSUPPORTED），不建接口/Lua UI/配置表避免死代码；将来按 §8 SOP 接入零架构改动。S1 估时 2~3 → 1~1.5 人日；TapTap 首次上传前的「云存档/排行榜/成就接不接」询问口径改为**先不接（只接广告）** |
| 2026-12-25 | **D2-b 落地**：tap 专属能力走 `TAPTAP_*` 命令串（不扩 `IPlatformNative`）：异步 `TAPTAP_CheckSession/GetPrivacySetting/RequirePrivacyAuthorize` → `onTapTap*` 事件 + 缓存，同步 `TAPTAP_SESSION_VALID/PRIVACY_NEED_AUTH/SDK_AVAILABLE/SYSINFO[:key]/DEVICEINFO/ACCOUNTINFO/LAUNCHOPTIONS` 读回；`GetPermissionByType` 接隐私缓存 | 同工程 `PM_getVersionCode` 风格，Lua 可直调；**不新增 EventId**（`EventComponent.Fire` 无订阅者抛异常）；插件 C# 封装无 `GetFileSystemManager`，文件系统本期不暴露；code 仍只在 `_lastCode` 私有字段 |
| 2026-12-25 | **D4-a 落地**：维持 `PlatformTapTap : IPlatformNative` 直接实现，不搭 `PlatformServices/AuthService` 统一层 | 与 4399 一致；统一层现在搭只服务 1 家，四端一起做（T5）时再复核收编 |
| 2026-12-25 | **TapTap 构建器对插件类型全走反射**（`TapTapUtil`/`TapTapBuildWindowHelper`/`TapTapConvertCore`/`minihost.editor.UnityUtil`） | `com.taptap.minigame` 只在 `taptap` 集合存在；直接 `using TapTapMiniGame` 会让 base/wechat/douyin/4399 集合编不过。反射后 builder 在任意集合可编译，运行时由 `Validate()` 报集合不匹配 |
| 2026-12-25 | **产物校验口径**：结构性硬校验（两个 zip / 三件套 / 符号归属 / `deviceOrientation` 与 Profile 一致 / `wasm.br` 6MB·10MB 与 `game.zip` 60MB 阈值）；`showStatusBar`/`networkTimeout` 缺失记 NOTE；文本扫描（localhost/ws:///http/wx.）统一 WARN | 实跑命中全是 Unity loader / emscripten 框架 / 微信兼容层自带文本（业务逻辑在 wasm 内扫不到）；`showStatusBar`/`networkTimeout` 官方可选、插件 2.0.22 不写 |
| 2026-12-25 | **构建后必须还原插件副作用**：`ProjectSettings.asset`（`webGL*` + 宏 `MOREMOUNTAINS_NICEVIBRATIONS`）、TMP 字体、Sirenix meta、`XLuaGen/link.xml`、`UnityConnectSettings.asset` 一律 `git checkout`；`Assets/TJ-WASM-SDK-V2/` 进 `.gitignore` | 只提交 `TapTapBuild*.cs`、`TapTapArtifactValidator.cs`、`Assets/TapTapMiniGame/Editor/MiniGameConfig.asset`（Appid 清空）、`.gitignore`、Docs |
| 2026-12-25 | **导出用占位 AppID `taptap_minigame_test` 只在内存覆盖**（`-tapTapAppId`），不写进 `MiniGameConfig.asset` | 避免把假 AppID 提交/误发；正式 AppID 到了填资产或传参即可 |
| 2026-12-28 | **D-A1~D-A4：无自研后端也要账号登录 → 方案 A（云函数 + BaaS），统一选腾讯云开发 CloudBase HTTP 云函数**（[minigame_cloud_auth_design.md](./minigame_cloud_auth_design.md)） | 四端 code 换 openid 需 AppSecret，不可放客户端；各家平台云能力不通用（抖音云函数白名单、TapTap 需 TDS 工单、4399 无），故统一 HTTP 云函数入口；客户端唯一替换点 `IAuthBackend`→`CloudAuthBackend`，UI/状态机/Provider 零改动；云存档一期走 CloudBase `server` Provider，TapTap 原生 `TapCloudSave` 后置；C1–C3 约 2~2.5 人日，排在 T5 |
| 2026-12-29 | **Windows 首期只做「无第三方平台 SDK 的官方独立客户端」**（`windows_official`）；TapTap PC / Steam 等渠道版另建档位 + 独立集合 + 桌面平台适配器，不复用 `base`、不伪装 `Official` | 配置校验强制 `packageSet=base` / `distributionChannel=Official` / `clientForm=Executable`；`PlatformStandalone` 由占位实现改为受控降级（去掉裸 `NotImplementedException`，不支持能力显式回失败回调）；`buildTargetName` 未知值不再静默回落 WebGL；R1 符号体检只对 WebGL 目标执行 |
| 2026-12-29 | **平台包按宏隔离（方案 A）：根治 `TapTouchInputOverride.cs(83,9) CS0103: The name 'Tap' does not exist`** —— 用户拍板选方案 A | 平台包以 embedded 形式落 `Packages/<upmName>`（优先于 manifest 同名依赖），包内全部 asmdef + 托管 dll 加 `defineConstraints=<symbol>`，符号只写进对应 `BuildTargetGroup`；符号不满足 ⇒ 整包既不编译也不被引用，编辑器停在任意活动目标都不报错。注册表 `PlatformPackages.json` 是唯一事实源（新增平台包只加一条，代码侧不加守卫）；`PlatformPackageIsolation`（Apply/Verify）+ `Tools/vendor_platform_package.sh`（落地+打补丁+校验）+ `Tools/platform_packages_query.py`（shell 侧查询器）。`build_platform.sh` / `switch_platform.sh` 默认**能不切集合就不切**，未隔离时自动退回老的「集合↔目标配对」兜底；`ValidateConfig` 加隔离硬门禁。**已实跑验证**：关闭 Unity 后 `bash Tools/vendor_platform_package.sh taptap --from-cache` exit=0，三次批处理日志 `error CS` 均为 0，`Assembly-CSharp-Editor.dll` 产出、`taptap.runtime.rsp` 消失 → CS0103 根治。动态菜单反射签名实测为 6 参重载，已按参数类型通用绑定，注册成功 16 项 |

| 2026-12-30 | **统一 Lua 5.3.4 + 补齐 XLua 自定义 C 扩展 + WebGL 编译通过**（用户指令） | 母工程 `C:/Users/a/Documents/LastZ/xlua_build_work/compat/build_xlua_with_libs-git`：`EMSCRIPTEN` 下强制 `LUA_VERSION=5.3.4`、切 `vendor/zlib-webgl`（1.3.1，ANSI 风格，1.2.11 的 K&R 定义在 C++ 下编不过）、`lua-mpack`（`lmpack.c` + `mpack-src`，补 `stdbool.h` 与 12 处 `void*` 强转）、`compat_pbnode.c`（pbnode 五符号兼容桩）、`perflib.c`，排除 `LUA_SOCKET`；`compat_memory.c` 按 `LUA_VERSION_NUM` 分 `LUA_VTABLE`/`LUA_TTABLE`；`compat_async.cpp` 在 `__EMSCRIPTEN__` 下退化为单线程（`RunInThread` 内联、`RunInNextFrame` 入队、`AsyncUpdate` 驱动）；`i64lib.c` 修 `"%"PRIu64` → `"%" PRIu64`（C++11 字面量拼接）。**Unity 侧**：`WebGLPlugins/` 平铺（`#include "xxx.h"` 无需 `-I`，全部 Lua 头改引号包含）；因 pb static 符号 / lpeg `Instruction` / zlib 无 guard 头 / C++ 模板冲突，拆 8 个翻译单元；`xlua_webgl.cpp` 负责核心+compat+md5/aes，`_cxx.cpp` 不包 `extern "C"`；每个 TU `#define XLUA_PRODUCTION_COMPAT 1`（供 `pb.c` 的 `loadPbSchemeBinary`）；新增 `.cpp` 配 WebGL-only `.meta`。验收：静态库 779,442B/618 符号；`pinvoke_ref_test` 139/139；`smoke` 10 项全过；两份 wasm 符号体检 `missing=0` exit=0；`tu_test/` 按 Unity 多 TU 方式重编译链接等价通过 |
---

## 4. 下一步（建议顺序）

1. **解 P0（阻塞上传，优先级已高于发布链路）**：2026-12-28 17:10 新增 `Tools/wasm_symbol_check.py` 对现有正式包做符号体检，**实测扫出 13 个缺失符号**：`luaopen_lpeg` / `luaopen_mpack` / `luaopen_native` / `luaopen_pb` / `luaopen_pbnode` / `luaopen_rapidjson` / `luaopen_split` / `xluaL_loadfile` / `pbn_decode` / `pbn_global_clear` / `pbn_loadPbSchemeBinary` / `pbn_ud_parse` / `loadPbSchemeBinary`（清单见 `../TapTapBuild/symbol-report.json`）。**网络层 `GameEntry.cs` 直接调 `LuaDLL.Lua.pbn_decode`，一收包就崩** —— 当前 `../TapTapBuild` 的包**不可上传、不可上真机**。**当前口径（2026-12-28 17:22）：先跳过补源码，由上传门禁兜住** —— `Tools/taptap_upload.sh` 预检已加 `[1c/4] R1 符号门禁`（现场重扫优先 + 报告回退四重校验 + 解析失败不兜底），绕过需显式 `--skip-symbol-check`；包仍可出（用于归档/验证流水线）。补源码时按 `WebGLPlugins/README.md` 从母工程补齐并加进 `xlua_webgl.cpp` include，每补一批重跑 `python3 Tools/wasm_symbol_check.py ../TapTapBuild` 直到 `exit=0`，再重出包。
2. **TapTap 发布链路（P0 解开后）**：✅ `taptap-cli` 已登录（developer `583342`「星轺工作室」，游戏 `1224861`「小满配对」未发布）；✅ 配置化 Runner 出包 + 上传脚本已加 manifest 对账（zip sha256 / 字节数 / appId / 版本 / `result` 四重校验，实测四种异常全部 `exit=2`）+ R1 符号门禁（见 §1.6）→ **D11 口径：三能力先不接，只接广告** → P0 解开且符号体检 `exit=0` 后，`Tools/taptap_upload.sh --app-id 1224861 --dev-id 583342 --version 0.1.0 --dry-run` 复核 → `--yes` 真实上传取自测码 → 模拟器/真机跑主界面。
3. ✅ **解 P0（工程侧）已落地（2026-12-30）**：自定义 XLua C 扩展已补齐到 `WebGLPlugins/` 并接入 8 个翻译单元，emcc 编译 + 链接 + 冒烟 + 符号体检（`missing=0` exit=0）全过；**待办**：在装有 `WebGLSupport` 的 Unity 上重出 base WebGL 包，把 `minigame_step0_build.md` 跑成 `Succeeded` 并复扫新包（本机 Unity 2022.3.62f3c1 未安装 WebGL PlaybackEngine，无法跑完整 Unity WebGL 构建）。
4. **TapTap 减包 / Wasm 分包**：✅ opt1 已减包（关 `profilingFuncs`，wasm.br 10.36→8.05MB，过 10MB 红线，Errors:0）；平台 Wasm 分包降级为可选优化（>6MB 建议线，启动速度/iOS 内存），等 AppID + R1 后随 T3 评估，采集覆盖清单见计划 §2.3。
5. **统一服务层 S3 微信广告适配器（S1+S2 已落，见 §1.8/§1.9；12-28 合并 master 后广告入口在 DemoMain，见 §1.10）**：S2 已打通 Mock 下广告 UI 全流程（配置表/发奖/降级/caps 显隐，Demo 迁移后 playmode 9/9）；下一步按 [minigame_services_design.md](./minigame_services_design.md) §8 SOP 接 S3 微信（切 wechat 集合 + P0 解 + `WX.*Ad`，UV 门槛 caps 处理）/ S4 抖音（TTSDK 装包核实）/ S5 4399（只架构+mock）；真实广告位验证等 AppID + R1；云存档/排行榜/成就暂不接（预留设计 §10，口径解除后按 §8 SOP 接入）；身份层 `PlatformServices/AuthService` 仍随 T5 四端一起做，把 4399 的 `PlatformMiniGame4399` 收编为 `MiniGame4399Runtime`（现落点保留即可）；TapTap 登录按 D4-a/D5 维持直接实现（D2-b 命令串已落，见计划 §2.1）。
6. 微信纵切（纵切通了，4399 的登录/上报调用点照同一套接上）。
7. 等 4399 侧给 SDK 文件与转换工具/包体规则，再启动 Phase 4b 真机联调。
| 2026-12-29 | **平台包不入库（本地 vendor + CI 加一步）、默认档位改 Windows、菜单切换后自动跑平台脚本、脚本跨平台** —— 用户要求 | `.gitignore` 忽略整个 `/Packages/com.taptap.minigame/`；`packages-lock.json` 保持 git 源（不提交 embedded 记录）；新增 `Tools/ci_bootstrap.sh`（幂等，一次落地注册表全部平台包；`--check-only` 可当 CI 门禁）。`BuildTargetCatalog.DefaultKey` 改为 `WindowsOfficial`，新增菜单 `Build/Platform/0. 切回默认档位（Windows）`；`switch_platform.sh` 无参数走默认档位（档位名由查询器新命令 `default-key` 从 C# 读，脚本不硬编码）。新增 `PlatformHookRunner`：切完平台自动执行 `Tools/platform_hooks/<TargetKey>.py`（或档位 `postSwitchScript`），挂载在 `SwitchTo` 末尾，菜单/面板/脚本效果一致；钩子只告警不回滚。示例 `WindowsOfficial.py` 复核 Standalone 目标与宏泄漏。新增 `Tools/_common.sh` 统一宿主差异（python3/python/py -3 验版本、找 Unity、判断 Unity 是否在跑），三脚本共用；查询器统一 LF 输出根治 Windows CRLF（原先 shell 侧靠 `strip_cr` 管道，会吞退出码）。`vendor_platform_package.sh` 修 `git clone` 的 URL 片段（改用 `--branch`）并删落地包的 `.git`。**未在 Unity 中编译**（工程规则）；C# 只做括号配平 / 符号引用核对 / 未使用参数清理 |
| 2026-12-30 | **全平台 XLua 原生库统一 Lua 5.3.4**（用户指令） | 母工程 `build/CMakeLists.txt`：`XLUA_PRODUCTION_COMPAT=ON` 下所有平台强制 `LUA_VERSION=5.3.4`（非 5.3.4 直接 FATAL_ERROR）；新增 `lua-compat/compat_lua54.c` 为 276 导出契约里的 12 个 5.4 专属符号补 5.3 shim（`lua_setwarnf`/`lua_warning`/`lua_toclose`/`lua_closeslot`/`lua_newuserdatauv`/`lua_getiuservalue`/`lua_setiuservalue`/`lua_closethread`/`lua_resetthread`/`lua_setcstacklimit`/`luaL_typeerror`/`luaL_addgsub`）；compat 的 Windows 构建不再定义 `LUA_BUILD_AS_DLL`（只走 `.def`，避免多导出 `lua_newuserdata`/`lua_getuservalue`/`lua_setuservalue`/`luaopen_bit32` 破坏 276 契约）；compat+WIN32 统一加 `_CRT_SECURE_NO_WARNINGS _CRT_NONSTDC_NO_WARNINGS`（UWP 把 `pb.c` 的 setmode/fopen 警告升级为 C4996）。**本机重出**：Win64/Win32/UWP x86+x64（各 276 导出，序号与旧 5.4.6 逐条一致）、Android arm64-v8a/armeabi-v7a/x86（含契约全部 276，arm64 LOAD 对齐 0x4000）、WebGL 静态库；全部内嵌 `Lua 5.3.4`、`xlua_get_lib_version()`=105。验收：行为矩阵 56/57 与生产一致（唯一差异 `AES.decrypt.empty` 是生产库自身非确定性，连跑 3 次 3 个结果）；276 导出 `ctypes` 全解析；rapidjson/pb/lpeg/socket/cutils/split/i64 加载正常。**已替换** `Assets/Plugins/` 下 Win64/Win32/Android×3/WSA x86+x64（保留 `.meta`）；iOS/macOS/Linux/UWP-ARM 本机无工具链，脚本 `xlua_build_work/compat/build_all_platforms_lua534.sh` 留对应分支。备份：`xlua_build_work/backup-before-lua534/`；报告：`xlua_build_work/compat/UNIFY_LUA534_REPORT.md` |
| 2026-12-31 | **Android 真机冒烟 + 缺原生 SDK 受控降级 + 测试/正式包区分**（用户指令） | Pixel 8（Android 16 / arm64）实测 `MyUnity-debug.apk` 安装 Success、启动即崩：`SDKManager.Initialize` 装配 `PlatformAndroid("com.sdkmanager.SdkListener")` 时 `AndroidJavaProxy` 构造抛 `ClassNotFoundException`（无捕获，主线程死，黑屏；复测一致）。**运行时修复**：装配点 try/catch → 缺类装配新文件 `PlatformAndroidStub.cs`（口径对齐 `PlatformStandalone`：登录/支付/原生数据显式失败回调、能力矩阵 `ANDROID_CAPS`、打点告警去重）；`SDKManager.IsShowLogoOk` 修复降级下 `Android?.Call` 的 NRE 并放行启动门禁；`VersionCode` 空值兜底 "1"。**测试/正式包区分**：`BuildTargetConfig` 新增 `androidNativeSdk`（false=测试包：dex 不校验+运行时降级；true=正式包：`AndroidBuildStep.ValidateArtifacts` 校验 `classes*.dex` 含 `Lcom/sdkmanager/SdkListener;`，缺失报错拦在出包阶段；调试签名一律按测试包）；`build-manifest.json` 新增 `nativeSdk: full/stub`；打包配置编辑器/`BuildTargets.asset`/`Clone()`/`Validate()` 同步。**参考结论**：`D:/Unity Projects/LastZ` 的 Android 包全部走外部 gradle 流水线（`unity_build_script.py` → `PublishTool.BuildAndroidDev/BuildAndroid` 导出 → `assembleDebug/assembleRelease`），原生 SDK 在 gradle 层注入、Unity 工程内同样没有；测试/正式区分用 `FINAL_RELEASE` 宏 + `BuildOptions.Development` + `__LOG` 宏 + 测试包名 `com.im30.aps.debug`——本工程收进配置字段 + dex 门禁，语义等价。文档同步 `BuildPakcage.md` §3.4/§3.5、`platform_build_config_design.md` §3.2/§16.4。静态校验：括号配平（与 HEAD 基线一致）、`git diff --check` 无新增问题；**未运行 Unity**，降级修复需重新出包真机重验 |
