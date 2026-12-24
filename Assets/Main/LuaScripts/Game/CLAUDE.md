# Game/
> L2 | 父级: ../../../CLAUDE.md

游戏业务代码根，承接母工程被移除的 `Slg/`、`Scene/` 顶层目录位置。当前包含 `LianLian/` 预留脚手架与 `PangMen/` 迁移模块；`PangMen` 已落配置层与形状算法，后续模拟层按迁移方案继续。

## LianLian 规划
将在 `Game/LianLian/` 下落地连连看业务模块：
- `Game/LianLian/Manager/`：业务管理器（如 LianLianManager），遵循与顶层 DataCenter 一致的 OOP/生命周期/命名规则——`BaseClass(name, super)`，类名=文件名=变量名，`__init` 建字段 / `__delete` 一一置 nil；单例管理器继承 Singleton 用 GetInstance()。AppStartupLoading 末态已预约 `require "Game.LianLian.Manager.LianLianManager"` 并 GetInstance()
- 关卡/棋盘/匹配等子系统按职责在 `Game/LianLian/` 下分目录承载
- 窗口不放这里：连连看 UI 走顶层 `UI/`，前缀 `UI.LianLian.`，先在 `UI/Config/UIWindowNames.lua` 登记名字、`UIConfig.lua` 注册路由
- 数据类若需全局访问，管理器可注册进顶层 `DataCenter/`（Managers 表 + ---@field），或由 LianLianManager 自持

## PangMen 迁移模块
- 配置表由 `Tools/PangMenConfig` 从 15 张 xlsx 生成到 `Assets/Main/DataTable/Lua/LuaDatatable/PangMen_*.lua`，表名注册在 `Global/EnumType.lua` 的 `TableName`。
- `Game/PangMen/Config/`：运行时配置访问层，入口 `PangMenConfig` 单例；通过 `LocalController` 懒加载 `PangMen_*` 表，再按 H5 `core/config.js` 的语义做索引/派生/解析/校验。
- `Game/PangMen/DataCenter/`：纯数据与算法模块，当前 `PangMenShape` 迁移自 `core/shape.js`；后续 `Profile`、`StorageBag`、`Market` 等按迁移方案落在这里或 `Simulation/`。
- UI 不放这里：旁门 UI 后续走顶层 `UI/`，前缀 `UI.PangMen.`。
- 迁移方案与阶段进度见 `Docs/pangmen-xianlu-unity-douyin-migration-plan.md`。

## 成员清单
- `PangMen/Config/PangMenConfig.lua`：配置单例，表索引、派生数据（资源/道具/建筑/境界/关卡/怪物/职业/商店/合成/洞府）、解析函数与配置校验；测试见 `Tools/PangMenConfig/test-config.lua`。
- `PangMen/DataCenter/PangMenShape.lua`：储物袋形状解析/旋转/外轮廓/中心格算法，返回 `{ rows, w, h, cells, key }`。
- `LianLian/`：暂无 .lua 文件，保留规划。

[PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
