# 配置驱动的多平台打包设计（9 档位）

> 状态：🟢 设计定稿（2026-12-28），第一档 `taptap_minigame` 同步落地实现；2026-12-29 新增第 8 档 `windows_official`（见 §9）；
> 2026-12-31 新增第 9 档 `webgl_h5`（自有服务器纯 H5 网页，见 `BuildPakcage.md` §4）；
> 2026-12-30 补齐第 1 档 `android_official` 的切平台 + 打包链路（见 §16）；2026-12-30 按「操作分类」重构 Build 菜单（见 §15，**§15 为当前菜单的唯一权威说明**，§11/§13/§14 中的旧菜单路径为历史记录）；2026-12-30 新增 `Build/打包配置/*`（打包配置编辑器，见 §15.4）
> 父级：[minigame_plan.md](./minigame_plan.md) §1.1 / §1.2 · [minigame_technical_design.md](./minigame_technical_design.md) §3.2 / §3.3
> 相关：[taptap_implementation_plan.md](./taptap_implementation_plan.md) · [taptap_export_report.md](./taptap_export_report.md) · [minigame_progress.md](./minigame_progress.md)
> 代码落点：`Assets/Editor/PlatformBuild/` · `Tools/build_platform.sh`

---

## 1. 目标与范围

**一句话**：把散落在 4 个构建器 / 3 份 Profile / `ProjectSettings.asset` 手写宏里的平台差异，收敛成**一份配置源 + 一个统一入口 + N 份档位配置**，做到「选一个 `targetKey` → 校验 → 出包 → 校验产物」，其余档位按配置增量接入，不再复制构建器。档位数量不写死：新增平台 = 配置资产加一条 + `ResolveStep` 注册一个 `IBuildStep`。

**当前覆盖的 9 个目标**（用户口径）：

| # | targetKey | 含义 | 构建族 |
|---|---|---|---|
| 1 | `android_official` | Android 原生 APK（官方包，无第三方平台 SDK） | A 原生 App |
| 2 | `ios_official` | iOS 原生 IPA（官方包） | A 原生 App |
| 3 | `taptap_app` | TapTap 平台游戏（原生 APK/IPA 上架 TapTap 渠道） | A 原生 App |
| 4 | `wechat_minigame` | 微信小游戏 | B WebGL 小游戏 |
| 5 | `douyin_minigame` | 抖音小游戏 | B WebGL 小游戏 |
| 6 | `taptap_minigame` | TapTap 小游戏（WebGL/WASM） | B WebGL 小游戏 |
| 7 | `minigame_4399` | 4399 小游戏 | B WebGL 小游戏 |
| 8 | `windows_official` | Windows 原生独立客户端（`.exe` + `*_Data`，无第三方平台 SDK） | C 桌面原生 |
| 9 | `webgl_h5` | 自有服务器纯 H5 网页（`index.html` + `Build/` + `StreamingAssets/`，无小游戏 SDK） | D 纯 Web 静态站点 |

> 第 4~7 档（四类 WebGL 小游戏）与第 9 档 `webgl_h5` 同属 **WebGL 平台族、平级互斥**：
> 切平台（`ApplySettings`）与打包（`EnsureBuildableNow`）共用 `BuildTargetConfig.WebGLPlatformDefines` /
> `PlatformBuildRunner.ExclusivePlatformDefines`，任一档位切换都会剔除其余四档的平台宏，打包前也拒绝互斥宏残留。

**必须分开的概念**（继承 `minigame_plan.md` §1.1）：

- `RuntimeKind`：Editor / Android / iOS / WeChatMiniGame / DouyinMiniGame / TapTapMiniGame / MiniGame4399 / StandaloneWindows / WebGLH5 —— 运行时形态，决定 `SDKManager.Initialize` 的 `#if` 分支。
- `ClientForm`：MiniGame / APK / IPA / Executable / WebPage —— 产物形态，决定构建族与后处理链。
- `DistributionChannel`：Official / WeChat / Douyin / TapTap / 4399 —— 分发渠道，决定上传脚本与服务端账号口径。
- **`taptap_minigame` 与 `taptap_app` 共享 `DistributionChannel=TapTap` 和 `platform=taptap` 身份，但 `RuntimeKind`、`ClientForm`、SDK 包与宏完全不同**，不能合并成一个档位，也不能把账号体系拆成两套。
- **Windows 相关的三种目标不能混用**（详见 §9.1）：①Windows 原生独立客户端（本档位）；②TapTap PC 等渠道版（需另建档位 + 独立 Package 集合 + 桌面平台适配器）；③TapTap 小游戏跑在 PC 浏览器/客户端（仍是 WebGL 小游戏目标）。

**本期范围**：
- ✅ 配置源 + Runner + Step 契约 + 8 档位配置资产（全部建档，未就绪档位显式标注阻塞原因）
- ✅ 第一档 `taptap_minigame` 完整接入（正式 AppID `1224861`）
- ✅ 外部多目标编排脚本骨架（SDK 互斥下的逐目标独立进程）
- ❌ 不重写已验证的 `TapTapMiniGameBuilder` / `MiniGame4399Builder` 内部逻辑，只做 Step 适配
- ❌ 不为未就绪档位伪造 SDK 对接（P0、签名、4399 SDK、抖音插件的既有阻塞维持不变）

---

## 2. 现状盘点：为什么现在不是「配置驱动」

| 维度 | 现状 | 问题 |
|---|---|---|
| Profile | `TapTapBuildInfo.asset`、`MiniGame4399BuildInfo.asset`、`Assets/TapTapMiniGame/Editor/MiniGameConfig.asset` | 三套互不感知； TapTap 插件配置是插件私有资产，不能当唯一事实源 |
| 入口 | `Build/TapTap/2`、`Build/4399/1..3`、`Build/Build WeChat Mini Game` | `WeChatMiniGameBuilder.cs` 仍是 2021 年手工拷贝版，未走官方转换工具 |
| 宏 | `ProjectSettings.asset` 中 `scriptingDefineSymbols`（WebGL 仅 `TAPTAP_MINIGAME;MINIGAME`，Android 仅 DOTWEEN 系列） | 手写、无配置来源；构建后 Unity 回写 `MOREMOUNTAINS_NICEVIBRATIONS` 等噪声 |
| PlayerSettings | `companyName=DefaultCompany`、`applicationIdentifier` 空、Android keystore 空、iOS 签名空 | 原生档位出包前必须按档位覆盖 |
| Package 集合 | `Packages/minigame/manifest.{base,wechat,douyin,taptap,4399}.json` + `switch_package_set.sh` + `PackageSetValidator` | 只管包集合，不联动宏/配置/产物；换插件需关 Unity |
| 原生平台层 | `PlatformAndroid.cs` / `PlatformIOS.cs` 已实现 `IPlatformNative`，`SDKManager.Initialize` 已按 `UNITY_ANDROID` / `UNITY_IOS` 装配 | 平台层有了，缺构建器与签名配置 |
| 产物后处理 | `TapTapArtifactValidator`、`MiniGame4399Builder.Inject/Validate`、`Tools/taptap_upload.sh` | 已有能力，需要挂到统一流水线的 Step 上 |

**SDK 硬互斥**（决定编排方式，不是配置能绕过的）：
- `com.qq.weixin.minigame` 与 `com.taptap.minigame` 不能共存（TapTap 官方要求卸载 wx SDK / minihost SDK）。
- `taptap_app` 需要 TapSDK（原生 Android AAR / iOS Framework），与 `com.taptap.minigame` 的 WebGL 插件不是同一套包。
- 抖音 TTSDK/BGDT 走 `.unitypackage` 导入 `Assets/`，不在 UPM manifest 中。

**结论**：配置驱动的是「**单目标可复现构建**」；**多目标批量构建必须由 Unity 外的编排脚本逐目标起独立进程**，每个进程只加载一个 Package 集合。

---

## 3. 配置源设计

### 3.1 资产与加载

- 资产：`Assets/Editor/PlatformBuild/BuildTargets.asset`（`BuildTargetCatalog : ScriptableObject`，菜单 `Create > MiniGame > Build Targets`）。
- 每条记录是一个 `BuildTargetConfig`，`targetKey` 唯一。
- `PlatformBuildRunner` 通过 `BuildTargetCatalog.LoadOrDefault()` 读取；`-configPath <asset>` 可指定备用配置资产（用于 CI 不同发行版本）。
- 命令行覆盖只改内存副本，**不落盘**（延续 `TapTapMiniGameBuilder.BuildAll` 的 `-tapTapAppId` 口径，避免假 AppID 或临时版本号进版本库）。

### 3.2 `BuildTargetConfig` 字段

| 分组 | 字段 | 类型 | 说明 |
|---|---|---|---|
| 身份 | `targetKey` | `BuildTargetKey` 枚举 | 7 档位唯一键，命令行 `-buildTargetKey` 传入 |
| | `runtimeKind` | `RuntimeKind` | 对齐 §1 概念模型，决定平台分支语义 |
| | `clientForm` | `ClientForm` | MiniGame / APK / IPA |
| | `distributionChannel` | `DistributionChannel` | Official / WeChat / Douyin / TapTap / 4399 |
| | `displayName` | string | 菜单/日志可读名 |
| | `ready` | bool | 是否具备真实出包条件；false 时 Runner 只做配置预检并列出 `blockers` |
| | `blockers` | string | 未就绪原因（P0 / 缺 SDK / 缺签名等），构建时直接回显 |
| 构建 | `buildTarget` | `BuildTarget` | WebGL / Android / iOS / StandaloneWindows64 / StandaloneWindows（未知值直接报错，不回落 WebGL） |
| | `packageSet` | string | `base` / `wechat` / `douyin` / `taptap` / `4399` / `taptap_app`（Windows 官方独立客户端用 `base`） |
| | `defineSymbols` | string | 分号分隔，追加到目标组现有宏（幂等、保留 DOTWEEN 等公共宏） |
| | `appId` | string | 平台公开 AppID（TapTap 小游戏 `1224861`；4399 侧 `gameAppId` 分开存） |
| | `developerId` | string | 渠道开发者 ID（TapTap `583342`），供上传脚本使用 |
| | `appVersion` | string | 三段 `x.y.z`（对齐 `taptap_upload.sh` 与 Android `bundleVersion` / iOS `CFBundleShortVersionString`） |
| | `bundleId` | string | Android packageName / iOS Bundle Identifier |
| | `productName` | string | 产品显示名（商店/安装后名称） |
| | `orientation` | int | `0` 竖屏 / `1` 横屏，与插件 `TJScreenOritation` 和 `game.json.deviceOrientation` 对齐 |
| | `outputDir` | string | 输出目录（相对工程根或绝对路径） |
| | `uploadScript` | string | 可选后处理上传命令路径（如 `Tools/taptap_upload.sh`），Runner 只记录不自动执行真实上传 |
| TapTap 小游戏专属 | `taptapAssetLoadType` | int | `0` CDN / `1` 包内（对齐 `TapTapBuildInfo.assetLoadType`） |
| | `taptapCdn` | string | CDN 模式必填 |
| | `taptapMemorySize` | int | 预分配堆 MB，>0 且 <1024 |
| | `taptapCompressDataPackage` | bool | 对齐 `ProjectConf.compressDataPackage` |
| | `taptapBuildDescription` | string | 对齐 `ProjectConf.buildDescription` |
| | `taptapDevelopBuild` / `taptapScriptDebugging` | bool | 对齐 `CompileOptions` |
| 原生专属 | `androidKeystoreName` / `androidKeyaliasName` | string | 发布签名，由外部注入密码，不进配置资产 |
| | `androidNativeSdk` | bool | Android 原生 SDK（`com.sdkmanager.SdkListener`）注入口径：`true`=正式包（外部构建注入，出包校验 dex 必须含该类，缺失报错）；`false`=测试包（dex 不校验，运行时缺类自动装配 `PlatformAndroidStub` 受控降级，登录/支付/广告显式失败、游戏流程可用）。调试签名构建一律按测试包处理。manifest 记 `nativeSdk: full/stub` |
| | `iosTeamId` | string | Apple 签名 Team ID；描述文件/证书由 Xcode 环境提供 |

> 密码、AppSecret、`session_key`、keystore 密码一律不进配置资产、不进日志；签名密码由构建机环境变量或 CI secret 注入。

### 3.3 档位配置表（初始建档值）

| targetKey | buildTarget | packageSet | defineSymbols | appId / 渠道 | ready | 阻塞 |
|---|---|---|---|---|---|---|
| `android_official` | Android | `base` | （沿用现有 Android 宏） | 无（官方直发） | true | 已实跑出包（IL2CPP + ARM64，`com.readygo.lm`，见 §16.4） |
| `ios_official` | iOS | `base` | （沿用现有 iOS 宏） | 待定 | false | 缺 Bundle ID、Apple 签名、发布构建器 |
| `taptap_app` | Android + iOS | `base` + TapSDK | `TAPTAP_APP` | `1224861`（商店 AppID 待核实） | false | 需另接 TapSDK Unity 插件、渠道参数与原生签名 |
| `wechat_minigame` | WebGL | `wechat` | `WECHAT_MINIGAME;MINIGAME` | 待定 | false | P0 XLua undefined symbol；`WeChatMiniGameBuilder` 需改走官方转换 |
| `douyin_minigame` | WebGL | `douyin` | `DOUYIN_MINIGAME;MINIGAME` | 待定 | false | TTSDK/BGDT 未装；P0 |
| `taptap_minigame` | WebGL | `taptap` | `TAPTAP_MINIGAME;MINIGAME` | `1224861` / dev `583342` | **true** | 无（R1 运行结果待真机验证） |
| `minigame_4399` | WebGL | `4399` | `MINIGAME_4399;MINIGAME` | 待定 | false | 按口径只做架构，不拿 SDK 文件；P0 |
| `windows_official` | StandaloneWindows64 | `base` | （首期留空，沿用 Standalone 组现有宏） | 无（官方直发） | **true** | 需 Windows 构建机实跑验证（见 §9） |
| `webgl_h5` | WebGL | `base` | `WEBGL_H5` | 无（自有服务器） | **true** | 纯静态网页，与小游戏宏互斥隔离；待实跑（见 `BuildPakcage.md` §4） |

**第一档 `taptap_minigame` 的具体值**：`appVersion=0.1.0`、`orientation=0`（竖屏）、`assetLoadType=1`（包内）、`memorySize=496`、`outputDir=../TapTapBuild`、`uploadScript=Tools/taptap_upload.sh`、`bundleId=`（小游戏无）、`taptapDevelopBuild=false`、`taptapScriptDebugging=false`。占位 AppID `taptap_minigame_test` 不再使用。

---

## 4. 统一入口与六步流水线

```
PlatformBuildRunner.BuildFromCommandLine()
  -buildTargetKey <key> [-configPath <asset>] [-appId <id>] [-outputDir <dir>]
  [-buildVersion <x.y.z>] [-validateOnly]
  注：版本号参数必须叫 -buildVersion，不能用 -version（Unity 内置参数会打印版本后直接退出）
        │
        ▼
  1. Load & ValidateConfig   读 BuildTargets.asset → 校验字段 + ready/blockers + Package 集合
        │
        ▼
  2. SnapshotSettings        快照 PlayerSettings（宏 / bundleId / version / productName / keystore / orientation）
        │
        ▼
  3. ApplySettings           按配置写宏 + PlayerSettings（仅内存/资产可 API 修改项，幂等）
        │
        ▼
  4. ResolveStep             按 targetKey 取 IBuildStep（TapTap / 4399 / 未来各平台）
        │
        ▼
  5. Step.Execute            BuildPipeline.BuildPlayer 或插件导出 → 平台后处理/注入
        │
        ▼
  6. ValidateArtifact + Manifest   产物校验 → 写 build-manifest.json（key/版本/sha256/时间）
        │
        └─ finally: RestoreSettings 还原快照，防 ProjectSettings.asset 宏噪声与串档
```

**关键约束**：
1. **构建前守卫**：`PackageSetValidator.ValidateFor(config.packageSet)` 必须为空；集合不符直接失败，不自动切包（切包要重启 Unity，必须在外部完成）。`taptap_app` 的原生集合校验复用 `base` 规则 + 检查 TapSDK 存在。
2. **宏策略**：`ApplySettings` 只增补 `config.defineSymbols` 到对应 `BuildTargetGroup`，保留既有公共宏；`finally` 恢复快照，避免 `MOREMOUNTAINS_NICEVIBRATIONS` 之类回写污染提交（延续 2026-12-25 决策）。
3. **Step 契约**（`IBuildStep`）：`string Name { get; }`、`List<string> Execute(BuildTargetConfig config, BuildContext context)`；返回空列表=成功，否则为错误列表。Runner 统一打日志、统一设置批处理退出码（`EditorApplication.Exit(1)`）。
4. **已有资产复用**：`TapTapMiniGameStep` 直接调用 `TapTapMiniGameBuilder.Validate / ApplyBuildInfo / Build` 与 `TapTapArtifactValidator.Validate`，把 `BuildTargetConfig` 的 TapTap 字段映射到 `TapTapBuildInfo`（内存实例，不写 `TapTapBuildInfo.asset`）。原 `Build/TapTap/*` 菜单与 `BuildAll` 入口保持兼容，零回归。
5. **上传分离**：Runner 默认**不执行真实上传**（外部动作需显式确认）；输出 build-manifest.json 后由人工或 CI 调 `Tools/taptap_upload.sh --app-id ... --dev-id ... --version ... --yes`。
6. **日志脱敏**：与 `SDKManager.MaskSensitiveLogData` 同口径，凭据不进日志；配置资产本身不含 secret。

---

## 5. 外部编排（多目标 / CI）

`Tools/build_platform.sh`：单目标入口，也可批量。

```bash
# 单个目标（需先切好 Package 集合）
./Tools/build_platform.sh taptap_minigame --validate-only
./Tools/build_platform.sh taptap_minigame --app-id 1224861 --version 0.1.0

# 批量（按档位配置逐目标独立进程；未就绪档位跳过并打印 blockers）
./Tools/build_platform.sh --all-ready
```

批量流程（每个目标一次 Unity 批处理进程，因 SDK 互斥）：
1. 读 `BuildTargets.asset` 中目标档位的 `packageSet`；若与当前 `Packages/manifest.json` 不一致，调用 `Packages/minigame/switch_package_set.sh <set> --clean`（需 Unity 已关闭）。
2. 启动 Unity `-batchmode -quit -projectPath <root> -executeMethod PlatformBuildRunner.BuildFromCommandLine -buildTargetKey <key>`。
3. 收集退出码与 `build-manifest.json`，归档产物；失败立即停止后续目标。
4. 批量结束时切回 `taptap` 集合（保证工作区回到当前主用档位）。

> 插件副作用（`ProjectSettings.asset` 的 `webGL*`、TMP 字体、Sirenix meta、`XLuaGen/link.xml`、`UnityConnectSettings.asset`、`Assets/TJ-WASM-SDK-V2/`、`MiniGameConfig.asset`）按 [taptap_implementation_plan.md](./taptap_implementation_plan.md) 既定清单还原/gitignore；Runner 负责可 API 修改的宏/PlayerSettings 与 `MiniGameConfig.asset` 文本快照，其余由 `Tools/build_platform.sh` 在构建前后 `git status` 差集内按 `is_side_effect()` 白名单自动 `git checkout` 还原，白名单外新增脏文件打印告警。

---

## 6. 分期落地与验收

| 期 | 内容 | 验收 |
|---|---|---|
| P1（本期） | `BuildTargetConfig` / `BuildTargetCatalog` / `IBuildStep` / `PlatformBuildRunner` / `TapTapMiniGameStep` + `BuildTargets.asset`（7 档）+ `Tools/build_platform.sh` | Unity 批处理编译 0 error；`-validateOnly` 命中 `taptap_minigame` 且校验通过；未就绪档位返回明确 blockers；`Build` 实跑产出 `game.zip` 校验 Errors:0 |
| P2 | 解 P0 后接微信/抖音/4399 档位；`WeChatMiniGameBuilder` 改走官方转换 | 各档 `-validateOnly` + 产物校验通过 |
| P3 | 原生三档：签名参数注入、TapSDK 插件接入、Gradle/Xcode 后处理 | APK/AAB、IPA 产出并可安装 |
| P4 | CI 四/七目标矩阵、归档与校验和、自动上传（需显式授权） | 一键批量出包，产物可追溯 |

**第一档验收清单**：
- [ ] `BuildTargets.asset` 存在且含 7 条唯一 `targetKey`，`taptap_minigame.appId=1224861`、`ready=true`
- [ ] `-buildTargetKey taptap_minigame -validateOnly` 在 `taptap` 集合下返回 0、无 error CS、宏/集合/Profile/插件全部通过
- [ ] `-buildTargetKey wechat_minigame -validateOnly` 返回非 0 且打印明确 blockers（P0）
- [ ] 构建后 `ProjectSettings.asset` 无宏噪声，与原工作区一致
- [ ] 真实出包后 `TapTapArtifactValidator` Errors:0；`Tools/taptap_upload.sh --preflight` 通过

---

## 7. 风险与回退

> 2026-12-28 按实际代码核对；2026-12-28 16:20 落地第 1/2/4/5 条（提交 `eeb7b4e`）；2026-12-28 17:10 复核上一轮代码修掉 5 处缺陷并落地第 7/8/9/10 条。「已落地」= 代码/脚本已有实现；「未落地」= 仅文档约定或纯人工，尚无自动兜底；「回退动作」= 出问题时可立即执行的具体动作。

| 风险 | 影响 | 已落地 | 未落地 | 回退动作 |
|---|---|---|---|---|
| 插件在批处理里写 `ProjectSettings.asset`、TMP 字体、Sirenix meta、`UnityConnectSettings.asset` 等，Runner 快照覆盖不全 | 工作区脏、串档、误提交 | `SettingsSnapshot` 快照/还原 WebGL/Android/iOS 三组宏、`productName`、`bundleVersion`、Android/iOS bundleId，以及 `MiniGameConfig.asset` 整文件文本（`FileSnapshot`），在 `Build()` 的 `finally` 执行；`Tools/build_platform.sh` 每次 Unity 执行前后做 `git status` 差集，自动还原白名单副作用、告警白名单外新增脏文件（提交 `eeb7b4e`）。**复核修正**：`FileSnapshot` 原先用 `File.Exists` 判工程内相对路径，依赖进程 CWD，Unity 不在工程根启动时快照静默失效；已改为 `ToAbsolute()` 基于 `Application.dataPath` 转绝对路径。脚本还原原按整行比较，会把「构建前已脏、构建后状态码变化」的用户改动误判为副作用并 `git checkout` 掉；已改为按路径比对，构建前已脏的路径一律不还原、只告警 | `UpdateWebGL2()`/`GetBuildOptions()` 的 WebGL 设置仍靠编排脚本白名单还原（非快照）；Unity 被 kill -9 时 C# `finally` 不执行，需靠编排脚本兜底；Unity 自身还会在启动时追加插件宏（如 `MOREMOUNTAINS_NICEVIBRATIONS`），快照会忠实保留，需人工 `git checkout` | 按既定清单 `git checkout -- ProjectSettings.asset ProjectSettings/UnityConnectSettings.asset Assets/TapTapMiniGame/Editor/MiniGameConfig.asset` + TMP 字体 + Sirenix meta；新增档位副作用先加进 `is_side_effect()` 白名单 |
| 配置事实源 drift（现为三源：`BuildTargets.asset` / `TapTapBuildInfo.asset` / `MiniGameConfig.asset`） | 配置不一致、产物用错 AppID/版本 | `TapTapMiniGameStep` 用 `config.ToTapTapBuildInfo()` 生成内存实例；`TapTapBuildInfo` 已标 `[Obsolete]` 并在 `LoadOrDefault()`/`BuildAll()`/`ValidateArtifact()`/`SetWebGLDefines()` 打弃用告警；新增 `ValidateArtifactBatch(dir, orientation, cdn)` 按显式参数校验；Runner `ValidateConfig` 校验旧资产存在时 `appId` 必须与配置源一致（提交 `eeb7b4e`） | 旧菜单 `Build/TapTap/*`、`BuildAll()` 与 `ApplyDefineSymbols/ClearDefineSymbols` 仍保留兼容入口，未物理删除 | 统一以 `BuildTargets.asset` + `build-manifest.json` 为事实源；旧入口仅作兼容，出现一致性拦截时以配置源为准修正或移除旧资产 |
| 档位提前建空记录导致误构建 | 出无效包 | `ValidateConfig(effective, true)` 在 `ready=false` 时直接拒绝并输出 blockers；`ResolveStep` 对未实现档位返回 null 形成双保险 | 无 | 确认 `BuildTargets.asset` 对应档位 `ready=false`，重跑 `-validateOnly` 应非 0 并打印 blockers；不要手改 `ready` 绕过 |
| `targetKey` 解析失败静默回落默认档 | 拼错参数时安静打出 TapTap 包并可能上传错渠道 | `ParseKey` 支持下划线/连字符规范化后匹配枚举名；`BuildFromCommandLine` 对缺失/未知 key 直接 `code=1` 并打印明确错误，`build_platform.sh` 由查询器校验档位（提交 `eeb7b4e`）。**复核修正**：`Enum.TryParse` 会把纯数字当合法值（`-buildTargetKey 6` → `TapTapMiniGame`、`99` → 未定义值），已加数字前置拒绝 + `Enum.IsDefined` 校验，实测 `6` 返回 `exit=1` | 无 | 已消除静默回落；CLI 报未知 key 时按提示改为配置里现有档位之一 |
| `BuildTargets.asset` 单一配置源未进版本库 | 资产丢失/误删即退回内存默认，appId 空、版本号回到 `Application.version` | 资产含 `.meta` 已随配置驱动打包整套代码提交 `eeb7b4e`，内容与 §3.3 一致 | 无 | `git checkout -- Assets/Editor/PlatformBuild/BuildTargets.asset`；若资产丢失再走菜单 `Build/Platform/2. 生成/刷新 BuildTargets.asset` |
| TapTap 平台游戏（`taptap_app`）与小游戏共用 AppID 猜测有误 | 原生渠道参数错、上架失败 | 该档 `ready=false`，Runner 拦截 | §4 承诺的「检查 TapSDK 存在」未实现（该档 `ready=false` 已由 Runner 拦截） | **已落地**：配置源与 `BuildTargetCatalog` 默认值里 `taptap_app.appId` 已清空；`ValidateConfig` 新增守卫——该档 appId 若与小游戏 appId 相同直接拒绝构建；启用前用 `taptap-cli identity list-games` 核实商店实体与 TapSDK 版本 |
| 产物目录固定 `../TapTapBuild`，逐次覆盖 | 无历史版本可回退，故障后无法取回上一个可用包 | `build-manifest.json` 记录 targetKey/appId/version/时间/产物字节数与 sha256；**已落地归档**：Runner 构建前把上一版产物目录整体 `Directory.Move` 到 `<outputDir>-archive/<version>-<yyyyMMdd-HHmmss>/` 并立即重建空输出目录，默认保留最近 5 份（`-keepArchives <n>` 可调，`0` = 不归档），归档失败只告警不阻断构建。**2026-12-28 真实触发验证并修 3 处缺陷**（此前归档代码从未实跑过）：①`PruneArchives` 用 `Array.Sort(Ordinal)` 按目录名排序，而目录名是 `<version>-<时间戳>`，会退化成按版本号排（`0.10.0` < `0.2.0`），**删掉较新归档、保留旧的**——已改为解析目录名尾部时间戳排序（解析不出则回退目录 mtime，避免误删非脚本创建的目录）；②`outputDir` 为空时 `Path.GetFullPath("")` 会回落工程根，**归档会把整个工程搬走**——已在 `GetFullPath` 之前拒绝空值，并加工程根/文件系统根/`Assets`/`Packages`/`ProjectSettings`/`Library`/`Temp`/`Logs` 白名单守卫；③同一秒重复归档会撞名导致 `Directory.Move` 抛异常——已加冲突序号后缀 | 归档目录本身不受 git 管理，需自行纳入备份；归档只保留最近 5 份，更早的会被 `PruneArchives` 清理 | 回退到某个历史包：直接取 `../TapTapBuild-archive/<version>-<timestamp>/` 下的 `game.zip`；用对应目录里的 `build-manifest.json` 核 sha256 后再上传（`taptap_upload.sh --pkg-dir <归档目录>`） |
| 上传与构建产物脱钩 | 上传旧包 / 错版本 / 错 AppID | `taptap_upload.sh` 有 `--preflight`、`--dry-run`、`--yes` 门禁与三段版本号正则；**已落地对账**：预检阶段强制读 `build-manifest.json`，比对 zip 的 sha256 与字节数、`result==SUCCESS`、以及 `--app-id`/`--version` 与 manifest 的 `appId`/`appVersion`；任一不符直接 `exit=2`。产物侧同步加固：`TapTapArtifactValidator.Validate` 新增 `expectedAppId`/`expectedVersion` 参数，校验 `game.json` 的 `appId` 与 `productVersion`（`TapTapMiniGameBuilder.Build` 已传入 Profile 值）。**2026-12-28 补落地 R1 符号门禁**：预检阶段新增 `[1c/4]`，见第 10 条 | 默认强制对账，绕过需显式加 `--skip-manifest-check`（会打印告警）；对账只在预检阶段做，CLI 上传成功后的远端一致性仍依赖平台侧校验 | 对账失败时脚本已自动中止；若已误传，去 TapTap 后台删除已建开发版本（idempotency-key 见 `taptap_upload.sh`）；紧急绕过用 `--skip-manifest-check` |
| 切 Package 集合是破坏性的（`--clean` 删 `Library/`） | 中途失败留下半切换工作区与长耗时重导入 | `switch_package_set.sh` 校验集合合法性、wx/taptap 互斥、拒绝 Unity 运行时切换；同集合时跳过；**已落地回滚**：`build_platform.sh` 用 `detect_current_set()` 按内容识别当前集合，切换失败或构建失败时 `rollback_set()` 切回原集合（不带 `--clean`，避免二次删 `Library/`）；`--no-rollback` 可关闭；`--all-ready` 改为 `ready_keys()` 从 `BuildTargets.asset` 读 `ready=true` 档位，不再硬编码 | 回滚只切 `Packages/manifest.json` 并删 `packages-lock.json`，`Library/` 已被 `--clean` 删除的事实无法回退（重导入耗时仍在）；构建**成功**后不回滚集合，工作区停在目标集合上（多档位连跑时由下一次切换接管） | 手工切回主用集合：`bash Packages/minigame/switch_package_set.sh taptap`，必要时重跑 Unity 解析；脚本自动回滚失败时按提示手工执行同一命令 |
| R1 自定义 XLua C 扩展源码缺失（20+ undefined symbol） | 链接器豁免下能出包、运行时调用即崩；其余三端链接直接失败 | 产物校验 Errors:0；manifest 记录插件 `convertToolVersion=2.0.22`；**已落地符号体检**：新增 `Tools/wasm_symbol_check.py`，纯 Python 解析 wasm 二进制的 import 段（无需 emcc/wasm-objdump/llvm-nm），识别未静态链接的 `luaopen_*`、`xluaL_*` 与 `pbn_*`/`loadPbSchemeBinary`；`build_platform.sh` 构建成功后自动执行并写 `<outputDir>/symbol-report.json`（默认告警，`--strict-symbol-check` 才阻断，`--no-symbol-check` 关闭）。**2026-12-28 补落地上传侧硬门禁**：`taptap_upload.sh` 预检新增 `[1c/4] R1 符号门禁`——①优先**现场重扫**包目录（权威，不依赖旧报告）；②目录无未压缩 `.wasm` 才回退读 `symbol-report.json`，并校验报告 `missing` 为空、`r1_resolved` 不为 false、扫描文件都在当前包目录内、报告 mtime 不早于 `build-manifest.json`（防上一次构建残留）；③目录有 `.wasm` 但重扫失败（脚本缺失/解析失败）**直接拒绝**，不拿旧报告兜底；④任一不满足 `exit=2`，绕过需显式 `--skip-symbol-check` | **体检实测结论（2026-12-28）**：对 `../TapTapBuild/webgl/Build/webgl.wasm` 扫出 **13 个缺失符号** —— `luaopen_lpeg` / `luaopen_mpack` / `luaopen_native` / `luaopen_pb` / `luaopen_pbnode` / `luaopen_rapidjson` / `luaopen_split` / `xluaL_loadfile` / `pbn_decode` / `pbn_global_clear` / `pbn_loadPbSchemeBinary` / `pbn_ud_parse` / `loadPbSchemeBinary`。**这不是「可能崩」而是「必然崩」**：网络层 `GameEntry.cs` 直接调 `LuaDLL.Lua.pbn_decode`，一收包就崩。补齐源码前该包不可上传、不可上真机。**当前口径（2026-12-28 17:22）：先跳过补源码，改由上传门禁兜住**——包仍可出（用于归档/验证流水线），但 `taptap_upload.sh` 会拒绝上传 | 补齐顺序按 `WebGLPlugins/README.md` 从母工程拿源码放进 `WebGLPlugins/` 并加进 `xlua_webgl.cpp` 的 include 列表；每补一批重跑 `Tools/wasm_symbol_check.py ../TapTapBuild` 直到 `exit=0`；清单见 `symbol-report.json`；微信/抖音/4399 三档解封前同样要求 `exit=0`（它们没有链接豁免，缺失会直接链接失败）。若确需上传已知会崩的包做平台侧流程验证，显式加 `--skip-symbol-check`（会打印告警） |

**三个回退层**：① 配置回退（`BuildTargets.asset` 入 git，版本化可回滚）；② 工作区回退（编排脚本白名单还原 + 脏文件门禁，同时扩大 `SettingsSnapshot` 覆盖）；③ 产物回退（按版本归档 + manifest sha256 对账后才允许上传）。

**落地状态**（2026-12-28）：10 条全部有代码防线。
- 提交 `eeb7b4e` 落地第 1、2、4、5 条。
- 本轮（17:10）复核上一轮代码**修掉 5 处缺陷**：`FileSnapshot` 相对路径依赖 CWD 导致快照静默失效；脚本还原按整行比较会误 `git checkout` 掉用户改动；`ApplySettings` 只追加宏、切档位会双平台宏共存；`Enum.TryParse` 接受纯数字 key；`taptap_app.appId` 预填小游戏 AppID。
- 本轮落地第 7（产物版本归档）、8（上传前 sha256/版本对账）、9（切集合失败回滚 + `--all-ready` 读配置）、10（R1 符号体检）条。
- **第三轮（17:22）补第 10 条的上传侧硬门禁**：此前「包不可上传」只靠人记——`taptap_upload.sh` 完全没有符号检查（`grep -c symbol` = 0），`build_platform.sh` 的体检默认只告警，直接 `--yes` 就能把必崩的包传上去。现已在 `taptap_upload.sh` 预检加 `[1c/4] R1 符号门禁`（现场重扫优先 + 报告回退四重校验 + 解析失败不兜底），并把「跳过补源码」的口径落成代码：包仍可出（归档/验证流水线），上传被硬拦。

**回归结果**：编译 `exit=0`、0 error；`taptap_minigame -validateOnly` 通过；`-buildTargetKey 6`（数字）`exit=1` 拒绝；`taptap_app` 被 `ready=false` + appId 守卫双重拦截；上传脚本预检对「错 appId / 错版本 / 篡改 zip / 缺 manifest」四种情况全部 `exit=2`，正常包对账通过；`ready_keys()` 实测读出 `taptap_minigame`；`detect_current_set()` 实测识别 `taptap`。
- **符号门禁回归（17:22）**：真实包（13 缺失）预检 `exit=2` 并列出全部符号；`--skip-symbol-check` 显式绕过 `exit=0` 带告警；错 appId 仍被 manifest 对账拦下（门禁未削弱既有防线）。报告回退路径五种场景全部符合预期：报告含缺失符号→拒、报告干净且较新→过、报告比 manifest 旧→拒、报告指向别的产物目录→拒、无报告→拒；另加「目录有 wasm 但解析失败 + 有干净报告」→拒（不拿旧报告兜底）。
- **归档回归（17:45，首次真实触发）**：造 6 份跨版本历史归档（`0.1.0`/`0.2.0`/`0.10.0`/`0.9.0`/`0.3.0`/`0.11.0`）+ 1 份产物，`--archive-only --keep-archives 3` 实跑 → 归档成功、产物目录重建为空、**保留的正是时间最新的 3 份**（`0.3.0`/`0.11.0`/新归档），修复前的 ordinal 排序会删掉新归档与 `0.11.0`。三个安全守卫全部生效：outputDir 指向工程根 / `Assets` / `Packages` 均被拒绝且目录未被搬走。空产物目录→不归档；`--keep-archives 0`→跳过且产物保留；同秒撞名→加序号后缀。`--archive-only` 副作用已还原（ProjectSettings 干净）；`--validate-only` 不再误跑符号体检。
- **配置源 drift 回归（17:45）**：`--all-ready` 读出 `TapTapMiniGame`；下划线与枚举名两种 key 均解析；未知档位 `exit=1` 并列出配置里现有 7 档；坏 `--config-path` `exit=1`；`taptap_app`（无 `manifest.taptap_app.json`）回退 base 带告警；相对 `--output-dir` 体检命中正确目录、未配置 outputDir 的档位跳过体检。
- **符号门禁回归（17:22）**：真实包（13 缺失）预检 `exit=2` 并列出全部符号；`--skip-symbol-check` 显式绕过 `exit=0` 带告警；错 appId 仍被 manifest 对账拦下（门禁未削弱既有防线）。报告回退路径五种场景全部符合预期：报告含缺失符号→拒、报告干净且较新→过、报告比 manifest 旧→拒、报告指向别的产物目录→拒、无报告→拒；另加「目录有 wasm 但解析失败 + 有干净报告」→拒（不拿旧报告兜底）。

**新增 P0 结论**：符号体检实测扫出 **13 个缺失符号**（含 `pbn_decode`，网络层直接调用），当前 `../TapTapBuild` 的正式包**不可上传、不可上真机**——这是本轮最有价值的发现，把「等真机暴露」变成了「构建后立刻可判定」。**当前口径：先跳过补源码，由上传门禁兜住**（`taptap_upload.sh` 会重扫并拒绝）。

---

## 8. 实现记录（2026-12-28）

| 落点 | 文件 | 说明 |
|---|---|---|
| 单档位数据模型 | `Assets/Editor/PlatformBuild/BuildTargetConfig.cs` | 枚举 + 字段 + `Validate()` + `ToTapTapBuildInfo()` + `Clone()` |
| 单一配置源 | `Assets/Editor/PlatformBuild/BuildTargetCatalog.cs` | 7 档位初始值与 `BuildTargets.asset` 生成/读取 |
| 步骤契约与上下文 | `IBuildStep.cs` / `BuildContext.cs` | `IBuildStep.Execute(config, context)`、`BuildManifest`（`JsonUtility` 序列化，规避 LitJson CS0433） |
| 统一入口 | `PlatformBuildRunner.cs` | 菜单 `Build/Platform/*` + `-buildTargetKey` 批处理；PlayerSettings 快照/还原；manifest + sha256 |
| TapTap 第一档步骤 | `TapTapMiniGameStep.cs` | 复用已验证的 `TapTapMiniGameBuilder.Validate/ApplyBuildInfo/Build` |
| 外部编排 | `Tools/build_platform.sh` | 按档位 `packageSet` 自动切集合（同集合跳过）+ 独立 Unity 进程；`--dry-run` / `--all-ready` / `--validate-only` / `--archive-only` / `--no-rollback` / `--keep-archives` / `--no-symbol-check` / `--strict-symbol-check` |
| 配置源查询 | `Tools/build_targets_query.py` | 从 `BuildTargets.asset` + `BuildTargetConfig.cs` 的 `enum BuildTargetKey` 读 `keys` / `ready-keys` / `sets` / `package-set` / `switch-set` / `output-dir` / `field`；消除脚本侧三处硬编码 drift |
| 上传对账 + 符号门禁 | `Tools/taptap_upload.sh` | 预检阶段强制与 `build-manifest.json` 对账（zip sha256 + 字节数 + `result` + appId/版本）；**新增 `[1c/4] R1 符号门禁`**（现场重扫优先 → 无 wasm 才回退读报告并四重校验 → 解析失败不兜底）；`--manifest` / `--skip-manifest-check` / `--symbol-report` / `--skip-symbol-check` |
| R1 符号体检 | `Tools/wasm_symbol_check.py` | 纯 Python 解析 wasm import 段，识别未静态链接的 `luaopen_*` / `xluaL_*` / `pbn_*`；输出 `symbol-report.json` |

**命令行参数注意**：版本号用 `-buildVersion`，不能用 `-version`（Unity 内置参数会打印版本后直接退出）；`-buildTargetKey` 支持下划线形式（如 `taptap_minigame`），内部规范化后匹配枚举名。

**阶段验证**：编译 `exit=0`、0 error；`-buildTargetKey taptap_minigame -validateOnly` 通过；`-buildTargetKey wechat_minigame -validateOnly` 按预期失败并输出 P0 blockers；`Tools/build_platform.sh taptap_minigame --app-id 1224861 --version 0.1.0` 13m18s 真实出包成功（Errors:0 / Warnings:5，`build-manifest.json` 含 sha256），构建副作用已按 §5 清单还原。

**第二轮（2026-12-28 17:10）**：复核修 5 处缺陷 + 落地 §7 第 7/8/9/10 条，详见 §7 落地状态段。关键发现：符号体检在现有正式包里扫出 13 个缺失符号（含网络层直接调用的 `pbn_decode`），该包不可上传。

**第三轮（2026-12-28 17:22）**：按「先跳过补齐 13 个符号源码」的口径，把「不可上传」从人工约定落成上传侧硬门禁 —— `Tools/taptap_upload.sh` 预检新增 `[1c/4] R1 符号门禁`（详见 §7 第 10 条与 §8）。**分工定型**：构建侧（`build_platform.sh`）默认只告警不阻断（出包本身有价值：归档、验证流水线）；上传侧（`taptap_upload.sh`）硬拦，绕过需显式 `--skip-symbol-check`。

**第四轮（2026-12-28 17:45）**：落地两项。
- **消除配置源 drift**：新增 `Tools/build_targets_query.py`，把 `build_platform.sh` 的三处硬编码（档位→集合 case、枚举序号→档位名字典、符号体检目录写死 `../TapTapBuild`）全部改为从配置资产读；`detect_current_set` 的集合清单也改为读 `Packages/minigame` 下实际存在的 manifest。相对 `outputDir` 统一按进程 CWD 解析，与 Unity 侧 `Path.GetFullPath` 口径一致。
- **归档链路首次真实验证**：新增 `PlatformBuildRunner.ArchiveOnlyFromCommandLine` + 菜单 `Build/Platform/4` + `build_platform.sh --archive-only`（不切集合、不构建），实跑后**发现并修掉 3 处缺陷**：①`PruneArchives` 按目录名 ordinal 排序会删掉较新归档；②`outputDir` 为空时 `GetFullPath("")` 回落工程根会搬走整个工程；③同秒重复归档撞名。同时修掉 `--archive-only` 缺副作用还原、`--validate-only` 误跑符号体检（会覆盖上一版 `symbol-report.json`）两处脚本缺陷。

**第五轮（2026-12-28 21:00）**：按 4399 官方 V2 文档落地第 2 档 `minigame_4399` 的 Step 骨架，并修掉文档核实出的 4 处 SDK 契约缺陷。
- **配置源扩展（消除 4399 双源）**：`BuildTargetConfig` 新增 4399 段 `m4399*` 字段（字段名对齐官方 `dh-mini-sdk-for-4399-2.0.1.d.ts` 的 `Options`：`requests.login/pay/log/errorLog`、`gameAppId`、`appId`、`packageName`、`channel`/`mainChannel`/`secondChannel`、`heartbeatEnable`、SDK 版本与文件），新增 `ToMiniGame4399BuildInfo()` 映射；`MiniGame4399BuildInfo` 降级为参数载体。`Validate()` 新增 4399 必填校验（8 项）+ 两条防错守卫：`m4399GameAppId` 与 `m4399AppId` 同值即拒（分属 4399 侧与 SDK 开放平台侧）、`m4399AppId` 与档位通用 `appId` 同值即拒（4399 与 TapTap 是不同商店实体）。Runner 补 4399 双源守卫，与 TapTap 口径一致。`Tools/build_targets_query.py` 字段白名单同步扩充。
- **新增 `MiniGame4399Step`**（`ResolveStep` 已注册）：只覆盖 WebGL 段（复用 `MiniGame4399Builder.BuildWebGL`），**注入/校验段在返回消息里显式标注为断点**（需外部 4399 转换工具先产出含 `game.js` 的工程）；配置未就绪时返回明确说明而非伪装成功。
- **按官方 d.ts 修 4 处契约缺陷**（此前的实现基于推测，从未对照权威签名）：①`trackEvent` 是**位置参数** `(eventId, eventParams)` 且 2.0.1 已移除 callback，原实现把 `eventName` 塞进单 options 对象 → SDK 会把整个对象当 `eventId`；jslib 与 C# 两侧同步改；②`Pay` 补官方必填字段前置校验（`itemId`/`itemName`/`itemPrice`/`rate`；`itemPrice` 单位为**分**）；③`UploadRoleInfo` 的 `areaName` 由 `"1"` 改为 `"1区"`（官方要求大区名称而非 ID）+ `PAY_SUCCESS` 四字段必填校验；④登录解析改为显式判 `code`（官方 success 回调仍可能带非 0 code）+ 结构不符时拒 `MINIGAME4399_LOGIN_BAD_SHAPE`，不再只信 jslib 的 `ok`。
- **注入模板对齐官方 Unity 适配模式**：补挂 `globalThis.DHMiniSDK`（类）+ `globalThis._dhSdk`（实例别名，官方 AST 静态检测器以此识别 SDK，缺失会降级为「待人工复核」），原 `__DH_SDK__` 保留供 C# jslib 读取；`Validate` 相应新增 `new DHMiniSDK(` / `DHMiniSDK =` / `_dhSdk` 三项校验。
- **jslib 显式拒绝 `createRewardedVideoAd`**：该接口**返回广告实例对象**（非回调式），通用分支会丢弃返回值、语义完全错位；本期不接广告，故回 `unsupported:returns_instance` 防止误用。

**权威来源**（本轮新增，替代此前基于推测的实现）：官方 `dh-sdk-minigame-integrator` Skill 包（`https://docs.open.17m3.com/v2/skills/dh-sdk-minigame-integrator.zip`，v1.6.29）内含 17 平台全版本 `.d.ts` 快照 + 文档快照 + AST 静态检测器；4399 SDK 最新版 **2.0.1（2026-11-25）**，与代码 `ExpectedSdkVersion` 一致且「对外接口及参数契约无变化」；SDK 下载 `https://docs.open.17m3.com/v2/jssdk/4399/dh-mini-sdk-for-4399-2.0.1.zip`；`platform-runtime-map.json` 确认 4399 运行时全局对象为 `gamebox`。

**本轮未能解决的阻塞**：**Unity WebGL → 4399 小游戏的转换工具仍不存在于官方文档**。已核实三条路径均不适用：①V2 文档站无转换工具说明；②`/v2/skills/unity.html` 的 `dh-sdk-unity-integration` Skill 面向 **Android/iOS 原生导出**；③`@4399ywkf/aigame` npm 工具链（v1.1.1）**只交付 Godot 模板**（README 原文"当前只交付 `godot/minimal`，为 Cocos 预留扩展方式"，全文未提及 Unity），其 `publish` 也只服务 Godot H5 包。故 4399 仍是「手动转换 → 注入 → 校验」半自动，`MiniGame4399Step` 只能覆盖 WebGL 段。

**回归**：Unity 批处理编译 `Exiting batchmode successfully`、0 error CS（新文件 `MiniGame4399Step.cs` 已被识别并生成 `.meta`）；`node --check` jslib 通过；模板渲染后按 ESM 校验通过；`minigame_4399 -validateOnly` 实跑输出 8 项必填 + ready + 集合不匹配，且**不再出现「尚无 IBuildStep 实现」**（Step 已注册）；临时填充假配置验证守卫收敛到 2 项、`gameAppId`/`appId` 同值守卫命中。测试后配置资产已还原（`git diff` 仅 182 行纯新增的 4399 字段段）。

---

## 9. Windows 平台接入（2026-12-29）

### 9.1 产品边界：三种「Windows」不能混用

| 目标 | 产物 | Unity 目标 | Package 集合 | 渠道 | 本期 |
|---|---|---|---|---|---|
| ① Windows 原生独立客户端 | `.exe` + `*_Data` | `StandaloneWindows64` | `base` | `Official` | ✅ 本档位 `windows_official` |
| ② TapTap PC / Steam 等渠道版 | 渠道 SDK 下的桌面包 | Standalone（可能带渠道后处理） | 需独立集合 | 对应渠道 | ❌ 另建档位，不复用 `base`、不伪装成 `Official` |
| ③ TapTap 小游戏跑在 PC 浏览器/客户端 | 仍是 WebGL 小游戏包 | `WebGL` | `taptap` | `TapTap` | 沿用 `taptap_minigame`，与本档位无关 |

`BuildTargetConfig.Validate()` 对 `windows_official` 强制：`buildTargetName ∈ {StandaloneWindows64, StandaloneWindows}`、`runtimeKind = StandaloneWindows`、`clientForm = Executable`、`distributionChannel = Official`、`packageSet = base`、`outputDir` 非空——防止有人把渠道版塞进官方档位。

### 9.2 已落地（代码）

| 层 | 落点 | 说明 |
|---|---|---|
| 配置模型 | `BuildTargetConfig.cs` | 枚举追加 `BuildTargetKey.WindowsOfficial = 8` / `RuntimeKind.StandaloneWindows = 20` / `ClientForm.Executable = 3`（**只追加不改值**，资产按数值序列化）；`Validate()` 新增 Windows 段校验 |
| 配置资产 | `BuildTargetCatalog.cs` / `BuildTargets.asset` | 新增第 8 档：`StandaloneWindows64` / `base` / 无专属宏 / `outputDir=../WindowsBuild` / `ready=true` |
| Runner | `PlatformBuildRunner.cs` | ①`GetBuildTargetGroup` 改为 `TryGetBuildTargetGroup`：`StandaloneWindows64 / StandaloneWindows / StandaloneWindows32 → Standalone`，**未知目标直接报错，不再静默回落 WebGL**（旧实现会让新目标走错分支打出错误平台的包）；②`SettingsSnapshot` 增备 Standalone 宏与 identifier 并在 `finally` 还原；③`ResolveStep` 注册 `WindowsBuildStep`；④manifest 按 `clientForm` 扫描产物（Executable：主 `.exe` + `UnityPlayer.dll` + `*_Data` 目录聚合字节数 + 目录内 zip；其余保持 `game.zip` / `game_wasm_split.zip` 既有口径），并新增 `buildTargetName` / `clientForm` 字段；⑤菜单与错误文案改为动态档位数，新增菜单 `Build/Platform/5. 构建 Windows 官方独立客户端`；⑥`ParseKey` 增 `windows / win / win64 / pc` 简写 |
| 构建步骤 | `WindowsBuildStep.cs`（新增） | 前置校验（目标可识别、Unity 已装 Windows Build Support、对应架构的 `Assets/Plugins/x86_64|x86/xlua.dll` 存在、有启用场景）→ 切活动构建目标 → `BuildPipeline.BuildPlayer` → 报告非 `Succeeded` 即报错并附 error/exception 摘要 → 产物校验（主 `.exe` 存在且非 0 字节、`UnityPlayer.dll`、`*_Data` 目录存在且非空）。**任何一步失败都返回错误列表，不会生成空目录后继续归档/写 manifest** |
| 外部编排 | `Tools/build_targets_query.py` / `Tools/build_platform.sh` | 查询器新增 `build-target <key>`；`build_platform.sh` 的 R1 wasm 符号体检**只在 `buildTargetName == WebGL` 时执行**（Windows 产物无 wasm，误扫只会噪声）；`find_unity` 增 Windows Hub 路径（`/c/Program Files/Unity/Hub/Editor/<ver>/Editor/Unity.exe`） |
| 运行时 | `PlatformStandalone.cs` / `SDKManager.cs` | `PlatformStandalone` 由占位实现改为**受控降级**：`Pay` / `SignOut` 不再抛 `NotImplementedException`（原实现会让 Windows 包一点就崩），改为回失败回调（`onPurchaseCallback{code:-1}` / `onSignOutCallback{code:-2}`）与 `onSignInCallback{errorNo}`；`SendDataToNative` 按命令名只告警一次；`GetDataFromNative` 提供 `PAY_CheckPayEnv=0`、`PM_getVersionCode=Application.version`、`STANDALONE_CAPS` 能力矩阵；`SDKManager` 补 `UNITY_STANDALONE` 非 Editor 分支的 `VersionCode`（原缺该分支会留 null）。广告仍由 `MiniGameServices` 统一回 `UNSUPPORTED`（非 WebGL 不装配适配器），不假装具备广告能力 |

### 9.3 未验证与待办

- **未在 Windows 构建机实跑**（本轮未运行 Unity 批处理，编译与出包均待验证）：`-buildTargetKey WindowsOfficial -validateOnly` 应通过；真实出包后核对 `../WindowsBuild/<productName>.exe` + `*_Data` + `build-manifest.json`（含 exe/UnityPlayer.dll 的 sha256 与 `*_Data` 聚合字节数）。
- **XLuaGen 目标一致**：`Assets/Main/Scripts/XLuaGen/` 被 `.gitignore` 忽略；换机或切目标后需按 Standalone 目标重生成（`CSObjectWrapEditor.Generator.GenAll`），否则可能出现与 WebGL 同类的 CS1061。
- **桌面 PlayerSettings 已纳入配置（§13.2）**：分辨率 / 全屏模式 / 窗口 / 后台运行 / 图标现在由档位字段 `standalone*` 控制，开关 `standaloneApplyPlayerSettings` 关闭时完全不动工程现状；开启时切换（持久）与构建（临时 + 快照还原）都会覆盖，`SettingsSnapshot` 与切换基线已同步扩展。
- **渠道版（②）未建档**：接入 Steam / TapTap PC 时应新增独立 `targetKey` + 独立 Package 集合 + 桌面平台适配器，并在 `PlatformStandalone` 之外新增实现，不要在本档位里补能力。
- **运行时能力仍是「不支持」**：登录/支付/账号/原生数据通道在 Windows 官方客户端上全部显式失败；若业务依赖平台登录，需先接渠道 SDK 或改走自有账号体系。

### 9.4 命令

```bash
# 预检（不构建）
./Tools/build_platform.sh WindowsOfficial --validate-only

# 干跑（打印切集合与 Unity 命令）
./Tools/build_platform.sh WindowsOfficial --dry-run

# 真实出包（切到 base 集合 + 独立 Unity 进程；产物在 ../WindowsBuild）
./Tools/build_platform.sh WindowsOfficial --version 0.1.0
```

编辑器内等价入口：动态菜单 `Build/Platform/构建/8. Windows 官方独立客户端`（原硬编码的 `Build/Platform/5` 已在 §13.1 删除）。

### 9.5 Package 集合 × 活动构建目标必须配对（2026-12-29 补）

**现象**：装 `com.taptap.minigame` 时把编辑器活动目标切到 Windows/Standalone，编辑器立刻报

```text
Library\PackageCache\com.taptap.minigame@8edb2ec9aa\Runtime\Scripts\TapTouchInputOverride.cs(83,9):
error CS0103: The name 'Tap' does not exist in the current context
```

**根因**：包内两个文件的守卫不一致——

| 文件 | 守卫 | 编辑器 + 非 WebGL 目标 |
|---|---|---|
| `TapTouchInputOverride.cs` | `#if (UNITY_WEBGL \|\| WEIXINMINIGAME \|\| UNITY_EDITOR) && !TAP_DEBUG_ENABLE` | **编译**（`UNITY_EDITOR` 恒成立） |
| `Tap.cs`（唯一定义 `Tap`） | `#if (UNITY_WEBGL \|\| UNITY_MINIGAME \|\| WEIXINMINIGAME) && !(UNITY_EDITOR && TAP_DEBUG_ENABLE)` | **被剔除** |

包在 `Library/PackageCache` 下不可改（重解析即还原），所以只能让**集合与活动目标成对**：

| Package 集合 | 允许的活动构建目标 |
|---|---|
| `taptap` / `wechat`（含平台 SDK） | 只能 WebGL |
| `base` | 任意（Windows 用它） |

**已落地**

| 落点 | 说明 |
|---|---|
| `Tools/switch_platform.sh`（新增） | 一键配对切换：读配置 → 校验 Unity 已关闭（Windows 用 `tasklist` 查 `Unity.exe`）→ 调 `switch_package_set.sh` 切集合 → 用 `-buildTarget <WebGL\|Win64>` 打开 Unity（`--open`）；`--dry-run` 只打印 |
| `Packages/minigame/switch_package_set.sh` | Unity 进程检测补 Windows 分支（原 `pgrep` 在 Git Bash 下看不到 `Unity.exe`，会漏检） |
| `PlatformBuildRunner.ValidateTargetForCurrentSet()` | 集合 ↔ 目标配对校验；菜单 `Build/Platform/6. 切换活动构建目标 → WebGL`、`7. → Windows（需 base 集合）` 先校验再切；批处理入口 `SwitchActiveTargetFromCommandLine`（`-buildTargetName`）。**已在 §13 删除**：菜单 6/7 只切活动目标、不应用该档位宏 / bundleId / 配置，正是「切完不等于变成该平台」的旧缺口本身；配对校验由 `PlatformSwitcher.SwitchTo` 与 `WindowsBuildStep` 各自承担 |
| `WindowsBuildStep` | ① 前置守卫：当前集合为 `taptap/wechat/mixed` 时直接报错并给出切换命令；② 构建结束（无论成败）把活动构建目标**复位**为构建前的目标，避免外部脚本回滚集合后编辑器停在 Standalone |

**注意**：不要用 Unity Hub 直接打开工程——Hub 不带 `-buildTarget`，工程会停在上一次的目标上，切了集合就可能编译失败；用 `Tools/switch_platform.sh <key> --open`。

> §9.5 的「集合 ↔ 目标必须配对」是**过渡措施**。根治方案见 §10：平台包按宏隔离之后，这条配对限制自动消失，
> `switch_platform.sh` / `build_platform.sh` 会自动跳过切集合。

## 10. 平台包按宏隔离（方案 A，2026-12-29）

### 10.1 目标

让 `com.taptap.minigame` 这类**平台专属包**只在「编辑该平台 / 打包该平台」时生效，其它时候既不编译也不被引用；
并且这套机制对微信 / 抖音 / 4399 等后续平台包**可复用**，不需要为每个平台各写一套守卫。

### 10.2 机制

| 手段 | 作用 |
|---|---|
| **embedded 落地** `Packages/<upmName>` | `Library/PackageCache` 下的包是不可变副本，改了会在重解析时被还原，约束不会生效。Unity 官方口径：`Packages/` 下同名 embedded 包**优先于** manifest 里列出的同名依赖，无需从 manifest 删依赖 |
| **asmdef `defineConstraints`** | Unity 只在**全部**约束满足时编译/引用该程序集；符号取自**当前活动平台**的 Scripting Define Symbols。符号不满足 ⇒ 整包不编译也不被引用 |
| **`PluginImporter.DefineConstraints`** | 托管 dll 同理；原生插件不支持该特性（只能靠平台限定兜底） |
| **符号按目标组隔离** | Scripting Define Symbols 是 per-`BuildTargetGroup` 的。`TAPTAP_MINIGAME` 只写进 WebGL 组，Standalone/Android/iOS 组没有该符号 |

于是编辑器停在任意活动构建目标都不会再报 `CS0103: The name 'Tap' does not exist in the current context`。

### 10.3 三个组件

| 文件 | 职责 |
|---|---|
| `Assets/Editor/PlatformBuild/PlatformPackages.json`（新增） | **注册表 = 唯一事实源**：`key / upmName / source / version / symbol / buildTargetName / packageSets / embeddedPath / notes`。新增平台包只加一条，不改代码 |
| `Assets/Editor/PlatformBuild/PlatformPackageIsolation.cs`（新增） | `Apply(key)` 给包内所有 asmdef（JSON 文本补丁，幂等，已有约束时追加）与托管 dll（`PluginImporter.DefineConstraints` + `SaveAndReimport`）写符号；`Verify(key)` 校验完整性 + **符号未泄漏到其它目标组**；`VerifyForPackageSet(set)` 供构建前门禁；菜单 `Build/Platform Package/*` 与批处理入口 `ApplyFromCommandLine` / `VerifyFromCommandLine` |
| `Tools/vendor_platform_package.sh`（新增） | 落地 + 打补丁一条龙：校验 Unity 已关闭 → `git clone`（或 `--from-cache` 从 `Library/PackageCache` 拷贝）→ 恢复 `Editor/.Babel/node_modules` → 调 Unity 批处理跑 `Apply` + `Verify`（补丁实现只有 C# 一份，脚本不重复写） |
| `Tools/platform_packages_query.py`（新增） | 注册表的 shell 侧查询器：`keys` / `field` / `key-for-set` / `light-check` / `manifest-unisolated`；三个编排脚本共用，避免各写一份内联解析而漂移 |

`light-check` 只查「不启 Unity 也能查」的部分（落地目录 + asmdef 文本）；托管 dll 的 `DefineConstraints` 只有 `PluginImporter` 读得到，**权威校验在 `PlatformPackageIsolation.Verify`**。

### 10.4 接进现有链路

| 落点 | 改动 |
|---|---|
| `PlatformBuildRunner.ValidateConfig` | 新增**硬门禁**：`PlatformPackageIsolation.VerifyForPackageSet(config.packageSet)` 有问题直接报错（SDK 升级后新增的 asmdef/dll 漏了约束，在这里暴露而不是等到编译失败） |
| `PlatformBuildRunner.ApplySettings` | 按注册表给本档位的目标组**补写**隔离符号（否则包虽已落地但整包不编译，构建找不到 SDK）；符号被配到错误目标组时报错；互斥宏集合 = 硬编码清单 ∪ 注册表全部符号 |
| `PlatformBuildRunner` TapTap 类型检查 | 只有 `TAPTAP_MINIGAME` **已定义**却找不到 `TapTapMiniGame.TapTapUtil` 才报错；符号未定义时「找不到类型」是隔离生效的预期行为，只打 Warning |
| `PackageSetValidator` | 新增 `IsIsolated(pkg)` / `HasUnisolatedPlatformSdk()`；已隔离的包**不参与集合互斥判定**（否则「常驻」会被误判成冲突），但**算作「目标需要该包」已满足**（否则切到 base 集合后反而报缺包） |
| `PlatformBuildRunner.ValidateTargetForCurrentSet` / `WindowsBuildStep` | 配对守卫从「集合是 taptap/wechat 就禁止非 WebGL」改为「**只有未隔离的平台 SDK 才禁止**」（`ValidateTargetForCurrentSet` 已在 §13 随菜单 6/7 一并删除，守卫现由 `PlatformSwitcher.SwitchTo` + `WindowsBuildStep` 承担） |
| `Tools/build_platform.sh` | **每次都按档位 packageSet 切 Package 集合**（与菜单 / `switch_platform.sh` 同口径）：`--skip-switch` 才跳过（仅当工程已停在该集合）。旧 `--force-switch` 已废弃，保留为兼容别名 |
| `Tools/switch_platform.sh` | **默认切 Package 集合，与菜单完全同口径**（§14.4）：按 `packageSet` 切到 `manifest.<set>.json`；`--skip-set` 才保留当前 manifest（旧 `--switch-set` / `--force-switch` 为兼容别名）。配对硬拦截在切集合前生效 |

### 10.5 状态与后续

- **包尚未落地**：`Packages/com.taptap.minigame` 还不存在（Unity 正在运行，不能改 `Packages/`）。
  关闭 Unity 后执行 `bash Tools/vendor_platform_package.sh taptap` 完成落地 + 打补丁 + 校验。
  在此之前，`light-check` / `Verify` 会如实报「未以 embedded 形式落地」，编排脚本自动走老的切集合路径——**不会出现「以为隔离了其实没隔离」的静默错误**。
- **未在 Unity 中编译验证**：本轮未运行 Unity（工程规则：未经授权不跑 Unity/导出/测试）。C# 侧改动只做了括号配平与跨文件引用核对。
- **原生插件**：`Editor/Brotli/*.dll`（7 个）不支持 `defineConstraints`，靠已有的 Editor 平台限定兜底，不进玩家包。
- **顺带修掉的隐患**：`minihost-plugin.taptap.runtime.dll.meta` 的 `Standalone: Win/Win64/OSXUniversal/Linux64` 原本是 `enabled: 1`，TapTap 的托管 dll 会被打进 Windows 包；隔离后符号不满足即不引用。
- **复用方式**：接新平台包时，在 `PlatformPackages.json` 加一条（`symbol` / `buildTargetName` / `packageSets` / `embeddedPath`），跑 `vendor_platform_package.sh <key>` 即可，代码侧无需新增守卫。**微信已按此接入（§13.3）**；抖音是 `.unitypackage` 不是 UPM 包，方案 A 不适用（§13.4）。

## 11. 统一「切平台」与动态菜单（2026-12-29）

### 11.1 之前的问题

「切平台」被拆成两件互不相干的事，且都不完整：

| 入口 | 实际做了什么 |
|---|---|
| `Build/Platform/6、7` | 只调 `EditorUserBuildSettings.SwitchActiveBuildTarget`；宏 / bundleId / productName / 平台插件配置一律不动 |
| `Build/Package Set/Switch To/*` | 只换 `Packages/manifest.json` + 删 lock，需重启 Unity |

而「变成对应平台」只发生在构建那几分钟：`Build()` 里 `ApplySettings` 写完宏后，`finally { snapshot.Restore(); }` 全部还原。
所以**「切完后工程停在该平台」这个语义此前不存在**；构建菜单也只有 2 个硬编码档位（`DefaultKey=TapTapMiniGame`、`WindowsOfficial`）。

### 11.2 现在的模型

| 语义 | 实现 | 是否持久 |
|---|---|---|
| **切换**（`PlatformSwitcher.SwitchTo`） | 切活动构建目标 → 应用该档位宏 / bundleId / productName → 落地平台专属配置资产 → 记录当前档位 | **持久**，切完工程就停在该平台 |
| **构建**（`PlatformBuildRunner.Build`） | 快照 → `ApplySettings` → 出包 → `finally` 还原 | 临时，不污染工程 |

两条路径**共用同一份 `PlatformBuildRunner.ApplySettings`**（由 private 改 internal），避免「切换后的状态」与「构建时的状态」漂移。

`SwitchTo(key)` 流程：

1. 读 `BuildTargets.asset` 找档位；`buildTargetName` 必须可识别（不静默回落 WebGL）
2. `config.Validate()` 与 `ready` **只警告不阻断**——切换是「切过去看平台」，不该被就绪状态挡住
3. Package 集合：已按宏隔离 → 免切；未隔离且不匹配 → **报错并要求关 Unity 走脚本**（运行中改 manifest 会被 Package Manager 写回）
4. 平台包隔离完整性：不阻断，只警告（未隔离时靠切集合工作）
5. 首次切换前记录基线 → `Library/PlatformSwitch/baseline.json`
6. `SwitchActiveBuildTarget` → `ApplySettings`（持久）→ 平台专属资产（TapTap 写 `MiniGameConfig.asset`）
7. 写 `Library/PlatformSwitch/current.json`（面板与脚本都读它）

**重启策略是结果而不是开关**：平台包已隔离 → 全程不重启；未隔离 → 明确告知需要走 `Tools/switch_platform.sh`（关 Unity + 切集合）。

### 11.3 动态菜单与面板

| 落点 | 说明 |
|---|---|
| `Build/Platform/切换到/<n>. <displayName>`、`Build/Platform/构建/<n>. <displayName>` | `[InitializeOnLoadMethod]` 里先挂 `AssemblyReloadEvents.beforeAssemblyReload`，再用 `EditorApplication.delayCall` 延后一帧按 `BuildTargets.asset` 反射调 `UnityEditor.Menu.AddMenuItem` 动态注册（等原生菜单填充完成，避免被覆盖）；档位增删改**不需要改代码**。`构建` 项的 validate 函数按 `ready` 置灰 |
| `Build/Platform/8. 平台档位面板…` | `PlatformSwitchWindow`：动态菜单的**降级出口**（`Menu.AddMenuItem` 是 internal API，签名随版本可能变，反射失败只打一条 Warning）+ 增强视图（就绪状态 / blockers / 当前档位 / 隔离状态 / 还原基线） |
| `Build/Platform/9. 还原 ProjectSettings 基线` | 切回第一次切换前的宏 / bundleId / productName / 平台插件配置；用完即删基线，避免「还原后又被旧基线覆盖」。活动构建目标不还原（与宏是两件事） |
| `Tools/switch_platform.sh` | 新增批处理步骤：`-executeMethod PlatformSwitcher.SwitchFromCommandLine -buildTargetKey <key>`，**与菜单/面板走同一个 `SwitchTo`**，脚本切换与菜单切换效果一致 |

### 11.4 状态文件（`Library/`，不入库）

| 文件 | 用途 |
|---|---|
| `baseline.json` | 第一次切换前的 ProjectSettings 关键字段 + `MiniGameConfig.asset` 全文 |
| `current.json` | 当前档位（面板顶栏显示；脚本可读） |
| `menus.txt` | 当前域已注册的菜单路径；域卸载前 `beforeAssemblyReload` 会自行 `RemoveMenuItem` 并写空。只有异常退出没走到钩子时才可能残留旧路径，由下一个域启动时补删一次 |

### 11.5 未验证与待办

- **未在 Unity 中编译验证**（工程规则：未经授权不跑 Unity）。C# 改动只做了括号配平与跨文件引用核对；动态菜单的反射注册**尤其需要实跑确认**——若 `Menu.AddMenuItem` 签名与预期不符，会降级为面板并在 Console 打一条 Warning，功能不受影响。
- **持久写 ProjectSettings 会产生脏文件**：切换后 `ProjectSettings/ProjectSettings.asset` 会变（宏 / bundleId / productName）。提交前请用菜单 9 还原基线，或确认该档位就是要入库的状态。
- **桌面 PlayerSettings 已纳入配置**（§13.2）：切换会按档位覆盖分辨率 / 全屏 / 窗口 / 后台运行 / 图标，并写进切换基线，可用菜单 9 还原。
- **4399 档位没有平台专属配置资产**（DHMiniSDK 是 JS 注入），切换时该项只打印提示。

## 12. 平台包本地 vendor + 切换钩子 + 跨平台（2026-12-29）

### 12.1 平台包不入库：每人本地跑一次，CI 加一步

方案 A 要求平台包以 embedded 形式常驻 `Packages/<upmName>`（补丁必须跟着包走），但包体量大
（taptap 39MB + `Editor/.Babel/node_modules` 25MB）且含第三方二进制，入库会污染仓库历史。

| 落点 | 做法 |
|---|---|
| `.gitignore` | 忽略整个 `/Packages/com.taptap.minigame/`（不再只忽略 node_modules） |
| `Packages/packages-lock.json` | **保持 git 源**，不提交 embedded 记录 —— 否则别人检出后 lock 指向不存在的目录 |
| 本地 | `bash Tools/vendor_platform_package.sh <key>`（或 `bash Tools/ci_bootstrap.sh` 一次落地全部） |
| CI | 检出代码后、Unity 出包前加一步 `bash Tools/ci_bootstrap.sh`；CI 首次没有 `Library/PackageCache`，会自动走 `git clone --depth 1 --branch <ref>` |

`Tools/ci_bootstrap.sh` 是幂等的：已落地且 `light-check` 通过的包直接跳过，不重复跑 Unity 批处理（CI 缓存命中时很快）。
`--check-only` 只校验不落地，可当 CI 门禁（未就绪 exit 1）。

**包未落地时的行为**（不会静默出错）：`light-check` / `Verify` 如实报「未落地」，`ci_bootstrap.sh --check-only` 直接失败；
`build_platform.sh` / `switch_platform.sh` / 菜单仍按档位 `packageSet` 切集合，但含未隔离平台 SDK 的集合只能配 WebGL 活动目标，
否则在切集合**之前**就拒绝并给出 `Tools/vendor_platform_package.sh <key>` 命令。

### 12.2 菜单切换后自动执行平台脚本

| 落点 | 说明 |
|---|---|
| `PlatformHookRunner.cs` | 钩子的唯一实现。约定 `Tools/platform_hooks/<TargetKey>.py`，也可用档位配置 `postSwitchScript` 覆盖（相对工程根）。扩展名优先级 `.py` > `.sh` > `.ps1` > `.bat/.cmd` |
| 挂载点 | `PlatformSwitcher.SwitchTo` 第 8 步 —— **菜单、面板、`Tools/switch_platform.sh` 走的是同一个 `SwitchTo`**，所以脚本切换与菜单切换的钩子行为完全一致 |
| 语义边界 | 钩子只做该平台特有的收尾，不改活动构建目标与宏（那些由 `SwitchTo` 负责） |
| 失败处理 | 钩子非零退出 / 超时（120s）/ 找不到解释器都**只进 warnings 不回滚** —— 切换已完成，回滚反而留下半切换状态 |

上下文通过环境变量传给钩子（不解析命令行参数）：
`PLATFORM_HOOK_KEY` / `PLATFORM_HOOK_BUILD_TARGET` / `PLATFORM_HOOK_PACKAGE_SET` /
`PLATFORM_HOOK_PROJECT_ROOT` / `PLATFORM_HOOK_OUTPUT_DIR` / `PLATFORM_HOOK_APP_ID` / `PLATFORM_HOOK_UNITY_BATCH`。

已提供示例：`Tools/platform_hooks/WindowsOfficial.py` —— 复核活动目标是 Standalone 系列、
Standalone 组宏里没有小游戏符号泄漏（否则 Windows 包会连带编译平台 SDK）、打印产物目录。
`Tools/platform_hooks/AndroidOfficial.py`（2026-12-30 随 Android 官包接入新增）同口径：复核 Android 组无小游戏宏泄漏、
Android `applicationIdentifier` 非空且非 `com.DefaultCompany.*`、`androidUseCustomKeystore`、签名密码环境变量与运行时风险，
只告警返回 0（详见 §16）。

### 12.3 默认档位改为 Windows

`BuildTargetCatalog.DefaultKey` 从 `TapTapMiniGame` 改为 `WindowsOfficial`：工程默认停在无第三方平台 SDK 的
Windows 原生包，小游戏 / 移动端档位都要显式切换。

- 菜单 3 / 4（构建 / 归档 Default 档位）随之走 Windows；新增菜单 `Build/Platform/0. 切回默认档位（Windows）`
- `Tools/switch_platform.sh` 不传 targetKey 时切默认档位；档位名由查询器新命令 `default-key` 从
  `BuildTargetCatalog.cs` 读，**脚本侧不硬编码档位名**（避免与 C# 漂移）

### 12.4 脚本跨平台

| 落点 | 说明 |
|---|---|
| `Tools/_common.sh`（新） | 三个编排脚本共用的公共库：`host_os` / `resolve_python` + `run_python` / `strip_cr` / `unity_running` / `find_unity [tag]` / `unity_cli_target`。宿主差异只在这一处实现 |
| Python 解释器 | 依次试 `python3` → `python` → `py -3`，并**验版本**（Windows 的 `python` 可能是 Microsoft Store 占位程序）；`PYTHON_BIN` 可显式覆盖（CI 常见） |
| Unity 定位 | `UNITY_EDITOR_PATH` 优先；否则 Windows / macOS / Linux 三套 Hub 路径 |
| CRLF 根治 | 两个查询器在顶部 `sys.stdout.reconfigure(newline="\n")`，shell 侧不再需要 `strip_cr` 管道 —— 管道会吞掉退出码，而 `light-check` / `key-for-set` 的语义全靠退出码 |
| `unity_cli_target` | 未知目标返回 1（原 build_platform 版本返回 0），调用点已显式 `|| true` 容错 |
| `vendor_platform_package.sh` | `git clone` 拆出 URL 片段当 `--branch`（原来 `#2.0.22` 不会被 git 识别），落地后删掉 `.git` |

### 12.5 未验证

- **未在 Unity 中编译**（工程规则：未经授权不跑 Unity）。C# 改动只做了括号配平、跨文件符号引用核对、
  未使用参数清理；`ProcessStartInfo.StandardOutputEncoding` 已确认存在于 Unity 2022.3 自带的 Mono 4.5 profile。
- `PlatformHookRunner` 依赖 `System.Diagnostics.Process`：编辑器主线程同步执行钩子，120s 超时是硬上限，
  长任务应改成异步或放到构建流水线里。
- 钩子只覆盖「切换」路径，**构建路径不跑钩子**（构建有自己的 `IBuildStep`）。

## 13. 补齐差距：清理误导入口 / 桌面 PlayerSettings 配置化 / 微信平台包入注册表（2026-12-29）

背景：§11/§12 落地后复盘，列出 5 项差距，其中「统一 SwitchPlatform」「ApplySettings 两种语义」「菜单按配置源动态生成」
三项已做，剩下两项（桌面 PlayerSettings、平台包全覆盖）加上若干残留入口，本节一次性补齐。

### 13.1 删除误导性硬编码入口

| 删除项 | 原因 |
|---|---|
| `Build/Platform/5. 构建 Windows 官方独立客户端` | 与动态菜单「构建/8. Windows 官方独立客户端」完全重复 |
| `Build/Platform/6. 切换活动构建目标 → WebGL`、`7. → Windows` | 只调 `SwitchActiveBuildTarget`，**不应用该档位的宏 / bundleId / productName / 平台专属配置**——正是「切完不等于变成该平台」这个旧缺口本身，留在菜单上会让人以为切过平台了 |
| `PlatformBuildRunner.ValidateTargetForCurrentSet()` / `MenuSwitchTarget()` / `SwitchActiveTargetFromCommandLine()` | 随菜单 6/7 一起失去调用方（`Tools/switch_platform.sh` 早已改用 `PlatformSwitcher.SwitchFromCommandLine`）；配对守卫现由 `PlatformSwitcher.SwitchTo`（集合校验）与 `WindowsBuildStep`（未隔离 SDK 拦截）各自承担 |
| `Build/Platform Package/2. 给平台包打隔离补丁（taptap）` | 硬编码 `Apply("taptap")`；改为 `2. 给全部平台包打隔离补丁（按注册表）`，遍历注册表逐个 Apply |

保留的硬编码菜单只有与档位无关的：`1 校验全部档位配置`、`2 生成/刷新 BuildTargets.asset`、`3 按配置构建 Default 档位`、
`4 仅归档上一版产物`、`0 切回默认档位`、`8 平台档位面板`、`9 还原 ProjectSettings 基线`。

### 13.2 桌面 PlayerSettings 纳入档位配置

| 落点 | 说明 |
|---|---|
| `BuildTargetConfig` 新增桌面段 | `standaloneApplyPlayerSettings`（总开关，默认 false = 完全不动工程现状）、`standaloneScreenWidth/Height`（`<= 0` = 不改）、`standaloneFullScreenMode`、`standaloneResizableWindow`、`standaloneRunInBackground`、`standaloneAllowFullscreenSwitch`、`standaloneIcons`（`Texture2D[]`，空 = 不改图标） |
| `Validate()` | 开关打开时：目标必须是 Standalone（否则报错，避免静默忽略）、分辨率不能为负、图标数组不能有空引用 |
| `PlatformBuildRunner.ApplyStandalonePlayerSettings` | 只在 `group == Standalone && standaloneApplyPlayerSettings` 时写 `PlayerSettings`；逐项「值不同才写」，避免无谓脏化资产 |
| 构建路径 | `SettingsSnapshot.Capture(config)` 改为按档位决定是否快照桌面字段（不覆盖就不快照、还原时也就不碰）；`StandalonePlayerSettings` 负责 capture / restore（含图标，`SetIcons/GetIcons(NamedBuildTarget.Standalone, IconKind.Application)`） |
| 切换路径 | `PlatformSwitcher.Baseline` 增加桌面字段与 `standaloneCaptured` 哨兵（旧 baseline.json 没有这些字段，JsonUtility 会给 0/false，不判哨兵会把分辨率写成 0）；图标按**资产路径**存进 json，还原时 `AssetDatabase.LoadAssetAtPath`；基线图标是 Unity 默认图标（无资产路径）而当前已被档位图标覆盖时**如实报错**，不假装还原成功 |
| `Clone()` | 补齐桌面字段，并补上此前漏拷的 `postSwitchScript`（命令行覆盖走 Clone，漏字段会让脚本切换与菜单切换的钩子口径漂移） |
| `BuildTargets.asset` / `BuildTargetCatalog` | Windows 档位开启开关，取值与工程现状一致（1920x1080 / FullScreenWindow / 不可缩放 / 不后台运行 / 允许切全屏 / 图标留空）→ **纳入管理但不改变现有出包行为** |

### 13.3 微信平台包纳入注册表

| 落点 | 说明 |
|---|---|
| `PlatformPackages.json` | 新增 `wechat`：`com.qq.weixin.minigame` / 符号 `WECHAT_MINIGAME` / `WebGL` / `packageSets=[wechat]` / `embeddedPath=Packages/com.qq.weixin.minigame` |
| 版本锁定 | 上游只有一个语义不明的 `TuanJie` tag、没有版本 tag，因此 `source` 用 **40 位 commit SHA**（`ed4076052089270ddd4524086fd727e933d8ff53`）锁版本 |
| `vendor_platform_package.sh` | 新增 SHA 支持：`--branch` 不认 SHA，改为浅克隆默认分支 → `git fetch --depth 1 origin <sha>` → `checkout --detach FETCH_HEAD`；服务端不允许按 SHA fetch 时退回完整克隆后 checkout，并打印最终 commit |
| `.gitignore` | 忽略 `/Packages/com.qq.weixin.minigame/`（约 250MB） |
| 实跑结果 | `bash Tools/vendor_platform_package.sh wechat` exit=0：离线预补丁改写 **2 个 asmdef + 33 个托管 dll、跳过 10 个原生 dll**；Unity 批处理 Apply + Verify 通过，日志 `Verify wechat 通过：asmdef 2 / 托管 dll 33，符号 WECHAT_MINIGAME 仅在 WebGL`；两次批处理日志 `error CS` 均为 **0**（同时证明 §13.1/§13.2 的 C# 改动可编译） |
| `ci_bootstrap.sh --check-only` | 现在覆盖 `taptap wechat` 两个包，实跑 exit=0 |

隔离生效后，`PackageSetValidator.IsIsolated(com.qq.weixin.minigame)` 为真：微信包**常驻工程但只在 WebGL 组含 `WECHAT_MINIGAME` 时编译**，
切到微信档位不再需要切 Package 集合、不需要重启；`WxEditor.asmdef` 引用 `Unity.InstantGame.Editor`（本工程未装 `com.unity.instantgame`）
也因为整包不编译而不会报缺引用。

### 13.4 抖音：方案 A 不适用，单独立项

抖音档位的 SDK 是 **`.unitypackage`**（TTSDK / BGDT，装进 `Assets/`），不是 UPM 包：
既没有 `Packages/<upmName>` 可落地，也就没有 `embedded + defineConstraints` 的前提。要纳入隔离需要另一套机制
（例如装到 `Assets/Plugins/DouyinSDK/` 后给其 asmdef 加 `defineConstraints`，或用 `AssetDatabase` 移入移出），
不能混进方案 A。本轮**不改代码**，仅记录结论；抖音档位仍 `ready=0`（blockers：TTSDK 未安装 + WebGL 基线链接失败）。

### 13.5 仍未做 / 未验证

- **微信档位仍 `ready=0`**：blockers 是「WebGL 基线缺自定义 XLua C 扩展源码；`WeChatMiniGameBuilder` 需改走官方转换工具」——
  隔离做完也还出不了包（隔离解决的是「编辑器停在别的目标会编译失败」，不是「能出微信包」）。
- **未在编辑器里实跑「切换 / 构建」**：本轮只跑了 vendor（Apply/Verify）与静态校验；
  桌面 PlayerSettings 的写入与基线还原、动态菜单在删掉 5/6/7 后的实际项数，都还需要开一次编辑器确认。
- **切换会持久写 `ProjectSettings.asset`**（含新增的桌面字段），提交前用菜单 9 还原基线。
- `Packages/packages-lock.json` 会因 embedded 包被 Unity 改写（taptap / wechat 都变成 `source: embedded`），**不要提交**：
  别人检出后 lock 会指向不存在的目录。本轮已 `git checkout` 还原。


## 14. 补齐剩余缺口：未落地配置项 / 平台专属资产 / 构建宏门禁 / 脚本与菜单对齐（2026-12-29）

背景：§13 之后复盘，列出 5 项缺口，本节一次性补齐（改动未提交）。

### 14.1 缺口 1：配置项「有字段但没人用」

| 字段 | 之前 | 现在 |
|---|---|---|
| `appVersion` | 只进 manifest / 构建上下文，从不写 `PlayerSettings.bundleVersion`，切换后 Player Settings 仍是旧版本号 | `ApplySettings` 写 `PlayerSettings.bundleVersion`（切换持久 / 构建临时 + 快照还原） |
| `orientation` | 只进 TapTap Profile，其它档位横竖屏完全不生效 | Android / iOS 档位写 `PlayerSettings.defaultInterfaceOrientation`（0=Portrait / 1=LandscapeLeft）；只在移动端目标写，避免污染 WebGL / Standalone |
| `iosTeamId` | 全工程 0 引用 | iOS / Android+iOS 档位写 `PlayerSettings.iOS.appleDeveloperTeamID`（留空 = 不改） |
| `androidKeystoreName` / `androidKeyaliasName` | 全工程 0 引用 | Android 档位写 `PlayerSettings.Android.keystoreName` / `keyaliasName`，并**一并打开 `useCustomKeystore`**（只填 keystore 不打开开关，Unity 仍用调试 keystore 出包）；留空 = 不改 |

- **签名密码不进配置资产**：`BuildTargetConfig` 明确不提供密码字段（资产会入库）。构建路径从环境变量
  `UNITY_ANDROID_KEYSTORE_PASS` / `UNITY_ANDROID_KEYALIAS_PASS` 读并临时写入，结束由快照还原；
  **切换路径不写密码**，`baseline.json` 也不存密码。配置了 keystore 却没设环境变量时，构建直接报错而不是打出一个没签名的包。
- **可还原**：新增 `PlatformBuildRunner.NativePlayerSettings`（内存快照，含密码）供构建路径；
  `PlatformSwitcher.Baseline` 增加 `nativeCaptured` 哨兵 + 5 个原生字段（**不含密码**），菜单 9 可还原。
  哨兵必要：旧 `baseline.json` 没有这些字段，`JsonUtility` 会给 0/false，不判哨兵会把横竖屏写成枚举 0。
- **校验**：`Validate()` 新增「keystore 与 alias 必须成对」「keystore 只适用于 Android 系」「iosTeamId 只适用于 iOS 系」，
  避免把移动端设置写在 WebGL / Standalone 档位上被静默忽略。

### 14.2 缺口 2：平台专属资产只有 TapTap 一条分支

`ApplyPlatformSpecificAssets` 从「if TapTap else 打印一句笼统提示」改为**按档位 switch 分派**：

| 档位 | 切换时落地什么 |
|---|---|
| TapTap 小游戏 | 写 `Assets/TapTapMiniGame/Editor/MiniGameConfig.asset`（原有行为） |
| 4399 小游戏 | 平台参数最终注入产物 `game.js`，工程内没有必须存在的资产；若 `MiniGame4399BuildInfo.asset` **已存在**则把配置源同步进去（否则 `ValidateConfig` 的单一事实源守卫会拒绝构建）。**刻意不主动创建**该资产——它含 requests 域名与 AppID，属「凭据与域名不入库」范畴。另把 `Validate()` 缺项作为警告列出 |
| 微信 / 抖音 | 明确说明「没有需要落地的工程内配置资产」及原因（微信由官方转换工具处理；抖音是 `.unitypackage`，不适用方案 A），不再是一句笼统提示 |
| Android / iOS / TapTap 平台游戏 | 说明横竖屏 / bundleId / 版本号 / Team ID / keystore 已由 `ApplySettings` 写进 PlayerSettings |

### 14.3 缺口 3：菜单「直接出包」的宏生效问题

根因：`ApplySettings` 写宏 / 切活动目标后 Unity **不会同步重编译**，而各 `IBuildStep` 与平台插件走的是编辑器
**已加载程序集**（反射找 `TapTapMiniGame.TapTapUtil` 之类）。宏在本次调用里才改的话，后续步骤读到的是旧程序集，
表现为「找不到平台程序集」这类含糊失败。

修法：新增 `PlatformBuildRunner.EnsureBuildableNow(config)` **构建前置门禁**（`validateOnly` 例外，它只预检不出包）：

- `EditorApplication.isCompiling` 为真 → 拒绝；
- 活动构建目标 ≠ 档位目标 → 拒绝；
- 目标组缺档位宏（含注册表补写的平台包符号）→ 拒绝；
- 目标组残留其它档位的互斥宏（`ApplySettings` 会剔除，剔除同样需要重编译）→ 拒绝。

拒绝时统一提示「先执行 `Build/切换平台/<档位>`（或 `Tools/switch_platform.sh <key> --open`），等编译结束再构建」（菜单路径以 §15 为准）。
**菜单「构建」因此要求工程已停在该档位**——这与「切完后所有都会变成对应的平台，也可以直接在菜单中打出对应平台的包」的语义一致。

配套：`Tools/build_platform.sh` 新增**预切换**步骤（默认开，`--no-pre-switch` 关闭）：
先起一个独立 Unity 进程跑 `PlatformSwitcher.SwitchFromCommandLine`（与菜单同一入口）让宏生效，再起构建进程；
预切换会持久改 `ProjectSettings`，因此之后重新取一次 git 脏基线，避免把切换当成构建副作用还原掉。

### 14.4 缺口 4：脚本与菜单切换效果对齐（修正版）

> **注（2026-12-29 修正）**：本节初版把口径定成「两者都不切集合」，这是错的。用户要的是
> **菜单和脚本都会切 Package 集合** —— 切完工程要真正停在该档位的状态（manifest 也归位），
> 这样「切平台」与「出包」才是同一份状态。下面按修正后的口径描述。

**菜单（`PlatformSwitcher.SwitchTo`）** 与 **脚本（`Tools/switch_platform.sh`）** 都按档位 `packageSet` 切集合：
菜单走 `PackageSetValidator.SwitchTo`（覆盖 `Packages/manifest.json` + 删 `packages-lock.json`），
脚本走 `Packages/minigame/switch_package_set.sh`，两者语义一致。

- **无条件切**（不是「校验失败才切」）：即使平台包已按宏隔离、`ValidateFor` 通过，也仍然把 manifest 落到该档位集合 ——
  「包由 manifest 还是 embedded 目录提供」本身属于档位状态的一部分；集合一致时跳过写文件。
- **配对守卫在切集合之前**：目标集合若含**未按宏隔离**的平台 SDK 且档位不是 WebGL，直接拒绝并给 vendor 命令
  （切过去就会 `TapTouchInputOverride.cs(83,9) CS0103: The name 'Tap' does not exist`）。
  这条判断基于「目标 manifest 里有没有它」而不是「当前 manifest」，所以切换失败时工程不会停在半切换状态。
- **需要重启按需求**：真的切了集合就置 `needsRestart`（C# 侧弹窗/批处理日志，脚本侧直接告知），
  提示关闭重开 Unity 让包重新解析；其余步骤（活动目标 / 宏 / PlayerSettings / 平台资产 / 钩子）
  都是持久写，重启后仍然生效 —— 所以不存在「重启就丢」。
- **`--skip-set`**（脚本）/ 不切集合仅为调试用；旧的 `--switch-set` / `--force-switch` 保留为兼容别名并提示已废弃。
- 脚本侧 `switch_platform.sh` 的配对拦截同样在切集合前：`taptap`/`wechat` 集合的平台包未隔离时必须配 WebGL 目标。

### 14.5 缺口 5：`BuildTargets.asset` 重复字段

每个档位的 `m4399*` 字段在资产里**写了两遍**（共 91 处重复行，HEAD 版本就有，不是本轮引入）。
Unity 按后者覆盖前者，值相同时看不出问题，但只改一处会静默失效。已去重（保留先出现的那份，行为不变），
并用 `Tools/build_targets_query.py` 复核 8 个档位、`default-key`、`switch-set` 仍可正常解析。

### 14.6 仍未验证

- **未在 Unity 中编译**：本轮 C# 改动（`NativePlayerSettings`、`ApplyNativePlayerSettings`、`EnsureBuildableNow`、
  `ApplyPlatformSpecificAssets` 分派、`BuildTargetConfig` 新校验、`PackageSetValidator.UnisolatedSdksInSet/IsCurrentSet`、
  `SwitchTo` 的切集合新口径）只做了括号配平、跨文件引用核对与
  `PlayerSettings.Android/iOS` API 存在性核对（`UnityEditor.xml`），**没有实际编译**。
- **未实跑切换 / 构建**：桌面与原生字段的写入与基线还原、构建前置门禁的实际拦截效果、预切换链路，都需要开一次 Unity 确认。
- 微信档位仍 `ready=0`；抖音仍不适用方案 A。
- `Packages/packages-lock.json` 会因 embedded 包被 Unity 改写，**不要提交**。

## 15. Build 菜单按「操作分类」重构（2026-12-30）

### 15.1 设计原则

旧菜单按「实现子系统」分组（`Build/Platform`、`Build/Package Set`、`Build/Platform Package`、`Build/4399`、`Build/TapTap`…），
用户要完成一件事往往要在多个平级目录里来回找；动态菜单还多套了一层 `Build/Platform/切换到/*` 与 `Build/Platform/构建/*`（4 级）。
改版后**按操作分类**，主路径统一为 3 级 `Build/<操作分类>/<具体项>`，只有同一渠道有多个连续步骤时才用 4 级 `Build/渠道工具/<渠道>/<步骤>`：

| 分类 | 回答的问题 | 是否改变工程状态 |
|---|---|---|
| `切换平台` | 我要把工程切到哪个档位？ | 是（持久写） |
| `构建出包` | 我要打哪个档位的包？ | 构建期间临时应用 + 快照还原 |
| `渠道工具` | 渠道专属的构建/注入/校验怎么办？ | 视具体步骤 |
| `校验检查` | 现在配置/集合/平台包/服务是否正常？ | 否（只读） |
| `环境配置` | 怎么维护集合、配置资产、平台包隔离与基线？ | 是（维护类） |
| `产物归档` | 怎么归档上一版产物？ | 是（文件搬运） |
| `打包配置` | 怎么改 BuildTargets.asset 里的档位字段？ | 是（写配置资产） |

### 15.2 完整菜单树（含优先级）

```
Build/切换平台/                           [100~999]
  0. 切回默认档位（Windows）               100
  1..8. <displayName>                    201..208  (动态, PlatformSwitcher.RefreshMenus)
  9. 平台档位面板…                         900
Build/构建出包/                           [1000~1999]
  0. 按配置构建 Default 档位（WindowsOfficial）  1100
  1..8. <displayName>                    1201..1208 (动态, 未 ready 置灰)
Build/渠道工具/                           [2000~2999]
  TapTap/
    1. 校验（集合 + 宏 + 配置）             2100
    2. 构建并导出（生成 game.zip）           2110
    3. 校验产物...                        2120
    4. Dump Ad API (S1.5)                2130
  4399/
    1. Build WebGL (4399 define)          2200
    2. 注入 SDK 到已转换产物...             2210
    3. 校验产物...                        2220
  微信小游戏/
    1. 构建 WebGL 并转换…                  2300
Build/校验检查/                           [3000~3999]
  1. 全部档位配置                          3100
  2. 当前 Package 集合                     3110
  3. 全部平台包隔离                         3120
  MiniGame Services/
    1. S1 Smoke Test (Mock)              3200
    2. S2 Ad Flow Test (Playmode)        3210
Build/环境配置/                           [4000~4999]
  1. 还原 ProjectSettings 基线              4100
  2. 生成/刷新 BuildTargets.asset          4110
  3. 给全部平台包打隔离补丁（按注册表）         4120
  4. 调试签名（仅测试，Android 官方包）        4130  (勾选开关，SessionState；等价 -allowDebugSigning)
  Package 集合/
    Base (no platform SDK)               4200
    WeChat                               4210
    Douyin                               4220
    TapTap                               4230
    4399                                 4240
Build/产物归档/                           [5000~5999]
  1. 仅归档上一版产物（不构建）              5100
Build/打包配置/                           [6000~6999]
  0. 打包配置编辑器（BuildTargets.asset）…  6000  (BuildTargetConfigWindow，按档位编辑字段)
  1..8. <displayName>                    6101..6108 (动态，打开编辑器并定位到该档位)
  9. 在 Inspector 中打开 BuildTargets.asset 6900
```

优先级分段写入 `PlatformSwitcher.RefreshMenus()` 头部注释，新增静态菜单项时沿用所在分类的号段，避免依赖 Unity 默认优先级 1000 导致分类顺序错乱。

### 15.3 动态菜单与迁移

- 动态注册入口仍为 `PlatformSwitcher.RefreshMenus()`（`[InitializeOnLoadMethod]` 经 `EditorApplication.delayCall` 延后触发），路径由 `Build/Platform/切换到/*`、`Build/Platform/构建/*`
  改为 `Build/切换平台/*`、`Build/构建出包/*`；档位列表仍来自 `BuildTargets.asset`，增删改档位不改代码。
- 旧路径记在 `Library/PlatformSwitch/menus.txt`，`RefreshMenus()` 会先用 `UnityEditor.Menu.RemoveMenuItem` 逐条清理再注册新路径；
  反射失败时降级为 `Build/切换平台/9. 平台档位面板…`，并打一条 Warning。
- **跨域 GC handle 修复**：原生 `MenuController` 持有注册时传入的委托句柄，拖到下一个域再 `RemoveMenuItem` 会报
  `Release of invalid GC handle. The handle is from a previous domain. The release operation is skipped.`（栈在 `RefreshMenus` 的清理循环）。
  现在改为：当前域在 `AssemblyReloadEvents.beforeAssemblyReload` 里自行 `RemoveMenuItem` 并把 `menus.txt` 写空；同域重复刷新只删本域
  `s_registeredPaths`；`menus.txt` 非空仅视为上次异常退出的一次性残留，补删一次后清空。
- **批处理入口未变**：`-buildTargetKey` / `PlatformSwitcher.SwitchFromCommandLine` / `PlatformBuildRunner.BuildFromCommandLine`
  与 `Tools/*.sh` 全部不受菜单路径调整影响；代码与脚本中的用户提示文案同步指向新路径。

### 15.4 打包配置编辑器（`Build/打包配置/*`）

`BuildTargets.asset` 的图形化编辑入口（`Assets/Editor/PlatformBuild/BuildTargetConfigWindow.cs`）：

- 左侧档位列表（● 就绪 / ○ 未就绪），右侧按 `BuildTargetConfig.cs` 的 `[Header]` 分组渲染全部字段（`SerializedObject` + `PropertyField`）；
  `buildTargetName` / `packageSet` / `orientation` / `taptapAssetLoadType` 为下拉，其余为原生字段控件。
- 顶部工具条：`保存`（`SetDirty` + `SaveAssets` 后调 `PlatformSwitcher.RefreshMenus()`，档位名 / `ready` 变化立刻反映到
  `Build/切换平台/*` 与 `Build/构建出包/*`）、`校验全部档位配置`（同 `Build/校验检查/1`）、`在 Inspector 中打开资产`、`刷新动态菜单`。
- 实时字段校验：每帧 `ApplyModifiedProperties` 后调 `BuildTargetConfig.Validate()` + `targetKey` 唯一性，问题以 Error 框列在窗口底部；
  Package 集合 / 平台包隔离 / 旧配置源一致性等运行期检查仍走 `Build/校验检查/1`。
- Android 档位额外显示「Android 签名状态」只读面板（keystore 文件是否存在、两个密码环境变量是否设置）与「调试签名」开关
  （即 `PlatformBuildRunner.DebugSigningEnabled`，与 `Build/环境配置/4. 调试签名` 同一个开关）。
- 只写 `BuildTargets.asset`，不切平台、不构建、不写 `ProjectSettings`；关闭窗口不自动保存（有未保存修改时保存按钮显示 `*`）。
- 动态菜单 `Build/打包配置/<n>. <displayName>` 走 `PlatformSwitcher.MenuEntry.OnEditConfig` → `BuildTargetConfigWindow.Open(key)`；
  档位面板每行也新增「编辑配置」按钮。

## 16. Android 官方包接入（2026-12-30）

> 对应流程：[BuildPakcage.md](../BuildPakcage.md) §3 · 进度：[minigame_progress.md](./minigame_progress.md) §1.13
> 口径：**无第三方平台 SDK 的 Android 官方原生 APK**。TapTap 平台游戏（`taptap_app`，Android+iOS 双端 + TapSDK）是另一档位，不能混用本档位。

### 16.1 产品边界：三种「Android」不能混用

| 目标 | 产物 | Unity 目标 | Package 集合 | 渠道 | 本期 |
|---|---|---|---|---|---|
| ① Android 官方包 | `.apk`（发布 keystore 签名） | `Android` | `base` | `Official` | ✅ 本档位 `android_official` |
| ② TapTap 平台游戏（原生） | 渠道 SDK 下的 APK / IPA | `Android+iOS` | `taptap_app`（回退 `base`） | `TapTap` | ❌ 沿用 `taptap_app`，不复用本档位 |
| ③ Android 小游戏 / WebGL | 仍是 WebGL 小游戏包 | `WebGL` | `taptap` / `wechat` / … | 对应渠道 | 沿用各自小游戏档位，与本档位无关 |

`BuildTargetConfig.Validate()` 对 `android_official` 强制：`buildTargetName = Android`、`runtimeKind = Android`、`clientForm = APK`、`distributionChannel = Official`、`packageSet = base`、`bundleId` 非空且为合法 Android 包名、`outputDir` 非空——防止把渠道版 / 双端包塞进官方档位。

### 16.2 已落地（代码）

| 层 | 落点 | 说明 |
|---|---|---|
| 配置模型 | `BuildTargetConfig.cs` | `Validate()` 新增 Android 段校验（目标 / runtimeKind / clientForm / 渠道 / packageSet=base / bundleId 合法非空 / outputDir 非空）；包名校验复用 `AndroidBuildStep.IsAndroidPackageName`（同程序集 `internal`） |
| 配置资产 | `BuildTargetCatalog.cs` / `BuildTargets.asset` | 第 1 档：`Android` / `base` / 无专属宏 / `outputDir=../AndroidBuild` / `ready=true` / `blockers` 空 / `bundleId=com.readygo.lm` / `androidKeystoreName=D:/Unity Projects/LastZ/readygo_lm.keystore` / `androidKeyaliasName=survival` |
| Runner | `PlatformBuildRunner.cs` | `ResolveStep` 注册 `AndroidBuildStep`；`CollectArtifacts` 新增 `ClientForm.APK` 分支（扫描 `*.apk` / `*.aab` / `*.zip`，条目为「文件名\|字节数\|sha256」）；`TryGetBuildTarget(Group)` 原已支持 `Android`；`ParseKey` 原已有 `android` 简写；`NativePlayerSettings` / `ApplyNativePlayerSettings` 原已覆盖 Android（横竖屏 / keystore + alias / 环境变量密码 / `useCustomKeystore`） |
| 构建步骤 | `AndroidBuildStep.cs`（新增） | 见 §16.3 |
| 资源桥接 | `XAssetResourceBuild.cs` | `FindMissingLuaAssets` 改为先收集清单文本再委托新增的 `FindMissingLuaAssetsInManifests(IEnumerable<string>)`，供 APK 内 `assets/AssetBundles/` 清单文本（不在磁盘目录）复用同一解析口径；`Prepare` 的 Android 分支（`useBytecode = true`，走字节码）原已存在；2026-12-30 实跑后 Android 运行时库统一 Lua 5.3.4，`XLuaMenu` 按活动目标改选 `luac534.exe`（5.3.4） |
| 平台钩子 | `Tools/platform_hooks/AndroidOfficial.py`（新增） | 复核 `buildTargetName == Android`、`packageSet == base`、Android 组无小游戏宏泄漏、`ProjectSettings.asset` 的 Android `applicationIdentifier` 非空且非 `com.DefaultCompany.*`、`androidUseCustomKeystore`、签名密码环境变量提示、产物目录提示、运行时风险提示；**只读复核 + 提示，只告警、返回 0，不改任何文件** |
| 外部编排 | `Tools/build_platform.sh` | 头部说明补 Android 档位（Android Build Support、签名密码环境变量、产物 `../AndroidBuild/*.apk`、R1 体检自动跳过非 WebGL）；逻辑原已通用（`unity_cli_target("Android") → "Android"`、`ready_keys()` 读配置、白名单副作用还原） |

### 16.3 `AndroidBuildStep` 执行顺序

1. 档位判定（只接受 `AndroidOfficial`）；
2. Package 集合守卫：`PackageSetValidator.HasUnisolatedPlatformSdk()` 为真则拒绝（给 `switch_package_set.sh base` / `vendor_platform_package.sh taptap` 两条出路）；
3. `context.OutputDir` 非空；
4. `buildTargetName` 只接受 `Android`；
5. `BuildPipeline.IsBuildTargetSupported(BuildTargetGroup.Android, target)` 缺失 → 报「未安装 Android Build Support 模块（含 Android SDK / NDK / OpenJDK）」；
6. 包名：非空 → `IsAndroidPackageName` → 拒绝 `com.DefaultCompany.` 前缀 → `PlayerSettings.GetApplicationIdentifier(Android)` 必须等于配置 `bundleId`（防 `ApplySettings` 未生效）；
7. 发布签名：`androidKeystoreName` / `androidKeyaliasName` 成对非空 → keystore 文件存在且 >0 → `useCustomKeystore` 为真 → 环境变量 `UNITY_ANDROID_KEYSTORE_PASS` / `UNITY_ANDROID_KEYALIAS_PASS` 均非空 → 把 keystore 绝对路径写进 `PlayerSettings.Android.keystoreName`（由 Runner 快照还原）；
8. 脚本后端 × 架构 × XLua 插件：`Mono2x` 且含 `arm64-v8a`/`x86` → 报「Mono 只支持 ARMv7，需 IL2CPP 或只勾 ARMv7」；每个勾选 ABI 必须存在 `Assets/Plugins/Android/libs/<abi>/libxlua.so` 且非空；
9. 切活动构建目标到 `Android`；
10. `XAssetResourceBuild.Prepare(target)`（Android 走 Lua 5.3.4 字节码，`XLuaMenu` 按活动目标选 `Tools/LuaC/luac534.exe`）；
11. 启用场景非空；
12. `EditorUserBuildSettings.buildAppBundle` 为真则临时置 false（本档位只出 APK，结束复位）；
13. `BuildPipeline.BuildPlayer` → 报告非 `Succeeded` 报错并 `AppendReportErrors`；
14. 产物校验（`ValidateArtifacts`，以 `ZipArchive` 打开 APK）：每个 ABI 的 `lib/<abi>/libxlua.so` 存在且 >0；`assets/AssetBundles/` 下文件数 > 0；该目录顶层非 `.version`/`.bundle` 条目文本经 `FindMissingLuaAssetsInManifests` 校验含 Lua 入口脚本；
15. 写入 `context.Messages`：产物目录 / 安装包名与字节数 / 包名 / 版本 / versionCode / 目标 / 架构 / 后端 / 签名 alias / Unity 版本 / 耗时，以及运行时注意项。

`Execute` 用 `try/finally` 复位 `buildAppBundle` 与活动构建目标（与 `WindowsBuildStep` 同口径）。

### 16.4 实跑结果与剩余待办（2026-12-30）

- **已实跑出包**：本机 Unity `2022.3.62f3c1` 的 PlaybackEngines 实测含 Android Build Support（`AndroidPlayer/NDK` 23.1.7779620、`SDK` build-tools 34.0.0 / platforms 33-35、`OpenJDK`、`Variations/{il2cpp,mono}`、`il2cpp.exe`）。`AndroidOfficial` 实跑成功：`Build Finished, Result: Success`，`D:/Unity Projects/AndroidBuild/MyUnity.apk`（61,040,031 B，sha256 `e5e677c7…5034`），`build-manifest.json` `result=SUCCESS`，耗时 440.4s。
- **配置已填齐**：`android_official` `ready=true`、`bundleId=com.readygo.lm`、`androidKeystoreName=D:/Unity Projects/LastZ/readygo_lm.keystore`、`androidKeyaliasName=survival`（仓库外绝对路径，不入库；密码走 `UNITY_ANDROID_KEYSTORE_PASS` / `UNITY_ANDROID_KEYALIAS_PASS`）。
- **后端与架构**：`ProjectSettings.asset` 改 `scriptingBackend.Android=1`（IL2CPP）、`AndroidTargetArchitectures=2`（仅 ARM64）、`AndroidMinSdkVersion=22→26`（AVPro Video 构建期强制 API 26+，否则 `BuildPlayer` 直接 `BuildFailedException`）。APK 内 `lib/` 仅 `arm64-v8a`（含 `libil2cpp.so`、`libxlua.so` 6,377,072 B、`libunity.so`）；`aapt2 dump badging` → `package name='com.readygo.lm' versionCode='1' versionName='0.1.0' sdkVersion:'26' targetSdkVersion:'35'`；`apksigner verify --print-certs` → SHA-256 `622bb0bf…12a4`，与 `survival` 指纹一致。
- **Lua 字节码版本**：并发工作已把 Android `libxlua.so` 换为 Lua 5.3.4，而 `Tools/LuaC/luac.exe` 仍 5.4.6 → 已用本机 MSVC + `lua-5.3.4` 源码自编 `Tools/LuaC/luac534.exe`（`Lua 5.3.4`），`XLuaMenu` 按活动构建目标选编译器：Android/Win64/WSA → `luac534.exe`，iOS/macOS/Linux → `luac.exe`，WebGL/Win32 仍源码拷贝；APK 内 `assets/AssetBundles/` 的 LuaTxt 字节码头 `1b4c7561 53 00 1993`（Lua 5.3）。
- **构建副作用**：7 个 `Assets/AVProVideo/Runtime/Plugins/Android/libs/x86/*.meta` 被 Unity 重写为 2022 格式（非白名单），已 `git checkout` 还原；`Assets/StreamingAssets/AssetBundles/` 已还原删除。
- **运行时风险 → 受控降级（2026-12-31 落地）**：`SDKManager.Initialize` 在 `#elif UNITY_ANDROID` 装配 `new PlatformAndroid("com.sdkmanager.SdkListener")`；`PlatformAndroid : AndroidJavaProxy, IPlatformNative` 依赖原生类 `com.sdkmanager.SdkListener`（仓库内无 Java 源 / jar）。2026-12-31 Pixel 8 真机实测：APK 未注入该类时 `AndroidJavaProxy` 构造抛 `ClassNotFoundException`，`GameEntry.Init` 无捕获直接崩/黑屏。已修复：装配点 try/catch → 缺类装配 `PlatformAndroidStub`（新文件，口径对齐 `PlatformStandalone`：启动门禁放行、登录/支付/原生数据显式失败回调）；`SDKManager.IsShowLogoOk` 同步修复降级下 `Android?.Call` 的 NRE 并放行；`VersionCode` 空值兜底 "1"。能出 APK ≠ 登录/支付/广告可用（正式包需注入 SDK）。
- **测试包 / 正式包区分（2026-12-31 追加，档位字段 `androidNativeSdk`）**：`false`=测试包（当前 `android_official` 建档值）：`ValidateArtifacts` 不做 dex 校验，运行时缺类自动降级；`true`=正式包：`AndroidBuildStep.ValidateArtifacts` 校验 APK `classes*.dex` 必须含 `Lcom/sdkmanager/SdkListener;`（外部构建注入，缺失报错拦在出包阶段）；调试签名构建一律按测试包处理；`build-manifest.json` 记 `nativeSdk: full/stub`。参考 `D:/Unity Projects/LastZ`：其 Android 包全部经外部 gradle 流水线（`unity_build_script.py` → `PublishTool.BuildAndroidDev/BuildAndroid` 导出 → `assembleDebug/assembleRelease`），原生 SDK 在 gradle 层注入、Unity 工程内同样没有；测试/正式区分用 `FINAL_RELEASE` 宏 + `BuildOptions.Development` + `__LOG` 宏 + 测试包名——本工程把这一区分收进配置字段 + dex 门禁，语义等价。
- **剩余待办**：降级修复后真机重验（重新出包安装）；AAB 出包（`buildAppBundle` 当前强制关闭）；渠道原生包（`taptap_app` 仍 `ready=false`）；`bundleId` 若需 `com.readygo.lm.debug` 改档位配置即可；正式包发布流水线接入时把 `androidNativeSdk` 翻 `true` 并在外部构建注入 SDK。
- **调试签名（仅测试，2026-12-30 追加）**：默认口径不变（发布签名守卫双点：`ApplyNativePlayerSettings` 与 `AndroidBuildStep` 第 3 步，绝不静默回落）。新增显式 opt-in 开关：
  - 批处理：`-allowDebugSigning`（`PlatformBuildRunner.BuildFromCommandLine` → `Build(..., allowDebugSigning)` → `ApplySettings(..., debugSigning)`），`Tools/build_platform.sh` 透传 `--allow-debug-signing`。
  - 编辑器：`PlatformBuildRunner.DebugSigningEnabled`（`SessionState`，默认关、跨域重载存活、关闭/重启编辑器后回到关闭），菜单 `Build/环境配置/4. 调试签名（仅测试，Android 官方包）` 与 `PlatformSwitchWindow` 勾选框共用；`BuildByKey` 仅对 `AndroidOfficial` 应用。
  - 行为：`ApplyNativePlayerSettings` 清空 `PlayerSettings.Android.keystoreName` / `keyaliasName` 并置 `useCustomKeystore=false`、不读密码环境变量（快照还原）；`AndroidBuildStep` 跳过发布签名守卫并再守一道 `useCustomKeystore=false`；APK 名 `ResolveApkName` 追加 `-debug` 后缀（`MyUnity-debug.apk`，不覆盖发布包）；`ArchivePreviousArtifacts` 在调试签名构建时跳过归档（不把 `AndroidBuild/` 里的发布 APK 挪走）；`build-manifest.json` 记 `signingMode=debug`（默认 `release`）；`context.Messages` 与日志显式告警「仅测试不可上架」；非 `AndroidOfficial` 档位传 `-allowDebugSigning` 直接报错拒绝。
  - 尚未在 Unity 实跑验证（本轮未启动 Unity）。

### 16.5 命令

```bash
# 预检（不构建；当前应返回「成功（仅校验）」）
./Tools/build_platform.sh AndroidOfficial --validate-only --skip-switch --no-clean

# 干跑（打印切集合与 Unity 命令）
./Tools/build_platform.sh AndroidOfficial --dry-run

# 真实出包（已实跑通过；产物在 ../AndroidBuild/MyUnity.apk；密码走环境变量）
UNITY_ANDROID_KEYSTORE_PASS=123456 UNITY_ANDROID_KEYALIAS_PASS=123456 \
  ./Tools/build_platform.sh AndroidOfficial --skip-switch --no-clean --version 0.1.0

# 仅测试不发布：显式调试签名（不要求发布 keystore / 密码环境变量；产物 ../AndroidBuild/MyUnity-debug.apk，manifest signingMode=debug）
./Tools/build_platform.sh AndroidOfficial --allow-debug-signing --skip-switch --no-clean
```

编辑器内等价入口：动态菜单 `Build/切换平台/1. Android 官方包` 与 `Build/构建出包/1. Android 官方包`（未 `ready` 时构建项置灰）。
仅测试不发布：菜单 `Build/环境配置/4. 调试签名（仅测试，Android 官方包）` 勾选，或 `Build/切换平台/9. 平台档位面板…` 勾选「调试签名」后构建（`PlatformBuildRunner.DebugSigningEnabled`，会话级，默认关闭；不勾选时保持发布签名口径）。
