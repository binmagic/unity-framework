# CLAUDE.md — 项目指南

## 项目概述

**类型**: 移动端 手机游戏（Android + iOS）
**Unity 版本**: 2022.3.62f3c1 (LTS)
**渲染管线**: Universal Render Pipeline (URP) 14.0.12
**脚本语言**: C# + Lua（通过 XLua 热更新框架）

---

## 目录结构

```
unity-framework/
├── Assets/                     # Unity 主资源目录（业务代码全在此，工程根仅 IDE/构建产物）
│   ├── _Art_{命名空间}/         # 美术资源根目录（png/精灵图/图集等，见下方规范）
│   ├── Main/                   # 游戏核心资源和代码
│   │   ├── Scripts/            # C# 代码（主仓库直接追踪，非子模块）
│   │   ├── LuaScripts/         # Lua 热更新脚本（8 个顶层目录）
│   │   ├── DataTable/          # 数据表和本地化
│   │   ├── LuaTxt/             # Lua 文本资源
│   │   └── Prefabs/            # 预制体（UI/Demo 等）
│   ├── Editor/                 # 编辑器扩展和工具
│   ├── Plugins/                # 第三方插件（DLL、SDK 等）
│   ├── Resources/              # Unity Resources 目录
│   ├── Scenes/                 # 场景
│   ├── AVProVideo/             # 第三方视频播放插件
│   ├── XLuaExtension/          # XLua 扩展
│   ├── WebGLTemplates/         # WebGL(微信小游戏) 模板
│   └── launcher.unity          # 启动场景
├── ProjectSettings/            # Unity 项目设置
├── Packages/                   # Unity Package Manager 配置
├── Docs/                       # 设计文档（功能设计 / 技术实现成对组织）
└── AssetBundles/               # 打包产物
```

> 本工程从上游 SLG 母工程裁剪而来。母工程曾有 `MapEditor/`、`Tools/`、`proj_android/`、`proj_xcode/`、`proj_CN/` 等目录，本工程未包含；`Scripts`、`DataTable` 在母工程是 Git 子模块，本工程为主仓库直接追踪。`Docs/` 为本工程新建，非母工程遗留。

---

## 美术资源目录规范（`Assets/_Art_{命名空间}/`）

**所有美术资源一律放在 `Assets/_Art_{命名空间}/...` 下，不限于 UI 目录。**

- **目录格式**：`Assets/_Art_{命名空间}/`，`{命名空间}` 为 PascalCase 的模块/项目标识，如 `_Art_Demo`、`_Art_Mahjong`、`_Art_LastDay`、`_Art_Barrel`。一个模块一个目录。
- **归属资源**：各类 `.png`、精灵图（Sprite）、图集（SpriteAtlas / `.spriteatlasv2`）、`.jpg`/`.psd`/`.tga` 等图片源文件，以及由它们衍生的贴图、材质、美术字体、plist 等美术资产。
- **内部组织**：按资源用途分子目录（参照 `_Art_Demo/UI/` 等，按 UI、Audio、Effect 等用途分组），不按 UI/非 UI 划分；目录需带标准 folder `.meta`。
- **路径引用**：代码中一律用 `Assets/_Art_{命名空间}/...` 完整路径，配合 `LoadSprite`、`UIAssets`、`VFXAssets` 等机制使用。
- **禁止**：把美术资源散放在 `Assets/Main/Prefabs/`、`Assets/Main/Sprites/`、`Assets/{模块}/Sprites/` 等非 `_Art_` 目录；新建不带 `_Art_` 前缀的美术顶层目录；`{命名空间}` 用小写/下划线/自创缩写。
- **音效例外**：框架 `SoundAssets` 播放的音效仍按 `SoundAssets` 规则放 `Assets/Main/Sound/`；模块自带音频可随美术包放 `Audio/`。
- **边界**：UI 窗口 prefab 仍按 `UIConfig.PrefabPath` 放 `Assets/Main/Prefabs/UI/`（与 Lua 目录镜像），不受本规范约束；本规范管的是图片/精灵图/图集等美术源资源。
- 完整格式与禁止事项见 `Assets/.claude/rules.md` 的「美术资源目录规范（_Art_{命名空间}）」章节。

---

## 启动流程

```
launcher.unity
  → ApplicationLaunch.cs (MonoBehaviour, DontDestroyOnLoad)
    → 检测屏幕方向/布局
    → 下载热更资源（DownloadManifestState）
    → GameEntry.Init() 初始化所有核心管理器
    → XLuaManager 启动 Lua 虚拟机
    → GameMain.lua (Lua 入口)
      → AppStartupLoading.lua (加载流程)
```

---

## 核心架构

### C# 层 — 框架与底层

**入口类**: `GameEntry`（静态类，`Assets/Main/Scripts/Framework/GameEntry.cs`）

管理所有核心组件：
```csharp
GameEntry.Event       // 事件系统
GameEntry.Resource    // 资源管理
GameEntry.Network     // 网络连接
GameEntry.Sound       // 声效管理
GameEntry.Setting     // 客户端设置存储
GameEntry.Lua         // XLua 脚本管理
GameEntry.Shader      // Shader 管理
GameEntry.Data        // 玩家数据
GameEntry.pb          // Protobuf 预处理
GameEntry.Timer       // 定时器
GameEntry.GlobalData  // 全局数据
GameEntry.Sdk         // 原生系统 SDK
GameEntry.Device      // 设备信息
GameEntry.Localization // 本地化
GameEntry.ConfigCache // 配置缓存
GameEntry.BuildAnimatorManager // 建筑动画
```

### Lua 层 — 业务逻辑热更新

**入口文件**: `Assets/Main/LuaScripts/GameMain.lua`

**顶层目录（固定 9 个，不可新建）**:
| 目录 | 职责 |
|------|------|
| `Global/` | 全局模块加载与全局命名空间（`Global.lua` 是唯一加载入口，有依赖顺序） |
| `Framework/` | 框架层：OOP 系统、UI 基类、事件、定时器、日志 |
| `Common/` | Lua 语言级扩展与 C# 交互封装（与游戏逻辑无关，含第三方库） |
| `Util/` | 游戏业务工具类（全局 require） |
| `DataCenter/` | 数据管理中枢 + 各业务 Manager |
| `Net/` | 网络协议：消息定义、路由、消息类 |
| `UI/` | UI 窗口（MVC），当前含 Demo 演示流程 4 个窗口 |
| `Loading/` | 启动加载流程、热更版本检测 |

> 本工程为 Demo 演示工程，从上游 SLG 母工程裁剪而来：母工程的 `Slg/`、`Scene/` 顶层目录及旧业务目录**已移除**。

**OOP 系统**: 所有类用 `BaseClass(name, super)`；类名=文件名=变量名三者一致；生命周期 `__init`（初始化字段）/ `__delete`（字段置 nil，一一对应）；单例继承 `Singleton` 用 `GetInstance()`；只读常量用 `ConstClass` 包装

**方法定义两种风格**（单文件内不混用）: ① `local function` + 末尾导出 ② `function Class:Method()`；文件末尾必须 `return 类变量`

**详细总纲见 `Assets/.claude/lua-architecture.md`**

**UI 框架**: MVC 模式
- `UIBaseView` — 视图层
- `UIBaseModel` — 数据模型层
- `UIBaseCtrl` — 控制器层

**UI 层级顺序**: Scene → Background → UIResource → Normal → Info → Dialog → Guide → TopMost → TopCanvas

**UI 模块注册规则**:
- `UIWindowNames.lua`: 窗口名常量表，格式 `Name = "Name",`（4空格缩进，key=value同名）
- `UIConfig.lua`: 窗口路由表，格式 `[UIWindowNames.XXX] = "UI.路径.Config",`（tab缩进）
- Config 路径前缀只允许 `UI.`（Demo 窗口用 `UI.Demo.`），禁止自创命名空间
- Lua 文件放 `LuaScripts/UI/` 下，不可新建顶层目录
- 详细规则见 `Assets/.claude/rules.md`
- 目录结构规范见 `Assets/.claude/ui-directory-structure.md`

**全局资源表（`Assets/Main/LuaScripts/Global/EnumType.lua`）**:
- `UIConfig` + `UIWindowNames`: 窗口 prefab，配套 `UIManager:OpenWindow`
- `UIAssets`: 直接实例化的 cell/item/子组件 prefab，配套 `InstantiateAsync`
- `VFXAssets`: UI 特效 prefab，配套 `AddUIEffect`/`RemoveUIEffect`
- `SoundAssets`: 音效路径常量表，配套 `SUSoundUtil.PlayEffect`

**SoundAssets 定义规则**（`EnumType.lua` 约 1438 行）:
- 全局表，把逻辑名映射到音效资源路径
- 格式 `逻辑名 = "音效路径", -- 中文注释`（说明音效用途）
- 缩进：4 空格
- 逻辑名 PascalCase，业务音效惯用 `Music_Effect_` 前缀，部分用 `Effect_` / `Click_` / `SU_` / `UI_` 前缀
- 路径两种写法：① 短路径（相对 Sound 根目录），如 `"effect_open"`、`"btn/StereoButtons"`、`"city/TrainTroops"`；② 完整路径，如 `"Assets/Main/Sound/Effect/ui/xxx.ogg"`（需精确指定文件时用）
- 短路径按子目录组织：`building/`、`city/`、`ui/`、`btn/`、`world/`、`barrel_new/` 等
- 使用：`SUSoundUtil.PlayEffect(SoundAssets.Music_Effect_Button)`，循环音效用 `PlayLoopEffect`，背景乐用 `PlaySound`
- 可拼接动态后缀：`SoundAssets.Click_Monster_Female .. tostring(index)`
- 禁止：硬编码音效字符串（必须走 SoundAssets）、逻辑名重复、新建其他全局音效表
- 详细规则见 `Assets/.claude/rules.md`

**全局模块加载**: `Assets/Main/LuaScripts/Global/Global.lua`

### 数据层（DataCenter）

- **DataCenter** (`LuaScripts/DataCenter/DataCenter.lua`): 全局数据管理中枢，懒加载所有 Manager
- 访问方式: `DataCenter.XxxManager:Method()`（全局可用，首次访问时 `require` + `New()` 并缓存）
- 类角色（按后缀）: `*Manager` 管理器（注册到 DataCenter）、`*Template` 配置行类、`*Info` 数据实体、`*Data` 数据管理器
- 生命周期: `__init(self)` 初始化字段 / `__delete(self)` 字段置 nil（一一对应，防泄漏）
- 网络回调命名: `XxxHandle`（响应）、`PushXxxHandle`（推送）；处理后用 `EventManager:Broadcast` 通知 UI
- 新增管理器两步: ① `Managers` 表加 `XxxManager = "DataCenter.Xxx.XxxManager"` ② 末尾加 `---@field XxxManager XxxManager`
- **LuaEntry** (`LuaScripts/DataCenter/Global/LuaEntry.lua`): 与 DataCenter 并列的核心数据入口（类似 C# `GameEntry.Data`）
  - 持有最核心高频数据: `LuaEntry.Player`（玩家）、`LuaEntry.DataConfig`（配置）、`LuaEntry.Resource`（资源）、`LuaEntry.Effect`、`LuaEntry.GlobalData`、`LuaEntry.Network`
  - 冒号方法风格的单例表（非 BaseClass）；生命周期 `Init/onMessage/StartGame/EndGame/Uninit` 由框架调用
  - 登录消息回来时 `onMessage` 会**重新 New** Player 等对象（防数据串乱）→ 不要缓存 `LuaEntry.Player` 引用，每次直接取
  - 随开局启动的 Manager 在 `LuaEntry:StartGame()` 中 `Startup`，并在 `EndGame()` 对应 `Delete`
  - 访问 `LuaEntry.Player` 前框架须已 `Init()`（登录前/简化流程可能为 nil，需判空）
- 详细规则见 `Assets/.claude/datacenter-conventions.md`

### 网络架构

- **SmartFox2X**: 主要服务端通信协议
- **Protobuf**: 序列化支持
- **BestHTTP**: HTTP 通信层
- **CrossNetworkManager**: 跨服网络支持

---

## 代码统计

| 文件类型 | 数量 |
|---|---|
| C# 文件（Assets 总计） | ~738 |
| C# 文件（排除 3rdParty） | ~390 |
| Lua 脚本 | 169 |
| Prefab 预制体 | ~406 |
| Unity 场景 | 21 |
| Shader / ShaderGraph | ~45 |

---

## 关键代码路径

### C# 核心模块

| 模块 | 路径 | 说明 |
|---|---|---|
| 应用入口 | `Assets/Main/Scripts/Application/ApplicationLaunch.cs` | 游戏启动 MonoBehaviour |
| 框架入口 | `Assets/Main/Scripts/Framework/GameEntry.cs` | 全局静态管理类 |
| 资源管理 | `Assets/Main/Scripts/Framework/ResourceManager.cs` | 资源加载/卸载 |
| 网络管理 | `Assets/Main/Scripts/Manager/NetworkManager.cs` | 网络连接管理 |
| 场景画质 | `Assets/Main/Scripts/Scene/SceneQualitySetting.cs` | 场景画质设置 |
| UI 系统 | `Assets/Main/Scripts/UI/` | UI 管理（~35 个文件） |
| XLua 桥接 | `Assets/Main/Scripts/XLua/` | Lua 热更新桥接 |
| SDK 管理 | `Assets/Main/Scripts/Framework/SDKManager/` | 平台抽象层 |

### Lua 核心模块

| 模块 | 路径 | 说明 |
|---|---|---|
| 入口 | `GameMain.lua` | Lua 主入口 |
| 全局配置 | `Global/Global.lua` | 全局模块加载 |
| UI 管理 | `Framework/UI/UIManager.lua` | UI 操作、层级、缓存 |
| UI 基类 | `Framework/UI/Base/UIBaseView.lua` | UI 视图基类 |
| 事件系统 | `Framework/UI/Message/EventManager.lua` | 事件订阅/派发 |
| 网络层 | `Net/NetworkManager.lua` | 网络消息处理 |
| 定时器 | `Framework/Updater/TimerManager.lua` | 定时器管理 |
| 日志 | `Framework/Logger/Logger.lua` | 日志系统 |

---

## 第三方库

### Unity Package Manager 依赖

**直接依赖**（manifest.json）：

| 包 | 版本 | 来源 | 说明 |
|---|---|---|---|
| `com.unity.render-pipelines.universal` | 14.0.12 | builtin | URP 渲染管线 |
| `com.unity.cinemachine` | 2.10.7 | registry | 摄像机系统 |
| `com.unity.textmeshpro` | 3.0.9 | registry | 文本渲染 |
| `com.unity.timeline` | 1.7.7 | registry | 时间轴动画 |
| `com.unity.ugui` | 1.0.0 | builtin | UI 系统基础 |
| `com.esotericsoftware.spine.spine-unity` | 4.3 | git | Spine 2D 骨骼动画 |
| `com.esotericsoftware.spine.spine-csharp` | 4.3 | git | Spine C# 核心库 |
| `com.besty.unity-skills` | git | git | Unity 技能系统 |
| `com.unity.collab-proxy` | 2.7.1 | registry | Unity Collaborate |
| `com.unity.test-framework` | 1.1.33 | registry | 测试框架 |
| `com.unity.feature.development` | 1.0.1 | builtin | 开发工具集（含 IDE 支持、Profiler、代码覆盖率等） |
| `com.unity.ide.rider` | 3.0.40 | registry | JetBrains Rider 支持 |
| `com.unity.ide.visualstudio` | 2.0.27 | registry | Visual Studio 支持 |
| `com.unity.ide.vscode` | 1.2.5 | registry | VS Code 支持 |

**间接依赖**（被直接依赖自动引入）：

| 包 | 版本 | 被谁引入 | 说明 |
|---|---|---|---|
| `com.unity.burst` | 1.8.21 | URP | 高性能编译 |
| `com.unity.mathematics` | 1.2.6 | URP / Burst | 数学库 |
| `com.unity.render-pipelines.core` | 14.0.12 | URP | 渲染管线核心 |
| `com.unity.shadergraph` | 14.0.12 | URP | Shader 可视化编辑 |
| `com.unity.render-pipelines.universal-config` | 14.0.10 | URP | URP 配置 |
| `com.unity.nuget.newtonsoft-json` | 3.2.1 | unity-skills | JSON 序列化（Newtonsoft.Json） |
| `com.unity.performance.profile-analyzer` | 1.2.3 | feature.development | 性能分析器 |
| `com.unity.testtools.codecoverage` | 1.2.6 | feature.development | 代码覆盖率 |
| `com.unity.editorcoroutines` | 1.0.0 | feature.development | 编辑器协程 |
| `com.unity.settings-manager` | 2.1.0 | testtools.codecoverage | 设置管理 |
| `com.unity.searcher` | 4.9.2 | ShaderGraph | 搜索器 |
| `com.unity.ext.nunit` | 1.0.6 | test-framework / Rider | NUnit 测试框架扩展 |

**内置模块**（`com.unity.modules.*`，均 1.0.0）：

ai, androidjni, animation, assetbundle, audio, cloth, director, imageconversion, imgui, jsonserialize, particlesystem, physics, physics2d, screencapture, terrain, terrainphysics, tilemap, ui, uielements, umbra, unityanalytics, unitywebrequest（含 assetbundle / audio / texture / www 扩展）, vehicles, video, vr, wind, xr

### 关键第三方库（Assets/Main/Scripts/3rdParty）

| 库 | 说明 |
|---|---|
| **XLua** | 腾讯 Lua 热更新框架 |
| **Best HTTP** | HTTP 网络库 |
| **SmartFox2X** | SmartFox Server 客户端 |
| **Google.Protobuf** | Protobuf 序列化 |
| **LitJson** | JSON 解析 |
| **SQLite4Unity3d** | SQLite 数据库 |
| **XAssetPro** | 资源管理/热更 |
| **Graphy** | 性能监控面板 |
| **GPUSkinning** | GPU 蒙皮动画 |
| **DOTween** | 动画缓动库 |
| **Odin Inspector** | Unity 编辑器增强 |

**WebGL 原生 Lua 源码**：工程根 `WebGLPlugins/` 提供 XLua WebGL 构建所需的完整源码 —— Lua 5.3.4 核心 + i64/perf/xlua + 生产 ABI 兼容层（cutils/md5/base64/AES/split/native/pbnode/async）+ SFS2X 序列化 + lua-protobuf + lpeg + lua-mpack + rapidjson + zlib 1.3.1。由 `Assets/Plugins/WebGL/xlua_webgl*.cpp` 分 8 个翻译单元 include（核心 / pb+mpack / lpeg / zlib 4 个 / C++ 模块）；原因与约束见 `WebGLPlugins/README.md`。验收：`Tools/wasm_symbol_check.py` 返回 `exit=0`。

**XLua 原生库版本统一为 Lua 5.3.4**：`Assets/Plugins/` 下 Win64/Win32（`x86_64/xlua.dll`、`x86/xlua.dll`）、Android 三 ABI（`Android/libs/*/libxlua.so`）、WSA x86/x64 已全部替换为 Lua 5.3.4 构建（`xlua_get_lib_version()`=105，Win 端 276 导出契约与旧 5.4.6 版逐条一致）。**字节码编译器按目标切换**：`Tools/LuaC/luac534.exe`（Lua 5.3.4，Android/Win64/WSA）与 `Tools/LuaC/luac.exe`（Lua 5.4.6，iOS/macOS/Linux 等未替换平台），`XLuaMenu.RuntimeLuaVersionForTarget(activeBuildTarget)` 自动选择；WebGL/Win32 仍拷贝源码。母工程 `C:/Users/a/Documents/LastZ/xlua_build_work/compat/build_xlua_with_libs-git/build` 的 `CMakeLists.txt` 在 `XLUA_PRODUCTION_COMPAT=ON` 下强制 `LUA_VERSION=5.3.4`，并用 `lua-compat/compat_lua54.c` 为 5.4 专属导出补 5.3 shim。一键脚本 `build_all_platforms_lua534.sh`；iOS/macOS/Linux/UWP-ARM 需在对应机器上跑该脚本的对应分支（详见 `xlua_build_work/compat/UNIFY_LUA534_REPORT.md`）。

---

## 国际化

本地化资源位于 `Assets/Main/DataTable/Localization/`，当前工程仅内置 `English`。

> 母工程支持 16 种语言（含阿拉伯语 RTL），本工程已裁剪至 English。C# 侧的 RTL 适配代码 `Assets/Main/Scripts/UI/Arabic/` 仍保留，接入多语言时可复用。

---

## 构建与部署

- **目标平台**: Android / iOS / WebGL（微信小游戏，见 `Assets/WebGLTemplates/`）
- **启动场景**: `Assets/launcher.unity`

---

## 版本控制

Scripts、DataTable 均由**本仓库直接追踪**（工程根 `.gitmodules` 不存在，无 Git 子模块）。

> 母工程曾将 `Assets/Main/Scripts`（barrelscript.git）与 `Assets/Main/DataTable`（barreldata.git）作为独立 Git 子模块。本工程已并入主仓库统一追踪——修改 C# 或数据表直接提交到本仓库即可。

---

## 相关文档

- **Lua 整体架构与编写规范（总纲）**: `Assets/.claude/lua-architecture.md`
- **编码规范**: `Assets/.claude/rules.md`
- **参考文档**: `Assets/.claude/reference.md`
- **UI 目录结构规范**: `Assets/.claude/ui-directory-structure.md`
- **UI 代码编写规范**: `Assets/.claude/ui-coding-conventions.md`
- **UI 组件参考手册**: `Assets/.claude/ui-components-reference.md`
- **UI Prefab 制作规范**: `Assets/.claude/ui-prefab-conventions.md`
- **DataCenter 编写规范**: `Assets/.claude/datacenter-conventions.md`

---

## 配置表读取规范（LocalController）

游戏配置表（Excel 导出的 `LuaDatatable/` 下 381 个 lua 表）统一通过 `LocalController` 读取。

**定义位置**：`Assets/Main/LuaScripts/Common/LocalController.lua`（全局注册于 `Global.lua`，全项目直接用，无需 require）。

### 表结构

每张表是 `{ index = {列名→{列号,类型}}, data = {行号→数据数组} }` 结构。查值 = 用 `index` 找列号，再从 `data` 对应行取该列。

### 加载机制（懒加载 + 缓存）

- **不预加载**。首次访问某表时才 `require("LuaDatatable." .. 表名)`，由 `XLuaManager.CustomLoader` 从 AssetBundle 读 `.bytes`（源文件在 `DataTable/Lua/LuaDatatable/`，运行时读 `DataTable/LuaTxt/` 下的字节码）
- 加载后缓存在 `LocalController.xmlValue`，后续命中缓存零成本
- 表名常量定义在 `Global/EnumType.lua` 的 `TableName` 表（如 `TableName.HeroColor = "APS_hero_color"`）
- 支持 AB 测试表（`GetABTestTableName` 自动切换 `xxx_B` 变体）

### 读取 API（全局函数，均在 LocalController.lua 末尾定义）

| 函数 | 用途 | 使用量 | 推荐度 |
|------|------|--------|--------|
| `GetTableData(TableName.X, id, "列名", 默认值)` | 取单个字段原始值（最高效，直接取列不产生临时数据） | ~2380 | ★ 首选 |
| `GetTableNumber(TableName.X, id, "列名")` | 取字段并转 number | ~70 | 需数字时 |
| `GetTableString(TableName.X, id, "列名")` | 取字段并转 string | ~27 | 需字符串时 |
| `GetTableDataLine(TableName.X, id)` | 取整行访问器（LineData） | ~3 | 需整行时 |
| `GetTable_array_s/i/f(TableName.X, id, "列名", 分隔符)` | 把 `"1,2,3"` 列拆成数组并**缓存** | 极少 | 仅个别列需拆数组时 |
| `LocalController:instance():visitTable(TableName.X, function(id, lineData) ... end)` | 遍历整张表（回调返回 true 可中断） | ~279 | 批量初始化配置时 |

### 典型用法

```lua
-- 1. 取单值（最常用）
local para1 = GetTableData(TableName.ActivityPanel, activityId, "para1")
local lv = GetTableNumber(TableName.HeroColor, 2, "star_up_1")

-- 2. 遍历整表（Manager 初始化时批量读配置）
LocalController:instance():visitTable(TableName.BattlePass, function(id, lineData)
    local item = ActBattlePassTemplate.New()
    item:InitData(lineData)              -- lineData:getValue("列名") / getIntValue / getStrValue
end)

-- 3. 取整行
local line = GetTableDataLine(TableName.X, id)
local v = line:getValue("列名")
```

### 规则

1. **读配置一律走 `GetTableData` 系列全局函数**，不要手动 require `LuaDatatable.*`
2. **取单值优先 `GetTableData`**（最高效），需要类型转换才用 `GetTableNumber`/`GetTableString`
3. **批量读表用 `visitTable`**，配合 Template 类的 `InitData(lineData)` 解析成对象（见 DataCenter 规范）
4. **表名用 `TableName.XXX` 常量**（`EnumType.lua` 定义），不要硬编码表名字符串
5. **数组列用 `GetTable_array_*`**（带缓存），仅在个别列需拆分时用，不要滥用
6. `visitTable` 回调签名是 `function(id, lineData)`，`lineData:getValue/getIntValue/getStrValue("列名")` 取字段
