# Mahjong 连击、连击倍率（×1.5 / ×2）与星级结算 · 重新设计

> 基线代码：`mahjong` 分支 `b7b024e`（全 Lua 麻将玩法）
> 输入文档：`配对消除_抽象规则与数值表说明.md`（§3 计分、§4 连击与倍率、§5 星级结算）
> 状态：**已实现（待 Unity 实机验证）**。规则、数值、`mahjong_config` 导出、Lua 逻辑与胜利弹窗星标节点已按本文落地；Lua 层行为与 100 关数值已离线校验。
> 适用范围：本项目 4 格牌槽配对消除（`MahjongGame`），**暂不考虑模式 / 有相相关设计**；只保留唯一一套数值口径，不新增 CSV 表。
> 若后续需要「有相 / 无相」的有无设定，仅预留一个 **GM 开关，默认没有（0）**，见 §2.3；它不参与连击、倍率、星级运算。

---

## 0. 结论速览

| 模块 | 重新设计后的口径 | 与现状的关系 |
| --- | --- | --- |
| **连击** | 一局内**连续成功消除的对数**，无时间窗；点牌入槽、被遮挡点击、提示、洗牌、自动洗牌救援均不断连；撤销按快照整体回退；仅「牌槽满判负」「无安全可点判负」「重开关卡」清零 | 保留现状无时间窗、道具不断连、撤销回退；补齐 `nomoves` 判负的断连缺口 |
| **连击倍率** | `1 连 ×1.0 / 2 连 ×1.5 / 3 连起 ×2.0（封顶）`，从 4 连起每多一连固定 `+40`，`match_score_max = 600` 硬封顶 | 在现有 `240 + 40 × combo` 上重构为「倍率 × 固定加分」两段式，复用全部 3 个既有常量，新增 2 个倍率键 |
| **星级结算** | 仅通关结算；`base_total = 开局对数 × 240`；阈值 `ROUND_HALF_UP(base_total × ratio)`，`ratio = 1.05 / 1.20 / 1.45`；通关保底 1 星，未通关 0 星 | 全新能力；`base_total` 由现有关卡牌位数直接推导，不依赖原文档的牌型配比派生表 |
| **模式 / 有相** | **本期不设计**；仅预留 GM 开关 `gm_mode_switch`，默认 `0`（没有），非 GM 恒为 0 | 不产生任何模式分支、不影响上述三套公式 |

---

## 1. 现状核对：原文档假设 vs 本项目代码

原文档是「抽象配对消除 + 11 张 CSV」的通用设计，与本项目实际实现存在结构性差异。重设计必须先钉死这些差异，否则倍率与星级无法落地。

| 维度 | 原文档假设 | 本项目现状（代码证据） | 重设计处理 |
| --- | --- | --- | --- |
| 核心动作 | 点两张 `pairKey` 相同的牌直接成对消除 | 点一张自由牌飞入**顶部 4 格牌槽末尾**，仅**槽内相邻**两张可配对消除并左移连锁；槽满即负（`MahjongGame.lua:5-10, 426-452`） | 连击按「一对消除」计次，与槽内连锁、星牌奖励同源 |
| 计分公式 | `weight.base_score × combo_multiplier + combo_flat_bonus`，按牌型分 100/150/200 | `min(240 + 40 × combo, 600)`，`combo` 为**加分前**的连击计数（0-based）；所有牌型同分（`MahjongData.lua:83-90, 101-103`） | 保留 240 / 40 / 600 三常量，引入 ×1.5 / ×2.0 倍率档 |
| 连击窗口 | `combo_window.csv`，按毫秒倒计时 | **无时间窗**，无 Update 计时；连击只由 `OnMatch` 累加、`OnFailedMatch` 清零（`MahjongGame.lua:120, 365, 373, 477`） | 不引入时间窗（见 §2.1） |
| 模式 / 有相设定 | `game_mode.csv`（模式开关）+ `combo_break.csv`（模式×事件矩阵） | 无模式概念；提示、洗牌、撤销均不断连；撤销回退 `score + combo`（`MahjongGame.lua:282-292, 645-683`） | **本期不设计模式分支**；固化为唯一一套断连矩阵（§2.2），有无设定仅预留 GM 开关默认没有（§2.3） |
| 得分来源 | `score_source.csv` 四列布尔（倍率/加分/星级/榜单） | 只有 `self.data.score` 一个来源，无通关奖励、广告、礼盒、榜单分 | `pairTotal ≡ levelScore`，不需要四列布尔 |
| 关卡基准分 | `level_star.csv` 派生表，`pairs_unique×100 + pairs_group×150 + pairs_special×200` | 100 关牌位来自 `mahjong_level_cell`，牌数为**偶数 50–144**（即 25–72 对），无牌型配比字段 | `base_total = 开局对数 × match_score_base`，运行时推导 |
| 配置载体 | 11 张 CSV / datatable | 单一键值数值表 `mahjong_config.xlsx`（`id / key / value#number`），经 `MahjongConfig.GetNumber` 读取（`MahjongConfig.lua:46-70`） | 全部新常量追加到现有表，不新建表 |
| 星级 / 存档 | `star_rule.csv` + 三档分值 | 无星级；`OnWin` 仅 `PassLevel()` + `SaveLevelScore()` 写 `mk_score_list`（`MahjongGame.lua:703-709`）；胜利弹窗只显示分数与 "EXCEPTIONAL!"（`MahjongWinView.lua:42-55`） | 新增星级计算 + `mk_mahjong_stars` 存档 + 弹窗展示 |

---

## 2. 连击规则（Combo）

### 2.1 定义与计次

```
combo_level = self.data:GetCombo() + 1        -- 1-based，用于倍率查档
OnMatch()   → self.data.combo = self.data.combo + 1
OnFailedMatch() → self.data.combo = 0
```

- **计次单位**：每消除**一对**计 1 次，与来源无关：
  1. 点击后牌槽相邻配对（`ResolveTrayPairs`，`MahjongGame.lua:426-452`）产生的每一对，含**一次点击触发的连锁消除**（多对连续计次）；
  2. 星牌奖励消除（`TriggerStarBonus`，`MahjongGame.lua:460-493`）从棋盘直接消掉的每一对，**同样累加连击**（沿用现状，星牌即「连击加速器」）。
- **为什么保留 0-based 内部存储**：`MahjongData:GetCombo()` 与 `MahjongBoard:Snapshot(score, combo)` 已按 0-based 存档与撤销回滚，改造只在 `CalcMatchScore` 内部做 `+1` 换算，不动 `OnMatch` / `Undo` / 快照结构。
- **不引入时间窗**：4 格牌槽玩法中玩家常需长时间观察遮挡与翻牌规划；毫秒窗口会惩罚思考，且需要新增每帧 Update 与暂停处理（跨窗口弹窗、切后台），与本项目现有零计时玩法不符。连击压力由「槽满判负」自然提供：一旦点错导致槽满，连击归零。

### 2.2 断连矩阵（唯一口径，取代原 `combo_break.csv`）

| 事件 | 是否断连 | 分数处理 | 代码落点 / 改造 |
| --- | --- | --- | --- |
| 成功消除一对（含槽内连锁、星牌奖励） | 否，`combo + 1` | 按 §3 计分 | `MahjongGame.lua:364-365, 477-478` 保持 |
| 点牌入槽但未形成消除 | 否 | 不变 | 现状如此 |
| 点击被遮挡 / 不可选牌 | 否（仅抖动 + 音效） | 不变 | `MahjongGame.lua:307-314` 保持 |
| 使用提示 `UseHint` | 否 | 不变 | `MahjongGame.lua:590-610` 保持 |
| 主动洗牌 / 无解自动洗牌救援 | 否 | 不变 | `MahjongGame.lua:395-415, 613-642` 保持 |
| 撤销 `Undo` | **按快照恢复** `combo` | **按快照恢复** `score` | `MahjongGame.lua:282-292, 662-663` 保持；撤销是「时间回退」，不是「断连 + 扣分」 |
| 牌槽满且无相邻可消对 → 判负 | **是**，`combo = 0` | 保留已得分 | `MahjongGame.lua:373` 已调用 `OnFailedMatch` |
| 无安全可点牌且洗牌救援失败 → 判负 | **是**，`combo = 0` | 保留已得分 | `MahjongGame.lua:406-414` **需补调** `OnFailedMatch()` |
| 重开 / 切换关卡 `LoadLevel` | **是**，`combo = 0` | 分数归零 | `MahjongGame.lua:119-120` 保持 |
| 通关 `OnWin` | 不复用 | 结算星级 | `MahjongGame.lua:703-709` 扩展 |

> 与原文档差异：原文档「模式 × 事件」的断连矩阵本期不纳入；所有玩家共用上表唯一一套低压力规则，用星级（§4）承担区分玩家水平的作用。

### 2.3 GM 预留开关：模式 / 有相有无（默认没有）

本期**不设计**任何模式分支或「有相 / 无相」玩法规则，只预留一个开关占位，避免日后改动牵动计分与星级：

| 项 | 约定 |
| --- | --- |
| 配置键 | `gm_mode_switch = 0`（`mahjong_config`，`0` = 没有 / 关闭；`1` = 仅 GM 调试开启） |
| 默认值 | **0（没有）**；正式玩家永远读不到开启态 |
| GM 闸 | 仅 `LuaEntry.Player:GetGMFlag() > 0`（`PlayerInfo.lua:40-41`、`LocalController.lua:251` 已有 GM 判定先例）或 GameAgent `gm.*`（`Registry.AllowGm`）允许切换；非 GM 读取恒返回 `0` |
| 对玩法的影响 | **无**。开关不参与 §2.1/§2.2 连击、§3 倍率、§4 星级任何公式；不新增 EventId、不新增表、不写存档 |
| 后续启用条件 | 若将来确定「有相 / 无相」的具体定义，再单独出设计并只在此 GM 开关下灰度验证；正式口径仍以默认 `0` 为准 |

明确**不做**的四件事：不做 `game_mode.csv` 类模式表；不做模式 × 事件断连矩阵；不做多套倍率 / 星级阈值；不做模式存档。

---

## 3. 连击倍率（×1.5 / ×2）

### 3.1 公式与档位

```
pairScore  = min( ROUND_HALF_UP( match_score_base × multiplier(combo_level)
                                 + flat_bonus(combo_level) ),
                  match_score_max )
levelScore = Σ pairScore                       -- 本项目唯一得分来源，无其它加成
```

| 连击档 `combo_level` | 倍率 `multiplier` | 固定加分 `flat_bonus` | 单对得分（base=240） | 等效倍率 |
| ---: | ---: | ---: | ---: | ---: |
| 1 连 | ×1.0 | 0 | 240 | 1.00 |
| 2 连 | **×1.5** | 0 | 360 | 1.50 |
| 3 连 | **×2.0** | 0 | 480 | 2.00 |
| 4 连 | ×2.0（封顶） | +40 | 520 | 2.17 |
| 5 连 | ×2.0 | +80 | 560 | 2.33 |
| ≥6 连 | ×2.0 | +40 × (level − 3) | **600（封顶）** | 2.50 |

约束：
- `multiplier` 硬封顶 `MAX_MULTIPLIER = 2.0`（配置键 `match_combo_mult_cap`，代码断言一次），与原文档「4 连起倍率封顶、靠固定加分继续奖励」同思路；
- 加分档默认从 4 连起算（`match_combo_flat_from = 4`），步长为现有 `match_score_combo_step = 40`；
- `match_score_max = 600` 作为单对硬上限，保证高分不爆炸；因此**等效倍率**最高可达 2.50，但**倍率字段**始终 ≤ 2.0，两者不可混称。

### 3.2 与现有配置键的映射（零浪费）

| 现有键 | 现值 | 新角色 |
| --- | ---: | --- |
| `match_score_base` | 240 | 倍率作用的唯一基数（所有牌型同值） |
| `match_score_combo_step` | 40 | 4 连起每多一连的固定加分步长 |
| `match_score_max` | 600 | 单对得分硬封顶 |
| `tray_capacity` | 4 | 不变 |

新增 2 个倍率键：`match_combo_mult_2 = 1.5`、`match_combo_mult_cap = 2.0`（3 连起取 cap）。`1 连`隐含 ×1.0，不单独配键。

### 3.3 手验示例（对齐原文档 §3.1）

6 对普通牌，稳定三连后断连一次再稳定三连：

| 序 | 连击档 | 倍率 | 基数 | 加分 | 得分 |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 1 | ×1.0 | 240 | 0 | 240 |
| 2 | 2 | ×1.5 | 240 | 0 | 360 |
| 3 | 3 | ×2.0 | 240 | 0 | 480 |
| 4 | 1 | ×1.0 | 240 | 0 | 240 |
| 5 | 2 | ×1.5 | 240 | 0 | 360 |
| 6 | 3 | ×2.0 | 240 | 0 | 480 |
| — | — | — | 合计 | — | **2160** |

基准分 `240 × 6 = 1440`，实得 2160 → 全程平均倍率 **1.50**，与原文档的 1.50 锚点完全一致（仅基数由 100 换成 240）。

### 3.4 与特殊牌的一致性

暗牌、星牌、任意牌、分类万能牌均**不设独立权重**：只要 `Board:CanMatch` 成立就按同一个 `GetMatchScore()` 计分并 `OnMatch()`。星牌触发的奖励对同样吃当前连击档（并继续把连击往后推），因此「凑星牌 → 奖励对 → 高连击」是本项目特有的正反馈链路，不需要原文档的 `W_RANK` / `score_weight.csv`。

---

## 4. 星级结算规则

### 4.1 定义

```
pairCount    = 开局棋盘牌数 / 2                -- mahjong_level_cell 牌位数，恒为偶数
base_total   = pairCount × match_score_base    -- 固定量，与连击、特殊牌、星牌奖励无关
star_n_门槛  = ROUND_HALF_UP( base_total × star_ratio_n )
判定         = 通关(棋盘空 且 牌槽空) 且 pairTotal ≥ star_n_门槛
保底         = 通关必有 1 星（guarantee_on_clear，不受 ratio_1 拦截）
未通关       = 0 星，只展示本局得分，不写星级存档
```

**为什么 `base_total` 不受星牌奖励影响**：星牌奖励每对从棋盘直接移除 2 张牌，与玩家手动消除消耗的是同一批牌；一局通关时「手动消除对数 + 奖励消除对数」恒等于 `开局牌数 / 2`。因此 `base_total` 在 `LoadLevel` 时一次算定即可，不会因星牌刷分而漂移。

`ROUND_HALF_UP` 固定为代码常量 `math.floor(x + 0.5)`（分值恒正）；`mahjong_config` 只有 `#number` 列，不放字符串枚举。

### 4.2 阈值锚定与 100 关实测校准

阈值锚定在**平均倍率**而非绝对分，让玩家能听懂「稳两连 / 稳三连」：

| 星级 | `star_ratio_n` | 对应的玩家行为 | 1 关示例（P=38，base=9120） |
| --- | ---: | --- | ---: |
| ★ | 1.05 | 通关即得（保底，ratio 仅作下限参考，不拦截） | 9576 |
| ★★ | **1.20** | 稳定两连即可达标 | 10944 |
| ★★★ | **1.45** | 稳定三连才过线，留容错 | 13224 |

> 为什么 ★★ 取 1.20 而不是原文档的 1.25：本项目连击从 ×1.0 起算，若关卡对数 `P` 为奇数，「稳定两连」的最后一对必然落在 ×1.0，平均倍率会掉到 `1.25 − 60/(240P)`（最低约 1.240）。用 1.25 会导致约半数关卡连「稳两连」都拿不到 2 星；1.20 则在全部 100 关都不误伤。

基于现存 100 关 `mahjong_level_cell`（牌数 50–144，即 **P = 25–72**）的全量离线复算：

| 玩家策略 | 平均倍率区间（100 关） | 对 1.20 阈值 | 对 1.45 阈值 |
| --- | --- | --- | --- |
| 全程单消（每次都断） | 1.0000 – 1.0000 | 100/100 不达标 | 100/100 不达标 |
| 稳定两连后断 | 1.2400 – 1.2500 | **100/100 达标** | 100/100 不达标 |
| 稳定三连后断 | 1.4800 – 1.5000 | 100/100 达标 | **100/100 达标** |
| 稳定四连以上 | 1.6400 – 1.6667 | 100/100 达标 | 100/100 达标 |

三档区分度干净，无需按关卡逐关维护 `level_star.csv` 派生表。上线后若需微调，只改 `star_ratio_2 / star_ratio_3` 两个键并重跑上表校验即可。

### 4.3 手验示例（P = 6，base_total = 1440）

| 打法 | pairTotal | 星级 | 说明 |
| --- | ---: | ---: | --- |
| 全程单消 | 1440 | ★ | 低于 1.05 参考线，靠通关保底给 1 星 |
| 稳定两连 ×3 | 1800 | ★★ | ≥ 1728（1.20），< 2088（1.45） |
| 稳定三连 ×2 | 2160 | ★★★ | ≥ 2088（1.45） |

### 4.4 结算、存档与 UI

- **结算时机**：`MahjongGame:OnWin()` 内先 `SaveLevelScore(lv, score)`（保持 `mk_score_list` 原语义不变），再算 `stars` 并写 `mk_mahjong_stars`（逗号分隔，索引 = 1-based 关卡号，取 `max(旧值, 新值)`），最后广播 `EventId.MahjongWin`。
- **查询方式**：`MahjongGame:GetStars()` → `MahjongWinCtrl:GetStars()`，胜利弹窗读取显示；**不新增 EventId**，不改 `EnumType.lua`。
- **UI 依赖**：`MahjongWin.prefab` 需补 3 个星标节点（由 `MahjongWinView:RefreshWindow` 按 `stars` 显隐）；`Greeting` 文案可按星级映射（1★ `GOOD!` / 2★ `GREAT!` / 3★ `EXCEPTIONAL!`，3 星文案与现状一致）。若 prefab 暂未补节点，星级仍正常计算与存档，仅弹窗不显示。
- **连击 / 倍率打击感飘字**（已实现，独立模块便于替换）：`Scene/Mahjong/MahjongComboFx.lua` 动态创建 TMP 文本，挂在 `MahjongPlay` 窗口根下，锚定「最后选中的牌」的世界坐标（`MahjongGame.lastPickWorldPos`），位置钳制在窗口内不出屏。2 连起弹出，0.78s 内完成「0.25 → 峰值（1.22~1.48）冲击白闪 + 顿挫回弹 → 稳定停留 → 上浮淡出」后自动销毁；连击档越高字号/颜色/冲击峰值越强，4 连起追加 `+40×(档-3)`，3 连起带随机激励词与随机倾角/抖动。多次未播完的连击通过候选偏移 + 最小中心距（130px）避让，最多同时 6 条，超限收掉最老一条；断连 / 重开 / 关窗清空。触发由 `MahjongGame.comboFxSeq`（每次成功消除与星牌奖励递增）驱动，避免普通 HUD 刷新重播；替换只需改 `MahjongComboFx.lua` 或 `MahjongPlayView:RefreshComboHud()`，原 `HeaderGui/ComboText` 节点已移除。

---

## 5. 配置落地（只改现有表）

在 `Assets/Resources/DataTables/mahjong_config.xlsx` 追加 7 行，导出后同步 `Assets/Main/DataTable/Lua/LuaDatatable/mahjong_config.lua` 生成物（本设计稿不执行导出）：

| id | key | value | 说明 |
| ---: | --- | ---: | --- |
| 8 | `match_combo_mult_2` | 1.5 | 2 连倍率 |
| 9 | `match_combo_mult_cap` | 2.0 | 3 连起倍率，`MAX_MULTIPLIER` 硬封顶 |
| 10 | `match_combo_flat_from` | 4 | 从第几连起加固定分（含） |
| 11 | `star_ratio_1` | 1.05 | 1 星下限参考（通关保底，不做拦截） |
| 12 | `star_ratio_2` | 1.20 | 2 星阈值比例 |
| 13 | `star_ratio_3` | 1.45 | 3 星阈值比例 |
| 14 | `gm_mode_switch` | 0 | 模式 / 有相有无的 **GM 预留开关，默认没有**；非 GM 恒为 0，不参与运算 |

**小数读取已核实**：`value#number` 经 `Tools/xlsx2json/lib/parser.js:254-265` 转 `Number(cell)`，导出 Lua 保留小数；`MahjongConfig.ensureConfig` 调 `line:getIntValue("value")`（`MahjongConfig.lua:55`），而 `LocalController:getIntValue` 实为 `tonumber(rValue)`（`LocalController.lua:153-161`），不做取整，因此 1.5 / 1.05 可直接读取。若后续读取层改为真整数截断，则全部改存千分比整数（1500 / 2000 / 1050 / 1200 / 1450）并在代码内除以 1000。

### 5.1 原文档 11 张表的取舍

| 原表 | 本项目处理 |
| --- | --- |
| `combo_level.csv` | 并入 `mahjong_config` 的 3 个倍率/加分键（固定 3 档） |
| `combo_window.csv` | **废弃**（无时间窗） |
| `combo_break.csv` | **废弃**（固定断连矩阵，代码内固化） |
| `star_rule.csv` | 并入 `mahjong_config` 的 3 个 `star_ratio_*` 键 |
| `level_star.csv` | **废弃**（`base_total` 运行时由牌位数推导，不维护派生表） |
| `game_mode.csv` | **本期暂缓**（模式 / 有相相关设计不做；仅 §2.3 预留 `gm_mode_switch`，默认 `0`） |
| `score_source.csv` / `score_weight.csv` / `tile_rule.csv` / `tile_rule_mode.csv` / `global_param.csv` | **不适用**（无多来源、无牌型权重、单键值表已覆盖全局参数） |

---

## 6. 代码改动落点（实施清单）

| 文件 | 改动 | 不改的部分 |
| --- | --- | --- |
| `Assets/Resources/DataTables/mahjong_config.xlsx`（+ 生成 Lua） | 追加 §5 的 7 行（含 `gm_mode_switch = 0`） | 原 7 行键名与值 |
| `Assets/Main/LuaScripts/DataCenter/Mahjong/MahjongData.lua:83-114` | `CalcMatchScore(combo)` 改按 §3.1 倍率档 + 固定加分；新增 `GetComboLevel()` / `GetComboMultiplier()`；新增 `mk_mahjong_stars` 读写与 `GetGmModeSwitch` / `SetGmModeSwitch` | `OnMatch` / `OnFailedMatch` / `SetCombo` / `GetCombo` / `GetMaxLevelScore` 签名 |
| `Assets/Main/LuaScripts/DataCenter/Mahjong/MahjongGame.lua` | `LoadLevel` 记 `self.baseTotal` 并清 `self.starResult`；`OnTileClicked:406-414` 补 `OnFailedMatch()`；`OnWin` 算星级并写存档；新增 `CalcStars()` / `GetStars()` | `OnMatch` 调用点、`ResolveTrayPairs`、`TriggerStarBonus`、`PushSnapshot`、`Undo` |
| `Assets/Main/LuaScripts/UI/Mahjong/MahjongWin/Controller/MahjongWinCtrl.lua` | 新增 `GetStars()` | `GetScore` / `GetAverageScore` / `NextLevel` |
| `Assets/Main/LuaScripts/UI/Mahjong/MahjongWin/View/MahjongWinView.lua` + `MahjongWin.prefab` | 按 `stars` 显隐星标、映射 `Greeting`；prefab 已补 `GuiMask/Panel/Stars/Star1..3`（用 `StarBadge.png`） | `TextScoreCount` / `ButtonNextLevel` |
| `Assets/Main/LuaScripts/DataCenter/Mahjong/MahjongConfig.lua` | **无需改动** | `GetNumber` 已支持新键与小数 |
| `Assets/Main/LuaScripts/UI/Mahjong/MahjongDebug/Controller/MahjongDebugCtrl.lua`（可选预留） | 已预留 GM 侧 `GetGmModeSwitch()` / `SetGmModeSwitch(v)` 入口（GM 闸 + 默认 0），供日后灰度；本期不接任何玩法分支 | 现有 Debug 按钮与 `MahjongGame` 玩法逻辑 |
| `Assets/Main/LuaScripts/Util/GameAgent/GameAgentMain.lua` | 新增只读 `GameAgent.IsAllowGm()`，供业务侧 GM 闸查询 `Registry.AllowGm` | `SetAllowGm` 与 `gm.*` 策略 |

---

## 7. 交付前校验点（对齐原文档 §8）

1. `base_total = (开局棋盘牌数 / 2) × match_score_base`，且通关时「手动消除对数 + 星牌奖励对数」== 开局牌数 / 2；
2. `combo_level` 的 `multiplier` 全档 ≤ `match_combo_mult_cap = 2.0`，代码断言存在；
3. `match_score_base = 240`、`match_score_combo_step = 40`、`match_score_max = 600` 与 §3.1 档位表逐行一致；
4. `star_ratio_1 < star_ratio_2 < star_ratio_3 ≤ match_combo_mult_cap`，且对现存 100 关满足 §4.2 的达标矩阵；
5. 通关保底 1 星；未通关 0 星且不写 `mk_mahjong_stars`；`mk_score_list` 向后兼容；
6. 撤销后 `score` 与 `combo` 同时回到快照值，星级不受影响（星级只在通关时计算）；
7. 断连矩阵中每个事件只有一种处理方式，特别是 `nomoves` 判负已补 `OnFailedMatch()`；
8. 小数配置读取已在导出后的 `mahjong_config.lua` 与 `LocalController:getIntValue` 上验证（1.5 / 1.05 不被取整）；
9. `gm_mode_switch` 默认 `0`，非 GM 恒为 `0`，且开关取任何值都不改变 §2–§4 的连击、倍率与星级口径。
