# 配置驱动的多平台打包设计（7 档位）

> 状态：🟢 设计定稿（2026-12-28），第一档 `taptap_minigame` 同步落地实现
> 父级：[minigame_plan.md](./minigame_plan.md) §1.1 / §1.2 · [minigame_technical_design.md](./minigame_technical_design.md) §3.2 / §3.3
> 相关：[taptap_implementation_plan.md](./taptap_implementation_plan.md) · [taptap_export_report.md](./taptap_export_report.md) · [minigame_progress.md](./minigame_progress.md)
> 代码落点：`Assets/Editor/PlatformBuild/` · `Tools/build_platform.sh`

---

## 1. 目标与范围

**一句话**：把散落在 4 个构建器 / 3 份 Profile / `ProjectSettings.asset` 手写宏里的平台差异，收敛成**一份配置源 + 一个统一入口 + 7 份档位配置**，做到「选一个 `targetKey` → 校验 → 出包 → 校验产物」，其余档位按配置增量接入，不再复制构建器。

**覆盖的 7 个目标**（用户口径）：

| # | targetKey | 含义 | 构建族 |
|---|---|---|---|
| 1 | `android_official` | Android 原生 APK/AAB（官方包） | A 原生 App |
| 2 | `ios_official` | iOS 原生 IPA（官方包） | A 原生 App |
| 3 | `taptap_app` | TapTap 平台游戏（原生 APK/IPA 上架 TapTap 渠道） | A 原生 App |
| 4 | `wechat_minigame` | 微信小游戏 | B WebGL 小游戏 |
| 5 | `douyin_minigame` | 抖音小游戏 | B WebGL 小游戏 |
| 6 | `taptap_minigame` | TapTap 小游戏（WebGL/WASM） | B WebGL 小游戏 |
| 7 | `minigame_4399` | 4399 小游戏 | B WebGL 小游戏 |

**必须分开的概念**（继承 `minigame_plan.md` §1.1）：

- `RuntimeKind`：Editor / Android / iOS / WeChatMiniGame / DouyinMiniGame / TapTapMiniGame / MiniGame4399 —— 运行时形态，决定 `SDKManager.Initialize` 的 `#if` 分支。
- `ClientForm`：MiniGame / APK / IPA —— 产物形态，决定构建族与后处理链。
- `DistributionChannel`：Official / WeChat / Douyin / TapTap / 4399 —— 分发渠道，决定上传脚本与服务端账号口径。
- **`taptap_minigame` 与 `taptap_app` 共享 `DistributionChannel=TapTap` 和 `platform=taptap` 身份，但 `RuntimeKind`、`ClientForm`、SDK 包与宏完全不同**，不能合并成一个档位，也不能把账号体系拆成两套。

**本期范围**：
- ✅ 配置源 + Runner + Step 契约 + 7 档位配置资产（全部建档，未就绪档位显式标注阻塞原因）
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
| 构建 | `buildTarget` | `BuildTarget` | WebGL / Android / iOS |
| | `packageSet` | string | `base` / `wechat` / `douyin` / `taptap` / `4399` / `taptap_app` |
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
| | `iosTeamId` | string | Apple 签名 Team ID；描述文件/证书由 Xcode 环境提供 |

> 密码、AppSecret、`session_key`、keystore 密码一律不进配置资产、不进日志；签名密码由构建机环境变量或 CI secret 注入。

### 3.3 7 档位配置表（初始建档值）

| targetKey | buildTarget | packageSet | defineSymbols | appId / 渠道 | ready | 阻塞 |
|---|---|---|---|---|---|---|
| `android_official` | Android | `base` | （沿用现有 Android 宏） | 待定 | false | 缺包名、keystore、发布构建器 |
| `ios_official` | iOS | `base` | （沿用现有 iOS 宏） | 待定 | false | 缺 Bundle ID、Apple 签名、发布构建器 |
| `taptap_app` | Android + iOS | `base` + TapSDK | `TAPTAP_APP` | `1224861`（商店 AppID 待核实） | false | 需另接 TapSDK Unity 插件、渠道参数与原生签名 |
| `wechat_minigame` | WebGL | `wechat` | `WECHAT_MINIGAME;MINIGAME` | 待定 | false | P0 XLua undefined symbol；`WeChatMiniGameBuilder` 需改走官方转换 |
| `douyin_minigame` | WebGL | `douyin` | `DOUYIN_MINIGAME;MINIGAME` | 待定 | false | TTSDK/BGDT 未装；P0 |
| `taptap_minigame` | WebGL | `taptap` | `TAPTAP_MINIGAME;MINIGAME` | `1224861` / dev `583342` | **true** | 无（R1 运行结果待真机验证） |
| `minigame_4399` | WebGL | `4399` | `MINIGAME_4399;MINIGAME` | 待定 | false | 按口径只做架构，不拿 SDK 文件；P0 |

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

> 插件副作用（`ProjectSettings.asset` 的 `webGL*`、TMP 字体、Sirenix meta、`XLuaGen/link.xml`、`UnityConnectSettings.asset`、`Assets/TJ-WASM-SDK-V2/`）按 [taptap_implementation_plan.md](./taptap_implementation_plan.md) 既定清单还原/gitignore；Runner 负责可 API 修改的宏与 PlayerSettings 快照，其余由编排脚本 `git checkout` 还原。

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

> 2026-12-28 按实际代码核对。「已落地」= 代码/脚本已有实现；「未落地」= 仅文档约定或纯人工，尚无自动兜底；「回退动作」= 出问题时可立即执行的具体动作。§5 中「其余由编排脚本 `git checkout` 还原」承诺目前未实现，以本节为准。

| 风险 | 影响 | 已落地 | 未落地 | 回退动作 |
|---|---|---|---|---|
| 插件在批处理里写 `ProjectSettings.asset`、TMP 字体、Sirenix meta、`UnityConnectSettings.asset` 等，Runner 快照覆盖不全 | 工作区脏、串档、误提交 | `SettingsSnapshot` 快照/还原 WebGL 宏、`productName`、Android/iOS bundleId，在 `Build()` 的 `finally` 执行 | **漏了最关键一项**：`TapTapMiniGameBuilder.ApplyBuildInfo` 会 `SetDirty` + `SaveAssets` 写 git 跟踪的 `Assets/TapTapMiniGame/Editor/MiniGameConfig.asset`（Appid/CDN/DST/Orientation/MemorySize/buildVersion/CompileOptions）；`UpdateWebGL2()`/`GetBuildOptions()` 的 WebGL 设置也未快照；`Tools/build_platform.sh` 无任何 `git` 还原与脏检查；Unity 崩溃/被 kill -9 时 `finally` 不执行 | 按既定清单 `git checkout -- ProjectSettings.asset ProjectSettings/UnityConnectSettings.asset Assets/TapTapMiniGame/Editor/MiniGameConfig.asset` + TMP 字体 + Sirenix meta；后续在编排脚本加「构建前 `git status --porcelain` 快照 → 构建后 diff → 白名单外自动还原并报警」，`SettingsSnapshot` 同步覆盖 `MiniGameConfig.asset` 关键字段 |
| 配置事实源 drift（现为三源：`BuildTargets.asset` / `TapTapBuildInfo.asset` / `MiniGameConfig.asset`） | 配置不一致、产物用错 AppID/版本 | `tapTapMiniGameStep` 用 `config.ToTapTapBuildInfo()` 生成内存实例，不写 `TapTapBuildInfo.asset` | `TapTapBuildInfo.asset` 实际不存在，`LoadOrDefault()` 返回内存默认（`appVersion=Application.version`），但 `ValidateArtifact()` 仍读它取 orientation/cdn；旧菜单 `Build/TapTap/*` 与 `BuildAll` 未禁用；`TapTapBuildInfo.ApplyDefineSymbols/ClearDefineSymbols` 与 Runner `ApplySettings` 两条写宏路径并存 | 统一以 `BuildTargets.asset` + `build-manifest.json` 为事实源；给 `TapTapBuildInfo` 标 `[Obsolete]`，旧菜单仅保留兼容并在调用时打印弃用告警；核对 manifest 的 `appId/appVersion` 与 `BuildTargets.asset` 一致后，以 manifest 为准重建 |
| 7 档位提前建空记录导致误构建 | 出无效包 | `ValidateConfig(effective, true)` 在 `ready=false` 时直接拒绝并输出 blockers；`ResolveStep` 对未实现档位返回 null 形成双保险 | 无 | 确认 `BuildTargets.asset` 对应档位 `ready=false`，重跑 `-validateOnly` 应非 0 并打印 blockers；不要手改 `ready` 绕过 |
| `targetKey` 解析失败静默回落默认档 | 拼错参数时安静打出 TapTap 包并可能上传错渠道 | `ParseKey` 支持下划线/连字符规范化后匹配枚举名 | `ParseKey` 返回 `None` 时 `BuildFromCommandLine` 回落到 `BuildTargetCatalog.DefaultKey`(taptap_minigame)，拼错 key 不会报错 | 删除 `None → DefaultKey` 回落，改为 `code=1` 直接失败；临时兜底：编排脚本先校验 `-buildTargetKey` 在 7 档白名单内 |
| `BuildTargets.asset` 单一配置源未进版本库 | 资产丢失/误删即退回内存默认，appId 空、版本号回到 `Application.version` | 资产已由 `MenuCreateCatalog` 生成 7 档位，内容与 §3.3 一致 | 文件当前为未跟踪状态（`?? Assets/Editor/PlatformBuild/BuildTargets.asset`），尚未提交 | 立即提交该资产；回退时 `git checkout -- Assets/Editor/PlatformBuild/BuildTargets.asset` 或菜单 `Build/Platform/2. 生成/刷新 BuildTargets.asset`（仅资产不存在时生成） |
| TapTap 平台游戏（`taptap_app`）与小游戏共用 AppID 猜测有误 | 原生渠道参数错、上架失败 | 该档 `ready=false`，Runner 拦截 | 配置已预填 `appId="1224861"`（注释「商店 AppID 待核实」），易被当成事实；`Validate()` 未对 `TapTapApp` 做 appId 约束；§4 承诺的「检查 TapSDK 存在」未实现 | 清空 `taptap_app.appId` 并设 `Validate()` 要求该档 appId 非空且不等于小游戏 appId；启用前用 `taptap-cli identity list-games` 核实商店实体与 TapSDK 版本 |
| 产物目录固定 `../TapTapBuild`，逐次覆盖 | 无历史版本可回退，故障后无法取回上一个可用包 | `build-manifest.json` 记录 targetKey/appId/version/时间/产物字节数与 sha256 | 输出目录无版本归档、manifest 被覆盖、无历史保留策略 | 构建前把旧 `../TapTapBuild` 归档为 `../TapTapBuild-<version>-<timestamp>/`，或改为按版本子目录输出；用 manifest 的 sha256 定位并取回对应归档包 |
| 上传与构建产物脱钩 | 上传旧包 / 错版本 / 错 AppID | `taptap_upload.sh` 有 `--preflight`、`--dry-run`、`--yes` 门禁与三段版本号正则 | 上传脚本不校验 `build-manifest.json` 的 sha256，也不比对 `--app-id/--version` 与 manifest；`TapTapArtifactValidator` 不校验产物内 appid 是否等于配置 appId | 上传前先 `shasum -a 256 ../TapTapBuild/game.zip` 与 `build-manifest.json` 的 `artifacts` 逐一比对，并确认 appId/version；不一致立即停止并在 TapTap 后台删除已建开发版本（idempotency-key 见 `taptap_upload.sh`） |
| 切 Package 集合是破坏性的（`--clean` 删 `Library/`） | 中途失败留下半切换工作区与长耗时重导入 | `switch_package_set.sh` 校验集合合法性、wx/taptap 互斥、拒绝 Unity 运行时切换；同集合时跳过 | `build_platform.sh` 默认 `CLEAN=1`，失败时不回滚集合；`--all-ready` 硬编码 `for key in taptap_minigame`，不读配置 `ready`，也不在结束时切回 taptap | `cp Packages/minigame/manifest.taptap.json Packages/manifest.json && rm -f Packages/packages-lock.json` 切回主用集合，必要时重跑 Unity 解析；脚本侧补 `trap` 保证失败也切回，并改从配置读就绪档位 |
| R1 自定义 XLua C 扩展源码缺失（20+ undefined symbol） | 链接器豁免下能出包、运行时调用即崩；其余三端链接直接失败 | 产物校验 Errors:0；manifest 记录插件 `convertToolVersion=2.0.22` | 无自动符号体检，依赖 TapTap 插件 `-s ERROR_ON_UNDEFINED_SYMBOLS=0` 绕过；`WebGLPlugins/README.md` 确认 cutils/pbnode/protobuf/rapidjson/lpeg/mpack/split/native 不在目录内；未真机验证启动链 | **先做符号体检再上真机**：临时打开 `ERROR_ON_UNDEFINED_SYMBOLS=1` 跑一次链接，或对产物 wasm 用 `wasm-objdump`/`llvm-nm` 扫 undefined，拿完整清单按 `WebGLPlugins/README.md` 从母工程补齐源码；回退到上一版已验证可启动的产物；真机仅用于验证补齐后是否还有业务层问题 |

**三个回退层**：① 配置回退（`BuildTargets.asset` 入 git，版本化可回滚）；② 工作区回退（编排脚本白名单还原 + 脏文件门禁，同时扩大 `SettingsSnapshot` 覆盖）；③ 产物回退（按版本归档 + manifest sha256 对账后才允许上传）。

**建议落地顺序**：先做零/低风险四项——提交 `BuildTargets.asset`、`targetKey` 解析失败不再回落、`build_platform.sh` 脏检查与白名单还原、上传前 sha256/版本对账；再做 `MiniGameConfig.asset` 快照与产物版本归档；R1 符号体检作为微信/抖音/4399 三档解封的前置单列 P0。

---

## 8. 实现记录（2026-12-28）

| 落点 | 文件 | 说明 |
|---|---|---|
| 单档位数据模型 | `Assets/Editor/PlatformBuild/BuildTargetConfig.cs` | 枚举 + 字段 + `Validate()` + `ToTapTapBuildInfo()` + `Clone()` |
| 单一配置源 | `Assets/Editor/PlatformBuild/BuildTargetCatalog.cs` | 7 档位初始值与 `BuildTargets.asset` 生成/读取 |
| 步骤契约与上下文 | `IBuildStep.cs` / `BuildContext.cs` | `IBuildStep.Execute(config, context)`、`BuildManifest`（`JsonUtility` 序列化，规避 LitJson CS0433） |
| 统一入口 | `PlatformBuildRunner.cs` | 菜单 `Build/Platform/*` + `-buildTargetKey` 批处理；PlayerSettings 快照/还原；manifest + sha256 |
| TapTap 第一档步骤 | `TapTapMiniGameStep.cs` | 复用已验证的 `TapTapMiniGameBuilder.Validate/ApplyBuildInfo/Build` |
| 外部编排 | `Tools/build_platform.sh` | 按档位 `packageSet` 自动切集合（同集合跳过）+ 独立 Unity 进程；`--dry-run` / `--all-ready` / `--validate-only` |

**命令行参数注意**：版本号用 `-buildVersion`，不能用 `-version`（Unity 内置参数会打印版本后直接退出）；`-buildTargetKey` 支持下划线形式（如 `taptap_minigame`），内部规范化后匹配枚举名。

**阶段验证**：编译 `exit=0`、0 error；`-buildTargetKey taptap_minigame -validateOnly` 通过；`-buildTargetKey wechat_minigame -validateOnly` 按预期失败并输出 P0 blockers；`Tools/build_platform.sh taptap_minigame --app-id 1224861 --version 0.1.0` 13m18s 真实出包成功（Errors:0 / Warnings:5，`build-manifest.json` 含 sha256），构建副作用已按 §5 清单还原。
