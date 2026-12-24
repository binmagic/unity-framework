# 识图生成 UI 组件 技术实现文档

> 对应功能设计：[cowart-recognize-ui-functional-design.md](./cowart-recognize-ui-functional-design.md)
> 参考实现：[UI 原型组件面板 技术实现文档](./cowart-ui-prototype-components-technical-design.md)（stencil schema / 窗口 Frame）、[Cowart 程序设计](./cowart-program-design.md)（tool 契约、错误码）、[迁移进度](./cowart-migration-status.md)（参考图必须内联、tool 不调模型的既有边界）
> 状态：**设计草案**，尚未开发。功能范围以功能设计为准；实现方式以本文为准。
> 涉及文件：见第 11 节。

## 0. 已探明的现有代码约束

- **生成在 REST，读写在 tool，本功能打破这条默认分工。** `CLAUDE.md` §11.1 / migration-status 写明：新的生成能力加在 `router.ts` 的 POST 路由，tool 只做读写画布、不调模型。功能设计 §0 / §2.3 / §6 明确要求聊天触发、专用工具一次完成识别和落盘、Agent 不改 snapshot。因此本功能是**有意的例外**：`cowart_recognize_ui` 会调视觉模型并写 snapshot。REST 路由作为同一套领域函数的薄封装保留（给后续选区按钮 / 方案 C），首版没有画布 UI 入口去调它。
- **DSH 没有浏览器 → Agent 回调桥。** 客户端拿不到 `sendFollowUpMessage`。聊天路径只能是：Harness Agent 调 tool → 服务端读写磁盘上的 snapshot。画布要看见结果，必须另做刷新（见 §1 的「画布刷新」决策）。现有生成闭环是浏览器自己 POST `/generate-*` 再 `applyGenerationResult`；本功能没有这条浏览器发起的往返。
- **选区是独立文件，250ms 节流写入。** `selection-state.json` 与 snapshot 分开。`cowart_get_selection` / 本工具都读这份文件，不是编辑器内存。用户刚点选、尚未 debounce 落盘时，工具可能读到旧选区——功能设计按「已持久化选区」验收，实现上工具描述要写清「请稍等选区保存后再调」，并在选区为空或不匹配时失败，不要回退去猜「画布上最大的那张图」。
- **`llm` / `attachments` 不能写 `ctx.llm`。** 继续 `ctx.reflect.get('llm' | 'attachments', true)`。视觉模型走现有 `generateText({ referenceImages })`：参考图经 `attachments.saveImage` 变成 content block，**禁止**把 `/api/cowart/asset?...` 相对 URL 发给模型（migration-status #4，静默失败）。
- **`assertImageSupport` 已存在。** 有参考图时若 `resolveModelInfo.modalities` 不含 `image`，抛 `MODEL_IMAGE_UNSUPPORTED`。本功能必带一张图，必须走这条校验，避免文本模型凭 prompt 瞎编组件列表。
- **旁置几何已有，但 `insertImageBesideShape` 不够用。** `BESIDE_MARGIN = 40` 写在 `cowart-service.ts` 内部；`domain/placement.ts` 的 `choosePlacement` / `pageBoundsForShape` / `chooseIndex` 能处理嵌套 Frame 里的原图（累加祖先坐标）和避让。当前 `insertImageBesideShape` 只用 `anchor.x + w + 40`，原图若在某个 Frame 内会算错页坐标。本功能结果 Frame 必须落在**当前页**（功能设计 §2.2：不写进原图所在 Frame），要用 `pageBoundsForShape` + `choosePlacement({ placement: 'right' })`。
- **服务端不能跑 tldraw store。** `createTLStore()` 在纯 Node 会挂起（`CLAUDE.md` §6.1）。识别结果必须由服务端直接写 snapshot JSON：`type: 'frame'` + `type: 'cowart-ui-stencil'`。浏览器权威校验仍是 `canvasSnapshot.js` 的 `migrateSnapshot`；服务端 `classifySnapshotWarnings` 只诊断，不得因不认识新记录把 snapshot 置空。
- **窗口 Frame 的身份是 `type: 'frame'` + `meta.cowartUiWindow`，不是 stencil。** 见 `createUiStencilShape`：`createsFrame` 时写 `props.name` / `props.color`，没有 `variant`。结果容器照抄这一份，另加本功能自己的 meta（见 §3）。
- **`cowart-ui-stencil` 的 `variant` 是封闭枚举。** `T.literalEnum(...UI_STENCIL_VARIANT_IDS)`，未知 id 会在浏览器校验时进 `skippedRecords`，刷新后形状消失。因此未知元素**不能**写一个假 variant；必须用 `geo` 矩形 + meta 标记（见 §1）。
- **43 个 id 目前只活在客户端 `src/client/uiStencils.js`。** 服务端不能 import 客户端模块（构建是分开的，client 打进 `lib/client.js`）。类型表必须抽一份前后端都能用的纯数据模块。
- **`scripts/build.mjs` 的后端 `entryPoints` 是显式列表。** 新增 `src/llm/*`、`src/domain/*` 顶层 `.ts` 必须登记，否则 build 成功、运行时缺文件。`domain/placement.ts` 现在只有测试在用、未进 entryPoints；本功能一旦从 `cowart-service.ts` import 它，就必须加上。
- **tool 返回值不得含绝对路径、API key、原图二进制。** 现有 `cowart_insert_image` 仍把 `assetPath` 传出去，是历史债。本工具的摘要 JSON 只含 shape id、计数、类型名。
- **`CowartApp.jsx` 不走 `tsc`。** 刷新逻辑加在这个文件后，必须人工 grep 旧名字；不要为这个功能先做大拆分。
- **工具栏 `maxItems={11}`。** 功能设计禁止新入口。技术实现不得给 `CowartToolbar` / 选区工具条加按钮。

## 1. 关键架构决策

| 决策点 | 选择 | 否决项 | 理由 |
|---|---|---|---|
| 谁调模型 | `cowart_recognize_ui` 内部调 `generateText`（`ctx.llm` + 参考图附件） | Agent 自己看图改 snapshot；只走 REST、聊天靠浏览器面板 | 功能设计方案 B。类型白名单 / 贴原图坐标 / 空结果失败必须由工具强制 |
| REST 是否存在 | 同步加 `POST /api/cowart/recognize-ui`，与 tool 共用同一个领域函数 | 只做 tool、没有 HTTP | 现有生成都有 REST；后续方案 C（选区按钮）和测试都需要同一条路径。首版画布不调它 |
| 视觉模型 | 复用 `generateText` + `referenceImages`，system prompt 要求只输出 JSON | 新开图片生成通道；独立 OCR/检测模型；让 Agent 自由发挥 | 图片生成通道产出的是图不是结构。检测模型是新依赖。JSON 才能在工具侧校验 |
| 模型输出形态 | 纯 JSON 数组（可带 markdown 围栏，服务端剥离） | 让模型直接吐 tldraw snapshot | snapshot 字段多、易写坏 type；JSON 元素列表短，校验和映射都在我们这边 |
| 未知元素的 shape | `type: 'geo'`，`props.geo = 'rectangle'`，`meta.cowartUiUnknown = true`，`props.label` / 可见文字为 `未知: {名}` | 新 stencil variant；`cowart-ui-stencil` + 非法 variant；普通 `text` | 非法 variant 会被 snapshot 校验丢掉。新 variant 等于扩展组件库，功能设计禁止。`geo` 已在默认 shapeUtils 里，刷新不会丢 |
| 结果容器 | `type: 'frame'` + `meta.cowartUiWindow`（与面板「窗口」相同）+ `meta.cowartRecognizedUi = true` | 新 Frame-like type；结果是页级散落 stencil | 风格化出图和收编都认窗口 Frame。识别来源标记用额外 meta，不另起 type |
| 落盘函数 | `CowartService.insertRecognizedUi({ pageId, anchorShapeId, elements })`：一次 `loadCanvas` → 改 store → 一次 `saveCanvas` | 循环调 `insertImage` 一类原语；让 Agent 多次 `save_canvas_state` | 原子写。失败则整次不落盘。旁置 + 子节点必须同一事务 |
| 旁置几何 | `pageBoundsForShape` 取原图**页坐标**，`choosePlacement({ placement: 'right', margin: 40 })`，结果 Frame 的 `parentId = pageId` | 照抄 `insertImageBesideShape` 的 `anchor.x + w + 40` | 原图在嵌套 Frame 里时本地 x 不是页坐标；功能设计要求结果不进原图所在 Frame |
| 画布刷新 | 客户端对 `GET /api/cowart/canvas` 做轻量轮询（约 2s）：`snapshot` 的 JSON 指纹变化则 `applyRemoteCanvasSnapshot` | 只靠用户手动刷新；SSE/`canvas-events`；让 Agent 再调一个「通知前端」tool | 现有 `canvas-events` 不存在（migration-status #3）。没有浏览器→Agent 桥。轮询与已有 `/api/cowart/open` 1500ms 轮询同构。`mergeRemoteChanges` 避免本地 listener 把识别前的 snapshot 写回 |
| 选区读取 | 只信 `selection-state.json` 的恰好 1 个 id | 扫描 snapshot 找「最大的 image」；让 Agent 传 `shapeId` | 功能设计：目标图不由 Agent 传路径。猜图会误伤。Agent 传 id 会传错 |
| 类型表 | 抽出 `src/shared/ui-stencil-catalog.ts`（纯数据，无 DOM / 无 tldraw），客户端 `uiStencils.js` 改为 re-export 或从这份表构建面板定义 | 服务端手抄 43 个 id；让 client bundle 被 Node import | 手抄会漂。client 模块不能进后端 entryPoints |
| 组件文字 | 可编辑 variant 写入 `props.text`；不可编辑忽略；未知写入 geo 的 `props.label`（若当前 tldraw geo 用 richText，则写等价的纯文本字段，见 §5.3） | 给 stencil 加新 prop；用便签 | 不改 schema |
| 工具是否调模型 | **是，本功能例外** | 把识别放到 router、tool 只转发 HTTP | tool 转发 HTTP 还要处理本机 origin、超时和错误映射，多一层失败点。领域函数放 service/llm，tool 和 router 都调它 |

## 2. 总体方案

```
用户选中画布图片
  → 250ms 后 selection-state.json 更新
  → 聊天：「识别图中的 ui 组件」
  → Agent: cowart_get_selection → cowart_recognize_ui({ pageId })

cowart_recognize_ui / POST /recognize-ui
  → 读 selection-state，校验恰好 1 张普通 image
  → 从 snapshot 解析 asset 文件名，readPageAssetBytes
  → generateText(system=识别 JSON prompt, referenceImages=[该图])
  → 剥离围栏、parse JSON、映射 43 种 / 未知、过滤噪声、最多 80 条
  → 空列表 → CowartError(UI_RECOGNITION_EMPTY)，不写盘
  → insertRecognizedUi：右侧新建窗口 Frame，子节点为 stencil 或 geo 占位
  → 返回摘要 JSON（无路径、无图）

打开中的画布
  → 2s 轮询 GET /canvas，指纹变化则 applyRemoteCanvasSnapshot
  → 选中新 Frame（若摘要带 frameId，轮询合并后 editor.select(frameId)）
```

Agent 只负责意图识别和转述摘要。约束全部在领域函数里。

## 3. 数据模型

### 3.1 模型输出（校验前）

```ts
interface RecognizedUiElementDraft {
  type?: string            // 期望 ui-button 等；也可能是「底部抽屉」或 Button
  x: number                // 相对原图 0–1
  y: number
  w: number
  h: number
  text?: string
}
```

模型被要求输出：

```json
{ "elements": [ { "type": "ui-button", "x": 0.1, "y": 0.2, "w": 0.3, "h": 0.08, "text": "登录" } ] }
```

允许外层 markdown 围栏。不允许输出 snapshot。

### 3.2 工具侧归一后

```ts
type MappedUiElement = {
  kind: 'mapped'
  variant: string          // UI_STENCIL_VARIANT_IDS 之一，且不是 ui-window（结果 Frame 已经代表这一屏）
  x: number                // clamp 到 [0,1]
  y: number
  w: number
  h: number
  text: string             // 可编辑 variant 才保留；否则 ''
}

type UnknownUiElement = {
  kind: 'unknown'
  guessedName: string      // 已去掉换行，最长 20 字；空则 ''
  x: number
  y: number
  w: number
  h: number
}

type RecognizedUiElement = MappedUiElement | UnknownUiElement
```

`ui-window` / `ui-device-frame` 仅当框明显小于整图（面积 < 0.9）时才保留为 mapped；否则丢弃，避免双重画框（功能设计 §4.2.2）。

### 3.3 画布记录

**结果 Frame**

```
{
  id: 'shape:<uuid>',
  typeName: 'shape',
  type: 'frame',
  parentId: pageId,                 // 永远是页，不是原图的 parent
  x, y,                             // 页坐标，choosePlacement 的结果
  rotation: 0,
  index: chooseIndex(store, pageId),
  props: { w, h, name: '识别结果', color: 'grey' },
  meta: {
    cowartUiWindow: true,
    cowartUiWindowVersion: 1,
    cowartRecognizedUi: true,
    cowartRecognizedFromShapeId: anchorShapeId
  }
}
```

宽高：与原图宽高比相同；短边对齐原图页高度；若长边 > 1600，按比例缩小到长边 1600（功能设计「避免撑爆视口」）。

**匹配组件**

```
{
  type: 'cowart-ui-stencil',
  parentId: frameId,
  x: round(el.x * frameW),          // Frame 本地坐标
  y: round(el.y * frameH),
  props: {
    w: round(el.w * frameW),
    h: round(el.h * frameH),
    variant: el.variant,
    text: el.text || catalog.defaultText,
    color: 'grey',
    fill: 'semi'
  },
  meta: { cowartRecognizedUi: true }
}
```

裁切：先乘再 clamp 到 `[0, frameW] × [0, frameH]`；裁完后 w 或 h ≤ 0，或短边 < 8，丢弃（功能设计 §4.3 / §4.5）。

**未知占位**

```
{
  type: 'geo',
  parentId: frameId,
  x, y,
  props: {
    geo: 'rectangle',
    w, h,
    color: 'grey',
    fill: 'semi',
    dash: 'dashed',
    label: guessedName ? `未知: ${guessedName}` : '未知'
    // 若当前 tldraw 5 geo 实际字段是 richText 而不是 label，
    // 用项目里便签/geo 已有的纯文本写入方式，禁止新 schema
  },
  meta: { cowartUiUnknown: true, cowartRecognizedUi: true, cowartUnknownTypeName: guessedName }
}
```

风格化出图（尚未实现）统计「Frame 内 UI 组件」时：**只数 `type === 'cowart-ui-stencil'`**，不数 `cowartUiUnknown`。与功能设计 §3.2 / 验收 13 一致。

### 3.4 工具输入 / 输出

```ts
interface RecognizeUiToolInput {
  pageId: string
  note?: string            // 用户补充说明，最长 500 字；不能用来要求新组件种类
}

interface RecognizeUiToolOutput {
  pageId: string
  frameId: string
  anchorShapeId: string
  mappedCount: number
  mappedByType: Record<string, number>   // key 为 variant id
  unknownCount: number
  unknownNames: string[]
  truncated: boolean
  message: string          // 给 Agent 原样转述的中文摘要，见功能设计 §3.3
}
```

`message` 由服务端格式化，避免 Agent 改数字。例如：

```
已根据当前图片生成线框，放在原图右侧。
识别到 12 个组件：导航 1、输入框 3、按钮 4、列表项 2、头像 1、开关 1。
未匹配（灰色占位）2 个：底部抽屉、分段控制器。
```

类型汇总用中文名（catalog 的 `nameZh`），按数量降序。无未知项时第三行改为「全部映射到现有组件」。`truncated === true` 时追加「组件数量已截断至 80 个。」

## 4. 处理流水线

领域入口（tool 与 REST 共用）：

```ts
recognizeUiFromSelection(input: {
  service: CowartService
  llm: LlmLike | undefined
  attachments: AttachmentsLike | undefined
  textModel?: TextModelConfig
  pageId: string
  note?: string
}): Promise<RecognizeUiToolOutput>
```

步骤必须按这个顺序。任一步抛 `CowartError` 则不 `saveCanvas`。

1. **校验 pageId**（`validatePageId` / `assertPageId`）。
2. **读选区** `getSelection(pageId)`。
   - `selectedShapeIds` 不是恰好 1 个 → `INVALID_RECOGNIZE_UI_REQUEST`，details 带 `reason: 'empty' | 'multiple'`。
3. **读 snapshot，取该 id**。
   - 不存在 → `SHAPE_NOT_FOUND`。
   - `typeName !== 'shape'` 或 `type !== 'image'` → `INVALID_RECOGNIZE_UI_REQUEST`（`reason: 'not-image'`）。
   - `meta.cowartAiImageHolder | cowartAiDraftHolder | cowartAiSlides` → 同 code（`reason: 'ai-holder'`）。
4. **解析资源文件名** 从 `store[shape.props.assetId].props.src` 或 `props.name`。只接受 png/jpeg/webp/gif（`mimeForAsset` + 现有 `ATTACHABLE_IMAGE_MIMES`）。失败 → `INVALID_FILE_NAME` 或 `ASSET_NOT_FOUND`。
5. **读字节** `readPageAssetBytes`。作为 `referenceImages: [{ data, mediaType, name }]`。
6. **调模型** `generateText({ system: RECOGNIZE_UI_SYSTEM_PROMPT, prompt: userPrompt(note), referenceImages })`。
   - 无 llm → `LLM_UNAVAILABLE`。
   - 模型不识图 → `MODEL_IMAGE_UNSUPPORTED`。
   - 空文本 / 截断 / 上游错误 → `LLM_GENERATION_FAILED`。
7. **解析** `extractRecognizedUiElements(raw)`：剥围栏、`JSON.parse`、校验 `elements` 数组。不是 JSON → `LLM_GENERATION_FAILED`（不要用空结果码，以免和「图里没 UI」混淆）。
8. **映射与过滤** `normalizeRecognizedUiElements(elements, catalog)`：
   - 缺省/非有限数字的框丢弃。
   - `w,h` clamp；面积 `< 0.001` 丢弃。
   - `type` 经别名表归一到 id；失败 → unknown（`guessedName = 原始 type`，去掉 `ui-` 前缀和过长内容）。
   - `ui-window` / `ui-device-frame` 且面积 ≥ 0.9 → 丢弃。
   - 按面积降序，截到 80，`truncated` 标记。
9. **空列表** → `UI_RECOGNITION_EMPTY`。匹配和未知都没有才算空。
10. **落盘** `insertRecognizedUi`。返回摘要。

`note` 只进 user prompt 的「用户补充」段，并加一句硬约束：「补充说明不能要求生成组件库以外的新种类；做不到的标为未知。」

## 5. 与现有系统对接

### 5.1 Tool

抄 `tools.ts` 现有单行 `defineTool`：

- `name: 'cowart_recognize_ui'`
- `parameters: { pageId: { type: 'string', required: true }, note: { type: 'string' } }`
- `output: textOutput`，`execute` 里 `JSON.stringify(await recognizeUiFromSelection(...))`
- **description**（给 Agent 看，必须写清，这是聊天路径能走通的前提）：

  > Recognize UI components in the currently selected Cowart canvas image and place an editable wireframe frame to its right. Call only when the user wants to extract UI from a screenshot/mock already on the canvas. The target image is the page's persisted selection — do not pass a shape id or URL. Selection must be exactly one ordinary image (not an AI holder, HTML, Slides, or multiple shapes). On success, tell the user the returned `message` verbatim. On error, translate `code` into the user-facing hint; do not invent canvas shapes with `cowart_save_canvas_state`.

`createCowartTools` 需要 `getLlm` / `getAttachments` / `textModel`，与 router 同一套惰性读取。现在 tools 只拿 `service`——本功能要把这三个从 `cowart-plugin.ts` 传进 `createCowartTools`。`inject` 仍然只有 `tools` + `webServer`。

### 5.2 Router

```
POST /api/cowart/recognize-ui?pageId=
body: { note?: string }
```

成功：`sendJson(200, { ...output, snapshot })`。失败：外层 `sendError`。`pageId` 只从 query 取，与其他路由一致。

首版 `CowartApp.jsx` **不调用**这条 REST。它存在是为了：1) 与 tool 共用测试夹具；2) 方案 C 以后能接选区按钮。不要在工具栏或选区工具条加入口。

### 5.3 未知占位的 geo 字段

实现前在 `CowartApp.jsx` 里搜现有 `type: 'geo'` 的创建（图形工具产出）。tldraw 5.1 的 geo 可能用 `richText` 而不是 `label`。以**当前仓库实际写入字段**为准，写进 `insertRecognizedUi` 的测试快照。不要同时写两套字段「以防万一」。

双击未知占位：走 tldraw geo 默认编辑即可。不要给它接 stencil 的 textarea。

### 5.4 从 image shape 解析文件名

snapshot 里 image 的资产通常是：

```
shape.props.assetId → asset.props.src = '/page-assets/<pageName>/<fileName>'
```

或 `asset.props.name`。解析规则：

1. 有 `src`：取最后一段 path，`safeFileName`。
2. 否则用 `name`。
3. 两者都没有 → `ASSET_NOT_FOUND`。
4. 不要用 `src` 当 HTTP 去拉；只读本地 `assets/`。

### 5.5 画布刷新

在 `CowartApp.jsx` 的 `handleMount`（已有 snapshot / 选区 / 相机监听的地方）加：

- 每 2s `GET /api/cowart/canvas?pageId=`。
- 用稳定序列化后的 hash（或 `JSON.stringify(snapshot.store)` 的简单指纹）和上次比较。
- 有变化：`applyRemoteCanvasSnapshot(editor, snapshot)`。这会走 `mergeRemoteChanges`，本地 `store.listen({ source: 'user' })` 不会把旧稿写回。
- 若新 snapshot 含 `meta.cowartRecognizedUi && meta.cowartRecognizedFromShapeId` 的 Frame，且本地还没有这个 id，合并后 `editor.select(frameId)`。
- 组件卸载 / 关面板时清 interval。
- **不要**在识别过程中禁编辑。指纹相同则不 merge，避免打断拖拽。
- 轮询失败静默（已有 `/open` 轮询也是 `catch {}`），不要 toast 刷屏。

这是聊天路径能「画布上出现结果」的必要补丁，不是可选增强。没有它，用户只能关掉面板再打开才能看见 tool 写的 Frame。

### 5.6 Prompt

新增 `src/llm/prompts.ts` 的 `RECOGNIZE_UI_SYSTEM_PROMPT`：

- 只输出 JSON，不要解释、不要围栏（围栏仍由 extract 兼容）。
- 列出全部 43 个 id + 中英文名，要求 `type` 尽量用 id。
- 坐标系、面积过小丢弃、不要把整屏再包 `ui-window` / `ui-device-frame`、列表按行拆 `ui-list-item`、图标按钮仍是 `ui-button`/`ui-fab`。
- 对不上的 `type` 用简短中文名，仍输出框。
- 非界面图输出 `{ "elements": [] }`。
- 用户补充说明（若有）不能突破白名单。

catalog 变化时 prompt 里的清单必须一起变——prompt 从 catalog 生成，不要手抄第二份。

### 5.7 别名归一

小表，放 catalog 旁，例如：

```
button / 按钮 / 主按钮 → ui-button
input / 输入框 / text field → ui-input
toggle / switch / 开关 → ui-switch
nav / navbar / 顶栏 / 导航栏 → ui-navbar
...
```

只覆盖明显同义词。不确定的（分段控制器、bottom sheet）→ unknown，**禁止**近邻猜测。

### 5.8 错误码

优先复用：`INVALID_PAGE_ID`、`SHAPE_NOT_FOUND`、`ASSET_NOT_FOUND`、`INVALID_FILE_NAME`、`LLM_UNAVAILABLE`、`MODEL_IMAGE_UNSUPPORTED`、`LLM_GENERATION_FAILED`。

新增（语义确实不同）：

| Code | 何时 | Agent / 用户文案 |
|---|---|---|
| `INVALID_RECOGNIZE_UI_REQUEST` | 选区空 / 多选 / 非图片 / AI 占位框 | 按 `details.reason` 映射功能设计 §3.1 五句 |
| `UI_RECOGNITION_EMPTY` | 过滤后 0 条 | 没有识别到可用的界面组件，换一张更清楚的界面截图再试 |

`cowartClient.js` 的 `GENERATION_ERROR_MESSAGES` 补上这两码（即使首版 REST 不从画布调用，描述函数应覆盖，避免以后方案 C 漏文案）。Agent 主要靠 tool 抛错的 `message` 字段；`CowartError` 构造时就把用户可读中文放进 `message`，不要只给英文 code。

## 6. 文件拆分与职责

| 文件 | 职责 | 谁 import |
|---|---|---|
| `src/shared/ui-stencil-catalog.ts` | 43 个 id、中英文名、默认宽高/文案、是否可编辑、是否 createsFrame、别名表、`normalizeStencilType(raw)` | 后端识别、prompt 生成、客户端 `uiStencils.js`、测试 |
| `src/client/uiStencils.js` | 改为基于 catalog 生成面板定义（category / unlocked / createsFrame）。不要维护第二份 id 列表 | 现有面板 / ShapeUtil |
| `src/llm/prompts.ts` | `recognizeUiSystemPrompt()` 从 catalog 拼清单 | `recognize-ui.ts` |
| `src/llm/extract.ts` | `extractRecognizedUiJson(raw)`：剥围栏、parse、校验数组 | 识别流水线 |
| `src/llm/recognize-ui.ts` | `recognizeUiFromSelection`：选区校验、读图、调模型、normalize、调 service | tools.ts、router.ts |
| `src/cowart-service.ts` | `insertRecognizedUi`：旁置 Frame + 子节点，一次原子写 | recognize-ui.ts |
| `src/domain/placement.ts` | 已有 `choosePlacement` / `pageBoundsForShape`；service 改用它。**补进 `scripts/build.mjs` entryPoints** | cowart-service.ts（本功能首次运行时引用） |
| `src/tools.ts` | `cowart_recognize_ui`；`createCowartTools` 增加 llm/attachments/textModel | cowart-plugin.ts |
| `src/cowart-plugin.ts` | 把 `getLlm` / `getAttachments` / `textModel` 传给 tools，与 router 相同 | 已有装配 |
| `src/api/router.ts` | `POST /recognize-ui` | 已有 handler |
| `src/shared/contracts.ts` | `RecognizeUiRequest` / 输出类型 | tool / router / 测试 |
| `src/client/CowartApp.jsx` | `handleMount` 里 canvas 轮询 + 识别结果自动选中。不加工具栏按钮 | 已有装配 |
| `src/client/cowartClient.js` | `GENERATION_ERROR_MESSAGES` 两码 | 已有错误映射 |
| `scripts/build.mjs` | entryPoints 增加 `recognize-ui.ts`、`ui-stencil-catalog.ts`、`domain/placement.ts`（若尚未列出） | 构建 |

测试文件与被测文件同目录：`recognize-ui.test.ts`、`extract` 增补、`cowart-service` 增补、`router.test.ts` 增补、`tools.test.ts` 增补、`ui-stencil-catalog.test.ts`（与现有 `uiStencils.test.ts` 的 id 清单对齐，防止双源漂移）。

## 7. 核心难点

### 7.1 选区延迟

选区 250ms 才落盘。Agent 若在用户点选后立刻调工具，会读到空/旧选区。缓解：

- 工具失败文案明确「请先在画布上选中一张图片，稍等片刻再试」。
- 工具 description 要求 Agent：若 `cowart_get_selection` 为空，先告诉用户选图，不要马上 `recognize_ui`。
- 不在服务端 sleep 重试——那会让聊天卡住，且说不清等的是哪一次选区。

### 7.2 模型输出不稳定

只接受 JSON。parse 失败算生成失败（可重试），不算「图里没 UI」。坐标必须是 0–1；若模型给出像素且值 > 1，当作像素并除以 1000 是禁止的（会把真·归一化框和像素框搞混）。>1 的值 clamp 到 1 后若面积仍合理则保留，否则丢弃。

### 7.3 服务端写 stencil 与浏览器校验

写入字段必须和 `CowartUiStencilShapeUtil.static.props` 一致：`w,h,variant,text,color,fill`。缺 `fill` 或 `variant` 不在枚举里，刷新后形状进 `skippedRecords`。测试用一份「最小合法 stencil 记录」常量，service 测试断言写入的 keys 是它的超集。

### 7.4 原图在 Frame 内

`pageBoundsForShape` 累加祖先。结果 Frame 的 `parentId` 仍是 `pageId`，`x/y` 是页坐标。原图留在原地（可能仍在旧 Frame 里）。单测：锚点 `parentId = 某个 frame`，结果 Frame 的 `parentId === pageId`，且 `x >= 页坐标右缘 + 40`。

### 7.5 轮询与本地编辑打架

用户拖动时 snapshot 也在 500ms debounce 写盘。轮询读到的若只是自己刚保存的内容，指纹相同，不 merge。若识别结果在拖动中到达：`applyRemoteCanvasSnapshot` 会 put 新 Frame，不该 remove 用户正在拖的本地形状（远程 store 仍包含它）。`preserveLocalChanges` 保持默认 `false`——识别是服务端权威增量。若出现「拖动被弹回」，再收窄为只 put `cowartRecognizedUi` 的新 id；首版先用现有 merge，测试用「本地已有 A，远程多了 B」断言 A 还在。

### 7.6 catalog 双源

`uiStencils.test.ts` 已锁 43 个 id。抽出 catalog 后：客户端测试继续过；新增 catalog 测试断言与功能设计清单一致；`uiStencils.js` 的 `UI_STENCIL_VARIANT_IDS` 必须 `deepEqual` catalog。禁止再在 prompt 里手写 id 列表。

## 8. 测试设计

全部 `node:test`。变异：把关键断言改回 bug 代码必须变红。

**catalog**

- 43 个 id 不重复，与功能设计第 4.2 节一致。
- `normalizeStencilType('按钮') === 'ui-button'`；`normalizeStencilType('分段控制器')` 失败。

**extract / normalize**

- 剥 ```json 围栏。
- 面积 0.0005 的框丢弃；短边映射后 < 8 的在 service 层丢弃。
- 整图 `ui-device-frame`（w=h=1）丢弃；0.4×0.8 的手机外框保留。
- 81 个元素按面积截到 80，`truncated: true`。
- 非法 JSON → `LLM_GENERATION_FAILED`，不是 `UI_RECOGNITION_EMPTY`。
- 空数组 → 空列表，流水线再抛 `UI_RECOGNITION_EMPTY`。

**recognizeUiFromSelection（假 llm）**

- 选区空 / 2 个 id / geo / AI holder → 对应 code + `reason`，snapshot 文件内容不变。
- 选中 image 但 asset 缺失 → `ASSET_NOT_FOUND`。
- 假 llm 返回 2 个 mapped + 1 个 unknown → 成功；store 里原图仍在；新 Frame `parentId === pageId`；2 个 stencil 的 `parentId === frameId`；1 个 geo `meta.cowartUiUnknown`。
- 假 llm 返回 `{ elements: [] }` → `UI_RECOGNITION_EMPTY`，无新 shape。
- 参考图以 `attachments.saveImage` 收到的 bytes 为准，**不是** URL 字符串（变异：改成传 src 则红）。
- 无 image modality → `MODEL_IMAGE_UNSUPPORTED`。
- 输出 JSON 不含 `snapshotPath`、`/` 开头的绝对磁盘路径、asset 字节。

**insertRecognizedUi**

- 旁置：`frame.x === pageBounds.x + pageBounds.w + 40`（无障碍时）；原图仍在。
- 右侧已有形状时 `choosePlacement` 继续往右。
- 锚点在嵌套 Frame 内：结果仍在 page 级。
- 同一锚点调两次：两个 Frame，旧的还在。
- stencil `variant` 均在 catalog 内。
- 坐标：元素 `{x:0.1,y:0.2,w:0.3,h:0.1}` + frame 1000×500 → 子节点 `x=100,y=100,w=300,h=50`。
- 可编辑 variant 写入识别文字；`ui-switch` 的 text 为 `''`。
- 未知 `label` / 可见文字为 `未知: 底部抽屉`。

**router / tools**

- POST 缺选区 → 400 + `INVALID_RECOGNIZE_UI_REQUEST`。
- tool `execute` 返回的 string 可 JSON.parse，含 `message` 中文摘要。
- `tools.test.ts` 的名称清单加上 `cowart_recognize_ui`。

**插件装配**

- 现有 `cowart-plugin.test.ts` 的 fiber 测试仍然通过：recognize 路径用 `reflect.get`，不读 `ctx.llm`。可加一条：在假 llm 下打 POST `/recognize-ui` 不抛 inject 错误。

**不做**

- 不为 `CowartApp.jsx` 的轮询写 jsdom 测试。真机：选中图 → 直接调 tool（或 POST）→ 2s 内画布出现 Frame。写进实现后的点验清单，不阻塞单测门槛。

## 9. 验收对照（技术侧如何锁功能设计第 7 节）

| 功能验收 | 技术锁法 |
|---|---|
| 1 原图右侧新 Frame，原图不变 | service 单测：锚点仍在，Frame 在右侧 |
| 2 错误选区不落盘 | recognize 单测 + 文件前后 hash |
| 3 variant 只来自 43 种 | catalog 枚举 + 写入断言 |
| 4 种类能对上 | prompt 含清单；无法单测模型质量，用假 llm 固定种类 |
| 5 未知可见 | geo + meta 单测 |
| 6 位置贴原图 | 归一化乘 Frame 尺寸的精确断言 |
| 7 子节点关系 | `parentId` 断言 |
| 8 可编辑文字 | `props.text` 断言 |
| 9 摘要与形状一致 | `message` 由同一份 mapped/unknown 数组生成 |
| 10 全空失败 | `UI_RECOGNITION_EMPTY` |
| 11 连续两次两套 Frame | service 单测 |
| 12 失败画布不变 | 写盘前抛错 |
| 13 风格化只认 stencil | meta 约定；风格化实现时读这条 |
| 14 无新工具栏按钮 | 本功能不改 `CowartToolbar` 的 children 列表 |
| 15 无路径密钥 | 输出结构测试 |

## 10. 明确不做的事

- 不改 `DefaultToolbar`、不加选区「识别 UI」按钮（功能设计 §9 的方案 C）。
- 不把识别接到 `/generate-image` 或图片 provider。
- 不在 Node 里 `createTLStore` / `migrateSnapshot`。
- 不扩展 `UI_STENCIL_VARIANT_IDS`。
- 不把结果叠在原图上，不 `reparent` 原图。
- 不引入 prettier / eslint / zod / 新状态库。
- 不把 `uiStencils.js` 整文件搬进后端。
- 画布轮询不加进度环、不锁编辑器。
- tool 失败时不创建空 Frame。

## 11. 实现顺序（按风险，不是按文件）

1. 抽出 `ui-stencil-catalog.ts`，客户端改 re-export，现有 `uiStencils.test.ts` 全绿。登记 build entryPoints。
2. `extractRecognizedUiJson` + `normalizeRecognizedUiElements` 纯函数与测试。
3. `insertRecognizedUi` + 旁置 / 嵌套 / 未知 geo 测试。`placement.ts` 进 entryPoints。
4. `recognizeUiFromSelection` + 假 llm：选区校验、读图内联、空结果、摘要。
5. tool + router 接线；`createCowartTools` 传入 getLlm。fiber 测试确认无 inject 抛错。
6. prompt 从 catalog 生成。
7. `CowartApp.jsx` 轮询刷新 + 自动选中新 Frame。
8. 错误文案两码。四项门槛。真机：选图 → 聊天/直接 POST → 右侧出现线框。

## 12. 与功能设计的冲突处理

- 功能范围、交互、验收以功能设计为准。
- 「tool 是否调模型」以功能设计方案 B 为准，覆盖 `CLAUDE.md` §11.1 的默认分工；本文 §0 / §1 记录这是刻意例外。
- 未知占位的具体 tldraw type 功能设计只说「灰色矩形」，本文定为 `geo` rectangle，避免新 variant。
- 画布刷新功能设计没写实现，但验收 1 要求「聊天发出后画布出现 Frame」；没有浏览器桥的前提下轮询是必要补丁。
