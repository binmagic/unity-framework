# Mahjong 周期挑战模式 · 功能设计（重设计）

> 父级：[Docs/CLAUDE.md](CLAUDE.md)
> 输入：`Vita Mahjong｜周期轮换挑战模式完整设计`（用户提供）
> 基线：`mahjong` 分支 `eb72587`；参考 [mahjong-difficulty-report.md](mahjong-difficulty-report.md)、[Mahjong连击倍率与星级结算_设计.md](Mahjong连击倍率与星级结算_设计.md)
> 状态：**设计稿，未落代码 / 未改配表 / 未运行导出或 Unity**
> 配套实现见 [mahjong-challenge-technical-design.md](mahjong-challenge-technical-design.md)

---

## 0. 一句话结论

挑战模式不再靠「每周人工配一张新关卡」，而是**日历日期 → 确定性种子 → 模板骨架 + 受约束牌面生成**：同一挑战日、同一变体的所有玩家拿到完全相同的几何与牌面；开发者只在新增骨架或调整难度带时跑一次离线门禁，日常周期更新成本为 **0**。

---

## 1. 为什么必须重设计：原案与本项目的 12 处冲突

| # | 原案假设 | 本项目现状（代码证据） | 重设计口径 |
|---:|---|---|---|
| 1 | 8 张 CSV 配置表 | `Assets/Resources/DataTables/*.xlsx` → `Tools/xlsx2json` → `LuaDatatable/*.lua` → `LocalController`（[datatable-pipeline.md](../Assets/.claude/datatable-pipeline.md) §3） | 收敛为 **2 张新 xlsx + 现有 `mahjong_config` 追加 7 个数值键**；不建 CSV 体系 |
| 2 | `cycle_calendar_state.csv` 运行时状态表 | 数据表是只读静态配置；存档走 `PlayerPrefs`（`MahjongData.lua:4-6`） | 日历/奖杯/最高分存 `mk_challenge_state`，**不落数据表** |
| 3 | `Hash(utc_date + variant_id)` + `math.randomseed` | 跨 iOS / Android / 微信小游戏 `math.random` 底层实现不同，无法保证全玩家一致 | **纯整数自带 PRNG**（Lua 5.3 位运算），不碰 `math.random`，见技术设计 §2 |
| 4 | 固定布局即同盘 | `MahjongBoard:FillSprites`（`MahjongBoard.lua:691`）用无种子 `math.random` 分配牌面；`FindBonusPair`/`ShuffleRemaining`/`ShuffleSprites` 同样随机 | 几何 **和** 牌面 **和** 局内洗牌/星牌奖励全部走棋盘自带确定性 RNG |
| 5 | 主题挑战牌「自动配对」、神秘牌、四季组配牌 | 现有特殊牌只有 `star / wild / categoryWild / faceDown`（`MahjongBoard.lua:232-240, 597-608`），无自动消除机制 | **不新增配对语义**：每日主题 = 当日特殊牌配比 + 牌面主题 + 名称；星牌即唯一「奖励加速牌」 |
| 6 | 撤销打断连击、重置倍率 | 项目已定「撤销按快照整体回退 score + combo」（连击设计 §2.2、`MahjongGame.lua:664-702`） | 保持一致；若挑战要更严格，用**星级质量扣分**而非断连 |
| 7 | 纯净模式禁洗牌 | `OnTileClicked` 在无安全可点牌时**无条件自动洗牌最多 5 次**（`MahjongGame.lua:412-433`） | 新增 `auto_rescue` 规则闸；纯净模式关闭后直接判负 |
| 8 | 星级阈值 1.00 / 1.25 / 1.45 | 现有连击下得分 ≈ 2.4×base；1.45 阈值使 94 关中 91 关首局 3 星（难度报告 §4.4） | 挑战独立阈值 **1.50–2.25**，并叠加道具/失误质量条件 |
| 9 | UTC 日期为种子，UI 本地时间 | 无服务端、无账号、无时区工具；`MahjongData` 纯本地 PlayerPrefs | 固定偏移 `challenge_tz_offset_sec = 28800`（UTC+8）+ 刷新时刻，全端同算法；v1 纯离线 |
| 10 | 排行榜 / 跨设备同步 / 月度徽章云同步 | 工程无后端、无登录、无榜单 | **v1 全部不做**；仅本地日历 + 本地奖杯 + 本地月度徽章 |
| 11 | 限时变体 120s | 无计时器、无暂停/切后台计时框架 | **v1 不做限时**；留 v2 |
| 12 | 通关即发奖 | `OnWin` 调用 `PassLevel()` + `SaveLevelScore()`（`MahjongGame.lua:742-753`） | 挑战结算**必须分支**，严禁推进主线关卡进度与主线分数表 |

---

## 2. 模式抽象（换皮通用）

> **确定性周期配对挑战**：以「挑战日」为单位，由日期 + 变体 + 版本号派生确定性种子，本地生成一副全玩家一致的棋盘；周期内允许补做，收集物只发一次，分数/星级按变体独立规则结算；难度由离线门禁保证，不依赖人工周更。

- 入口：`MahjongMain` → `ModeSelect/ButtonChallengeMode`（当前为占位按钮，`MahjongMainCtrl.lua:16`）→ 挑战日历窗。
- 存档独立：不写 `mk_gamelevel` / `mk_score_list` / `mk_mahjong_stars`；不消耗主线道具库存（提示 / 洗牌），除非变体显式配置。

---

## 3. 周期与日历

### 3.1 挑战日定义（全端一致）

```
utc_ts       = CS.System.DateTimeOffset.UtcNow:ToUnixTimeSeconds()   -- 不用 os.time / os.date
local_ts     = utc_ts + challenge_tz_offset_sec - challenge_refresh_hour * 3600
challenge_day= floor(local_ts / 86400)
date_key     =  civil_date(challenge_day + challenge_tz_offset_sec/86400 ... )  -- YYYYMMDD
```
- 默认 `challenge_tz_offset_sec = 28800`（UTC+8），`challenge_refresh_hour = 4`（凌晨 4 点换日，避免跨零点掉线/补做争议）。
- 日历展示、种子、奖励键全部使用同一个 `date_key`，UI 不读设备时区。
- 版本化：`challenge_seed_version`、`effective_month` 参与种子与变体选择；**历史日期的棋盘永不因后续配置改动而漂移**。

### 3.2 状态机与补做

| 日期状态 | UI 表现 | 可进入 | 说明 |
|---|---|---|---|
| 未来日期 | 灰色 | 否 | 不可点击 |
| 今日 | 高亮 | 是 | 当日挑战 |
| 当月过去日期 | 可点击 | 是 | 补做；变体与盘面按该日种子复原，不随今天变体变化 |
| 跨月历史日期 | 灰色 / 不渲染 | 否 | 归档只读，按月归档窗口 `same_month` 截断 |

- 月度汇总进度 = 当月**已发生天数**中已通关数 / 当月已发生天数；全勤徽章在 `cleared_count == min(today_dom, month_days)` 时一次性发放。
  > 修正原案「当月全部 31 天完成」的漏洞：2 月没有 31 天，且月中无法提前达成。
- 每日通关奖杯：**该 `date_key` 首次通关时发放一次**；重玩只刷新 `best_score` / `best_stars`，不重复发奖。

---

## 4. 变体设计（v1 = 4 种，全部可周期自动生成）

原案 5 变体中的「限时」依赖整套计时/暂停基础设施，v1 砍掉；「大棋盘」保留为高难日。

| variant_id | 名称 | 牌数 | 最大层 | 开局可消对 | 目标 `pmDensity` | 特殊牌（成对） | 道具 | 自动救援 | 目标首局通关率 | 目标难度 |
|---|---|---:|---:|---:|---:|---|---|---:|---:|---:|
| `VA_CLASSIC` | 经典日 | 96–112 | 3 | 4–6 | 0.075–0.095 | 星 2、任意 1、分类万能 1 | 沿用主线库存 | 开 | 80–90% | C–B |
| `VA_PURIST` | 纯净日 | 104–120 | 3 | 3–5 | 0.065–0.085 | 星 1 | 提示/洗牌禁用，撤销 ≤3 | **关** | 60–75% | B |
| `VA_COMBO` | 连击日 | 100–116 | 3 | 5–7 | 0.090–0.115 | 星 3、任意 2 | 沿用主线库存 | 开 | 80–90% | B（高分向） |
| `VA_GRAND` | 大盘日 | 128–156 | 4 | 3–5 | 0.055–0.075 | 星 2、任意 1、暗牌 2 | 洗牌 ≤2、提示不限、撤销 ≤3 | 开 | 50–70% | B–A |

> 难度口径与 [mahjong-difficulty-report.md](mahjong-difficulty-report.md) §5.2 对齐：真正决定难度的是 `pmDensity`（相关系数 −0.715）与零可消对频次（+0.722），牌数/层数只负责时长与视觉规模。因此上表对**每一变体锁的是牌面密度带**，而非只锁牌数。
> 全部变体的牌数、层数、堆叠格均在 101–111 关已验证的几何包络内（见技术设计 §3.1）。

**轮换规则**：
```
monthRule = 取 effective_month <= 当前YYYYMM 的最大版本
idx       = (challenge_day - challenge_anchor_epoch_day) % #rotate_list
variant   = monthRule.rotate_list[idx]
```
- 当日规则 = `{variant, shell_pool, 特殊牌配比, 道具权限, 星级阈值}` 全在 xlsx，改难度**不改代码**。
- 新增变体只需增行 + 新 `effective_month`，历史月份仍用旧轮换表。

---

## 5. 对局内规则与道具

### 5.1 复用主线玩法，仅加一层规则闸

- 配对、4 格牌槽、连锁、星牌奖励、连击倍率、撤销快照：**完全复用** `MahjongGame` / `MahjongBoard`，不复制玩法代码。
- 挑战参数通过 `LoadLevel(..., { challenge = { dateKey, variant, boardSpec, rule } })` 注入。

### 5.2 道具矩阵

| 项 | 经典 / 连击 | 纯净 | 大盘 |
|---|---|---|---|
| 提示 `UseHint` | 允许（消耗主线库存） | 禁用 | 允许（消耗主线库存） |
| 主动洗牌 `UseShuffle` | 允许（消耗主线库存） | 禁用 | 独立次数 ≤2，不消耗主线库存 |
| 撤销 `Undo` | 允许（快照回退，不断连） | ≤3 次 | ≤3 次 |
| 无安全可点自动救援 | 允许（≤5 次，继续不断连） | **禁用 → 直接判负** | 允许（≤2 次） |
| 局内洗牌 / 星牌奖励随机 | 棋盘自带确定性 RNG | 同左 | 同左 |

> 主线道具库存纯净保护：纯净/大盘模式下不读写 `mk_mahjong_hints` / `mk_mahjong_shuffle`，挑战局独立计数。

### 5.3 星级结算（替代原案 1.00/1.25/1.45）

```
base_total = 开局对数 × match_score_base (240)      -- 与主线一致
score_ratio = score / base_total                    -- 连击满档理论上限 ≈ 2.50
```
| 变体 | 2 星 | 3 星 | 3 星额外质量条件 |
|---|---:|---:|---|
| 经典 | ≥1.55 | ≥2.05 | 0 主动洗牌 && 撤销 ≤1 |
| 纯净 | ≥1.60 | ≥2.10 | 撤销 ≤1 && 无失败重开 |
| 连击 | ≥1.80 | ≥2.25 | 0 主动洗牌 && 撤销 ≤1 |
| 大盘 | ≥1.50 | ≥1.95 | 主动洗牌 ≤1 && 撤销 ≤2 |

- 通关保底 1 星；未通关 0 星。
- 上述阈值为**初值**，须用离线生成门禁跑 365 天 × 4 变体的固定策略分布（P50/P90）校准，不直接拍死。
- 保留「得分 + 决策质量」双条件，回应难度报告 §4.4「星级与难度无区分度」的问题。

---

## 6. 奖励与展示

| 内容 | 触发 | 频次 | 落点 |
|---|---|---|---|
| 每日奖杯 | 首次通关当日棋盘 | 每 `date_key` 仅 1 次 | `mk_challenge_state` + 收藏页展示（可接 `mahjong_achievement` 图标路径） |
| 月度全勤徽章 | 当月已发生天数全部通关 | 每 `YYYYMM` 仅 1 次 | `mk_challenge_state` |
| 最高分 / 星级 | 每次通关取历史最高 | 可刷新 | 日历日期详情 |
| 排行榜 / 云同步 / 广告翻倍 | — | — | **v1 不做**，留待后端能力就绪 |

---

## 7. 日历 UI 与信息层级

- 月视图：上/下月切换（只允许当前月及归档月只读）、星期表头、日期格（空白 / 浅勾 / 奖杯 / 今日高亮 / 未来灰）。
- 日期格副标：变体短名 + 星级（如 `纯净 ★★`）；今日格显示当日主题名。
- 底部月度进度条：`已完成 N / 已发生 M`，满格点亮徽章位。
- 点日期 → 规则卡（变体、特殊牌、道具限制、历史最高分/星级）→「开始挑战」→ `MahjongPlay`（HUD 顶部展示 `YYYY-MM-DD · 变体名` 而不是主线关号）。
- 胜利弹窗复用 `MahjongWin`，挑战分支显示「奖杯已获得 / 已收集」而非「下一关」按钮。

---

## 8. 验收标准

1. **一致性**：任意两台设备在同一 `date_key` 进入同一变体，初始棋盘 `cells` 串、每张牌 `spriteId / star / wild / categoryWild / faceDown` 逐项完全相同；相同点击序列下星牌奖励与洗牌结果也相同。
2. **零周更**：连续 90 天 × 4 变体全部由程序生成，无需新增任何配表行；离线门禁 100% 通过（可解性、几何约束、密度带、首局通关率区间）。
3. **主线隔离**：挑战通关/失败/重开后，`mk_gamelevel`、`mk_score_list`、`mk_mahjong_stars` 逐字节不变。
4. **纯净模式生效**：关闭自动救援后，无安全可点牌必定判负，且提示/洗牌按钮不可点。
5. **月度徽章**：在 28/29/30/31 天月份均能于「已发生天数全通」时发放且只发一次。
6. **历史不漂移**：修改 `effective_month` 之后的轮换表或 `challenge_seed_version`，旧 `date_key` 的棋盘与变体不变。

---

## 9. 分期

| 期 | 范围 | 依赖 |
|---|---|---|
| **M1（核心）** | 确定性 PRNG + 骨架/牌面生成器 + 离线门禁 + 2 张 xlsx + `MahjongGame` 规则闸 + 主线隔离 + 日历窗 + 本地存档 | 无后端 |
| **M2（体验）** | 奖杯/徽章收藏页接入、主题命名与视觉包装、难度分布按实测校准 | M1 的 365 天跑批数据 |
| **M3（可选）** | 限时变体、榜单、跨设备同步、广告翻倍 | 后端 / 计时框架 |
