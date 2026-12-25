# 美术资源高清档位（HD Art）技术实现文档

> 对应功能设计：[unity-hd-art-functional-design.md](./unity-hd-art-functional-design.md)
> 状态：**只写实现约束，不写代码**。功能范围以功能设计为准，实现方式以本文为准。

## 0. 已探明的现有代码约束

本节每条都经过代码核实并附行号，开工前逐条读完。

### 0.1 寻址只有一个出口：Versions

`VEngine.Asset.Load` / `LoadAsync`（`Assets/Main/Scripts/3rdParty/XAssetPro/VEngine/Classes/Loadables/Asset.cs:149,122`）都走 `LoadInternal`（`:155`），第一步就是 `Versions.GetAsset(ref path, out asset)`（`Versions.cs:645`），它开头先 `GetActualPath(ref path)`（`:647` → 定义在 `:243-249`）。

`GetActualPath` 目前只在 `NameWithPaths` 命中时把短名换成真实路径。`NameWithPaths` 由 `customLoadPath`（`Versions.cs:131`）在清单解析 `OnReadAsset`（`:193-216`）时逐条 asset 登记，但全仓没有任何地方注册 `customLoadPath`（grep 只有 3 处，都在 `Versions.cs` 内）。

**影响**：档位改写只能有一个出口，放在 `GetActualPath` 之后、`GetAsset` 查表之前。这样 `ResourceManager`、Lua 调用的扩展方法、图集回调、任何直接调 `VEngine.Asset.Load` 的代码一次全覆盖。不要在各 `LoadSprite` 重载里各改一遍（`ResourceManager.cs:1180-1312` 有 5 个公开重载 + 私有 `LoadSprite` 在 `:1314`）。`OnReadAsset` 顺带当 HD 路径登记点，不新增清单格式。

注意 `GetActualPath` 也被场景加载调用（`Versions.cs:179`），所以 HD 索引只登记 `_Art_*_HD/` 下的资源，其余路径原样通过。

### 0.2 路径加载的图都汇到一个私有 LoadSprite

`ResourceManager.cs:1314-1348`：补 `.png`（`:1326-1330`）→ `VEngine.Asset.Load(spritePath, typeof(Sprite))`（`:1335`）→ 失败且有 `defaultSprite` 再加载默认图（`:1338-1347`）。失败只打日志（`:1337-1340`），没有重试。

**影响**：HD 失败回退 SD 的分支加在这里，语义是「解析结果不等于原始逻辑路径且加载失败 → 用原始逻辑路径再加载一次」。现在代码里没有这个分支，这是唯一一处语义改动（见 §5）。

### 0.3 图集走另一个入口，且尚未落地

`OnAtlasRequested`（`ResourceManager.cs:765-779`）用写死的格式串 `Assets/Main/Atlas/{0}.spriteatlas`（`:758`）。仓库当前没有任何 `.spriteatlas` 资产，`Assets/Main/Atlas/` 目录不存在，`SpriteAtlasManager.atlasRequested` 注册了但无图集可请求。

**影响**：图集档位没有存量资产要兼容。HD 图集定在 `Assets/Main/Atlas/HD/{0}.spriteatlas`，路径选择走同一个 resolver，不在回调里写 `if (tier == HD)`。

### 0.4 prefab 里烘焙的 sprite 极少

全工程 `m_Sprite: {fileID: [1-9]` 只有 `Assets/Main/Prefabs/UI/Common/UICommonMessageBar.prefab` 的 9 处（69、234、363、569、645、871、947、1024、1113 行）。其余 UI 图都是 Lua 经扩展方法按路径加载（Lua 侧 `LoadSprite` 32 处；路径常量如 `EnumType.lua:5270` 的 `CommonNewPath`）。

**影响**：不做「实例化后按映射表重绑精灵」的机制。把这 9 处改成路径加载（或走 `UIAssets`），体检加一条门禁：prefab 不得烘焙 `_Art_*` 下的 sprite。存量 9 处清完，机制就不需要。

### 0.5 清单体系现成：三个字段

`PlayerSettings`（`VEngine/Classes/PlayerSettings.cs:14-22`）：`manifests`（包外清单，按需更新下载）、`bkgroundManifest`、`packageResManifest`（包内、不热更）。默认构建设置 `Assets/Editor/VEngine/Data/DefaultSettings.asset`：`manifests` = GameRes + Lua，`bkgroundManifest` 与 `packageResManifest` 均为空。运行时 `ResourceManager` 从初始化操作里取这三项（`ResourceManager.cs:119-121`）。

**影响**：新增 `gameres_hd` 清单。平板包把它放进包内清单随包内置；手机包根本不构建它；小游戏包不内置，CDN 按需下载后注册。不写第二套下载器：下载复用 `Versions.GetBundlesWithGroups`（`Versions.cs:779`）和现有 DownloadBundle 管线，只新增「按需下载一个清单」的编排（§7）。

### 0.6 分组配置按目录走

GameRes 下 7 个 group 资产（Auto、UISprite、_Art_Demo、MainPrefab、Font、Shader、LuaScript）。每个 group 指向一个目录或若干散路径，例如 `Groups/GameRes/_Art_Demo.asset`：`bundleMode: 6`，`assets[0].path: Assets/_Art_Demo/UI`。`GameRes.asset` 的 `groups` 列表引用它们。

**影响**：`_Art_{ns}_HD` 不手配：按目录镜像自动生成一个 group，bundle 名加 `_hd` 后缀，挂进 `gameres_hd` 的清单，不挂进 `gameres`。bundle 名不同，现有 hash 追加（`Manifest.GetBundleNameAppendHash`，`Manifest.cs:516`）和 CDN 路径都不撞。

### 0.7 小游戏构建与体积约束

`WeChatMiniGameBuilder`（`Assets/Editor/WeChatMiniGameBuilder.cs`）：先 Build WebGL，再把产物转成小游戏目录。`wechat_mini.md:175,177` 记首包 ≤ 20MB、内存目标 ≤ 512MB。

**影响**：HD bundle 不进主包，走 CDN。定档与下载必须在进入主界面前完成，位置在清单更新之后、任何 UI prefab 或图加载之前——是一个独立 loading 状态，不能塞进已有界面流程。

### 0.8 与画质设置正交

`SceneQualitySetting`（`Assets/Main/Scripts/Scene/SceneQualitySetting.cs`）按内存设分辨率与画质档，和档位无关，不改。

### 0.9 设备上报已有字段

`LoginMessage.cs:57` 上报 `phone_screen`（`宽*高`），`:202` 上报 `phone_model`（`DeviceManager.GetDeviceModel()`，`DeviceManager.cs:104` → `SystemInfo.deviceModel`）。埋点就加在这两处旁边。

## 1. 模块边界

```
DeviceFormDetector        探测设备形态。取数（平台 API）与判定（纯逻辑）分开
ArtTierBuildConfig        构建期写死的默认档位：phone 包 SD / tablet 包 HD / 小游戏 auto
ArtTierUserOverride       本地设置 + 例外表（机型名单）
        ↓
ArtTierService.Current    启动早期定档一次，输出档位与判定原因；之后只读
        ↓
ArtTierPathResolver       纯函数：ToHdPath / ToLogicalPath / Resolve
        ↑ 读 HdPathIndex（逻辑路径集合）
Versions.GetActualPath    唯一改写出口，调 Resolver
        ↓
ResourceManager.LoadSprite  HD 失败回退 SD 的那一层
```

边界：

- `ArtTierPathResolver` 纯函数，不读磁盘、不调平台 API、不持可变状态。
- `DeviceFormDetector` 只吃取数层返回的原始值（dp、机型串、屏幕逻辑像素），输出设备形态与依据，可单测。
- 包生成、体检、分组配置都在 Editor 侧，不进运行时程序集。

## 2. 类型与不变式

| 名称 | 取值 / 签名 | 说明 |
|---|---|---|
| `ArtTier` | `SD` / `HD` | 资源档位 |
| `DeviceForm` | `Unknown` / `Phone` / `Tablet` | 设备形态 |
| `TierReason` | `BuildFixed` / `Detected` / `Override` / `Fallback` | 定档依据，日志与埋点用 |
| `ToHdPath(logical)` | 字符串 | `Assets/_Art_X/...` → `Assets/_Art_X_HD/...`；非 `_Art_` 前缀返回 null |
| `ToLogicalPath(hd)` | 字符串 | 反向；非 `_Art_*_HD/` 前缀返回 null |
| `Resolve(logical, tier, index)` | 字符串 | SD → 原样；HD → `index.Contains(logical)` ? `ToHdPath(logical)` : 原样 |

不变式（写成单测）：

1. `Resolve` 的结果要么等于入参，要么是 `ToHdPath(入参)`。
2. `Resolve` 幂等：结果再 `Resolve` 不变。
3. `index` 里每个元素以 `Assets/_Art_` 开头，且不含 `_HD/`。
4. `ToHdPath` / `ToLogicalPath` 互为逆函数；对空串、非 `_Art_` 路径返回 null 不抛异常。
5. 逻辑地址空间里不出现 `_HD` 字样。

## 3. HdPathIndex 从哪来

- 运行时：清单解析时，每条 asset 路径过 `OnReadAsset`（`Versions.cs:193-216`）——现有回调点，在此登记：路径以 `Assets/_Art_` 开头且第二段以 `_HD` 结尾 → `ToLogicalPath` 反推逻辑路径，加入对应 `manifest.name` 的集合。索引按清单名归组；清单被替换、清空、重载时随该清单重建或移除。
- 不新增索引文件，不新增清单字段。索引是清单内容的纯函数。
- 编辑器：`_Art_*_HD` 目录扫描，不依赖索引。

## 4. 改写放在哪，顺序是什么

`Versions.GetAsset` 内顺序固定为：

1. `GetActualPath(ref path)`：现有短名别名，保留。
2. `ArtTierPathResolver.Resolve(path, ArtTierService.Current, index)`：新增，唯一改写点。
3. 按路径查各清单（`:649-655` 原逻辑）。

约束：

- 只按索引判断，不按「HD 物理路径在不在磁盘上」判断，设备上本就没有源资源。
- 改写后清单里查不到 = HD 索引与清单不同步（漏打清单、打错包）→ 记 Error 日志并回退用原始逻辑路径再查一次，不能静默。
- 缓存影响：`Asset.Cache`（`Asset.cs:35`）与 `LoadSprite.AllRefs`（`ResourceManager.cs:1178`）都以路径为键。逻辑地址唯一 → 同一张图只会缓存一份物理资产 → 内存不同时出现 SD+HD 两份。前提是**切档必须重启**，同一进程里同一逻辑路径不能先后落到两个物理地址。

## 5. 加载失败回退（唯一语义改动）

`ResourceManager.LoadSprite`（`:1314`）改造后的顺序：

1. 补 `.png`（不变）。
2. 记下原始路径 `raw`。
3. 走现有链路加载（内部经过 §4 的 resolver），得到 `req`。
4. 失败，且这次被改写到了别的物理路径 → 用 `raw` 再加载一次，本次跳过档位改写。
5. 仍失败 → 现有 `defaultSprite` 兜底（`:1338-1347`）。
6. 仍失败 → 打日志（不变）。

要点：第 4 步的「跳过改写」必须是本次调用级别的参数或标记，不能是全局开关——异步加载下会串。图集回调（`:765-779`）同理：HD 图集加载失败按 SD 路径再取一次，都失败回调 null（现状）。

## 6. 构建与打包

### 6.1 预设与清单归属

| 预设 | 目标平台 | 默认档位 | 包内清单 | 上传 CDN | 校验方式 |
|---|---|---|---|---|---|
| phone | Android / iOS | SD（写死） | gameres、lua、datatable | 否（沿用现网） | 不含任何 `_Art_*_HD` 资产 |
| tablet | Android / iOS | HD（写死） | gameres + 包内 gameres_hd | 否 | 出包前校验 gameres_hd 清单存在且非空 |
| minigame | WebGL → 微信 | auto | gameres、lua、datatable | gameres_hd | 主包清单不含 `_HD` 资产 |

构建参数在编辑器菜单与命令行各有一个入口，产出目录按 `{平台}_{预设}` 分开，AB 产物同理，不互相覆盖。

### 6.2 分组生成

- 每个 `Assets/_Art_{ns}_HD` 生成一个 group，bundle 前缀 `gameres_hd_`，只登记进 `gameres_hd`。
- SD 现有 group 不动。
- 新增一个 `gameres_hd` 清单资产（同 `GameRes.asset` 结构），默认设置里的 `manifests` 不默认挂它——由构建预设决定挂不挂、内置还是下载。

### 6.3 图集

HD 图集独立资产放 `Assets/Main/Atlas/HD/{name}.spriteatlas`，与 SD 同名。`OnAtlasRequested` 里的格式串改为经 resolver 取路径（`AtlasRootPath` 不再写死单一路径）。HD 图集打包尺寸上限可比 SD 大一档，具体值随实测调。

### 6.4 体积核算

体检输出 `gameres_hd` 的压缩体积估算；平板包体积 ≈ 手机包 + gameres_hd。作为「平板包是否裁剪冗余 SD」的决策输入。

## 7. 小游戏按需下载

- 触发条件：定档为 HD，且本地 HD 未就绪（清单不存在、版本不匹配、校验失败），且用户本次会话未拒绝。
- 流程位置：清单更新之后、任何美术加载之前，新增一个 loading 状态。顺序：定档 → 检查本地 HD → 未就绪：询问用户 → 下载清单与 bundle（复用下载管线，带进度）→ 校验 → 注册清单并重建索引 → 进游戏。取消或失败：档位降回 SD，走原流程进游戏。
- 存储：HD 清单与 bundle 落现有下载目录（`Versions.GetDownloadDataPath`）。索引只在该 HD 清单被注册后才出现 HD 路径——没注册就解析不到 HD，天然不会出现「半套 HD」。
- 兼容：HD 清单带 `appVersion`，与包内不一致 → 丢弃本地 HD 缓存，按未就绪处理。
- 手机：定档 SD，流程走不到这一段，零流量、零弹窗。
- 版本对齐：SD 热更与 HD 热更独立发版；「SD 内容变了 HD 没重出」由 §8 体检在上传 HD 前拦住。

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
| HD 过期 | 记 SD 内容 hash（每次出 HD 时记），SD 现值不同即过期 | Error（上传 HD 前） |
| prefab 烘焙 `_Art_*` sprite | 扫 prefab 的 Image / SpriteRenderer 引用 | Error |
| HD 目录混入非图片文件 | 扫目录 | Error |
| 未覆盖清单、覆盖率、增量体积 | 统计 | Info |

门禁：App 平板包与 HD 上传前必须 0 Error。

## 9. 埋点

- 登录上报（`LoginMessage.cs:57,202` 旁）增加：`art_tier`、`device_form`、`tier_reason`。
- 小游戏 HD 下载：开始、成功、失败、取消、字节数、耗时。用于评估下载转化，决定是否改提示文案或默认行为。

## 10. 测试要点

纯函数单测（EditMode，照 `Assets/Editor/UIRecognize/Tests` 的惯例）：

- `ToHdPath` / `ToLogicalPath` 往返；空串、非 `_Art_` 路径、已经带 `_HD` 的路径。
- `Resolve` 五条不变式。
- 探测阈值：短边 430 / 599 / 600 / 744 / 834；iPad、iPhone 机型串；取不到数据 → Unknown → SD。
- 回退链：HD 失败 → SD 重试一次 → 仍失败 → defaultSprite → 仍失败 → 日志。

流程：功能设计 §7 的 10 个场景逐条过。

## 11. 分期出口

| 期 | 本期的技术出口 |
|---|---|
| P0 | 索引为空、档位恒 SD，全平台行为与现状无差异，回归通过 |
| P1 | 体检 0 Error；`UICommonMessageBar.prefab` 烘焙引用清零 |
| P2 | phone / tablet 双包，平板包内置 gameres_hd，运行时档位 HD |
| P3 | 小游戏平板按需下载成功；取消、失败可 SD 进；手机零流量 |

## 12. 风险

| 风险 | 应对 |
|---|---|
| 两档资源漂移（只改 SD 没重出 HD） | 体检「过期」项 + 上传前门禁 |
| 平板包体积上涨 | 先实测；不可接受再做裁剪或降 HD 覆盖 |
| 小游戏 HD 纹理内存 4 倍，撞 512MB 目标 | 图集总量预算 + 单图上限；超预算不出 HD |
| 折叠屏误判 | 例外表 + 设置里手动开关 |
| 打包机内存（HD 图集烘焙） | 分批出包，HD 按命名空间拆批 |
| 同一进程内切档导致双份缓存 | 切档必须重启，违反按缺陷处理 |
