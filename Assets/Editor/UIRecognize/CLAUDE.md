# UIRecognize/

> L2 | 父级: [../../CLAUDE.md](../../CLAUDE.md)

编辑器识图生成 UI。选中贴图，调用视觉模型，按 catalog 白名单生成 UGUI prefab 与 Lua Config/View/Ctrl，并登记两张窗口表。

## 成员清单

UiComponentKind.cs: 可挂载组件枚举，排除裸构建会崩的 Slider 与自定义 ScrollView
UiComponentResolver.cs: 枚举到 Type 的唯一映射，锁住 NewButton/NewTMPText 无命名空间
RecognizeUiError.cs: 错误码、异常与用户文案
UIRecognizeCatalog.cs: 白名单 ScriptableObject，别名归一与 Validate
UIRecognizeCatalogFactory.cs: 默认 18 条目录，菜单「创建识图组件目录」
RectTransformMapper.cs: 750×1350 根尺寸与左上锚点换算
UiElementNormalizer.cs: 草稿过滤、截断、节点命名
LuaIdentifier.cs: kebab 转 PascalCase 与字段名
UiPrefabPlan.cs: 节点计划、绑定计划
UiPrefabPlanner.cs: 识别结果到计划，按钮文案落到 Text 子节点
LuaScriptEmitter.cs: Config/View/Ctrl 文本，LF，文本组件用 UINewTMPText
RecognizeUiPaths.cs: prefab、Lua 目录与两张真表路径
RegistryPatcher.cs: 锚点注入与原字节还原，CRLF
UiPrefabBuilder.cs: 按计划写 prefab，销毁临时对象
GenerationManifest.cs: 产物清单与回滚顺序
GenerationTransaction.cs: 批处理落盘，失败先停批处理再回滚
GenerationSteps.cs: prefab、Lua、注册表三步
Provider/IVisionProvider.cs: 视觉模型适配缝
Provider/AnthropicProvider.cs: Anthropic messages 与 base64 图片块
Provider/EditorHttpPump.cs: EditorApplication.update 泵送，域重载中止
RecognizeUiPromptBuilder.cs: 规则段取自设置,类型清单从 catalog 遍历,两者拼成 system prompt
RecognizeUiResponseParser.cs: 剥围栏并解析 elements
RecognizeNode.cs: 标注节点,坐标始终相对原图;TrySetRect 是 x/y/w/h 唯一入口;isTemplate 标记 catalog 生成的结构节点
RecognizePromptSettings.cs: 识图规则段,存 EditorPrefs,可改可复位;类型清单不在此处
RecognizeTree.cs: 由包含关系建初始父子级,处理拖拽、成环拒绝、增加子节点和命中
RecognizeBoxDrag.cs: 左栏绿框边线命中与移动/缩放会话,不是 EditorWindow;属性区 Pos X/Y Width/Height 像素字段也在这里画
RecognizeProjectFile.cs: .uirecognize 项目文件读写,不含密钥
RecognizeProjectImporter.cs: 让 Project 双击 .uirecognize 打开标注窗口
Provider/VisionProviders.cs: 按协议选适配器,OpenAI 与 DeepSeek 共用 chat/completions,Gemini 走 generateContent;取文本时跳过带 thought 的 part,答案不在第一个 part 时仍能拿到
Tests/GeminiResponseTests.cs: Gemini 响应取文本,思考段在前时取后面的 JSON,无思考标记时取第一个 part
ModelSettingsWindow.cs: 聊天与生图两套模型配置,各自含协议、endpoint、model、Key;识图只读聊天
ImageGenerateWindow.cs: 生图窗口,只读生图配置,结果保存为 png
StyleSnapshot.cs: 风格生图的快照与像素换算,打开瞬间从识图窗口拷走,过滤根与模板节点
StylePrompt.cs: 风格生图提示词,布局、风格、文案三段固定在前,补充说明只追加在末尾
StyleImageRequest.cs: 组装 /v1/images/edits 的 multipart,协议只作闸,只构造不发送
StyleImageResponse.cs: 从响应正文取 b64_json,失败不抛异常
StyleReferenceWindow.cs: 风格参考生图窗口,自持请求与泵,不走 EditorHttpPump;「写回识别界面」把生成图存成同目录新 png,识图窗口换图并清空标注
SliceKind.cs: 切图分组,typeId 决定九宫格、整图、RawImage 或不切;内部文字与模板节点不切
SliceRect.cs: 宿主框收紧,探进阴影的边收到阴影内侧,收完不足 1 像素则放弃
SlicePlan.cs: 由当前树算出每张切图的矩形、路径和边距,不改节点坐标
SliceRedraw.cs: 单张重绘的请求组装,只发这一张切图,不发风格参考图
SliceWriter.cs: 读原图、裁剪、逐张重绘并写 png,自持请求排队,重绘失败用切图原样落盘
UIRecognizeWindow.cs: 左栏原图与绿框,选中后可拖动/缩放;未知类型用虚线;右栏可增加/删除节点、拖拽层级;工具栏「模型」后是「参考图」和「切图」,无原图、识别中或没有可切节点时灰掉;ReplaceImage 接受风格图写回,换图时清空框;「清空」只留 root,置脏不写盘
Tests/SliceTests.cs: 切图分组、收紧、阴影文件名、重绘单图报文,以及切完节点坐标不变
Tests/StyleReferenceTests.cs: 快照过滤、像素换算、提示词、multipart 与失败不覆盖
Tests/RecognizeTreeTests.cs: 建树、拖拽、命中、TryAddChild、TrySetRect/边线命中、项目文件往返
Tests/: EditMode 测试，与工具同在 Assembly-CSharp-Editor

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
