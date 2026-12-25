# TapTap 小游戏导出实跑报告（T3.1 预演）

> 日期：2026-12-25 · 分支：`feature/minigame-step0` · 执行人：Agent（批处理）
> 对应：[taptap_implementation_plan.md](./taptap_implementation_plan.md) T2 / T3.1 · [minigame_progress.md](./minigame_progress.md)
> 结论：**TapTap `taptap` 集合下首次产出真实 `game.zip` / `game_wasm_split.zip`（用占位 AppID `taptap_minigame_test`）**；产物校验 1 个硬错误（`wasm.br` 10.36MB > 10MB，须走平台 Wasm 分包）。

---

## 1. 怎么跑出来的（命令）

```bash
# 1) 以 WebGL 为目标重新生成 XLua 包装（本机 XLuaGen 被 .gitignore 忽略，必须先做）
Unity -batchmode -quit -projectPath <repo> \
  -executeMethod CSObjectWrapEditor.Generator.GenAll \
  -logFile /tmp/unity_xlua_gen.log

# 2) TapTap 导出（占位 AppID 只在内存里生效，不写进资产）
Unity -batchmode -quit -projectPath <repo> \
  -executeMethod TapTapMiniGameBuilder.BuildAll \
  -tapTapDst ../TapTapBuild -tapTapAppId taptap_minigame_test \
  -logFile /tmp/unity_build_taptap3.log

# 3) 只跑产物校验（不构建）
Unity -batchmode -quit -projectPath <repo> \
  -executeMethod TapTapMiniGameBuilder.ValidateArtifact \
  -tapTapArtifactDir /Users/bianxueming/Unity/TapTapBuild
```

产出目录：`/Users/bianxueming/Unity/TapTapBuild`（仓库外）

```text
TapTapBuild/
├── webgl/                    # Unity WebGL 原始产物（webgl.wasm 60,061,702B / webgl.data 16.9MB / Build/*）
├── minigame/                 # 转换后的小游戏工程（game.js / game.json / project.config.json / unity-sdk / wasmcode / data-package …）
├── game.zip                  # 18.42MB（19,318,087B）—— minigame/ 内容平铺在 zip 根，69 个文件，已剔除 webgl.wasm.symbols.unityweb
└── game_wasm_split.zip       # 21.31MB（22,347,071B）—— 全量，保留符号文件，game.json 里 isWasmSplitSupport=true
```

---

## 2. 产物事实

| 项 | 实测值 |
|---|---|
| `game.json`（磁盘 / `game.zip` 内） | `deviceOrientation=portrait`、`appId=taptap_minigame_test`、`companyName=DefaultCompany`、`productName=MyUnity`、`productVersion=0.1`、`isWasmSplitSupport=false`、`convertScriptVersion=0.1.1`、`convertToolVersion=2.0.22`、`subpackages=[wasmcode, data-package]`、`workers="workers"` |
| `game.json`（`game_wasm_split.zip` 内） | 同上，但 `isWasmSplitSupport=true`（`PostProcess` 打完 split 包后把磁盘那份改回 false 再打 `game.zip`） |
| 缺失的官方可选字段 | 未写 `showStatusBar`、`networkTimeout`（平台默认 true / 60000ms，不阻断） |
| `webgl.wasm`（原始） | 60,061,702 B（57.28MB） |
| 最大 `*.wasm.br` | 10,863,442 B（**10.36MB**）→ 官方阈值：> 6MB 建议、> 10MB **必须** Wasm 分包（平台侧扫码采集） |
| data-package bin | 16,945,904 B（16.16MB） |
| `game.zip` | 18.42MB（< 发布手册 mini_app 上传上限 20MB，< 官方整包 60MB） |
| 脚本后端 | `PlayerSettings.GetScriptingBackend(BuildTargetGroup.WebGL) == IL2CPP` → `isSupportWasmSplit=true` |

### 2.1 产物校验结果（`ValidateArtifact`，修正口径后）

```text
Errors: 1 / Warnings: 4
  [ERROR] *.wasm.br 体积 10.36 MB > 10MB，按官方要求必须开启 Wasm 分包（平台侧扫码采集流程）
  [WARN]  产物文本出现 localhost: webgl/Build/webgl.loader.js（Unity loader 自带）
  [WARN]  产物文本出现明文 ws://: minigame/webgl.wasm.framework.unityweb.js | webgl/Build/webgl.framework.js（emscripten 框架自带）
  [WARN]  明文 http://: webgl.framework.js -> http://ixti.net | cachedPlugin/UnityPlugin/index.js -> http://www.pixijs.com（引擎/插件自带）
  [WARN]  wx./tt./gamebox. 调用: minigame/check-version.js | webgl.wasm.framework.unityweb.js | webgl.framework.js（微信兼容层自带）
  [NOTE]  deviceOrientation=portrait；convertToolVersion=2.0.22；showStatusBar/networkTimeout 未写（默认值）
  [NOTE]  game.zip 18.42MB；game_wasm_split.zip 21.31MB；最大 wasm.br 10.36MB
```

---

## 3. 实跑踩到的坑（都已修/已定口径）

| # | 现象 | 根因 | 处理 |
|---|---|---|---|
| F1 | 第 1 次 `BuildAll` 卡 C# 编译：`Material.IsChildOf` / `QualitySettings.IsPlatformIncluded` / `SkeletonAnimation.UpgradeTo43` 等 `XLuaGen` 报 CS1061 | 本机 `Assets/Main/Scripts/XLuaGen/`（.gitignore 不入库）是 2026-12-23 16:26 在非 WebGL 目标下生成的，包装了 Editor-only API；`GenConfig` 里的 `#if UNITY_WEBGL` 黑名单没生效 | 备份到 `.workbuddy/backups/xlua_gen_20261225_before_webgl_regen` → WebGL 激活目标下跑 `CSObjectWrapEditor.Generator.GenAll`（712 个文件，`IsChildOf`/`IsPlatformIncluded`/`UpgradeTo43` 计数归零）→ 通过。**结论：换机器/切目标后先重生成 XLuaGen 再构建** |
| F2 | P0 的 20+ undefined symbol 在 TapTap 路径下**没有**阻断链接：`Build Finished, Result: Success.` | 插件 `TJExtDef.PerformBuild` 给 `PlayerSettings.WebGL.emscriptenArgs` 加了 `-s ERROR_ON_UNDEFINED_SYMBOLS=0`（还带 `EXPORTED_FUNCTIONS=_sbrk,...`、`TOTAL_MEMORY=<MemorySize>MB`、`EXPORTED_RUNTIME_METHODS`、`--profiling-funcs`） | 不改代码，如实记录：**链接阶段被绕过，但符号仍是运行时地雷**（见 §4 风险 R1）。副作用：`ProjectSettings.asset` 的 `webGLDataCaching/webGLDebugSymbols/webGLEmscriptenArgs/webGLTemplate/webGLCompressionFormat` 被插件改写，构建后已 `git checkout` 还原，不混入提交 |
| F3 | 第 2 次构建 `isWasmSplitSupport=False`，但 WebGL 后端本来就是 IL2CPP | `PlayerSettings.GetScriptingBackend(EditorUserBuildSettings.selectedBuildTargetGroup)` 在批处理下拿到的是 Standalone 组（Mono） | `TapTapMiniGameBuilder` 改为显式查 `BuildTargetGroup.WebGL`；第 3 次 `isSupportWasmSplit=True`，split 包内 `isWasmSplitSupport=true` |
| F4 | 校验器把 `showStatusBar` / `networkTimeout` 缺失判成 ERROR | 官方文档里这两项是可选项（默认 true / 60000ms），插件 2.0.22 不写 | 改为 NOTE；写了才校验。`deviceOrientation` 仍是硬校验（必填且要和 Profile.orientation 一致） |
| F5 | 校验器把 `localhost` / `ws://` 判成 ERROR | 命中的全是 Unity loader / emscripten 框架 / 微信兼容层自带文本（业务逻辑在 wasm 里，文本扫描扫不到） | 文本扫描统一降级 WARN（只做人工核对线索），硬校验只留结构 / 方向 / 体积阈值 |
| F6 | 校验器读磁盘 `game.json` 的 `isWasmSplitSupport` 永远是 false | `PostProcess` 先写 true 打 split 包，再改回 false 打 `game.zip` | 改为从 `game_wasm_split.zip` 内的 `game.json` 读真实值，两处都记 NOTE |
| F7 | 插件导出会在 `Assets/` 下自建 `TJ-WASM-SDK-V2/`（link.xml + background.jpg）与改写 `Assets/TapTapMiniGame/Runtime/minigame-default/images/background.png`、若干 TMP 字体资产 / Sirenix meta / link.xml | 插件 `Init()` / 转换流程的固定副作用 | `TJ-WASM-SDK-V2/` 加进 `.gitignore`；字体/Sirenix/ProjectSettings 等副作用文件 `git checkout` 还原；入库的只有 `Assets/TapTapMiniGame/Editor/MiniGameConfig.asset`（Appid 已清空，DST 是本机绝对路径，换机需重填） |
| F8 | 构建完 `ProjectSettings.asset` 的 WebGL 宏被 Unity 追加 `MOREMOUNTAINS_NICEVIBRATIONS` | 已知回写噪声（T1.3 记录过） | 每次提交前 `git diff ProjectSettings` 检查并还原 |

---

## 4. 风险（本轮新增）

| 级别 | 风险 | 说明 / 应对 |
|---|---|---|
| P0 | **缺失符号是运行时地雷**（R1） | `ERROR_ON_UNDEFINED_SYMBOLS=0` 只是让 wasm-ld 放行，未定义符号在 wasm 里会变成运行时报错桩。缺失清单：① 业务自定义 XLua 扩展：`luaopen_pb/pbnode/rapidjson/lpeg/mpack/split/native`、`loadPbSchemeBinary`/`pbn_*`、`ZLibCompress*`、`BinToStackTable`/`StackTopToBin`/`CopyAndFreeStackTopBuf`/`GetStackTopBufLen`、`WriteBufferToFile`、`InitProfileDelegate`、`RegisterUnityLogger`、`xluaL_loadfile`；② 插件自带：`Tap_ContactBattleCallback`、`Tap_ContactCloudSaveCallback`。启动后 `require "pb"` / 压缩 / 日志文件 / 联机或云存档回调一被调用就会崩。**上真机前必须做**：解 P0 补源码，或至少在 TapTap 模拟器里把启动链（Lua 入口 → 登录 → 进大厅）跑一遍看是否踩到 |
| P1 | `wasm.br` 10.36MB 超 10MB 红线 | 走平台 Wasm 分包流程（上传 `game_wasm_split.zip` → 控制台开启分包 → Android/iOS 各 ≥ 2 台真机扫码采集 → 生成分包 → 提交）；或后续减包（剥离 `--profiling-funcs` 等，本次 `--profiling-funcs` 来自插件默认 `CompileOptions.ProfilingFuncs=1`） |
| P1 | `productName=MyUnity` / `companyName=DefaultCompany` / `productVersion=0.1` | 来自 PlayerSettings，正式包前要改成真实产品名与版本号（会写进 game.json） |
| P2 | `game_wasm_split.zip` 21.31MB > 发布手册 mini_app 上传上限 20MB | `game.zip` 18.42MB 在上限内；若平台要求 split 包也 ≤ 20MB 需先减包，上传前用 CLI 预检确认 |

---

## 5. 下一步

1. 服务端/发行给正式 TapTap 小游戏 AppID → 在 `Build/TapTap` 面板或 `MiniGameConfig.asset` 填 `Appid`，重跑 `BuildAll` 出正式包。
2. 用户在终端授权 `taptap-cli auth login` → `taptap-cli overview --json` 拿 `developerId` → `app create`（`package_type: "mini_app"`）→ 首次打包前按发布手册先问「云存档 / 排行榜 / 成就」接不接 → `upload-mini-app-package` → `+create-mini-app-version` 取自测码。
3. 按 §4 R1 在模拟器/真机验启动链，确认缺失符号是否阻断；阻断就回到 P0 补 `WebGLPlugins/` 源码。
