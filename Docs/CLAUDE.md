# Docs/

> L2 | 父级: [../Assets/CLAUDE.md](../Assets/CLAUDE.md)

设计文档目录。存放功能设计与技术实现文档，不含代码。

文档采用**功能设计 / 技术实现成对**的组织方式：功能设计锁「做什么、交互如何、验收标准」，技术实现锁「现有代码约束、架构决策、数据模型、流水线、测试」。两者冲突时，功能范围以功能设计为准，实现方式以技术实现为准。这个分工让需求讨论与实现讨论不互相污染——改交互只动前者，换实现只动后者。

## 成员清单

cowart-recognize-ui-functional-design.md: 识图生成 UI 组件功能设计（Cowart 版，Web / tldraw 画布 + Harness Agent）。选中画布截图 → 视觉 LLM → 43 种封闭 stencil 白名单映射 → 原子落盘成可编辑线框。本工程的移植来源，非本工程实现。

cowart-recognize-ui-technical-design.md: 上者的技术实现文档。核心价值在流水线定义、噪声过滤阈值（面积 0.001 / 短边 8px / 上限 80）、错误码语义划分（`MalformedResponse` 与 `RecognitionEmpty` 不可混用）——这三组约束被 Unity 版原样继承。

unity-recognize-ui-functional-design.md: 识图标注功能设计。识别后不落盘 prefab/Lua。左栏原图绿框可点选、可拖动/缩放，右栏树拖拽改父子级。一次标注存成 Assets 下的 .uirecognize 项目文件，双击恢复原图、框、层级和选中项。

unity-recognize-ui-technical-design.md: 上者的技术设计。当前流程见 §13（包含关系建树、框的绘制矩形、拖拽改 parentId）。§1–§12 的生成 prefab/Lua 方案已废止，窗口不再调用。

unity-style-reference-generate-functional-design.md: 风格参考生图功能设计。识图窗口「模型」后增加「参考图」，弹出窗口带布局原图、一张风格参考图和当前树快照，生成组件布局不变、风格跟随参考图的新 UI 图。生成图可另存，「写回识别界面」则存成同目录新 png 并换到识图窗口，同时清空框。不替代 Tools/UI/生图。

unity-style-reference-generate-technical-design.md: 上者的技术实现。新窗口自持请求，打 OpenAI `/v1/images/edits`（两张 png + 提示词），不走 `EditorHttpPump`（全局单请求，关窗会掐掉别人）也不走 `IVisionProvider`。节点框是 0–1 归一化，进清单前换算成像素。Endpoint、Model、ApiKey 取生图配置；Protocol 只作闸，不换实现，非 OpenAI 拒绝发送。

unity-slice-ui-assets-functional-design.md: 切 UI 组件图片资源的功能设计。识图窗口增加「切图」，先按框切出组件，再逐张重绘成去掉边缘杂物和残留投影的资源。按组件会不会被拉伸决定九宫格或整图；阴影单独识别、单独切、单独重绘，宿主框裁剪时收紧。文字不提取。不改原图，不改 .uirecognize，不生成 prefab。只写设计，不写代码。

unity-slice-ui-assets-technical-design.md: 上者的技术实现。`ui-shadow` 加进 catalog 即进识别提示词。分组、收紧、文件名是纯函数，不改 `RecognizeNode`；`RecognizeTree.Contains` 是私有的，宿主关系改走 `parentId`。原图不可读，切图侧自己读源文件。重绘复用 `/v1/images/edits` 但只发一张切图，自有泵逐张排队，失败回退到切图原样。Sprite 与 RawImage 的导入设置分开写。

pangmen-h5-ui-spec.md: 《旁门仙路》H5 → Unity UI 对照表。按窗口列出 H5 CSS 像素/颜色与 Unity 设计像素（×1.5625 到 750 宽）、节点命名与绑定路径、生成器归属，供逐窗重排与回归走查当唯一视觉基准；也记录字体缺字（`✓`→`√`）、弹窗 center-box/sheet 分类等已知差异。

pangmen-xianlu-unity-douyin-migration-plan.md: 《旁门仙路》移植到当前 Unity 工程并上抖音小游戏的迁移方案。盘点源 H5/当前工程、裁掉已废弃规则、给出配置/资源/存档/平台/阶段计划/验收/风险；基线 v0.2.73，目标 Unity WebGL + TTSDK。已进入实施：P1 配置层（xlsx→Lua、`PangMenConfig`、`PangMenShape`、fengari 测试）完成，P2 离线模拟完成（Emitter/Time/Json/Bit/Rng/MarketRoll/Profile/StorageBag/Market/Codex/Settlement/ReadyRoom/Map/Commands/Room/BuildingFunctions/Battle/AI/Monster/Plot/Guide/Idle 已落，H5 oracle 比对通过），P3 纵切片进行中（Storage/Game 启动服务、序章/大厅/选关/准备/战斗五窗与模型已落，战斗窗含 HUD/摇杆/建造升级/结算，`PangMenBattleBoard` 负责地图渲染），P4 全系统进行中（挂机窗口 `PangMenIdle`、师父问答窗口 `PangMenMaster`、图鉴窗口 `PangMenCodex`、设置窗口 `PangMenSettings`、坊市/储物袋共用窗口 `PangMenMarket` 与模型已落）；§11 记录 UI 一致性约定（H5 480→750 换算、`PangMenUiKit` 与按窗拆分后的六个预制体生成器、`PangMenH5ArtImporter` 导底图、center-box/sheet 两类弹窗、大厅 Toast、窗口栈三处运行期修正：PangMen 窗口跳过引导门禁 / 进战斗隐藏而非销毁大厅 / 大厅 `SetChildActive` 改名，以及全链路走查结论与遗留差异）。

STG/: 空目录（仅含 `.DS_Store`），用途待定。

法则: 成员完整·一行一文件·父级链接·技术词前置

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
