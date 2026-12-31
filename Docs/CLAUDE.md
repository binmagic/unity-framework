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

STG/: 空目录（仅含 `.DS_Store`），用途待定。

minigame_plan.md: 多平台小游戏总计划（微信/抖音/TapTap/4399）。锁定四平台构建矩阵、微信 Unity 转换/WX SDK/WASM 分包/网络适配、TapTap 官方硬约束（插件不可与 wx/minihost 共存、Unity 2022.3+、首包 60MB、Wasm 分包阈值、无多线程/原生插件/System.Net）、抖音 Native vs WebGL 方案与 TTSDK 6.6.3+ 新包体格式（旧 zip 不再维护、35.0.0+ 客户端）、登录账号契约、本仓库改造清单、构建隔离、CI/合规/测试/里程碑。是后续功能设计/技术设计的父计划。4399 部分见 §1.6 硬约束、§4.4 平台明细、附录 C。

minigame_technical_design.md: 上者的客户端技术实现（无服务器版）。范围锁定为真实平台 SDK 探测 + Mock 登录/会话/PushInit/网络，不接 code2Session、openid、SmartFox、支付/广告/云存档；定义 PlatformServices、IPlatformRuntime、IAuthProvider/IAuthBackend、MockAuthBackend、AuthService、MiniGameBridge、启动状态机改造、登录 UI、构建隔离与产物校验，并给出 Step 0–12 的开发步骤、验收标准、风险回退和后续接服务端的替换点。

minigame_progress_report.md: 小游戏四端进度汇报（2026-12-24 快照，给团队同步用）。总体结论、本期完成、关键决策、阻塞风险、下阶段计划、需要团队配合事项。详细台账仍以 minigame_progress.md 为准。

minigame_progress.md: 小游戏四端进度台账。已完成/未完成/阻塞/决策记录/下一步，含 TapTap 构建器 T2 与导出实跑验证记录。当前口径：只做架构，不做 4399 实际对接。

taptap_implementation_plan.md: TapTap 平台实现细化计划（2026-12-25）。官方文档对齐 §1.1（13 条实测事实）、插件包实测事实、任务分解 T1 平台层/T2 构建器与产物校验/T3 真机/T4-T5 延后、T2 完成记录、实跑 F1–F8 与风险 R1、决策点 D1-D4。

taptap_export_report.md: TapTap 小游戏导出实跑报告（2026-12-25）。批处理 `TapTapMiniGameBuilder.BuildAll` 三跑记录：XLuaGen 需 WebGL 重生成、插件 `ERROR_ON_UNDEFINED_SYMBOLS=0` 绕过 P0 链接但成运行时地雷、产物结构/体积（game.zip 18.42MB、split 21.31MB、wasm.br 10.36MB 超 10MB 红线）、校验口径与副作用清单。

minigame_cloud_auth_design.md: 无自研后端的小游戏账号与云存档方案（2026-12-28）。核实四端云能力（微信云开发可用、抖音云函数白名单制、TapTap 需 TDS 工单、4399 无），选型腾讯云开发 CloudBase HTTP 云函数作四端统一入口；含 /auth/platform/login 等接口契约、数据模型、CloudAuthBackend 与现有 IAuthBackend 接线、四端域名白名单、C1–C3 分期。

platform_build_config_design.md: 配置驱动的多平台打包设计（2026-12-28；现 8 档位，含 Windows 官方独立客户端 §9 与 Android 官方包 §16）。把 8 个目标（Android/iOS/TapTap 平台游戏/微信/抖音/TapTap 小游戏/4399/Windows）收敛成「BuildTargets.asset 单一配置源 + PlatformBuildRunner 六步流水线 + IBuildStep」，澄清 TapTap 小游戏与 TapTap 平台游戏的关系，锁定 SDK 互斥下的外部逐目标编排、PlayerSettings 快照还原、分期与验收；第一档 taptap_minigame（AppID 1224861）同步落地。§7「风险与回退」10 条已全部落代码防线：产物版本归档（`TapTapBuild-archive/`，保留 5 份，**17:45 首次真实触发并修 3 处缺陷**：按目录名 ordinal 排序会删掉较新归档 / `outputDir` 为空会搬走整个工程 / 同秒撞名）、上传前 manifest 对账（sha256/字节数/appId/版本）、切集合失败回滚、`--all-ready` 读配置、R1 符号体检（`Tools/wasm_symbol_check.py`，实测扫出 13 个缺失符号）+ 上传侧符号硬门禁（`Tools/taptap_upload.sh` 预检 `[1c/4]`，现场重扫优先、报告回退四重校验、解析失败不兜底；当前口径先跳过补源码）。脚本侧档位枚举已全部收敛到配置源（`Tools/build_targets_query.py`）。
minigame_services_design.md: 小游戏统一服务层设计（2026-12-25 定稿待评审；同日 D11 范围收窄：**本期只接广告**，云存档/排行榜/成就暂不接）。MiniGameServices 路由器 + IAdService + 四平台广告适配器 + Mock、MG_AD_* 命令串契约与错误归一化、ended 发奖纪律（4399 onComplete/全局单例、TapTap dll 广告字段待编译验证、微信 UV>1000 门槛）、Lua MiniGameManager 与 MiniGameAdConfig、扩展 SOP、分期 S1–S5（广告）；§10 预留设计保留云存档/排行榜/成就的全部已核实事实（TapTap TapCloudSave/排行榜/TapAchievement API、微信/抖音开放数据域 nativeView、抖音 KV ttgame 格式）、契约草案与 D7/D8/D10 预留决策，将来接入零架构改动。

minigame_step0_spike.md: Step 0 基线冻结与三端 spike 清单。锁定微信/抖音/TapTap 的包集合、构建设置、产物形态、SDK 初始化/登录探测、真机验收与退出门槛；配套 `Assets/Editor/MiniGameStep0/Step0Diagnostics.cs` 生成环境报告与 WebGL 基线构建报告。

minigame_step0_findings.md: Step 0 实测发现。记录本次基线的两次构建：含微信 SDK 时卡在 `Wx` 程序集的 `WebGLInput` 缺失；切 base 包集合后卡在 `XLuaGen` 过期包装（NetProxy/NetworkManager/Material/QualitySettings/Spine）与 `UnityPing` 的 `System.Net`。给出先重生成 XLua、再处理 WebGL 阻塞、最后做三端 spike 的顺序。

法则: 成员完整·一行一文件·父级链接·技术词前置

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
