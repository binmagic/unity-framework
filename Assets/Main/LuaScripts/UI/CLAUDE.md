# UI/
> L2 | 父级: ../../../CLAUDE.md

UI 窗口配置与 MVC 实现层。`Config/` 下的两张路由表把窗口名映射到 Config 类路径，供 UIManager:OpenWindow 使用；`LianLian/` 为保留的参考小游戏窗口，`PangMen/` 为迁移中的旁门窗口（P3 已落序章/大厅/选关/准备/战斗，P4 已落挂机/师父问答/图鉴/设置/坊市储物袋）。

## 注册规则
- UIWindowNames.lua：格式 `Name = "Name",`（key 与 value 同名），新增窗口先在此登记
- UIConfig.lua：格式 `[UIWindowNames.XXX] = "UI.路径.Config",`，据此定位窗口 Config 类
- Config 路径前缀仅允许 `UI.`，连连看窗口统一用 `UI.LianLian.` 前缀，禁止自创命名空间
- 窗口 Lua 放 UI/ 下，不可新建顶层目录
- 识图工具生成的窗口放 UI/Generated/，路由前缀 UI.Generated.，登记行写在两张表的「识图生成」锚点之间

## 成员清单
Config/UIWindowNames.lua: 窗口名常量表，ConstClass 只读并注入全局；按名引用窗口避免硬编码字符串；含识图工具锚点
Config/UIConfig.lua: 窗口路由表，ConstClass 只读，窗口名→Config 类 require 路径（连连看统一 UI.LianLian.XXX.Config）；含识图工具锚点
Generated/: 识图工具产物目录，每个窗口一套 Config/View/Ctrl，不手写业务
LianLian/: 保留的连连看窗口（MVC），当前不参与启动链
PangMen/: 旁门迁移窗口，按 `Story/`、`Lobby/`、`Levels/`、`Ready/`、`Battle/`、`Idle/`、`Master/`、`Codex/`、`Settings/`、`Market/` 分目录，每窗一套 Config/View/Ctrl/Model；`PangMenStoryModel`、`PangMenLobbyModel`、`PangMenLevelsModel`、`PangMenReadyModel`、`PangMenBattleModel`、`PangMenIdleModel`、`PangMenMasterModel`、`PangMenCodexModel`、`PangMenSettingsModel`、`PangMenMarketModel` 为可离线测试的纯数据快照

[PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
