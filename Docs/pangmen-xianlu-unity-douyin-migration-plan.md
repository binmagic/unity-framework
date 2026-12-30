# 《旁门仙路》→ XiuXian Unity 工程：抖音小游戏迁移方案

> 状态：实施中（2026-12-24 起）；P1 配置层已完成，P2 离线模拟进行中
> 已确认决策：继续使用当前 Unity 工程；抖音开放平台开发引擎已选 Unity（写入后不可改）
> 源码基线：`旁门仙路` v0.2.73（40 个 JS、15 张 xlsx、95 张 PNG）
> 规则基线：**以 v0.2.73 代码 +《坊市与储物袋》v1.1 为准**；旧「无字铺 / 装包 / 20 多格大厅背包 / `BackpackSlots`」不迁移
> 目标：在当前 Unity 工程内产出可上抖音小游戏（Unity WebGL/WASM、TTSDK 新包体格式）的《旁门仙路》

---

## 0. 结论先行

1. **这不是“把 H5 文件搬进 Unity”**。源项目是浏览器 DOM/CSS 游戏，抖音小游戏没有 DOM/BOM，必须把 40 个 JS 模块、1162 行 CSS 和全部界面在 Unity 内重写。Unity 只能复用玩法规则、数值和美术，不能复用 DOM 实现。
2. **当前工程还不是可用的抖音底座**。`XiuXian` 分支的 WebGL 链路仍缺少 `WebGLPlugins/` 和自定义 XLua C 扩展源码；已有研究分支 `origin/feature/minigame-step0` 里的文档记录着“WebGL 基线构建未通过”。这是本方案 P0，必须先解决。
3. **源工程的抖音包体口径存在冲突**：源上架清单写“主包 4MB / 总包 20MB”，仓库已有小游戏研究方案写“抖音 WebGL 首包 <100MB、优秀约 10MB”。实施前必须用最新官方文档 + 实际构建工具确认，整条资源方案按更严格控制设计。
4. **不能保留旧规则**。最新设计已把“无字铺”改为“坊市”、把“大厅背包”改为“储物袋”、删除“进幻境前装包”，详见《坊市与储物袋-设计.md》v1.1 与源码 v0.2.73。迁移范围按最新代码/规则，不按旧版 v0.2 设计文档的 11.3 节。
5. **建议路线**：玩法模拟、存档、配置访问、UI 控制器用 Lua；平台 SDK、资源管线、渲染桥接、构建用 C#；界面用现有 UGUI + Lua MVC 框架。**不嵌入 Jint 等 JS 运行时，不做 WebView 壳**。
6. **周期初估**：1 人全职约 10–16 周；平台 P0 的 XLua/WebGL 阻塞若无法解决，需额外评估“补齐 C 扩展”或“裁剪依赖/改用 C#”的备选，周期会变化。

---

## 1. 源项目盘点

| 项 | 现状 |
|---|---|
| 形态 | 原生 H5，无游戏引擎；`index.html` + ES Module JS + CSS |
| 逻辑/界面 | `core/` 约 4170 行、`game/` 约 2424 行、`ui/` 约 6460 行、`main.js` 约 160 行 |
| 配置 | 15 张 xlsx：bag / building / const / dungeon / item / job / level / merge / monster / player / plot / realm / resource / shop / skill |
| 美术 | 95 张 PNG + 1 张 JPG，约 115MB；无音频素材，音效由 WebAudio 现场合成 |
| 存档 | `localStorage`，当前结构 v7（含 `bagLayout`、坊市、暂存架、临时背包、设置等） |
| 测试 | `npm run check`（配置校验 + 假 DOM 冒烟），文档记录 228 项 |
| 平台能力 | 无真实广告/登录/分享调用；仅有广告购买计数和配额逻辑，以及“无广告 SDK”的旧隐私文案 |

### 1.1 玩家可感知功能（全量迁移目标）

- **剧情/引导**：事件驱动的 `plot.xlsx` 五幕剧情、师父问答、战斗/商店/大厅提示、点击任意处推进；“师父引导”总开关。
- **职业/成长**：石佛道、蛊道两个职业；九境；职业独立等级；出战职业切换；道行/灵石；破境结算；纯视觉异象及头像选择。
- **大厅**：头像、名字、境界/等级、道行文字、灵石、出战职业、立绘、开始游戏、职业栏、设置、坊市、储物袋、图鉴、师父、挂机奖励。
- **开局**：黄粱/破境模式选择；破境按境界自动定位；黄粱选关；6 人座位准备（1 真人 + 5 AI，AI 陆续准备）。
- **核心战斗**：多房间地图、抢房入住、镜头锁定/摇杆、30 秒准备、怪物追击/攻门/放弃/逃离/回血/破门入室、撞毁建筑、蒲团失败、门耐久、修复、倍速、资源产出、建筑功能 `useType/useParams`。
- **建造**：基础/经济/阵法/符箓页签；建筑表驱动；局内库存来自储物袋快照；4 类建筑建造/升级/特效/提示；特殊建筑加成（配置已预留，当前未接入战斗，迁移时保持“未接入”状态并在计划中单列）。
- **结算**：胜负/失败原因；按关卡表发灵石、道行、异象；掉落按价值入储物袋，溢出进临时背包，再溢出丢失。
- **坊市/储物袋**：四区坊市（页签/商品堆/3 格木台暂存/储物袋）；刷新/折扣/限购/库存；广告购买点位；储物袋 6×4→6×13、形状占格、拖动/旋转/交换/整理/合成/售卖/丢弃、升级消耗灵材、灵石货币格、临时背包。
- **图鉴**：怪物/职业异象/珍宝，已解锁才显示并可点开详情。
- **挂机**：枯坐修行，灵石作燃料、每 5 分钟结算道行，在线离线计时、分批领取、取消、灵石不足中断。
- **设置/合规**：声音、震动/画质、存档导出导入重置、关于/协议/隐私/适龄提示/反馈、版本号；开发环境 GM。
- **GM/关卡编辑**：本地开发环境的 GM 加资源/道具/境界、倍速、镜头、关卡编辑。仅开发态显示，正式包不出现。

### 1.2 平台侧新增（源项目没有、抖音上线需要）

- 抖音 SDK 初始化、隐私授权、生命周期、安全区、平台存储/音频/振动适配。
- 抖音 `tt.login` 与防沉迷/实名链路是否需要，按最终发行主体与平台要求确认。
- IAA 激励视频广告：`currencyType=ad` 的商品购买、广告次数、失败跳过、频控、首启 60 秒内不展示。
- 侧边栏复访入口与对应领奖流程（抖音审核高频点）。
- 抖音小游戏要求的隐私政策、用户协议、适龄提示、自审自查材料。
- 抖音包体上传、版本号、体验版/审核版；`TTSDK 6.6.3+`、开发者工具 `4.4.3+`、调试客户端 `35.0.0+`、新格式目录产物（不采用旧 zip）。

---

## 2. 当前目标工程现状

仓库：`unity-framework`，分支 `feature/pangmen-port`（基于 `master` `7d7d621`）。

| 项 | 现状 | 对本项目的影响 |
|---|---|---|
| 引擎 | Unity 2022.3.62f3c1、URP 14.0.12、C# + XLua | 符合抖音 Unity 方案的基础，但仍需验证 TTSDK 兼容 |
| 架构 | 现成 UGUI/Lua MVC、Event/Timer/Resource/LocalController/DataCenter | 可复用；但要剥离 SLG 网络/服务器启动链 |
| 当前业务 | 连连看骨架 + 旁门配置层（`Game/PangMen/Config`、`Game/PangMen/DataCenter/PangMenShape`） | 启动入口仍开 `LianLianMain` + `LianLianDebug`；旁门配置层已可用 fengari 脱离 Unity 测试 |
| 竖屏 | `LayoutHelper` 已支持 `750×1625`；当前项目默认设置偏横屏 | 必须改为竖屏、锁定方向，并验证所有 UI 模板 |
| WebGL | 当前分支缺 `WebGLPlugins/`；`xlua_webgl.cpp` 引用的源文件不存在 | WebGL 构建 P0 阻塞 |
| 现有微信 SDK | `com.qq.weixin.minigame` 已装，`PlatformWebGL` 把 WebGL 当微信 | 抖音包必须隔离包集合，不能把 `UNITY_WEBGL` 等同微信 |
| 抖音 SDK | 未安装 TTSDK/BGDT | 需要安装并做 M0 真机验证 |
| 构建设置 | Build Settings 场景为空；产品名还是 `MyUnity`/`DefaultCompany` | 构建前必须把 `launcher.unity` 加入场景并配置工程 |
| 已知 WebGL 阻塞 | `System.Net.Ping`、XLua 生成代码与 WebGL 目标是两套 API、缺少自定义 C 扩展（cutils、pbnode/protobuf、rapidjson、lpeg、mpack、split、native、zlib 等） | 需在 P0 逐项处理 |

> 参考：远端 `origin/feature/minigame-step0` 已包含 `Docs/minigame_plan.md`、`Docs/minigame_technical_design.md`、`Docs/minigame_step0_findings.md`，并补了 `WebGLPlugins/`、WebGL-safe XLua 生成、场景加入 Build Settings 等改动。**开工前应把这些提交纳入当前分支或单独建立移植分支**，不要另起炉灶重复研究。
>
> 该分支的最后一次构建结论仍是：C# 编译、IL2CPP、Lua 核心源码链接通过，但**自定义 XLua C 扩展源码缺失导致最终 WebGL 链接失败**。P0 的退出门槛就是补上这些源码或证明可安全裁剪，并产出可启动的抖音最小包。

---

## 3. 迁移范围与明确不做

### 3.1 迁移范围（按 v0.2.73）

第 1.1 节全部玩家功能 + 1.2 节平台必需项 + 第 1.1 节末尾开发工具（仅内部）。

### 3.2 不迁移（源项目已废弃或被新方案替代）

- 无字铺旧弹窗、旧大厅背包、`BackpackSlots` 定长格。
- 进幻境前“装包/携带位/loadout”流程；源 v0.2.73 已删除。
- 剧情表之外的历史台词表/旧 `台词表.txt` 等。
- 旧地图“门→蒲团”寻路通道与旧 6 间地图作为默认内容（配置保留，默认用九宫洞天）。
- 联机网络、服务器登录/匹配/跨服；v0.2.73 明确首版不联网。

### 3.3 保留为开发态，不进入正式包

- GM 面板、境界/资源/道具添加、视口缩放、关卡编辑、固定种子调试、`?dev` 调试入口。
- 运行时 xlsx 读取 + SheetJS；目标改为**构建期转换**。

### 3.4 明确不做

- 不在抖音小游戏里复用 HTML/DOM。
- 不把 Jint/JS 引擎嵌入 Unity；不保留浏览器 CSS 布局。
- 不保留 SLG 的 SmartFox2X/Protobuf/BestHTTP/SQLite/AVProVideo 等在线依赖（能裁就裁）。
- 不在本次迁移中新增联网、社交、排行榜、支付、云存档；这些等首版跑通再评估。
- 不迁移“珍宝藏进袋产生修为”等明确列在源设计“明确不做”的扩展。

---

## 4. 目标架构

```
抖音小游戏宿主（TTSDK / tt API）
        │
C# 平台与服务层
  PlatformKind = DouyinMiniGame
  IPlatformRuntime：初始化/存储/音频/振动/生命周期/隐私/广告/分享
  ResourceManager：首包 + 远端 AssetBundle（CDN）
        │
Lua 游戏层
  Game/PangMen/
    Config/          生成的配置 + 访问器/派生逻辑
    DataCenter/      Profile、Inventory、Market、Idle、Codex、Settlement
    Simulation/      Battle、Map、Room、Monster、AI、Commands、RNG
    Services/        Save、Plot、Guide、Audio 业务门面
        │
UI 层（Lua MVC + 现有 UGUI 框架）
  UI/PangMen/        各窗口 Config/View/Ctrl
  Prefabs/UI/PangMen 预制体
```

### 4.1 代码约定

- 模块命名建议：`Game/PangMen/`、`UI/PangMen/`、`Prefabs/UI/PangMen/`，窗口路由使用 `UI.PangMen.`（暂定；若项目坚持用 `XiuXian` 可在开工前统一替换，见第 9 节）。
- 保持现有框架的 9 个 Lua 顶层目录不变；旁门只新增子目录，不新建顶层目录。
- 界面复用 `UIBaseView / UIBaseModel / UIBaseCtrl`、`UIManager`、`UIWindowNames`、`UIConfig`、`UIAssets`、`SoundAssets` 体系。
- 玩法模拟层不读写存档、不操作界面，只接受命令和配置；随机数只用可注入 `Rng`，更新用固定步长——这是源项目为未来联机预留的属性，迁移时保持。
- 现有 `GameMain` 启动链改走旁门：不再打开连连看窗口，不再加载 SLG 登录/连服/PushInit；旁门离线启动链为 `Boot → 平台初始化/隐私 → 配置/首包资源 → 大厅`。

### 4.2 启动链裁剪

当前 `AppStartupLoading` 的十状态（权限→资源版本→下载→数据表→服务器列表→连服→登录→PushInit→场景→进游）只保留对离线单人游戏有意义的部分：

1. 平台 SDK 初始化 + 隐私授权（抖音必须）。
2. 加载本地/远端资源清单与配置；失败重试、给可读提示。
3. 读取/迁移存档。
4. 进入大厅；首次进入按现有剧情表播放序章与职业选择。

SFS/Protobuf/BestHTTP/PushInit/MockServer 旁门全部不依赖；这样同时缩小 WebGL 链接面和包体。是否保留 `GameEntry.Network` 等空壳，按框架引用情况在 P0 审计后再定。

---

## 5. 关键迁移设计

### 5.1 配置管线（xlsx → Lua）

- 15 张 xlsx 保留为唯一源表，放在仓库 `Tools/PangMenConfig/`（不要放 `Assets/`，避免 xlsx/SheetJS 进包）。
- 用 Node + 现有 `xlsx`（或移植源仓库 `tools/config-build.mjs`）做构建期转换：
  - 生成 `LuaDatatable` 风格的表（复用 `LocalController` 懒加载/缓存），表名用 `PangMen_` 前缀；
  - 同时生成 JS/Lua 共享的 schema 校验与列类型解析；
  - 保留源表的字符串编码约定（如 `#[]`、`#{}`、`|` 分隔等），由业务侧 `PangMenConfig` 解析，不让通用 `LocalController` 承担业务语义。
- 源仓库已有 `config:check` 规则（id 引用、限购、价格、怪物/关卡外键等）；全部转成生成期校验 + Unity 测试。
- 运行时不再加载 xlsx/SheetJS，界面/逻辑通过稳定的访问器读表；修改数值后重新生成/构建，不改变代码。
- 关键约束：表名、字段、引用关系必须在生成期拦住；不能把外键错误留到运行时。

### 5.2 存档与数据迁移

- 存档 JSON 由 Lua `Profile` 序列化，经 C# `SaveService` 落到平台存储；Editor 用本地文件，抖音用 `tt.setStorageSync`/文件系统能力，避免直接依赖 `PlayerPrefs` 的大尺寸限制。
- 保留源存档 v7 结构（`shop/treasures/materials/bagLevel/bagLayout/bagStaging/tempBag/market/adUsed/...`）与版本迁移函数；首次启动能读旧 v3–v6。
- 源 H5 支持导出/导入存档；迁移后保留导出/导入，并将“导入 H5 导出的 JSON”作为一次性兼容入口（字段相同，无需重做迁移规则）。
- 存档写盘集中在 `Profile` 的事件出口，禁止 UI 直接落盘；导出/导入前做结构校验，失败不覆盖当前存档。

### 5.3 玩法模拟（JS → Lua）

按源模块一一映射，先迁移纯逻辑、再迁移表现：

| 源文件 | 迁移到 | 说明 |
|---|---|---|
| `core/config.js`、`gmMap.js`、`levelMap.js` | `Game/PangMen/Config` | 配置解析、地图/格子模型、GM 数据 |
| `core/profile.js`、`core/rng.js` | `Game/PangMen/DataCenter` | 存档、经济、坊市、广告计数、挂机 |
| `game/battle.js`、`ai.js`、`monster.js`、`map.js`、`room.js` | `Game/PangMen/Simulation` | 核心战斗、AI、怪物状态机、地图房间 |
| `game/commands.js`、`functions.js`、`ready.js`、`settlement.js`、`marketRoll.js` | `Game/PangMen/Simulation` / `DataCenter` | 指令、建筑功能表、准备、结算、货架随机 |
| `game/inventory.js`、`core/shape.js`、`core/spriteSheet.js` | `Game/PangMen/DataCenter` + 资源工具 | 储物袋形状/堆叠/合成、精灵表切分 |
| `core/plot.js`、`ui/guide.js` | `Game/PangMen/Services` | 事件驱动剧情、师父引导 |
| `core/legal.js`、`ui/settingsPanel.js` | `UI/PangMen` / 平台服务 | 协议/隐私、声音/体验/存档/关于 |
| `ui/lobby.js`、`story.js`、`ready.js`、`battleView.js`、`market.js`、`codex.js`、`roomDialogs.js` | `UI/PangMen` | 重点：UI 全部重写，不复用 DOM |
| `core/assets.js`、`audio.js`、`portraitAssets.js`、`ui/portrait.js`、`haptics.js` | 资源/音频/平台服务 | 见 5.4、5.5 |
| `ui/mapEditor.js`、`core/gmMap.js` | 开发态工具 | 见 5.7 |

- 战斗循环用固定步长驱动（对应源 `Battle` 的 tick 语义），模拟不依赖 `Time.deltaTime`；`Time` 只用于表现层插值和动画。
- 源逻辑中大量 `cfg.xxx()` 派生访问器、表对象和命令混合；迁移时保留“配置驱动、不硬编码”的原则，允许改写实现，但验收以同种子 + 同指令序列输出一致为准。
- 迁移期间保留 H5 工程作为行为对照 oracle：用同一 seed/命令序列在 Node/浏览器跑源程序，导出关键状态快照，与 Lua 实现比对（战斗、结算、坊市 roll、存档结果）。

### 5.4 资源与美术

- 源 `Public/Assets/Images`（95 PNG，约 115MB）拷入 `Assets/_Art_PangMen/` 下，按 `UI/Characters/Monsters/Board/Items/Icons` 等用途分子目录，遵守当前工程 `_Art_` 规范。
- 先做素材审计：尺寸、Alpha、重复图、未使用图、各场景引用频次；再决定图集、压缩格式（Crunch/ETC/ASTC 等）与最大尺寸。源图用于 H5 浏览器，直接当 Unity 纹理通常过大。
- 资源分组建议：大厅/通用资源进首包；按地图/怪物/职业打包进 DLC/远端 AB；战斗只预加载本关所需怪物/地图/UI。当前框架已有 XAssetPro，优先复用，不要另造资源系统。
- 运行时 Canvas 绘制程序化立绘（尤其蛊道）和程序化物品图标，建议在 Editor 工具中预渲染成 PNG：2 职业 × 10 个境界的头像/立绘、坊市/图鉴图标等一次生成，避免把 Canvas 2D 绘制代码整套移植到运行时。
- 清理当前工程中无引用的 `AVProVideo`（约 61MB）等 SLG 遗留；本游戏不需要视频、SQLite、SmartFox、Protobuf、原生社交/推送插件。先审计再删除，避免误伤 `GameFramework` 等公共资源。
- 画面基线：竖屏 750×1625（当前 `LayoutHelper` 支持），设计时按 9:16 安全区；所有弹窗/滚动/拖拽在窄屏（如 6.1 英寸）与宽屏（平板）回归。
- 注意素材权利：源文档提到部分图片有水印、部分为生成图；正式上线前做去水印/替换/授权记录，尤其是立绘、怪物、主界面背景。

### 5.5 音频、振动、存档、广告

- **音频**：源项目无音频文件，音效/BGM 由 WebAudio 合成。建议将合成器逻辑用一个离线 C#/JS 工具预渲染成少量 OGG/WAV 文件，运行时用 Unity `AudioSource` 播放；既有 BGM 也有实际可验收的音质，避免把 WebAudio 代码搬进 Unity 后与 WebGL 音频解锁、后台策略纠缠。若坚持运行时合成，则作为独立子任务评估。
- **振动**：源 `navigator.vibrate` 改为平台服务；抖音用 `tt.vibrateShort`，Editor/不支持平台为空操作。
- **广告**：`currencyType='ad'` 商品的购买前校验和计数逻辑已经在源 `profile.js`；目标接 `tt.createRewardedVideoAd`，只有 `isEnded` 才发奖，加载失败/无填充不扣次数、不阻塞游戏；首启 60 秒内不展示。广告位 ID、开关、频控在平台服务层配置，业务层只调 `AdService.ShowRewarded`。源 `legal.js` 的“不接广告 SDK”文案必须同步改。
- **存储**：首次进入时先读存档再决定是否播放序章；导入/重置/云同步（后续）都走 `SaveService`。
- **隐私/合规**：隐私协议在抖音初始化前按平台流程展示/授权；旧协议中的“无第三方 SDK”等表述要按实际接入的 TTSDK/广告/统计更新。

### 5.6 平台抽象（避免把 WebGL 当微信）

沿用已有小游戏研究的设计，不在业务层直接 `tt.*`：

- `PlatformKind`：建议至少 `Editor / DouyinMiniGame`，预留 `WeChatMiniGame / TapTapMiniGame`；宏用 `DOUYIN_MINIGAME`，**不要**用 `UNITY_WEBGL` 判断平台。
- `IPlatformRuntime`：初始化、隐私授权、登录（如需要）、存储、音频、振动、广告、分享、生命周期、内存警告、安全区。
- 包集合隔离：抖音包移除 `com.qq.weixin.minigame`，加入 TTSDK；不要同时带微信转换 SDK；Build Profile、产物目录、CI Job 全分开。
- 抖音 JS↔C# 桥：用 TTSDK 已封装接口或独立 `.jslib`，所有回调落到 MonoBehaviour/PlatformHost，不用普通 C# 静态类接收 `SendMessage`。
- 抖音构建：BGDT/TTSDK 的 Build Tool，**取消旧格式打包**，产物为目录（`game.json` + `project.config.json` 同目录）；确认与 Unity 2022.3.62f3c1 的兼容版本；先 Android 真机验证，再评估 iOS。
- 域名：若用 CDN 资源/请求，全部 HTTPS 并加入合法域名；`System.Net`、原生 Socket、线程、文件 IO 的 WebGL 限制按已有 findings 做静态审计。

### 5.7 开发态工具

- GM 面板、关卡编辑、固定种子、调试视口在编辑器和 `?dev` 环境保留，正式包通过 `PlatformKind`/构建宏关闭入口。
- 源关卡编辑通过本地 Node 服务回写 xlsx；Unity 内建议改为 EditorWindow 直接读写 `Tools/PangMenConfig/*.xlsx`，或先提供限内网的本地编辑服务，不要把写表接口带进正式包。
- 源 `mapEditor.js` 的 DOM 交互与 GM 面板不是首版必须；放在 P5/P6 开发工具阶段，避免抢占主流程。

---

## 6. 实施阶段与里程碑

> 估算按 1 人全职；平台 P0 有外部工具链/源码依赖，存在不确定性。P1/P2 的纯 Lua 部分可与 P0 并行。

| 阶段 | 内容 | 交付/退出门槛 | 估算 |
|---|---|---|---|
| **P0 平台基线** | 合入/挑选 `feature/minigame-step0` 的 WebGL 成果；解决 XLua 自定义 C 扩展、`System.Net`、生成代码目标不一致；修构建场景/竖屏/产品名；装 TTSDK，产出抖音新格式最小包；真机启动 | 抖音真机可启动最小 Unity 包；WebGL 编译/链接通过；包体/启动数据落盘 | 1–2 周 |
| **P1 配置与资源** | xlsx→Lua 生成器、配置校验；素材审计/转换/图集/AB；程序化立绘离线烘焙；音频烘焙；素材权利清单 | 15 张表在 Unity 加载通过；资源可按关卡加载；无 xlsx/SheetJS 进包 | 1–2 周 |
| **P2 离线模拟** | Profile/存档、储物袋、坊市、战斗/AI/怪物、结算、挂机、图鉴、剧情/引导的 Lua 逻辑 + 测试；H5 oracle 比对 | 同 seed/指令序列关键状态与源一致；源 228 项检查对应迁移 | 2–3 周 |
| **P3 可玩纵切片** | 序章→选职业→大厅→模式/选关→准备→抢房→战斗→结算→存档；战斗 HUD/建造升级/摇杆/镜头 | 真机/Editor 完整跑通一局；杀进程重开存档可恢复 | 2–3 周 |
| **P4 全量系统 UI** | 坊市四区、储物袋拖拽/合成/售卖/升级、图鉴、挂机、师父问答、设置/关于、全部弹窗与动效 | 第 1.1 节逐项验收；窄屏/滚动/拖拽回归 | 2–3 周 |
| **P5 平台能力** | 抖音存储/音频/振动/生命周期、隐私授权、广告激励、侧边栏复访、必要登录检查；正式包隐藏 GM | 真机广告发奖与失败分支通过；平台审核项自查通过 | 1–2 周 |
| **P6 稳定性与提审** | 包体/性能优化、内存与加载、弱网/切后台、起火/崩溃日志、审核材料与截图 | 正式包提审；设备矩阵回归完成 | 1–2 周 |

### 6.1 实施进度（2026-12-24）

- **P1 配置层：已完成。** 15 张 xlsx 已复制到 `Tools/PangMenConfig/Configurations/`；`node build-config.mjs check` 契约检查通过（15 表、699 行），`verify` 与仓库内 15 个 `PangMen_*.lua` 逐字节一致；`PangMenConfig` 已迁移 H5 的表索引、派生数据、解析函数与校验，`PangMenShape` 已迁移；`test-config.lua` 在 fengari 下 195 项断言通过。**剩余**：资源/美术转换、图集/AB 打包、程序化立绘烘焙、素材权利清单。
- **P2 离线模拟：纯逻辑已完成。** 已落 `PangMenEmitter`、`PangMenTime`、`PangMenJson`、`PangMenBit`、`PangMenRng`、`PangMenMarketRoll`、`PangMenProfile`、`PangMenStorageBag`、`PangMenMarket`、`PangMenCodex`、`PangMenSettlement`、`PangMenReadyRoom`、`PangMenMap`、`PangMenCommands`、`PangMenRoom`、`PangMenBuildingFunctions`、`PangMenMonster`、`PangMenAi`、`PangMenBattle`、`PangMenPlot`、`PangMenGuide`、`PangMenIdle`；`PangMenProfile` 覆盖存档 v7 与 v3–v6 迁移、灵石/道行/职业/储物袋/坊市/暂存架/临时背包/挂机/图鉴/设置/结算规则；`PangMenStorageBag` 覆盖占格/移动/交换/合成/售卖/暂存/临时背包落位/升级/自动整理；`PangMenMarket` 覆盖页签商品、按 roll+页签的货单、价格/限购/持有/品质/免费刷新等 UI 只读数据；`PangMenCodex` 覆盖怪物 baseId 归组、职业×境界分组、珍宝条目与解锁/文案；`PangMenSettlement` 覆盖掉落三段清单与胜负结算，`PangMenReadyRoom` 覆盖机器人准备顺序/间隔、真人准备压缩窗口与开局锁；`PangMenMap` 覆盖关卡/洞府摆放、格类型、BFS 寻路与校验，`PangMenCommands` 覆盖模拟层输入指令校验/规范化；`PangMenRoom`/`PangMenBuildingFunctions` 覆盖入住/门/蒲团、建造/升级、光环/修门/塔防建筑功能与符箓事件；`PangMenBattle`/`PangMenAi`/`PangMenMonster` 覆盖抢房→准备→战斗→结算、统一指令入口、AI 抢房/建造/修门、怪物追击/攻门/入室/拆建筑/攻蒲团/逃离回血，以及 `fingerprint()`；`PangMenPlot`/`PangMenGuide` 覆盖事件驱动剧情链、`PopUp*` 动作、`fireOnce`、一次性/本局去重、逐句推进、跳过、高亮别名与定时器回调；`PangMenIdle` 覆盖挂机速率/状态/可负担轮数、预设时长、预览文案、开始/领取/取消/自动停止判定与 `formatDuration`。H5 v0.2.73 oracle 已比对 RNG/MarketRoll、Profile（含挂机核心状态）、StorageBag、Settlement、ReadyRoom、Map/Commands、Room/Functions、Battle/AI/Monster（seed=12345 默认座位 689 步 0 diff，另有单真人占房 2097 步 core 场景核对）、坊市四页签货单（roll=0，4 页签 53 项 24 货架项）、图鉴（11 怪物/9 珍宝/2 职业组共 20 条）；P2 阶段 fengari 断言为 195+466 项。**剩余**：Unity 内配置加载与运行时验证（依赖 P0/Editor）；P0/P4–P6 未开始。
- **P3 可玩纵切片：进行中。** 已落 `PangMenStorage`（PlayerPrefs 适配，离线回退内存）、`PangMenGame`（启动分流/开窗编排/战斗生命周期）、`UI/PangMen/Story|Lobby|Levels|Ready|Battle` 五窗 MVC 与模型；战斗窗 `PangMenBattleView` 驱动固定步长战斗、HUD、摇杆、建造/升级、修门、倍速、镜头、结算与重开/退出，C# `PangMenBattleBoard` 仅做地图格子与实体绘制；`PangMenBattle.prefab` 已由 `PangMenUiPrefabGenerator` 在 Unity 2022.3.62f1 批处理生成，C# 编译通过；各窗文本绑定由只识别 `NewTMPText` 的 `UITextMeshProUGUIEx` 改为原生 TMP 封装 `UITextMeshProUGUI`，避免预制体挂 `TextMeshProUGUI` 时运行时取不到组件。`Tools/PangMenConfig/test-p3.lua` 47 项断言覆盖战斗模型、存档与窗口编排；`npm test` 现为 195+466+47+132 项。**剩余**：在 Unity Editor/真机手动走查整条链路与杀进程重开存档恢复；HUD 细节、引导气泡与战斗内建造/升级交互需真机回归。
- **P4 全系统：进行中。** 挂机窗口 `UI/PangMen/Idle`（Config/Model/Ctrl/View）与 `PangMenIdle.prefab` 已落，`PangMenGame:OpenIdle/CloseIdle` 接入大厅；覆盖速率/余额/进度/可领/预设/自定义时长（TMP 输入框，≥5 分钟）/开始/领取/取消/自动停止，文案对齐 H5 `openIdle`。师父问答窗口 `UI/PangMen/Master` 与 `PangMenMaster.prefab` 已落，`PangMenGame:OpenMaster/CloseMaster` 接入大厅；按 `PangMenPlot` 的 `Q&A_1` 开场、`Q&A_\d+_1` 问题列表与整条问答链渲染，对齐 H5 `openMaster`。图鉴窗口 `UI/PangMen/Codex` 与 `PangMenCodex.prefab` 已落，`PangMenGame:OpenCodex/CloseCodex` 接入大厅；三页签（怪物/职业/珍宝）、20 格卡片（锁定 `?`/解锁短名图标）、已解锁条目详情弹窗，对齐 H5 `codex.js` 的页签/网格/详情行为；设置窗口 `UI/PangMen/Settings`（Config/Model/Ctrl/View）与 `PangMenSettings.prefab` 已落，`PangMenGame:OpenSettings/CloseSettings` 接入大厅；首页四卡（声音/体验/存档/关于，摘要含音乐/音效音量、画面/震动、导出/导入/重置、版本号与战绩）、声音页开关与音量滑条、体验页震动开关/画面精细度/师父引导跳过、存档页剪贴板导出与粘贴 JSON 导入（覆盖确认、导入后按是否完成序章分流并刷新大厅）、关于页协议/隐私/适龄/问题反馈与内置确认弹窗；音频/震动/画质目前只落设置值与 H5 等价入口，实际 C# 音频/渲染分辨率/震动桥接留待 P5 平台层。坊市/储物袋共用窗口 `UI/PangMen/Market`（Config/Model/Ctrl/View）与 `PangMenMarket.prefab` 已落，`PangMenGame:OpenMarket/OpenBag/CloseMarket` 接入大厅；坊市模式含四页签、六格货架、三格暂存、三格临时袋与储物袋，支持刷新、购买（灵石/广告）、暂存入袋、临时袋取回、售卖/丢弃、合成、升级、一键整理与移动/交换；储物袋模式隐藏页签与货架并展开袋区。当前交互为点击式移动/交换，H5 的拖拽/旋转手势与货堆表现暂未接入。`Tools/PangMenConfig/test-p4.lua` 132 项断言覆盖挂机/师父/图鉴/设置/坊市储物袋模型与窗口编排。**剩余**：坊市/储物袋拖拽/旋转与动画表现；P4 其余系统与 P3 真机走查并行推进。
- **P0 / P4 剩余 / P5–P6：未开始。** P0 的 WebGL/XLua 自定义扩展与 TTSDK 仍是平台侧最高优先级阻塞；P4 剩余（坊市/储物袋拖拽、旋转、动画等）与 P5–P6 待 P3 真机走查后再展开。

**里程碑**：

- **M0**：抖音真机可启动最小 Unity 包（P0）。
- **M1**：配置/资源在 Unity 内可加载，模拟层脱离 H5 自洽（P1+P2）。
- **M2**：完整一局可玩，存档可恢复（P3）。
- **M3**：全部玩家功能对齐（P4）。
- **M4**：抖音发布候选（P5+P6）。

---

## 7. 验收标准

### 7.1 功能验收（按源 v0.2.73）

- 主线：首次序章 → 选职业 → 大厅 → 黄粱选关 / 道行满后破境 → 准备（6 人）→ 抢房 → 战斗 → 结算 → 回大厅，全流程可重复、可中断恢复。
- 战斗：6 人同场；AI 选房/准备/建造；怪物优先追未入住者；追到即失败；入住转攻门；门破入室撞毁建筑；蒲团被攻击失败；怪物逃离/回血/放弃；仅剩一人超时规则；倍速/设置/退出。
- 经济：灵石/道行/灵渣/灵香灰收支、建筑升级链、局内库存快照、结算掉落 → 储物袋 → 临时背包 → 丢失。
- 坊市/储物袋：刷新/折扣/限购/库存/广告购买；暂存架 3 格；储物袋 6×4→6×13、形状占格、旋转/交换/整理/合成/售卖/丢弃、升级、货币格、拖拽边界；关闭面板不丢暂存。
- 成长：两个职业独立境界；道行封顶；破境只升出战职业；异象与头像解锁；图鉴只显示已解锁。
- 挂机：5 分钟轮次、灵石燃料、在线离线计时、分批领取、灵石不足中断、取消；道行封顶。
- 剧情/引导：唯一 `plot.xlsx` 事件链；台词来自表；点任意处推进；师父开关与高亮。
- 存档：v3–v6 读取与迁移、v7 结构、导出/导入、重置、旧设置补默认值；非法导入不覆盖。
- 平台：TTSDK 初始化/隐私、存储、音频、振动、生命周期；广告只有完整观看才发奖；首启 60 秒和 1 关卡内不展示；包内无 GM/调试入口。

### 7.2 技术验收

- 同种子 + 同指令序列的模拟结果与 H5 源程序一致（关键状态快照对比）。
- 源 `npm run check` 的 228 项（按实际最终数）在 Unity 侧有对应自动化测试或校验脚本；配置生成期无外键/列校验错误。
- 运行时不加载 xlsx、不依赖 SheetJS、不依赖 SLG 网络/服务器/PB/SQLite/原生视频插件。
- 竖屏 750×1625 适配，窄屏/宽屏/刘海安全区回归；无 `UNITY_WEBGL` 当微信的平台判断。
- 抖音新格式目录产物可在指定版本开发者工具与真机启动；包体上限、冷启动、帧率、内存以 P0 实测数据为准并留余量。
- 无平台禁用 API/线程/`System.Net`/原生 Socket/直接文件 IO 的发布路径残留。

### 7.3 测试策略

- **Unit/EditMode**：配置解析、形状、储物袋、坊市随机与限购、结算、存档迁移、挂机、剧情事件链。
- **Golden**：H5 oracle 生成状态快照，Lua 侧逐项对比。
- **集成/假 DOM 对照**：源假 DOM 冒烟迁移为 Unity 逻辑层的 UI 模型测试；真实 UI 另做手动走查。
- **真机**：抖音开发者工具 + Android 真机；至少覆盖广告成功/取消/无填充、切后台、弱网、存储满/清档、冷启动。
- **回归**：每个里程碑固定一次完整主线 + 坊市/储物袋 + 存档恢复。

---

## 8. 风险登记

| 风险 | 影响 | 应对 |
|---|---|---|
| XLua WebGL 自定义 C 扩展源码缺失/链接失败 | P0 无法产出 WebGL 包，全部停滞 | 从母工程/上游取得源码优先；同时做“旁门离线裁剪”移除 rapidjson/pb/lpeg/mpack/split/native/zlib 依赖的备选；必要时评估业务层改 C#。先做最小可行验证再全面开工 |
| 抖音 TTSDK/工具链与 Unity 2022.3/URP 组合不兼容 | 无法构建/真机运行 | M0 先做空包 spike；锁定 TTSDK 6.6.3+、BGDT、调试客户端版本；保留退路（升级 TTSDK/切团结引擎需单独立项） |
| 包体上限口径冲突（4/20MB vs <100MB） | 资源方案返工、审核失败 | 以当前官方文档 + BGDT 实际上传结果为准；按更严预算设计：首包最小化 + 远端 AB/CDN；先做资源审计与压测 |
| DOM/CSS UI 重写工作量大、拖拽交互还原度 | 进度超期、体验差 | 先做纵切片；拖拽采用 Unity 指针事件统一封装；复杂弹窗/滚动做真机回归；不追求像素级复刻 CSS，按设计文档验收规则 |
| 源文档多版本冲突/规则漂移 | 迁移已废弃功能 | 冻结基线 v0.2.73 + 坊市 v1.1；每个系统开工前以代码和最新设计双确认；废弃规则列清单 |
| 素材版权/水印/AI 生成图 | 审核或法律风险 | P1 出素材权利清单；上线前替换/去水印；保留生成记录/授权凭证 |
| 广告/隐私/防沉迷/登录要求变化 | 提交审核被拒 | 平台能力实现抽象层；P5 前按最新官方文档做合规清单；不把旧 H5 的“无广告 SDK”文案带进新包 |
| 存档/配置数据差异 | 玩家存档损坏、数值错乱 | v7 schema 固定、迁移幂等、导入校验；源 H5 作为 oracle；存档备份/回滚 |
| 范围膨胀（联机、分享、支付、排行榜） | 首版延期 | 本方案明确不做；接口预留但不实现；先跑通单人完整循环 |

---

## 9. 开工前需确认/提供

1. **包体上限与目标包型**：请确认抖音官方的最新上限（源清单 4/20MB 与仓库旧方案 <100MB 冲突），以及是否接受“首包 + CDN 远程资源”方案；如果必须全包内，需先做资源极限压缩评估。
2. **外部账号/资源**：抖音 AppID、TTSDK/BGDT 版本、广告位 ID、测试账号与真机、是否需要登录/防沉迷/实名、CDN/域名（如用远程资源）。
3. **广告与隐私口径**：首版是否必须接 IAA 广告（按源项目决策是无内购 IAA）；若接，广告位和频控由谁提供；隐私/协议/适龄提示由谁最终确认。
4. **代码命名**：`Game/PangMen`、`UI/PangMen` 还是统一用 `Game/XiuXian`、`UI/XiuXian`？分支保持 `XiuXian` 不变。
5. **LianLian 去留**：新游戏启动后是否保留 LianLian 代码/manifest/包集合（作为参考）；建议当前阶段保留源码但不启动、不进入旁门构建包，待旁门验收后再决定清理。
6. **素材权利**：源图/AI 生成图/水印处理、字体授权、是否需要保留 `Public/Assets` 原文件仓库位置。
7. **发行前置**：软著/ICP/小游戏备案/自审自查等由运营侧推进；这些不阻塞技术 P0–P4，但会阻塞正式提审。

---

## 10. 下一步（实施中）

1. 移植分支 `feature/pangmen-port` 已建立；仍待合并/挑选 `origin/feature/minigame-step0` 的 WebGL 基建。当前主工作树 `unity-framework` 已切到 `XiuXian`，后续实现直接落在该分支，`feature/pangmen-port` 作为历史基线保留。
2. 执行 P0 spike：解决 XLua 自定义扩展；产出抖音新格式最小包；同时验证竖屏 750×1625 和 TTSDK 初始化。
3. P1 配置层与 P2 离线模拟已完成；P3 纵切片进行中：`PangMenStorage`/`PangMenGame`、序章/大厅/选关/准备/战斗五窗与模型已落，战斗 HUD、摇杆、建造升级、修门、倍速、结算、重开与退出接入，`PangMenBattle.prefab` 已生成；P4 挂机窗 `PangMenIdle` 与 `PangMenIdle.prefab`、师父问答窗 `PangMenMaster` 与 `PangMenMaster.prefab`、图鉴窗 `PangMenCodex` 与 `PangMenCodex.prefab`、设置窗 `PangMenSettings` 与 `PangMenSettings.prefab`、坊市/储物袋窗 `PangMenMarket` 与 `PangMenMarket.prefab` 已接入大厅。业务规则与 UI 控制优先写 Lua，C# 仅保留地图渲染（`PangMenBattleBoard`）/平台/构建辅助；保持 `XiuXian` 当前代码可随时回退。
4. 下一步在 Unity Editor/真机做 P3 手动走查（序章→选职业→大厅→选关→准备→抢房→战斗→结算→回大厅，杀进程重开验证存档恢复），并验证 P4 挂机窗的开始/自定义时长/领取/取消/自动停止、师父问答窗的提问/追加问答链、图鉴窗的三页签/详情弹窗、设置窗的开关/滑条/导入导出/重置/协议弹窗，以及坊市/储物袋窗的页签/货架/购买/暂存/入袋/移动/交换/合成/售卖/丢弃/升级/整理与两种布局；任何阶段不把 GM、xlsx/SheetJS、SLG 网络依赖带进正式包。
5. LianLian 作为可运行参考小游戏暂留源码，启动链已切到 PangMen；若后续确认不再需要，再整模块清理，不阻塞 P3。

---

## 11. UI 一致性（P3 追加）

1. 目标：Unity 端 UI 与 H5 `src/styles/main.css` 保持一致，不另做视觉风格。设计宽固定 750（H5 480 × 1.5625），`LayoutHelper.SetDesignSize` 设 `ScaleWithScreenSize` + `MatchWidthOrHeight` + `match=0`，1080×1920 下画布为 750×1333.3。
2. 工具链：`Assets/Editor/PangMen/PangMenUiKit.cs` 提供主题色、`Px(css)` 换算、九宫格圆角/渐变/胶囊贴图与 `Node/Img/Round/Txt/Button/Border/Separator` 工厂；`PangMenArtSetup.cs` 生成 `Assets/_Art_PangMen/UIKit/*` 与程序化头像；`PangMenLobbyPrefabBuilder.cs` 逐窗生成 `Assets/Main/Prefabs/UI/PangMen/*.prefab`，`PangMenUiPrefabGenerator` 菜单 `PangMen/Generate UI Prefabs` 统一重建。
3. 大厅已按 H5 重做（`PangMenLobby.prefab` + `PangMenLobbyView/Model/Ctrl`）：顶栏 12/10 padding 的头像 50、名字 17/境界 12/道行 11、右上胶囊灵石（padding 5 12，13/15 字号）；主区左竖排职业标（19 号、min-height 96、`rgba(18,21,24,.72)`）、居中立绘 300×380、右侧 76 宽 6 个导航按钮（36.8 高、gap 8）；底部「开始游戏」`min(240px,70%)`、22 号字距 8、金边渐变；职业栏 5 槽 54 高、gap 6，锁定/未开放 0.6 透明。
4. 弹窗按 H5 分两类：`center-box`（开始游戏/黄粱/头像/设置/GM）宽 `min(320px,100%-40px)` 居中 12 圆角；`sheet`（坊市/图鉴/师父/挂机/职业）全宽底部抽屉、上圆角 14。开始游戏弹窗高度随「境界突破」或道行提示的出现/缺失动态收缩，黄粱按行数自适应，均在 Lua 侧改 `RectTransform.sizeDelta`。
5. 提示条统一用大厅内 `Toast` 节点（底部 96px、1.6s 淡出），不复用 `UICommonMessageBar`（其 prefab 与旧代码 `doTween/Text` 节点不一致，会刷错误）。
6. 其余窗口（序章/选关/准备/战斗/挂机/师父/图鉴/设置/坊市）沿用旧扁平坐标，需按同一套 `Px` 换算与 H5 类名逐个重排，优先级：序章 → 选关/准备 → 战斗 HUD → 挂机/师父/图鉴/设置/坊市。
7. 预制体生成器按窗口拆分完成：`PangMenStoryPrefabBuilder`、`PangMenLobbyPrefabBuilder`、`PangMenSettingsLevelsPrefabBuilder`、`PangMenReadyBattlePrefabBuilder`、`PangMenIdleMasterCodexPrefabBuilder`、`PangMenMarketPrefabBuilder` 各管一到三个窗口，`PangMenUiPrefabGenerator` 只保留菜单入口与调用顺序；H5 样式与 Unity 像素对照表落在 `Docs/pangmen-h5-ui-spec.md`（H5 480 宽 → Unity 750 设计宽，×1.5625）。
8. H5 UI 底图通过 `PangMenH5ArtImporter`（菜单 `Tools/DSH/Import H5 UI Backgrounds`）从 H5 仓库 `Public/Assets/Images/UI` 导入到 `Assets/_Art_PangMen/UI`（`board-bg-clean.png`/`board-bg-clean2.png`/`lair-mist-alpha.png`/`main-ui-bg.png`），序章背景按 CSS `background-size: cover` 等比铺满再由 `RectMask2D` 裁剪，并叠加中心亮、四周暗的压暗层。
9. 运行期框架修正（窗口栈相关）：`UIManager` 对 `PangMen` 前缀窗口跳过连连看引导门禁（`GuideManager:IsCanOpenUI` 会把 Normal 层窗口挡在门外，导致准备→战斗切不过去）；`PangMenGame` 进准备/战斗时只隐藏大厅视图（`SetLobbyVisible`）而非销毁窗口，返回大厅时复用同一窗口并补一次 `RefreshView`（销毁重建会出现空屏）；`PangMenLobbyView` 的子节点显隐助手改名 `SetChildActive`（原名 `SetActive(component, active)` 覆盖了基类 `SetActive(active)`，框架调用 `View:SetActive(false)` 时把布尔当组件用而抛错，这也是之前退出战斗黑屏的根因）。
10. 文本细节：TMP 静态字体缺 `✓`(U+2713)，统一改用 `√`(U+221A)；CJK 截首字用 `PangMenFormat.first`（`string.sub` 按字节切会切出乱码方块）；图鉴未解锁卡只显示 `?` 不泄露条目名。
11. 走查结论（Editor 竖屏 1080×1920）：序章 → 选职业 → 大厅 → 开始游戏 → 黄粱 → 准备 → 战斗 → 退出回大厅全链路 0 Unity/Lua 报错，`Tools/DSH/Dump All PangMen Prefabs` 重建 10 个预制体亦为 `errors=0`。已知未做/差异：无楷体字体（统一 `NotoSansSC-Bold SDF`）；图鉴卡片网格不可滚动；设置面板固定高度，"关于"页尾部留白；战斗内角色名/血条/房间描边/蒲团光效/打坐头像/投射物/技能特效尚未补；`Graphy` 左上角 FPS 叠层是编辑器调试件，不属于任何 PangMen 节点。
12. 战斗美术接入：`PangMenH5BattleArtImporter`（菜单 `Tools/DSH/Import H5 Battle Sprites`）从 H5 仓库 `Public/Assets/Images` 导入 `Players/player_move_4dir8f.png`（4 方向 8 帧，按 H5 `planSheet` 160 格/4 边距/统一缩放 0.6386555）、`Monsters` 6 种怪物各 1 张 8×8 序列帧 + 1 张单帧头像，以及 `Cushion`/`Door`/`Formation`/`Ore`/`Shrine`/`Talismans` 建筑图到 `Assets/_Art_PangMen/`；`PangMenBattleArtBuilder` 扫描这些目录生成 `Assets/_Art_PangMen/PangMenBattleArt.asset`（`PangMenBattleArt` ScriptableObject，76 项，含 `board-bg-clean2.png` 背景与 `lair-mist-alpha.png` 雾气）；`PangMenBattleBoard` 按 H5 层级（背景 → 地形 → 门 → 建筑/蒲团 → 怪物 → 角色 → 雾 → 选中框）渲染，`PangMenBattleModel.entities` 输出 `art` 字段，`Tools/DSH/Build PangMen Battle Art Registry` 与 `PangMen/Regenerate Battle Prefab Only` 可重建。已核对：幻境背景、木门、阵法、蒲团、角色与怪物 8 方向序列帧均已在运行时使用。


---

