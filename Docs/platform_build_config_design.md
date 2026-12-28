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
| 7 档位提前建空记录导致误构建 | 出无效包 | `ValidateConfig(effective, true)` 在 `ready=false` 时直接拒绝并输出 blockers；`ResolveStep` 对未实现档位返回 null 形成双保险 | 无 | 确认 `BuildTargets.asset` 对应档位 `ready=false`，重跑 `-validateOnly` 应非 0 并打印 blockers；不要手改 `ready` 绕过 |
| `targetKey` 解析失败静默回落默认档 | 拼错参数时安静打出 TapTap 包并可能上传错渠道 | `ParseKey` 支持下划线/连字符规范化后匹配枚举名；`BuildFromCommandLine` 对缺失/未知 key 直接 `code=1` 并打印明确错误，`build_platform.sh` 前置 7 档白名单校验（提交 `eeb7b4e`）。**复核修正**：`Enum.TryParse` 会把纯数字当合法值（`-buildTargetKey 6` → `TapTapMiniGame`、`99` → 未定义值），已加数字前置拒绝 + `Enum.IsDefined` 校验，实测 `6` 返回 `exit=1` | 无 | 已消除静默回落；CLI 报未知 key 时按提示改为 7 档之一 |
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
