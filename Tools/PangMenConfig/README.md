# PangMen 配置构建

本目录存放《旁门仙路》v0.2.73 的 15 张 xlsx 配置源表与构建期转换脚本。

- `Configurations/`：源表副本（唯一源表，UTF-8 xlsx）
- `build-config.mjs`：校验并生成 Lua 表
- `xlsx-io.mjs`：xlsx 读写与结构校验
- `test-config.lua`：用 fengari（Lua 5.3）加载生成表与 `PangMenConfig`，覆盖配置数量、派生数据、解析函数和形状算法
- `test-p2.lua`：用 fengari 回归 P2 纯逻辑层（Emitter/Time/Json/Bit/Rng/MarketRoll/Profile/StorageBag/Settlement/ReadyRoom/Map/Commands/Room/BuildingFunctions/Battle/AI/Monster/Market/Codex/Plot/Guide/Idle），466 项断言；含存档 v7 迁移、储物袋整理/合成/售卖/升级、结算掉落三段清单、准备房间时序、地图生成/寻路、输入指令规范化、洞府建造/光环/修门/建筑功能、战斗流程/指令/AI 建造/怪物攻门与攻蒲团、坊市页签货单/价格/限购/持有/品质、图鉴/挂机数据源、剧情事件链与师父引导状态机，以及 P3 UI 模型（大厅/序章/选关/准备）的字段快照，并与 H5 oracle 对齐
- `test-p3.lua`：用 fengari 回归 P3 战斗界面模型与启动编排，47 项断言；覆盖 HUD 阶段/资源/门耐久、地图格与实体串、镜头中心、建造/升级快照、结算文案、PlayerPrefs 适配器内存回退，以及序章/大厅/准备/战斗/重开/返回大厅的窗口编排
- `test-p4.lua`：用 fengari 回归 P4 挂机/师父问答/图鉴/设置/坊市储物袋界面模型与窗口编排，132 项断言；覆盖挂机速率/余额/预设/自定义分钟解析/预览/进度/可领/领取/取消/自动停止、H5 同文案提示，师父问答初始台词/问题筛选/整条问答链，图鉴三页签/怪物-职业-珍宝卡片/锁定与解锁图标，设置首页摘要/声音与体验状态/协议与反馈文本/导入导出提示，坊市页签/货架卡片/详情/购买数量、储物袋容量/格子快照/暂存与临时袋/详情/出售/升级文案，以及 `PangMenGame` 的挂机/师父/图鉴/设置/坊市/储物袋窗开闭
- 生成产物：`Assets/Main/DataTable/Lua/LuaDatatable/PangMen_*.lua`

## 使用

```powershell
npm install
node build-config.mjs check
node build-config.mjs build
node build-config.mjs verify
npm test
```

`npm test` 依赖已安装的 `fengari-node-cli`；它不启动 Unity，直接校验生成表与 P2/P3/P4 纯逻辑及 UI 模型在 Lua 运行时的行为。`verify` 会重新生成到临时目录并与仓库内产物逐字节比较。

生成产物不要手改；修改配置请改 xlsx 后重新生成。
