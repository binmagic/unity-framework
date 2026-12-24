# 风格参考生图 技术实现文档

> 对应功能设计：[unity-style-reference-generate-functional-design.md](./unity-style-reference-generate-functional-design.md)
> 挂靠实现：[识图生成 UI 技术实现](./unity-recognize-ui-technical-design.md)（§13 当前标注流程、§16 类型约定）
> 状态：**已实现**。功能范围以功能设计为准，实现方式以本文为准。两者冲突时，交互与验收回到功能设计，请求、快照、坐标与测试以本文为准。`StyleSnapshot.Capture` 不接收窗口实例——原图、树和 GUID 都是识图窗口的私有字段，由窗口在点击当帧把值传进来。
> 涉及文件：见第 7 节。

## 0. 已探明的现有代码约束

本节每条都经过代码核实并附行号。开工前逐条读完——风格生图看起来像「再开一个生图窗口」，实际有四条不能照抄。

### 0.1 生图配置有四档协议，真正发图的只有一条 OpenAI 路径

`ModelKind`（`Assets/Editor/UIRecognize/ModelSettingsWindow.cs:14-18`）把配置拆成 `Chat` 与 `Image` 两套，互不覆盖。`ModelSettings.Load(ModelKind.Image)`（同文件 36-38 行）读 `UIRecognize.Image.*` 这组 EditorPrefs。`IsReady`（55-61 行）只检查 endpoint、model、ApiKey 三者非空，**不检查协议**。

`ModelProtocol`（`Assets/Editor/UIRecognize/Provider/IVisionProvider.cs:23-29`）有 OpenAI / DeepSeek / Gemini / Anthropic 四档。但 `ImageGenerateWindow.Generate`（`ImageGenerateWindow.cs:69-89`）不看协议，固定 POST `{endpoint}/v1/images/generations`，body 只有 `model`、`prompt`、`size:"1024x1024"`，鉴权头固定 `Authorization: Bearer`。生图页签上改协议，文字生图的路径和鉴权都不变。

`Protocol` 当前唯一生效的位置是「测试」按钮：`VisionProviders.ModelsRequest`（`VisionProviders.cs:85-102`）按协议切换鉴权头和模型列表路径。

**影响**：风格生图只读 `ModelKind.Image`，与功能设计第 6 节一致。四个字段的去向见 §5.0：Endpoint、Model、ApiKey 原样进入请求，Protocol 只做闸，不换 URL、不换鉴权头。不要复用 `ImageGenerateWindow.Generate` 的 URL 拼法。

### 0.2 `EditorHttpPump` 全局只有一个请求

`EditorHttpPump`（`Assets/Editor/UIRecognize/Provider/EditorHttpPump.cs:21-22`）用静态字段 `current` 与 `onDone` 保存唯一请求。`Send`（33-35 行）入口先 `Abort()`。`Abort`（125-136 行）对未完成请求调用 `UnityWebRequest.Abort()` 并清空回调。

三个窗口的 `OnDisable` 都调用它：

| 窗口 | 行 |
|---|---|
| `ImageGenerateWindow` | `ImageGenerateWindow.cs:32-35` |
| `ModelSettingsWindow` | `ModelSettingsWindow.cs:114-117` |
| `UIRecognizeWindow` | `UIRecognizeWindow.cs:56-60`（只清自己的 `busy`，请求中止在泵上） |

识图请求同样走 `EditorHttpPump.Send`（`UIRecognizeWindow` 识别链路）。

**影响**：风格生图**不能**调用 `EditorHttpPump.Send`。否则关「生图」、关「模型设置」、或开始一次识图，都会把风格生图掐掉；反过来风格生图一发请求，也会掐掉正在进行的识图。窗口自持一个 `UnityWebRequest`，用自己的 `EditorApplication.update` 泵送，`OnDisable`、`AssemblyReloadEvents.beforeAssemblyReload`、`ExitingEditMode` 只中止自己的那一个。

### 0.3 `IVisionProvider` 是识图聊天适配器，不是生图接口

`VisionRequest`（`IVisionProvider.cs:12-18`）只有一条 `SystemPrompt`、一条 `UserText`、**一张** `ImageBytes`。`IVisionProvider.BuildRequest` 产出的是 chat/completions 或 messages 报文，`ExtractText` 取的是文本。`VisionProviders.Create`（`VisionProviders.cs:16-32`）按协议选这四档文本适配器。

**影响**：双图生图不实现 `IVisionProvider`，不把图片塞进 prompt 文本。请求组装放在新窗口自己的类型里。

### 0.4 节点框是 0–1 归一化坐标，不是像素

`RecognizeNode`（`RecognizeNode.cs:19-22`）的 `x/y/w/h` 是 `float`。`TrySetRect`（47-63 行）拒绝宽高小于 `0.01`，并要求矩形与 `[0,1]×[0,1]` 有交集。注释写明「坐标始终相对原图」。`UIRecognizeWindow` 另存 `imageWidth` / `imageHeight`（30-31 行），原图资产只通过 `imageGuid` 找回（`LoadProject`，695-696 行）：`AssetDatabase.GUIDToAssetPath` → `LoadAssetAtPath<Texture2D>`。没有「原图绝对路径」字段。

**影响**：送给模型的清单必须先换成像素：`round(归一化值 × imageWidth/imageHeight)`，并在 prompt 里声明单位是像素、原点在左上。默认保存目录用 `GUIDToAssetPath` 所在目录，GUID 失效时退回 `Assets/`。

### 0.5 哪些节点算「组件」

`RecognizeTree.RootId` 固定为 `"root"`（`RecognizeTree.cs:15`）。`RecognizeNode.isTemplate`（`RecognizeNode.cs:31`）是 catalog 的 `childTemplates` 自动生成的结构节点，不画框。`isInnerLabel`（37 行）是被并入宿主的内部文字，带真实框和文案，**不是**模板。识图画框时已经用同一条过滤：`node.id == RootId || node.isTemplate` 则跳过（`UIRecognizeWindow.cs:254-256`）。

**影响**：快照条件与画框条件一致——排除根与 `isTemplate`，保留 `isInnerLabel`。不要用 `isUnknown` 做排除：未知类型也是用户核对过的框。类型中文名取 `UIRecognizeCatalog.Find(typeId).displayNameZh`（`UIRecognizeCatalog.cs:42,169`），找不到就退回 `typeId`。

### 0.6 现有生图的失败语义可以照抄，保存路径不能照抄

`ImageGenerateWindow.OnGenerated`（91-122 行）在 `web.result != Success`、响应里没有 `b64_json`、或 base64 解析抛错时，只改 `status`，**不赋值** `png` 与 `preview`。`ReadData`（138-150 行）用字符串找 `"b64_json":`。`SavePng`（125-136 行）用 `EditorUtility.SaveFilePanelInProject`，只能存进工程，默认名写死 `"Generated"`。

**影响**：失败路径照抄——不替换已有 `png` 字节，不抛未捕获异常。保存改用 `EditorUtility.SaveFilePanel`，因为功能设计要求默认同目录、且用户可改到工程外。只有目标路径位于工程 `Assets/` 下才调用 `AssetDatabase.ImportAsset`。

### 0.7 测试与程序集

`Assets/Editor/UIRecognize/Tests/` 与工具同在 `Assembly-CSharp-Editor`，零独立 asmdef（识图技术文档 §0.13）。风格生图的纯逻辑测试放这里，不新建程序集，不发真实 HTTP。

## 1. 模块边界

```
UIRecognizeWindow.DrawToolbar
        │ 点「参考图」，传入快照（值，不是窗口引用）
        ▼
StyleReferenceWindow
        │ 读 ModelSettings.Load(ModelKind.Image)
        │ 自己组装 multipart，自己泵送
        ▼
POST {endpoint}/v1/images/edits
```

三条禁令：

- 不调用 `ImageGenerateWindow` 的任何实例方法。那个窗口仍只做「一段 prompt → 一张图」。
- 不调用 `EditorHttpPump.Send` / `Abort`。
- 不实现 `IVisionProvider`。

快照是值。`StyleReferenceWindow` 不保存 `UIRecognizeWindow` 引用，打开之后不再读它的 `tree`、`image`、`busy`。

## 2. 入口

`UIRecognizeWindow.DrawToolbar`（201 行起）当前顺序是「打开、保存、模型、note、清空、识别」。在「模型」按钮（215-218 行）之后插入「参考图」，`GUILayout.Width(60f)`。

```csharp
var canStyle = image != null && !busy && HasStyleSource(tree);
using (new EditorGUI.DisabledScope(!canStyle))
{
    if (GUILayout.Button("参考图", GUILayout.Width(60f)))
    {
        StyleReferenceWindow.Open(StyleSnapshot.Capture(this));
    }
}
```

`HasStyleSource` 为真的充要条件：存在节点 `id != RecognizeTree.RootId && !isTemplate`。识别进行中（`busy`）不可点，避免快照到写到一半的树。无菜单项。

`StyleSnapshot.Capture` 在点击当帧执行，不放进 `StyleReferenceWindow.OnEnable`——`GetWindow` 触发的 `OnEnable` 拿不到识图窗口的瞬态状态。

## 3. 快照

`StyleSnapshot` 是纯数据，字段如下。

| 字段 | 来源 | 说明 |
|---|---|---|
| `imagePng` | `image.EncodeToPNG()` | 像素副本。原图不可读时失败，窗口不打开，状态栏留在识图窗口 |
| `imageWidth` / `imageHeight` | 窗口上的同名字段 | 与 png 头不一致时以 png 解码结果为准 |
| `imageName` | GUID 反查路径的文件名，去扩展名 | GUID 失效时用 `"image"` |
| `imageDirectory` | GUID 反查路径所在目录 | 失效时用 `"Assets"` |
| `nodes` | 见下 | 值拷贝 |

节点拷贝只带这些字段：`name`、`typeId`、`displayNameZh`、`text`、`isUnknown`、`isInnerLabel`、像素 `x/y/w/h`。不拷 `parentId`、`siblingIndex`、`isTemplate`、`bindField`、`expanded`——清单是平铺的，层级不参与生图。

过滤：`id == RootId` 丢弃；`isTemplate` 丢弃；`isInnerLabel` 保留。中文名在捕获时解析一次（`catalog.Find`），窗口侧不再依赖 catalog 资产。

像素换算：

```
px = round(node.x * imageWidth)
py = round(node.y * imageHeight)
pw = max(1, round(node.w * imageWidth))
ph = max(1, round(node.h * imageHeight))
```

`round` 用 `Mathf.RoundToInt`。负值夹到 0，右下超出夹到图宽高。换算是纯函数 `StyleSnapshot.ToPixels(x, y, w, h, imageWidth, imageHeight)`，测试直接打它。

打开后 `StyleReferenceWindow` 用 `new Texture2D(2, 2)` + `LoadImage(imagePng)` 得到自己的纹理。识图窗口随后换图、改框、清空，本窗口不变。关窗时 `Destroy` 这块纹理与结果预览纹理。

## 4. 窗口

`StyleReferenceWindow : EditorWindow`，标题「风格参考生图」，`minSize` 720×640。无 `MenuItem`。

布局按功能设计第 3 节：工具栏（「生图配置」「生成」）、左右两栏（布局原图只读、风格参考图）、组件清单滚动区、一行补充说明、状态栏、结果预览与「保存为 PNG」。左栏不画绿框。

风格参考图两个入口：

- 按钮「选择参考图」走 `EditorUtility.OpenFilePanel`，扩展名 `png,jpg,jpeg`。
- 右上区域实现拖放，只接受 `DragAndDrop` 里的 `Texture2D`，且扩展名同上。

两者都把字节读进 `byte[] stylePng`，再用独立 `Texture2D` 预览。扩展名不符：不覆盖已有参考图，状态栏写「参考图只接受 png / jpg」。`stylePng` 不写 `.uirecognize`，不写 EditorPrefs。「清除」只把 `stylePng` 与预览纹理置空，不动 `png` / `preview`。

「生成」的 `DisabledScope` 条件：`busy`，或 `stylePng == null`，或快照节点为空。

「生图配置」调用 `ModelSettingsWindow.Open()`。这是唯一允许的跨窗口调用，与 `ImageGenerateWindow` 第 40-43 行相同。

## 5. 请求

### 5.0 配置字段的去向

`ModelSettings.Load(ModelKind.Image)` 读出生图页签的四项。风格生图对它们的使用不一样：

| 字段 | 去向 |
|---|---|
| Endpoint | 用。`TrimEnd('/')` 后拼 `/v1/images/edits` |
| Model | 用。原样写入 multipart 的 `model` |
| ApiKey | 用。鉴权头固定 `Authorization: Bearer` |
| Protocol | 只做闸。`OpenAI` 放行；其余拒绝。不换 URL，不换鉴权头 |

所以「走生图配置」只覆盖前三项。页签里把协议改成 Gemini，不会让这条请求变成 Gemini 的报文——现有文字生图同样不会。中转网关要走这条路径，协议留在 OpenAI，只改 Endpoint 和 Model。

### 5.1 发送前的三道闸

按顺序，命中就改状态栏并返回，不创建 `UnityWebRequest`：

1. `!ModelSettings.IsReady(ModelKind.Image)` → 「请先在「生图配置」里保存」。文案与功能设计第 7 节一致。
2. `Load(ModelKind.Image).Protocol != ModelProtocol.OpenAI` → 「生图配置的协议不会改变这条请求的路径和鉴权，风格参考生图只支持 OpenAI 兼容协议。中转网关请把协议留在 OpenAI，只改 Endpoint。」
3. `stylePng == null` → 按钮已灰，这里是防御。

### 5.2 报文

```
POST {endpoint}/v1/images/edits
Authorization: Bearer {apiKey}
Content-Type: multipart/form-data; boundary=...
```

`endpoint` 先 `TrimEnd('/')`。multipart 五个 part：

| name | 内容 |
|---|---|
| `model` | 配置里的 model |
| `prompt` | 第 6 节的文本 |
| `size` | `{imageWidth}x{imageHeight}`，锁死输出尺寸与布局原图一致。宽或高为 0 时不传 |
| `image` | 布局原图 png，文件名 `{imageName}.png` |
| `image` | 风格参考图 png，文件名 `style.png` |

两个 part 都叫 `image`，这是 OpenAI edits 接口接受多图的形式。不传 `response_format`——默认就是 `b64_json`。不使用 `/v1/images/generations`：那个接口没有 image 字段，两张参考图塞不进去。

超时 120 秒，与 `ImageGenerateWindow.cs:85` 一致。

### 5.3 自己的泵

窗口字段 `UnityWebRequest request` 与 `bool busy`。发送时：

- 若 `request` 非空，先中止它（防止重复点）。
- `request.SendWebRequest()`。
- `EditorApplication.update += Tick`。
- 订阅 `AssemblyReloadEvents.beforeAssemblyReload` 与 `EditorApplication.playModeStateChanged`。

`Tick` 只看自己的 `request.isDone`。完成时解绑 `update`，进入结果处理。`OnDisable`、域重载、`ExitingEditMode` 走同一个 `Cancel()`：解绑三个回调、`Abort()`、`Dispose()`、`busy = false`。中止不写入 `png`，不留半张图。

这是 `EditorHttpPump` 的单请求缩小版，作用域从进程级收成窗口级。不要把它抽成第二个全局泵——两个全局泵仍会在「谁中止谁」上互相踩。

### 5.4 结果

成功判定照抄 `OnGenerated`（`ImageGenerateWindow.cs:96-112`）：

- `result != Success`：状态栏 `"生图失败: " + responseCode + " " + error`，`png` 不动。
- 正文找不到 `b64_json`：状态栏「响应里没有图片数据」，`png` 不动。
- base64 或 `LoadImage` 抛错：状态栏带上异常消息，`png` 不动。

只有三段都过，才替换 `png` 与 `preview`。替换前 `Destroy` 旧的预览纹理。响应解析抽成静态方法 `StyleImageResponse.TryReadPng(string json, out byte[] png)`，内部复用与 `ReadData` 相同的标记查找，测试喂字符串即可。

密钥不进日志。不调用 `EditorHttpPump` 的日志（那份日志会打请求头）。本窗口不打印请求正文——正文是整图字节。

## 6. 提示词

提示词由 `StylePrompt.Build(StyleSnapshot snapshot, string note)` 纯函数生成，三段固定，补充说明只追加。

```
按三张输入重绘这张 UI，输出一张图。

布局原图（第一张图）决定每个组件的位置、大小和外形。
每个组件都画在清单给出的像素框内。
不要增删组件，不要对调左右，不要改行列。

风格参考图（第二张图）只提供配色、材质、描边和光影。
不要抄它的布局，不要抄它上面的文字。

组件清单的文案必须原样出现，一个字不改。
坐标是像素，原点在左上，相对整图。

组件清单：
- {name}｜{displayNameZh}｜「{text}」｜x,y,w,h
  「{text}」必须原样绘制，不得翻译、不得改写。
- ...

补充说明：{note}
```

`note` 为空则不输出「补充说明」段。文案为空的节点第三段写「（无文案）」，不写空书名号。节点顺序与树上数组顺序一致，不重新排序。

三段职责写在补充说明之前。补充说明再长也不能换位置——模型读到的硬约束始终在前。

## 7. 文件

新增都在 `Assets/Editor/UIRecognize/`，与现有工具同一程序集。

| 文件 | 职责 |
|---|---|
| `StyleSnapshot.cs` | 快照捕获与像素换算纯函数。不引用 `EditorWindow` |
| `StylePrompt.cs` | 提示词拼装纯函数 |
| `StyleImageRequest.cs` | multipart 组装与 `/v1/images/edits` 的 `UnityWebRequest` 构造。不发送 |
| `StyleImageResponse.cs` | 从响应正文取出 `b64_json` 并解码为 png 字节 |
| `StyleReferenceWindow.cs` | 窗口、自有泵、预览、保存 |
| `Tests/StyleReferenceTests.cs` | 第 8 节的纯逻辑测试 |

修改：

| 文件 | 改动 |
|---|---|
| `UIRecognizeWindow.cs` | `DrawToolbar` 增加「参考图」按钮与可点条件 |
| `Assets/Editor/UIRecognize/CLAUDE.md` | 成员清单加上面六个文件，并改写窗口那一行的工具栏描述 |

`ImageGenerateWindow.cs`、`ModelSettingsWindow.cs`、`EditorHttpPump.cs`、`IVisionProvider.cs` 不改。`.uirecognize` 的读写不改。

每个新 `.cs` 带 L3 头，`[PROTOCOL]` 行照写。

## 8. 保存

「保存为 PNG」用 `EditorUtility.SaveFilePanel`：

- 标题：「保存生成图」。
- 默认目录：快照的 `imageDirectory`。该目录不在本机时退回工程 `Assets/` 的绝对路径。
- 默认文件名：`{imageName}_styled.png`。
- 扩展名：`png`。

用户取消则什么都不写。写入用 `File.WriteAllBytes`。路径位于工程 `Assets/` 下才 `AssetDatabase.ImportAsset`；工程外不导入。

保存不修改 `png` 字段。用户之后改参考图再生成，只换预览里的字节；磁盘上的文件要再点一次保存才变。

不写原图路径，不写 `.uirecognize`，不写 EditorPrefs。

## 9. 测试

`Tests/StyleReferenceTests.cs`，EditMode，不发网络。

| 用例 | 断言 |
|---|---|
| 快照过滤 | 根与 `isTemplate` 不在清单；`isInnerLabel` 在；`isUnknown` 在 |
| 像素换算 | `(0.5, 0.25, 0.1, 0.2)` 在 1000×800 上得到 `(500, 200, 100, 160)`；宽高至少为 1 |
| 提示词 | 含节点原文案、含「不要抄它上面的文字」、补充说明在三段之后；空说明不出现该段 |
| multipart | 正文含布局 png 魔数与参考图魔数各一次，含两段 `name="image"`，含 model 与 prompt |
| 协议闸 | 非 OpenAI 的 `ProviderConfig` 被拒绝，不产生请求 |
| 失败不覆盖 | `TryReadPng` 对无 `b64_json` 的正文返回 false；调用方保留上一次字节 |

multipart 与协议闸测的是 `StyleImageRequest.Build` 的返回值（URL、header、body 字节），不断言真实响应。

## 10. 与功能设计验收的对应

| 功能设计 | 本文 |
|---|---|
| §2 按钮位置、宽 60、可点条件 | §2 |
| §3.1 打开时拷走、之后断开 | §3 |
| §3.2 参考图只活在窗口内存 | §4 |
| §4 三样输入的职责、补充说明不能覆盖 | §6 |
| §5 生成中不可重入、关窗中止、另存 png | §5.3、§8 |
| §6 不调用文字生图窗口、共用生图配置 | §1、§5.1 |
| §7 失败表 | §5.1、§5.4 |
| §8 验收 4：原图与 `.uirecognize` 修改时间不变 | §8 不写这两个路径 |
| §9 明确不做 | §1 禁令与 §7 的「不改」清单 |

## 11. 明确不做

- 不回写识图窗口的标注树。生成图如需回到识别，走「写回识别界面」：新 png 落在原图同目录，识图窗口换图并清空框，原图文件不改。
- 不对生成图再识别。
- 不在本窗口编辑框、树、文案。
- 不多张参考图，不局部重绘，不画布缩放。
- 不把参考图或生成图写入 `.uirecognize`。
- 不把 API Key 写入工程或项目文件。
- 不改 `ImageGenerateWindow` 的请求路径与报文。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
