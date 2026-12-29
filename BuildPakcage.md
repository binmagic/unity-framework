# 全平台打包流程

> 记录本工程所有平台的出包、校验、归档与上传流程。
> 更新口径：2026-12-28，依据 `BuildTargets.asset`、`PlatformBuildRunner.cs`、`Tools/build_platform.sh`、`Tools/taptap_upload.sh` 与 `Docs/minigame_progress.md` 实跑记录。
> 工程：Unity `2022.3.62f3c1` / URP 14.0.12 / C# + Lua（XLua），工作区根目录记为 `<ROOT>`。

## 平台总览

| 平台 | 档位 `targetKey` | 形态 | `packageSet` | `ready` | 本文状态 |
|---|---|---|---|---|---|
| TapTap 小游戏 | `taptap_minigame` | WebGL 小游戏 | `taptap` | ✅ true | **§1.1 已落地，可出包** |
| TapTap 平台游戏 | `taptap_app` | Android / iOS 原生包 | `taptap_app`（回退 `base`） | ❌ false | **§1.2 未就绪，仅建档 + 目标流程** |
| 微信小游戏 | `wechat_minigame` | WebGL 小游戏 | `wechat` | ❌ false | 待补 |
| 抖音小游戏 | `douyin_minigame` | WebGL 小游戏 | `douyin` | ❌ false | 待补 |
| 4399 小游戏 | `minigame_4399` | WebGL 小游戏 | `4399` | ❌ false | 待补 |
| Android 官包 | `android_official` | 原生 APK/AAB | `base` | ❌ false | 待补 |
| iOS 官包 | `ios_official` | 原生 IPA | `base` | ❌ false | 待补 |
| Windows 官方独立客户端 | `windows_official` | 原生 `.exe` + `*_Data` | `base` | ✅ true | **§2 已接入构建链路，待 Windows 构建机实跑** |

---

## 0. 通用约定（所有平台）

### 0.1 单一配置源与流水线

- 唯一配置源：`Assets/Editor/PlatformBuild/BuildTargets.asset`（当前 8 档位），由 `BuildTargetCatalog.cs` 生成/读取；`BuildTargetConfig.cs` 定义枚举与字段校验。新增平台 = 配置资产加一条 + `ResolveStep` 注册一个 `IBuildStep`，档位数量不写死。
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
- 菜单入口：`Build/Platform/1. 校验全部档位配置`、`2. 生成/刷新 BuildTargets.asset`、`3. 按配置构建 Default 档位（Windows）`、`4. 仅归档上一版产物`、`5. 构建 Windows 官方独立客户端（WindowsOfficial）`。

### 0.2 外部编排与 Package 集合

- 外部入口：`Tools/build_platform.sh <targetKey> [选项]`，配置查询由 `Tools/build_targets_query.py` 从 `BuildTargets.asset` 实时读取。
- **平台包按宏隔离后，Package 集合「能不切就不切」**：平台包以 embedded 形式常驻 `Packages/<upmName>`，包内 asmdef / 托管 dll 带 `defineConstraints=<symbol>`，符号只在对应目标组存在时才编译。判据来自注册表 `Assets/Editor/PlatformBuild/PlatformPackages.json`（`Tools/platform_packages_query.py`）：
  - 当前 manifest 里没有「未隔离」的平台 SDK，且档位需要的平台包已落地并打好补丁 ⇒ **不切集合，直接出包**（省掉一次重解析 / `Library` 重建）。
  - 否则退回老的「按 `packageSet` 切集合」兜底路径。`--force-switch` 强制切集合，`--skip-switch` 完全不切（两者互斥）。
- 因 `com.qq.weixin.minigame` 与 `com.taptap.minigame` 互斥，**每个档位起独立 Unity 进程**；需要切集合时脚本调 `Packages/minigame/switch_package_set.sh <set> [--clean]`，同集合时跳过。
  - 切换必须在 **Unity 关闭** 时进行；`--clean` 会删 `Library/`，首次重解析耗时较长。
  - 切换失败或构建失败时自动 `rollback_set()` 切回原集合（不带 `--clean`）；`--no-rollback` 可关闭。
  - 集合清单见 `Packages/minigame/README.md`；`manifest.taptap.json` 锁 `com.taptap.minigame #2.0.22`。
- `UNITY_EDITOR_PATH` 可指定 Unity 可执行文件；未设时依次尝试 macOS Hub 路径与 Windows Hub 路径（`/c/Program Files/Unity/Hub/Editor/<ProjectVersion.txt 版本>/Editor/Unity.exe`）。Windows 档位需在 Windows 构建机的 Git Bash 下执行。
- 构建日志写到 `<仓库上级目录>/<targetKey>-build.log`。
- 构建副作用白名单自动还原（`ProjectSettings/ProjectSettings.asset`、`UnityConnectSettings.asset`、`MiniGameConfig.asset`、TMP `Assets/Main/Fonts/* SDF.asset`、Sirenix `*.dll.meta`、`Assets/XLuaGen/link.xml`）；白名单外新增脏文件会打印告警需人工核对。构建前已脏的路径一律不动。
- R1 wasm 符号体检（`Tools/wasm_symbol_check.py`）**只对 `buildTargetName == WebGL` 的档位执行**；Windows 等原生产物不含 wasm，脚本会自动跳过。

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
# 权威校验在 Unity 内：菜单 Build/Platform Package/1. 校验全部平台包隔离
```

- **落地包不入库**（`.gitignore` 忽略 `/Packages/com.taptap.minigame/`，39MB + node_modules 25MB）。
  每人本地跑一次 `Tools/ci_bootstrap.sh`；**CI 在「检出代码」之后、「Unity 出包」之前加这一步**。
  `Packages/packages-lock.json` 保持 git 源，不要提交 embedded 记录（否则别人检出后 lock 指向不存在的目录）。
- 脚本幂等：已落地且校验通过的包会跳过，不重复跑 Unity 批处理。
- 包没落地时不会静默出错：`light-check` / `Verify` 如实报「未落地」，编排脚本自动退回老的「切 Package 集合」兜底路径。

- 注册表 `Assets/Editor/PlatformBuild/PlatformPackages.json` 是唯一事实源；接微信/抖音时**只加一条记录**，代码侧不用新增守卫。
- **构建前硬门禁**：`PlatformBuildRunner.ValidateConfig` 会跑 `PlatformPackageIsolation.VerifyForPackageSet(packageSet)`；SDK 升级后新增的 asmdef/dll 漏了约束会在构建前报错，而不是等到编译失败。
- **包尚未落地时**（当前状态）：`light-check` / `Verify` 会如实报「未以 embedded 形式落地」，编排脚本自动走老的切集合路径——不会出现「以为隔离了其实没隔离」的静默错误。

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

# 只看将要执行什么，不改文件、不启动 Unity
./Tools/switch_platform.sh WindowsOfficial --dry-run

# 强制走切集合路径（平台包已隔离时默认不切）
./Tools/switch_platform.sh WindowsOfficial --force-switch
```

- 脚本会跑 Unity 批处理 `PlatformSwitcher.SwitchFromCommandLine`，**与编辑器菜单/面板走同一个 `SwitchTo`**：切活动构建目标 + 持久应用该档位的宏 / bundleId / productName + 落地平台专属配置。所以**脚本切换与菜单切换效果一致**。
- 平台包已隔离时**不切集合**；未隔离时才调 `Packages/minigame/switch_package_set.sh` 切集合（需关闭 Unity）。
- **不要用 Unity Hub 直接打开工程**：Hub 不带 `-buildTarget`，工程会停在上一次的目标上。

**编辑器内：动态菜单与档位面板**

| 入口 | 说明 |
|---|---|
| `Build/Platform/切换到/<n>. <档位名>` | 按 `BuildTargets.asset` 动态生成（8 个档位全部有），切完工程就停在该档位状态 |
| `Build/Platform/构建/<n>. <档位名>` | 同上；未就绪（`ready=false`）的档位自动置灰 |
| `Build/Platform/8. 平台档位面板…` | 面板版：显示当前档位 / 活动目标 / 集合 / 平台包隔离状态，每行「切换」「构建」按钮 + blockers；动态菜单反射失败时的降级出口 |
| `Build/Platform/9. 还原 ProjectSettings 基线` | 切回第一次切换前的宏 / bundleId / productName / TapTap 插件配置（活动构建目标不还原） |

- 档位增删改**不需要改代码**：菜单与面板都从 `BuildTargets.asset` 读。
- 「切换」是**持久**的（切完工程停在该平台），「构建」是**临时**的（`ApplySettings` + `finally` 快照还原，不污染工程）；两者共用同一份 `ApplySettings`。
- 切换会持久改 `ProjectSettings/ProjectSettings.asset`（宏 / bundleId / productName）→ **提交前用菜单 9 还原基线**，或确认这就是要入库的状态。
- 旧的 `Build/Platform/6、7`（只切活动构建目标）保留，仍可用于「只想换目标、不动宏」的场景。
- `WindowsBuildStep` 在构建结束（无论成败）会把活动目标**复位**成构建前的目标，避免外部脚本回滚集合后编辑器停在 Standalone。
- **默认档位是 Windows**（`BuildTargetCatalog.DefaultKey = WindowsOfficial`）：工程默认停在无第三方平台 SDK 的 Windows 原生包。
  菜单 `Build/Platform/0. 切回默认档位（Windows）`；`Tools/switch_platform.sh` 不传 targetKey 时切默认档位
  （档位名由查询器 `default-key` 从 C# 读，脚本侧不硬编码）。

**切完平台后自动执行该平台的脚本（钩子）**

- 约定 `Tools/platform_hooks/<TargetKey>.py`，也可用档位配置 `postSwitchScript` 覆盖（相对工程根）；扩展名优先级 `.py` > `.sh` > `.ps1` > `.bat/.cmd`。
- 挂载在 `PlatformSwitcher.SwitchTo` 末尾 —— **菜单、面板、`Tools/switch_platform.sh` 走同一个 `SwitchTo`**，脚本切换与菜单切换的钩子行为一致。
- 钩子只做该平台特有的收尾，**不改活动构建目标与宏**；非零退出 / 超时（120s）/ 找不到解释器都只告警不回滚（切换已完成）。
- 上下文走环境变量：`PLATFORM_HOOK_KEY` / `PLATFORM_HOOK_BUILD_TARGET` / `PLATFORM_HOOK_PACKAGE_SET` /
  `PLATFORM_HOOK_PROJECT_ROOT` / `PLATFORM_HOOK_OUTPUT_DIR` / `PLATFORM_HOOK_APP_ID` / `PLATFORM_HOOK_UNITY_BATCH`。
- 示例：`Tools/platform_hooks/WindowsOfficial.py`（复核 Standalone 目标、Standalone 组宏无小游戏符号泄漏、打印产物目录）。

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

1. `Build > Package Set > Validate Current Set` 确认集合为 `taptap`。
2. `Build > TapTap/1. 校验（集合 + 宏 + 配置）` 校验插件与宏 `TAPTAP_MINIGAME;MINIGAME`。
3. `Build > TapTap/2. 构建并导出（生成 game.zip）` 调插件 `TapTapConvertCore.DoExport`，自动写入 `MiniGameConfig.asset`（内存 Profile 由 `BuildTargetConfig.ToTapTapBuildInfo()` 映射）并执行产物校验。
4. `Build > TapTap/3. 校验产物...` 可单独复检产物目录。
5. 或使用配置驱动菜单 `Build/Platform/切换到/6. TapTap 小游戏` 后再 `Build/Platform/构建/6. TapTap 小游戏`（Default 档位现在是 Windows，菜单 3 构建的是 Windows）。

> 旧兼容入口 `TapTapMiniGameBuilder.BuildAll` 支持 `-tapTapDst/-tapTapAppId/-tapTapCdn` 内存覆盖（不落盘）；正式流水线以 `BuildTargets.asset` 为单一事实源。

#### 1.1.3 命令行标准流程（推荐）

```bash
cd /Users/bianxueming/Unity/unity-framework

# 1) 只校验配置/集合/宏/插件（不构建、不跑符号体检）
./Tools/build_platform.sh taptap_minigame --validate-only

# 2) 干跑：打印将执行的切包与 Unity 命令
./Tools/build_platform.sh taptap_minigame --app-id 1224861 --version 0.1.0 --dry-run

# 3) 真实出包（约 13~15 分钟；自动切到 taptap 集合、构建、归档上一版、R1 符号体检）
./Tools/build_platform.sh taptap_minigame --app-id 1224861 --version 0.1.0

# 4) 查看体检结论
cat ../TapTapBuild/symbol-report.json
```

常用开关：`--output-dir <dir>`、`--config-path <asset>`、`--keep-archives <n>`、`--skip-switch`、`--no-clean`、`--no-rollback`、`--no-symbol-check`、`--strict-symbol-check`（默认符号体检**只告警不阻断**）。

#### 1.1.4 产物结构与校验口径

输出目录 `../TapTapBuild/`（仓库外，即 `/Users/bianxueming/Unity/TapTapBuild/`）：

```text
TapTapBuild/
├── webgl/                    # Unity WebGL 原始产物（webgl.wasm / webgl.data / Build/*）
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
3. `BuildPipeline.BuildPlayer` 输出 `<outputDir>/<productName>.exe`。
4. 报告非 `Succeeded` → 直接失败并附 error/exception 摘要（**不生成空目录后继续归档**）。
5. 产物校验：主 `.exe` 存在且非 0 字节、`UnityPlayer.dll` 存在、`<name>_Data` 目录存在且非空。
6. manifest（`build-manifest.json`）记录：`buildTargetName` / `clientForm` + 产物条目（主 `.exe`、`UnityPlayer.dll` 的字节数与 sha256；`*_Data` 目录只记聚合字节数，sha256 记 `-`；目录内若另有 zip 一并记录）。

### 2.3 命令

```bash
# 预检（不构建）
./Tools/build_platform.sh WindowsOfficial --validate-only

# 干跑
./Tools/build_platform.sh WindowsOfficial --dry-run

# 真实出包（平台包已隔离时不切集合；未隔离则自动切到 base 集合 + 独立 Unity 进程；产物在 ../WindowsBuild）
./Tools/build_platform.sh WindowsOfficial --version 0.1.0
```

编辑器入口：`Build/Platform/5. 构建 Windows 官方独立客户端（WindowsOfficial）`。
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

- [ ] Windows 构建机实跑：`-validateOnly` 通过 → 真实出包 → 核对 exe/`*_Data`/manifest。
- [ ] 按 Standalone 目标重生成 XLuaGen（`Assets/Main/Scripts/XLuaGen/` 被 gitignore）。
- [ ] 桌面 PlayerSettings（分辨率/全屏/图标）如需按档位覆盖，需同步扩 `SettingsSnapshot`。
- [ ] 渠道版（TapTap PC / Steam）另建档位 + 独立集合 + 桌面平台适配器。

---

## 后续补充

按平台逐节追加：微信小游戏（`wechat_minigame`）→ 抖音小游戏（`douyin_minigame`）→ 4399 小游戏（`minigame_4399`）→ Android 官包（`android_official`）→ iOS 官包（`ios_official`）。

相关文档：
- `Docs/platform_build_config_design.md`：配置驱动打包设计与风险回退（8 档位；Windows 见 §9）
- `Docs/minigame_progress.md`：多平台进度台账（实时状态以此为准）
- `Docs/taptap_implementation_plan.md` / `Docs/taptap_export_report.md`：TapTap 小游戏实现计划与导出实跑报告
- `Packages/minigame/README.md`：Package 集合与切换方式
