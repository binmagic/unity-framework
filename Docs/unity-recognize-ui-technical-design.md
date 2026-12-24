# 识图生成 UI 组件（Unity 版） 技术实现文档

> 对应功能设计：[unity-recognize-ui-functional-design.md](./unity-recognize-ui-functional-design.md)
> 移植来源：[Cowart 识图生成 UI 技术实现](./cowart-recognize-ui-technical-design.md)（流水线、噪声阈值、错误码语义）、[Cowart 识图生成 UI 功能设计](./cowart-recognize-ui-functional-design.md)
> 状态：**§13 为当前流程，§16 为最新的类型与阈值约定**。识别后只做原图标注和可编辑层级树，不落盘 prefab / Lua / 注册表。§1–§12 里关于生成产物的部分保留作历史方案，实现时不要再接上窗口。类型清单以 §16 的 18 条为准（§13 与 §15.1 的清单已过时）。
> 涉及文件：见第 6 节。

## 0. 已探明的现有代码约束

本节每条都经过代码核实并附行号。**这是本文最有价值的部分**——它拦住实现期必然会踩的坑。开工前请逐条读完。

### 0.1 框架不支持 Model，MVC 实际是 CV

`Assets/Main/LuaScripts/Framework/UI/UIWindow.lua` 的 `DataClass` 字段只有 `Name / Layer / Ctrl / View / PrefabPath / State / OpenOptions / CloseTimer / InstanceRequest`，**没有 Model**。`UIManager.lua:403-406` 开窗时只做两次实例化：

```lua
window.Ctrl = config.Ctrl.New()
window.View = config.View.New(layer, ui_name, window.Ctrl, config)
```

`Assets/Main/LuaScripts/UI/` 下 `*Model.lua` **零个**。`UIBaseModel.lua` 基类确实存在于 `Framework/UI/Base/`，但无人继承。

**影响**：只生成 `Config` + `View` + `Ctrl` 三个文件。生成 `Model.lua` 不会被任何代码加载，是纯死代码。

### 0.2 `WebRequestManager` 在编辑器里用不了

`Assets/Main/Scripts/Manager/WebRequestManager.cs:19`：

```csharp
public class WebRequestManager : SingletonBehaviour<WebRequestManager>
```

它是 MonoBehaviour 单例，依赖场景里的实例与 `Update` 驱动。**编辑器非播放态拿不到实例**。

**影响**：必须自建编辑器 HTTP 通道——裸 `UnityWebRequest` + `EditorApplication.update` 手动泵送。

### 0.3 参考分辨率有三份，互相矛盾

| 位置 | 值 |
|---|---|
| `Assets/Main/Prefabs/UnityGameFramework/GameFramework.prefab:162` 与 `:482` | 800 × 600 |
| `Assets/Scenes/ui_preview.unity:176` | 1080 × 1920 |
| `Assets/Main/Prefabs/UI/LianLian/LianLianMain.prefab` 根节点自身 `sizeDelta` | 750 × 1349.9 |

运行时 UI 根挂的 `CanvasScaler` 是 800×600，预览场景是 1080×1920，而实际窗口 prefab 的根节点是固定尺寸 750×1349.9——它**不依赖** `CanvasScaler` 的参考分辨率。

**影响**：换算基准**不挂** `CanvasScaler`。照抄 `LianLianMain.prefab` 的固定尺寸根节点范式，参考框取 750×1350。这样三份分裂的参考分辨率都不影响产物。

### 0.4 窗口 prefab 根节点是居中固定尺寸，不是全屏拉伸

`LianLianMain.prefab` 根节点（`m_Name: LianLianMain`，文件第 423 行起）的 `RectTransform`：

```
m_AnchorMin:        {x: 0.5, y: 0.5}
m_AnchorMax:        {x: 0.5, y: 0.5}
m_AnchoredPosition: {x: 0, y: 7.9258}
m_SizeDelta:        {x: 750, y: 1349.9}
m_Pivot:            {x: 0.5, y: 0.5}
```

挂的组件是 `CanvasRenderer` + `Image`，**没有 `Canvas`、没有 `CanvasGroup`**（`Canvas` 由 `UIManager` 的层节点提供）。

**影响**：生成的根节点照抄这套——居中锚点 + 固定 `sizeDelta` + `Image` 底板。不要挂 `Canvas`/`CanvasScaler`/`CanvasGroup`。

### 0.5 文本组件：`UINewTMPText` 是指定方向，`UITextMeshProUGUIEx` 已弃用

两者绑定的 C# 组件**完全相同**：

- `UINewTMPText.lua:15` → `typeof(CS.NewTMPText)`
- `UITextMeshProUGUIEx.lua:15` → `typeof(CS.NewTMPText)`

框架的意图写在注释里，两处互相印证：

- `UINewTMPText.lua:4`：「等同于UITextMeshProUGUIEx，**以后不要使用**UITextMeshProUGUIEx」
- `UITextMeshProUGUIEx.lua:9`（L3 头）：「Component 层旧版 TMP 增强封装，**已弃用**（应改用 UINewTMPText）」

实际用量是 `UITextMeshProUGUIEx` 33 处 / `UINewTMPText` 0 处——但那 33 处是历史存量。生成器产出的是**新代码**，应跟框架指定的方向。

**影响**：prefab 上挂 `NewTMPText`（挂原生 `TMPro.TextMeshProUGUI` 会导致 Lua 侧 `GetComponent` 拿到 nil，绑定失败）；`ComponentDefine` 里写 `UINewTMPText`。因为两者 C# 侧同一个组件，这个选择零运行风险。

另注：`UITextMeshProUGUI.lua:16` 绑的是 `typeof(CS.TMPro.TextMeshProUGUI)`（原生），与上面两个不是一回事，catalog 不使用它。

### 0.6 只有 `Global.lua` 里 require 过的组件才能给 `AddComponent` 用

`Assets/Main/LuaScripts/Global/Global.lua:82-118` 是 UI 组件的全局注入清单。只有在此 require 过的才是全局变量，`self:AddComponent(X, path)` 里的 `X` 必须来自这份清单。

清单内可用的（37 个）：`UILayerComponent` `UICanvas` `UITextMeshProUGUI` `UITextMeshProUGUIEx` `UIText` `UIOutline` `UITweenNumberText` `UINewText` `UINewTMPText` `UIImage` `UIRawImage` `UISlider` `UIInput` `UIButton` `UIButton_LongPress` `UIToggle` `UIUnlimitedScrollView` `UIAnimator` `UISimpleAnimation` `UIScrollRect` `UIEventTrigger` `UIScrollView` `UIScrollViewEx` `UIHorizontalOrVerticalLayoutGroup` `UICanvasGroup` `UIShadow` `UIDropdown` `UITMPDropdown` `UILayoutElement` `UILoopListView2` `UIScrollViewExclusive` `HorizontalInfinityScrollView` `GridInfinityScrollView` `UIScrollPage` `UISpine` `UITMPInput`

**不在清单内**（初次探索误报为可用）：`CircleImage`、`UIPlayerHead`、`UIPlayerHeadNew`、`UICommonHead`、`UIEmpty4Raycast`、`UIBoxCollider2D`、`UISpine` 以外的部分组件。

**影响**：catalog 的 `luaComponent` 字段只允许填清单内的名字。头像类退化为 `UIImage`。这条要用测试锁住（见 §8）。

### 0.7 换行符是分裂的，写错会造成全文件 diff

| 文件 | 换行 | 缩进 |
|---|---|---|
| `Assets/Main/LuaScripts/UI/Config/UIWindowNames.lua` | **CRLF** | 4 空格 |
| `Assets/Main/LuaScripts/UI/Config/UIConfig.lua` | **CRLF** | **TAB** |
| `Assets/Main/LuaScripts/UI/**/{Config,*View,*Ctrl}.lua`（20+ 个） | **LF** | 4 空格 |

全部 UTF-8 **无 BOM**。仓库**没有** `.gitattributes`，所以 git 不会做换行归一化——写错一个字符，整个文件都会显示为改动。

**影响**：注入注册表写 `\r\n`，新建窗口文件写 `\n`。**禁止用 `Environment.NewLine`**（macOS 上是 `\n`，写注册表就错）。编码固定 `new UTF8Encoding(false)`。

### 0.8 `Packages/manifest.json` 里没有 EditorCoroutines，也没有 Newtonsoft

实际核实结果：

- `com.unity.test-framework`: **1.1.33** ✓ 在
- `com.unity.editorcoroutines`: ✗ **不在**
- `com.unity.nuget.newtonsoft-json`: ✗ **不在**

初次探索两处误报。

**影响**：JSON 用工程内的 `LitJson`（`Assets/Main/Scripts/3rdParty/LitJson/`）。异步自建（见 0.2）。测试可以用 test-framework，但工程里目前零测试目录、零 nunit asmdef——本功能是引入测试的切口。

### 0.9 引擎是团结引擎（Tuanjie），不是标准 Unity

`ProjectSettings/ProjectVersion.txt`：

```
m_EditorVersion: 2022.3.62f3c1
m_EditorVersionWithRevision: 2022.3.62f3c1 (1623fc0bbb97)
```

`2022.3` 这个大版本号标准 Unity 不存在。旁证：`manifest.json` 有 `com.qq.weixin.minigame` 指向 `minigame-tuanjie-transform-sdk`。

**影响**：文档与注释写「团结引擎 2022.3.62f3c1」。编辑器 API 与 Unity 2022 LTS 基本一致，但遇到 API 差异时以团结引擎文档为准。

### 0.10 `Log` 的 Debug/Info/Warning 会被裁掉

`Assets/Main/Scripts/Common/Log/Log.cs`：`Debug` / `Info` / `Warning` 系列都带 `[Conditional("DEBUG")]`（第 52/63/75/88/102/114 行等），`Error` 系列不带（第 259 行起）。且 `Log` 依赖 `PlayerPrefs` 读开关。

**影响**：编辑器下 `DEBUG` 默认有定义，可以用。工具的诊断输出统一走 `Log.Error` / `Log.Info`，**禁止 `Debug.Log`**（项目规范）。但注意 `Log` 的落盘与运营上报逻辑是给运行时设计的，编辑器工具里只当普通日志用，不要依赖它的上报链路。

### 0.11 GEB 的 L1 不在仓库根

`/CLAUDE.md` **不存在**，L1 实际在 `Assets/CLAUDE.md`。补充规范文档在 `Assets/.claude/`（`rules.md`、`ui-coding-conventions.md`、`ui-prefab-conventions.md` 等）。

注意 `Assets/.claude/ui-prefab-conventions.md` 描述的部分内容（2458 个 prefab、`Prefabs/Slg/UI`、`UICommonSubPartNew`）在本工程**不存在**——那份文档来自上游 SLG 母工程。**以实际代码为准，不要照信它的数字。**

**影响**：新增目录建 L2 `CLAUDE.md`，新增 `.cs` 带 L3 头。`Docs/` 也需要 L2。

### 0.13 实现期修正（2026-10-08）

代码落地时核实到四条，覆盖上文 §4c / §6 的早期草案：

1. **零 asmdef 成立。** `Assembly-CSharp-Editor.rsp` 引用 nunit（计数 1），`Assembly-CSharp.rsp` 计数 0。测试与工具同放 `Assets/Editor/UIRecognize/`，不建独立测试程序集。
2. **`ui-input` 必须配 `UITMPInput`。** `InputField.prefab` 根脚本 guid `2da0c512...` 指向 `TMP_InputField`，与 `UIInput` 绑定的 `UnityEngine.UI.InputField` 无继承关系，`GetComponent` 会静默返回 nil。
3. **`ui-slider` / `ui-progress` 不进白名单。** `UISlider.lua` 先解引用 `fillRect` 再判空，裸 `Slider` 的 `fillRect` 必为 null。
4. **`ui-list` / `ui-scroll-view` 不进白名单。** `ScrollView.Awake` 无保护访问序列化字段 `content`，代码构建必为 null，窗口 Awake 即崩。
5. **按钮和角标的文案不写在父组件上。** `UIButton` / `UIImage` 没有 `SetText`。文案落到子节点 `Text` 的 `NewTMPText`，View 里额外绑定 `self.button1Text`。
6. **Editor 诊断用 `UnityEngine.Debug`。** `Assets/Editor/` 既有工具不用 `GameFramework.Log`。

catalog 最终 18 条：`ui-button` `ui-input` `ui-textarea` `ui-search` `ui-toggle` `ui-dropdown` `ui-text` `ui-title` `ui-image` `ui-icon` `ui-avatar` `ui-badge` `ui-panel` `ui-navbar` `ui-tabbar` `ui-tabs` `ui-divider` `ui-list-item`。输入类三条的 Lua 组件都是 `UITMPInput`。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md

### 0.12 现有编辑器工具的既定范式

- 位置：`Assets/Editor/`（无 asmdef，进 `Assembly-CSharp-Editor`）
- UI 写法：**纯 IMGUI**（`OnGUI` + `EditorGUILayout`）。全工程零 UXML/USS，唯一 `EditorWindow` 先例是 `Assets/Editor/PlistAtlasViewer.cs`（887 行）
- 菜单根：`Tools/` 是主工具根（`Tools/Create New Scene In Root`、`Tools/zlh/...`），另有 `GameObject/` `Build/` `Window/`
- 批量资源操作范式（`Assets/Main/Scripts/XLua/Editor/XLuaMenu.cs`）：`AssetDatabase.StartAssetEditing()` → 操作 → `StopAssetEditing()` → `Refresh()`，进度用 `EditorUtility.DisplayProgressBar`
- prefab 保存：`PrefabUtility.SaveAsPrefabAsset`（先例见 `GPUSkinningSampler.cs`、`UIParticleEditor.cs`）
- `EditorPrefs`：**全工程零使用先例**（运行时用 `PlayerPrefs` / `SettingManager`）。本功能是首次引入

## 1. 关键架构决策

| 决策点 | 选择 | 否决项 | 理由 |
|---|---|---|---|
| 入口 | `EditorWindow` + IMGUI，`[MenuItem("Tools/UI/识图生成 UI")]` | UI Toolkit / `ScriptableWizard` / Inspector 按钮 | 全工程零 UXML/USS，跟随 `PlistAtlasViewer.cs` 的 IMGUI 先例（§0.12） |
| 菜单位置 | `Tools/UI/` 二级 | 新增顶层菜单 | `Tools/` 已是主工具根 |
| 图片来源 | `Selection.activeObject` 取 Texture2D + `AssetDatabase.GetAssetPath` | 拖拽区 / `EditorUtility.OpenFilePanel` | 复用 Unity 原生选中语义，与 Cowart「先放画布再选中」同构。文件对话框会引入工程外绝对路径 |
| 编辑器异步 HTTP | 裸 `UnityWebRequest` + `EditorApplication.update` 泵 + `AssemblyReloadEvents` 中止 | `WebRequestManager`（§0.2 用不了）、EditorCoroutines（§0.8 不在 manifest） | 唯一可行路径 |
| JSON | `LitJson.JsonMapper` | Newtonsoft（§0.8 不在）、`JsonUtility`（不支持嵌套数组与 `Dictionary`） | 已在工程内 |
| catalog 载体 | `ScriptableObject` 资产 | C# 硬编码枚举 / JSON 配置文件 | 可在 Inspector 里直接拖模板 prefab 引用；prompt 从它生成，保证单源 |
| 换算基准 | prefab 根固定 `sizeDelta`，按原图宽高比 fit 进 750×1350 | 挂 `CanvasScaler` / 用 800×600 / 用 1080×1920 | §0.3、§0.4。固定尺寸根与 `CanvasScaler` 解耦，三份分裂的参考分辨率都不影响产物 |
| 子节点锚点 | 全部 `anchorMin = anchorMax = pivot = (0,1)`（左上） | 居中锚点 / 四边拉伸 / 按位置猜锚点 | 归一化 → 像素只有一条公式，无歧义。适配策略交给人后期调——工具猜错的锚点比没锚点更难改 |
| 文本组件 | prefab 挂 `NewTMPText`，Lua 绑 `UINewTMPText` | 原生 `TextMeshProUGUI`（绑定失败）、`UITextMeshProUGUIEx`（已弃用） | §0.5 |
| 是否生成 Model | **不生成** | 生成 `{Name}Model.lua` | §0.1，框架不读，生成即死代码 |
| 产物原子性 | 预演 → 校验 → `StartAssetEditing` → 写盘 → `StopAssetEditing` → 失败按清单回滚 | 边识别边写 / 依赖 Unity 自身回滚 | `AssetDatabase` 无事务；注册表注入是纯文本改写，Unity 完全不管。必须自己做补偿 |
| 注册表注入 | 锚点注释定位 + 整行幂等检查 + 原字节备份 | 正则替换整表 / 重写整个文件 / 插在末尾 | 见 §5.2 |
| Undo | 不支持，改为「按清单回滚」 | `Undo.RegisterCreatedObjectUndo` | 产物是磁盘文件 + 文本注入，Undo 栈覆盖不到 |
| 生成目录 | `Prefabs/UI/Generated/` 与 `LuaScripts/UI/Generated/` | 混入 `LianLian/` / `Common/` | 机器产物与手写产物物理隔离，便于审查与批量清理。`Generated` 是 `UI/` 的子目录，不违反「Lua 顶层 9 目录不可新增」 |
| 二次生成 | 不支持覆盖，同名前置拦住 | 覆盖 / merge / 加版本号后缀 | 产物落盘后就是普通代码，人会在上面改。覆盖等于毁掉人的工作 |
| provider | `IVisionProvider` 接口 + `AnthropicProvider` 实现 | 直接写死 Anthropic 请求体 | 留一层适配，换 OpenAI 兼容格式只加一个实现类 |
| 凭据存储 | `EditorPrefs`，key 前缀 `UIRecognize.` | `ScriptableObject`（会进 git）/ 明文配置文件 / 环境变量 | EditorPrefs 存在使用者本机（macOS 是 plist），不进仓库。**注意它是明文存储，不适合共享机器**——文档需注明 |
| 预览确认步 | **有** | 识别完直接落盘（Cowart 的选择） | 见功能设计 §0.1。产物删改成本高，且注册表是全工程共享文件 |

## 2. 总体方案

```
Project 窗口选中截图
  → Tools/UI/识图生成 UI 打开窗口
  → 填窗口名，确认模型设置（EditorPrefs）
  → 点「识别」

RecognizeUiPipeline（第 1-9 步）
  → 校验选中资产 / 窗口名 / 路径 / provider 配置
  → 读图字节 → base64
  → RecognizeUiPromptBuilder.Build(catalog) 生成 system prompt
  → EditorHttpPump 发请求（EditorApplication.update 泵送）
  → 剥围栏 → LitJson 解析 → elements
  → UiElementNormalizer 归一化与过滤
  → 空列表 → RecognitionEmpty，不写盘

预览确认（第 10 步）
  → 窗口列出清单，用户可剔除 / 改类型 / 改节点名
  → 取消则结束，无副作用

落盘（第 11-13 步）
  → 预演：算全所有路径与文本，校验三方一致性
  → StartAssetEditing
      → UiPrefabBuilder    建 UGUI 层级 + SaveAsPrefabAsset
      → LuaScriptEmitter   写 Config/View/Ctrl（LF）
      → RegistryPatcher    注入两张注册表（CRLF）
    → StopAssetEditing → Refresh
  → 任一步抛异常 → GenerationManifest 逆序回滚
  → 返回摘要 + 回滚按钮
```

约束全部在流水线与纯函数层，窗口只负责 IMGUI 与编排。

## 3. 数据模型

### 3.1 模型输出（校验前）

```csharp
// 对应 Cowart 的 RecognizedUiElementDraft
[Serializable]
class UiElementDraft {
    public string type;              // 期望 catalog typeId；也可能是「底部抽屉」这类猜测名
    public float  x, y, w, h;        // 相对原图归一化 0-1，原点左上
    public string text;              // 可见文案，可空
}
```

要求模型输出：

```json
{ "elements": [ { "type": "ui-button", "x": 0.1, "y": 0.2, "w": 0.3, "h": 0.08, "text": "登录" } ] }
```

允许外层 markdown 围栏（解析时剥离）。不允许输出 prefab YAML、不允许输出解释文字。

### 3.2 归一化后

```csharp
enum UiElementKind { Mapped, Unknown }

class RecognizedUiElement {
    public UiElementKind kind;
    public string typeId;        // Mapped: catalog typeId；Unknown: ""
    public string guessedName;   // Unknown 专用：去换行、去首尾空白、截 20 字
    public float  x, y, w, h;    // clamp 到 [0,1]
    public string text;          // 仅 canEditText 的类型保留，否则 ""
    public string nodeName;      // 派生的 prefab 节点名，见 §4.2
    public bool   included;      // 预览步用户可取消勾选
}
```

### 3.3 catalog 记录

```csharp
[Serializable]
class UiRecognizeEntry {
    public string     typeId;          // ui-button（唯一键，kebab-case）
    public string     displayNameZh;   // 按钮（给 prompt 与预览界面用）
    public GameObject templatePrefab;  // 模板 prefab 引用，可空（空则走代码构建）
    public Vector2    defaultSize;     // 模型没给合理 w/h 时的兜底尺寸
    public bool       canEditText;     // 是否写文案
    public string     defaultText;     // 文案兜底
    public string     luaComponent;    // UIButton —— 必须在 Global.lua 白名单内（§0.6）
    public string     textChildPath;   // 文案子节点相对路径，如 "Text"；空表示文案写在本节点
    public string[]   aliases;         // 别名，归一化用
}

class UIRecognizeCatalog : ScriptableObject {
    public UiRecognizeEntry[] entries;
    // 自校验：typeId 唯一、luaComponent ∈ Global.lua 白名单、aliases 无跨条目重复
    public bool Validate(out string[] errors);
}
```

### 3.4 生成清单（回滚依据）

```csharp
class RegistryPatch {
    public string filePath;        // 注册表路径
    public string insertedLine;    // 注入的整行（含缩进与行尾）
    public byte[] originalBytes;   // 注入前的完整原字节
}

class GenerationManifest {
    public string          windowName;
    public string          prefabPath;
    public string          luaDirPath;
    public List<string>    createdAssetPaths;   // 走 AssetDatabase.DeleteAsset，.meta 随之删除
    public List<RegistryPatch> registryPatches;
}
```

回滚顺序：先还原注册表原字节（避免留下指向已删文件的路由），再逆序删除资产。

## 4. 处理流水线

领域入口（窗口调用）：

```csharp
RecognizeUiPipeline.Run(
    Texture2D            source,
    string               windowName,
    string               note,          // 用户补充说明，可空，最长 500 字
    UIRecognizeCatalog   catalog,
    IVisionProvider      provider,
    ProviderConfig       config
) → RecognizeUiResult
```

步骤必须按此顺序。任一步抛 `RecognizeUiException` 则不进入写盘；已写盘则按清单回滚。

```
 1. 校验选中资产是 Texture2D，取 assetPath、扩展名、字节
                                          → InvalidSelection / UnsupportedFormat / AssetReadFailed
 2. 校验窗口名格式与占用、目标路径不存在   → InvalidWindowName / NameTaken / PathExists
 3. 读 provider 配置，三项非空             → ProviderNotConfigured
 4. 字节 → base64，扩展名 → mediaType      → UnsupportedFormat
 5. RecognizeUiPromptBuilder.Build(catalog) 生成 system prompt
 6. EditorHttpPump 发请求                  → NetworkFailed / ProviderAuthFailed
                                            / ModelImageUnsupported / ProviderUnavailable
 7. 取 content 首个 text block，剥围栏，LitJson 解析
                                          → MalformedResponse
 8. UiElementNormalizer 归一化与过滤       → —
 9. 过滤后 0 条                            → RecognitionEmpty
10. 展示预览清单，等用户确认               → 用户取消则结束，无副作用
11. 预演：算全所有路径与文本，三方一致性校验
                                          → PathExists / RegistryAnchorMissing
12. StartAssetEditing → prefab → 3 个 Lua → 2 处注册表 → StopAssetEditing → Refresh
                                          → 任一失败即回滚
13. 返回摘要与清单
```

**第 7 步与第 9 步的错误码不能混用**（Cowart §7.2 同约束）：非法 JSON 是 `MalformedResponse`（可重试），图里确实没 UI 是 `RecognitionEmpty`（换图）。混用会让用户拿到错误的行动指引。

### 4.1 归一化与过滤规则

阈值照搬 Cowart §4.5，换算基准改为根节点像素尺寸。

- 字段缺失或非有限数字（NaN / Inf）→ 丢弃
- `x, y, w, h` clamp 到 `[0,1]`；clamp 后 `w <= 0 || h <= 0` → 丢弃
- 归一化面积 `w * h < 0.001` → 丢弃
- 换算到根节点后短边 `< 8px` → 丢弃
- `type` 经 catalog 别名表归一到 typeId；归一失败 → `Unknown`（`guessedName` = 原始 type 清洗后），**禁止近邻猜测**
- 面积 `>= 0.9` 且 typeId 属于容器类 → 丢弃（避免与根节点双重画框）
- 按面积降序排序，截到 **80** 条，超出则标记 `truncated`

别名匹配做大小写无关 + 去空白 + 全半角归一。中英文别名都进同一张表。

### 4.2 节点命名

`{PascalCase(typeId 去 ui- 前缀)}{序号}`，序号从 1 开始按同类型计数：

```
ui-button      → Button1, Button2, ...
ui-list-item   → ListItem1, ListItem2, ...
Unknown        → Unknown1, Unknown2, ...
```

同名冲突时继续递增序号。预览步允许用户改名，改名后需校验：非空、合法 C# / Lua 标识符片段、同 prefab 内唯一。

`View` 里的字段名是节点名首字母小写：`Button1` → `self.button1`。

## 4b. UGUI 层级生成规则

### 4b.1 根节点

照抄 `LianLianMain.prefab` 根范式（§0.4）：

```
{WindowName}                          GameObject, layer = 5 (UI)
  RectTransform
    anchorMin = anchorMax = pivot = (0.5, 0.5)
    anchoredPosition = (0, 0)
    sizeDelta        = (rootW, rootH)
  CanvasRenderer
  Image                               半透明灰底板，便于与原图对照
```

不挂 `Canvas` / `CanvasScaler` / `CanvasGroup`——`Canvas` 由 `UIManager` 的层节点提供。

`rootW / rootH` 换算（等比 fit 进 750×1350 参考框）：

```
scale = min(750f / imgW, 1350f / imgH)
rootW = Mathf.RoundToInt(imgW * scale)
rootH = Mathf.RoundToInt(imgH * scale)
```

比原图小的图不放大（`scale` 可 > 1 时仍按公式走，保持宽高比即可；这是刻意的——放大后节点尺寸更接近实际 UI 尺度）。

### 4b.2 子节点

统一左上锚点，一条公式无歧义：

```
anchorMin = anchorMax = pivot = (0, 1)
sizeDelta        = ( round(el.w * rootW),  round(el.h * rootH) )
anchoredPosition = ( round(el.x * rootW), -round(el.y * rootH) )
```

`y` 取负是因为左上锚点下，UGUI 的 y 轴向上为正，而归一化坐标 y 向下为正。

**精确算例**（写进测试）：元素 `{x:0.1, y:0.2, w:0.3, h:0.1}`，根 `1000×500`：

```
sizeDelta        = (300, 50)
anchoredPosition = (100, -100)
```

裁切：**先乘后裁**。乘完得到像素框，再 clamp 到 `[0, rootW] × [0, rootH]`；裁完短边 `< 8` 丢弃。

### 4b.3 层级顺序

按面积**降序**写入 sibling index：大的先添加（index 小 = 先绘制 = 在底层），小的后添加（在上层）。这样大容器不会盖住其上的小控件。

重叠不做自动精修——以模型输出的顺序为准（Cowart §4.5 同约束）。

### 4b.4 未知占位

```
Unknown{N}                            节点名以 Unknown 开头（prefab 无 meta 字段，靠命名约定标识）
  RectTransform                       按 §4b.2 换算
  CanvasRenderer
  Image                               灰底，与匹配节点的底板区分开
  └── Text
        RectTransform                 四边拉伸填满父节点
        CanvasRenderer
        NewTMPText                    文案 "未知: {guessedName}"，空则 "未知"
```

未知占位**不写进** `View` 的 `ComponentDefine`——它不是要绑定的业务组件，只是给人看的标记。人决定留它、删它还是换成真组件之后，再自己加绑定。

### 4b.5 匹配节点的构建

catalog 的 `templatePrefab` 非空 → `PrefabUtility.InstantiatePrefab` 后改 `RectTransform` 与文案。为空 → 代码 `AddComponent` 逐个挂。

首批模板优先复用工程已有资产：`Assets/Main/Prefabs/UI/Common/InputField.prefab`（对应 `ui-input` / `ui-textarea` / `ui-search`）。其余类型首版走代码构建，后续可逐个补模板——补模板只改 catalog 资产，不动代码。

## 4c. catalog 初版清单

只映射 `Global.lua:82-118` 白名单内的组件（§0.6）。22 条，够用为准，不凑 43。

| typeId | 中文名 | Lua 组件 | Unity 组件 | 默认尺寸 | 文案 | 别名 |
|---|---|---|---|---|---|---|
| `ui-button` | 按钮 | `UIButton` | `NewButton`+`Image`+子 `NewTMPText` | 200×64 | ✓ | button, btn, 按钮, 主按钮 |
| `ui-input` | 输入框 | `UIInput` | `InputField` 模板 | 400×64 | ✓ | input, textfield, 输入框, 文本框 |
| `ui-textarea` | 多行输入 | `UIInput` | 同上（multiline） | 400×160 | ✓ | textarea, 多行输入 |
| `ui-search` | 搜索框 | `UIInput` | InputField + 放大镜 `Image` | 400×56 | ✓ | search, searchbar, 搜索框 |
| `ui-toggle` | 开关/勾选 | `UIToggle` | `Toggle` | 64×64 | ✗ | toggle, switch, checkbox, 开关, 复选框 |
| `ui-slider` | 滑块 | `UISlider` | `Slider` | 300×32 | ✗ | slider, 滑块, 滑动条 |
| `ui-dropdown` | 下拉框 | `UITMPDropdown` | `TMP_Dropdown` | 300×56 | ✓ | dropdown, select, 下拉, 选择器 |
| `ui-text` | 文本 | `UINewTMPText` | `NewTMPText` | 200×40 | ✓ | text, label, 文本, 文字 |
| `ui-title` | 标题 | `UINewTMPText` | `NewTMPText`（字号大） | 400×64 | ✓ | title, heading, 标题 |
| `ui-image` | 图片 | `UIImage` | `Image` | 200×200 | ✗ | image, img, picture, 图片 |
| `ui-icon` | 图标 | `UIImage` | `Image` | 64×64 | ✗ | icon, 图标 |
| `ui-avatar` | 头像 | `UIImage` | `Image` | 96×96 | ✗ | avatar, head, 头像 |
| `ui-progress` | 进度条 | `UISlider` | `Slider`（非交互） | 300×24 | ✗ | progress, progressbar, 进度条 |
| `ui-badge` | 角标 | `UIImage` | `Image`+子 `NewTMPText` | 40×40 | ✓ | badge, 角标, 红点 |
| `ui-panel` | 面板/卡片 | `UIImage` | `Image` | 400×300 | ✗ | panel, card, container, 面板, 卡片 |
| `ui-navbar` | 顶部导航 | `UIImage` | `Image` | rootW×96 | ✗ | navbar, nav, header, 顶栏, 导航栏 |
| `ui-tabbar` | 底部标签栏 | `UIImage` | `Image` | rootW×120 | ✗ | tabbar, bottomnav, 标签栏, 底栏 |
| `ui-tabs` | 页签 | `UIImage` | `Image` | 400×72 | ✗ | tabs, tab, 页签, 选项卡 |
| `ui-divider` | 分割线 | `UIImage` | `Image` | rootW×2 | ✗ | divider, separator, line, 分割线 |
| `ui-list` | 列表容器 | `UIScrollView` | `ScrollRect`+Viewport+Content | 400×600 | ✗ | list, scrollview, 列表, 滚动列表 |
| `ui-list-item` | 列表项 | `UIImage` | `Image` | 400×120 | ✗ | listitem, cell, row, 列表项, 条目 |
| `ui-scroll-view` | 滚动区 | `UIScrollView` | 同 `ui-list` | 400×600 | ✗ | scroll, 滚动区 |

容器类（用于 §4.1 的面积 ≥ 0.9 丢弃判断）：`ui-panel`、`ui-list`、`ui-scroll-view`。

### 明确排除（Cowart 有但本工程不该有）

一律落入未知占位，让人决定怎么处理：

| 排除项 | 理由 |
|---|---|
| `ui-window` / `ui-device-frame` / `ui-modal` | **根节点已代表这一屏**，再生成必然双重画框。Unity 侧没有 tldraw 那种 Frame 收编语义来消化它 |
| `ui-status-bar` | 系统状态栏不是 App UI。工程另有 `ScreenSafeArea` 处理刘海适配 |
| `ui-spinner` / `ui-tooltip` / `ui-toast` | 本工程这些是**运行时行为**（`UIUtil.ShowTips` / `UICommonMessageBar` 窗口），不是界面上的常驻节点 |
| `ui-date-picker` / `ui-color-picker` / `ui-file-upload` / `ui-rating` / `ui-stepper` / `ui-xp-bar` / `ui-steps` / `ui-breadcrumb` / `ui-pagination` / `ui-accordion` | 工程里无对应封装。硬造等于扩组件库，功能设计 §1.2 禁止 |

## 5. 与现有系统对接

### 5.1 Lua 代码生成模板

三个文件，**必须与现存写法逐字一致**。模板取自 `Assets/Main/LuaScripts/UI/LianLian/LianLianMain/`：LF 换行、UTF-8 无 BOM、4 空格缩进（§0.7）。

**`Config.lua`**

```lua
local {Name} = {
    Name = UIWindowNames.{Name},
    Layer = UILayer.Normal,
    View = require "UI.Generated.{Name}.{Name}View",
    Ctrl = require "UI.Generated.{Name}.{Name}Ctrl",
    PrefabPath = "Assets/Main/Prefabs/UI/Generated/{Name}.prefab",
    Priority = 4,
    isBlur = false,
    hideCamera = false,
}

return {
    {Name} = {Name},
}
```

**`{Name}View.lua`** — 骨架照抄 `LianLianMainView.lua` 全套生命周期方法（`OnCreate` / `ComponentDefine` / `DataDefine` / `DataDestroy` / `OnEnable` / `RefreshView` / `OnAddListener` / `OnRemoveListener` / `OnDisable` / `OnDestroy`）：

```lua
--[[
-- {Name} 视图（由识图生成工具生成，可自由修改）
--]]

local {Name}View = BaseClass("{Name}View", UIBaseView)
local base = UIBaseView

function {Name}View:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function {Name}View:ComponentDefine()
    self.navbar1 = self:AddComponent(UIImage, "Navbar1")
    self.title1 = self:AddComponent(UINewTMPText, "Title1")
    self.button1 = self:AddComponent(UIButton, "Button1")

    self.button1:SetOnClick(BindCallback(self, self.OnButton1Click))
end

function {Name}View:DataDefine()
end

function {Name}View:DataDestroy()
end

function {Name}View:OnEnable()
    base.OnEnable(self)
    self:RefreshView()
end

function {Name}View:RefreshView()
    if self.title1 then
        self.title1:SetText("商店")
    end
end

function {Name}View:OnButton1Click()
end

function {Name}View:OnAddListener()
    base.OnAddListener(self)
end

function {Name}View:OnRemoveListener()
    base.OnRemoveListener(self)
end

function {Name}View:OnDisable()
    base.OnDisable(self)
end

function {Name}View:OnDestroy()
    self:DataDestroy()
    base.OnDestroy(self)
end

return {Name}View
```

生成规则：

- `ComponentDefine` 逐节点一行 `AddComponent`，组件名取 catalog 的 `luaComponent`
- 有 `textChildPath` 的类型，路径拼成 `"Button1/Text"`
- `ui-button` 额外生成 `SetOnClick` + 对应的空回调方法
- 可写文案的节点在 `RefreshView` 里生成 `SetText`，套 `if self.xxx then` 保护（与 `LianLianMainView.lua:36-40` 一致）
- 未知占位**不生成**任何绑定（§4b.4）

**`{Name}Ctrl.lua`**

```lua
--[[
-- {Name} 控制器（由识图生成工具生成，业务逻辑请在此编写）
--]]

local {Name}Ctrl = BaseClass("{Name}Ctrl", UIBaseCtrl)

return {Name}Ctrl
```

### 5.2 注册表注入

两张表都是 **CRLF**，且缩进不同（`UIWindowNames.lua` 4 空格、`UIConfig.lua` TAB，见 §0.7）。

**首次运行**需在两张表里各插入一对锚点注释，之后靠它定位：

```lua
-- UIWindowNames.lua（4 空格缩进）
    -- [识图生成] 以下由工具维护
    -- [识图生成结束]

-- UIConfig.lua（TAB 缩进）
	-- [识图生成] 以下由工具维护
	-- [识图生成结束]
```

注入流程：

1. 读原字节 → 存入 `RegistryPatch.originalBytes`
2. 定位起始锚点；**找不到 → 抛 `RegistryAnchorMissing`**，提示用户手动补锚点，**绝不猜位置盲插**
3. **幂等检查**：目标整行已存在（精确匹配）→ 跳过，不重复插
4. 在结束锚点前插入新行，行尾用 `\r\n`
5. 写回，编码 `new UTF8Encoding(false)`

注入行格式（缩进必须与各自文件一致）：

```
UIWindowNames.lua:   "    {Name} = \"{Name}\",\r\n"
UIConfig.lua:        "\t[UIWindowNames.{Name}] = \"UI.Generated.{Name}.Config\",\r\n"
```

回滚：按 `originalBytes` 整文件还原。

### 5.3 Provider 适配层

```csharp
enum RecognizeUiError {
    InvalidSelection, UnsupportedFormat, AssetReadFailed,
    InvalidWindowName, NameTaken, PathExists,
    ProviderNotConfigured, ProviderAuthFailed, ProviderUnavailable,
    NetworkFailed, ModelImageUnsupported,
    MalformedResponse, RecognitionEmpty,
    RegistryAnchorMissing, WriteFailed,
}

interface IVisionProvider {
    string         Id { get; }                                  // "anthropic"
    UnityWebRequest BuildRequest(VisionRequest req);             // endpoint / headers / body
    string          ExtractText(string responseBody);            // 取出模型输出的纯文本
    RecognizeUiError ClassifyError(UnityWebRequest req);         // HTTP → 错误码
}
```

`AnthropicProvider`：`POST {endpoint}/v1/messages`，headers `x-api-key` + `anthropic-version: 2023-06-01` + `content-type: application/json`。

```json
{
  "model": "{model}",
  "max_tokens": 8192,
  "system": "{从 catalog 生成的 system prompt}",
  "messages": [{
    "role": "user",
    "content": [
      { "type": "image",
        "source": { "type": "base64", "media_type": "image/png", "data": "{base64}" } },
      { "type": "text", "text": "{用户补充说明，可空}" }
    ]
  }]
}
```

响应取 `content[0].text`。

`mediaType` 由扩展名推导：`.png` → `image/png`，`.jpg` / `.jpeg` → `image/jpeg`。**`.tga` 不被 Anthropic 支持**——需先用 `Texture2D.EncodeToPNG()` 转换（贴图须 `isReadable`，否则走 `AssetImporter` 临时开读或直接读原文件字节再转）。

错误分类：

| HTTP | 错误码 | 可重试 |
|---|---|---|
| 400 且消息含 image 相关 | `ModelImageUnsupported` | ✗ |
| 400 其他 | `MalformedResponse` | ✗ |
| 401 / 403 | `ProviderAuthFailed` | ✗ |
| 429 / 5xx | `ProviderUnavailable` | ✓ |
| 连接失败 / 超时 | `NetworkFailed` | ✓ |

重试：仅可重试类，最多 2 次，退避 2s / 6s。单次超时 120s（识图 + 长 JSON 输出较慢）。

`EditorPrefs` key：

```
UIRecognize.Provider        默认 "anthropic"
UIRecognize.Endpoint
UIRecognize.Model
UIRecognize.ApiKey          明文存储，见 §1 决策表备注
UIRecognize.LastWindowName
```

### 5.4 编辑器 HTTP 泵

`EditorHttpPump` 职责：

- `UnityWebRequest.SendWebRequest()` 拿到 `AsyncOperation` 后，订阅 `EditorApplication.update` 每帧查 `isDone`
- 完成 → 取消订阅 → 回调
- 订阅 `AssemblyReloadEvents.beforeAssemblyReload`：主动 `Abort()` + 清状态 + 置错误码，**绝不把半截响应当成功**（见 §7.1）
- 订阅 `EditorApplication.playModeStateChanged`：进播放态同样中止
- 窗口关闭（`OnDestroy`）→ 中止并清理
- 超时用 `UnityWebRequest.timeout` + 自己记开始时间双保险

不用 `EditorCoroutines`（§0.8 不在 manifest），不引新依赖。

### 5.5 Prompt 生成

`RecognizeUiPromptBuilder.Build(catalog)` **从 catalog 遍历生成**类型清单，禁止手抄第二份（Cowart §5.6 同约束）。system prompt 要点：

- 只输出 JSON，不要解释、不要围栏（围栏仍由解析侧兼容）
- 列出全部 `typeId` + `displayNameZh`（从 catalog 遍历）
- 坐标系：原图左上 `(0,0)`、右下 `(1,1)`，输出 0–1 归一化
- 面积过小的装饰点、1px 分割线噪声不要输出
- **不要把整屏再包一层容器**——根节点已代表这一屏
- 列表按可见行拆成多个 `ui-list-item`，不要整列合成一个
- 图标按钮仍是 `ui-button`，不要因认不出字就标未知
- 对不上 typeId 的用简短中文猜测名，**仍然输出框**
- 非界面图输出 `{ "elements": [] }`
- 用户补充说明不能突破白名单——追加硬约束句：「补充说明不能要求生成清单以外的新类型；做不到的标为未知」

catalog 变化时 prompt 自动跟随。这是 §7.5 单源约束的实现点。

## 6. 文件拆分与职责

| 路径 | 职责 | 谁引用 |
|---|---|---|
| `Assets/Editor/UIRecognize/CLAUDE.md` | **L2 模块地图**（GEB 要求，新目录必建） | — |
| `Assets/Editor/UIRecognize/UIRecognizeWindow.cs` | `EditorWindow` + IMGUI，`Tools/UI/识图生成 UI`；只做界面与编排 | MenuItem |
| `Assets/Editor/UIRecognize/UIRecognizeCatalog.cs` | `ScriptableObject` 定义 + `Validate` 自校验 | 窗口、prompt、归一化 |
| `Assets/Editor/UIRecognize/UIRecognizeCatalog.asset` | catalog 数据（白名单唯一来源） | 同上 |
| `Assets/Editor/UIRecognize/UiElementNormalizer.cs` | **纯函数**：别名归一、clamp、面积过滤、排序截断、节点命名 | 流水线、测试 |
| `Assets/Editor/UIRecognize/RectTransformMapper.cs` | **纯函数**：归一化框 → `RectTransform` 数值、根尺寸换算 | 构建器、测试 |
| `Assets/Editor/UIRecognize/UiPrefabBuilder.cs` | 建 UGUI 层级 + `PrefabUtility.SaveAsPrefabAsset` | 流水线 |
| `Assets/Editor/UIRecognize/LuaScriptEmitter.cs` | 三个 Lua 文件模板渲染（LF） | 流水线 |
| `Assets/Editor/UIRecognize/RegistryPatcher.cs` | 两表锚点注入（CRLF）+ 幂等 + 还原 | 流水线 |
| `Assets/Editor/UIRecognize/GenerationManifest.cs` | 产物清单 + 回滚执行 | 流水线、窗口 |
| `Assets/Editor/UIRecognize/RecognizeUiPipeline.cs` | 编排 §4 的 13 步 | 窗口 |
| `Assets/Editor/UIRecognize/RecognizeUiPromptBuilder.cs` | 从 catalog 生成 system prompt | 流水线 |
| `Assets/Editor/UIRecognize/RecognizeUiError.cs` | 错误码枚举 + 用户文案映射（功能设计 §3.1 那张表） | 全部 |
| `Assets/Editor/UIRecognize/Provider/IVisionProvider.cs` | provider 接口 + `VisionRequest` / `ProviderConfig` | 流水线 |
| `Assets/Editor/UIRecognize/Provider/AnthropicProvider.cs` | Anthropic messages 实现 | 流水线 |
| `Assets/Editor/UIRecognize/Provider/EditorHttpPump.cs` | `UnityWebRequest` + `EditorApplication.update` + 域重载中止 | provider |
| `Assets/Editor/UIRecognize/Tests/UIRecognize.Tests.asmdef` | EditMode 测试程序集（`includePlatforms: [Editor]`） | test-framework |
| `Assets/Editor/UIRecognize/Tests/*.cs` | 见 §8 | — |
| `Assets/Main/Prefabs/UI/Generated/` | 生成 prefab 输出目录（新建，含 `.gitkeep`） | 运行时 |
| `Assets/Main/LuaScripts/UI/Generated/` | 生成 Lua 输出目录（新建，含 L2 `CLAUDE.md`） | `UIConfig` |
| `Assets/Main/LuaScripts/UI/Config/UIWindowNames.lua` | **改**：加一对锚点注释 | — |
| `Assets/Main/LuaScripts/UI/Config/UIConfig.lua` | **改**：加一对锚点注释 | — |

所有新增 `.cs` 必须带 GEB L3 头（`[INPUT]` / `[OUTPUT]` / `[POS]` / `[PROTOCOL]` 四行）。单文件 ≤800 行——这也是把纯函数层拆成 `UiElementNormalizer` 与 `RectTransformMapper` 两个文件的原因，它们同时是测试的主要靶子。

**不新增 asmdef 给主工具代码**：跟随 `Assets/Editor/` 现状（无 asmdef，进 `Assembly-CSharp-Editor`）。只有 Tests 需要独立 asmdef 才能引 nunit。

## 7. 核心难点

### 7.1 域重载会杀掉飞在半空的请求

脚本重编译、进入播放态、手动 `Reload Domain` 都会触发 AppDomain reload，此时 `UnityWebRequest` 句柄失效、静态字段清零、窗口实例被重建。

处理：

- 订阅 `AssemblyReloadEvents.beforeAssemblyReload` → 主动 `Abort()` → 清状态 → 置 `NetworkFailed` 并提示重试
- 订阅 `EditorApplication.playModeStateChanged` → 同样中止
- 窗口 `OnDestroy` → 中止并取消 `EditorApplication.update` 订阅
- **绝不把半截响应当成功**：只有 `isDone && result == Success && 完整解析通过` 才算成功

识别阶段没有任何写盘动作，所以中止是安全的——不会留下半成品。

### 7.2 写盘原子性：`AssetDatabase` 没有事务

做法是**预演—校验—写盘**三段：

1. **预演**：所有路径、所有文本内容先在内存算全。此时做全部校验（路径不存在、三方一致性、锚点存在）
2. **写盘**：`StartAssetEditing()` → prefab → 3 个 Lua → 2 处注册表 → `StopAssetEditing()` → `Refresh()`
3. **失败**：catch 住异常 → 按 `GenerationManifest` 回滚 → 确保 `StopAssetEditing()` 在 `finally` 里执行 → `Refresh()`

回滚顺序有讲究：**先还原注册表，再删资产**。反过来的话，中间状态会出现「`UIConfig` 指向已删除的 Lua 文件」——若此时 Lua 侧热重载，会直接报 require 失败。

`.meta` 文件随 `AssetDatabase.DeleteAsset` 一起删除，不要自己动 `.meta`。

### 7.3 换行符与编码

见 §0.7。三条硬约束：

- 注册表写 `\r\n`，新建窗口 Lua 写 `\n`
- **禁止 `Environment.NewLine`**（macOS 上是 `\n`，写注册表就错）
- 编码固定 `new UTF8Encoding(false)`（无 BOM）；不要用 `File.WriteAllText(path, text)` 的默认重载，它在某些 .NET 版本会写 BOM

用 `File.WriteAllText(path, text, new UTF8Encoding(false))`，文本里的换行自己拼。

### 7.4 坐标换算的精度陷阱

- **先乘后 round**，不要先 round 再乘。`round(0.1 * 1000)` 是 100；`round(0.1) * 1000` 是 0
- **裁切在乘完之后做**，在归一化空间裁会丢精度
- `y` 取负（左上锚点下 UGUI y 轴向上为正）
- 根尺寸用 `Mathf.RoundToInt`，子节点也用 `Mathf.RoundToInt`，不要混用 `(int)` 截断

算例锁在测试里（§4b.2 那条）。

### 7.5 catalog 与 prompt 的单源约束

prompt 的类型清单、归一化的映射表、别名表、`luaComponent` 名字——全部从 catalog 出。这是本设计里最容易腐烂的一条：一旦有人为了省事在 prompt 里手写一份类型清单，两份就会漂移，表现是「模型输出的类型工具不认」。

用测试锁：

- `RecognizeUiPromptBuilder` 的输出必须包含 catalog 里每一个 `typeId`（遍历断言）
- catalog 的每个 `luaComponent` 必须能在 `Global.lua` 文本里找到（防 §0.6 那类错误）

### 7.6 窗口名与 Lua 路径的三方耦合

同一个窗口名出现在三处，必须完全一致：

```
磁盘目录      Assets/Main/LuaScripts/UI/Generated/ShopMain/
Config 内部   require "UI.Generated.ShopMain.ShopMainView"
UIConfig 路由 [UIWindowNames.ShopMain] = "UI.Generated.ShopMain.Config"
```

任何一处对不上就是运行时 `require` 失败，而且报错信息通常指向 Lua 加载器，不容易定位到生成器。预演阶段（§7.2 第 1 步）必须做三方一致性断言。

### 7.7 `Generated/` 会不会被打进 AssetBundle —— **实现期必须验证**

`Config.lua` 的 `PrefabPath` 走 `GameEntry.Resource`（XAssetPro / VEngine），而 `Generated/` 是新建目录，**是否被 XAssetPro 的打包规则覆盖取决于其 build 配置**。

风险形态：编辑器下走 SimulationMode 能正常打开，真机打包后资源缺失。

这条**无法在设计阶段确定**，实现时必须：

1. 查 XAssetPro 的打包规则配置（`Assets/Main/Scripts/3rdParty/XAssetPro/` 下的设置资产）
2. 确认 `Assets/Main/Prefabs/UI/Generated/` 是否在收集范围内
3. 不在则加规则，或把输出目录改到已被覆盖的位置
4. 真机出一个包验证

Lua 文件同理：它们要走 `XLuaMenu` 的 `LuaScripts2LuaTxt()` 导出链路，`Generated/` 子目录必须被那个流程扫到。

### 7.8 `.tga` 与不可读贴图

Anthropic 只接受 png / jpeg / gif / webp，**不接受 tga**。而 Unity 工程里 tga 很常见。

另外贴图默认 `isReadable = false`，`EncodeToPNG()` 会失败。

处理：直接读**原文件字节**（`File.ReadAllBytes(assetPath)`）而不是走 `Texture2D` API——png / jpg 直接用，tga 则需要转换。转换路径有两条：临时改 `TextureImporter.isReadable` 再 `EncodeToPNG`（要记得改回去），或用 `AssetDatabase.LoadAssetAtPath<Texture2D>` + `Graphics.Blit` 到临时 `RenderTexture` 再读回。首版可以先只支持 png / jpg，tga 直接提示用户转格式——把复杂度推到后面。

## 8. 测试设计

`com.unity.test-framework: 1.1.33` 在 manifest（§0.8），但工程里**零测试目录、零 nunit asmdef**。本功能是引入测试的好切口：纯函数层占了逻辑大头，且完全不依赖 Unity 运行时。

建 `Assets/Editor/UIRecognize/Tests/UIRecognize.Tests.asmdef`，`includePlatforms: [Editor]`，引用 nunit。

变异要求：把关键断言改回 bug 代码必须变红。

**归一化（`UiElementNormalizer`）**

- `"按钮"` → `ui-button`；`"Toggle"` → `ui-toggle`；`"分段控制器"` → `Unknown`
- 归一化面积 0.0005 的框丢弃
- `w > 1` 时 clamp 后保留 / 丢弃两种边界
- NaN / Inf 字段丢弃
- 81 条按面积截到 80 且 `truncated == true`
- 整屏容器（`ui-panel`，w=h=1）丢弃；0.4×0.8 的 `ui-panel` 保留
- 节点命名：同类型递增序号，跨类型互不干扰

**换算（`RectTransformMapper`）**

- §4b.2 的精确算例：`{0.1, 0.2, 0.3, 0.1}` + 根 `1000×500` → `sizeDelta (300,50)`、`anchoredPosition (100,-100)`
- 根尺寸换算：`1080×1920` 原图 → fit 750×1350 的结果
- 短边 < 8px 丢弃
- 超边界的框裁切行为

**解析**

- 剥 ` ```json ` 围栏与裸 ``` 围栏
- 非法 JSON → `MalformedResponse`（**不是** `RecognitionEmpty`，§4 那条约束）
- `{"elements":[]}` → 空列表 → 流水线抛 `RecognitionEmpty`

**Lua 模板（`LuaScriptEmitter`）**

- 三个文件的渲染结果与固化的期望字符串**逐字**比对（含 LF 换行、4 空格缩进）
- 可写文案的节点生成 `SetText`；`ui-toggle` 不生成
- `ui-button` 生成 `SetOnClick` + 回调方法
- 未知占位不出现在 `ComponentDefine` 里
- 有 `textChildPath` 的类型，路径拼成 `"Button1/Text"`

**注册表注入（`RegistryPatcher`）**

- 给定样本表 → 注入后字节与期望**完全一致**（含 CRLF 与各自缩进）
- 重复注入同一行 → 幂等，字节不变
- 无锚点 → 抛 `RegistryAnchorMissing`，文件字节不变
- 还原：`originalBytes` 写回后与原始字节一致

**catalog 校验**

- `typeId` 唯一
- 每个 `luaComponent` 都能在 `Global.lua` 文本里找到（锁 §0.6）
- `aliases` 无跨条目重复
- prompt 输出包含 catalog 里每一个 `typeId`（锁 §7.5）

**回滚（`GenerationManifest`）**

- 模拟写盘第 3 步抛异常 → 断言所有新建路径不存在、两表字节复原
- 回滚顺序：注册表先于资产删除

**不写测试的部分**（改为手工点验清单）：

- `EditorWindow` 的 IMGUI 交互
- 真实 HTTP 往返（用固化响应替代）
- prefab 在预览场景里的实际渲染效果
- `UIManager:OpenWindow` 真机打开
- §7.7 的 AssetBundle 打包验证

## 9. 验收对照（技术侧如何锁功能设计第 7 节）

| 功能验收 | 技术锁法 |
|---|---|
| 1 产物文件齐全 | `GenerationManifest` 的 `createdAssetPaths` 断言 + 手工点验 |
| 2 `OpenWindow` 能打开 | 三方一致性断言（§7.6）+ 手工点验（无法单测，需 Lua 运行时） |
| 3 `AddComponent` 路径真实存在 | `LuaScriptEmitter` 与 `UiPrefabBuilder` 用同一份 `nodeName` 列表；测试断言两者输出的路径集合相等 |
| 4 类型均来自 catalog | 归一化只输出 catalog 内 typeId 或 `Unknown`（枚举断言） |
| 5 未知可见 | `Unknown` 节点 + `NewTMPText` 文案的构建测试 |
| 6 位置贴原图 | `RectTransformMapper` 的精确算例断言 |
| 7 父子关系 | `UiPrefabBuilder` 测试断言所有节点 `transform.parent == root` |
| 8 文案写入 | `LuaScriptEmitter` 的 `SetText` 生成断言 + catalog `defaultText` 兜底 |
| 9 摘要与实际一致 | 摘要由同一份 `RecognizedUiElement` 列表生成（单一数据源） |
| 10 全空失败 | `RecognitionEmpty` 在写盘前抛出 |
| 11 同名拦住 | 第 2 步 `NameTaken` / `PathExists` 校验 |
| 12 失败工程不变 | 回滚测试 + 注册表字节比对 |
| 13 prefab 可继续编辑 | 产物是标准 prefab，无自定义序列化；手工点验 |
| 14 不改运行时 | 本功能的文件清单（§6）不含任何运行时脚本；`Global.lua` / `UIManager.lua` 不在修改列表 |
| 15 无密钥泄漏 | 摘要与错误信息的结构测试：断言不含 `ApiKey` 值 |

## 10. 明确不做的事

- 不改 `Assets/Editor/` 现有工具，不加 asmdef 给主工具代码（只 Tests 需要）
- 不改 `Global.lua`、`UIManager.lua`、`UILayer`、任何运行时脚本
- 不扩 catalog 白名单来消化未知项
- 不生成 `Model.lua`（§0.1）
- 不生成整屏级容器节点（§4c 排除表）
- 不做 Undo 集成（改为清单回滚）
- 不引入 UniTask / Newtonsoft / UI Toolkit / EditorCoroutines / 任何新 Package
- 不用 `EditorCoroutines`（不在 manifest）
- 不覆盖已存在的窗口名或路径，不做 merge、不加版本号后缀
- 不推断节点层级嵌套（所有节点都是根的直接子节点）
- 不猜锚点（统一左上）
- 不做像素级切图、不提取设计 token
- 不把 API Key 写进任何工程文件
- 不在识别阶段写任何文件

## 11. 实现顺序（按风险，不是按文件）

每步都有可验证的完成标志。前四步完全不碰真实工程文件，风险最低。

1. **catalog** — `UIRecognizeCatalog.cs` + `.asset` 初版 22 条 + `Validate` + catalog 测试（含 `luaComponent` ∈ `Global.lua` 断言）。✅ 标志：catalog 测试全绿
2. **纯函数层** — `UiElementNormalizer` + `RectTransformMapper` + 全部单测。无 Unity 依赖，最快见绿。✅ 标志：§8 前两组测试全绿
3. **Lua 模板** — `LuaScriptEmitter` + 逐字比对测试（LF）。✅ 标志：渲染结果与手抄的 `LianLianMain` 三件套结构一致
4. **注册表注入** — `RegistryPatcher` + 幂等/还原测试。**先在测试用的样本文件上跑，别碰真表**。✅ 标志：样本表注入后字节精确匹配
5. **prefab 构建 + 回滚** — `UiPrefabBuilder` + `GenerationManifest` + 回滚测试。✅ 标志：模拟失败后工程状态复原
6. **HTTP 与 provider** — `EditorHttpPump` + `AnthropicProvider`。先用本地固化响应跑通解析链路，再接真实 key。✅ 标志：固化响应能走到归一化；真实请求能拿到 JSON
7. **prompt** — `RecognizeUiPromptBuilder` 从 catalog 生成 + 单源测试。✅ 标志：prompt 含全部 typeId
8. **窗口接线** — `UIRecognizeWindow` + 预览确认步 + 错误文案映射。✅ 标志：全流程可点通
9. **真机验证** — 选图 → 识别 → 预览 → 生成 → 预览场景目视 → `OpenWindow` 打开。**并验证 §7.7 的打包问题**。✅ 标志：真机包里窗口能打开
10. **GEB 回环** — `Assets/Editor/UIRecognize/CLAUDE.md`（L2）、`LuaScripts/UI/Generated/CLAUDE.md`（L2）、所有 `.cs` 的 L3 头、`Assets/CLAUDE.md`（L1）反映新模块

第 1-5 步之间没有强依赖，可并行。第 9 步是唯一必须真机的环节。

## 12. 与功能设计的冲突处理

- 功能范围、交互、验收以功能设计为准；实现方式以本文为准
- **预览确认步**是相对 Cowart 的有意分歧（产物删改成本高、注册表是共享文件），功能设计 §0.1 与本文 §1 都记录了这是刻意选择，不是疏漏
- **不生成 Model** 覆盖了「移植 MVC 三件套」的初始设想，依据是 §0.1 的代码事实
- 未知占位 Cowart 用 tldraw `geo` + `meta` 标记，本文定为 `Image` + 子 `NewTMPText` + 节点名 `Unknown` 前缀——prefab 没有 tldraw 那种 `meta` 字段可用，只能靠命名约定
- Cowart 靠画布 2s 轮询刷新（它没有浏览器→Agent 桥），本功能靠 `AssetDatabase.Refresh()`，无对应难点
- 功能设计说「灰底占位」，本文定为半透明灰 `Image`；具体色值实现时定，不写进文档（避免文档与代码漂移）

## 13. 当前流程：原图标注与可编辑层级树

功能设计已改为只做识别标注。本节覆盖 §4 之后「预演并落盘」的部分。识别、过滤、catalog、provider 仍沿用前文；**窗口不再调用** `UiPrefabBuilder`、`LuaScriptEmitter`、`RegistryPatcher`、`GenerationTransaction`。

### 13.1 数据

模型仍输出扁平 `elements`。工具建一棵会话内的树，不写资产。

```csharp
sealed class RecognizeNode {
    public string id;            // 会话内唯一，拖拽时不变
    public string parentId;      // 根为空
    public string name;
    public string typeId;        // 未知为空
    public string guessedName;
    public bool   isUnknown;
    public float  x, y, w, h;    // 始终相对原图，0–1。拖父级不改这四个数
    public string text;
    public bool   expanded;
    public int    siblingIndex;
}
```

根节点 `id = "root"`，没有框，`x=y=0,w=h=1`。重新识别只重建内存中的树，并标为未保存。磁盘上的项目文件要等用户保存才改。

### 13.1.1 标注项目文件

一份标注一个文件，扩展名 `.uirecognize`，内容是 JSON 文本，放在用户指定的 `Assets/` 路径下。建议目录 `Assets/Editor/UIRecognize/Projects/`，工具不强制。不用系统临时目录，也不按 GUID 自动写影子文件。

用文本而不是 ScriptableObject：进 git 时能看节点树的 diff。Unity 用 `ScriptedImporter` 注册 `.uirecognize`，使 Project 窗口认出它。Importer 不生成子资产。双击时 `OnOpenAsset` 打开 `UIRecognizeWindow` 并载入该路径。

```json
{
  "version": 1,
  "imageGuid": "图片 GUID",
  "imageWidth": 1080,
  "imageHeight": 1920,
  "selectedId": "n3",
  "nodes": [ { "id": "root", "parentId": "", "name": "Shop.png", "x": 0, "y": 0, "w": 1, "h": 1, "expanded": true, "siblingIndex": 0 } ]
}
```

`nodes` 与 `RecognizeNode` 一致。`imageGuid` 用 `AssetDatabase.AssetPathToGUID` 写入，打开时 `GUIDToAssetPath` 找回贴图。编码 UTF-8 无 BOM。文件中禁止出现 API Key、endpoint、模型名。

保存：窗口有脏标记。拖拽、改属性、删节点、确认清空或重新识别后置脏，标题加 `*`。`Ctrl/Cmd+S` 或「保存」写回；还没有路径时走「另存为」。先写同目录临时文件，再替换目标，避免半截文件。写完 `AssetDatabase.ImportAsset`。

打开：双击，或窗口里「打开标注」。`version` 不是 1，或 JSON 无法解析：不打开，对话框说明原因。原图 GUID 找不到：文件仍打开，树和属性可用，左栏显示「找不到原图」，不画框。`imageWidth/Height` 与现贴图不一致：仍载入（坐标是 0–1），状态栏提示尺寸已变。

关闭窗口：有脏标记时三选一，保存 / 不保存 / 取消。取消则不关。

清空：已有节点时先对话框「删除当前项目中的框和层级？」。确认后 `FromElements(null, …)` 只留 root，清选中，置脏，不立刻写盘。识别中或只剩 root 时按钮不可点。

重新识别：已有节点时先对话框「覆盖当前项目中的框和层级？」。确认后替换内存树并置脏，不立刻写盘。

### 13.2 初始父子级

过滤完成之后、按面积从大到小：

```
parent(child) = 面积最小的节点 P，满足
    P 的原图框包含 child 的原图框（每边允许 2 像素误差）
    且 child.area < P.area * 0.95
否则 parent = root
```

包含用原图像素比较：`left/top/right/bottom = round(归一化 * 图宽或图高)`。兄弟按 `y` 再按 `x` 升序。

禁止成环由构造保证：父级只从面积更大的节点里选。用户拖拽时再查一次「目标是不是自己的子孙」。

### 13.3 图与框

左栏用 `GUI.DrawTexture` 画贴图，`ScaleMode.ScaleToFit`。先算贴图在左栏矩形里的实际绘制矩形 `dest`（等比、居中）。

```
框左上 = dest.xy + (x, y) * dest.size
框大小 = (w, h) * dest.size
```

`Handles.DrawSolidRectangleWithOutline` 在 `GUILayout` 区域里不可靠。用 `GUI.BeginClip(dest)` 之后画 `EditorGUI.DrawRect` 四条边，或在 `Repaint` 事件里用 `Handles`。线色固定 `new Color(0.2f, 0.9f, 0.35f, 1f)`。未知用 4 像素一截的虚线。选中线宽 3，其余 1。

命中测试：鼠标先换成 `dest` 内归一化坐标，再选**包含该点且面积最小**的节点。根不参与。模板不参与。

选中可编辑节点只加粗线框，不画把手。悬停左右边横向光标，上下边纵向光标，框内平移光标。边线命中在屏幕空间，容差 8px，等距时左右优先于上下。已选中节点的边线优先于 `tree.Hit()`；点内部仍按面积最小。`RecognizeBoxDrag` 持有会话，`GUIUtility.hotControl` 使拖出框仍继续。几何写入 `RecognizeNode.TrySetRect`：最小边 0.01，整框飞出原图则拒绝。平移时整框留在原图内；缩放对边不动。不改子孙几何。识别中不进手势。

### 13.4 相对父级坐标（只读）

```
parentLocalX = (child.x - parent.x) / parent.w
parentLocalY = (child.y - parent.y) / parent.h
parentLocalW = child.w / parent.w
parentLocalH = child.h / parent.h
```

根的相对原图就是它自己。父级宽或高为 0 时显示「—」，不除零。

属性区 Rect 按 UGUI 排成两行：`Pos X` / `Width`，`Pos Y` / `Height`，单位是原图像素。写入时除以 `imageWidth/Height` 再走 `TrySetRect`。图上拖框改的是同一套归一化字段，下一帧像素框跟上。

### 13.5 树的拖拽

IMGUI 没有现成的 Hierarchy。自己画折叠行，行高 20。

- 记录 `DragAndDrop.SetGenericData("uirecognize-node", id)`，不拖资产。
- 鼠标落在目标行的上 25%：插到该行之前，父级与该行相同。
- 下 25%：插到该行之后。
- 中间 50%：变成该行的子节点。
- 拖到自己的子孙：`DragAndDrop.visualMode = Rejected`，不改数据。
- 松手后只改 `parentId` 和兄弟的 `siblingIndex`，不改 `x/y/w/h`。
- `Repaint` 即可。数据是窗口字段，不是另一份缓存。

右键「增加」走 `RecognizeTree.TryAddChild`。模板不能当父。根可以当父。新节点 `id` 扫描现有 `n{数字}` 取 max+1，不复用空洞。矩形相对父框四边各缩 20%；边长低于 0.01 时退回与父框重合。插在该父下最后一个真实子节点之后、模板之前。创建后的拖框仍夹原图，不夹父框。

### 13.6 与现有代码的边界

| 继续用 | 本流程不调用 |
|---|---|
| catalog、别名归一、噪声过滤、prompt、Anthropic、HTTP 泵、响应解析 | `UiPrefabPlanner` / `UiPrefabBuilder` |
| `RecognizeUiError` 里与识别请求相关的码 | `LuaScriptEmitter`、`RegistryPatcher`、`GenerationTransaction` |
| 窗口菜单 `Tools/UI/识图生成 UI` | 两张 Lua 注册表。已写入的锚点保持不动，不要再往里插行 |

新增类型建议：`RecognizeNode`、`RecognizeTree`（建树、改父级、命中测试）、`RecognizeBoxDrag`（左栏绿框拖拽会话，非 EditorWindow）。单文件仍不超过 800 行。不要借这次去拆 `RecognizeImagePane`。

### 13.7 测试

不依赖 Test Runner 点窗口。纯函数即可测：

- 大框包小框时，小框的父级是大框而不是根。
- 几乎重合（子面积 ≥ 父的 95%）时不套娃。
- 拖到自己的子孙被拒绝，`parentId` 不变。
- 改父级后原图 `x/y/w/h` 不变，相对父级四元组变了。
- 命中重叠区时返回面积最小的节点。
- `TrySetRect` 拒绝过小或完全出图，部分出界仍接受。
- `HitHandle` 边线命中，角上等距时左右优先，中心为 Move。
- `Propose` 平移把整框夹在原图内；缩放对边不动，边长不小于 0.01。
- `TryAddChild` 矩形落在父框内；模板当父被拒绝；id 取 max+1 不复用空洞。
- 保存后再读回，父子级、兄弟顺序、原图坐标、选中 id 与写盘前一致。
- 读回的 JSON 不含 ApiKey、endpoint、model 字段。
- version 不对或 JSON 损坏时打开失败，不抛未捕获异常。
- 原图 GUID 无效时节点仍在，贴图引用为空。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md

## 14. 模型协议与中转网关

识图请求由 `Provider/VisionProviders.cs` 按配置里的协议分发。本节记录四种协议的差异，以及接中转网关时的坑。

### 14.1 端点与鉴权

| 协议 | 识图端点 | 鉴权头 | 模型列表 |
|---|---|---|---|
| OpenAI / DeepSeek | `/v1/chat/completions` | `Authorization: Bearer` | `/v1/models` |
| Anthropic | `/v1/messages` | `x-api-key` + `anthropic-version` | `/v1/models` |
| Gemini | `/v1beta/models/{model}:generateContent` | `x-goog-api-key` | `/v1beta/models`，网关上常缺，需回退 `/v1/models` |

图片的带法三者不同：OpenAI 系走 `image_url` 的 data URI，Anthropic 走 `image.source.base64`，Gemini 走 `inline_data`。响应取文本的位置也不同，分别在 `choices`、`content`、`candidates` 之后。

### 14.2 网关的协议是按模型定的，不是按站点

同一个 base_url 下，不同模型要选不同协议。不要按站点猜。

以 lk888 为例，`GET /v1/skills/models?type=chat` 会给出每个模型的 `api_format` 与 `api_endpoint`。实测 75 个 chat 模型：openai 54、anthropic 12、gemini 9。`gem-3.8-flash` 是 gemini 格式。

接新服务商时先查这个接口（或它的同类接口），再决定协议。

### 14.3 回退重发必须放在 finally 之后

`EditorHttpPump` 同一时刻只持有一个请求，`Send` 开头就调 `Abort()`。

因此在响应回调的 `try` 块里直接重发是无效的：紧随的 `finally` 与下一次 `Abort` 会把刚发出的请求掐掉，表现为「只有一条请求，没有回退」。

正确做法是置一个标记，等 `finally` 执行完再发。`ModelSettingsWindow.OnTested` 的 404 回退就是这个结构。这是 `EditorHttpPump` 单请求设计的必然约束，不是某次的 bug。

### 14.4 排查顺序

所有模型请求都经 `EditorHttpPump`，Console 里有 `[UIRecognize] 请求` 与 `[UIRecognize] 响应` 两条。Key 只打印首尾各 4 位与长度。

- 404，且响应正文提示路径规则 → 协议或端点选错
- 401 → 先核对日志里的 Key 长度，再查协议与 Key 是否同源
- Key 长度与预期不符 → 粘贴时带进了空白字符或引号

模型设置窗口的「测试」按钮按当前协议拉模型列表，用界面上的草稿，不要求先保存。「打印请求日志」可关掉。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md

## 15. 组件语义、子节点模板与可配置 prompt

§13 的类型清单是「界面区域」语义（`ui-navbar`、`ui-tabbar`、`ui-badge`），它们最终都落到同一个 `Image`，映射时信息就丢了。本节记录改为「UGUI 组件」语义后的做法。

### 15.1 类型清单（14 条）

| typeId | 中文 | Lua 组件 | 主组件 | 容器 |
|---|---|---|---|---|
| `ui-image` | 图片 | `UIImage` | Image | |
| `ui-raw-image` | 原始图 | `UIRawImage` | RawImage | |
| `ui-text` | 文本 | `UINewTMPText` | NewTMPText | |
| `ui-button` | 按钮 | `UIButton` | NewButton + Image | |
| `ui-toggle` | 开关 | `UIToggle` | Toggle | |
| `ui-slider` | 滑动条 | `UISlider` | Slider | |
| `ui-input` | 输入框 | `UITMPInput` | TMP_InputField + Image | |
| `ui-dropdown` | 下拉框 | `UITMPDropdown` | TMP_Dropdown + Image | |
| `ui-scroll-view` | 滚动区 | `UIScrollRect` | ScrollRect + Image | ✓ |
| `ui-panel` | 面板 | `UIImage` | Image | ✓ |
| `ui-vertical-group` | 纵向布局 | `UIHorizontalOrVerticalLayoutGroup` | VerticalLayoutGroup | ✓ |
| `ui-horizontal-group` | 横向布局 | `UIHorizontalOrVerticalLayoutGroup` | HorizontalLayoutGroup | ✓ |
| `ui-grid-group` | 网格布局 | `UILayoutElement` | GridLayoutGroup | ✓ |
| `ui-list-item` | 列表项 | `UIImage` | Image | ✓ |

界面区域语义改为别名保留，识别能力不丢：`navbar` / `顶部导航` / `tabbar` / `页签` / `分割线` → `ui-panel`；`icon` / `avatar` / `角标` → `ui-image`；`title` / `标题` → `ui-text`；`search` / `textarea` → `ui-input`；`progress` / `进度条` → `ui-slider`。

**滚动区用原生 `UIScrollRect`，不用项目自定义的 `UIScrollView`。** 后者绑 `CS.ScrollView`，而 `ScrollView.cs:605` 在 `Awake` 里无保护解引用序列化字段 `content`，裸建必 NPE。前者绑原生 `ScrollRect`，只做 `GetComponent`，安全。这两个之前被混为一谈。

### 15.2 子节点模板

`UiRecognizeEntry.childTemplates` 描述该类型要自动生成的结构子节点，使标注树与真实 Hierarchy 一致。参照的是工程里的真实 prefab：`InputField.prefab` 是 `InputField → Text Area → Placeholder/Text`，`LianLianUnlock.prefab` 的 Dropdown 是 `Template → Viewport → Content`。

```csharp
class UiChildTemplate {
    string name;                   // "Fill Area" / "Text Area" / "Viewport"
    UiComponentKind[] components;
    UiChildTemplate[] children;    // 支持嵌套，Slider/Dropdown 需要两层
    bool stretch;                  // true 四边拉伸，false 用 relativeRect
    Rect relativeRect;
    string bindField;              // 对应主组件的序列化字段
}
```

`bindField` 是关键：`Slider.fillRect`、`ScrollRect.content` / `viewport`、`TMP_InputField.textComponent`。**本轮只做标注树，不生成 prefab，所以这个字段只记录不使用。** 但必须现在就记——以后生成 prefab 时若不按它赋值，`UISlider.lua:25` 照样解引用 null。

树里的模板节点 `isTemplate = true`：不画框、不参与命中测试、不能拖拽或删除、属性区只读。树行用灰色区分。改类型时调 `RecognizeTree.RebuildTemplates` 整批重建。

项目文件 `version` 升到 **2**，新增 `isTemplate` 与 `bindField`。读取放宽为 `[MinReadableVersion, Version]`，version 1 的旧文件按「无模板节点」载入。

### 15.3 prompt 的规则段可配置

`RecognizePromptSettings.Rules` 存 EditorPrefs（key `UIRecognize.PromptRules`），未设置时返回 `DefaultRules`。模型设置窗口第三个页签「识图规则」可改、可恢复默认、可预览完整 prompt。

**类型清单仍从 catalog 遍历，不进可编辑区**——这是 §7.5 单源约束的延续，规则段与类型清单不重叠。每条类型的 `recognizeHint` 会拼进 prompt 提高区分度（如 `ui-slider` 是「横向长条，内部有一段填充色和一个圆形滑块」）。

预览走 `BuildWith(rules, catalog)`，不写 EditorPrefs，避免预览时中途异常把已保存的规则弄坏。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md

## 16. 细分类型与放宽阈值

§15 的 14 条解决了「组件语义」，但漏掉了小号文字：Label、字段名、单位、数值都识别不出来。本节记录为什么，以及怎么改。

### 16.1 小文字被三道闸挡住

| 闸门 | 原值 | 现值 | 位置 |
|---|---|---|---|
| 面积下限 | `0.001f` | **`0.0002f`** | `UiElementNormalizer.MinArea` |
| 短边下限 | `8px` | **`4px`** | `RectTransformMapper.MinShortSidePixels` |
| 条数上限 | `80` | **`200`** | `UiElementNormalizer.MaxElements` |

条数上限也要提：截断是按面积降序砍的，先被砍掉的正是小文字。细识别后元素变多，80 条会把 Label 全部截没。

一个实算：字段名「用户名」归一化约 `0.3 × 0.008`，面积 `0.0024`，在 750×1350 参考框里是 `225 × 11px`。原来的 `0.001` 面积勉强过，但短边 11px 一旦换成更小的字或更短的词就卡在 8px 上。放宽后两道都过。

### 16.2 prompt 里有一句反向引导

默认规则原本写着「不要输出面积很小的装饰点」——模型会把小 Label 当装饰直接丢掉。即使放宽阈值，模型根本没输出，过滤层也接不到。

改为三句：

1. 「小号文字也要输出，包括字段名、说明文字、数值、单位。只跳过纯装饰的线条和色块。」
2. 「控件内部的文字不要单独输出——按钮上的文字、输入框的占位字都算控件自身的一部分，填进该控件的 text 字段即可。只有不被任何控件包住的独立文字才单独输出。」
3. 「同一区块里并排的字段名与输入框，分别输出为 ui-label 和 ui-input，不要合成一个。」

第二句是和 §15.2 的子节点模板配套的：按钮里的 `Text` 由 catalog 生成，模型不该重复输出，否则树里会出现两个文本节点。

注意 `DefaultRules` 改了，但用户若已保存过自定义规则，`Rules` 读的是 EditorPrefs，不会被覆盖。要取新版得在窗口里点「恢复默认」。

### 16.3 同组件、不同语义

文本与图像各拆三条，catalog 从 14 条变 **18 条**：

| typeId | 中文 | Lua 组件 | 默认尺寸 | 识别要点 |
|---|---|---|---|---|
| `ui-text` | 正文 | `UINewTMPText` | 200×40 | 一般说明文字或字段值 |
| `ui-label` | 标签 | `UINewTMPText` | 120×32 | 字段名或短提示，字号偏小，常紧挨着输入框 |
| `ui-title` | 标题 | `UINewTMPText` | 400×64 | 字号明显大于周围文字 |
| `ui-image` | 图片 | `UIImage` | 200×200 | 内容性位图，插画、照片、商品图 |
| `ui-icon` | 图标 | `UIImage` | 64×64 | 小方形示意图形，边长接近 |
| `ui-avatar` | 头像 | `UIImage` | 96×96 | 圆形或圆角方形人物像 |

**三条文本全部映射 `NewTMPText`，三条图像全部映射 `Image`。** 组件相同，语义与默认尺寸不同——这是本工具处理「更细的识别」的标准做法：不为语义差别去发明新组件，否则落到 UGUI 时无处安放。测试 `TextVariants_AllMapToSameComponent` 与 `ImageVariants_AllMapToSameComponent` 锁住这条。

别名随之重排：`icon` / `图标` / `角标` → `ui-icon`；`avatar` / `头像` → `ui-avatar`；`title` / `标题` → `ui-title`；`label` / `字段名` / `说明` / `单位` / `数值` → `ui-label`。`navbar` / `tabbar` / `分割线` 仍归 `ui-panel`。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md

## 17. 按功能意图识别与控件内文字并入

§16 把阈值放宽后小文字能进来了，但两件事仍做不到：异形贴图做的按钮认不出来，按钮上的文字也认不出来。

### 17.1 §16 的规则自相矛盾

§16 往 `DefaultRules` 加了这句：

```
控件内部的文字不要单独输出——按钮上的文字、输入框的占位字都算控件自身的一部分，
填进该控件的 text 字段即可。
```

当时是为了避免和 §15.2 的 `childTemplates` 打架：按钮下的 `Text` 由模板生成，模型再输出一个就重复了。但这句恰好把「识别 Button 上的 Label」堵死了。

**本节删掉这句，改用工具侧合并解决重复。**

### 17.2 按功能，不按外观

`ui-button` 原来的识别要点是「可点击，通常有背景色块和居中文字」。「背景色块」是外观描述，会让模型漏掉异形贴图按钮。

改为纯功能描述：「可点击触发操作；背景可以是色块、异形贴图或整张图，也可能只有图标没有文字」。

规则里新增一句总纲：「按功能意图判断类型，不按外观。只要能点击触发操作就是 ui-button，哪怕背景是异形贴图、没有规则色块、或整个按钮就是一张图。」

其余控件同样去掉外观依赖，改为「可切换的两态开关」「可拖动调节数值」「可输入文字，点击后出现光标」。

测试 `Button_AllowsIrregularSprite_AndHintAvoidsAppearance` 锁住这条，防止有人改回外观描述。

### 17.3 异形贴图只记录，不新增类型

`UiElementDraft.shape` 取 `"regular"` / `"irregular"`，模型不给时按 regular。传到 `RecognizedUiElement.IsIrregular` 与 `RecognizeNode.isIrregular`，属性区只读显示「背景：异形贴图」。

`UiRecognizeEntry.allowIrregularSprite` 标记哪些类型允许异形背景（button / panel / list-item）。

**当前只记录，不参与类型判断。** 生成 prefab 时才用得上——决定 `Image.type` 是九宫格还是整图。现在就记，是因为以后补这个字段要重建整份 catalog。

### 17.4 控件内文字并入宿主

`RecognizeTree.FromElements` 在建完父子级之后、生成模板之前插一步 `MergeInnerLabels`：

```
对每个文本类节点 L（ui-label / ui-text / ui-title）：
  在所有非容器、非文本的控件里，找能包住 L 且面积最小的那个作为宿主 H
  若找到：
    L.parentId = H.id
    L.isInnerLabel = true
    L.name = H 类型的 textChildPath（通常是 "Text"）
    L.text 写进 H.text
```

包含判断复用现成的 `Contains(parent, child, imageWidth, imageHeight)`，已有 2px 容差。

两条约束要点：

- **容器不当宿主。** 否则面板会把里面所有说明文字都吞成自己的文案。`entry.isContainer` 为真时跳过。
- **文本不当宿主。** 否则标题会吞掉紧挨的正文。

模板生成侧加 `HasInnerLabelAt(parentId, slotName)`：该槽位已被内部文字顶替时不再生成模板节点。所以树里是

```
Button1  (ui-button, text="开始游戏")
└─ Text  (ui-label, isInnerLabel, 带真实位置)
```

而不是两个文本节点。这个 `Text` 与模板生成的同名，但带真实坐标和文案，且可编辑。

项目文件新增 `isInnerLabel` 与 `isIrregular` 两个字段，缺省为 false，旧文件照原样载入。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md

## 18. 树显示组件名 · 文本与按钮的意图判定

§17 解决了「按功能识别」，但留下两个问题：树行显示的是中文名而非组件名；文本三类和按钮边界模型判不准。

### 18.1 树行显示 Unity 组件名

`TypeLabel` 原来返回 `entry.displayNameZh`，树行是「Button1   按钮」。改为取 `entry.components[0]`，经 `UiComponentResolver.Resolve(kind).Name` 得到真实类名：

| typeId | 树行显示 |
|---|---|
| `ui-button` | `NewButton` |
| `ui-text` / `ui-label` / `ui-title` | `NewTMPText` |
| `ui-image` / `ui-icon` / `ui-avatar` | `Image` |
| `ui-input` | `TMP_InputField` |
| `ui-scroll-view` | `ScrollRect` |

模板节点仍显示「结构 · bindField」，未知节点仍显示「未知: 猜测名」。`components` 为空或解析失败时回退 `typeId`，不抛异常。

**文本三类在树里都显示 `NewTMPText`，这是预期行为**，不是 bug——组件确实相同，语义差别在属性区的类型下拉里看。测试 `MainComponents_ResolveToUnityTypeNames` 锁住这张对应表。

### 18.2 文本子类：模型出依据，工具定类型

§16 给三类文本写的识别要点是「字号偏小」「字号明显大于周围文字」。这是**相对量**，而模型逐个框判断时手里没有全图参照，只能猜。三类又都映射 `NewTMPText`，猜错了外观上也看不出，于是混成一片。

改为模型只出事实，不出结论：

```csharp
// UiElementDraft 新增
public float textScale;   // 文字高度占全图高度的比例
public bool  nearInput;   // 是否紧邻输入框、开关、下拉
```

prompt 对应要求：「文字一律输出 ui-text，不要自己判断正文、标签还是标题；另附 textScale 与 nearInput。工具会据此定类型。」

`UiElementNormalizer.ClassifyTextElements` 拿全量数据判定：

```
收集所有文本的 textScale，取中位数 m：
  textScale >= m * 1.4   → ui-title
  nearInput == true      → ui-label
  其余                    → ui-text
```

三条约束：

- **用中位数而非固定阈值。** 不同图的字号基准差很多，固定值在哪张图上都不对。
- **只有一条文本时不改写。** 没有对比基准，保持 `ui-text`。
- **模型没给 `textScale` 时不猜。** 全部按 `ui-text` 处理，宁可不分也不乱分。

调用点在 `Normalize` 末尾、`AssignNodeNames` 之前——必须等全量元素就位才能算中位数。

### 18.3 按钮：必须有可点征象

§17 为接住异形按钮把要点写成「背景可以是色块、异形贴图**或整张图**」。「或整张图」等于取消判据——任何图片都满足，于是商品图、插画、头像全被当成按钮。

收窄为：

```
可点击触发操作。必须有可点征象:独立背景底板、边框、阴影、圆角色块,
或典型动作文案(确定/取消/开始/领取/购买)。纯内容图片没有这些征象时是 ui-image,不要当按钮
```

prompt 配套三句：判 button 要有可点征象；纯内容图片输出 `ui-image`；异形贴图按钮仍是 button，征象是「明显脱离背景的独立图形块」。

测试 `Button_HintRequiresClickableCue` 与 `DefaultRules_RequireClickableCue_ForButton` 双向锁住：既要含「可点征象」，又不能含「或整张图」。这两条都是防回退的——放宽判据能立刻提升召回，但代价是误识，容易被当成改进改回去。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md

## 18. 树显示组件名、文本意图判定与键盘删除

### 18.1 树行显示 Unity 组件名

`UIRecognizeWindow.TypeLabel` 取 `entry.components[0]`，经 `UiComponentResolver.Resolve(kind).Name` 得到真实类名，与 Inspector 一致：

| typeId | 树行显示 |
|---|---|
| `ui-button` | `NewButton` |
| `ui-text` / `ui-label` / `ui-title` | `NewTMPText` |
| `ui-image` / `ui-icon` / `ui-avatar` | `Image` |
| `ui-input` | `TMP_InputField` |
| `ui-scroll-view` | `ScrollRect` |

`components` 为空或解析失败时回退到 `typeId`，不抛异常。模板节点仍显示「结构 · bindField」，未知节点仍显示「未知: 猜测名」。

**文本三类在树里都显示 `NewTMPText`，这是预期行为**——组件确实相同，语义差别在属性区的类型下拉里看。同理三类图像都显示 `Image`。

### 18.2 文本意图：模型出依据，工具定类型

§16 给文本三类写的识别要点是「字号偏小」「字号明显大于周围文字」。这是相对量，而模型逐框判断时手里没有全图参照，只能猜——三类又都映射 `NewTMPText`，猜错了外观上也看不出，于是混成一片。

改为两步分工：

**模型只出事实。** prompt 要求文字一律输出 `ui-text`，另附两个字段：

- `textScale`：文字高度占全图高度的比例
- `nearInput`：是否紧邻输入框、开关、下拉

**工具按全图数据定类型。** `UiElementNormalizer.ClassifyTextElements` 在归一化末尾、`AssignNodeNames` 之前跑：

```
收集所有文本的 textScale，取中位数 m：
  textScale >= m * 1.4   → ui-title
  nearInput == true      → ui-label
  其余                    → ui-text
```

用中位数而非固定阈值，因为不同图的字号基准差很多。两条退路：文本少于 2 条时没有对比基准，不改写；模型没给 `textScale` 时不猜，一律保持 `ui-text`。

### 18.3 按钮靠可点征象判定

§17 为接住异形按钮，把要点写成「背景可以是色块、异形贴图**或整张图**」。「或整张图」等于取消了判据——任何图片都满足，于是商品图、插画、头像都被当成按钮。

收窄为：

```
可点击触发操作。必须有可点征象:独立背景底板、边框、阴影、圆角色块,
或典型动作文案(确定/取消/开始/领取/购买)。纯内容图片没有这些征象时是 ui-image
```

异形按钮不靠「整张图」保住，而靠「明显脱离背景的独立图形块」这个征象。

测试 `Button_HintRequiresClickableCue` 断言要点含「可点征象」且不含「或整张图」，防止有人改回去。

### 18.4 树的键盘删除

`HandleTreeShortcuts` 挂在 `DrawTree` 的滚动区之后。两个跨平台与焦点的坑：

- **Mac 的 Delete 键发 `KeyCode.Backspace`，Windows 发 `KeyCode.Delete`**，两个都要收。
- **属性区有 `TextField`**，正在输入名称或文案时按退格必须是编辑文字。靠 `GUIUtility.keyboardControl != 0` 判断焦点在输入控件上，此时不拦。

删除失败（根节点、模板节点）时**不调 `Event.Use()`**，让按键继续传递，避免吞掉事件。根与模板的保护在 `RecognizeTree.Remove` 里，窗口侧不重复判断。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
