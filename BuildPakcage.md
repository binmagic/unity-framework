# 全平台打包流程

> 记录本工程所有平台的出包、校验、归档与上传流程。
> 更新口径：2026-12-31，依据 `BuildTargets.asset`、`PlatformBuildRunner.cs`、`AndroidBuildStep.cs`、`WindowsBuildStep.cs`、`WebGLH5BuildStep.cs`、`PlatformWebGLH5.cs`、`TapTapMiniGameBuilder.cs`、`XAssetResourceBuild.cs`、`Tools/build_platform.sh`、`Tools/taptap_upload.sh` 与 `Docs/minigame_progress.md` 实跑记录。
> 工程：Unity `2022.3.62f3c1` / URP 14.0.12 / C# + Lua（XLua），工作区根目录记为 `<ROOT>`。

## 平台总览

| 平台 | 档位 `targetKey` | 形态 | `packageSet` | `ready` | 本文状态 |
|---|---|---|---|---|---|
| TapTap 小游戏 | `taptap_minigame` | WebGL 小游戏 | `taptap` | ✅ true | **§1.1 已落地，可出包** |
| TapTap 平台游戏 | `taptap_app` | Android / iOS 原生包 | `taptap_app`（回退 `base`） | ❌ false | **§1.2 未就绪，仅建档 + 目标流程** |
| 微信小游戏 | `wechat_minigame` | WebGL 小游戏 | `wechat` | ❌ false | 待补 |
| 抖音小游戏 | `douyin_minigame` | WebGL 小游戏 | `douyin` | ❌ false | 待补 |
| 4399 小游戏 | `minigame_4399` | WebGL 小游戏 | `4399` | ❌ false | 待补 |
| Android 官包 | `android_official` | 原生 APK | `base` | ✅ true | **§3 已实跑出包（IL2CPP + ARM64，`com.readygo.lm`）** |
| iOS 官包 | `ios_official` | 原生 IPA | `base` | ❌ false | 待补 |
| Windows 官方独立客户端 | `windows_official` | 原生 `.exe` + `*_Data` | `base` | ✅ true | **§2 已接入构建链路，待 Windows 构建机实跑** |
| H5 网页版（自有服务器） | `webgl_h5` | 纯 WebGL 静态网页 `index.html` + `Build/` + `StreamingAssets/` | `base` | ✅ true | **§4 已接入配置驱动链路，与小游戏档位并存，待实跑** |

---

## 0. 通用约定（所有平台）

### 0.1 单一配置源与流水线

- 唯一配置源：`Assets/Editor/PlatformBuild/BuildTargets.asset`（当前 9 档位），由 `BuildTargetCatalog.cs` 生成/读取；`BuildTargetConfig.cs` 定义枚举与字段校验。新增平台 = 配置资产加一条 + `ResolveStep` 注册一个 `IBuildStep`，档位数量不写死。
- 统一入口：`PlatformBuildRunner.BuildFromCommandLine()`，六步流水线：
  1. 读配置 → 校验字段、`ready`/`blockers`、Package 集合、**`buildTargetName` 必须可识别**（未知目标直接报错，不静默回落 WebGL）；
  2. 快照 `PlayerSettings`（WebGL/Android/iOS/**Standalone** 宏、productName、bundleVersion、bundleId、`MiniGameConfig.asset` 文本）；
  3. 按配置应用宏与 PlayerSettings（先剔除其它档位的互斥平台宏）；
  4. `ResolveStep` 分派 `IBuildStep`；
  5. 执行构建/导出 → 产物校验 → 写 `build-manifest.json`（含产物 sha256；产物条目按 `clientForm` 扫描）；
  6. `finally` 还原设置快照。
- **Runner 不执行真实上传**；上传必须由人工或 CI 显式调用对应上传脚本。
- 命令行版本号必须是 `-buildVersion`（外部脚本为 `--version`），**不能用 `-version`**（Unity 内置参数会打印版本后直接退出）。
- `targetKey` 支持枚举名（`TapTapMiniGame`）与下划线写法（`taptap_minigame`），**拒绝纯数字**（如 `6`）；Windows 档位另支持 `windows` / `win` / `win64` / `pc` 简写。
- 菜单按**操作分类**组织（以 3 级菜单为主，完整树见设计文档 §15）：
  - `Build/切换平台/*`：切回默认档位 + 8 个动态档位 + 平台档位面板…（切完工程停在该档位）
  - `Build/构建出包/*`：按配置构建 Default 档位 + 8 个动态档位（要求工程已停在该档位）
  - `Build/渠道工具/TapTap/*`、`4399/*`、`微信小游戏/*`：渠道专属构建与后处理
  - `Build/校验检查/*`：档位配置 / 当前 Package 集合 / 平台包隔离 / MiniGame Services 测试
  - `Build/环境配置/*`：还原 ProjectSettings 基线 / 生成刷新 BuildTargets.asset / 隔离补丁 / Package 集合切换 / 调试签名开关
  - `Build/产物归档/1. 仅归档上一版产物（不构建）`
  - `Build/打包配置/*`：打包配置编辑器（`BuildTargets.asset` 图形化编辑：按档位改字段、实时字段校验、Android 签名状态、保存后刷新动态菜单）+ 8 个动态档位直达项 + 在 Inspector 中打开资产

### 0.2 外部编排与 Package 集合

- 外部入口：`Tools/build_platform.sh <targetKey> [选项]`，配置查询由 `Tools/build_targets_query.py` 从 `BuildTargets.asset` 实时读取。
- **每次都按档位 `packageSet` 切 Package 集合**（与菜单 / `switch_platform.sh` 同口径）：`manifest.<set>.json` 覆盖 `Packages/manifest.json` 并删 `packages-lock.json`。平台包已按宏隔离（embedded + `defineConstraints`，见 `Assets/Editor/PlatformBuild/PlatformPackages.json`）时，切集合只换「包从哪来」，不会让工程编译失败，但为保证「出包前工程就是该档位状态」可复现，仍然切。`--skip-switch` 才跳过（仅当工程已停在该集合）。
  - 构建前默认先跑一次**预切换**（`PlatformSwitcher.SwitchFromCommandLine`，与菜单「切换到」同一入口）：Runner 的构建前置门禁要求宏 / 活动目标**已经**就位（`ApplySettings` 写宏后 Unity 不会同步重编译，平台程序集还是旧的）。`--no-pre-switch` 可跳过（仅当工程已停在该档位）。
- 因 `com.qq.weixin.minigame` 与 `com.taptap.minigame` 互斥，**每个档位起独立 Unity 进程**；需要切集合时脚本调 `Packages/minigame/switch_package_set.sh <set> [--clean]`，同集合时跳过。
  - 切换必须在 **Unity 关闭** 时进行；`--clean` 会删 `Library/`，首次重解析耗时较长。
  - 切换失败或构建失败时自动 `rollback_set()` 切回原集合（不带 `--clean`）；`--no-rollback` 可关闭。
  - 集合清单见 `Packages/minigame/README.md`；`manifest.taptap.json` 锁 `com.taptap.minigame #2.0.22`。
- `UNITY_EDITOR_PATH` 可指定 Unity 可执行文件；未设时依次尝试 macOS Hub 路径与 Windows Hub 路径（`/c/Program Files/Unity/Hub/Editor/<ProjectVersion.txt 版本>/Editor/Unity.exe`）。Windows 档位需在 Windows 构建机的 Git Bash 下执行。
- 构建日志写到 `<仓库上级目录>/<targetKey>-build.log`。
- 构建副作用白名单自动还原（`ProjectSettings/ProjectSettings.asset`、`UnityConnectSettings.asset`、`MiniGameConfig.asset`、`Assets/Resources/PlayerSettings.asset`、`Assets/Editor/VEngine/Data/{DefaultSettings,GameRes,DataTable}.asset`、`Assets/Editor/VEngine/Data/Groups/`、`Assets/StreamingAssets/AssetBundles/`、`Assets/Main/LuaTxt/`、`Assets/Main/DataTable/LuaTxt/`、TMP `Assets/Main/Fonts/* SDF.asset`、Sirenix `*.dll.meta`、`Assets/XLuaGen/link.xml`）；白名单外新增脏文件会打印告警需人工核对。构建前已脏的路径一律不动。
- R1 wasm 符号体检（`Tools/wasm_symbol_check.py`）**只对 `buildTargetName == WebGL` 的档位执行**；Windows / Android 等原生产物不含 wasm，脚本会自动跳过。

### 0.3 归档与产物对账

- 每次构建前把上一版产物目录整体挪到 `<outputDir>-archive/<version>-<yyyyMMdd-HHmmss>/`，默认保留最近 5 份（`-keepArchives <n>`，`0` 关闭；`Tools/build_platform.sh <key> --archive-only` 可只归档不构建）。
- 回退历史包时取归档目录内 `game.zip` 与同目录 `build-manifest.json` 核 sha256 后再上传。
- 上传脚本默认强制与 `build-manifest.json` 对账：zip sha256 + 字节数 + `result==SUCCESS` + `--app-id`/`--version` 一致，任一不符 `exit=2`。

### 0.4 常用命令速查

```bash
# 配置校验 / 干跑（不切包、不启动 Unity）
./Tools/build_platform.sh taptap_minigame --validate-only --dry-run
./Tools/build_platform.sh --all-ready --dry-run

# 真实出包（自动切集合 + 独立 Unity 进程 + 符号体检）
./Tools/build_platform.sh taptap_minigame --app-id 1224861 --version 0.1.0

# 仅归档上一版产物
./Tools/build_platform.sh taptap_minigame --archive-only --keep-archives 5
```

### 0.5 平台包按宏隔离（根治 CS0103）；未隔离时才需要「集合 × 活动目标」配对

**要解决的问题**：`com.taptap.minigame` 里两个文件的条件编译守卫不一致——

```text
TapTouchInputOverride.cs : #if (UNITY_WEBGL || WEIXINMINIGAME || UNITY_EDITOR) && !TAP_DEBUG_ENABLE
Tap.cs（唯一定义 Tap）  : #if (UNITY_WEBGL || UNITY_MINIGAME || WEIXINMINIGAME) && !(UNITY_EDITOR && TAP_DEBUG_ENABLE)
```

编辑器下 `UNITY_EDITOR` 恒成立，所以 `TapTouchInputOverride.cs` **永远编译**；而 `Tap` 只在活动目标是 WebGL 时才存在。两者一叠加，只要「装着 taptap/wx 包 + 活动目标不是 WebGL」，就报：

```text
Library\PackageCache\com.taptap.minigame@8edb2ec9aa\Runtime\Scripts\TapTouchInputOverride.cs(83,9):
error CS0103: The name 'Tap' does not exist in the current context
```

**根治（方案 A，已落地代码）**：包以 embedded 形式落到 `Packages/com.taptap.minigame`（优先于 manifest 同名依赖），
包内全部 asmdef 与托管 dll 加 `defineConstraints=TAPTAP_MINIGAME`，符号只写进 WebGL 目标组。
符号不满足时 Unity **既不编译也不引用**整包，编辑器停在任意活动目标都不再报错。

```bash
# 关闭 Unity 后执行：落地 + 打补丁 + 校验（一条龙）
bash Tools/ci_bootstrap.sh                              # 一次落地注册表里的全部平台包（推荐）
bash Tools/vendor_platform_package.sh taptap            # 或单独一个：从 git 拉
bash Tools/vendor_platform_package.sh taptap --from-cache   # 离线：从 Library/PackageCache 拷贝

# 校验隔离完整性（不启 Unity 的轻量版 / 权威版）
python3 Tools/platform_packages_query.py light-check taptap
bash Tools/ci_bootstrap.sh --check-only                 # CI 门禁：未就绪则 exit 1
# 权威校验在 Unity 内：菜单 Build/校验检查/3. 全部平台包隔离
```

- **落地包不入库**（`.gitignore` 忽略 `/Packages/com.taptap.minigame/`，39MB + node_modules 25MB）。
  每人本地跑一次 `Tools/ci_bootstrap.sh`；**CI 在「检出代码」之后、「Unity 出包」之前加这一步**。
  `Packages/packages-lock.json` 保持 git 源，不要提交 embedded 记录（否则别人检出后 lock 指向不存在的目录）。
- 脚本幂等：已落地且校验通过的包会跳过，不重复跑 Unity 批处理。
- 包没落地时不会静默出错：`light-check` / `Verify` 如实报「未落地」；集合仍按档位 `packageSet` 切（见下），只是平台包未经隔离，切到 `taptap` / `wechat` 集合时活动目标会被配对守卫拦住。

- 注册表 `Assets/Editor/PlatformBuild/PlatformPackages.json` 是唯一事实源；接新平台包**只加一条记录**，代码侧不用新增守卫。**微信已接入并实跑验证**（`wechat` / `com.qq.weixin.minigame` / `WECHAT_MINIGAME`，用 commit SHA 锁版本，见设计文档 §13.3）；抖音是 `.unitypackage` 不是 UPM 包，方案 A 不适用（§13.4）。
- **构建前硬门禁**：`PlatformBuildRunner.ValidateConfig` 会跑 `PlatformPackageIsolation.VerifyForPackageSet(packageSet)`；SDK 升级后新增的 asmdef/dll 漏了约束会在构建前报错，而不是等到编译失败。
- **包尚未落地时**：`light-check` / `Verify` 会如实报「未以 embedded 形式落地」——不会出现「以为隔离了其实没隔离」的静默错误；此时切到含该包的集合只允许 WebGL 活动目标，构建前会直接拒绝并给出 `Tools/vendor_platform_package.sh <key>`。

**未隔离时的过渡规则（集合 × 活动目标配对）**

| Package 集合 | 允许的 Unity 活动构建目标 | 说明 |
|---|---|---|
| `taptap` / `wechat`（含**未隔离**的平台 SDK） | **只能 WebGL** | 离开 WebGL 目标，SDK 源码必然编译失败 |
| `base`（无平台 SDK） | 任意（Windows 用它） | Windows / Android / iOS 原生目标必须走这里 |

**一键切换（集合 + 活动目标 + 档位设置）**

```bash
# 切到 TapTap 小游戏（WebGL 目标 + taptap 档位的宏/配置），并直接用 -buildTarget 打开 Unity
./Tools/switch_platform.sh TapTapMiniGame --open

# 切到 Windows 官方独立客户端（Win64 目标 + base 集合）
./Tools/switch_platform.sh WindowsOfficial --open

# 切到 Android 官方包（Android 目标 + base 集合；需先装 Android Build Support）
./Tools/switch_platform.sh AndroidOfficial --open

# 只看将要执行什么，不改文件、不启动 Unity
./Tools/switch_platform.sh WindowsOfficial --dry-run

# 保留工程当前 manifest（默认会切集合，与菜单同口径）
./Tools/switch_platform.sh WindowsOfficial --skip-set
```

- 脚本会跑 Unity 批处理 `PlatformSwitcher.SwitchFromCommandLine`，**与编辑器菜单/面板走同一个 `SwitchTo`**：切活动构建目标 + 持久应用该档位的宏 / bundleId / productName / bundleVersion + 原生与桌面 PlayerSettings + 落地平台专属配置。所以**脚本切换与菜单切换效果一致**。
- **Package 集合默认会切，与菜单完全同口径**：按档位 `packageSet` 切到 `manifest.<set>.json`（覆盖 `manifest.json` + 删 `packages-lock.json`）；真的切了集合时脚本会提示重启 Unity 让包重新解析，其余设置持久生效。`--skip-set` 才保留当前 manifest（`--switch-set` / `--force-switch` 是已废弃的兼容别名）。目标集合含未按宏隔离的平台 SDK 且档位不是 WebGL 时，脚本在**切集合前**就拒绝并给出 `Tools/vendor_platform_package.sh <key>` 命令。
- **不要用 Unity Hub 直接打开工程**：Hub 不带 `-buildTarget`，工程会停在上一次的目标上。

**编辑器内：动态菜单与档位面板**

| 入口 | 说明 |
|---|---|
| `Build/切换平台/<n>. <档位名>` | 按 `BuildTargets.asset` 动态生成（9 个档位全部有），切完工程就停在该档位状态 |
| `Build/构建出包/<n>. <档位名>` | 同上；未就绪（`ready=false`）的档位自动置灰 |
| `Build/切换平台/9. 平台档位面板…` | 面板版：显示当前档位 / 活动目标 / 集合 / 平台包隔离状态，每行「切换」「构建」「编辑配置」按钮 + blockers；动态菜单反射失败时的降级出口 |
| `Build/打包配置/0. 打包配置编辑器（BuildTargets.asset）…` | 打开 `BuildTargetConfigWindow`：左侧档位列表，右侧按 `BuildTargetConfig` 分组编辑全部字段（下拉：`buildTargetName` / `packageSet` / `orientation` / `taptapAssetLoadType`），底部实时字段校验；Android 档位另有签名状态（keystore 是否存在 / 密码环境变量是否设置）与「调试签名」开关；`保存` 后自动刷新动态菜单。只写 `BuildTargets.asset`，不切平台、不构建 |
| `Build/打包配置/<n>. <档位名>` | 动态生成：打开打包配置编辑器并定位到该档位 |
| `Build/打包配置/9. 在 Inspector 中打开 BuildTargets.asset` | 直接选中资产，用 Unity 原生 Inspector 编辑（兜底入口） |
| `Build/环境配置/1. 还原 ProjectSettings 基线` | 切回第一次切换前的宏 / bundleId / productName / TapTap 插件配置（活动构建目标不还原） |

- 档位增删改**不需要改代码**：菜单与面板都从 `BuildTargets.asset` 读。
- 「切换」是**持久**的（切完工程停在该平台），「构建」是**临时**的（`ApplySettings` + `finally` 快照还原，不污染工程）；两者共用同一份 `ApplySettings`。
- 切换会持久改 `ProjectSettings/ProjectSettings.asset`（宏 / bundleId / productName）→ **提交前用 `Build/环境配置/1. 还原 ProjectSettings 基线`**，或确认这就是要入库的状态。
- 旧的 `Build/Platform/5、6、7`（5 = 重复的 Windows 构建入口；6/7 = 只切活动构建目标、不动宏）**已在 §13.1 删除**——「只想换目标、不动宏」这种半切换状态正是误导来源，要换目标就用 `Build/切换平台/<档位>`。
- `WindowsBuildStep` 在构建结束（无论成败）会把活动目标**复位**成构建前的目标，避免外部脚本回滚集合后编辑器停在 Standalone；`AndroidBuildStep` 同口径（并复位 `buildAppBundle`）。
- **默认档位是 Windows**（`BuildTargetCatalog.DefaultKey = WindowsOfficial`）：工程默认停在无第三方平台 SDK 的 Windows 原生包。
  菜单 `Build/切换平台/0. 切回默认档位（Windows）`；`Tools/switch_platform.sh` 不传 targetKey 时切默认档位
  （档位名由查询器 `default-key` 从 C# 读，脚本侧不硬编码）。

**切完平台后自动执行该平台的脚本（钩子）**

- 约定 `Tools/platform_hooks/<TargetKey>.py`，也可用档位配置 `postSwitchScript` 覆盖（相对工程根）；扩展名优先级 `.py` > `.sh` > `.ps1` > `.bat/.cmd`。
- 挂载在 `PlatformSwitcher.SwitchTo` 末尾 —— **菜单、面板、`Tools/switch_platform.sh` 走同一个 `SwitchTo`**，脚本切换与菜单切换的钩子行为一致。
- 钩子只做该平台特有的收尾，**不改活动构建目标与宏**；非零退出 / 超时（120s）/ 找不到解释器都只告警不回滚（切换已完成）。
- 上下文走环境变量：`PLATFORM_HOOK_KEY` / `PLATFORM_HOOK_BUILD_TARGET` / `PLATFORM_HOOK_PACKAGE_SET` /
  `PLATFORM_HOOK_PROJECT_ROOT` / `PLATFORM_HOOK_OUTPUT_DIR` / `PLATFORM_HOOK_APP_ID` / `PLATFORM_HOOK_UNITY_BATCH`。
- 示例：`Tools/platform_hooks/WindowsOfficial.py`（复核 Standalone 目标、Standalone 组宏无小游戏符号泄漏、打印产物目录）；`Tools/platform_hooks/AndroidOfficial.py`（复核 Android 目标 / `base` 集合、Android 组宏无小游戏符号泄漏、Android `applicationIdentifier` 非空且非占位包名、`androidUseCustomKeystore`、签名密码环境变量提示、打印产物目录与运行时风险）。

**脚本跨平台**：`Tools/_common.sh` 统一宿主差异（找 python3/python/py -3 并验版本、找 Unity、判断 Unity 是否在跑）；
Windows(Git Bash) / macOS / Linux 都能跑。CI 上请显式设 `UNITY_EDITOR_PATH`（必要时 `PYTHON_BIN`）。

**当前报错如何立刻恢复**：Unity 正在运行且脚本编译失败时菜单不可用，请在 `File > Build Settings` 里把平台切回 **WebGL**（该窗口不依赖脚本编译），或关闭 Unity 后执行 `./Tools/switch_platform.sh TapTapMiniGame --open`。

---

## 1. TapTap

### 1.1 TapTap 小游戏（`taptap_minigame`）

**状态**：✅ 7 档中唯一 `ready=true`；已用正式 AppID 实跑出包（2026-12-28，13m18s，`Build Finished, Result: Success`），产物校验 `Errors: 0 / Warnings: 5`。
**当前阻塞**：R1 缺失 13 个自定义 XLua C 扩展符号，构建侧放行但上传侧硬门禁拦截，**当前包不可上传、不可上真机**（详见 §1.1.6）。

#### 1.1.1 配置与前置条件

`BuildTargets.asset` 中 `taptap_minigame` 的建档值：

| 字段 | 值 |
|---|---|
| `buildTargetName` / `packageSet` / `defineSymbols` | `WebGL` / `taptap` / `TAPTAP_MINIGAME;MINIGAME` |
| `appId` / `developerId` | `1224861`（小满配对）/ `583342`（星轺工作室） |
| `appVersion` / `orientation` | `0.1.0` / `0`（竖屏） |
| `taptapAssetLoadType` / `taptapMemorySize` | `1`（包内资源）/ `496` MB |
| `taptapCompressDataPackage` / `taptapDevelopBuild` / `taptapScriptDebugging` | `false` / `false` / `false` |
| `outputDir` / `uploadScript` | `../TapTapBuild` / `Tools/taptap_upload.sh` |

前置清单：

1. **Package 集合**：平台包已按宏隔离时**不需要切集合**（`Packages/com.taptap.minigame` 常驻、符号开关）。未隔离时 `Packages/manifest.json` 必须是 `taptap`（`com.taptap.minigame #2.0.22`），`build_platform.sh` 会自动切换；手工切换用 `./Packages/minigame/switch_package_set.sh taptap --clean`（需关闭 Unity），随后打开 Unity 或由批处理重新解析包。
2. **XLuaGen 与目标一致**：`Assets/Main/Scripts/XLuaGen/` 被 `.gitignore` 忽略，换机或切换构建目标后需以 WebGL 目标重生成，否则报 `Material.IsChildOf` / `QualitySettings.IsPlatformIncluded` / `SkeletonAnimation.UpgradeTo43` 等 CS1061：
   ```bash
   "$UNITY" -batchmode -quit -projectPath "$PWD" \
     -executeMethod CSObjectWrapEditor.Generator.GenAll \
     -logFile /tmp/unity_xlua_gen.log
   ```
3. **插件配置**：`Assets/TapTapMiniGame/Editor/MiniGameConfig.asset` 已入库，当前磁盘值 `Appid: taptap_minigame_test`（占位）、`DST: /Users/bianxueming/Unity/TapTapBuild`（本机绝对路径）、`profilingFuncs: 0`（opt1 减包，已生效）。正式出包由 `BuildTargets.asset` 经内存 Profile 覆盖 `appId/version/dst`，**不修改该资产**（Runner 快照会还原）；若旧 `TapTapBuildInfo.asset` 存在，其 `appId` 必须与单一配置源一致，否则 Runner 拒绝构建。
4. **CLI 与登录**（仅上传阶段）：`npm i -g @taptap/cli`（Node ≥ 16）→ `taptap-cli auth login` 完成设备码授权 → `taptap-cli auth status --json` 确认 `hasAccessToken=true`（2026-12-28 已登录）。

#### 1.1.2 编辑器菜单流程（人工出包）

1. `Build/校验检查/2. 当前 Package 集合` 确认集合为 `taptap`。
2. `Build/渠道工具/TapTap/1. 校验（集合 + 宏 + 配置）` 校验插件与宏 `TAPTAP_MINIGAME;MINIGAME`。
3. `Build/渠道工具/TapTap/2. 构建并导出（生成 game.zip）` 先由 `XAssetResourceBuild.Prepare(WebGL)` 自动构建 WebGL AB 并复制首包资源（§0.6），再调插件 `TapTapConvertCore.DoExport`，自动写入 `MiniGameConfig.asset`（内存 Profile 由 `BuildTargetConfig.ToTapTapBuildInfo()` 映射）并执行产物校验。
4. `Build/渠道工具/TapTap/3. 校验产物...` 可单独复检产物目录。
5. 或先用 `Build/切换平台/6. TapTap 小游戏` 切到该档位，再执行 `Build/构建出包/6. TapTap 小游戏`（Default 档位现在是 Windows，`Build/构建出包/0` 构建的是 Windows）；该入口经 `TapTapMiniGameStep` → `TapTapMiniGameBuilder.Build`，同样自动执行 §0.6 的 AB 资源构建。

> 旧兼容入口 `TapTapMiniGameBuilder.BuildAll` 支持 `-tapTapDst/-tapTapAppId/-tapTapCdn` 内存覆盖（不落盘）；正式流水线以 `BuildTargets.asset` 为单一事实源。

#### 1.1.3 命令行标准流程（推荐）

```bash
cd /Users/bianxueming/Unity/unity-framework

# 1) 只校验配置/集合/宏/插件（不构建、不跑符号体检）
./Tools/build_platform.sh taptap_minigame --validate-only

# 2) 干跑：打印将执行的切包与 Unity 命令
./Tools/build_platform.sh taptap_minigame --app-id 1224861 --version 0.1.0 --dry-run

# 3) 真实出包（约 13~15 分钟；自动切到 taptap 集合、构建 AB 并复制首包资源、构建、归档上一版、R1 符号体检）
./Tools/build_platform.sh taptap_minigame --app-id 1224861 --version 0.1.0

# 4) 查看体检结论
cat ../TapTapBuild/symbol-report.json
```

常用开关：`--output-dir <dir>`、`--config-path <asset>`、`--keep-archives <n>`、`--skip-switch`、`--no-clean`、`--no-rollback`、`--no-symbol-check`、`--strict-symbol-check`（默认符号体检**只告警不阻断**）。

#### 1.1.4 产物结构与校验口径

输出目录 `../TapTapBuild/`（仓库外，即 `/Users/bianxueming/Unity/TapTapBuild/`）：

```text
TapTapBuild/
├── webgl/                    # Unity WebGL 原始产物（webgl.wasm / webgl.data / Build/* / StreamingAssets/AssetBundles/*）
│                             #   AB 资源由 XAssetResourceBuild.Prepare 在 DoExport 前构建并复制（见 §0.6）
├── minigame/                 # 转换后小游戏工程（game.js / game.json / project.config.json / unity-sdk / wasmcode / data-package …）
├── game.zip                  # 16.14MB：minigame/ 内容平铺在 zip 根，剔除符号文件，用于上传
├── game_wasm_split.zip       # 19.03MB：全量，含 webgl.wasm.symbols.unityweb，game.json 内 isWasmSplitSupport=true
├── build-manifest.json       # targetKey / appId / developerId / appVersion / outputDir / artifacts(sha256) / result
└── symbol-report.json        # Tools/wasm_symbol_check.py 的 R1 符号体检结果
```

opt1 后实测指标：`webgl.wasm` 46.50MB、最大 `wasm.br` **8.05MB**（< 10MB 强制分包红线，> 6MB 建议线）、`game.zip` 16.14MB（< 20MB mini_app 上传上限）、`game_wasm_split.zip` 19.02MB（< 20MB）。`game.json`：`deviceOrientation=portrait`、`productName=MyUnity`、`productVersion=0.1`、`convertToolVersion=2.0.22`。

`TapTapArtifactValidator.Validate` 硬校验（Errors 必须为 0）：两个 zip 存在、zip 根级 `game.json` + `game.js`、符号文件归属正确、`deviceOrientation` 与配置一致、`wasm.br` ≤ 10MB、`game.zip` ≤ 60MB、`appId`/`productVersion` 与 Profile 对账。`showStatusBar`/`networkTimeout` 缺失、`localhost`/`ws://`/`http://`/`wx.` 文本扫描记 NOTE / WARN（命中的是 Unity loader / emscripten / 微信兼容层自带文本）。

#### 1.1.5 上传与自测码

```bash
# 离线预检：zip 入口结构 + build-manifest.json 对账 + R1 符号门禁，不联网
./Tools/taptap_upload.sh --app-id 1224861 --dev-id 583342 --version 0.1.0 --preflight

# CLI 两阶段预演（无远端写入）
./Tools/taptap_upload.sh --app-id 1224861 --dev-id 583342 --version 0.1.0 --dry-run

# 真实上传 + 创建开发版本 + 生成自测二维码
./Tools/taptap_upload.sh --app-id 1224861 --dev-id 583342 --version 0.1.0 --yes
```

脚本链路：
1. `[1/4]` 校验 zip 根级 `game.json`/`game.js`；
2. `[1b/4]` 与 `build-manifest.json` 对账（sha256、字节数、`result==SUCCESS`、appId/版本）；
3. `[1c/4]` **R1 符号门禁**：优先现场重扫产物目录 `Tools/wasm_symbol_check.py`；无未压缩 `.wasm` 才回退读 `symbol-report.json` 并四重校验（无缺失 / `r1_resolved` 非 false / 扫描文件在当前包目录内 / 报告不早于 manifest）；有 wasm 却解析失败直接拒绝；
4. `[2/4]` `taptap-cli upload-mini-app-package <game.zip>` 得 `artifactId`/`taskId`；
5. `[3/4]` `package-management +create-mini-app-version` 用固定 `idempotency-key=taptap-miniapp-<version>-<artifactId>` 建开发版本并输出自测码 `<pkgDir>/self-test-<version>.png`；
6. `[4/4]` 读回 `packageId`，若 `submitted_readback_pending` 先用 `list-mini-app-packages` 复查，不要重复提交同一产物。

上传注意事项：CLI 分包固定关闭；真实上传用 `game.zip`（非 split 包）；上传路径必须在包体父目录内（脚本已 `cd`）；凭据 token/sign/code 禁入日志；绕过门禁需显式 `--skip-symbol-check` 或 `--skip-manifest-check`（均带告警）。设为资料页主包走 `taptap-cli app select-package`，不属于本脚本。

#### 1.1.6 已知门禁与踩坑（R1）

P0 未解：TapTap 插件 `TJExtDef.PerformBuild` 给 `emscriptenArgs` 加了 `-s ERROR_ON_UNDEFINED_SYMBOLS=0`，20+ 未定义符号在链接期放行，但运行时会变成报错桩。2026-12-28 用 `Tools/wasm_symbol_check.py` 扫出 **13 个缺失符号**：

`luaopen_lpeg` / `luaopen_mpack` / `luaopen_native` / `luaopen_pb` / `luaopen_pbnode` / `luaopen_rapidjson` / `luaopen_split` / `xluaL_loadfile` / `pbn_decode` / `pbn_global_clear` / `pbn_loadPbSchemeBinary` / `pbn_ud_parse` / `loadPbSchemeBinary`

其中网络层 `GameEntry.cs` 直接调用 `LuaDLL.Lua.pbn_decode`，**一收包就崩**。当前口径：先跳过补源码，由上传门禁兜住；包仍可出（归档/验证流水线），`taptap_upload.sh` 会拒绝上传。

解封步骤（按 `WebGLPlugins/README.md`）：从母工程补齐 `cutils / pbnode / protobuf / rapidjson / lpeg / mpack / split / native` 等 C 扩展源码至 `WebGLPlugins/` → 加入 `xlua_webgl.cpp` include → 每补一批重跑 `python3 Tools/wasm_symbol_check.py ../TapTapBuild` → 直到 `exit=0` → 重出包 → `--preflight` → `--dry-run` → `--yes`。

其它坑：批处理下 `selectedBuildTargetGroup` 可能停在 Standalone，构建器已显式查 `BuildTargetGroup.WebGL`；导出末尾可能抛 `ExitGUIException`，按产物校验结果判成功；插件副作用（WebGL 选项、TMP 字体、Sirenix meta、`link.xml`、`UnityConnectSettings.asset`、`Assets/TJ-WASM-SDK-V2/`）由编排脚本白名单还原或 `.gitignore` 忽略。

#### 1.1.7 实测记录

| 日期 | 结果 |
|---|---|
| 2026-12-25 | 占位 AppID `taptap_minigame_test` 首次出包成功；首检 1 硬错误（`wasm.br` 10.36MB > 10MB）；下午 opt1 关 `profilingFuncs` 降至 8.05MB，Errors:0 |
| 2026-12-28 | 正式 AppID `1224861` 经配置化 Runner 出包成功（13m18s，`game.zip` 16.14MB / `game_wasm_split.zip` 19.03MB / `wasm.br` 8.05MB，Errors:0 / Warnings:5）；`taptap_upload.sh --preflight` / `--dry-run` 通过；R1 符号体检扫出 13 缺失，上传侧硬门禁拦截，真实上传未执行 |

---

### 1.2 TapTap 平台游戏（`taptap_app`）

**状态**：❌ `ready=false`，仅完成配置建档与守卫，**尚不能出包**。
TapTap 平台游戏是**原生 Android / iOS 应用**（APK/AAB/IPA，走 TapTap 商店与 TapSDK 原生登录），与小游戏是**两个独立商店实体**，**禁止复用小游戏 AppID `1224861`**。

#### 1.2.1 当前建档与守卫

`BuildTargets.asset` 中 `taptap_app`：

| 字段 | 值 |
|---|---|
| `buildTargetName` / `packageSet` / `defineSymbols` | `Android+iOS` / `taptap_app`（无对应 manifest，编排脚本回退 `base` 并告警）/ `TAPTAP_APP` |
| `ready` / `blockers` | `false` / 「需另接 TapSDK Unity 插件、核实渠道 AppID、原生签名与渠道参数」 |
| `appId` / `developerId` / `appVersion` | 空 / 空 / `0.1.0` |
| `androidKeystoreName` / `androidKeyaliasName` / `iosTeamId` | 空 / 空 / 空 |
| `outputDir` / `uploadScript` | 空 / 空 |

Runner 已落的守卫：
- `ready=false` 直接拒绝构建并输出 `blockers`（`ValidateConfig(effective, true)`）；
- `ResolveStep` 未注册 `TapTapApp` 的 `IBuildStep`，形成双保险；
- `appId` 若与 `taptap_minigame.appId`（`1224861`）相同直接拒绝构建；
- `ValidateConfig` 对 `taptap_app` 的集合检查复用 `base` 规则（§4 承诺的「检查 TapSDK 存在」**尚未实现**）。

当前可执行的预检（预期非 0）：

```bash
# 外部编排：因无 Packages/minigame/manifest.taptap_app.json，会在切集合阶段报「缺少 manifest.taptap_app.json」并回滚集合
./Tools/build_platform.sh taptap_app --validate-only

# Unity 侧：输出 ready=false 的 blockers 并拒绝构建（不会启动构建）
"$UNITY" -batchmode -quit -projectPath "$PWD" \
  -executeMethod PlatformBuildRunner.BuildFromCommandLine \
  -buildTargetKey taptap_app -validateOnly \
  -logFile ../taptap_app-build.log
```

#### 1.2.2 出包前置清单（待完成）

| # | 前置项 | 落点 / 说明 |
|---|---|---|
| 1 | 接入 **TapSDK Unity 原生插件**（非 `com.taptap.minigame` 小游戏插件） | 期望新增 `manifest.taptap_app.json`（与 `base` 或平台插件集合隔离），并提供 `TAPTAP_APP` 宏下的原生登录/渠道初始化实现；插件入口与 `SDKManager` / `IPlatformNative` 分支待接 |
| 2 | 核实渠道 AppID 与开发者 ID | 用 `taptap-cli identity list-games` 查商店游戏实体，确认与 `1224861` 不同；填 `BuildTargets.asset` 的 `appId` / `developerId` |
| 3 | 原生包名与签名 | 填 `bundleId`、`androidKeystoreName`、`androidKeyaliasName`、`iosTeamId`；**keystore 密码、AppSecret 一律不进配置资产/日志**，由构建机环境变量或 CI secret 注入 |
| 4 | 实现 `IBuildStep`（如 `TapTapAppStep`）并在 `PlatformBuildRunner.ResolveStep` 注册 | 负责 Android/iOS `BuildPipeline.BuildPlayer`、TapSDK Gradle/Xcode 后处理、渠道参数注入、APK/AAB/IPA 产物校验 |
| 5 | 补齐 `BuildTargetConfig.Validate()` 的 `TapTapApp` 必填校验与 `outputDir` | 参照 `TapTapMiniGame` / `MiniGame4399` 的校验写法；`outputDir` 不得为空（归档安全守卫依赖） |
| 6 | 确认 `ready=true` | 前置 1~5 全部落地并 `-validateOnly` 通过后再改，不要手改 `ready` 绕过 |

#### 1.2.3 目标流程（规划，尚未落地）

以下为解封后的目标链路，**当前不可执行**：

1. 关闭 Unity，切到对应 Package 集合：`./Packages/minigame/switch_package_set.sh taptap_app --clean`（前提是先提供 `manifest.taptap_app.json`）；或通过 `build_platform.sh` 自动切换。
2. 配置 `BuildTargets.asset` 的 `appId`、`developerId`、`bundleId`、签名字段、`outputDir`（如 `../TapTapAppBuild`），注入签名密码环境变量。
3. 预检：`./Tools/build_platform.sh taptap_app --validate-only`。
4. 出包：
   ```bash
   ./Tools/build_platform.sh taptap_app --app-id <渠道AppID> --version <x.y.z>
   ```
   由 `PlatformBuildRunner` 应用 `TAPTAP_APP` 宏与 bundleId → `IBuildStep` 分别构建 Android（APK/AAB）与 iOS（IPA）→ 产物校验 → 写 `build-manifest.json` → 还原设置快照。
5. 上传：TapTap 原生包走开发者后台 / TapTap CLI 的游戏版本上传通道（**不复用小游戏 `Tools/taptap_upload.sh`**，该脚本只处理 `game.zip` 小游戏产物）；上传后先在 TapTap 客户端做渠道登录与自测。
6. 归档与回退沿用 §0.3；签名与渠道参数变更需重新打包并核对 manifest。

> 注意：`PlatformBuildRunner.ApplySettings` 对 `Android+iOS` 只把宏应用到 `BuildTargetGroup.Android`（`GetBuildTargetGroup` 见 `PlatformBuildRunner.cs`），iOS 侧宏应用与双端构建调度需在 `TapTapAppStep` 落地时一并补齐。

---

## 2. Windows 官方独立客户端（`windows_official`）

**状态**：🟢 构建链路已接入（配置档位 + Runner + `WindowsBuildStep` + 编排脚本 + 运行时受控降级），**尚未在 Windows 构建机实跑验证**（本轮未运行 Unity 批处理）。
**边界**：本档位只做「无第三方平台 SDK 的 Windows 原生独立客户端」。TapTap PC / Steam 等渠道版需另建档位与独立 Package 集合；TapTap 小游戏跑在 PC 浏览器仍是 `taptap_minigame`（WebGL），与本档位无关。

### 2.1 建档值

| 字段 | 值 |
|---|---|
| `buildTargetName` / `packageSet` / `defineSymbols` | `StandaloneWindows64` / `base` / 空（沿用 Standalone 组现有宏） |
| `runtimeKind` / `clientForm` / `distributionChannel` | `StandaloneWindows` / `Executable` / `Official` |
| `appId` / `developerId` / `appVersion` | 空 / 空 / `0.1.0` |
| `outputDir` / `uploadScript` | `../WindowsBuild` / 空（官方直发，Runner 不上传） |
| `ready` | `true`（真实出包前建议先跑 `-validate-only`） |

`Validate()` 强制：目标名 ∈ {`StandaloneWindows64`, `StandaloneWindows`}、`runtimeKind=StandaloneWindows`、`clientForm=Executable`、`distributionChannel=Official`、`packageSet=base`、`outputDir` 非空。

### 2.2 构建步骤（`WindowsBuildStep`）

1. 前置校验：`outputDir` 非空 → 目标可识别 → `BuildPipeline.IsBuildTargetSupported(Standalone, 目标)` → 对应架构的 XLua 原生插件存在（`Assets/Plugins/x86_64/xlua.dll` 或 `Assets/Plugins/x86/xlua.dll`）→ `EditorBuildSettings` 有启用场景。
2. 切换活动构建目标到 `StandaloneWindows64`（批处理下活动目标可能停在 WebGL/Android）。
3. **XAsset 资源构建（见 §0.6）**：`XAssetResourceBuild.Prepare(target)` → `XLuaMenu.LuaScripts2LuaTxt()` + `XLuaMenu.DataTable2LuaTxt()` 导出 Lua（Win64 走 luac 5.4 字节码；WebGL/Win32 自动改走 `CopyLuaScripts2LuaTxt` / `CopyDataTable2LuaTxt` 拷贝源码）→ `BuildScript.BuildBundles()` + `BuildScript.CopyToStreamingAssets()`，把当前平台 AB、Lua 资产与 `gameres`/`datatable` 清单打进 `Assets/StreamingAssets/AssetBundles`。
4. `BuildPipeline.BuildPlayer` 输出 `<outputDir>/<productName>.exe`。
5. 报告非 `Succeeded` → 直接失败并附 error/exception 摘要（**不生成空目录后继续归档**）。
6. 产物校验：主 `.exe` 存在且非 0 字节、`UnityPlayer.dll` 存在、`<name>_Data` 目录存在且非空、**`*_Data/Plugins/<arch>/xlua.dll` 存在且非 0 字节**、**`*_Data/StreamingAssets/AssetBundles` 存在且非空**、**首包清单含 Lua 入口脚本（`Common/Main.bytes`、`GameMain.bytes`）**。
7. manifest（`build-manifest.json`）记录：`buildTargetName` / `clientForm` + 产物条目（主 `.exe`、`UnityPlayer.dll` 的字节数与 sha256；`*_Data` 目录只记聚合字节数，sha256 记 `-`；目录内若另有 zip 一并记录）。

### 2.3 命令

```bash
# 预检（不构建）
./Tools/build_platform.sh WindowsOfficial --validate-only

# 干跑
./Tools/build_platform.sh WindowsOfficial --dry-run

# 真实出包（每次按 packageSet 切集合；--skip-switch 才跳过；产物在 ../WindowsBuild）
./Tools/build_platform.sh WindowsOfficial --version 0.1.0
```

编辑器入口：动态菜单 `Build/构建出包/8. Windows 官方独立客户端`（原硬编码的 `Build/Platform/5` 已在 §13.1 删除）。
菜单与脚本都经 `WindowsBuildStep`，出包前自动执行 §0.6 的 AB 资源构建与 StreamingAssets 复制，无需先手工跑 XASSET 菜单。
注意：平台包**未隔离**时，`packageSet=base` 意味着会**卸掉 `com.taptap.minigame`**（切集合需关闭 Unity），切回用 `bash Packages/minigame/switch_package_set.sh taptap`。
平台包已按宏隔离（`bash Tools/vendor_platform_package.sh taptap`）之后，Windows 出包**不再需要切集合**——包常驻工程但整包不编译不进包。

### 2.4 运行时能力（受控降级）

`PlatformStandalone`（`UNITY_STANDALONE`）当前能力矩阵：**登录 / 支付 / 账号 / 原生数据通道 = 不支持，权限 = 无需授权，广告 = UNSUPPORTED**（`MiniGameServices` 非 WebGL 不装配适配器）。

- `SignIn` → 回 `onSignInCallback{errorNo:"STANDALONE_UNSUPPORTED_LOGIN", isBind:false}`（走既有登录失败分支，不静默成功）。
- `SignOut` → 清本地登录态 + 回 `onSignOutCallback{code:"-2"}`（**不再抛 `NotImplementedException`**）。
- `Pay` → 回 `onPurchaseCallback{code:"-1", error:"STANDALONE_UNSUPPORTED_PAY"}`（**不再抛 `NotImplementedException`**）。
- `GetDataFromNative`：`PAY_CheckPayEnv=0`、`PM_getVersionCode=Application.version`、`STANDALONE_CAPS=<能力矩阵 JSON>`，其余键返回空串。
- `SendDataToNative`：按命令名只告警一次（打点/推送高频调用，避免刷屏）。

结论：**能编译、能出 EXE ≠ Windows 平台功能完整**。业务若依赖平台登录/支付，需先接渠道 SDK 或改走自有账号体系。

### 2.5 待办

- [x] 出包前自动构建并内置 XAsset AB 资源（`XAssetResourceBuild` + `WindowsBuildStep` / `TapTapMiniGameBuilder`，见 §0.6）。
- [x] XLua 原生插件入包：`Assets/Plugins/x86_64/xlua.dll.meta` 的 `Standalone: Win64` 设为 `CPU: AnyCPU`，产物校验 `xlua.dll`。
- [ ] Windows 构建机完整实跑：`-validateOnly` → 真实出包（含 AB 构建）→ 核对 exe/`*_Data/StreamingAssets/AssetBundles`/`xlua.dll`/manifest → 运行 `Player.log` 出现 `InitGame ok!`。
- [ ] 按 Standalone 目标重生成 XLuaGen（`Assets/Main/Scripts/XLuaGen/` 被 gitignore）。
- [x] 桌面 PlayerSettings（分辨率/全屏/窗口/后台运行/图标）按档位覆盖：`standaloneApplyPlayerSettings` 开关 + `SettingsSnapshot` / 切换基线同步扩展（见设计文档 §13.2）。
- [ ] 渠道版（TapTap PC / Steam）另建档位 + 独立集合 + 桌面平台适配器。

---

## 3. Android 官方包（`android_official`）

**状态**：🟢 **已实跑出包**（2026-12-30）：`AndroidOfficial` → `D:/Unity Projects/AndroidBuild/MyUnity.apk`（61,040,031 B，`build-manifest.json` `result=SUCCESS`，耗时 440.4s），架构 `arm64-v8a`、后端 `IL2CPP`、包名 `com.readygo.lm`、发布签名 `survival`；本机 Unity `2022.3.62f3c1` 已装 Android Build Support（NDK 23.1.7779620 / SDK 34.0.0 / OpenJDK / il2cpp 变体）。
**调试签名（仅测试）**：不想配置发布 keystore 密码时，显式加 `--allow-debug-signing`（编辑器：菜单 `Build/环境配置/4. 调试签名` 或档位面板勾选「调试签名」）；产物 `MyUnity-debug.apk`、manifest `signingMode=debug`，用 Unity 调试 keystore，**仅测试不可上架**；默认仍要求发布签名，绝不静默回落。
**边界**：本档位只做「无第三方平台 SDK 的 Android 官方原生 APK」。TapTap 平台游戏（`taptap_app`，Android+iOS 双端 + TapSDK）是另一档位，不能复用本档位；Android 小游戏仍是 WebGL 小游戏档位，与本档位无关。

### 3.1 建档值

| 字段 | 值 |
|---|---|
| `buildTargetName` / `packageSet` / `defineSymbols` | `Android` / `base` / 空（沿用 Android 组现有宏） |
| `runtimeKind` / `clientForm` / `distributionChannel` | `Android` / `APK` / `Official` |
| `appId` / `developerId` / `appVersion` | 空 / 空 / `0.1.0` |
| `bundleId` / `androidKeystoreName` / `androidKeyaliasName` | `com.readygo.lm` / `D:/Unity Projects/LastZ/readygo_lm.keystore`（仓库外绝对路径） / `survival` |
| `outputDir` / `uploadScript` | `../AndroidBuild` / 空（官方直发，Runner 不上传） |
| `ready` / `blockers` | `true` / 空 |

`Validate()` 强制：`buildTargetName=Android`、`runtimeKind=Android`、`clientForm=APK`、`distributionChannel=Official`、`packageSet=base`、`bundleId` 非空且为合法 Android 包名（至少两段、每段字母开头、只含字母/数字/下划线）、`outputDir` 非空。

**已满足的 `ready=true` 条件**：① `bundleId` = `com.readygo.lm`（非 `com.DefaultCompany.*`）；② keystore + alias 成对且文件存在（仓库外，不入库）；③ 构建机 Android Build Support 已安装（NDK 23.1.7779620 / SDK 34.0.0 / OpenJDK / il2cpp 变体）；④ 构建环境设置 `UNITY_ANDROID_KEYSTORE_PASS=123456` / `UNITY_ANDROID_KEYALIAS_PASS=123456`；⑤ 后端与架构 = `IL2CPP` + 仅 `ARM64`（`ProjectSettings.asset`：`scriptingBackend.Android=1`、`AndroidTargetArchitectures=2`、`AndroidMinSdkVersion=26`——AVPro Video 强制 API 26+）。

> **Lua 字节码版本**：Android 三 ABI 的 `libxlua.so` 已统一 Lua 5.3.4，`XLuaMenu` 按活动目标选 `Tools/LuaC/luac534.exe`（5.3.4）；`luac.exe`（5.4.6）只给 iOS/macOS/Linux 用。`XAssetResourceBuild.Prepare(Android)` 仍走 `LuaScripts2LuaTxt`/`DataTable2LuaTxt`，只是编译器按目标切换。

### 3.2 构建步骤（`AndroidBuildStep`）

1. 档位判定（只接受 `android_official`）→ Package 集合守卫（含未隔离平台 SDK 直接拒绝，给切 `base` / `vendor_platform_package.sh taptap` 两条出路）→ `outputDir` 非空 → `buildTargetName` 只接受 `Android`。
2. 构建支持：`BuildPipeline.IsBuildTargetSupported(BuildTargetGroup.Android, Android)` 缺失 → 报「未安装 Android Build Support 模块（含 Android SDK / NDK / OpenJDK）」。
3. 包名：非空 → 合法性 → 拒绝 `com.DefaultCompany.` 前缀 → `PlayerSettings.GetApplicationIdentifier(Android)` 必须等于配置 `bundleId`（防 `ApplySettings` 未生效）。
4. 签名：默认**发布签名**——`androidKeystoreName` / `androidKeyaliasName` 成对非空 → keystore 文件存在且非空 → `PlayerSettings.Android.useCustomKeystore` 为真 → 环境变量 `UNITY_ANDROID_KEYSTORE_PASS` / `UNITY_ANDROID_KEYALIAS_PASS` 均非空 → 把 keystore 绝对路径写进 `PlayerSettings.Android.keystoreName`（由 Runner 快照还原）；**绝不静默回落调试签名**。唯一例外：显式 opt-in 的**调试签名**（`context.AllowDebugSigning`，批处理 `-allowDebugSigning` / 编辑器菜单 `Build/环境配置/4. 调试签名` 或档位面板勾选）→ 跳过发布签名守卫、强制 `useCustomKeystore=false`，由 Unity 调试 keystore 签名，APK 名带 `-debug` 后缀、manifest 记 `signingMode=debug`，**仅测试不可上架**。
5. 脚本后端 × 架构 × XLua 插件：`Mono2x` 且含 `arm64-v8a` / `x86` → 报「Mono 只支持 ARMv7，需 IL2CPP 或只勾 ARMv7」；每个勾选 ABI 必须存在 `Assets/Plugins/Android/libs/<abi>/libxlua.so` 且非空。
6. 切活动构建目标到 `Android`。
7. **XAsset 资源构建（见 §0.6）**：`XAssetResourceBuild.Prepare(Android)` —— Android 走 Lua 5.3.4 字节码（`XLuaMenu.LuaScripts2LuaTxt` + `DataTable2LuaTxt`，`XLuaMenu` 按活动目标选 `Tools/LuaC/luac534.exe`）→ `BuildBundles()` → `CopyToStreamingAssets()`，AB 源目录 `AssetBundles/Android`。
8. 启用场景非空；`EditorUserBuildSettings.buildAppBundle` 为真则临时置 false（本档位只出 APK）。
9. `BuildPipeline.BuildPlayer` 输出 `<outputDir>/<productName>.apk`；报告非 `Succeeded` → 直接失败并附 error/exception 摘要。
10. 产物校验（`ZipArchive` 打开 APK）：每个 ABI 的 `lib/<abi>/libxlua.so` 存在且 >0；`assets/AssetBundles/` 下文件数 >0；该目录顶层非 `.version`/`.bundle` 条目文本经 `XAssetResourceBuild.FindMissingLuaAssetsInManifests` 校验含 Lua 入口脚本（`Common/Main.bytes`、`GameMain.bytes`）。
11. manifest（`build-manifest.json`）记录：`buildTargetName` / `clientForm=APK` + 产物条目（`*.apk` / `*.aab` / `*.zip`，文件名|字节数|sha256）。
12. `finally` 复位活动构建目标与 `buildAppBundle`。

### 3.3 命令

```bash
# 预检（不构建；当前 ready=true，应返回「成功（仅校验）」）
./Tools/build_platform.sh AndroidOfficial --validate-only --skip-switch --no-clean

# 干跑（打印切集合与 Unity 命令）
./Tools/build_platform.sh AndroidOfficial --dry-run

# 真实出包（已实跑通过；产物在 ../AndroidBuild/MyUnity.apk；密码走环境变量）
UNITY_ANDROID_KEYSTORE_PASS=123456 UNITY_ANDROID_KEYALIAS_PASS=123456 \
  ./Tools/build_platform.sh AndroidOfficial --skip-switch --no-clean --version 0.1.0

# 仅测试、不发布：显式调试签名（不要求发布 keystore / 密码环境变量；产物 ../AndroidBuild/MyUnity-debug.apk，manifest signingMode=debug）
./Tools/build_platform.sh AndroidOfficial --allow-debug-signing --skip-switch --no-clean
```

编辑器入口：`Build/切换平台/1. Android 官方包`、`Build/构建出包/1. Android 官方包`（未 `ready` 时构建项置灰）。
**仅测试不发布**：菜单 `Build/环境配置/4. 调试签名（仅测试，Android 官方包）` 勾选，或在 `Build/切换平台/9. 平台档位面板…` 勾选「调试签名」后点「构建」——等价于 `-allowDebugSigning`（`SessionState` 会话级：跨域重载存活，关闭/重启编辑器后回到关闭）；调试签名产物 `MyUnity-debug.apk`，`build-manifest.json` 记 `signingMode=debug`，**不可上架、不可覆盖安装发布包**（与发布包签名不同，需先卸载）；调试签名构建跳过产物归档，不会把 `AndroidBuild/` 里的发布 APK 挪走。不勾选时保持默认口径：必须发布 keystore + 环境变量，绝不静默回落。
注意：平台包**未隔离**时 `packageSet=base` 会卸掉 `com.taptap.minigame`（切集合需关闭 Unity），切回用 `bash Packages/minigame/switch_package_set.sh taptap`；平台包已按宏隔离后不再需要切集合。

### 3.4 运行时能力与风险

- `SDKManager.Initialize` 在 `#elif UNITY_ANDROID` 装配 `new PlatformAndroid("com.sdkmanager.SdkListener")`；`PlatformAndroid : AndroidJavaProxy, IPlatformNative` 依赖原生类 `com.sdkmanager.SdkListener`（**仓库内无 Java 源 / jar**），回调走 `SendDataToGame` → `GameEntry.Sdk.SendDataToGame`，`GetDataFromNative` 走 `currentActivity.Call<string>(...)`。
- **受控降级（2026-12-31 落地）**：APK 未注入原生 SDK 时（测试包），`AndroidJavaProxy` 构造抛 `ClassNotFoundException`——原实现无捕获，真机 `GameEntry.Init` 直接崩/黑屏（2026-12-31 Pixel 8 实测复现）。现装配点包 try/catch：缺类 → 装配 `PlatformAndroidStub`（新文件，口径对齐 `PlatformStandalone`）——启动门禁 `IsShowLogoOk` 放行（同时修复降级下 `Android?.Call` 的 NRE），`VersionCode` 空值兜底 "1"，登录/支付/原生数据一律显式失败回调，游戏流程可用。
- **测试包 / 正式包口径（`androidNativeSdk` 档位字段）**：
  - `false`（测试包，当前默认）：不做 dex 校验；运行时缺类自动降级（`PlatformAndroidStub`），登录/支付/广告不可用但游戏可进；
  - `true`（正式包）：`AndroidBuildStep.ValidateArtifacts` 校验 APK dex **必须含** `Lcom/sdkmanager/SdkListener;`（外部构建注入，缺失报错拦在出包阶段）；manifest `build-manifest.json` 记 `nativeSdk: full / stub`（调试签名一律记 stub）。
  - 对齐参考：`D:/Unity Projects/LastZ` 的 Android 包（测试/正式）全部经 `Tools/unity_build_script.py` → `GameKit.Editor.PublishTool.BuildAndroidDev/BuildAndroid` 导出 gradle 工程 → 外部 gradle `assembleDebug/assembleRelease` 构建，原生 SDK（`com.sdkmanager.*`）与渠道模块（`:common` 等）在 **gradle 层由外部注入**，Unity 工程内同样不含 SDK；测试/正式区分用 `FINAL_RELEASE` 宏 + `BuildOptions.Development` + `__LOG` 日志宏 + 测试包名（`com.im30.aps.debug`）。本工程把这个区分收进配置驱动的档位字段 `androidNativeSdk` + dex 门禁，语义等价。
- 与 Windows 的 `PlatformStandalone` 受控降级对照：Android 侧降级已落地（本节）；登录/支付/广告仍需补 `com.sdkmanager.SdkListener` 原生实现或自有账号体系才能在正式包可用。

### 3.5 待办

- [x] 本机 Android Build Support 已确认安装（NDK 23.1.7779620 / SDK 34.0.0 / OpenJDK / il2cpp 变体）。
- [x] 填 `bundleId=com.readygo.lm`、`androidKeystoreName=D:/Unity Projects/LastZ/readygo_lm.keystore`、`androidKeyaliasName=survival`；keystore 不入库，密码走环境变量；已翻 `ready=true`。
- [x] 架构 / 后端：`IL2CPP` + `ARM64`（`scriptingBackend.Android=1`、`AndroidTargetArchitectures=2`、`AndroidMinSdkVersion=26`）。
- [x] 实跑：`-validateOnly` → 真实出包（`Build Finished, Result: Success`）→ 核对 `../AndroidBuild/MyUnity.apk`（`lib/arm64-v8a/libxlua.so` 6,377,072 B、`libil2cpp.so`、`assets/AssetBundles` 116 项、Lua 5.3 字节码头）与 `build-manifest.json`（`result=SUCCESS`）；`aapt2` 包名 `com.readygo.lm`/`sdkVersion 26`/`targetSdk 35`，`apksigner` 证书 SHA-256 与 `survival` 指纹一致。
- [x] 真机安装冒烟（2026-12-31 Pixel 8，Android 16 / arm64）：`MyUnity-debug.apk` 安装 Success；启动崩在 `ClassNotFoundException: com.sdkmanager.SdkListener`（复测：主线程卡死黑屏）——即本节降级要解决的问题。
- [x] `PlatformAndroid` 受控降级：装配点 try/catch → `PlatformAndroidStub`（新文件）；`IsShowLogoOk` 修复降级 NRE 并放行；`VersionCode` 兜底 "1"。真机重验待重新出包安装。
- [x] 测试包 / 正式包区分：档位字段 `androidNativeSdk`（false=测试包 dex 不校验+运行时降级；true=正式包 dex 必须含 SdkListener）+ manifest `nativeSdk: full/stub`；打包配置编辑器可改。
- [ ] 运行时：补 `com.sdkmanager.SdkListener` 原生实现（或自有账号体系）——正式包登录/支付/广告可用性依赖它。
- [ ] AAB 出包（`buildAppBundle=true` 的独立档位或参数）暂未做。

---

## 4. 自有服务器纯 H5 网页（`webgl_h5`）

> 2026-12-31 接入。目标形态是可直接部署到自有静态服务器 / CDN 的**纯网页工程**（`index.html` + `Build/` + `StreamingAssets/AssetBundles`），
> 不含 `game.js` / `game.json`，不依赖 TapTap / 微信 / 抖音 / 4399 任何小游戏容器与 SDK。
> 与 TapTap / 微信 / 抖音 / 4399 四类 WebGL 小游戏档位**平级并存**：同属 WebGL 平台族，切平台与打包均互斥，
> 共享 `BuildTargetConfig.WebGLPlatformDefines` 与 `PlatformBuildRunner.ExclusivePlatformDefines` 同一份宏集合。

### 4.1 建档值（`BuildTargets.asset` / `BuildTargetCatalog`）

| 字段 | 值 |
|---|---|
| `targetKey` / `runtimeKind` | `WebGLH5` (9) / `WebGLH5` (21) |
| `clientForm` / `distributionChannel` | `WebPage` (4) / `Official` (0) |
| `buildTargetName` / `packageSet` | `WebGL` / `base` |
| `defineSymbols` | `WEBGL_H5` |
| `ready` / `outputDir` | `true` / `../H5Build` |

`Tools/platform_hooks/WebGLH5.py` 在切档位后只读复核 WebGL 组宏与产物目录（告警不回滚）。

### 4.2 构建步骤（`WebGLH5BuildStep`）

1. 输出目录守卫（拒绝空路径、工程根、`Assets` / `Packages` / `ProjectSettings` / `Library` / `Temp` / `Logs`）。
2. 活动目标必须是 `WebGL`，且本机安装 `WebGLSupport`（`PlaybackEngines/WebGLSupport`）。
3. 宏守卫：WebGL 组必须含 `WEBGL_H5`，且不含 `TAPTAP_MINIGAME` / `WECHAT_MINIGAME` / `DOUYIN_MINIGAME` / `MINIGAME_4399` / `MINIGAME` / `TAPTAP_APP`。
4. 平台包守卫：`PackageSetValidator.HasUnisolatedPlatformSdk()` 为真时拒绝（未隔离小游戏 SDK 无 `defineConstraints`，会被编进纯 H5 包）；校验 `Assets/Plugins/WebGL/xlua_webgl.cpp` 存在。
5. `XAssetResourceBuild.Prepare(BuildTarget.WebGL)`：导出 Lua 源码文本（`CopyLuaScripts2LuaTxt` / `CopyDataTable2LuaTxt`，与 WebGL 5.3.4 源码编译匹配）→ 构建 WebGL AB → 复制首包清单到 `StreamingAssets`。
6. `BuildPipeline.BuildPlayer` 输出到 `outputDir`（Unity 生成 `index.html` / `Build/` / `StreamingAssets/`）。
7. 产物校验：`index.html` 非空、`Build/` 含 `.wasm(.gz/.br)` + `.data(.gz/.br)` + `.js(.gz/.br)`、无 `game.js` / `game.json`、`StreamingAssets/AssetBundles` 首包清单含 `Main.bytes` / `GameMain.bytes`；随后按 `ClientForm.WebPage` 写 `build-manifest.json`。
8. 自动生成本机测试与部署辅助文件（按实际 `Build/` 压缩格式动态匹配 `gzip` / `br` / `none`）：`serve_h5.py`（自包含静态服务器，自动设置 `Content-Encoding`、`application/wasm` MIME、CORS 与 `must-revalidate`）、`start-local-server.bat`（Windows 双击即起服务并打开浏览器）、`start-local-server.sh`（macOS/Linux）、`nginx.conf.snippet` 与 `DEPLOY.md`（含 Nginx / Apache / IIS 配置片段）。

### 4.3 命令

```bash
# 切换并持久生效（含宏剔除与包集合切换）
bash Tools/switch_platform.sh webgl_h5 --open

# 仅预检（不真出包）
bash Tools/build_platform.sh webgl_h5 --validate-only

# 真实出 H5 网页包（输出到 ../H5Build，构建后自动跑 R1 wasm 符号体检）
bash Tools/build_platform.sh webgl_h5 --strict-symbol-check
```

简写 `h5` / `web` / `webgl` 由 `PlatformBuildRunner.ParseKey` 归一到 `WebGLH5`。

### 4.4 运行时能力与部署要求

- `SDKManager.Initialize` 在 `#elif UNITY_WEBGL && WEBGL_H5` 装配 `PlatformWebGLH5`（受控降级，口径与 `PlatformStandalone` / `PlatformAndroidStub` 一致）：无平台登录 / 支付 / 原生数据通道，不支持能力一律显式回失败回调（`WEBGL_H5_UNSUPPORTED_*` / `onSignOutCallback code=-2`），不静默成功；`GetDataFromNative("WEBGL_H5_CAPS")` 可读能力矩阵。
- `PlatformWebGL`（微信小游戏半成品，走 `wx_*`）守卫收窄为 `#if UNITY_WEBGL && !MINIGAME_4399 && !TAPTAP_MINIGAME && !WEBGL_H5`，纯 H5 绝不会落到它。
- `MiniGameServices` 在无小游戏宏时不装配广告适配器，`MG_AD_*` 回 `UNSUPPORTED`。
- 资源层：`VEngine.WebBundle`（`#if UNITY_WEBGL`）已用 `UnityWebRequestAssetBundle` 从 `StreamingAssets` HTTP URL / CDN 加载 AB，纯 H5 直接复用。
- **为什么不能双击 `index.html`**：Unity WebGL 运行时用 `fetch()` 下载 `Build/` 下的 data / wasm 与 AB，浏览器禁止 `file://` 页面读本地文件；预压缩产物还依赖 HTTP `Content-Encoding` 响应头。这是浏览器与 Unity WebGL 的通用硬限制，不是打包失败，必须经 HTTP(S) 静态服务器访问。
- **本机测试**：出包后双击产物目录里的 `start-local-server.bat`（或 `bash start-local-server.sh` / `python3 serve_h5.py`），自动打开 `http://127.0.0.1:8080/`；自包含 `serve_h5.py` 会从 `Build/` 后缀自动识别 `gzip` / `br` 并配齐响应头。
- **服务器部署**：`index.html` + `Build/` + `StreamingAssets/` + `TemplateData/` 整体上传到静态服务器 / CDN，客户端普通浏览器即可直接运行；按实际压缩格式配 `Content-Encoding: gzip` 或 `br`、`.wasm(.gz/.br)` 配 `application/wasm` MIME、允许 `StreamingAssets/AssetBundles` 跨域并返回 `Last-Modified`/`ETag`；可直接套用随包 `nginx.conf.snippet` 或 `DEPLOY.md` 中的 Apache / IIS 片段；网络层 WebSocket 需用 `wss://`。若目标服务器无法配 `Content-Encoding`，可在 PlayerSettings 将 WebGL Compression Format 设为 None 后重出包（体积变大但零配置）。

### 4.5 与小游戏并存边界 / 待办

- **平级互斥（切平台 + 打包）**：第 4~7 档（四类 WebGL 小游戏）与第 9 档 `webgl_h5` 是同一层级的 WebGL 平台族，不存在「H5 从属于小游戏」或「小游戏是 H5 特例」的关系。三道守卫共用 `BuildTargetConfig.WebGLPlatformDefines`：
  1. 配置层 `BuildTargetConfig.Validate()`：每档只允许自己的平台专属宏（小游戏另带 `MINIGAME`），混入其它 WebGL 平台宏直接判错；
  2. 切平台 `PlatformSwitcher.SwitchTo` → `ApplySettings`：按 `ExclusivePlatformDefines` 剔除其余平台宏并写入本档位宏与包集合；
  3. 打包 `PlatformBuildRunner.EnsureBuildableNow` + `WebGLH5BuildStep`：拒绝目标组残留任何其它平台宏，且必须重编译生效后才允许出包（同时通过 `ValidateConfig` 校验包集合与平台包宏隔离）。
- 2026-12-31 实跑出包成功：`[PlatformBuildRunner] 成功 key=WebGLH5 packageSet=base`，产物 `../H5Build`（`result=SUCCESS`，耗时 151.8s），自动附带 `serve_h5.py` / `start-local-server.bat(.sh)` / `nginx.conf.snippet` / `DEPLOY.md`。本机 HTTP 预览响应头已核验；客户端实机启动、AB 加载与 WebSocket 连接仍需在目标服务器/CDN 上做冒烟。
- 环境提示：若从带 `NODE_OPTIONS` 注入的终端启动 Unity 批处理，Unity WebGL 内置的旧版 Node 会因 `--require` 注入的新语法 shim 报 `SyntaxError: Unexpected token '.'`；执行前用 `NODE_OPTIONS= bash Tools/build_platform.sh webgl_h5 ...` 清空即可。
- [ ] 若要在自有 H5 上提供账号/支付/广告，应另建独立平台实现与档位，不要把小游戏能力混入 `PlatformWebGLH5`。

---

## 后续补充

按平台逐节追加：微信小游戏（`wechat_minigame`）→ 抖音小游戏（`douyin_minigame`）→ 4399 小游戏（`minigame_4399`）→ iOS 官包（`ios_official`）。

相关文档：
- `Docs/platform_build_config_design.md`：配置驱动打包设计与风险回退（9 档位；Windows 见 §9，Android 见 §16）
- `Docs/minigame_progress.md`：多平台进度台账（实时状态以此为准）
- `Docs/taptap_implementation_plan.md` / `Docs/taptap_export_report.md`：TapTap 小游戏实现计划与导出实跑报告
- `Packages/minigame/README.md`：Package 集合与切换方式

### 0.3 档位配置项落地范围（2026-12-29 补齐）

切换（持久）与构建（临时 + 快照还原）共用 `PlatformBuildRunner.ApplySettings`，落地范围：

| 配置字段 | 落到哪里 | 备注 |
|---|---|---|
| `defineSymbols` + 注册表平台包符号 | 目标 `BuildTargetGroup` 宏 | 互斥宏（其它档位）会被剔除 |
| `bundleId` / `productName` / `appVersion` | `PlayerSettings` identifier / productName / **bundleVersion** | `appVersion` 此前只进 manifest，现已写进 PlayerSettings |
| `orientation` | `PlayerSettings.defaultInterfaceOrientation` | 仅 Android / iOS 档位（0=竖屏 / 1=横屏） |
| `iosTeamId` | `PlayerSettings.iOS.appleDeveloperTeamID` | 留空 = 不改 |
| `androidKeystoreName` / `androidKeyaliasName` | `PlayerSettings.Android.keystoreName` / `keyaliasName` + 打开 `useCustomKeystore` | 留空 = 不改；**密码不在配置资产里**，构建时从环境变量 `UNITY_ANDROID_KEYSTORE_PASS` / `UNITY_ANDROID_KEYALIAS_PASS` 读，切换路径不写密码；仅测试可显式 `-allowDebugSigning` / 编辑器「调试签名」开关（清空 keystore/alias、`useCustomKeystore=false`、不读密码，产物 `-debug` 后缀 + manifest `signingMode=debug`，仅测试不可上架） |
| `standalone*`（分辨率 / 全屏 / 窗口 / 后台 / 图标） | 桌面 `PlayerSettings` | 由 `standaloneApplyPlayerSettings` 总开关控制 |

- **构建前置门禁**：菜单「构建」与 `BuildFromCommandLine` 都要求宏 / 活动目标**已经**就位且编辑器不在编译中，
  否则直接拒绝并提示先「切换到该档位」。原因：`ApplySettings` 写宏后 Unity 不会同步重编译，平台程序集还是旧的。
- **可还原**：切换前状态记在 `Library/PlatformSwitch/baseline.json`（含桌面与原生字段，**不含密码**），菜单 `Build/环境配置/1. 还原 ProjectSettings 基线` 还原。

### 0.6 AB 资源与程序包的一体化构建链路（Windows / TapTap 共用）

**为什么必须接入**：本工程所有 prefab / UI / Lua / DataTable 都由 XAsset（VEngine）从 `gameres`、`datatable` 两张清单对应的 AssetBundle 加载，首包资源列表写在 `Assets/Resources/PlayerSettings.asset` 的 `assets` 字段。此前 Build 链路只执行 `BuildPipeline.BuildPlayer` / `TapTapConvertCore.DoExport`，XAsset 的 `PlayerBuildProcessor.OnPreprocessBuild` 中复制资源的代码被注释，且 `OnPostprocessBuild` 会在 Player 构建后删除 `Assets/StreamingAssets/AssetBundles`。结果是构建报告 `SUCCESS` 但包内无资源，运行时报 `#XAsset# FileNotFoundException Assets/Main/Prefabs/UnityGameFramework/GameFramework2D.prefab` → `GameEntry.InitUIContainer()` 空引用，**启动黑屏**。

**统一桥接**：`Assets/Editor/PlatformBuild/XAssetResourceBuild.cs` 的 `Prepare(BuildTarget)` 在出包前执行以下步骤并校验产物：

1. `XLuaMenu.LuaScripts2LuaTxt()` + `XLuaMenu.DataTable2LuaTxt()` —— 把 `Assets/Main/LuaScripts/**.lua`、`Assets/Main/DataTable/Lua/**.lua` 导出为 `Assets/Main/LuaTxt/**.bytes`、`Assets/Main/DataTable/LuaTxt/**.bytes`（接口名、调用顺序对齐参考项目 LastZ 的 `PublishTool.BuildAB`：GameRes 清单 → `LuaScripts2LuaTxt`，DataTable 清单 → `DataTable2LuaTxt`）。**XLua 运行时不读 `.lua` 源文件**：`XLuaManager.CustomLoader` 走 `GameEntry.Resource` 加载 `Assets/Main/LuaTxt/` 下的 `.bytes`，清单里没有这些条目时启动即 `module 'Common.Main' not found` 并退出（表现为蓝屏/黑屏，无任何 Lua 日志）。
   - **平台字节码策略**：`Tools/LuaC/` 下有两个编译器 —— `luac.exe`（Lua 5.4.6，给 iOS/macOS/Linux 等运行时 xlua 仍为 5.4 的目标）与 `luac534.exe`（Lua 5.3.4，给已统一 5.3.4 的 Android/Win64/WSA）。`XLuaMenu.RuntimeLuaVersionForTarget(activeBuildTarget)` 按活动目标选编译器（`5.4` → `luac.exe`，其余 → `luac534.exe`），字节码头必须与目标平台 `libxlua` 的 Lua 版本一致，否则运行时 `luaL_loadbuffer` 报 `version mismatch in precompiled chunk`。`WebGL` 与 `StandaloneWindows`（32 位）仍走 `XLuaMenu.CopyLuaScripts2LuaTxt()` / `XLuaMenu.CopyDataTable2LuaTxt()` 原样拷贝源码文本为 `.bytes`（`xluaL_loadbuffer` 直接解析源码，与 luac 版本无关）。`luac534.exe` 与 `luac.exe` 一样是本地构建产物（被全局 `*.exe` 忽略、不入库），源码来自 `C:/Users/a/Documents/LastZ/xlua_build_work/compat/build_xlua_with_libs-git/build/lua-5.3.4/src`，用 MSVC 编 `luac.c` + 除 `lua.c` 外的全部核心 `.c` 链接即可（输出 `Lua 5.3.4`）。`CopyDataTable2LuaTxt` 即参考项目非 `FINAL_RELEASE` 时 DataTable 走的那条路。
   - 导出后校验 `Assets/Main/LuaTxt/Common/Main.bytes`、`Assets/Main/LuaTxt/GameMain.bytes` 存在且非空；缺 `Tools/LuaC/luac.exe`（仅字节码平台需要）直接报错。
2. `VEngine.Editor.BuildScript.BuildBundles()` —— 按 `Settings.GetDefaultSettings().manifests`（`GameRes`、`DataTable`）构建当前活动目标对应的 AB 到 `AssetBundles/<Platform>`，并生成版本文件；
3. `VEngine.Editor.BuildScript.CopyToStreamingAssets()` —— 把 `AssetBundles/<Platform>` 的 bundle 与清单/版本文件复制到 `Assets/StreamingAssets/AssetBundles`，并写入 `Assets/Resources/PlayerSettings.asset` 首包清单；
4. 校验 `AssetBundles/<Platform>` 非空、每个 manifest 名称与版本文件都在 `Assets/StreamingAssets/AssetBundles` 中；**并解析首包清单文本，确认 `Assets/Main/LuaTxt/Common/Main.bytes`、`Assets/Main/LuaTxt/GameMain.bytes` 确实登记在 `[Assets]` 中**（`XAssetResourceBuild.FindMissingLuaAssets`）；活动目标与出包目标不一致时直接拒绝（防止复制错平台的 bundle）。

**Lua 分组登记（缺失则清单采不到任何 Lua）**：`Assets/Editor/VEngine/Data/Groups/GameRes/LuaScript.asset` 采用参考项目 LastZ `GameRes/LUAScript` 的方案 —— `bundleMode: 0`（`PackTogether`），`assets` 为 9 条带 `label` 的条目（`L_Base`: `Common`/`Framework`/`Util`；`L_Global`: `Global` 与 `GameMain.bytes`；`L_Data`: `DataCenter`；`L_Loading`: `Loading`；`L_Net`: `Net`；`L_UI`: `UI`，`label` 是分包单位，同 label 的多条资产由 `CreateBundles` 合并进同一个 bundle）。构建时按 label 打包为 `l_base_all_<md5>.bundle`、`l_global_all_<md5>.bundle`、`l_data_all_<md5>.bundle`、`l_loading_all_<md5>.bundle`、`l_net_all_<md5>.bundle`、`l_ui_all_<md5>.bundle`（`DataTable/Config.asset` 已登记 `Assets/Main/DataTable/LuaTxt`，`PackByEntry`，导出后自动收集为 `datatable_config_luatxt_<md5>.bundle`）。注意：`LuaScript.asset` 里的条目路径在磁盘上不存在时（`LuaTxt` 尚未导出），`CollectAssets` 会把它从分组里移除，所以**必须经 `Prepare`（先导出再构建）**，不要绕过 `Prepare` 直接跑 `XASSET/构建本地ABMode环境` 并保存设置。

**调用点（菜单、渠道工具、脚本全覆盖，只构建一次）**：

| 入口 | 路径 | 资源构建调用点 |
|---|---|---|
| 动态菜单 `Build/构建出包/8. Windows 官方独立客户端` | `PlatformBuildRunner.BuildByKey` → `WindowsBuildStep` | `WindowsBuildStep.ExecuteCore`（BuildPlayer 前，目标 `StandaloneWindows64`/`StandaloneWindows`） |
| `./Tools/build_platform.sh WindowsOfficial` | `BuildFromCommandLine` → `WindowsBuildStep` | 同上 |
| 动态菜单 `Build/构建出包/1. Android 官方包` | `PlatformBuildRunner.BuildByKey` → `AndroidBuildStep` | `AndroidBuildStep.ExecuteCore`（BuildPlayer 前，目标 `Android`） |
| `./Tools/build_platform.sh AndroidOfficial` | `BuildFromCommandLine` → `AndroidBuildStep` | 同上 |
| 动态菜单 `Build/构建出包/6. TapTap 小游戏` | `PlatformBuildRunner.BuildByKey` → `TapTapMiniGameStep` | `TapTapMiniGameBuilder.Build`（DoExport 前，目标 `WebGL`） |
| `Build/渠道工具/TapTap/2. 构建并导出（生成 game.zip）` / `BuildAll` | `TapTapMiniGameBuilder.MenuBuild` / `BuildAll` | 同上 |
| `./Tools/build_platform.sh taptap_minigame` | `BuildFromCommandLine` → `TapTapMiniGameStep` | 同上 |

**目录映射**：`EditorUserBuildSettings.activeBuildTarget` → `VEngine.Editor.EditorUtility.PlatformBuildPath` = `AssetBundles/{Windows|WebGL|OSX|Android|iOS}` → `Assets/StreamingAssets/AssetBundles` → 产物 `*_Data/StreamingAssets/AssetBundles`（Windows）、`webgl/StreamingAssets/AssetBundles`（TapTap WebGL）或 APK 内 `assets/AssetBundles`（Android）。

**产物校验**：`WindowsBuildStep.ValidateArtifacts` 同时校验 `*_Data/Plugins/x86_64/xlua.dll`（非 0 字节，源 `Assets/Plugins/x86_64/xlua.dll.meta` 的 `Standalone: Win64` 必须为 `CPU: AnyCPU` 并 Reimport）、`*_Data/StreamingAssets/AssetBundles` 非空、**且该目录清单文本含 Lua 入口脚本**（`XAssetResourceBuild.FindMissingLuaAssets` 核对 `Assets/Main/LuaTxt/Common/Main.bytes`、`GameMain.bytes`）；`AndroidBuildStep.ValidateArtifacts` 以 `ZipArchive` 打开 APK 校验 `lib/<abi>/libxlua.so`、`assets/AssetBundles` 非空且其清单文本含 Lua 入口脚本（`XAssetResourceBuild.FindMissingLuaAssetsInManifests`）；任一缺失直接判定构建失败，不再出现「SUCCESS 但黑屏/蓝屏」。

**副作用与手工备用**：`PlayerBuildProcessor.OnPostprocessBuild` 会在 Player 构建后清理工程内的 `Assets/StreamingAssets/AssetBundles` 副本（不影响已产出包），`build_platform.sh` 白名单自动还原 `PlayerSettings.asset` / `AssetBundles` / `VEngine/Data/Groups` / `LuaTxt` 相关脏文件；因此**每次重新打 Player 包都会自动重新生成资源，无需手工跑 XASSET 菜单**。若要手工执行，顺序为 `XASSET/构建本地LuaTxt`（必需；菜单 `XLuaMenu.Lua2Txt()` 走 `LuaScripts2LuaTxt` + `DataTable2LuaTxt`，依赖 按活动目标选 `luac534.exe`（5.3.4）或 `luac.exe`（5.4）做字节码；WebGL/Win32 不能手工走该菜单，需用 `XLuaMenu.CopyLuaScripts2LuaTxt` / `CopyDataTable2LuaTxt` 导出源码，脚本/菜单出包时由 `Prepare` 按目标平台自动分流）→ `XASSET/构建本地ABMode环境` → `XASSET/Build/Copy To StreamingAssets` → 出包。`Tools/LuaC/luac.exe` 与 `luac534.exe` 均被全局 gitignore（`*.exe`）排除，换机构建机需从已构建机拷贝或按 §0.6 的说明重新编译放置。

**验证口径**：运行 `Player.log` 应出现 `container not null.`、`InitGame ok!`、`GameMain start.......`，且无 `DllNotFoundException: xlua`、`#XAsset# FileNotFoundException`、`module 'Common.Main' not found`、`module 'GameMain' not found`。
