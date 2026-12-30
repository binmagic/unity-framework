# 美术资源高清档位（HD Art）实现设计

> 关系：本文是 [unity-hd-art-functional-design.md](./unity-hd-art-functional-design.md)（功能）与 [unity-hd-art-technical-design.md](./unity-hd-art-technical-design.md)（技术）的**实现层设计**。
> 前两份文档定「做什么 / 约束什么」，本文定「怎么落地」，并**修正技术文档中与代码不符或会踩坑的部分**。
> 状态：设计稿，未写代码。每条约束都附代码位置，开工前逐条核对。

---

## 0. 本次需求口径

| 平台 | 档位 | 备注 |
|---|---|---|
| 平板（pad） | HD | 运行时按设备形态判定 |
| 手机 | SD | 运行时按设备形态判定 |
| Editor | 用户自选 | 默认 SD；提供开关，切档重进 Play |
| Windows | 用户自选 | 默认 SD；设置项，切档重启生效 |
| 无 HD 目录 / 未覆盖 | SD | 静默回退，不报错不空白 |
| 小游戏（微信/抖音/TapTap/4399） | 形态 AND 性能 AND 内存，三门全过才 HD；**取不到就 SD**；**不能手动切档** | 见 **§14** |

### 0.1 补充口径（2026-12-30 确认）

| # | 口径 | 落地位置 |
|---|---|---|
| 1 | **HD 的清单名 / 目录名 / group 名沿用 SD 起名规则，只多加 HD 标识**（清单 `GameResHD`、目录 `_Art_X_HD`），不要另起无关名字 | §1.4、§1.10 |
| 2 | `Assets/GUI/` 测试目录已删除；`Assets/Main/Sprites/` 是**首包内嵌资源目录**（代码写死路径 / splash 开屏相关），保留不动、本方案不管；原 P-1「目录迁移」删除 | §1.7、§1.8、§8.1、§11 |
| 3 | 小游戏平台 JS API **取不到的信息一律按 SD**，不做兜底猜测；能取到的按正确逻辑判定 | §14.3.1、§14.4 |
| 3b | 打包期的相关考虑**本次只记录、不处理** | §14.4.1 |
| 4 | **小游戏不能手动切 HD**（无设置项、无 override）；原生 Editor / Windows 的用户自选不变 | §14.6 |
| 5 | **必须改 XAssetPro 插件**，只改游戏侧资源加载框架做不到 | **§15** |

**与功能文档的差异**：功能文档 §6 定的是「Android/iOS 出手机包 + 平板包两种安装包」。本需求的口径是「**打包后按设备运行时判定**」，即单一构建产物、按设备选档。这比双包方案省一套渠道/构建/版本维护，代价是包体与首包策略要在 §7 重新定。两种形态本文都给，默认走单包。

---

## 1. 代码事实核实（含对技术文档的修正）

### 1.1 ✅ 成立：寻址唯一出口是 `Versions.GetAsset`

- `VEngine.Asset.Load` / `LoadAsync`（`Asset.cs:149,122`）→ `LoadInternal`（`:155`）→ 第一步 `Versions.GetAsset(ref path, out asset)`（`:159`）。
- `BundledScene` 同样走 `Versions.GetAsset`（`BundledScene.cs:73`）。
- `ResourceManager` 的 5 个 `LoadSprite` 公开重载（`ResourceManager.cs:1180-1312`）+ 私有 `LoadSprite`（`:1314`）全部汇到 `VEngine.Asset.Load`（`:1335`）。
- Lua 侧 32 处 `LoadSprite` 走 C# 扩展方法，最终同一个私有 `LoadSprite`。

**结论**：改写放 `Versions.GetAsset` 内，一次覆盖全部入口。✅ 与技术文档一致。

### 1.2 ⚠️ 修正：缓存键是**物理路径**，不是逻辑路径

技术文档 §4 写「`Asset.Cache` 与 `LoadSprite.AllRefs` 都以路径为键。逻辑地址唯一 → 同一张图只会缓存一份物理资产」。

代码实际是：`Versions.GetAsset(ref path, out asset)` **会改写 `path`**（`ref`），随后 `Cache.TryGetValue(path, ...)` / `Cache.Add(path, item)`（`Asset.cs:173,176`）用的是**改写后**的路径。

- 结论仍然成立：同一进程只走一档，不会同时缓存 SD+HD。
- 但**理由要改**：不是「逻辑地址唯一」，而是「档位启动时定死 + 切档必须重启」。
- 推论：切档若不重启，`Asset.Cache` 会同时持有 SD 和 HD 两份，纹理内存翻倍。**切档必须重启是硬约束，违反按缺陷处理**（与两份文档结论一致）。

### 1.3 ⚠️ 修正：回退必须分两层，技术文档 §5 的单层回退不够

技术文档 §5 把 HD 失败回退 SD 放在 `ResourceManager.LoadSprite`（`:1314`）。但 `Asset.LoadInternal` 在 `Versions.GetAsset` 返回 false 时**直接 `return null`**（`Asset.cs:160-172`），并打 `CommonUtils.LogErrorWithPost($"#XAsset# FileNotFoundException {path}")`（注意打的是**改写后**路径）。

`LoadSprite` 拿到的 `req` 是 `null`，无法区分「HD 改写后清单查不到」和「本来就查不到」。所以：

| 失败层 | 表现 | 回退位置 |
|---|---|---|
| 寻址层：HD 物理路径不在任何清单里 | `GetAsset` 返回 false → `LoadInternal` return null | **必须在 `Versions.GetAsset` 内部** |
| 加载层：bundle 缺失 / 损坏 / `LoadAsset` 返回 null | `req.isError == true` | `ResourceManager.LoadSprite`（`:1314`） |

**两层都要做**，缺一层就会出现「HD 清单漏打 → 整张图黑」。

### 1.4 🔴 HD 清单名沿用 SD 规则 + HD 标识（已定名）；撞插件三处匹配，但零插件改动方案可绕开

**需求口径（2026-12-30 定）**：HD 的清单名 / 目录名 / group 名要**沿用 SD 的起名规则，只多加 HD 标识**，不要另起一套无关的名字（不要 `hdres` 这种）。

按 SD 规则推导，HD 应该是：

| 层 | SD | HD |
|---|---|---|
| 清单资产 | `Assets/Editor/VEngine/Data/GameRes.asset`（`m_Name: GameRes`） | `GameResHD.asset`（`m_Name: GameResHD`） |
| 目录 | `Assets/_Art_LianLian/` | `Assets/_Art_LianLian_HD/` |
| group | `Groups/GameRes/_Art_LianLian.asset` | `Groups/GameResHD/_Art_LianLian_HD.asset` |
| bundle（自动） | `gameres__art_lianlian*.bundle` | `gamereshd__art_lianlian_hd*.bundle` |

**这套名字会撞插件的三处匹配逻辑**。**注意：这三处都在 `DownloadManifestFile` / `IsChanged` 路径上，零插件改动方案（§15）通过「HD 清单不走 `DownloadManifestFile`、由游戏侧自己 `Manifest.Load` + `Versions.Override`」把它们整体绕开**。以下分析仍然有效，用于说明为什么不能让 HD 清单走插件的默认清单加载流程：

**① `Versions.CreateManifest` 会强制小写**（`Versions.cs:190`）

```csharp
return FuncCreateManifest(name.ToLower(), builtin);
```

运行时清单名是 `gameres` / `gamereshd`。命名只要不靠大小写区分就没事，但**所有运行时判断都要用小写形式**（`GetManifest("gamereshd")`、`GetVersionFile`、路径拼装）。编辑器侧 `EditorManifestFile.OnLoad` 也是 `$"{item.name}".ToLower()` 比对（`EditorManifestFile.cs:20`），一致。

**② `Versions.IsChanged` 是子串匹配**（`Versions.cs:565-577`）

```csharp
var find = Manifests.Find(m => manifest.Contains(m.name));
if (find != null) return find.version < file.version;
```

`IsChanged("gamereshd")` → `"gamereshd".Contains("gameres")` = **true** → 找到 SD 的 GameRes → 拿 **GameRes 的 version** 和 **HD 的 version 文件**比。HD 版本号一旦低于 GameRes，`IsChanged` 返回 false → `DownloadManifestFile.Override()` 直接 `return`（`:103-106`），**HD 清单根本不加载**。

**③ `DownloadManifestFile.UpdateVersion` 同样是子串匹配**（`DownloadManifestFile.cs:170`）

```csharp
if (name.Contains(manifest.name))   // "gamereshd".Contains("gameres") = true
```

包内 GameRes 的 version ≥ 服务器上 HD 的 version 时直接 `Finish()` 跳过下载 → **HD 永远下不下来**。

**④ `DownloadManifestFile.Override` 按 `_` 切名**（`:70-79`）

```csharp
var split = name.Split(new[] { '_' }, StringSplitOptions.RemoveEmptyEntries);
if (split.Length > 1) { target.name = split[0]; }   // gameres_hd → gameres
```

`GameResHD` 不含下划线，**不触发**。但只要有人把清单名写成 `GameRes_HD`，就会与 SD 撞名后按 version 互相覆盖（`Versions.Override`，`Versions.cs:218-241`）。

**结论（硬规则）**：

| 规则 | 说明 |
|---|---|
| 清单名 = SD 清单名 + `HD` 后缀，**无下划线** | `GameResHD` / `DataTableHD` |
| **HD 清单不得走 `DownloadManifestFile` / `Versions.UpdateAsync`** | 否则 ②③④ 必现故障。**零插件改动方案的做法：游戏侧 `ArtTierManifest` 自己 `new Manifest { name = "gamereshd" }` → `Load(path)` → `Versions.Override(m)`**（全是 public API，§15.3），完全不经过 `ManifestFile` 体系 |
| 目录 / group 名 = SD 名 + `_HD` 后缀 | `_Art_LianLian_HD`，下划线在目录名里不影响清单匹配 |
| 体检加命名校验 | 清单名不得含下划线 |

> **与 §15 的关系（2026-12-30 修正）**：早期结论是「要沿用 SD 命名规则就必须改插件」。**这个结论已被推翻** —— 核实到 `Versions.GetManifest` / `Manifest.GetAsset` / `Manifest.Load` / `Versions.Override` / `FuncCreateManifest` 全是 public，且 `Manifest.GetAsset` 失败零副作用。因此游戏侧可以**先查 HD 清单、命中才加载**，HD 清单也不走 `DownloadManifestFile`，三处匹配全部绕开，**插件 0 行改动**。详见 §15。

### 1.4.1 清单名撞车的后果（保留原分析）

`gameres_hd` → `target.name` 被改成 `gameres` → `Versions.Override(target)`（`Versions.cs:218`）用 `target.name` 做 key → **与 GameRes 清单撞名**，两者按 `version` 互相覆盖（`Versions.cs:222-232`）。

影响范围：`InitializeVersions` 用 `ManifestFile.LoadAsync(info, true)`（builtin = true → `BuiltinManifestFile`，**不改名**）；`UpdateVersions` 用 `ManifestFile.LoadAsync(manifest)`（builtin = false → `DownloadManifestFile`，**会改名**）。所以**只有 CDN 热更 / 按需下载的清单有风险**，包内清单安全 —— 但小游戏按需下载恰好走 `DownloadManifestFile`。

### 1.5 🔴 新发现：`OnAtlasRequested` 存在空引用风险

`ResourceManager.cs:769-773`：

```csharp
var req = VEngine.Asset.Load(atlasPath, typeof(SpriteAtlas));
if (!req.isError) { ... }
```

`Asset.Load` 在清单查不到时返回 **null**（§1.3），直接 `.isError` 会 NRE。这是**现有代码的隐患**，HD 改写会显著放大触发概率（HD 图集路径更可能查不到）。**必须在本期一起修掉**，加 null 检查。

### 1.6 ⚠️ 修正：`OnReadAsset` 有 early return，不能直接当登记点

技术文档 §3 说「清单解析时每条 asset 路径过 `OnReadAsset`（`Versions.cs:193-216`），在此登记 HD 路径」。

实际 `OnReadAsset` 开头就是：

```csharp
if (customLoadPath == null) { return; }   // Versions.cs:195-198
```

而**全仓没有任何地方注册 `customLoadPath`**（grep 只有 `Versions.cs` 内 3 处：声明 `:131`、判空 `:195`、调用 `:251`）。所以 `OnReadAsset` 目前完全空转。

另外 `onReadAsset` 是 `Action<string>`（`Manifest.cs:39`），只传 assetPath，**没有清单边界**：`Manifest.Load(path)` 会先 `pathWithAssets.Clear()` 再逐条 `ReadAsset` → `onReadAsset`（`Manifest.cs:110-114, 499-502`）。清单重载时逐条回调，无法知道「一个清单读完了」，**按清单名归组的索引无法安全重建**。

→ 这直接导致 §2 的方案调整：**不做索引，改为双查**。

### 1.7 ⚠️ 修正：prefab 烘焙精灵不止 9 处 —— 均不在 `_Art_` 下，本方案不管

技术文档 §0.4 说「全工程只有 `UICommonMessageBar.prefab` 的 9 处」。

实际统计：

| prefab | 烘焙 sprite 处数 | 引用目标 |
|---|---|---|
| `Assets/Main/Prefabs/UI/Common/UICommonMessageBar.prefab` | 9（69/234/363/569/645/871/947/1024/1113 行） | guid 在工程内**找不到对应 meta**（资源已缺失） |
| `Assets/Main/Prefabs/UI/Common/UIPlayerHead.prefab` | 4（203/290/381/471 行） | `Assets/Main/Sprites/UI/UIHeadIcon/*.png`、`Assets/Main/Sprites/UI/UIMain2.0/common_blackzhezhao3.png` |
| `Assets/GUI/Resources/UI Elements/Buttons/*.prefab` | 9 个文件（目录已删除） | `Assets/GUI/Sprites/Icons/**` |

**这些引用全部落在 `Assets/GUI/` 与 `Assets/Main/Sprites/` 下 —— 按用户口径（2026-12-30 修订）：`Assets/GUI/` 测试目录已删除；`Assets/Main/Sprites/` 是直接打包进首包的存量目录（代码写死路径或 splash 开屏相关资源），保留不动，不属于本方案范围。**

- 现状记录在此供参考，**HD 方案不为它们做任何设计、不做门禁、不排期**。
- 「prefab 不得烘焙 `_Art_` 下的 sprite」这条门禁**当前零命中**，P1 不需要清理存量（烘焙目标都不是 `_Art_` 前缀）。

### 1.8 📌 现状记录：`_Art_` 目录规范未落地（首包存量目录保留，本方案不管）

全工程 `_Art_` 目录只有 `Assets/_Art_Demo`（1 张 `UI/bg.png`）。其余美术图：

- `Assets/Main/Sprites/UI/UIHeadIcon/` 3 张、`Assets/Main/Sprites/UI/UIMain2.0/` 1 张 —— 首包内嵌资源（代码写死路径或 splash 开屏相关），保留
- `Assets/GUI/Sprites/Icons/Colored/**` 5 张 —— 随 `Assets/GUI/` 测试目录已删除

**按用户口径（2026-12-30 修订）：`Assets/GUI/` 已清理；`Assets/Main/Sprites/` 直接打包进首包，不是测试目录，保留不动，本方案不处理。**

对 HD 方案的影响：

- HD 覆盖集只认 `Assets/_Art_*` 前缀。**HD 的验证基线就是「`_Art_` 下的资源」**，首包存量目录与非 `_Art_` 资源都不影响方案正确性。
- 原文档把「目录迁移」提为 **P-1 前置阻塞项** —— 现降级为**非阻塞**：真正的美术资源进 `_Art_` 由业务侧按自身节奏推进，HD 方案只需要 `_Art_` 下有内容即可验证（`_Art_Demo` 已经够跑通链路）。
- 分期里删掉 P-1。

### 1.9 ⚠️ 新发现：把烘焙引用改成路径加载会打断 Auto 分组的依赖收集

`Assets/Main/Sprites/` 不在任何显式 group 里（`UISprite.asset` 的 `assets: []` 为空；`MainPrefab.asset` 只覆盖 `Assets/Main/Prefabs`）。它现在能被打包，靠的是 `AnalysisDependencies`（`Editor/Classes/Settings/Manifest.cs`）从 prefab 依赖反查 → `AutoGrouping`（同文件 `AutoGrouping()`）。

**如果把 prefab 里烘焙的 sprite 引用改成运行时路径加载，这些图就失去依赖来源，可能不再进任何 bundle —— 因此首包内嵌的 `Assets/Main/Sprites/` 保持现状，不得改成路径加载。**

**这是 `_Art_` 目录下的资源未来要注意的通用约束**（首包存量目录不在本方案范围）：`_Art_` 下的图必须有**显式 group**，不能只靠 prefab 依赖被 Auto 分组收集，否则清理烘焙引用时会掉出打包。

### 1.10 ✅ 成立：分组按目录走，bundle 名天然隔离（HD 名 = SD 名 + HD 标识）

- `Asset.PackWithDefault()`：`groupName = $"{parentGroup.manifest.name}_{parentGroup.name}"`（`Editor/Classes/Settings/Asset.cs:152`）。
- SD：manifest `GameRes` + group `_Art_LianLian` → `gameres__art_lianlian*.bundle`
- HD：manifest `GameResHD` + group `_Art_LianLian_HD` → `gamereshd__art_lianlian_hd*.bundle`

清单名和 group 名都带 HD 标识 → bundle 名自动不同，**不需要额外加 `_hd` 后缀**。CDN 路径与 hash 追加（`Manifest.GetBundleNameAppendHash`，`Manifest.cs:516`，注意它用 `StartsWith` 前缀匹配）都不撞。

### 1.11 ⚠️ 新发现：图集必须与它的 sprite 在同一个清单

`AnalysisSprites`（`Editor/Classes/Settings/Manifest.cs:691-719`）把 `.spriteatlas` 依赖的每个 sprite **强制改到 atlas 所在的 bundle**：

```csharp
if (pathWithAssets.TryGetValue(j, out var dep)) { spriteBundle.Add(dep.path, asset.bundle); }
```

若 HD atlas 在 `gamereshd` 清单、HD sprite 却在 `GameRes` 清单，`TryGetValue` 找不到 → sprite 被单独打包 → **纹理内存里同时存在 atlas 内一份 + 独立一份**。

**约束**：HD 图集和它引用的 HD 图必须都在 `gamereshd` 清单的同一个 group 里。

补充待核实项：`DefaultSettings.asset` 的 `excludeFiles` 含 `.spriteatlas`。`AnalysisSprites` 扫的是 `pathWithAssets` 里的 `.spriteatlas`，而 `CollectAssets` 是否因 `excludeFiles` 把它排除、`Asset.Exclude` 的判定时机，需要在实现前确认一遍（当前工程无 `.spriteatlas` 资产，`Assets/Main/Atlas/` 不存在，无法实测）。

### 1.12 🔴 新发现：`CopyToStreamingAssets` 是全量 copy，包体控制只能靠「不构建」

`Settings.CopyToStreamingAssets()`（`Editor/Classes/Settings/Settings.cs:163-262`）：

```csharp
var bundles = Directory.GetFiles(buildPath, "*" + GetDefaultSettings().bundleExtension);  // 全量
...
config.assets.Add(bundle);                    // 全量进 PlayerSettings.assets → Versions.PlayerAssets
config.manifests = manifests.ConvertAll(m => m.name);   // 全量进 PlayerSettings.manifests
```

`Versions.PlayerAssets`（`Versions.cs:455`）决定 `GetBundlePathOrURL` 走包内还是 CDN（`Versions.cs:596-641`）。

**结论**：只要 HD bundle 出现在 `PlatformBuildPath`（`EditorUtility.cs:17-29`）里，就会被 copy 进包并标记为「已内置」。**「手机包不带 HD」的唯一可靠手段是：该次构建不产出 HD bundle**。

现有能力：`BuildScript.BuildBundles(List<string> manifestNames, ...)`（`BuildScript.cs:159-175`）**已支持按清单名筛选构建**；无参 `BuildBundles()`（`:44`）是全量。`SaveManifestVersion()`（`:236`）和 `ClearHistory()`（`:1068`）都是遍历 `settings.manifests` 全量 —— **这两处需要按预设适配**。

### 1.13 ⚠️ 修正：`packageResManifest` 机制实际未启用

技术文档 §0.5 提到 `packageResManifest`（包内、不热更）。核实：

- `PlayerSettings.packageResManifest`（`PlayerSettings.cs:22`）→ `InitializeVersions.packageResManifest`（`:15`）→ 只被 `ResourceManager` 存下来（`ResourceManager.cs:121`）并暴露 `GetPackageResManifestName()`（`:151`）。
- Lua 侧三处调用**全部被注释掉**（`DownloadUpdateState.lua:44`、`DownloadManifestState.lua:21`）。
- `InitializeVersions.Start()` 只遍历 `manifests`（`:21-25`），**不加载** `bkgroundManifest` / `packageResManifest`。

**结论**：HD 清单**不能**靠 `packageResManifest` 内置，必须进 `PlayerSettings.manifests`。

### 1.14 ✅ 成立：清单三字段、图集零存量、画质正交、上报字段

- `PlayerSettings`（`PlayerSettings.cs:14-22`）：`manifests` / `bkgroundManifest` / `packageResManifest`。当前 `Assets/Resources/PlayerSettings.asset`：`manifests = [GameRes, DataTable]`，另两项空。
- `ResourceManager.Initialize`（`:104-134`）取这三项；`SpriteAtlasManager.atlasRequested += OnAtlasRequested`（`:131`）。
- 仓库无 `.spriteatlas`，`Assets/Main/Atlas/` 不存在 → 图集档位无存量兼容负担。
- `SceneQualitySetting` 与档位正交，不改。
- 上报：`LoginMessage.cs:57`（`phone_screen`）、`:202`（`phone_model` ← `DeviceManager.GetDeviceModel()` → `SystemInfo.deviceModel`，`DeviceManager.cs:104`）；`DeviceManager.GetDeviceType()`（`:110`）返回 `SystemInfo.deviceType`（Handheld / Console / Desktop）。

### 1.15 ✅ 成立：编辑器 Simulation 走磁盘，不走清单内容校验

- `Initializer.Init()`（`Editor/Classes/Initializer.cs`）：`ScriptPlayMode.Simulation` 下设 `FuncCreateAsset = EditorAsset.Create`、`FuncCreateManifest = EditorManifestFile.Create`、`SkipUpdate = true`、`IsSimulation = true`（`:22-32`）。
- `EditorAsset.Create` 用 `File.Exists(path)` 校验，**不存在直接 `throw new FileNotFoundException`**（`EditorAsset.cs:67-75`），不是返回 null。`Asset.LoadInternal` 里 `Versions.CreateAsset(path, type)`（`Asset.cs:175`）**没有 try/catch**。

**约束**：编辑器下 HD 路径必须真实存在于磁盘，否则抛异常。所以编辑器下 HD 覆盖集判定必须走 `File.Exists` / 目录扫描，不能只看清单。

- `EditorManifestFile.OnLoad`（`EditorManifestFile.cs`）从 `Settings.GetDefaultSettings().manifests` 按 name 找清单，`OnUpdate` 遍历 `manifest.groups` → `asset.GetChildren()` → `target.AddAsset(child)`。**所以 HD 目录必须在某个已注册清单的 group 里，编辑器才能解析到。**

### 1.16 编辑器可见 与 手机包不带 HD 的冲突

`Initializer.Init()`：`config.manifests = settings.manifests.ConvertAll(m => m.name)`（`Initializer.cs:20`）—— 编辑器下 `PlayerSettings.manifests` 完全由 `DefaultSettings.manifests` 决定。
`CopyToStreamingAssets()` 同样 `config.manifests = manifests.ConvertAll(m => m.name)`（`Settings.cs:255`）。

两者同源。**HD 清单进 `DefaultSettings.manifests` → 编辑器可选 HD；但手机包也会带上。**

解法（§7.2）：HD 清单始终在 `DefaultSettings.manifests` 里（保证编辑器/Windows 可用），**手机包在打包阶段不构建 `gamereshd`**，并在 `CopyToStreamingAssets` 之后从 `PlayerSettings` 里剔除 `gamereshd`（清单名 + bundle 名）。这样：
- 编辑器 / Windows：HD 可选（磁盘上有图、清单能解析）。
- 手机包：buildPath 里没有 HD bundle，`PlayerAssets` 不含 HD，`manifests` 不含 `gamereshd` → 运行时 `Versions.GetManifest("gamereshd")` 返回 null → 档位强制降 SD（§3.3）。
- 平板：HD 清单参与构建 → 内置。

### 1.17 其他已核实事实

- `Versions.InitializeAsync()`（`:447-475`）：`Resources.Load<PlayerSettings>("PlayerSettings")` → `PlayerAssets = settings.assets`、`WhiteList = settings.whiteList` → `InitializeOnLoad()` → `new InitializeVersions { manifests = settings.manifests.ToArray(), ... }`。
- `GetBundlesWithGroups`（`:779-`）**忽略 `groupsNames` 参数**，实际是 `var updateBundles = manifest.bundles;`（注释掉了按 group 过滤）。→ 「按需下载一个清单」= 传该 manifest，会下它的全部 bundle。✅ 满足小游戏按需下载需求。
- `Versions.SkipUpdate`（`:57`）：Simulation 下为 true，`GetBundlePathOrURL` 直接走包内（`:597-602`）。
- `ClearVersions`（`Operations/ClearVersions.cs`）遍历 `Versions.Manifests` 收集 `usedFiles` → HD 清单注册后自动纳入清理保护。✅
- `Utility.buildPath = "AssetBundles"`（`Utility.cs:14`）；`EditorUtility.PlatformBuildPath = buildPath + "/" + GetPlatformName()`（`EditorUtility.cs:17-29`）。
- `BuildScript.preprocessBuildBundles` / `postprocessBuildBundles`（`BuildScript.cs:39-40`，调用点 `:791-793`、`:904-906`）是现成的清单级构建钩子。
- `SettingManager`（`Assets/Main/Scripts/Manager/SettingManager.cs`）是全工程 PlayerPrefs 唯一收口（`GetPublicInt/SetPublicInt` 等），用户开关存这里。

---

## 2. 核心方案调整：不做 HD 索引；改为「游戏侧先查后加载」

> ⚠️ **本节已被 §15 修订**：§2.2 的「插件内双查」代码块**作废**（那需要改插件）。最终方案是**游戏侧封装层先查 HD 清单、命中才加载**，插件零改动。§2.1（为什么放弃索引）与 §2.3（取舍）仍然有效。

### 2.1 为什么放弃索引

技术文档 §3 的设计是：清单解析时在 `OnReadAsset` 登记 HD 路径，按 `manifest.name` 归组建成 `HdPathIndex`，`Resolve` 查索引决定是否改写。

核实后有三个硬障碍：

1. `OnReadAsset` 有 early return（§1.6），`customLoadPath` 全仓无人注册，登记代码要插在 return 之前 —— 可行但侵入。
2. `onReadAsset` 是 `Action<string>`，**没有清单边界**。`Manifest.Load` 清空后逐条回调，无法知道一个清单读完 → **按清单归组的索引无法安全重建**。清单被 `Override` 替换时旧条目会残留。
3. `Asset.Cache` 以物理路径为键（§1.2），索引与清单不同步时，行为不可预期。

### 2.2 ~~插件内双查~~（已作废，见 §15.2）

> 以下是**改插件**的做法。零插件改动方案见 **§15.2** —— 游戏侧先用 `Versions.GetManifest("gamereshd").GetAsset(hdPath, out _)` 纯查询，命中才调 `Asset.Load(hdPath)`；未命中直接 `Asset.Load(logicalPath)`。插件看到的永远是清单里真实存在的路径，因此不触发失败路径、不产生 Error 日志与飞书上报。

原设计（保留供对比）：`Versions.GetAsset` 内 **先按 HD 物理路径查所有清单，查不到再按逻辑路径查**。

```csharp
public static bool GetAsset(ref string path, out AssetInfo asset)
{
    GetActualPath(ref path);                       // 现有短名别名，保留

    if (ArtTierService.Current == ArtTier.HD
        && ArtTierPathResolver.IsArtPath(path))    // 只对 Assets/_Art_* 生效
    {
        var hd = ArtTierPathResolver.ToHdPath(path);
        if (hd != null && TryFind(hd, out asset))
        {
            path = hd;                             // 命中，改写
            return true;
        }
        // 未命中 → 落回逻辑路径（HD 未覆盖 / HD 清单未注册，都是正常态，不打 Error）
    }

    return TryFind(path, out asset);
}

private static bool TryFind(string path, out AssetInfo asset)
{
    foreach (var item in NameWithManifests)         // 原 :649-655 逻辑
        if (item.Value.GetAsset(path, out asset)) return true;
    asset.id = -1; asset.bundle = -1;
    return false;
}
```

### 2.3 双查 vs 索引

| 维度 | 双查 | 索引 |
|---|---|---|
| 额外内存 | 0 | 每条 HD 资源一个 string |
| 清单不同步 | **不可能**，查的就是清单本身 | 可能，需检测 + 回退 |
| 清单重载 / Override | 天然正确 | 需处理归组与清理边界 |
| 改 `OnReadAsset` | 不需要 | 需要（且要绕过 early return） |
| 额外开销 | HD 档位下每张 `_Art_` 图多一次 `Dictionary.TryGetValue`（O(1)，未命中极快） | 一次 HashSet 查询 |
| 「清单漏打」可观测性 | **丢失**（未覆盖与漏打不可区分） | 可检测 |

**取舍**：接受丢失运行时可观测性，把它移到构建期（§8 体检本来就要查「白名单内缺 HD」「未覆盖清单」）+ 定档阶段（§3.3：HD 清单整体没注册 → 降档 + 一条日志）。这比逐资源检测更准、更省，且玩家侧行为永远正确 —— 「查不到 HD 就用 SD」对玩家没有坏结果。

性能：非 `_Art_` 路径（prefab、lua、datatable、shader）走 `IsArtPath` 前缀判断后直接跳过，零额外开销。

### 2.4 编辑器 / Windows 分支

编辑器 Simulation 下 `Versions.GetAsset` 仍要求路径在清单里（`Asset.LoadInternal` 返回 false 就 return null，`Asset.cs:160-172`）。而 `EditorAsset.Create` 还会 `File.Exists` 抛异常（§1.15）。

→ 按 **§15.8 方案 A**：编辑器下**不用清单，直接扫磁盘** `Assets/_Art_*_HD/` 建路径集合，命中才 `Asset.Load(hdPath)`。因为先查过磁盘，`EditorAsset.Create` 的 `FileNotFoundException` **永不触发**。

Windows 打包后走 AB（`IsSimulation = false`），需要 HD 清单参与构建才能选 HD。Windows 包默认**内置 HD**（PC 磁盘不缺这点空间），用户开关才有意义。

Windows 打包后走 AB（`IsSimulation = false`），需要 HD 清单参与构建才能选 HD。Windows 包默认**内置 HD**（PC 磁盘不缺这点空间），用户开关才有意义。

---

## 3. 模块边界与定档

```
DeviceFormDetector        取数（平台 API）与判定（纯逻辑）分离，可单测
ArtTierBuildConfig        构建期写死：phone=SD / tablet=HD / windows=可选 / editor=可选
ArtTierUserOverride       本地设置（SettingManager）+ 例外表（机型名单）
        ↓
ArtTierService.Current    启动早期定档一次，输出档位 + 判定原因；之后只读
        ↓
ArtTierPathResolver       纯函数：IsArtPath / ToHdPath / ToLogicalPath
        ↑
Versions.GetAsset         唯一改写出口（双查，§2.2）
        ↓
ResourceManager.LoadSprite  加载层失败回退（§5）
```

### 3.1 类型

| 名称 | 取值 | 说明 |
|---|---|---|
| `ArtTier` | `SD` / `HD` | 资源档位 |
| `DeviceForm` | `Unknown` / `Phone` / `Tablet` / `Desktop` | 设备形态 |
| `TierReason` | `BuildFixed` / `Detected` / `Override` / `NoHdManifest` / `Fallback` / `NoPlatformInfo` | 定档依据，日志与埋点用。`NoPlatformInfo` = 小游戏平台 API 取不到（§14.3.1） |

### 3.2 定档顺序（优先级从高到低）

```
1. 构建写死（ArtTierBuildConfig）
   ├─ phone 包   → SD，直接结束，不探测
   ├─ tablet 包  → HD，直接结束，不探测
   └─ 其它       → 继续
2. 用户覆盖（ArtTierUserOverride）
   ├─ Editor / Windows：读开关（默认 Auto）
   ├─ 移动端：仅测试包 / 设置项暴露
   ├─ 小游戏：**整步跳过，不启用**（§14.6）
   └─ 命中 → 用覆盖值，reason = Override
3. 例外表（phoneModels / tabletModels，按 SystemInfo.deviceModel 匹配）
   ├─ 原生：按 deviceModel 匹配
   ├─ 小游戏：**不适用**。小游戏只允许用「已取到的 model 字段」做补充判据，
   │          model 取不到 → 白名单不生效（§14.3.1）
   └─ 命中 → 用表值，reason = Detected
4. 探测（DeviceFormDetector）
   ├─ 原生：Tablet → HD；Phone / Unknown / Desktop → SD，reason = Detected
   └─ 小游戏：三门 AND（形态 + 性能 + 内存），任一字段取不到 → SD（§14.3）
5. HD 清单可用性校验（§3.3）
   └─ 档位 HD 但 Versions.GetManifest("gamereshd") == null → 降 SD，reason = NoHdManifest
```

**顺序的理由**：构建写死最高，因为包里没有 HD 时探测无意义（功能文档 §2 已定）。用户覆盖在探测之前，因为要能自救（功能文档 §3.3）—— 但小游戏不启用（§14.6）。

### 3.3 HD 清单可用性校验（替代逐资源索引检测）

定档为 HD 后立刻查一次 `Versions.GetManifest("gamereshd")`（`Versions.cs:143-151`）：

- `null` → HD 清单没注册（手机包、HD 下载失败、清单被清）→ **降 SD**，记一条 Info 日志（不是 Error，这是预期路径）。
- 非 null → HD 生效。

这一步必须放在**清单初始化完成之后、任何美术加载之前**。`ResourceManager.Initialize`（`:104`）的 `completed` 回调是天然挂点。

### 3.4 设备形态判定

**取数层**（`DeviceFormDetector` 只做取数，不判定）：

| 平台 | 取什么 | 怎么取 |
|---|---|---|
| Android / iOS | 屏幕像素、`Screen.dpi`、`SystemInfo.deviceModel`、`SystemInfo.deviceType` | Unity API |
| 小游戏（微信/抖音/TapTap/4399） | `mg_GetDeviceSnapshot` 快照：`platform` / 短边 / `isTablet` / `benchmarkLevel` / `modelLevel` / `memorySize` / `deviceScore` | **JS 桥，Unity API 不可用，见 §14.1** |
| Editor / Windows | `SystemInfo.deviceType` | Unity API |

**判定层**（纯函数，输入是取数结果，输出 `DeviceForm` + 依据）：

- iOS：`deviceModel` 以 `iPad` 开头 → Tablet；以 `iPhone` 开头 → Phone。无折叠形态。
- Android：短边 dp ≥ 600 → Tablet（对应 sw600dp）。dp = 像素 / (dpi / 160)。`Screen.dpi` 为 0 或异常时 → 落机型表兜底 → 仍取不到 → Unknown。
- 小游戏：短边逻辑像素 ≥ 600 → Tablet。参照值：iPhone 短边最大 440；Android 手机 360–412；iPad mini 744；iPad 768–834；Android 平板 600–800。折叠屏展开 673–841 会落进 Tablet，**默认接受**（大屏本就该清晰），例外表可改。**小游戏还要过性能门和内存门，见 §14.3–14.4。**
- `deviceType == Desktop` → `DeviceForm.Desktop`（Editor / Windows），不参与自动定档，走用户开关。
- 拿不准 / 取不到 → Unknown → SD。

**阈值必须单测覆盖**：短边 430 / 599 / 600 / 744 / 834；iPad / iPhone 机型串；dpi = 0；取不到数据。

---

## 4. 路径解析（纯函数）

### 4.1 签名与语义

| 签名 | 语义 |
|---|---|
| `bool IsArtPath(string path)` | 是否 `Assets/_Art_` 开头且第二段**不**以 `_HD` 结尾 |
| `string ToHdPath(string logical)` | `Assets/_Art_X/...` → `Assets/_Art_X_HD/...`；非 `_Art_` 前缀或已带 `_HD` → `null` |
| `string ToLogicalPath(string hd)` | 反向；非 `Assets/_Art_*_HD/` → `null` |

规则：镜像根目录，相对路径 / 文件名 / 扩展名与 SD 完全一致。HD 目录只放有高清版的资源，不放 prefab / 脚本 / 非图片文件。

```
Assets/_Art_LianLian/UI/Panel_Shop.png      ← SD，也是唯一逻辑地址
Assets/_Art_LianLian_HD/UI/Panel_Shop.png   ← HD
```

业务、Lua、prefab、`UIAssets` / `VFXAssets` / `SoundAssets` 常量表**一律只写 SD 路径，不出现 `_HD` 字样**。

### 4.2 不变式（写成 EditMode 单测）

1. `ToHdPath` / `ToLogicalPath` 互为逆函数（对合法输入）。
2. 对空串、`null`、非 `_Art_` 路径、已带 `_HD` 的路径返回 `null`，**不抛异常**。
3. 逻辑地址空间里永不出现 `_HD` 字样。
4. `IsArtPath(ToHdPath(p)) == false`（HD 路径不是逻辑路径）。
5. 双查对同一逻辑路径的结果要么是入参，要么是 `ToHdPath(入参)`。
6. `ToHdPath` 幂等：`ToHdPath(ToHdPath(p)) == null`。

### 4.3 性能

`IsArtPath` 只做前缀 + 单段后缀判断，无分配。`ToHdPath` 分配一个新 string（`string.Replace` 或手工拼接）。HD 档位下每张 `_Art_` 图多一次分配。

可选优化：`Dictionary<string, string>` 缓存 `logical → hd` 映射（只缓存命中的）。缓存不引入正确性风险（映射是纯函数），但要确认条目数有界（= HD 资源数，量级千级，可接受）。**V1 不做，测量后再定。**

---

## 5. 加载失败回退（两层）

> ⚠️ **已按 §15 重写**：本节原基于「插件内双查」，现改为**游戏侧封装层**的两层回退。插件零改动。

### 5.1 寻址层（游戏侧 `ArtTierLoader`，先查后加载）

关键点：**先纯查询，命中才加载**，因此插件的失败路径永远不会被 HD 未覆盖触发。

```csharp
public static class ArtTierLoader
{
    /// <summary>逻辑路径 → 实际要加载的路径（HD 档位 + _Art_ + HD 清单里有 → HD 路径）</summary>
    public static string Resolve(string logicalPath)
    {
        if (ArtTierService.Current != ArtTier.HD) return logicalPath;   // SD 档位：完全透传
        if (!ArtTierPathResolver.IsArtPath(logicalPath)) return logicalPath;

        var hd = ArtTierPathResolver.ToHdPath(logicalPath);
        if (hd == null) return logicalPath;

        // 关键：纯查询，无副作用（Manifest.cs:555-557 失败只 return false）
        if (ArtTierManifest.Hd != null && ArtTierManifest.Hd.GetAsset(hd, out _)) return hd;
        if (ArtTierManifest.ContainsDisk(hd)) return hd;                 // 编辑器扫盘模式（§15.8）

        return logicalPath;                                             // 未覆盖 → 静默落回 SD
    }

    public static VEngine.Asset Load(string logicalPath, Type type)
        => VEngine.Asset.Load(Resolve(logicalPath), type);

    public static VEngine.Asset LoadAsync(string logicalPath, Type type, Action<VEngine.Asset> completed = null)
        => VEngine.Asset.LoadAsync(Resolve(logicalPath), type, completed);
}
```

**为什么这解决了旧方案的三个问题**：

| 旧问题 | 现在 |
|---|---|
| 插件 `Asset.LoadInternal` 失败会 `LogErrorWithPost`（打 Error + 上报飞书） | **不触发** —— 传给 `Asset.Load` 的路径一定在清单里 |
| `Asset.Cache` 键语义混乱 | 键就是最终路径，天然正确 |
| 需要 `[ThreadStatic]` bypass 标记（原 §5.3） | **不需要** —— 回退靠「换一个路径再调一次」，不靠跳过改写 |

原 §5.3 的 `[ThreadStatic] tierBypassDepth` 方案**作废**（那是插件内双查的配套）。

### 5.2 加载层（`ResourceManager.LoadSprite`，`ResourceManager.cs:1314`）

改造后顺序：

```
1. 补 .png（:1326-1330，不变）
2. raw = spritePath
3. req = ArtTierLoader.Load(spritePath, typeof(Sprite))    ← 内部已做寻址层回退
4. if (req == null || req.isError):
     req = VEngine.Asset.Load(raw, typeof(Sprite))         ← 强制 SD 再试一次（HD bundle 损坏时）
5. if 仍失败 && !defaultSprite.IsNullOrEmpty():
     req = VEngine.Asset.Load(defaultSprite + ".png")      ← 现有兜底（:1338-1347，不变）
6. if 仍失败: 打日志（:1337-1340，不变）
```

第 3 步已经处理了「HD 未覆盖」，第 4 步只负责「HD 命中但 bundle 加载失败」—— 两次语义不重叠。

### 5.3 图集回调

`OnAtlasRequested`（`ResourceManager.cs:765-779`）同样处理，**并修掉 §1.5 的 NRE**：

```
1. atlasPath = 经 ArtTierLoader.Resolve 取路径
2. req = VEngine.Asset.Load(atlasPath, typeof(SpriteAtlas))
3. if (req != null && !req.isError) → callback(req.asset as SpriteAtlas); return
4. 失败 → 按 SD 路径（AtlasRootPath 原值）再取一次
5. 都失败 → callback(null)（现状）
```

**第 3 步的 null 检查是必须的**，与 HD 无关也要加 —— `Asset.Load` 清单查不到时返回 **null**（`Asset.cs:160-172`），现有代码直接 `.isError` 会空引用。这是现存隐患。

### 5.4 失败降级矩阵

| 情形 | 行为 | 用户感受 |
|---|---|---|
| HD 覆盖集里没有这张图 | 用 SD（§5.1 静默落回，**零日志**） | 正常 |
| HD 清单没注册 | 定档阶段降 SD（§3.3） | 全程 SD，正常 |
| HD 图 bundle 缺失 / 损坏 | 按 SD 再加载一次（§5.2 第 4 步） | 这张略糊，其余高清 |
| HD bundle 被整体删掉 | 逐张回退 SD | 不黑图不崩 |
| 设备误判 | 设置里手动切档，重启生效 | 可自救 |
| 同一进程内切档 | **禁止**（§1.2），按缺陷处理 | — |

## 6. 构建期：清单与分组

### 6.1 清单资产

新增 `Assets/Editor/VEngine/Data/GameResHD.asset`（`VEngine.Editor.Manifest`，结构同 `GameRes.asset`），`m_Name: GameResHD`。

**命名规则（§1.4）**：HD 清单名 = SD 清单名 + `HD` 后缀，**无下划线**。运行时经 `Versions.CreateManifest`（`Versions.cs:190`）强制 `ToLower()` → `gamereshd`。

**因为 `gamereshd` 是 `gameres` 的超串，`IsChanged` 与 `UpdateVersion` 的 `Contains` 必须改成精确匹配**（§15.2 #2 #3），否则清单不加载 / 下不下来。

### 6.2 分组生成（Editor 工具，不手配）

按 `Assets/_Art_{ns}_HD` 目录镜像自动生成 group：

- group 名 = 目录名去掉 `Assets/`（如 `_Art_LianLian_HD`）。
- group 内 asset entry = `Assets/_Art_{ns}_HD/{子目录}`（按现有 `_Art_Demo.asset` 的写法：`bundleMode: 6` = `PackByTopSubDirectoryOnly`，`path: Assets/_Art_Demo/UI`）。
- group 的 `manifest` 指向 `GameResHD`。
- `readOnly: 1`、`autoStrip: 0`（HD 资源都是运行时按路径加载，没有 prefab 依赖来源，**不能开 autoStrip**，否则会被 strip 掉）。

SD 现有 group 完全不动。

### 6.3 bundle 名

由 §1.10 自动得到：`gamereshd__art_lianlian_hd*.bundle`。无需额外后缀。

### 6.4 构建脚本适配

| 位置 | 现状 | 需要 |
|---|---|---|
| `BuildScript.BuildBundles(manifestNames, ...)`（`:159`） | 已支持按清单名筛选 | 直接用 |
| `BuildScript.BuildBundles()`（`:44`） | 全量 | 保持全量（含 `gamereshd`），供平板/Windows |
| `SaveManifestVersion()`（`:236`） | 遍历 `settings.manifests` 全量 | 手机包预设要排除 `gamereshd` |
| `ClearHistory()`（`:1068`） | 遍历 `settings.manifests` 全量 | 按预设的构建范围适配 |
| `Settings.CopyToStreamingAssets()`（`:163`） | 全量 copy `*.bundle` + 全量写 `config.manifests` | **手机包预设：copy 后从 `config.assets` 与 `config.manifests` 剔除 `gamereshd*`**（§7.2） |
| `preprocessBuildBundles` / `postprocessBuildBundles`（`:39-40`） | 现成清单级钩子 | 用于分组自动生成与校验 |

### 6.5 HD 清单的 `appVersion`

`Build.CreateManifest()`（`Editor/Classes/Settings/Build.cs:239-253`）按 `activeBuildTarget` 写 `manifest.appVersion`。HD 清单与 SD 清单**必须用同一个 `bundleVersion` 构建**，否则运行时无法判断兼容。

---

## 7. 打包形态

### 7.1 预设矩阵

| 预设 | 目标 | 默认档位 | 构建清单 | `PlayerSettings.manifests` | `PlayerSettings.assets` | 用户拿到什么 |
|---|---|---|---|---|---|---|
| **phone** | Android / iOS | SD（写死） | GameRes、DataTable | 不含 gamereshd | 不含 gamereshd bundle | 全程 SD，包体不变 |
| **tablet** | Android / iOS | HD（写死） | GameRes、DataTable、**GameResHD** | 含 gamereshd | 含 gamereshd bundle | 装好即高清，不下载不弹窗 |
| **windows** | Standalone | 可选（默认 SD） | 三者全 | 含 gamereshd | 含 gamereshd bundle | 设置里切档，重启生效 |
| **minigame** | WebGL → 微信 | auto（探测） | GameRes、DataTable | 不含 gamereshd | 不含 gamereshd bundle | 平板首次按需下载；手机零流量 |

Editor 不出包，`DefaultSettings.manifests` 始终含 `gamereshd`（§1.16）。

### 7.2 phone 包剔除 HD 的具体做法

1. 打包前：`DefaultSettings.manifests` **保持含 `gamereshd`**（编辑器要用）。
2. 构建：只 `BuildBundles(["GameRes", "DataTable"], ...)` → `PlatformBuildPath` 里不产出 gamereshd bundle。
3. `CopyToStreamingAssets()` 之后：把 `PlayerSettings.manifests` 里的 `gamereshd` 去掉（`config.manifests` 被全量覆写，Settings.cs:255），并确认 `config.assets` 里没有任何 `gamereshd_*` bundle。
4. 门禁（§8）：`PlayerSettings.asset` 与 `StreamingAssets` 里不得出现 `gamereshd` 字样。

**为什么不靠 `packageResManifest`**：§1.13，该机制运行时未启用。

**为什么不能只靠「不挂清单」**：§1.12，`CopyToStreamingAssets` 全量 copy `*.bundle`，只要 buildPath 里有 gamereshd bundle 就会进包。

### 7.3 平板包内置 HD

1. `BuildBundles(["GameRes", "DataTable", "GameResHD"], ...)`。
2. `CopyToStreamingAssets()` 全量 copy，`PlayerSettings.manifests` 含 `gamereshd`。
3. `ArtTierBuildConfig` 写死 HD，运行时跳过探测。
4. 平板包体积 ≈ 手机包 + gamereshd 增量。体检输出增量体积，作为「是否裁剪冗余 SD」的决策输入。**V1 不裁剪**（HD 是覆盖集，未覆盖资源只有 SD，裁掉 SD 就没法回退）。

### 7.4 图集

HD 图集独立资产：`Assets/Main/Atlas/HD/{name}.spriteatlas`，与 SD 同名。

- `OnAtlasRequested` 里的 `AtlasRootPath`（`ResourceManager.cs:758`）不再写死单一路径，改经 resolver。
- **HD 图集与它引用的 HD 图必须在 `gamereshd` 清单的同一个 group**（§1.11），否则纹理双份。
- HD 图集打包尺寸上限可比 SD 大一档，具体值随实测调。
- 当前无 `.spriteatlas` 存量（图集回调已注册但无图集可请求），零兼容负担。

### 7.5 小游戏按需下载

- **触发**：定档 HD + `Versions.GetManifest("gamereshd") == null` + 本次会话未拒绝。
- **位置**：清单更新之后、任何 UI prefab 或图加载之前，**新增独立 loading 状态**，不塞进已有界面流程。
- **顺序**：定档 → 查本地 HD → 未就绪：询问用户 → 下载清单与 bundle → 校验 → 注册清单 → 进游戏。
  - 清单：`ManifestFile.LoadAsync("gamereshd", builtin: false)` → `DownloadManifestFile`（注意 §1.4 的命名风险）。
  - bundle：`Versions.GetBundlesWithGroups(new[]{ hdManifest }, null)`（`:779`，会下该清单全部 bundle）+ 现有 `DownloadBundle` 管线，带进度。
  - 注册：`Versions.Override(manifest)`。
- **取消 / 失败**：档位降回 SD，走原流程进游戏。下次启动再提示。
- **存储**：落现有下载目录 `Versions.GetDownloadDataPath`（`:270`）。
- **兼容**：`manifest.appVersion` 与包内不一致 → 丢弃本地 HD 缓存，按未就绪处理。
- **不会出现「半套 HD」**：双查方案下，没注册就解析不到 HD，天然原子。
- **手机**：定档 SD，流程走不到这一段，零流量零弹窗。
- **版本对齐**：SD 热更与 HD 热更独立发版；「SD 变了 HD 没重出」由 §8 体检在上传 HD 前拦住。
- **约束不变**：首包 ≤ 20MB、内存 ≤ 512MB（`wechat_mini.md:175,177`）。HD 纹理内存约 SD 的 4 倍 → 图集总量预算 + 单图上限，超预算不出 HD。

### 7.6 与现有小游戏分支的关系

工程当前在 `feature/minigame-step0` 分支，P0 未解：WebGL 基线链接失败（`xlua_webgl.cpp` 缺多个 C 扩展源码）。**HD 的小游戏按需下载（P3）依赖 WebGL 基线先跑通**，不要把两者绑在一个迭代里。

---

## 8. 体检与门禁（Editor）

| 检查项 | 判定方式 | 级别 |
|---|---|---|
| 白名单内缺 HD | SD 有、`_HD` 无 | Error |
| 尺寸非 2× / 比例不同 | 读两次导入的原始尺寸 | Error |
| border 非 2× | 读 `spriteBorder` | Error |
| PPU 非 2× | 读导入 PPU | Error |
| 孤儿 HD | `_HD` 有、SD 无 | Error |
| HD 比 SD 小 | 尺寸比较 | Error |
| 单边超上限 | HD 最大边与上限比 | Error |
| HD 过期 | 出 HD 时记 SD 内容 hash，SD 现值不同即过期 | Error（上传 HD 前） |
| prefab 烘焙 `_Art_*` sprite | 扫 prefab 的 Image / SpriteRenderer 引用 | Error |
| HD 目录混入非图片文件 | 扫目录 | Error |
| HD group 缺失 | `_Art_*_HD` 目录没有对应 group 或不在 `gamereshd` 清单 | Error |
| HD 图集与图不同清单 | 扫 `.spriteatlas` 依赖的图所在清单（§1.11） | Error |
| phone 包泄漏 HD | `PlayerSettings.asset` / `StreamingAssets` 出现 `gamereshd` | Error（phone 预设） |
| 清单命名违规 | 清单名含下划线（§1.4） | Error |
| **绕过封装直调插件加载** | 扫源码：`CS.VEngine.Asset.Load` / `VEngine.Asset.Load`（§15.5） | Error |
| **插件目录被改动** | `git diff --stat Assets/Main/Scripts/3rdParty/XAssetPro/` 非空（§15.11） | Error |
| 未覆盖清单、覆盖率、HD 增量体积 | 统计 | Info |

**门禁**：App 平板包与 HD 上传前必须 0 Error；phone 包必须 0 Error（含泄漏检查）。

### 8.1 前置条件（不是体检项）

按用户口径（§1.8），`Assets/GUI/` 测试目录已删除；`Assets/Main/Sprites/` 是直接打包进首包的存量资源目录（代码写死路径 / splash 开屏相关），**不属于本方案范围**，不做迁移、不做门禁、保持现状。

HD 链路用现有的 `Assets/_Art_Demo` 即可验证。业务侧把真实美术资源放进 `Assets/_Art_{ns}/` 按自身节奏推进。

**约束（`_Art_` 下的资源必须遵守）**：`_Art_` 下的图必须**显式建 group**，不能只靠 prefab 依赖被 `AutoGrouping` 收集（§1.9），否则清理烘焙引用时会掉出打包。验证工具：`CheckAssetDuplicate` / `DumpGroupAssetPath`。

---

## 9. 埋点

- 登录上报（`LoginMessage.cs:57` `phone_screen` 旁、`:202` `phone_model` 旁）增加：`art_tier`、`device_form`、`tier_reason`。
- 小游戏 HD 下载：开始 / 成功 / 失败 / 取消 / 字节数 / 耗时。用于评估下载转化，决定是否改提示文案或默认行为。
- **不需要**逐资源「HD 命中 / 回退」埋点（双查方案下未覆盖与漏打不可区分，埋了也没意义）。要观测覆盖率看体检报表。

---

## 10. 测试要点

### 10.1 纯函数单测（EditMode，照 `Assets/Editor/UIRecognize/Tests` 惯例）

- `IsArtPath` / `ToHdPath` / `ToLogicalPath`：往返；空串、`null`、非 `_Art_` 路径、已带 `_HD` 的路径、大小写、含 `_HD` 但不在第二段的路径（如 `Assets/_Art_X/UI/_HD_foo.png`）。
- §4.2 六条不变式。
- 探测阈值：短边 430 / 599 / 600 / 744 / 834；iPad / iPhone 机型串；`dpi == 0`；取不到数据 → Unknown → SD。
- 回退链：HD 失败 → SD 重试一次 → 仍失败 → `defaultSprite` → 仍失败 → 日志。
- **`ArtTierLoader.Resolve`**：SD 档位透传；HD 档位 + 非 `_Art_` 透传；HD 清单命中 → HD 路径；HD 清单未命中 → 逻辑路径；HD 清单为 null → 逻辑路径。
- **`ArtTierManifest`**：清单文件不存在 / `assets.Count == 0` → 不注册、返回 false；正常 → `Versions.GetManifest("gamereshd")` 非空。
- **小游戏判定（§14.3.1）**：每个字段取不到（`null` / `-1` / `0` 未知语义 / API 不存在 / 抛异常）→ SD。四个平台各一组用例。

### 10.2 集成

- **先查后加载**：HD 档位下命中 HD 时 `pathOrURL` 是 HD 物理路径、`Asset.Cache` 键是 HD 路径；未命中时是逻辑路径。**关键：未命中时不得产生任何 Error 日志 / 飞书上报**（旧插件方案会）。
- **插件零改动**：`git diff Assets/Main/Scripts/3rdParty/` 为空（§15.11）。
- §3.3：HD 档位 + `Versions.GetManifest("gamereshd") == null` → 降 SD + Info 日志，不报错。
- §1.5：`OnAtlasRequested` 在清单查不到时**不 NRE**，回调 null。
- **并发安全**：`Resolve` 是同步纯查询，不跨帧、无共享可变状态，并发 `LoadAsync` 不受影响（§5.1 末尾）。
- **绕过封装的入口**（§15.5）：扫 Lua / C# 源码，`CS.VEngine.Asset.Load` / `VEngine.Asset.Load` 直接调用 → 0 处。

### 10.3 流程（功能文档 §7 的 10 个场景，按 §7.1 单包形态重述）

| # | 场景 | 预期 |
|---|---|---|
| 1 | 手机装 phone 包 | 全程 SD，包体不变，`PlayerSettings` 无 gamereshd |
| 2 | 平板装 phone 包 | 仍 SD（包里没 HD，`NoHdManifest`），可玩，略糊，属预期 |
| 3 | 平板装 tablet 包 | 明显更清晰；布局与手机版逐像素一致；九宫格无接缝 |
| 4 | tablet 包断网 | 仍 HD（内置） |
| 5 | 小游戏在手机 | 无 HD 提示，无 HD 流量 |
| 6 | 小游戏在平板首次 | 提示下载 → 完成 → HD；杀进程重进不重复下载 |
| 7 | 小游戏平板取消下载 | SD 正常进；再次进入仍提示 |
| 8 | 只有部分图有 HD | 未覆盖的正常显示 SD，不空白不报错 |
| 9 | 原生设置里手动切档 | 重启后生效；**未重启时不得出现 SD+HD 双份缓存** |
| 10 | HD bundle 被整体删掉 | 逐张回退 SD，不黑图不崩 |
| 11 | Editor 切 HD，HD 目录缺某张图 | 走 SD（扫盘未命中），不抛 `FileNotFoundException`（§15.8 方案 A） |
| 12 | Windows 切 HD | 重启后 HD 生效 |
| 13 | **小游戏设置里找切档入口** | **不存在**（§14.6）；`ArtTierUserOverride` 在小游戏上不启用 |
| 14 | 小游戏平台 API 全取不到 | **SD**，reason = `NoPlatformInfo`（§14.3.1） |
| 15 | 小游戏某个字段取不到 / 抛异常 / 值为「未知」 | **SD**，不做兜底猜测 |
| 16 | 小游戏 `benchmarkLevel === 0`（跑不动小游戏） | **SD**，且字段不被 `\|\|` 吞成空串（§14.5 问题 2） |
| 17 | HD 清单文件缺失 / 为空 | `ArtTierManifest` 不注册 → 定档降 SD（`NoHdManifest`），全程正常 |

---

## 11. 分期

| 期 | 内容 | 出口标准 |
|---|---|---|
| **P0** | **零插件改动**（§15）：`ArtTierPathResolver` + `ArtTierService` + `ArtTierManifest` + `ArtTierLoader` + `OnAtlasRequested` null 修复 + 埋点。HD 清单不注册 / 档位恒 SD | **`git diff` 插件目录为空**；全平台行为与现状完全一致，回归通过；`OnAtlasRequested` 不再 NRE |
| **P1** | `GameResHD` 清单 + group 自动生成 + 体检工具 + 目录/导入规则 | 体检 0 Error；HD 目录约定落地 |
| **P2** | phone / tablet / windows 三预设，`CopyToStreamingAssets` 适配，门禁 | 平板装 tablet 包即 HD；phone 包零 `gamereshd` 泄漏 |
| **P3a** | 小游戏取数桥 + 四平台判定 + 单测（§14.9） | 四平台快照字段正确；取不到字段 → SD |
| **P3b** | 小游戏 HD 清单上 CDN、下载引导、缓存校验（§7.5） | 平板按需下载成功；取消/失败可 SD 进；手机零流量 |
| **P4** | TMP 字体档位、Spine 图集、序列帧与特效、3D 贴图、1.5× 中间档 | 另立项 |

**P0 的关键**：`ArtTierLoader` 在档位 SD 时**直接透传 `VEngine.Asset.Load`**，不做任何查询与改写 → 行为与现状逐字节一致，且插件零改动（§15）。

**P-1 已删除**（原「美术图迁进 `_Art_`」）：按用户口径，`Assets/GUI/` 测试目录已删除；`Assets/Main/Sprites/` 是首包内嵌资源目录（代码写死 / splash 开屏相关），保留不动、不属于本方案范围（§1.8）。HD 链路用现有的 `Assets/_Art_Demo` 即可验证。

---

## 12. 风险

| 风险 | 应对 |
|---|---|
| **清单名子串匹配**（§1.4）：`gamereshd` 与 `gameres` 互相 `Contains` 命中 → `IsChanged` 比错版本号、HD 清单不加载 | **HD 清单不走 `DownloadManifestFile`**：游戏侧 `ArtTierManifest` 自己 `Manifest.Load` + `Versions.Override`（§15.3），绕开三处匹配，插件零改动 |
| **双查丢失「清单漏打」可观测性**（§2.3） | 移到构建期体检 + 定档阶段查 `GetManifest("gamereshd")` |
| **`OnAtlasRequested` NRE**（§1.5），HD 放大触发率 | P0 一起修，加 null 检查 |
| **寻址层回退缺失**（§1.3）：HD 清单漏打 → 整张图黑 | 回退必须在 `Versions.GetAsset` 内，不能只放 `LoadSprite` |
| **HD 图集与图不同清单 → 纹理双份**（§1.11） | 体检检查；HD 图集与图同 group |
| **phone 包泄漏 HD**（§1.12 全量 copy） | 打包后剔除 + 门禁扫 `PlayerSettings` / `StreamingAssets` |
| **`_Art_` 下资源只靠 prefab 依赖被 Auto 分组收集**（§1.9） | `_Art_` 下的图必须显式建 group，否则清烘焙引用时会掉出打包 |
| 编辑器 `EditorAsset.Create` 抛 `FileNotFoundException`（§1.15） | 双查未命中即落回 SD，不会走到 `Create` |
| 两档资源漂移（只改 SD 没重出 HD） | 体检「过期」项 + 上传前门禁 |
| 平板包体积上涨 | 先实测；不可接受再做裁剪或降 HD 覆盖。V1 不裁剪 |
| 小游戏 HD 纹理内存 4 倍 | 图集总量预算 + 单图上限；超预算不出 HD |
| 折叠屏误判（原生） | 例外表 + 设置里手动开关（小游戏无开关，§14.6） |
| 打包机内存（HD 图集烘焙） | 分批出包，HD 按命名空间拆批 |
| 同一进程内切档导致双份缓存（§1.2） | 切档必须重启，违反按缺陷处理 |
| **改插件引入回归**（§15） | P0 先只改两处 `Contains`，加单测；改动前跑一遍全平台打包回归 |
| P3 依赖 WebGL 基线（§7.6） | P3 单独排期，不与 WebGL 修复绑定 |

---

## 13. 待决

- **单包 vs 双包**：本需求口径是「打包后按设备判定」（单包）。单包下手机也要为 HD 付出下载流量/磁盘（若走按需下载）或包体（若内置）。需确认：手机包是否接受「HD 清单按需下载」这一中间形态（phone 预设不内置 HD，运行时探测到平板才下载）。这是本文与功能文档 §6 最大的分歧点。
- **Editor / Windows 切档是否允许不重启**：技术上编辑器 Simulation 下 `ResourceManager.ClearVersions()`（清 `Asset.Cache` / `Bundle.Cache`）后切档可行，但 `UnityUIExtension.AllRefs` 持有的 Asset 引用会失效、已显示的 Image 不刷新。建议 Editor 也要求重进 Play，提供「切换并重进 Play」菜单项。
- 倍数：固定 2×，还是大图 1.5×、小图 3×？先按 2×。
- HD 覆盖范围：全量出还是按白名单？按白名单起步，体检给覆盖率。
- 平板包是否剔除冗余 SD 减包体？V1 不剔。
- 折叠屏归手机还是平板？默认判平板，例外表可改。
- 小游戏是否限 Wi-Fi 下载、是否自动开始？默认提示后用户确认，不限网络。
- HD 图集总量预算数值？待实测后定。
- `.spriteatlas` 与 `excludeFiles` 的关系（§1.11 待核实项）需在实现前确认。
- 是否需要 `ToHdPath` 结果缓存（§4.3）？测量后定。
- ~~**改插件的范围是否接受**~~ **已解决（§15）**：零插件改动方案成立。核实到 `Versions.GetManifest` / `Manifest.GetAsset` / `Manifest.Load` / `Versions.Override` / `FuncCreateManifest` 全是 public，且查询失败零副作用 → 改用「游戏侧先查后加载」，插件 0 行改动。唯一额外成本是 HD 清单的下载/热更需要游戏侧自己做（P3b）。

---

## 14. 小游戏四平台档位判定（微信 / 抖音 / TapTap / 4399）

> 本节回答「小游戏跑在什么样的机器上，决定是否用 HD」。结论：**小游戏不能沿用原生的判定路径**，取数必须走 JS 桥，判定要多一道性能门和内存门。

### 14.1 🔴 前提：Unity WebGL 的 `SystemInfo` 在小游戏宿主里不可用

| Unity API | 小游戏里的实际表现 | 能否用于定档 |
|---|---|---|
| `SystemInfo.deviceType` | WebGL 下常返回 `Desktop`（Unity 官方明确「WebGL 不支持移动端浏览器」） | ❌ 不可用 |
| `Application.isMobilePlatform` | Android WebGL 返回 true，但 **iPad Safari 返回 false** | ❌ 不可靠 |
| `SystemInfo.deviceModel` | WebGL 下常返回 `"Desktop"` / 空 | ❌ 不可用 |
| `SystemInfo.systemMemorySize` | **返回 asm.js / WASM 堆的当前大小，不是设备物理内存** | ❌ 绝对不能用 |
| `SystemInfo.graphicsMemorySize` | 同上，WebGL 无真实值 | ❌ 不能用 |
| `Screen.dpi` | WebGL 无可靠值 | ❌ 不能用 |

**这是最容易踩的坑**：如果照原生 §3.4 的写法用 `SystemInfo.systemMemorySize` 做内存门，小游戏上拿到的是 WASM 堆大小（几百 MB 且会随内容增长），判定结果完全无意义。

→ **小游戏档位判定的所有输入必须来自 JS 桥快照**，Unity 侧 API 只作为「桥不可用」时的降级（降级即 SD）。

### 14.2 四平台 JS API 能力矩阵（已核对官方文档）

| 能力 | 微信 `wx.*` | 抖音 `tt.*` | TapTap `tap.*` | 4399 `gamebox.*` |
|---|---|---|---|---|
| 设备信息入口 | `wx.getDeviceInfo()`（2.20.1+） | `tt.getSystemInfoSync()` | `tap.getDeviceInfo()` | 未公开，本次只做架构 |
| 屏幕逻辑像素 | `wx.getWindowInfo()` | `screenWidth/Height` | `tap.getWindowInfo()` | 同上 |
| `platform` 取值 | `ios`（**含 iPad**）/ `android` / `ohos` / `ohos_pc` / `windows` / `mac` / `devtools` | `ios` / `android` / `openHarmony` / `devtools` | `ios`（**含 iPad**）/ `android` | — |
| **平板标记** | ✅ `isTablet`（**3.18.2+**）、`isFoldable`（3.18.2+） | ❌ 无 | ❌ 无 | ❌ 无 |
| **性能分** | `benchmarkLevel`（`getDeviceInfo`，**3.4.5 起停止维护**）→ 改用 `wx.getDeviceBenchmarkInfo()` 返回 `benchmarkLevel` + `modelLevel`（0 未知 / 1 高 / 2 中 / 3 低） | ✅ **`deviceScore`** `{cpu, gpu, memory, overall}`，`<7.30` 低、`[7.30, 8.51)` 中、`≥8.51` 高，取不到 `-1` | ⚠️ `benchmarkLevel` **iOS 固定 -1、Android 固定 32** | ❌ 无 |
| 内存 | ✅ `memorySize`（2.30.0+） | ❌ 只有 `deviceScore.memory`（**分数不是 MB**） | ✅ `memorySize`（2.30.0+） | ❌ 无 |
| CPU 型号 | `cpuType`（2.29.0+，仅 Android） | ❌ | `cpuType` | ❌ |
| 机型串 | `model` / `brand` | `model` / `brand` | `model` / `brand` | — |
| 重启 | ✅ `wx.restartMiniProgram`（3.0.1+） | ⚠️ 只有 `tt.exitMiniProgram`，未见 restart | ❌ 未见 | ❌ 未见 |

**四个必须记住的坑**：

1. **TapTap 的 `benchmarkLevel` 是固定值**（iOS 恒 `-1`、Android 恒 `32`），零信息量。直接拿它当性能门 → TapTap 全平台都被判成中高端。**必须禁用**。
2. **微信 `platform: 'ios'` 包含 iPad**，抖音/TapTap 同理。**不能靠 platform 判平板**。
3. **微信 `memorySize` 文档写 `string`，实际返回 `number`**（官方 typings issue #27）；且 Windows PC 微信返回字段与文档不符（`model: "microsoft"`、`CPUType` 首字母大写）。解析必须 `Number()` 归一化 + 字段存在性判断。
4. **微信 `benchmarkLevel` 在基础库 3.4.5 起停止维护**，`getDeviceInfo()` 里的值可能失效，必须走 `wx.getDeviceBenchmarkInfo()`；而它是**异步**的。

### 14.3 定档模型：形态 AND 性能 AND 内存（不是原生那套单形态门）

原生是「平板 → HD」。小游戏不能这样，因为：

- iPad 有老机型（A9/A10），HD 4× 纹理可能直接崩；
- 折叠屏展开是大屏但性能可能中端；
- 小游戏跑 WebGL，**iOS 与微信同进程**，OOM 限制远比原生苛刻（微信 iOS：2G RAM 机型约 1G 可用、3G 约 1.4G；抖音 iOS 高性能模式低档机需 <1G）；
- 官方口径：小游戏运行性能约为 App 的 **1/3**。

```
HD = 平台可取数 AND 形态门(大屏) AND 性能门(够用) AND 内存门(够用)
```

### 14.3.1 🔴 铁律：取不到就 SD，不做任何兜底猜测

**需求口径（2026-12-30 定）**：平台 JS API 取不到的信息，**一律按 SD 处理**，不做兜底、不做估算、不查机型表硬猜。能取到的字段才按 §14.4 的正确逻辑判定。

具体到每一层：

| 情形 | 处理 |
|---|---|
| 整个平台命名空间都不存在（`wx` / `tt` / `tap` / `gamebox` 全无） | **SD**，reason = `NoPlatformInfo` |
| 平台存在但某个 API 不存在（低基础库、旧宿主） | 该字段记 `null` → 依赖它的门**不过** → SD |
| API 存在但抛异常 / 超时未回调 | 该字段记 `null` → SD |
| 字段存在但值是「未知」语义（`benchmarkLevel = -1`、`deviceScore = -1`、`modelLevel = 0`） | 视为取不到 → SD |
| 字段存在且值有效 | 按 §14.4 正常判定 |

**不允许**的兜底做法（明确禁止）：

- ❌ 用 `SystemInfo.*` 补 JS 取不到的字段 —— §14.1 已证明 Unity WebGL 下这些值不可用。
- ❌ 用机型白名单硬猜（**唯一的例外见下**）。
- ❌ 「取不到就假设是高端机」。
- ❌ 「上次启动是 HD，这次沿用」。

**机型白名单的唯一合法用途**：作为**已取到 `model` 字段时**的补充判据（TapTap 没有可用性能分，只能靠 `memorySize` + `model`）。`model` 本身取不到 → 白名单不生效 → SD。

**「取不到就 SD」带来的必然结果**：TapTap 因为 `benchmarkLevel` 是固定值、又没有 `deviceScore`，实际能进 HD 的机型会很少。这是**预期行为**，不是缺陷 —— 见 §14.10 待决。

### 14.4 各平台判定表

> 统一前置：**任何一步取不到字段，直接 SD，终止判定。** 下表只描述「取到了」时怎么判。

**微信**

| 步骤 | 判定 |
|---|---|
| 平台门 | `platform` 取不到 → SD。`platform === 'devtools'` → **强制 SD**（开发者工具不该下 HD）。`windows` / `mac` / `ohos_pc` → `DeviceForm.Desktop` → **SD**（小游戏不提供手动切档，§14.6） |
| 形态门 | `isTablet` 取不到 → 回落短边；短边也取不到 → SD。`SDKVersion ≥ 3.18.2` 且 `isTablet === true` → Tablet；否则短边 `min(screenWidth, screenHeight) ≥ 600` → Tablet；折叠屏（`isFoldable`）展开态默认按 Tablet |
| 性能门 | `modelLevel` 与 `benchmarkLevel` **都取不到 → SD**。`SDKVersion ≥ 3.4.5` → `getDeviceBenchmarkInfo()` 的 `modelLevel === 1`（高档）**或** `benchmarkLevel ≥ 30`；低版本用 `getDeviceInfo().benchmarkLevel ≥ 30`。`benchmarkLevel ∈ {-2, 0, -1}` → SD |
| 内存门 | `memorySize` 取不到 → **SD**（不做「视为过」的宽松处理）。`memorySize ≥ 6144`（MB）→ 过 |

**抖音**

| 步骤 | 判定 |
|---|---|
| 平台门 | `platform` 取不到 → SD。`platform === 'devtools'` → SD；`openHarmony` 按 android 处理 |
| 形态门 | 无 `isTablet` → 只用短边；短边取不到 → SD |
| 性能门 | `deviceScore.overall` 取不到或为 `-1` → **SD**。`≥ 8.51`（官方高端线）→ 过；`[7.30, 8.51)` 中端 → **仅当形态=Tablet 时过**；`< 7.30` → 不过 |
| 内存门 | 无 MB 值 → 用 `deviceScore.memory`；取不到 → SD |

**TapTap**

| 步骤 | 判定 |
|---|---|
| 性能门 | **禁用 `benchmarkLevel`**（固定值，零信息量）。且无 `deviceScore` → **性能分维度完全缺失** |
| 形态门 | 无 `isTablet` → 短边；短边取不到 → SD |
| 内存门 | `memorySize` 取不到 → SD；`≥ 6144` → 过 |
| 综合 | 只在「短边 ≥ 600 且 `memorySize ≥ 6144` 且 `model` 命中白名单」时 HD，否则 SD。**`model` 取不到 → SD**。默认最保守 |

**4399**

取数函数留空返回「全字段 null」→ 按 §14.3.1 **恒 SD**。等 SDK 文档到位再补判定逻辑。

### 14.4.1 打包期考虑（本次只记录，不处理）

以下问题在小游戏打包阶段可能出现，**本次不做处理，仅记录**，等 WebGL 基线打通、实际出小游戏包时再评估：

| 记录项 | 说明 |
|---|---|
| HD 清单是否进首包 | 按 §14.7，HD 绝不能进包，只能 CDN。需确认构建管线不会把 `gamereshd` bundle 误打进首包或子包 |
| 子包与 HD 清单的关系 | 微信/抖音的子包大小限制（4MB / 20MB）与 HD 按需下载是两套机制，不要混用 |
| `CopyToStreamingAssets` 全量 copy（§1.12） | 小游戏构建若复用该路径，需确认 `gamereshd*` 被排除 |
| 各平台 CDN 域名白名单 | 微信需在后台配置 downloadFile 合法域名；抖音/TapTap/4399 各有各自的白名单规则 |
| `wx.downloadFile` 单文件 200MB 上限 | 单个 HD bundle 不得超限，必要时按命名空间拆 bundle |
| 本地文件配额 | 微信本地文件 200MB（可申请 1G），HD 缓存总量需设上限与清理策略 |
| 首包大小对小游戏转化的影响 | 抖音官方口径：首包越小转化越好。HD 走按需下载正好不占首包 |

### 14.5 取数桥接层改造（现有 jslib 有三个问题）

现状 `Assets/Plugins/WebGL/WeChatJsLib.jslib:44-56` 的 `wx_GetSystemInfo(key)`：

```js
var info = wx.getSystemInfoSync();
var value = info[k] || '';      // ← 问题 2
```

| # | 问题 | 后果 |
|---|---|---|
| 1 | 只调 `getSystemInfoSync()`（旧 API） | 拿不到 `getDeviceInfo` 的 `isTablet` / `memorySize` / `cpuType`，也拿不到 `getDeviceBenchmarkInfo` 的 `modelLevel` |
| 2 | `info[k] \|\| ''` | **number `0` 和 `false` 会被吞成空串**：`benchmarkLevel === 0`（跑不动小游戏）、`isTablet === false` 全部丢失，判定直接错 |
| 3 | 写死 `wx.` | 抖音 `tt.` / TapTap `tap.` / 4399 `gamebox.` 全部取不到 |

**改法：新增一次性快照接口，不要按 key 单值取。**

```js
// 新增 MiniGameDeviceLib.jslib
mg_GetDeviceSnapshot: function () {
    var api = (typeof wx !== 'undefined') ? wx
            : (typeof tt !== 'undefined') ? tt
            : (typeof tap !== 'undefined') ? tap
            : (typeof gamebox !== 'undefined') ? gamebox : null;
    var s = { host:'', platform:'', sdkVersion:'', model:'', brand:'',
              shortSide:0, longSide:0, pixelRatio:0,
              isTablet:null, isFoldable:null,
              benchmarkLevel:null, modelLevel:null,
              memorySize:0, cpuType:'', deviceScoreOverall:null, deviceScoreMemory:null };
    if (!api) return JSON.stringify(s);
    // 逐字段取值，一律用 != null 判断，禁止 || 短路
    ...
    return JSON.stringify(s);
}
```

C# 侧一次拿 JSON → 反序列化成 `MiniGameDeviceSnapshot`（纯数据）→ 交给纯函数判定层（可 EditMode 单测）。

**异步问题**：`wx.getDeviceBenchmarkInfo()` 是异步的，而定档要在清单初始化后同步完成。解法是在 **`game.js` 启动阶段（Unity 实例化之前）就发起**，结果挂到 `GameGlobal.__mgDevice`；Unity 侧同步读该全局。

**预取未完成 / 回调没回来 → 字段为 `null` → 按 §14.3.1 走 SD。** 不做「等一等」的重试，也不做超时后的兜底猜测 —— 取不到就是 SD。

现有 `Assets/WebGLTemplates/WeChatMiniGame/game.js` 是个空壳（只 `require` + 打日志），需要补这段预取。

### 14.6 🔴 小游戏**不提供**手动切档（需求口径 2026-12-30 定）

**小游戏上玩家不能手动切换 HD。** 定档完全由 §14.3–§14.4 的自动判定决定，没有设置项、没有覆盖开关、没有持久化 override。

理由：

| 平台 | 运行时切档能力 |
|---|---|
| 微信 | 有 `wx.restartMiniProgram`（3.0.1+），技术上可行 |
| 抖音 | 只有 `tt.exitMiniProgram`，退出后不保证回到游戏 |
| TapTap / 4399 | 未见等价 API |

四平台能力不一致，做成「部分平台有、部分没有」会让档位逻辑分叉。而且小游戏上「切 HD」意味着要额外下载一批 bundle，玩家在小游戏里对下载的容忍度远低于原生 App。

→ **小游戏：`ArtTierUserOverride` 整体不启用**（§3.2 的第 2 步「用户覆盖」在小游戏上直接跳过）。§1.2「同一进程内切档禁止」在小游戏上天然满足。

→ 原生（Editor / Windows）的用户自选**保持不变**，两者不冲突。

### 14.7 小游戏 HD 的包体与内存约束（比原生更紧）

| 平台 | 包体限制 |
|---|---|
| 微信 | 主包 ≤ 4MB，总包 ≤ 30MB；本地文件 200MB（可申请至 1G） |
| 抖音 | 普通 20MB；分包主包 ≤ 4MB、单分包 ≤ 20MB、整体 ≤ 20MB；Unity 小游戏首包需 < 100MB（官方建议 WebGL 方案 10MB 量级） |
| TapTap / 4399 | 待核实 |

→ **HD 绝对不能进小游戏包**，只能走 CDN 按需下载（§7.5 的流程不变）。

内存侧：HD 纹理内存 ≈ SD 的 4×，且 WebGL 下纹理还要额外占 WASM 堆。**小游戏必须单独设「HD 图集总量上限」+「单图上限」，阈值比原生更严**，超预算的图不出 HD。参考红线：微信 iOS 2G RAM 机型约 1G 可用、3G 约 1.4G；抖音 iOS 高性能模式低档机 < 1G。

### 14.8 上报缺口

`PlatformWebGL.GetDataFromNative` 目前**恒返回空字符串**（`WeChatJsLib.jslib:66-75` 直接 `var result = ''`），`DeviceManager.GetHandSetInfo()` 在小游戏上拿不到任何东西。要上报 `deviceScore` / `modelLevel` / `memorySize` / `art_tier`，必须先把这个桥补上（§9 的埋点在小游戏上依赖它）。

### 14.9 对分期的调整

原 P3 拆成两段，都排在 WebGL 基线打通之后：

| 期 | 内容 | 出口标准 |
|---|---|---|
| **P3a** | `mg_GetDeviceSnapshot` 桥 + `MiniGameDeviceSnapshot` + 四平台纯函数判定 + 单测。**不做下载**，档位只用于上报 | 四平台快照字段符合官方文档；`benchmarkLevel=0` / `isTablet=false` 不再被吞；TapTap 性能门已禁用 |
| **P3b** | HD 清单上 CDN、下载引导、缓存校验（§7.5） | 平板按需下载成功；取消/失败可 SD 进；手机零流量 |

### 14.10 新增待决

- **TapTap 无可靠性能分**（`benchmarkLevel` 是固定值、且无 `deviceScore`）：在「取不到就 SD」的铁律下，TapTap 只能靠 `memorySize` + `model` 白名单，命中率会很低。**是否接受？还是 TapTap 直接永不上 HD？**（倾向：接受低命中率，因为漏判成 SD 只是略糊，误判成 HD 会崩）
- **4399 只做架构、恒 SD**，确认。
- 性能门阈值：微信 `benchmarkLevel ≥ 30`、抖音 `deviceScore.overall ≥ 8.51`（官方高端线）需实测校准。
- 内存门 `6144MB` 是否过严（会挡掉 4GB 的 iPad 入门款）。注意「取不到就 SD」已经挡掉一批，阈值不宜再叠太严。
- 小游戏 HD 图集总量上限数值：待实测（原生阈值不能直接套）。
- §14.4.1 打包期那批记录项，等小游戏实际出包时逐条评估。

---

---

## 15. 🔴 方案重定：零插件改动，完全可行（2026-12-30 定）

> 需求：能否换一套方案，**不改任何 XAssetPro 插件代码**，只改游戏自己的封装层。
>
> **结论：可以，而且比 §15 旧方案（原「必须改插件」）更安全、更省事。**
> 旧结论是在没摸清插件 public 面的情况下得出的。核实后有三个决定性事实推翻了它。

### 15.1 三个决定性事实

**事实 1：查询接口全是 public，且失败零副作用**

```csharp
// Versions.cs:144
public static Manifest GetManifest(string name)          // 拿清单
// Manifest.cs:539
public bool GetAsset(string path, out AssetInfo asset)   // 纯字典查询
// Manifest.cs:90
public string name { get; set; }
```

`Manifest.GetAsset` 的失败分支（`Manifest.cs:555-557`）只做 `asset.id = -1; return false;` —— **不打日志、不上报、无任何副作用**。而 `Asset.LoadInternal` 的失败分支（`Asset.cs:165`）会 `CommonUtils.LogErrorWithPost`（打 Error + 上报飞书）。

→ **关键推论：游戏侧可以先自己查 HD 清单，查不到就走 SD，全程不触发插件的失败路径。** 旧方案 §15.1 ① 的「失败有副作用」问题，被「先查后加载」彻底绕开 —— 我们根本不会拿一个不存在的路径去调 `Asset.Load`。

**事实 2：`Versions.FuncCreateManifest` 是 public 可写委托，`ManifestFile` 是 public 可继承类**

```csharp
// Versions.cs:75
public static Func<string, bool, ManifestFile> FuncCreateManifest { get; set; }
// Versions.cs:190
return FuncCreateManifest(name.ToLower(), builtin);
```

`ManifestFile.Create` 是 `internal`（`ManifestFile.cs:94`），但 `ManifestFile` 本身 `public`，`OnLoad` / `OnUpdate` / `Override` 全是 `virtual`。`Versions.Override(Manifest)` 也是 public（`Versions.cs:218`）。

→ **游戏侧可以自己写一个 `ArtTierManifestFile : ManifestFile`，完全接管 HD 清单的加载**，绕开 `DownloadManifestFile` 的 `Contains` 子串匹配和 `Override` 改名逻辑（§1.4 的两个坑）。

**事实 3：`Asset.Cache` 是 public，游戏侧可完全自管**

```csharp
// Asset.cs:29
public static readonly Dictionary<string, Asset> Cache = new Dictionary<string, Asset>();
```

→ 游戏侧可以用自己的 key 管理档位缓存，不必依赖插件内部 key 语义。

### 15.2 核心机制：路径在游戏侧改写，插件看到的永远是「正确的路径」

旧方案要在插件的 `Versions.GetAsset` 里做双查（因为担心游戏侧改路径会让插件找不到）。**这个担心是多余的**：

```
游戏侧封装层                          插件（完全不动）
─────────────────────────────────────────────────────────
LoadArt(logicalPath)
  ├─ 档位 HD 且 IsArtPath？
  │    ├─ hd = ToHdPath(logicalPath)
  │    ├─ hdManifest.GetAsset(hd, out _)   ← 纯查询，无副作用
  │    │    ├─ 命中 → Asset.Load(hd)  ────→  正常查清单 → 命中 → 返回
  │    │    └─ 未命中 → 落回 SD      ────→  Asset.Load(logicalPath)
  │    └─ 非 _Art_ 路径 → 直接 SD
  └─ 档位 SD → Asset.Load(logicalPath)
```

**插件看到的路径永远是清单里真实存在的路径**，所以：
- `Asset.LoadInternal` 不会走失败分支 → **不产生 Error 日志、不上报飞书**（旧方案 #4 的问题消失）
- `Asset.Cache` 键天然正确（就是传给 `Asset.Load` 的路径）
- `Versions.GetAsset` 一次就命中 → **性能比双查更好**（旧方案每张图多一次查）

对比：旧方案是「先按 HD 查所有清单，查不到再按 SD 查」—— **两次遍历所有清单**；新方案是「先查 HD 清单这一个字典，命中才加载」—— **一次 `TryGetValue` + 一次正常加载**。

### 15.3 游戏侧需要新建的类（全部在 `Assets/Main/Scripts/Framework/ArtTier/`）

| 类 | 职责 | 关键点 |
|---|---|---|
| `ArtTierService` | 定档（§3.2）+ 暴露 `Current` | 只读，静态 |
| `ArtTierPathResolver` | `IsArtPath` / `ToHdPath` | 纯函数，EditMode 可测 |
| `ArtTierManifest` | **HD 清单注册器**：自己 new `Manifest`、`Load`、`Versions.Override` | 绕开 `DownloadManifestFile` |
| `ArtTierLoader` | **统一加载入口**：`LoadArt(path, type)` / `LoadArtAsync` | 15.2 的流程 |
| `DeviceFormDetector` / `ArtTierUserOverride` | 设备判定 / 用户开关 | §3.4 |
| `ArtTierBuildConfig` | 构建期写死档位 | §7.2 |

**`ArtTierManifest` 是零插件改动的关键**——它自己加载 HD 清单：

```csharp
public static class ArtTierManifest
{
    private static Manifest _hd;

    public static Manifest Hd => _hd;

    public static bool TryRegister(string manifestFilePath)
    {
        if (_hd != null) return true;

        var m = new Manifest { name = "gamereshd" };   // 名字自己定，不经过插件的 ToLower
        m.Load(manifestFilePath);                       // public
        if (m.assets.Count == 0) return false;          // 清单空 → 不注册

        Versions.Override(m);                           // public
        _hd = m;
        return true;
    }
}
```

`Manifest.Load` 是 public（`Manifest.cs:104`），`Versions.Override` 是 public。**完全不需要 `ManifestFile` / `DownloadManifestFile` 体系**，`Contains` 子串匹配和 `Override` 改名逻辑（§1.4）全部绕开。

代价：HD 清单的**热更/下载**要游戏侧自己做（下载 manifest 文件 → `Load` → `Override`），不再走 `Versions.UpdateAsync`。这在 P3b 才需要（HD 上 CDN），P0–P2 都是包内清单。

### 15.4 三个旧障碍的现状

| 旧障碍（§15.1 旧版） | 零插件改动下 | 说明 |
|---|---|---|
| ① 寻址失败无返回值可判 + 失败有副作用 | ✅ **已解决** | 事实 1：先查后加载，不触发失败路径 |
| ② `Asset.Cache` 键语义 | ✅ **已解决** | 传给 `Asset.Load` 的就是最终路径，键天然正确 |
| ③ 绕过 `ResourceManager` 的入口 | ⚠️ **降级为治理问题** | 见 §15.5 |
| ④ `IsChanged` / `UpdateVersion` 的 `Contains` 子串匹配 | ✅ **已绕开** | 事实 2 + 15.3：HD 清单不走 `DownloadManifestFile` |
| ⑤ `CopyToStreamingAssets` 全量 copy | ⚠️ **需要外部手段** | 见 §15.6 |

### 15.5 唯一真正的残留问题：绕过封装的加载入口

游戏侧无法阻止别人直接调 `VEngine.Asset.LoadAsync`。核实结果：

| 入口 | 现状 | 处理 |
|---|---|---|
| `CS.GameEntry.Resource.*` | Lua 侧 38 处，**全部走这里** | ✅ 封装层覆盖 |
| `CS.VEngine.Asset.Load*`（XLua 已注册，`GenConfig.cs:615`） | **全仓 0 处实际调用**（`UIRawImage.lua:84` 等全是注释掉的） | 加静态检查门禁禁止新增 |
| `ResourceManager.LoadAllAssetsAsync(bundle_path)`（`:474`） | 按 bundle 名加载，语义不同 | 封装层单独处理（§15.7） |
| `BundledScene` | 场景，不涉及 HD 美术 | 无需处理 |

→ **现状下零风险**：Lua 侧没有一处绕过。只需在 §8 体检加一条门禁：扫 Lua 与 C# 源码，出现 `CS.VEngine.Asset.Load` / `VEngine.Asset.Load` 直接调用即报 Error。

### 15.6 `CopyToStreamingAssets` 全量 copy —— 靠构建流程外部解决

`Settings.CopyToStreamingAssets`（`Settings.cs:162-262`）全量 copy `buildPath` 下所有 `*.bundle` 并全量写 `config.assets` / `config.manifests`。不改插件的处理方式：

**phone 包不带 HD**：
1. 打包前把 HD 清单从 `DefaultSettings.manifests` 里临时摘掉（`Settings.manifests` 是 public `List<Manifest>`）
2. 该次构建就**不产出 `gamereshd*` bundle** → 全量 copy 自然扫不到
3. 打完包把清单加回去

`Settings.GetDefaultSettings()` 是 public，`manifests` 是 public 字段 → 游戏侧 Editor 脚本可做。

**或用 `preprocessBuildBundles` / `postprocessBuildBundles`**（`BuildScript.cs:39-40`，public `Action<Manifest>`）在构建时剔除 HD group。这两个钩子全仓目前无人注册（已核实）。

### 15.7 `LoadAllAssetsAsync(bundle_path)` 的处理

`Asset.LoadAllAssetsAsync`（`Asset.cs:129`）按 bundle 名创建 `AllBundledAsset`，不经过 `Versions.GetAsset`。bundle 名由 `{manifest}_{group}` 决定（§1.10），所以 HD 档位下：

- SD bundle 名 `gameres__art_lianlian*` 与 HD 的 `gamereshd__art_lianlian_hd*` 不同
- 封装层在 HD 档位下把 `_art_x` → `_art_x_hd` 前缀改写，bundle 名跟着变

→ 同样在封装层做，与 asset 路径改写一致。**不需要改插件。**

### 15.8 编辑器模拟模式（`IsSimulation`）

编辑器下 `Initializer`（`Initializer.cs:24-27`）把 `FuncCreateManifest` 设为 `EditorManifestFile.Create`，`EditorManifestFile.OnLoad` 从 `Settings.GetDefaultSettings().manifests` 找同名清单。

零插件改动下，游戏侧有两个选择：

| 方案 | 做法 | 评价 |
|---|---|---|
| **A（推荐）** | 编辑器下**不用清单**，直接扫磁盘：`ArtTierManifest` 遍历 `Assets/_Art_*_HD/` 目录建立路径集合，命中即 `Asset.Load(hdPath)` | 简单、可靠；`EditorAsset.Create` 的 `FileNotFoundException`（§1.15）因为先查过磁盘而**永不触发** |
| B | HD 清单资产加进 `DefaultSettings.manifests` | 依赖编辑器清单的 group 配置，与打包配置耦合 |

选 A。编辑器下「HD 目录扫磁盘」与运行时「查 HD 清单」是同一套 `IsArtPath` / `ToHdPath` 逻辑，只是命中来源不同。

### 15.9 零插件改动 vs 改插件（对比）

| 维度 | 零插件改动（本方案） | 改插件（旧 §15） |
|---|---|---|
| 插件代码改动 | **0 行** | 5 处，含 `Versions.GetAsset` / `IsChanged` / `UpdateVersion` |
| 回归风险 | **仅新增代码**，不碰现有加载链 | 改 `IsChanged` / `UpdateVersion` 匹配语义，影响所有清单热更 |
| 失败副作用（Error 日志 + 飞书上报） | **不产生**（先查后加载） | 需额外改 #4 才能避免 |
| 寻址性能 | 一次 `TryGetValue` + 一次正常加载 | 每张 `_Art_` 图多查一遍所有清单 |
| 未来升级插件 | **无冲突** | 每次升级要重新 merge 5 处改动 |
| 清单名约束（§1.4 的 `Contains` 坑） | **绕开**，HD 清单不走 `DownloadManifestFile` | 必须改插件才能用 SD 派生名 |
| HD 清单热更 | 游戏侧自己做（P3b） | 复用 `Versions.UpdateAsync` |
| 绕过封装的入口 | 需门禁治理（§15.5） | 天然覆盖 |

**唯一的额外成本**：HD 清单的下载/热更要游戏侧实现（约 100 行，P3b 才需要）。换来的是**零回归风险 + 插件可自由升级**。

### 15.10 对 §2 的修正

§2.2 的「双查」是**插件内**的方案（改 `Versions.GetAsset`）。本方案改为**游戏侧**：

- §2.2 的代码块**作废**（不再改 `Versions.GetAsset`）
- §2.3 的取舍表保留有效部分：仍然**不做 HD 索引**（`OnReadAsset` 是死代码，§1.6），仍然接受「清单漏打」的可观测性丢失，移到构建期体检（§8）
- §2.4 编辑器分支改为 §15.8 的方案 A（扫磁盘）

**不变的部分**：§1 的全部代码核实结论（清单名规则、`OnAtlasRequested` NRE、`_Art_` 现状、bundle 名天然隔离、图集同清单同 group 等）全部保留 —— 它们描述的是**插件现有行为的事实**，与改不改插件无关。§14 的小游戏判定也完全不变。

### 15.11 P0 出口标准（修正）

| 项 | 标准 |
|---|---|
| 插件代码 | `git diff Assets/Main/Scripts/3rdParty/` **为空** |
| 游戏侧新增 | `Assets/Main/Scripts/Framework/ArtTier/` 下 6 个类 |
| 档位 SD 时 | 行为与现状**逐字节一致**（`ArtTierLoader` 直接透传 `Asset.Load`） |
| `OnAtlasRequested` NRE | 已修（§1.5，游戏侧 `ResourceManager.cs:769`） |
| HD 档位 | `_Art_Demo` 的 HD 版本能加载；未覆盖的图静默走 SD，无 Error 日志、无飞书上报 |
| 编辑器 | 扫磁盘方案生效，不抛 `FileNotFoundException` |
