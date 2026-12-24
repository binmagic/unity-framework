# 麻将项目（GrandMahjong）迁移到 unity-framework 清单

> 整理日期：2026-12-23　|　目标分支：`mahjong`（基于 `lianlian`）　|　状态：全量 Lua 化 + 去协程化 + 棋盘改到 MahjongPlay 窗口内 UI 实现（对齐 lianlian），Play 运行时验证已通过，待提交

---

## 一、迁移总览

| 项 | 内容 |
|---|---|
| 源项目 | `~/Downloads/Unity6000_麻将消除vita玩法_GrandMahjong`（Unity 6000.2 / URP17 / 纯 C# `Mkey` / 632 资源） |
| 目标分支 | `mahjong`（基于 `lianlian`），Unity 2022.3.62f3c1 / URP14 / C# + XLua |
| 迁移策略演进 | 阶段 1-5：整包复制 + C# 核心保真 + XLua 桥接 + UI Lua MVC → 12-22 按「方案 3」转为**全量 Lua 重写** |
| 时间跨度 | 12-21 阶段 1-5 → 12-22 合规改造 / 资源迁移 / 组件规范化 / 全 Lua 化 → 12-23 HUD 绑定 + C# 存量清理 + 去协程化 + 动态挂载 + 窗口内 UI 棋盘 + Play 实测 |
| 总体量 | 新增 Lua **31 文件 / 10902 行**；美术 **352 文件**（现保留 5 个牌面/棋盘 prefab + 动画资源）；UI prefab 8；ogg 11；**麻将 C# 代码 0** |
| git 状态 | 仅提交 `9b479b2`（5 份规则文档）；**其余全部未提交**，位于 `mahjong` 分支工作区 |

---

## 二、按阶段迁移明细

### 阶段 1｜整包导入与命名空间隔离（12-21）

- 复制源 `Assets/Mahjong/` 全目录含 `.meta` → 1347 文件，GUID 引用完整保留
- 151 个 C# 脚本命名空间 `Mkey` → `GameFramework.Mahjong`
- 新建 `Assets/Mahjong/Scripts/Mahjong.asmdef`（独立程序集 `GameFramework.Mahjong`）
- 校验：103 个被引用 GUID 中仅 1 个源包遗留悬空引用（`Play_Edit_ModeButton.prefab`），无丢失脚本

### 阶段 2｜版本兼容（12-21，实质零改动）

- 3 个自定义 shader 均为 legacy target 2.0；7 个 mat 用内置/随包 shader；源项目未真正启用 URP
- `FindFirstObjectByType` 等新 API 在 2022.3 已支持；无 InputSystem；广告/IAP 宏未启用
- Unity batchmode 编译生成 `GameFramework.Mahjong.dll`（346KB），零 error CS

### 阶段 3｜资源表登记（12-21）

- `EnumType.lua`：`SoundAssets` 新增 11 个 `Mahjong_*`，`UIAssets` 新增 5 个 `Mahjong*` prefab
- `UIWindowNames.lua`：8 个窗口名；`UIConfig.lua`：8 条 `UI.Mahjong.*.Config` 路由
- 11 个 wav → ogg（ffmpeg libvorbis），落 `Assets/Main/Sound/Effect/mahjong/`（Buy 放根）

### 阶段 4｜XLua 桥接 + 首窗口样板（12-21）

- `GenConfig.cs` 的 `[LuaCallCSharp]` 加 6 个类型：`GameBoard`/`ScoreHolder`/`GameLevelHolder`/`CoinsHolder`/`HintHolder`/`ShuffleHolder`（生成 6 个 `GameFramework_Mahjong_*Wrap.cs`）
- `MahjongWin` 三件套 + 干净 prefab（由 `WinPU.prefab` 剔除 3 个 C# 控制器、清空 Button onClick）

### 阶段 5｜入口接入 + 8 窗口批量完成（12-21）

- 场景副本 `Assets/Mahjong/Scenes/2_Game_Constructor_Framework.unity`（禁用冲突 EventSystem/Camera，保留原始场景不动）
- `EditorBuildSettings.asset`：加入 launcher(index 0) + 麻将场景副本(index 1)
- `AppStartupLoading.lua` `EnterGameState` 接入 `MahjongSceneLoader.Load()`
- 其余 7 窗口（Main/Play/Lose/Settings/Achievements/Profile/Theme）三件套 + 干净 prefab

### 合规改造｜对齐框架硬规则（12-22）

| 改造项 | 前后 |
|---|---|
| 8 窗口目录结构 | 平铺带 `Ctrl` → 标准 MVC `View/` + `Controller/` 子目录，`Config.lua` require 改路径 |
| 违规顶层目录 | `Game/Mahjong/MahjongSceneLoader.lua` → `Loading/Mahjong/MahjongSceneLoader.lua`（`Game/` 不在合法 10 目录内） |
| 字符串广播 | 15 处 `Broadcast("Mahjong_*")` → `EventId.Mahjong*`，新增 250100~250111 共 12 常量 |
| 监听器清理 | 8 个 View 的 `OnRemoveListener` 补 `self:RemoveAllUIListeners()` |
| 规则文档笔误 | `SUSoundUtil` → `SoundUtil`（7 处） |

### 美术资源迁移｜新规则落盘（12-22）

新增规则：`Assets/_Art_{命名空间}/...`，同步到 `Assets/CLAUDE.md`、`.claude/` 4 份规范、WorkBuddy 记忆，并提交 `9b479b2`。随后整目录搬迁（**连同 `.meta`，352 文件 GUID 零变化，417 处引用无悬空增量**）：

| 源 `Assets/Mahjong/` | 目标 `Assets/_Art_Mahjong/` | 文件数 |
|---|---|---|
| `Sprites/` | `Sprites/` | 222 |
| `0_Common/Sprites/` | `CommonSprites/` | 34 |
| `0_Common/Material_Shader/` | `Materials/` | 8 |
| `0_Common/Particles/` | `Particles/` | 2 |
| `Fonts/` | `Fonts/` | 23 |
| `0_Common/Audio/` | `Audio/` | 13 |
| `Prefabs/` | `Prefabs/` | 50 |
| **合计** | | **352** |

同步改 `EnumType.lua` 5 个 `UIAssets` 路径前缀为 `_Art_Mahjong/Prefabs/`。

### UI 组件规范化（12-22）

- **Button → NewButton**：先纠正「77 处 Button」实为 Image 的误判，真实原生 Button **17 处**（guid `4e29b1a8` → `0b93b835`），补 4 个 NewButton 字段；Image 77 处保持不动；Lua `UIButton` 零改动
- **旧 Text → NewTMPText**：**32 处**（guid `5f7201a1` → `dd268e7f`），按 LianLian 模板逐字段映射（字号/颜色/对齐/富文本/字体统一 msyh SDF），6 个 View 共 12 处 `AddComponent(UIText,` → `UITextMeshProUGUIEx,`；32 条文本内容逐一无损校验

### 方案 3｜全量 Lua 重写（12-22）

| 层 | 文件 | 行数 |
|---|---|---|
| 关卡数据 | `DataCenter/Mahjong/Config/MahjongLevels.lua`（100 关、7648 cells） | 8559 |
| 存档 | `DataCenter/Mahjong/MahjongData.lua`（14 Holder 合并单例，PlayerPrefs key 兼容 C#） | — |
| 算法 | `DataCenter/Mahjong/MahjongBoard.lua`（2×2 占位/遮挡/配对/洗牌/提示/撤销） | — |
| 渲染 | `Scene/Mahjong/MahjongView.lua`（SpriteRenderer 渲染） | 163 |
| 主控 | `DataCenter/Mahjong/MahjongGame.lua`（单例 + 事件广播） | — |
| 事件 | `EventId.lua` 新增 250112~250114 | — |
| 目录 | 新建合法顶层 `Scene/` + 全部 `.meta` | — |

算法回归：100 关建盘、8868 牌、100/100 可解、关 1 消除 39 步，全绿。

### 场景去 C# 化 + 资源桥接（12-22）

- **场景**：移除 `2_Game_Constructor_Framework.unity` 全部 **32 个麻将 C# MonoBehaviour**，清理 32 处 `m_Component` 引用 + 19 处 UnityEvent call；0 残留 GUID、0 悬空引用
- **资源桥接**：新增 `DataCenter/Mahjong/MahjongAssets.lua`（34 个牌面 sprite 路径 + `LoadTileSprite`/`InstantiatePrefab`，走框架 VEngine，无需任何 C# 桥接组件）
- **AB 打包组**：新增 `Assets/Editor/VEngine/Data/Groups/GameRes/_Art_Mahjong.asset` + meta，覆盖 Sprites/CommonSprites/Prefabs/Audio，注册进 `GameRes.asset`
- **修正隐藏 bug**：牌面 SpriteRenderer 在 prefab 子节点 `MahjongSprite`，`MahjongView` 改用 `GetTileSR` 带缓存取子节点
- **入口串联**：`MahjongSceneLoader` 改为 Additive 加载 → 找 `GridContainer` → 启动 `MahjongGame` → 打开 `MahjongPlay` → 框架 `UpdateManager` 每帧回调驱动点击射线配对；7 个 Ctrl 全部去掉 C# Holder 桥接改读 `MahjongData`

### HUD 绑定收尾（12-23）

- `EventId.lua` 新增 `MahjongHudRefresh = 250115`（250xxx 共 16 个常量）
- `MahjongPlayView.lua` 绑定场景 `CanvasMain/SceneGui` 下 **11 个节点**（6 个 Text + 5 个 Button，逐条核对路径与组件类型全匹配），监听 4 个事件刷新 HUD 并自动弹胜负窗
- `MahjongGame`/`MahjongPlayCtrl` 补 getter、区分 `Restart()`/`RestartLevel()`；修 `MahjongLoseCtrl` 重开跳关、`MahjongWinView` 下一关文字 +1 错误
- 点击回调加 `IsPointerOverGameObject()` 过滤；场景全屏透明 `TouchPad` 的 `m_RaycastTarget` 1→0（否则棋盘点不到）

### 存量 C# 彻底清理（12-23 下午）

确认 `Assets/Mahjong` 中仅 `Scenes/2_Game_Constructor_Framework.unity` 仍在运行链上（Build Settings index 1，只依赖 `_Art_Mahjong`），其余均为全 Lua 化后的弃用存量，按「彻底清理」方案删除：

- **`Assets/Mahjong/`**：仅保留在用场景 1 个文件；删除 151 个 C# + `Mahjong.asmdef`、112 个 `.asset`、7 个 Holder、3 个旧场景、Manual 等共 602 个文件/空目录
- **`_Art_Mahjong/Prefabs/`**：删除 45 个 C# 版旧 prefab；仅保留 Lua 实际使用的 5 个（`MahjongTile2x2`、`GridCell`、`MatchScoreFlyer`、`HintTile`、`SelectedTile`）及 3 个被 UI 嵌套引用的 prefab / 2 个动画控制器 / 2 个动画文件
- **剥离脚本组件**：从上述 7 个保留 prefab 中移除 12 个已删 C# MonoBehaviour 块，并清理场景中指向 `ScriptableHolder.prefab` 的顶层 PrefabInstance 与 SceneRoots 引用
- **XLua 桥接回退**：`GenConfig.cs` 移除 6 个 `GameFramework.Mahjong.*` 类型、`link.xml` 移除对应 assembly 块、`XLuaGenAutoRegister.cs` 移除 6 行注册、删除 6 个 `GameFramework_Mahjong_*Wrap.cs`
- **校验**：全项目已删 383 个 GUID 悬空引用 0、`GameFramework.Mahjong` 字符串残留 0、Unity batchmode 退出码 0 / 零 `error CS` / 零 missing script

### Play 模式实测 + 两个运行时 bug 修复（12-23 下午）

用 Unity batchmode 进入 Play 模式（临时 Editor 探测脚本，跑完已删除），按 launcher → AppStartupLoading → `MahjongSceneLoader` 的真实启动链跑通，并抓到两个静态检查发现不了的问题：

1. **Lua 协程无法启动**：`Coroutine.Start` → `MonoBehaviour:StartCoroutine` 抛 `InvalidCastException: This type must add to CSharpCallLua: System.Collections.IEnumerator`，导致 `MahjongSceneLoader.Load` 直接中断。临时修法是给 `[CSharpCallLua]` 补 `IEnumerator` 并生成 bridge；**最终方案改为下节的去协程化改造**，该桥接已整体回滚。
2. **胜利弹窗绑定路径错误**：`MahjongWinView.lua` 绑定 `GuiMask/Panel/TextNextLevel`，实际节点是 `GuiMask/Panel/ButtonNextLevel/TextNextLevel`，弹窗打开时报「添加组件失败」并连带 `GetComponent_RectTransform` 异常。修复路径并批量核对 8 个窗口 View 的全部 `AddComponent` 路径，仅此 1 处不匹配。

### 去协程化改造：改用框架 UpdateManager（12-23 下午）

按「不使用 Lua 协程、全部用框架内技术」重做 `MahjongSceneLoader.lua`，并回滚上节为修协程补的 XLua 桥接：

- **驱动来源**：框架 `UpdateManager`（`Framework/Updater/UpdateManager.lua`，`Global.lua` 已全局注册，`GameMain.Start()` 里 `Startup()`）。链路为 C# `LuaUpdater.Update()` → Lua 全局 `Update(deltaTime, unscaledDeltaTime)`（`Common/Tools/event.lua`）→ `UpdateBeat` → `UpdateManager` → `Messenger` 广播 `"Update"`；业务侧只调 `AddUpdate(fn)` / `RemoveUpdate(fn)`，与 `AppStartupLoading`、`NetworkManager` 同一范式。
- **异步场景加载等待**：不再 `coroutine.yield(op)`。发起 `LoadSceneAsync` 后注册一次性每帧回调，直接探测 `GameObject.Find("GridContainer")` 是否出现——场景激活后该节点必然存在，等价于 `op.isDone`，同时天然完成关键节点校验；`MAX_WAIT_FRAMES=600`（约 10s）超时走回退。全程不读 `AsyncOperation` 属性，零新增 C# 反射 / wrap 依赖。
- **点击轮询**：原 `while ... coroutine.yield()` 循环体搬进 `UpdateManager` 每帧回调，保留 `IsPointerOverGameObject()` 过滤、相机射线 + `Collider2D.OverlapPoint` 命中、`xpcall` 保护；`game`/`game.view` 失效时自解绑 `RemoveUpdate`。
- **生命周期要点**：`Messenger` 监听表是 `__mode="k"` 弱键，Update 闭包必须在模块级 local（`_loadHandle` / `_clickHandle`）持有，否则会被 GC 掉。
- **桥接回滚**：删除 `GenConfig.cs` `[CSharpCallLua]` 的 `IEnumerator` 行、`System_Collections_IEnumeratorBridge.cs`(+meta)、`XLuaGenAutoRegister.cs` 的 `AddInterfaceBridgeCreator` 注册行；删除零调用者的 `Framework/Common/Coroutine.lua`(+meta)。框架原有的 `MonoClass` / `LuaMonoBase`（`Global.lua` 会 require，本次无调用）保持不动。重跑 XLua `GenAll` 确认 bridge 不再生成，`XLuaGen/` 文件列表与修复前完全一致。
- **验证**：`luac -p` 通过；改造后无头 Play 复测零 Error / 零 Exception，启动链、632 个牌面 sprite、HUD 9 个 Text、模拟点击配对（76→74、分数 0→240）、`MahjongWin` 弹窗全部正常。

### 按 lianlian 实现改为 GameFramework2D 动态挂载（12-23 傍晚）

用户要求：Play 时只启动 launcher，游戏中所有资源都挂在 `GameFramework2D` 节点下且全部由代码动态创建。先摸清 lianlian 实现，再按同一机制改造。

**lianlian / 框架的实现方式**：
- `launcher.unity` 是唯一启动场景；`ApplicationLaunch.InitFrameworkEnv()` 运行时 `InstanceObj(frameworkPrefabPath)` 加载 `Assets/Main/Prefabs/UnityGameFramework/GameFramework2D.prefab` 并 `Instantiate`，根节点名写入 `CS.FrameworkEnv.RootName`
- `FrameworkEnv` 统一提供路径：`UIRoot = GameFramework2D/UI`、`UIContainerPath = GameFramework2D/UI/UIContainer`、`MainCameraPath = GameFramework2D/JustForShake/MainCamera`
- `UIManager:__init` 用 `CS.FrameworkEnv.UIRoot` 找根；`UIContainer/<Layer>` 缺失时用 `GameObject(layerName, RectTransform)` 动态创建；所有窗口由 `InnerCreateWindow` 经 `CommonUtil.LoadResAsync(PrefabPath)` 运行时加载 prefab 并 `SetParent(window.Layer.transform, false)` 挂到框架节点下
- 业务 View 用 `self:AddComponent(组件类型, "窗口内相对路径")` 绑定 prefab 内节点；棋盘格由 `GameObjectInstantiateAsync` 动态实例化到 `Board` 容器

**麻将的差距**：过去靠 Additive 加载 `2_Game_Constructor_Framework.unity`，HUD 是场景里静态预置的 `CanvasMain/SceneGui` 节点，`MahjongPlayView` 用 `GameObject.Find(全局路径)` 绑定；`MahjongPlay.prefab` 只是空壳。

**改造内容**：
- 删除 `2_Game_Constructor_Framework.unity`(+meta) 与空的 `Assets/Mahjong` 目录；`EditorBuildSettings.asset` 移除 index 1 条目，launcher 成为唯一场景；删除场景的 GUID 全项目悬空引用 0
- `MahjongSceneLoader.lua` 去掉 `LoadSceneAsync` 与 GridContainer 等待，改为 `CreatePlayRoot()`：找 `CS.FrameworkEnv.RootName` → 代码创建 `MahjongRoot` / `GridContainer` 挂在 `GameFramework2D` 下，并创建 `MahjongCamera`（正交 size 9.6、tag `MainCamera`、depth -1，对齐原场景相机，保证 `Camera.main` 射线可用）；同步启动 `MahjongGame`、打开 `MahjongPlay` 窗口；点击轮询仍走 `UpdateManager`
- `MahjongPlayView.lua` 去掉 `GameObject.Find` 全局场景路径，改为 `CreateHud()` 用代码创建 `TopBar`/`BottomBar` 下 6 个 Text + 5 个 Button（`GameObject` + `UnityEngine.UI.Text/Image/Button`），再 `self:AddComponent(UIText/UIButton, go)` 绑定；窗口 prefab 由 UIManager 挂到 `GameFramework2D/UI/UIContainer/Background` 下
- `MahjongPlay.prefab` 保持窗口壳（根 + `GuiMask`），HUD 不再依赖任何预置场景节点
- **静态验证**：删除场景 GUID 悬空引用 0、麻将 Lua 无旧场景/CanvasMain 路径、Build Settings 仅 launcher、31 个 Lua 文件 `luac -p` 全通过；运行时验证见第五节
- **遗留偏差**：本阶段把棋盘从场景搬成了 `GameFramework2D` 下与 `UI` 平级的 `MahjongRoot`（仍是 2D 场景对象 + 独立 `MahjongCamera` + 射线轮询），并未真正对齐 lianlian「棋盘属于 UI 窗口」的范式；下一节纠正

### 纠正：棋盘改到 MahjongPlay 窗口内 UI 实现（12-23 晚间）

用户从 Hierarchy 截图指出 `MahjongRoot` 与 `MahjongPlay` 分属两条分支，要求棋盘挂到 `MahjongPlay` 窗口 prefab 或 `UIContainer` 下。复核确认这是上一阶段的保真取舍：源项目 `2_Game_Constructor_Framework.unity` 里棋盘 `GridContainer`（Layer 0，`SpriteRenderer`+`BoxCollider2D`）与 HUD `CanvasMain`（Layer 5）本来就分离，全量 Lua 化时把 C# 的 2D 场景玩法原样翻成 `MahjongView.lua`（`Vector3` 世界坐标、`sortingOrder`、射线命中），删场景后就把框架根当场景根用，并补了正交相机。**lianlian 的棋盘是纯 UI**：`LianLianPlayView` 里 `self.boardContainer = self:AddComponent(UIBaseContainer, "Board")`，牌用 `GameObjectInstantiateAsync` 生成 UI prefab、锚点坐标、UI 事件，随窗口销毁。

**改造内容**：
- `Scene/Mahjong/MahjongView.lua` 重写为 UI 渲染层：`RectTransform` 中心锚点 + `anchoredPosition`（`CELL=70`，牌图 179×222 px / PPU 100 → 125×155 px），牌与格子底纹均由代码创建 `GameObject` + `UnityEngine.UI.Image`/`Button`，再 `uiContainer:AddComponent(UIImage/UIButton, go)` 绑定；点击走 `UIButton:SetOnClick`，牌按 `layer` 升序创建保证高层遮挡；提示高亮改 `UIImage:SetColorRGBA`
- `UI/Mahjong/MahjongPlay/View/MahjongPlayView.lua`：`CreateBoard()` 代码创建全屏 `Board` 容器（`SetSiblingIndex(1)`，位于 `GuiMask` 之后、`TopBar`/`BottomBar` 之下），按盘面尺寸与 Board 实际像素等比缩放容器；随后调 `MahjongGame:LoadLevel` 启动关卡并传入 `uiContainer` + `onTileClick`；`OnDestroy` 清玩法侧引用
- `DataCenter/Mahjong/MahjongAssets.lua`：删掉 `InstantiatePrefab` 与 5 个 prefab getter；`LoadTileSprite` 改走框架 `UIImage:LoadSprite(path)`（`_ToID` → `UnityUIExtension.LoadSprite` → `VEngine.Asset.Load(path, Sprite)`，与 lianlian 的 `LianLianTileItem` 同一桥接），新增格子底纹 `Cell-2.png` 路径
- `Loading/Mahjong/MahjongSceneLoader.lua`：删 `CreatePlayRoot` / `MahjongCamera` / `StartClickLoop` / `UpdateManager` 点击轮询，只剩 `OpenWindow(MahjongPlay)` 与 xpcall 回退
- `DataCenter/Mahjong/MahjongGame.lua`：新增 `GetStartLevel()` 集中关卡计算；`LoadLevel` 缓存 `renderOpts`，`Restart`/`RestartLevel` 复用它（原来误用 `self.opts`）
- `MahjongPlay.prefab` 保持窗口壳（根 + `GuiMask`），不预置 Board 节点；`Config.lua` / `AppStartupLoading.lua` 的过时注释同步更新
- **零新增 C# 组件**：框架已有 `UIImage:LoadSprite` 与 `UIButton:SetOnClick`；麻将侧不再有任何 `SpriteRenderer` / `Collider2D` / `ScreenPointToRay` / `AddUpdate` 引用

---

## 三、共享文件改动汇总（均在原路径，未提交）

| 文件 | 改动 |
|---|---|
| `EnumType.lua` | +11 SoundAssets / +5 UIAssets（路径改 `_Art_Mahjong`） |
| `UIWindowNames.lua` / `UIConfig.lua` | +8 窗口名 / +8 路由 |
| `EventId.lua` | +16 个 250100~250115 常量 |
| `AppStartupLoading.lua` | 入口切 `Loading.Mahjong.MahjongSceneLoader` |
| `GenConfig.cs` / `link.xml` / `XLuaGenAutoRegister.cs` | 阶段 4 曾 +6 个桥接类型，12-23 下午全部回退移除；曾为修 Lua 协程补 `IEnumerator` bridge，去协程化后已回滚，`XLuaGen/` 回到修复前状态 |
| `EditorBuildSettings.asset` | 阶段 4 曾为 launcher(0) + 麻将场景副本(1)，动态挂载改造后已移除 index 1，仅剩 launcher |
| `GameRes.asset` | 注册 `_Art_Mahjong` 打包组 |

---

## 四、刻意保留 / 未迁移

- `Assets/Mahjong/` 已于 12-23 傍晚**完全删除**（含最后保留的 `Scenes/2_Game_Constructor_Framework.unity`）；玩法骨架改为运行时由代码动态创建并挂在 `GameFramework2D` 下，launcher 成为唯一场景
- 音效双轨：11 wav 在 `_Art_Mahjong/Audio`（prefab AudioSource 序列化引用），11 ogg 在 `Assets/Main/Sound/Effect/mahjong/`
- 成就系统 Lua 侧未实现，`MahjongAchievementsCtrl` 返回 0 占位
- `Assets/Main/Prefabs/UI/Mahjong/` 8 个窗口 prefab 按规则「UI 窗口 prefab 边界」保持原位，未进 `_Art_`

---

## 五、验证状态与待确认项

- **静态全绿**：各阶段 `luac -p` 全通过；迁移阶段 352 文件 GUID 零变化；清理后已删 383 个 GUID 悬空引用 0、`GameFramework.Mahjong` 残留 0；场景 0 麻将脚本 GUID；11 条 HUD 路径全部匹配；meta 齐全无重复 GUID；Unity batchmode 多次退出码 0、零 `error CS`、零 missing script
- **Play 模式实测已通过（历史阶段，改造前场景加载版）**（Unity batchmode 进 Play，事件驱动探测，零 Error / 零 Exception）：
  1. 启动链：launcher → XLua 初始化 → AppStartupLoading → `MahjongSceneLoader` Additive 加载 → `GridContainer` → `MahjongGame level=1` → 打开 `MahjongPlay`
  2. 棋盘渲染：`GridContainer` 328 个子节点，632 个 SpriteRenderer **全部加载到 sprite**（VEngine EditorAsset 路径加载正常）
  3. HUD 数值：9 个 Text 与 Lua 状态一致（`LevelNumberText=1`、`CounterText`/`matches=10`、`ShufflesCountText=5`、`HintsCountText=5`、`UndoCountsText=0`）
  4. 点击配对：Lua 模拟 `OnTileClicked` 消除一对 → 牌数 76→74、分数 0→240、可配对数 10→6、撤销栈 +1
  5. 胜利弹窗：触发 `OnWin()` → `#UIManager# OpenWindow name:MahjongWin`，窗口 Order 10000 正常置顶，无绑定异常
- **去协程化改造后复测**（同一事件驱动探测，零 Error / 零 Exception）：`[MahjongSceneLoader] begin Additive load` → `scene loaded, GridContainer found` → `MahjongGame started, level=1`；632 个 SpriteRenderer 全加载；HUD 9 个 Text 与 Lua 状态一致；模拟点击 76→74、分数 0→240；`MahjongWin` Order 10000 正常置顶。麻将侧 Coroutine 关键词残留 0，`Framework.Common.Coroutine` 引用 0，`IEnumeratorBridge` 引用 0。
- **动态挂载阶段 Play 运行时实测已通过（历史阶段，棋盘仍为独立 2D 场景节点，已被下一节取代）**（GUI 编辑器内借用临时 `[InitializeOnLoad]` 探测脚本自动进/出一次 Play，零 Error / 零 Exception，探测脚本跑完已删除）：
  1. **唯一场景**：`loadedScenes=1`，全程只有 launcher，未发生任何 Additive 场景加载；`GameFramework2D=found`，`CS.FrameworkEnv.RootName` 取到框架根
  2. **全部资源代码创建**：`MahjongRoot`（children=2）挂在 `GameFramework2D` 下；`GridContainer` 328 个子节点、632 个 SpriteRenderer **全部加载到 sprite**（`CHECK PASS`）；`Camera.main=MahjongCamera ortho=True size=9.6`，代码创建的相机被框架正确接管
  3. **HUD 动态创建**：窗口由 `UIManager` 挂到 `GameFramework2D/UI/UIContainer/Background`（`MahjongPlay` Order -10000）；UI 层 11 个 Text / 5 个 Button 全部由 `CreateHud()` 代码生成并绑定，数值与 Lua 状态一致（`LevelNumberText=1`、`ScoreCounterText=0`、`CounterText=6`、`ShufflesCountText=5`、`HintsCountText=5`、`UndoCountsText=0`），按钮文字 MAP/MENU/SHUFFLE/HINT/UNDO 正常
  4. **玩法与点击**：Lua 初始 `level=1 tiles=76 matches=6 score=0 hint=5 shuffle=5`；模拟点击配对 `before=76 after=74 score=0->240 matches=6 undo=1`，消除/计分/撤销栈全部生效
  5. **胜利弹窗**：`OnWin()` → `OpenWindow MahjongWin`，`Order=10000` 正常置顶，`WindowStack 0 MahjongPlay`，无绑定异常
  6. **启动链完整**：`xLua StartGame` → `AppStartupLoading:OnPushInitOk` → `[MahjongSceneLoader] dynamic root created under GameFramework2D` → `OpenWindow MahjongPlay` → `MahjongGame started, level=1`；无 `[MahjongSceneLoader] start failed` 回退、无 XLua 反射缺失（仅 `Delay Type` 正常延迟注册日志）
  7. 退出 Play 时 XLua Shutdown 会打印 `CSharpCallLuaInterface.ClearEventRef not found!` / `remain Requests: 0` 两条 `[Error]`，属框架退出清理的既有常规日志（历史退出记录中同样出现），与麻将玩法无关；玩法运行期零 Error / 零 Exception
- **窗口内 UI 棋盘改造后 Play 运行时实测已通过（当前版本）**（同一 `[InitializeOnLoad]` 探测方式，零运行期 Error / 零 Exception，探测脚本跑完已删除）：
  1. **层级纠正**：`顶层 MahjongRoot=null(OK)`、`顶层 MahjongCamera=null(OK)`、`Camera.main=null`（无独立玩法相机）；`MahjongPlay 窗口=found, children=4`（GuiMask / Board / TopBar / BottomBar）；`Board` 父节点=`MahjongPlay`、`siblingIndex=1`、`localScale=(0.68, 0.68, 1.00)`；`loadedScenes=1`
  2. **棋盘与资源**：`Board children=328`（252 个 GridCell + 76 张牌，均由代码动态创建）；`Board 内 Image 总数=328 已加载 sprite=328` → `CHECK PASS`；`Board 内 Button 总数=76` → `CHECK PASS`；`Board 父节点` 为窗口而非框架根
  3. **UI 点击链路**：取可配对牌 `id=8`，对其 `MahjongTile_8` 的 `Button.onClick.Invoke()` → `firstSelectedId=8` → `CHECK PASS UI 点击链路`，证明「UI 按钮 → Lua 玩法」全链路打通，不再依赖射线与每帧轮询
  4. **玩法与 HUD**：Lua `level=1 tiles=76 matches=6 score=0 container=true`；模拟点击配对 `76→74、score 0→240、undo=1`；UI 层 11 个 Text 与 Lua 状态一致（`LevelNumberText=1`、`CounterText=6` 等）。本轮 `hint=0 shuffle=0` 是多次 Play 探测累积消耗本地存档道具次数所致，HUD 与数据层仍一致
  5. **启动链与弹窗**：`xLua StartGame` → `AppStartupLoading:OnPushInitOk` → `OpenWindow MahjongPlay` → `[MahjongPlayView] board created, level=1`；`OnWin()` → `MahjongWin` Order 10000 正常置顶，`WindowStack 0 MahjongPlay`
  6. 退出 Play 时的 `ClearEventRef not found` / `remain Requests: 0` 仍为 XLua Shutdown 常规日志，与玩法无关
- **仍需真机确认**：AB 打包后的 sprite 加载（当前 Editor 走 simulation 路径，未验证 AB 包内资源）；UI 按钮的实机触摸手感、多分辨率下 Board 缩放适配与 Lose 弹窗
- **备份**：`.workbuddy/backups/` 下按阶段留存（合规改造、美术迁移、Button/Text 替换、全 Lua 重写、资源桥接、C# 存量清理各一份；清理备份 `mahjong_cleanup_20261223_144305`、XLua 重新生成前备份 `xlua_gen_20261223_151902`、去协程化改造前备份 `mahjong_decoroutine_20261223_162317`、动态挂载改造前备份 `mahjong_dynamic_20261223_170553`、UI 棋盘改造前备份 `mahjong_ui_board_20261223_190502`）
