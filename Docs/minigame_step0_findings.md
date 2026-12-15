# Minigame Step 0：基线构建发现

> 日期：2026-12-15
> 分支：`feature/minigame-step0`
> 对应：[minigame_step0_spike.md](./minigame_step0_spike.md)
> 环境报告：[minigame_step0_report.md](./minigame_step0_report.md)
> 最近一次构建报告：[minigame_step0_build.md](./minigame_step0_build.md)

---

## 1. 结论

Step 0 的自动化部分已经完成，但**未达到退出门槛**：未转换 WebGL 基线构建失败，三端平台包还未产出。

已确认的基线事实：

| 项目 | 结果 |
|---|---|
| Unity | 2022.3.62f3c1 |
| WebGL Support | 已安装 |
| 微信 SDK | 已安装（`com.qq.weixin.minigame` 0.1.1，git） |
| 抖音 TTSDK/BGDT | 未安装 |
| TapTap 插件 | 未安装 |
| WebGL 模板 | `APPLICATION:Default` |
| 构建场景 | 已加入 `Assets/launcher.unity` |
| 未转换 WebGL 基线 | **失败** |
| 微信转换产物 | 未产出 |
| 抖音新格式产物 | 未产出 |
| TapTap 产物 | 未产出 |

---

## 2. 构建尝试 A：当前包集合（含微信 SDK）

命令：

```bash
Unity -batchmode -quit -projectPath ... \
  -executeMethod MiniGame.Step0.Step0Diagnostics.RunAll
```

结果：**失败**，失败点不在业务代码，而在微信 SDK 的 `Wx` 程序集：

```text
Library/PackageCache/com.qq.weixin.minigame@ed4ad28f43/Runtime/DisableKeyboardInput.cs(19,9):
error CS0103: The name 'WebGLInput' does not exist in the current context

Library/PackageCache/com.qq.weixin.minigame@ed4ad28f43/Runtime/WXTouchInputOverride.cs(158,17):
error CS0103: The name 'WebGLInput' does not exist in the current context

Library/PackageCache/com.qq.weixin.minigame@ed4ad28f43/Runtime/WXTouchInputOverride.cs(170,17):
error CS0103: The name 'WebGLInput' does not exist in the current context
```

分析：

- `WebGLInput` 在 `UnityEngine.WebGLModule.dll` 中存在（`UnityEngine.WebGLInput`），但 `Wx` 程序集没有正确引用到它。
- `Wx` 的 asmdef 引用了一个未解析 GUID：`39e0a8d734341a748a11d45f50641371`。
- 这段代码位于 `#elif PLATFORM_WEBGL` 分支；官方微信转换通常会定义 `PLATFORM_WEIXINMINIGAME`，走 `WeixinMiniGameInput`，不一定触发该分支。
- 因此：**不能把“未转换 WebGL 构建”当作微信 SDK 的验收；必须走官方 `微信小游戏 → 转换小游戏` 流程。** 但当前工程在未转换 WebGL 下也无法完成基线，需要先确认包/引擎组合。

风险：

- 当前 `com.qq.weixin.minigame` 是 Tuanjie 适配包，Unity 2022.3.62f3c1 下可能需要特定转换流程/引擎版本。
- 修复包 cache 的 asmdef 不可取（Library 不受版本控制）；要么升级包、要么切团结引擎、要么走官方转换验证。

---

## 3. 构建尝试 B：base 包集合（移除微信 SDK）

为了区分“微信 SDK 问题”和“工程本身 WebGL 问题”，临时把 `Packages/manifest.json` 换成 `Packages/minigame/manifest.base.json`，再构建未转换 WebGL。

结果：**失败**，但错误已经转移到工程自身：

### 3.1 `System.Net` 阻塞

```text
Assets/Main/Scripts/Network/UnityPing.cs(54,9):
error CS0246: The type or namespace name 'Ping' could not be found
```

- `UnityPing` 使用 `System.Net.NetworkInformation.Ping`，WebGL 不支持。
- 需要 `#if !UNITY_WEBGL` 包裹，或 WebGL 下替换为 JS ping/禁用。

### 3.2 XLua 生成代码过期

```text
Assets/Main/Scripts/XLuaGen/GameKit_Base_NetProxyWrap.cs:
error CS0234: The type or namespace name 'NetProxy' does not exist in the namespace 'GameKit.Base'

Assets/Main/Scripts/XLuaGen/NetworkManagerWrap.cs:
error CS7036: no argument given for parameter 'errorCode' of NetworkManager.OnConnection(...)
error CS7036: no argument given for parameter 'errorMessage' of NetworkManager.OnLoginError(...)
error CS1501: no overload for method 'OnLogout' takes 1 arguments
```

- `NetProxy` 在 WebGL 下被 `#if !UNITY_WEBGL` 排除，但 XLua 生成包装仍引用它。
- `NetworkManager` 的签名已变化，生成包装未同步。
- 这不是“运行期 WebGL 不支持”，是**生成代码与源码不一致**。

### 3.3 生成包装引用了当前 Unity 不存在的 API

```text
Spine_Unity_SkeletonUtilityBoneWrap.cs: IncompatibleTransformMode
Spine_Unity_SkeletonAnimationWrap.cs: UpgradeTo43
UnityEngine_MaterialWrap.cs: IsChildOf / IsPropertyLocked / SetPropertyLock / parent / isVariant ...
UnityEngine_QualitySettingsWrap.cs: IsPlatformIncluded / TryIncludePlatformAt ...
```

- `UnityEngine_MaterialWrap`、`UnityEngine_QualitySettingsWrap` 明显是用**更高版本 Unity / 团结引擎**的 API 面生成的包装，当前 2022.3.62f3c1 的 WebGL player 程序集没有这些 API。
- Spine 包装也与当前 Spine 4.3 包不一致。
- 结论：`Assets/Main/Scripts/XLuaGen/` 需要按当前引擎/插件版本重新生成，不能手改。

### 3.3.1 重新生成后仍然失败

已执行 `XLua/Generate Code`（`CSObjectWrapEditor.Generator.GenAll`），生成成功，但 base WebGL 构建仍然报同一批错误。根因不是“没生成”，而是**生成器看到的是 Editor 程序集，WebGL player 程序集 API 面不同**：

- Editor 的 `UnityEngine.CoreModule` 有 `Material.IsChildOf` / `RevertAllPropertyOverrides` 等，WebGL player 的 `UnityEngine.CoreModule` 没有；生成器按 Editor 类型生成了包装，player 编译就找不到。
- `NetProxy` 在 WebGL 下被 `#if !UNITY_WEBGL` 排除，但生成器在 Editor 目标下仍把它加入包装。
- `NetworkManager` 的包装也按 Editor 目标生成，和 WebGL 下的条件编译不一致。

另外，`Assets/Main/Scripts/XLuaGen/*` 在 `.gitignore:79` 被忽略，生成产物本来就不入库。**结论：不能只“重跑生成”，必须建立 WebGL-safe 的生成配置/流程**：

- 在 `GenConfig` 里用 `#if UNITY_WEBGL` 排除 `NetProxy`、`Material`、`QualitySettings` 等 target-specific 类型；
- 或建立独立的 WebGL GenConfig，用 WebGL player 程序集做生成；
- CI/每台机器构建前都必须重新生成 XLua 包装，不能依赖本地残留。

### 3.4 说明

这次 base 构建的错误更接近工程真实状态：**XLua 生成代码与源码/引擎版本脱节**，是 Step 0 发现的最大工程债。它比微信 SDK 的 `WebGLInput` 更优先，因为无论哪个平台，IL2CPP/WebGL 玩家构建都会被它挡住。

---

### 3.4 进入原生链接阶段后：自定义 XLua 扩展源码缺失

完成以下修复后，C# 编译已经通过，构建推进到 WebGL 原生链接：

- 以 WebGL 为目标重新生成 XLua 包装，`NetProxy` 包装不再生成，`NetworkManager` 使用 WebGL 分支签名。
- 在 `GenConfig` 的 `[BlackList]` 中按 `UNITY_WEBGL` 屏蔽 `Material`/`QualitySettings`/Spine 的 Editor-only API。
- `UnityPing` 在 WebGL 下回退回调 `-1`，不再引用 `System.Net.NetworkInformation.Ping`。
- 从 XLua 上游补入 `WebGLPlugins/`，修复 Lua 核心 `lapi.c` 缺失。
- 统一 `luaL_traceback` / `WriteBufferToFile` 的 P/Invoke 签名，消除 wasm-ld 的签名冲突。

当前失败点：

```text
undefined symbol: BinToStackTable
undefined symbol: CopyAndFreeStackTopBuf
undefined symbol: GetStackTopBufLen
undefined symbol: StackTopToBin
undefined symbol: WriteBufferToFile
undefined symbol: ZLibCompress / ZLibCompressBound / ZLibUnCompress
undefined symbol: InitProfileDelegate
undefined symbol: RegisterUnityLogger
undefined symbol: loadPbSchemeBinary / pbn_* / luaopen_pb / luaopen_pbnode
undefined symbol: luaopen_rapidjson / luaopen_lpeg / luaopen_mpack / luaopen_split / luaopen_native
undefined symbol: xluaL_loadfile
```

这些符号来自项目自定义的 XLua C 扩展（cutils、protobuf/pbnode、rapidjson、lpeg、mpack、split、native 等），当前仓库只有 `xlua_webgl.cpp` 的 include 列表和 Android/iOS 预编译库，**没有对应的 C 源码**。WebGL 需要把这些源码补进 `WebGLPlugins/` 并在 `xlua_webgl.cpp` 中 include，不能靠空实现糊过去——否则 Lua 侧 JSON/Protobuf/压缩等能力会在运行时缺失。

---

## 3.5 当前构建阶段

| 阶段 | 状态 |
|---|---|
| C# 编译 | **通过** |
| IL2CPP 生成 | 通过 |
| Lua 核心源码链接 | 通过（补入 `WebGLPlugins/` 后） |
| 自定义 XLua 扩展链接 | **失败：源码缺失** |
| 最终 WebGL 产物 | 未产出 |

这次失败比之前更靠后，说明 XLua 目标一致性问题和 `UnityPing` 已经解决；剩下的是原生扩展资产问题，不是 C# 代码问题。



| 能力 | 位置 | 状态 |
|---|---|---|
| 环境报告 | `Docs/minigame_step0_report.md` | 已生成 |
| 构建报告 | `Docs/minigame_step0_build.md` | 已生成（最近一次 base 构建） |
| 构建场景准备 | `Assets/launcher.unity` 已加入 Build Settings | 已完成 |
| Package 集合基线 | `Packages/minigame/manifest.base.json` / `manifest.wechat.json` | 已创建 |
| 冲突检查 | wx/minihost/TapTap/TTSDK | 已写入环境报告 |
| WebGL 阻塞扫描 | 线程/文件/System.Net/原生插件 | 已写入环境报告 |

---

## 5. 下一步（按优先级）

### P0：先恢复“可构建”

1. **补齐自定义 XLua C 扩展源码**
   - 从母工程/原 xLua 构建工程取得 cutils、pbnode、protobuf、rapidjson、lpeg、mpack、split、native 等 C 源码。
   - 放入 `WebGLPlugins/`，在 `Assets/Plugins/WebGL/xlua_webgl.cpp` 中 include。
   - 不要用空实现绕过；Lua 侧会缺能力。
   - 补齐后重跑 base WebGL 构建，目标：`Docs/minigame_step0_build.md` 结果变为 `Succeeded`。

2. **保持 WebGL-safe 的 XLua 生成流程**
   - `Assets/Main/Scripts/XLuaGen/*` 被 `.gitignore:79` 忽略，构建机必须本地生成。
   - 生成前把 Active Build Target 切到 WebGL；`GenConfig` 已按 `#if UNITY_WEBGL` 屏蔽 Material/QualitySettings/Spine 的 Editor-only API。
   - 不要手改 `XLuaGenAutoRegister.cs` 和 `*Wrap.cs`。

2. **处理 `UnityPing`**
   - `Assets/Main/Scripts/Network/UnityPing.cs` 在 WebGL 下禁用或替换；`System.Net.NetworkInformation.Ping` 不可用。

3. **微信 SDK 验证**
   - 用官方 `微信小游戏 → 转换小游戏`，确认是否定义 `PLATFORM_WEIXINMINIGAME` 并避开 `WebGLInput` 分支。
   - 如果官方转换仍失败，升级 `com.qq.weixin.minigame` 或切团结引擎；不要改 Library 里的包 cache。

### P1：再处理运行期 WebGL 阻塞

4. 线程：`PostEventLog`、`QueuedThread`、`DatabaseManager`、SmartFox/NiceVibrations。
5. 文件 IO：`App.lua`、`ResourceManager`、`LocalizationManager`、`UploadImageManager`、`DynamicResourceManager`。
6. 原生插件：SQLite、AVProVideo、NiceVibrations、EmulatorDetect。
7. 包体：WeChat 20MB 包内上限、TapTap 60MB、抖音 100MB。

### P2：三端 spike

8. 微信：官方转换 + 真机预览。
9. 抖音：BGDT/TTSDK 6.6.3+ 新格式目录 + 35.0.0+ 客户端。
10. TapTap：卸载 wx/minihost，装 TapTap 插件，导出 `game.zip`。

---

## 6. 当前不可提交的临时动作

- 为了做 base 构建，临时把 `Packages/manifest.json` 换成 `manifest.base.json`，构建后已恢复；`Packages/packages-lock.json` 已恢复。
- 未修改 `Library/PackageCache` 中的任何第三方文件。
- 未提交 `Temp/MiniGameStep0/webgl` 产物。

---

## 7. 退出门槛对照

| 门槛 | 状态 |
|---|---|
| 环境报告生成，冲突检查无 FAIL | 已完成 |
| WebGL 基线构建成功 | **未完成** |
| 微信最小包可启动/登录探测 | **未完成** |
| 抖音新格式包可启动/登录探测 | **未完成** |
| TapTap game.zip 可启动/登录探测 | **未完成** |
| 三端产物结构与大小记录 | **未完成** |

**Step 0 当前结论：C# 编译、IL2CPP 和 Lua 核心链接已经打通，构建卡在项目自定义 XLua C 扩展源码缺失；补齐源码前无法产出三端平台包。**

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
