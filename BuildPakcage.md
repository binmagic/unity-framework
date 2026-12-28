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

---

## 0. 通用约定（所有平台）

### 0.1 单一配置源与流水线

- 唯一配置源：`Assets/Editor/PlatformBuild/BuildTargets.asset`（7 档位），由 `BuildTargetCatalog.cs` 生成/读取；`BuildTargetConfig.cs` 定义枚举与字段校验。
- 统一入口：`PlatformBuildRunner.BuildFromCommandLine()`，六步流水线：
  1. 读配置 → 校验字段、`ready`/`blockers`、Package 集合；
  2. 快照 `PlayerSettings`（WebGL/Android/iOS 宏、productName、bundleVersion、bundleId、`MiniGameConfig.asset` 文本）；
  3. 按配置应用宏与 PlayerSettings（先剔除其它档位的互斥平台宏）；
  4. `ResolveStep` 分派 `IBuildStep`；
  5. 执行构建/导出 → 产物校验 → 写 `build-manifest.json`（含产物 sha256）；
  6. `finally` 还原设置快照。
- **Runner 不执行真实上传**；上传必须由人工或 CI 显式调用对应上传脚本。
- 命令行版本号必须是 `-buildVersion`（外部脚本为 `--version`），**不能用 `-version`**（Unity 内置参数会打印版本后直接退出）。
- `targetKey` 支持枚举名（`TapTapMiniGame`）与下划线写法（`taptap_minigame`），**拒绝纯数字**（如 `6`）。
- 菜单入口：`Build/Platform/1. 校验 7 档位配置`、`2. 生成/刷新 BuildTargets.asset`、`3. 按配置构建 Default 档位`、`4. 仅归档上一版产物`。

### 0.2 外部编排与 Package 集合

- 外部入口：`Tools/build_platform.sh <targetKey> [选项]`，配置查询由 `Tools/build_targets_query.py` 从 `BuildTargets.asset` 实时读取。
- 因 `com.qq.weixin.minigame` 与 `com.taptap.minigame` 互斥，**每个档位起独立 Unity 进程**；脚本按档位 `packageSet` 调 `Packages/minigame/switch_package_set.sh <set> [--clean]`，同集合时跳过。
  - 切换必须在 **Unity 关闭** 时进行；`--clean` 会删 `Library/`，首次重解析耗时较长。
  - 切换失败或构建失败时自动 `rollback_set()` 切回原集合（不带 `--clean`）；`--no-rollback` 可关闭。
  - 集合清单见 `Packages/minigame/README.md`；`manifest.taptap.json` 锁 `com.taptap.minigame #2.0.22`。
- `UNITY_EDITOR_PATH` 可指定 Unity 可执行文件；未设时默认找 `/Applications/Unity/Hub/Editor/<ProjectVersion.txt 版本>/Unity.app/Contents/MacOS/Unity`。
- 构建日志写到 `<仓库上级目录>/<targetKey>-build.log`。
- 构建副作用白名单自动还原（`ProjectSettings/ProjectSettings.asset`、`UnityConnectSettings.asset`、`MiniGameConfig.asset`、TMP `Assets/Main/Fonts/* SDF.asset`、Sirenix `*.dll.meta`、`Assets/XLuaGen/link.xml`）；白名单外新增脏文件会打印告警需人工核对。构建前已脏的路径一律不动。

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

1. **Package 集合**：当前 `Packages/manifest.json` 必须是 `taptap`（`com.taptap.minigame #2.0.22`）。`build_platform.sh` 会自动切换；手工切换用 `./Packages/minigame/switch_package_set.sh taptap --clean`（需关闭 Unity），随后打开 Unity 或由批处理重新解析包。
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
5. 或使用配置驱动菜单 `Build/Platform/3. 按配置构建 Default 档位（当前 taptap_minigame）`。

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

## 后续补充

按平台逐节追加：微信小游戏（`wechat_minigame`）→ 抖音小游戏（`douyin_minigame`）→ 4399 小游戏（`minigame_4399`）→ Android 官包（`android_official`）→ iOS 官包（`ios_official`）。

相关文档：
- `Docs/platform_build_config_design.md`：7 档位配置驱动打包设计与风险回退
- `Docs/minigame_progress.md`：多平台进度台账（实时状态以此为准）
- `Docs/taptap_implementation_plan.md` / `Docs/taptap_export_report.md`：TapTap 小游戏实现计划与导出实跑报告
- `Packages/minigame/README.md`：Package 集合与切换方式
