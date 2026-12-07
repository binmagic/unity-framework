# 切 UI 组件图片资源 技术实现文档

> 对应功能设计：[unity-slice-ui-assets-functional-design.md](./unity-slice-ui-assets-functional-design.md)
> 挂靠实现：[识图生成 UI 技术实现](./unity-recognize-ui-technical-design.md)（§13 当前标注流程、§16 类型约定）
> 状态：**只写实现约束，不写代码**。功能范围以功能设计为准，实现方式以本文为准。
> 涉及文件：见第 6 节。

## 0. 已探明的现有代码约束

本节每条都经过代码核实并附行号。开工前逐条读完。

### 0.1 类型清单自动进提示词，加一条就够

`RecognizeUiPromptBuilder.BuildWith`（`Assets/Editor/UIRecognize/RecognizeUiPromptBuilder.cs:22-40`）遍历 `catalog.entries`，把每条的 `typeId`、`displayNameZh`、`recognizeHint` 拼成 system prompt。没有第二份手写的类型清单。

`UIRecognizeCatalogFactory.Entry`（`UIRecognizeCatalogFactory.cs:307-329`）是造一条类型的唯一入口，参数含 `typeId`、中文名、默认尺寸、`luaComponent`、`isContainer`、`recognizeHint`、别名。

**影响**：`ui-shadow` 加进 `UIRecognizeCatalogFactory` 即被识别。不改 `RecognizeUiPromptBuilder`，不改 `RecognizePromptSettings`。`recognizeHint` 必须写明它与面板、按钮底图的区别，否则模型会把投影算进宿主的框。

### 0.2 框是 0–1 归一化，包含关系的实现是私有的

`RecognizeNode` 的 `x/y/w/h` 是 `float`（`RecognizeNode.cs:19-22`）。像素换算已有公有的 `StyleSnapshot.ToPixels`（`StyleSnapshot.cs:45-57`），负值夹 0，右下夹到图边界，宽高至少 1。

`RecognizeTree.Contains`（`RecognizeTree.cs:554-562`）判一个框是否包住另一个，但它是 `private static`。建树按面积从大到小放（`RecognizeTree.cs:72-78`），大框包住小框时成为父节点。

**影响**：切图不调用 `Contains`。阴影与宿主的关系直接读树上已经算好的 `parentId`：从节点往根走，第一个 `typeId == "ui-shadow"` 的祖先就是它的阴影。收紧算法只吃像素矩形，不读 `RecognizeNode`。

### 0.3 原图默认不可读，现成的读法是私有的

`StyleSnapshot.ReadPng`（`StyleSnapshot.cs` 内，私有）先读源文件字节，png 直接用，jpg 用 `LoadImage` 解码后再 `EncodeToPNG`。`EncodeToPNG` 对不可读纹理直接抛「Texture is not readable」。

**影响**：切图不能调用 `ReadPng`。它在自己的类型里按同样的顺序读：`AssetDatabase.GetAssetPath` → 读字节 → png 直接 `LoadImage`，jpg 也走 `LoadImage`。读不出像素则一张都不写。

### 0.4 窗口的图和树都是私有字段

`UIRecognizeWindow` 的 `image`、`imageGuid`、`tree`、`busy` 都是私有的（`UIRecognizeWindow.cs:27-36`）。「参考图」按钮已经放在「模型」之后（220-226 行），可点条件由 `CanOpenStyle` 决定。

**影响**：切图按钮加在「参考图」之后。裁剪需要的值由窗口在点击当帧传出去，不让外部读私有字段。

## 1. 模块边界

```
UIRecognizeWindow.DrawToolbar
        │ 点「切图」，传出 image、guid、树的节点列表
        ▼
SlicePlan.Build            纯函数：哪些切、矩形、文件名、边距
        ▼
SliceWriter.Write          读像素、裁剪、写 png、设导入
```

`SlicePlan` 不读文件、不碰 `TextureImporter`。`SliceWriter` 不做分组判断。重绘走生图配置，但不走 `EditorHttpPump`：切图窗口一次只发一张，自己泵送，避免和识图请求互相中止。

## 2. 类型

`UIRecognizeCatalogFactory` 增加一条：

| 字段 | 值 |
|---|---|
| typeId | `ui-shadow` |
| displayNameZh | 阴影 |
| isContainer | `true` |
| luaComponent | 空。阴影不生成组件 |
| recognizeHint | 只有模糊的深色或半透明边缘，没有文字、没有图标，贴在按钮或面板外侧。不要把它算进按钮或面板的框 |

`isContainer` 为真是为了让建树把它当容器，框大的阴影包住框小的宿主。不挂 `components`，切图不读这个字段。

## 3. 分组

`SliceKind` 是一个静态判定，不散落在窗口代码里。

| 结果 | typeId |
|---|---|
| 九宫格 | `ui-button` `ui-panel` `ui-input` `ui-slider` `ui-toggle` `ui-dropdown` `ui-list-item` `ui-shadow` |
| 整图 Sprite | `ui-icon` `ui-avatar` `ui-image` |
| Default Texture | `ui-raw-image` |
| 不切 | 其余，含 `ui-text` `ui-label` `ui-title` 和四种布局 |

`isTemplate` 或 `isInnerLabel` 为真时直接不切，不再看 `typeId`。

边距：九宫格取 `max(1, 短边 / 4)`，四边相同。`isIrregular` 为真时边距为 0。整图与 Default 的边距为 0。

## 4. 收紧

`SliceRect.Tighten(Rect host, Rect shadow)` 返回收紧后的矩形，并用一个 `bool` 说明是否放弃。

探进的判定以像素为准：

- 宿主的左边小于阴影的左边，收到阴影左边。
- 右边、上边、下边同样处理。
- 四边都探进时，结果就是阴影的内接矩形。
- 没有任何一边探进，原样返回。

收完宽或高小于 1 像素时放弃，返回宿主原矩形，`bool` 为 false。调用方用原矩形切，并把节点名记入状态栏。

这个函数不写 `RecognizeNode`。树上的 `x/y/w/h` 在切图前后保持不变。

## 5. 文件名与宿主

一个节点的阴影是它的祖先链上第一个 `typeId == "ui-shadow"` 的节点。用 `parentId` 向上走，遇到根或环就停。

阴影 png 的名字取它所有直接与间接宿主里面积最大的那个：`{宿主名}_shadow.png`。没有宿主时用阴影节点自己的名字：`{阴影名}.png`。

其余节点用 `{节点名}.png`。同名文件直接覆盖，不调 `GenerateUniqueAssetPath`。

目录是 `{原图所在目录}/{原图名}_slices/`。原图目录由 `imageGuid` 经 `AssetDatabase.GUIDToAssetPath` 反查，GUID 失效时退回 `Assets`。

## 6. 写盘

`SliceWriter.Write` 的顺序：

1. 读原图像素。失败则返回错误，不创建目录。
2. 创建 `_slices` 目录。
3. 按计划逐张裁：`GetPixels(x, y, w, h)` 到一块新纹理，`EncodeToPNG`，`File.WriteAllBytes`。
4. 全部写完后 `AssetDatabase.Refresh`，再对每张设 `TextureImporter`。

导入设置：

| 分组 | textureType | spriteBorder |
|---|---|---|
| 九宫格、整图 Sprite | `Sprite` | 九宫格为四边等值，整图为 0 |
| Default | `Default` | 不写 |

`GetPixels` 的原点在左下，而 `ToPixels` 的原点在左上。裁剪时 y 要换成 `imageHeight - top - height`。这一步写进 `SliceWriter`，不进 `SliceRect`——收紧算法不关心纹理坐标。

单张写失败不回滚已写好的。状态栏列出失败的节点名，其余保留。

## 7. 重绘

裁完的 png 不直接落盘。每一张先重绘，成功的用重绘结果落盘，失败的用裁剪原样落盘。

请求复用 `StyleImageRequest` 的协议闸和 `/v1/images/edits`，但只发一张图，不发风格参考图，不发蒙版。`size` 用这张切图的宽高。提示词按分组写死三句：只保留这一个组件；去掉边缘的相邻内容和残留投影；形状、圆角、配色不变，不新增文字也不抹掉原有的字。阴影的三句换成：只保留一圈投影，中间保持空。

发送前先过两道闸，命中则一张都不写：

1. `ModelSettings.IsReady(ModelKind.Image)` 为假。
2. 协议不是 `ModelProtocol.OpenAI`。

逐张排队。状态栏写「正在重绘 2/5」。一张的响应没有图片、或解码后的尺寸与切图不同，这一张改用裁剪字节落盘，并把节点名记入状态栏，队列继续。

全部落盘之后才 `AssetDatabase.Refresh` 并设导入。导入设置仍按 §6 的表，不因为重绘改变分组。

## 8. 入口

`UIRecognizeWindow.DrawToolbar` 在「参考图」按钮之后加「切图」，`GUILayout.Width(60f)`。

可点条件：`image != null`、`!busy`、`SlicePlan` 对当前节点列表的结果非空。

点击当帧先 `SlicePlan.Build`，通过两道闸后逐张裁、逐张重绘、再落盘。重绘的请求用切图自己的 `EditorApplication.update` 泵送，不挂到 `EditorHttpPump` 上。状态栏写「已切 N 张」或失败原因。

## 9. 文件

新增都在 `Assets/Editor/UIRecognize/`，同一程序集。

| 文件 | 职责 |
|---|---|
| `SliceKind.cs` | typeId 到分组与边距的纯函数 |
| `SliceRect.cs` | 宿主框收紧的纯函数 |
| `SlicePlan.cs` | 从节点列表得出每张图的矩形、路径、边距 |
| `SliceWriter.cs` | 读像素、裁剪、逐张重绘、写 png、设导入 |
| `SliceRedraw.cs` | 单张重绘的请求组装与提示词。只构造不发送 |
| `Tests/SliceTests.cs` | 第 9 节的纯逻辑 |

修改：

| 文件 | 改动 |
|---|---|
| `UIRecognizeCatalogFactory.cs` | 增加 `ui-shadow` |
| `UIRecognizeWindow.cs` | 工具栏加「切图」 |
| `Assets/Editor/UIRecognize/CLAUDE.md` | 成员清单加这五个文件 |

`RecognizeNode`、`RecognizeTree`、`RecognizeUiPromptBuilder`、`StyleSnapshot` 不改。

## 9. 测试

`Tests/SliceTests.cs`，EditMode，不读文件、不导入。

| 用例 | 断言 |
|---|---|
| 分组 | `ui-button` 是九宫格，`ui-icon` 是整图，`ui-raw-image` 是 Default，`ui-text` 不切 |
| 内部文字 | `isInnerLabel` 为真的 `ui-button` 不切 |
| 收紧 | 宿主左边探进阴影时，左边收到阴影内侧，其余三边不变 |
| 四边收紧 | 宿主完全落在阴影内时，结果等于阴影矩形 |
| 放弃 | 收完高度为 0 时返回原矩形并标记放弃 |
| 阴影文件名 | 两个宿主时取面积大的那个，名字以 `_shadow` 结尾 |
| 无宿主阴影 | 名字用阴影自己的名字 |
| 重绘报文 | 只含一张图，不含第二个 `image`，`size` 等于切图宽高 |
| 重绘失败回退 | 响应无图时落盘字节与裁剪字节相同 |
| 不写回 | `SlicePlan.Build` 之后节点的 `x/y/w/h` 与输入相同 |

## 11. 与功能设计验收的对应

| 功能设计 | 本文 |
|---|---|
| §2 按钮位置、宽 60、可点条件 | §7 |
| §3.1 九宫格与边距 | §3 |
| §3.2 整图与 RawImage | §3、§6 |
| §3.3 不切文字与布局 | §3 |
| §4.1 阴影识别与父子关系 | §2、§5 |
| §4.2 收紧与放弃 | §4 |
| §5 目录、覆盖、导入类型 | §5、§6 |
| §6 重绘的三条要求、失败回退、配置未保存 | §7 |
| §7 失败表 | §6、§7、§8 |
| §8 验收 8：原图与标注不变 | §4 不写节点，§6 不写原图路径 |
| §8 验收 9：重绘尺寸一致、失败用切图 | §7 |
| §9 明确不做 | §1 的禁令 |

## 12. 明确不做

- 不改 `RecognizeNode` 的字段，不把收紧后的矩形写回树。
- 不改原图，不改 `.uirecognize`。
- 不把重绘当成换画风。不传风格参考图，不改组件形状和配色。
- 不提取文字，不做蒙版。
- 不拆 Button 的三态。
- 不生成 prefab。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
