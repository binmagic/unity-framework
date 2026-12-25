# Game/
> L2 | 父级: ../../../CLAUDE.md

游戏业务代码根，承接母工程被移除的 `Slg/`、`Scene/` 顶层目录位置。当前包含可运行的 `LianLian/` 参考小游戏与 `PangMen/` 迁移模块；`PangMen` 已落配置层、形状算法与 Profile/StorageBag/随机数、Settlement/ReadyRoom/Map/Commands/Room/BuildingFunctions/Battle/AI/Monster、Market/Codex/Plot/Guide/Idle 等 P2 纯逻辑，以及 P3 的 Storage/Game 启动服务、序章/大厅/选关/准备/战斗窗口与模型，P4 的挂机、师父问答、图鉴、设置与坊市/储物袋窗口已接入。

## LianLian 规划
`Game/LianLian/` 保留完整可运行的连连看业务与数据层，作为 UI/玩法参考实现；启动入口已切到 PangMen，默认不再拉起 LianLian，若确认不需要可在后续清理阶段整模块删除。
- `Game/LianLian/Manager/`：业务管理器（如 LianLianManager），遵循与顶层 DataCenter 一致的 OOP/生命周期/命名规则——`BaseClass(name, super)`，类名=文件名=变量名，`__init` 建字段 / `__delete` 一一置 nil；单例管理器继承 Singleton 用 GetInstance()
- 关卡/棋盘/匹配等子系统按职责在 `Game/LianLian/` 下分目录承载
- 窗口不放这里：连连看 UI 走顶层 `UI/`，前缀 `UI.LianLian.`，先在 `UI/Config/UIWindowNames.lua` 登记名字、`UIConfig.lua` 注册路由
- 数据类若需全局访问，管理器可注册进顶层 `DataCenter/`（Managers 表 + ---@field），或由 LianLianManager 自持

## PangMen 迁移模块
- 配置表由 `Tools/PangMenConfig` 从 15 张 xlsx 生成到 `Assets/Main/DataTable/Lua/LuaDatatable/PangMen_*.lua`，表名注册在 `Global/EnumType.lua` 的 `TableName`。
- `Game/PangMen/Config/`：运行时配置访问层，入口 `PangMenConfig` 单例；通过 `LocalController` 懒加载 `PangMen_*` 表，再按 H5 `core/config.js` 的语义做索引/派生/解析/校验。
- `Game/PangMen/DataCenter/`：纯数据与算法模块，已落 `PangMenShape`、`PangMenProfile`（存档 v7/迁移/经济/职业/坊市/挂机/结算）、`PangMenStorageBag`（占格/移动/合成/售卖/升级）、`PangMenMarket`（坊市 UI 数据源）、`PangMenCodex`（图鉴 UI 数据源）、`PangMenEmitter`、`PangMenRng`、`PangMenMarketRoll`。
- `Game/PangMen/Services/`：跨模块服务，已落 `PangMenPlot`（剧情事件链/一次性触发/UI 动作识别）、`PangMenGuide`（师父引导状态机/高亮/定时器回调）、`PangMenIdle`（挂机 UI 预览与开始/领取/取消/自动停止判定）、`PangMenStorage`（存档落盘适配）与 `PangMenGame`（P3/P4 启动/窗口编排单例）。
- `Game/PangMen/Simulation/`：战斗与准备纯逻辑，已落 `PangMenSettlement`（掉落三段清单/胜负结算桥）、`PangMenReadyRoom`（机器人准备顺序/窗口/开局锁）、`PangMenMap`（关卡地图/洞府摆放/寻路）、`PangMenCommands`（输入指令校验/规范化）、`PangMenRoom`（洞府房间/建造/光环/修门）、`PangMenBuildingFunctions`（建筑功能注册表）、`PangMenMonster`（怪物状态机）、`PangMenAi`（AI 指令源）、`PangMenBattle`（对局主控）；后续按迁移方案继续。
- UI 不放这里：旁门 UI 走顶层 `UI/`，前缀 `UI.PangMen.`。
- 迁移方案与阶段进度见 `Docs/pangmen-xianlu-unity-douyin-migration-plan.md`。

## 成员清单
- `PangMen/Config/PangMenConfig.lua`：配置单例，表索引、派生数据（资源/道具/建筑/境界/关卡/怪物/职业/商店/合成/洞府）、解析函数与配置校验；测试见 `Tools/PangMenConfig/test-config.lua`。
- `PangMen/DataCenter/PangMenShape.lua`：储物袋形状解析/旋转/外轮廓/中心格算法，返回 `{ rows, w, h, cells, key }`。
- `PangMen/DataCenter/PangMenProfile.lua`：存档 v7 与 v3–v6 迁移、灵石/道行/职业/储物袋/坊市/暂存架/临时背包/挂机/图鉴/设置/结算规则，事件基类为 `PangMenEmitter`。
- `PangMen/DataCenter/PangMenStorageBag.lua`：储物袋视图与操作，负责占格、移动/交换、合成、售卖、暂存/临时背包落位、升级和自动整理。
- `PangMen/DataCenter/PangMenMarket.lua`：坊市 UI 数据源，负责页签商品、按轮次货单、价格/限购/持有/品质/免费刷新与名称查询。
- `PangMen/DataCenter/PangMenCodex.lua`：图鉴 UI 数据源，负责怪物 baseId 归组、职业×境界分组、珍宝条目及解锁/文案字段。
- `PangMen/DataCenter/PangMenEmitter.lua`：`on/off/emit` 轻量事件基类，`on` 返回取消订阅闭包。
- `PangMen/DataCenter/PangMenRng.lua`：mulberry32 确定性随机源，提供 `next/int/range/pick/chance/shuffle/state/setState/randomSeed`。
- `PangMen/DataCenter/PangMenMarketRoll.lua`：FNV-1a 货单种子与加权放回抽样。
- `PangMen/Util/PangMenTime.lua`：毫秒时间戳与本地 `YYYY-M-D` 日期串。
- `PangMen/Util/PangMenJson.lua`：纯 Lua JSON 编解码（存档导出/导入）。
- `PangMen/Util/PangMenBit.lua`：32 位无符号算术，规避 Fengari/32 位整数溢出。
- `PangMen/Util/PangMenFormat.lua`：UI 表现层数字/名称格式化，对齐 H5 `formatNum`（万/亿）、玩家名与 id 文本化。
- `PangMen/Services/PangMenStorage.lua`：存档存储适配器，Unity 下写 `PlayerPrefs`，离线测试退回进程内表存储。
- `PangMen/Services/PangMenGame.lua`：P3/P4 启动与窗口编排单例，持有配置/档案/剧情/引导/坊市/储物袋/图鉴/挂机服务并分流序章/大厅，同时负责战斗创建/结算/重开/返回大厅与挂机/师父问答/图鉴/设置/坊市/储物袋窗口开闭，导入或重置存档后关闭设置与大厅并重新分流。
- `PangMen/Services/PangMenPlot.lua`：剧情服务，按 trigger/nextTrigger 收集线性演出、识别 `PopUp*` 动作、一次性触发与高亮别名。
- `PangMen/Services/PangMenGuide.lua`：师父引导状态机，负责剧情链/单句入队、一次性/本局去重、逐句推进/跳过、定时器与 UI 回调。
- `PangMen/Services/PangMenIdle.lua`：挂机服务，负责速率/状态/可负担轮数、预设时长、预览文案、开始/领取/取消/自动停止判定与 `formatDuration`。
- `PangMen/Simulation/PangMenSettlement.lua`：结算掉落分发（储物袋→临时背包→丢失）与 `settleBattle` 胜负结算桥。
- `PangMen/Simulation/PangMenReadyRoom.lua`：准备房间，按关卡座位数布座、机器人准备时序与真人准备后的窗口压缩、全员就绪开局锁。
- `PangMen/Simulation/PangMenMap.lua`：关卡地图，按洞府 `gridArray` 盖墙/内部/蒲团/门，提供房间/格子查询、BFS 寻路、出生点附近地面格与校验告警。
- `PangMen/Simulation/PangMenCommands.lua`：模拟层输入指令校验/规范化，覆盖 move/steer/build/upgrade/repair。
- `PangMen/Simulation/PangMenRoom.lua`：洞府房间，入住、门/蒲团、建造升级、资源收支、光环与修门技能、建筑 tick。
- `PangMen/Simulation/PangMenBuildingFunctions.lua`：建筑功能注册表（产资源/门血量/炮塔/修复/减速/射程/攻速/符箓事件）与 `cellDist`。
- `PangMen/Simulation/PangMenMonster.lua`：怪物状态机，追击未入住角色、寻路攻门、技能、破门入室、拆建筑、攻蒲团、逃离回血与放弃换房。
- `PangMen/Simulation/PangMenAi.lua`：AI 指令源，按 `player.profile` 抢房、门告急修门、自动建造/升级，所有动作经 `battle:submit`。
- `PangMen/Simulation/PangMenBattle.lua`：对局主控，抢房→准备→战斗→结算、玩家/AI/怪物更新、建筑事件分发、固定步长、指令日志与 `fingerprint()`。
- `LianLian/`：完整可运行的参考小游戏（Config/DataCenter/Special），当前不参与 PangMen 启动链，保留待清理决策。

[PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
