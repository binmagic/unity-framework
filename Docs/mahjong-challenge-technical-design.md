# Mahjong 周期挑战模式 · 关卡程序化生成与技术实现

> 父级：[Docs/CLAUDE.md](CLAUDE.md) · 功能侧：[mahjong-challenge-functional-design.md](mahjong-challenge-functional-design.md)
> 基线：`mahjong` 分支 `eb72587`；几何口径来自 `MahjongBoard.lua` 与 [mahjong-difficulty-report.md](mahjong-difficulty-report.md) §5/§7
> 状态：**设计稿，未落代码 / 未改配表 / 未运行导出、Unity 或测试**

---

## 0. 核心命题

把「关卡」拆成两个正交子问题，分别用不同频率的投入解决：

| 子问题 | 变化频率 | 解决方式 | 周更成本 |
|---|---|---|---|
| **几何骨架**（层数、晶格、堆叠形状） | 极低（新增骨架时才动） | 6–8 个离线验证过的 shell，运行时做保格变换 + 种子扰动 | 0 |
| **牌面与难度**（图案、特殊牌、密度带） | 每日 | 种子驱动的构造性分配 + 候选筛选（保证可解 + 命中密度带） | 0 |

全部随机源收敛到一个**纯整数、跨平台位精确**的棋盘内 PRNG；`math.random` 在挑战链路中彻底禁用。

---

## 1. 现状约束核对（必须先钉死）

| 约束 | 代码证据 | 对生成器的要求 |
|---|---|---|
| 牌占 2×2 格，左上为 parentCell | `MahjongBoard.lua:93-128` `CreateTile`；`CalcNeighbors:74-83` | 几何坐标必须是 0-based `(row, col, layer)`，一张牌覆盖 `(r,c),(r-1,c),(r,c+1),(r-1,c+1)` 四格 |
| 可选判定 | `IsFreeToMatch:198-213`：上方 4 格 `layer+1` 无牌，且左 2 格或右 2 格同层无牌 | 构造性消除序必须用 `GetFreeToFill`（与 `FillSprites` 同源），生成后以 `IsFreeToMatch` 复验 |
| 上层支撑 | `AddLayerOnTop:892-976`；难度报告 §7：4 格全支撑、同层不重叠、错位骑缝 ≥2 支撑、每层严格少于下层、总数偶数 | shell 与运行时扰动都不得违反这 5 条 |
| 底层晶格 | 111 关实测：16×16 网格中 0-based 行为奇数、列为偶数的 64 个位置（1-based 行偶列奇） | 保格变换只允许 **恒等 / 水平镜像 / 垂直镜像 / 180° 旋转**；禁止 90° 旋转（会翻转行列奇偶，破坏晶格） |
| 屏幕包络 | `mahjong_level.lua`：最大 `vert_size=20, hor_size=16, scale=0.65–0.9`；`MahjongView:Anchor:92-99` | `vert_size ≤ 20`、`hor_size ≤ 16`、单 shell 总牌数 ≤ 158（L111 已验证可显示） |
| 复合 cells 格式 | `MahjongConfig.GetLevelCells:110-153`：`row;col;layer,layer\|...`，StringUtil 解析 | shell 表复用同格式，零新增解析器 |
| 牌面当前的不可复现性 | `FillSprites:691-746` 调用 `ShuffleTable:680`（`math.random`）；`FindBonusPair:406`、`ShuffleRemaining:1092`、`ShuffleSprites`、`RefreshTopLayerSprites` 同样用 `math.random` | 棋盘持有 `self.rng`，全部逻辑层随机改走 `self:NextRand(n)` |
| 主题与特殊牌 | `SPECIAL_KINDS:232-240`、`CanMatch:597-608`：star / wild / categoryWild / faceDown | 不新增 kind、不改 `CanMatch`、不做「自动配对」 |
| 胜利结算副作用 | `MahjongGame.OnWin:742-753` 调 `PassLevel()` + `SaveLevelScore()` | 挑战分支绕开主线进度与分数存档 |
| 数据表规范 | [datatable-pipeline.md](../Assets/.claude/datatable-pipeline.md) §3.1/§3.3/§3.4/§5 | 新表单 Sheet、固定 4 行、首列 `id#id`、仅用 6 种标准类型；导出须经授权 |

---

## 2. 确定性根：周期、种子、跨平台 PRNG

### 2.1 挑战日（不依赖设备时区与 Lua `os.time`）

```lua
local utcTs    = CS.System.DateTimeOffset.UtcNow:ToUnixTimeSeconds()
local offset   = Config.GetNumber("challenge_tz_offset_sec", 28800)   -- UTC+8
local hour     = Config.GetNumber("challenge_refresh_hour", 4)         -- 04:00 换日
local localDay = math.floor((utcTs + offset) / 86400)
local dateKey  = DateKeyFromEpochDay(localDay)                         -- "YYYYMMDD"
local day      = math.floor((utcTs + offset - hour * 3600) / 86400)   -- 仅用于变体轮换
```
- `DateKeyFromEpochDay` 用纯整数 civil-from-days（Howard Hinnant 算法），不调 `os.date`，因此 iOS / Android / 微信小游戏 / Editor 结果一致；`offset` 支持非整小时时区。
- 锚点 `challenge_anchor_epoch_day = 20819`（2027-01-01 的 UTC 历元日，由 `date -u -j -f "%Y-%m-%d %H:%M:%S" "2027-01-01 00:00:00" +%s / 86400` 实测得到）；在 `refresh_hour=4` 下，`day=20819` 对应本地 2027-01-01 04:00 起的挑战日，`date_key=20270101`。

### 2.2 种子与 PRNG（Lua 5.3 整数位运算，位精确）

```lua
-- FNV-1a 32-bit：对 ASCII 标识符稳定哈希
local function FNV1a32(s)
    local h = 0x811c9dc5
    for i = 1, #s do
        h = (h ~ s:byte(i)) * 0x01000193 & 0xFFFFFFFF
    end
    return h
end

-- xorshift32：状态非 0；只用 32 位整数与位运算，跨平台逐位一致
local function NewRng(seed)
    local st = seed & 0xFFFFFFFF
    if st == 0 then st = 0x9E3779B9 end
    local rng = {}
    function rng:NextU32()
        st = (st ~ ((st << 13) & 0xFFFFFFFF)) & 0xFFFFFFFF
        st = (st ~ (st >> 17)) & 0xFFFFFFFF
        st = (st ~ ((st << 5) & 0xFFFFFFFF)) & 0xFFFFFFFF
        return st
    end
    function rng:NextInt(n)                 -- [1, n]，无取模偏差可接受（n ≤ 200）
        return (self:NextU32() % n) + 1
    end
    function rng:Shuffle(t)                 -- Fisher-Yates，稳定顺序
        for i = #t, 2, -1 do
            local j = self:NextInt(i)
            t[i], t[j] = t[j], t[i]
        end
    end
    return rng
end

local seedStr = string.format("%s|%s|v%d|m%s", dateKey, variantId,
                              Config.GetNumber("challenge_seed_version", 1), effectiveMonth)
local rng     = NewRng(FNV1a32(seedStr))
```

> **为什么不能用 `math.randomseed(tonumber(dateKey))`**：Lua 5.3 的 `math.random` 委托各平台 C 运行库（`rand()` / `lrand48()`），Android、iOS、Windows、微信小游戏实现不同，同一 seed 会产生不同序列。「所有玩家一样」会被这一点直接击穿。
> **整数溢出**：Lua 5.3 整数为 64 位，`(h ~ byte) * 0x01000193` 最大约 2^63，不会溢出有符号 64 位；每一步 `& 0xFFFFFFFF` 收敛回 32 位。严禁使用 > 0x7FFFFFFFFFFFFFFF 的十六进制字面量（见 `Docs/game-agent-mcp-technical-design.md` §0.20 的 Lua 5.3 字面量溢出教训）。

### 2.3 局内随机也收敛

`MahjongBoard.New` 增加可选 `opts.rng`（挑战模式必传，主线不传时沿用 `math.random` 保持旧行为）：

| 位置 | 现状 | 改造 |
|---|---|---|
| `ShuffleTable` | `math.random(i)` | `self.rng and self.rng:NextInt(i) or math.random(i)` |
| `FindBonusPair:406` | `math.random(#cands)` | 同上；候选顺序固定按 `tileOrder` |
| `ShuffleRemaining:1092` / `ShuffleSprites:787` / `RefreshTopLayerSprites:1029` | `math.random` | 同上；每次调用推进同一 `self.rng` |
| 洗牌/奖励计数 | — | 相同 `dateKey` + 相同点击序列 ⇒ 相同 RNG 消耗 ⇒ 相同结果 |

生成层与对局层使用**两条独立 RNG 流**：`genRng`（种子 `seedStr`）只负责建盘，`playRng`（种子 `seedStr .. "|play"`）只负责局内洗牌与星牌奖励。这样开局盘面不受玩家操作次数影响。

---

## 3. 关卡如何设计：三层生成管线

### 3.1 第一层：几何骨架（Shell）

**结构来源**：离线一次性生成并验证 6–8 个骨架，固化到 `mahjong_challenge_shell.xlsx`，字段与 `mahjong_level_cell` 的 `cells` 完全同构。骨架按难度分档：

| 骨架档 | 底层占格 | 层分布示例 | 总牌数 | 堆叠格 | 适用变体 |
|---|---:|---|---:|---:|---|
| `S_COMPACT` | 36–48 | 40/22/12 | 74–84 | 8–14 | 经典（轻日） |
| `S_BUTTERFLY` | 48–56 | 52/28/18/6 | 104–112 | 18–24 | 经典 / 连击 |
| `S_TWIN` | 56–64 | 56/30/20/8 | 114–128 | 22–28 | 纯净 / 大盘 |
| `S_PYRAMID` | 64 | 64/36/30/20/2 | 152–158 | 32–38 | 大盘 |

生成骨架时严格复刻 101–111 关已验证的规则（`mahjong-difficulty-report.md` §7）：
1. 底层从 16×16 网格的 64 个晶格位（0-based 行奇列偶）按对称性取子集；
2. 上层逐层错位骑缝：每张新牌 4 格全部被下层 `proxies` 支撑、同层不重叠、≥2 张不同下层牌支撑、每层张数严格少于下层；
3. 总牌数为偶数，`CanShuffle()` 为 true；
4. 左右镜像或中心对称（视觉上「蝴蝶/塔」的观感来源，也避免随机堆砌的杂乱感）。

**运行时骨架变换**（零开发成本制造变化）：
```
transformId = genRng:NextInt(4)   -- 1=恒等, 2=水平镜像, 3=垂直镜像, 4=180°旋转
```
四种变换均保持 2×2 牌阵晶格与支持关系不变；`vert_size/hor_size` 不变（镜像时坐标映射 `col' = hor_size - col`，经 `MahjongBoard.CreateTile` 的 4 格边界校验后仍合法，离线门禁逐骨架验证）。

**可选扰动（v1.1）**：在 `AddLayerOnTop` 的候选排序里注入 `genRng` 的确定性 tie-break（同中心距离的候选按种子排序），即可在**不新增 shell** 的前提下生成更多合法上层结构；仍受全部 5 条几何约束与门禁保护。

### 3.2 第二层：构造性消除序（保证 100% 可解）

核心思想与 `FillSprites` 一致但**可控**：先从几何反推出一条合法的「成对拆除顺序」`O`，再沿 `O` 分配牌面。因为 `O[i]` 的两张牌在第 i 步必然同时自由，按 `O` 逆序点击就可清空棋盘；且每一步两张同图案牌连续入槽立即相邻消除，**存在一条牌槽峰值仅为 2 的通关路径**。

```lua
local function BuildRemovalOrder(board, rng, bias)
    local order = {}
    local n = #board.tileOrder
    -- excluded 模拟「已拆走」，与 FillSprites 完全同口径
    for _, id in ipairs(board.tileOrder) do board.tiles[id].excluded = false end
    for step = 1, n / 2 do
        local free = board:GetFreeToFill()          -- 已按 layer 降序
        if #free < 2 then return nil end            -- 骨架非法，门禁应提前拦截
        -- 在自由牌里做带权抽样：bias 控制「先拆上层 / 先拆边缘 / 随机」
        local a = WeightedPick(free, rng, bias)
        local b = WeightedPick(free, rng, bias, a)  -- 不与 a 重叠
        order[#order + 1] = { a.id, b.id }
        a.excluded = true; b.excluded = true
    end
    for _, id in ipairs(board.tileOrder) do board.tiles[id].excluded = false end
    return order
end
```
- `bias` 来自变体配置：纯净/大盘偏「先拆上层」（依赖链长，决策压力大），连击偏「相邻配对优先」（可消对多、连击顺）。
- 确定性要求：`WeightedPick` 仅遍历 `free` 数组（由 `tileOrder` 稳定顺序产生），**禁止 `pairs()` 参与次序决定**。

### 3.3 第三层：牌面分配 + 难度带筛选

#### 3.3.1 分配

```
pairTypes[1..N/2] 初始化为普通牌对：图案按 1..themeSpriteCount 均匀轮询后 genRng:Shuffle
特殊牌对按 variant 配置生成（每对占 order 中一个 step，两张同一步同时自由）：
  star × star_pairs            -> tile.star = true（只和星牌配对，触发额外消一对）
  wild × wild_pairs            -> tile.wild = true（任意牌）
  categoryWild × n × 4类       -> tile.categoryWild = true, 每类必须偶数张
  faceDown × face_down_pairs   -> tile.faceDown = true（暗牌，入槽才翻面；不消耗图案）
特殊 step 在 order 中的位置用 genRng 抽取，并强制最小间隔 ≥ 3 步，避免星牌全堆开局
```
- 由于星牌/任意牌/分类万能牌**不消耗图案**（`MahjongBoard.IsSpecialTile:154`、`FillSprites:691-719`），普通牌对数 = `N/2 - specialPairs`，与 `FillSprites` 的构造性前提一致。
- 暗牌不消耗图案，但会压低 `GetRevealedFreeTiles()` 的可配对数，是「信息不确定性」而非「结构不可解」的难度杠杆。

#### 3.3.2 难度带筛选（把 `pmDensity` 变成可控量）

难度报告 §4.2 已证实 `pmDensity` 与难度相关系数 **−0.715**，零可消对次数 **+0.722**。因此生成器不是「随机分配完就算」，而是**生成 K 个候选，用固定策略快速推演选出最贴合目标带的那个**：

```lua
local function ScreenCandidate(board, variant, playRngSeed)
    -- 1) 开局可消对（仅明牌 + 自由牌，口径 = MahjongGame:GetPossibleMatches）
    local openingPairs = CountRevealedPairs(board)
    -- 2) 4 格牌槽确定性 rollout（复用 baseline 策略的纯 Lua 简化版）
    local r = SimulateFixedStrategy(board, playRngSeed)
    local pmDensity = r.avgPossibleMatches / (board:GetTileCount() / 2)
    -- 3) 与变体目标带做二次惩罚
    local cost = BandPenalty(openingPairs, variant.opening_pairs_min, variant.opening_pairs_max)
               + BandPenalty(pmDensity,   variant.pm_density_min,   variant.pm_density_max) * 100
               + math.max(0, r.zeroMatchCount - variant.max_zero_match) * 2
               + (r.won and 0 or 500)                 -- 构造性保证必可解，不可解直接淘汰
    return cost, { openingPairs = openingPairs, pmDensity = pmDensity,
                   zeroMatch = r.zeroMatchCount, won = r.won, trayPeak = r.trayPeak }
end

-- 同一 genRng 连续产出 K 个候选（K = challenge_candidate_count，默认 24）
-- 取 cost 最小者；全部超带时取最小 cost 并由离线门禁告警（运行时不报错，保证可玩）
```

- `SimulateFixedStrategy` 是 `Tools/game-mcp/scripts/mahjong-difficulty-audit.mjs` `baseline-v1` 的**纯 Lua 同构移植**（只读自由牌 + 4 格牌槽 + 确定性决策，不注入 hint、不修改棋盘；用独立 `playRngSeed` 消除仿真对生成 RNG 的污染）。
- 性能估算：单候选 ≈ 160 步建序 + 160 步仿真 ≈ 320 次小循环；24 候选约 7.7k 次操作，Lua 5.3 下 < 20 ms，仅在进入日期时执行一次并缓存于内存。
- **同盘性保证**：候选数量、顺序、评分、平局裁决（取首次最小值）全部确定，不含 `pairs()`、不含时间、不含 `math.random`。

### 3.4 完整调用链

```lua
function MahjongChallengeGen.Build(dateKey, variant, themeSpriteCount)
    local meta = string.format("%s|%s|v%d|m%s", dateKey, variant.variant_id,
                               Config.GetNumber("challenge_seed_version", 1), variant.effective_month)
    local genRng  = Rng.New(FNV1a32(meta))
    local playRng = Rng.New(FNV1a32(meta .. "|play"))

    local shell   = Config.GetChallengeShell(variant.shell_pool[genRng:NextInt(#variant.shell_pool)])
    local cells   = TransformCells(shell.cells, shell.vert_size, shell.hor_size, genRng:NextInt(4))
    local cfg     = { vert_size = shell.vert_size, hor_size = shell.hor_size,
                      scale = shell.scale, cells = cells }

    local best = nil
    for k = 1, Config.GetNumber("challenge_candidate_count", 24) do
        local board = Board.New(cfg)
        board:SetRng(Rng.New(FNV1a32(meta .. "|c" .. k .. "|play")))
        board:SetCategoryMap(Config.GetCategoryMap(themeIdx))
        local order = BuildRemovalOrder(board, genRng, variant.order_bias)
        if order then
            ApplyPairPlan(board, order, variant, genRng, themeSpriteCount)
            local cost, metrics = ScreenCandidate(board, variant, k)
            if not best or cost < best.cost then best = { cfg = cfg, cost = cost,
                metrics = metrics, faces = ExportFacePlan(board), seedMeta = meta } end
        end
    end
    return best
end
```
- `ExportFacePlan(board)` 导出稳定的 `{ tileId -> {spriteId, star, wild, categoryWild, category, faceDown} }`，与 `cells` 一起构成该日期的**唯一棋盘描述**；可用于日志、回放、哈希校验和离线门禁比对。
- `MahjongGame:LoadLevel` 支持 `opts.challenge.boardSpec`：跳过配表读取，用 `cfg` 建 Board 后按 `faces` 精确写回，再执行 `CalcPossibleMatches()`。这样生成层与玩法层完全解耦。

---

## 4. 数据表设计（项目 DataTable 规范）

### 4.1 新增表 A：`mahjong_challenge_variant.xlsx`

单 Sheet `mahjong_challenge_variant`，固定 4 行，首列 `id#id`；第 3 行写全字段说明与 `#[]` 样例。

| 字段#类型 | 说明 |
|---|---|
| `id#id` | 稳定主键 |
| `effective_month#string` | 生效月份 `YYYYMM`；选 `<= 当前月` 的最大版本，冻结历史 |
| `rotate_index#number` | 同版本内轮换顺序（0-based） |
| `variant_id#string` | `VA_CLASSIC` / `VA_PURIST` / `VA_COMBO` / `VA_GRAND` |
| `display_name#string` | 界面名称（抽象化，换皮可改） |
| `shell_pool#[]` | 骨架 ID 列表，如 `101,102,103`（裸逗号列表，导出为 `{101,102,103}`） |
| `order_bias#string` | `top` / `edge` / `spread`，控制拆除序偏好 |
| `opening_pairs_min#number`, `opening_pairs_max#number` | 开局可消对目标带 |
| `pm_density_min#number`, `pm_density_max#number` | 平均可消对密度目标带 |
| `max_zero_match#number` | 允许的零可消对次数上限 |
| `star_pairs#number`, `wild_pairs#number`, `category_wild_pairs#number`, `face_down_pairs#number` | 各类特殊牌**对数**（天然成对） |
| `allow_hint#bool`, `allow_shuffle#bool`, `allow_undo#bool`, `auto_rescue#bool` | 道具与自动救援开关 |
| `shuffle_limit#number`, `undo_limit#number` | 挑战独立次数上限（0 = 不允许，<0 = 用主线库存） |
| `star_2_ratio#number`, `star_3_ratio#number` | 2/3 星得分比阈值 |

### 4.2 新增表 B：`mahjong_challenge_shell.xlsx`

单 Sheet `mahjong_challenge_shell`：

| 字段#类型 | 说明 |
|---|---|
| `id#id` | 骨架 ID（与 `shell_pool` 对应） |
| `name#string` | 骨架名称（蝴蝶、双塔、金字塔…） |
| `vert_size#number`, `hor_size#number`, `scale#number` | 对齐 `mahjong_level` |
| `cells#string` | 与 `mahjong_level_cell` 完全同格式：`row;col;layer,layer\|...`，运行时用 `StringUtil` 解析 |

### 4.3 `mahjong_config.xlsx` 追加键（均为 `#number`）

| key | 初值 | 作用 |
|---|---:|---|
| `challenge_seed_version` | 1 | 种子版本号；改动即视为新规则，配合 `effective_month` 使用 |
| `challenge_tz_offset_sec` | 28800 | 固定 UTC+8 秒偏移 |
| `challenge_refresh_hour` | 4 | 本地换日时刻 |
| `challenge_anchor_epoch_day` | 20819 | 轮换锚点（2027-01-01 UTC 历元日，已实测） |
| `challenge_candidate_count` | 24 | 每日候选筛选数量 |
| `challenge_backfill_days` | 31 | 补做窗口（默认按月，此键供 mode=近 N 天时切换） |
| `challenge_trophy_once` | 1 | 每日奖杯仅发一次 |

> **不新建**原案的 `cycle_challenge_rule` / `challenge_variant` / `prop_rule` / `cycle_tile_group` / `cycle_calendar_state` / `reward_group` / `star_rule` / `combo_rule` 八张 CSV。前五张合并进 A/B 两张 Excel 表，`cycle_calendar_state` 改走 PlayerPrefs，后两张复用现有 `mahjong_config` 与 `CalcStars` 分支。

---

## 5. 代码落点（最小侵入）

| 文件 | 改动 |
|---|---|
| `DataCenter/Mahjong/MahjongChallengeGen.lua`（**新增**，放在已有目录，遵循顶层目录不可新增的约束） | FNV1a32 / Xorshift32 / `BuildRemovalOrder` / `ApplyPairPlan` / `ScreenCandidate` / `SimulateFixedStrategy` / `Build(dateKey, variant)` |
| `DataCenter/Mahjong/MahjongBoard.lua` | 增 `SetRng` / `NextRand(n)`；`ShuffleTable`、`FindBonusPair`、`ShuffleRemaining`、`ShuffleSprites`、`RefreshTopLayerSprites` 改为有 `rng` 时走 `NextRand` |
| `DataCenter/Mahjong/MahjongConfig.lua` | 增 `GetChallengeVariants()`（按 `effective_month`、`rotate_index` 排序）、`GetChallengeShell(id)`；`GetLevel` 路径保持不变 |
| `DataCenter/Mahjong/MahjongData.lua` | 增 `mk_challenge_state` 读写（紧凑串 `v1\|month\|YYYYMMDD:score:stars:reward,...`，约 700B）；奖杯/徽章标记；**不触碰主线 PlayerPrefs 键** |
| `DataCenter/Mahjong/MahjongGame.lua` | `LoadLevel` 接收 `opts.challenge`（boardSpec + rule）；`UseHint`/`UseShuffle`/`Undo`/自动救援按 rule 闸控；`CalcStars` 按 rule 阈值 + 质量条件；`OnWin` 分支写 `MahjongData` 挑战状态，**不调用 `PassLevel()` / `SaveLevelScore()`** |
| `UI/Mahjong/MahjongMain/Controller/MahjongMainCtrl.lua` | `StartChallengeMode` 占位（`:16`）改为打开挑战日历窗 |
| `UI/Mahjong/MahjongChallenge/*`（新增 Ctrl/View）+ 对应 prefab | 月历、日期详情、变体规则卡、本月进度与徽章位 |
| `UI/Mahjong/MahjongPlay/View/MahjongPlayView.lua` | HUD 关卡号在挑战态显示 `YYYY-MM-DD · 变体名`；禁用道具按钮态随 rule 刷新 |

---

## 6. 离线门禁：一次验证，全年免维护

新增 `Tools/challenge-gen/verify.mjs`（或纯 Lua CLI），与运行时生成器**同源**（直接加载 `MahjongChallengeGen.lua` 或经严格等价移植），不依赖 Unity / GAP：

| 检查项 | 判据 |
|---|---|
| 几何不变量 | 偶数张、4 格边界内、同层不重叠、4 格全支撑、≥2 支撑者、层张数严格递减、变换后仍成立 |
| 构造性可解 | 100% 生成 `BuildRemovalOrder` 成功；`CanShuffle()` 为 true；纯 Lua 4 格牌槽仿真通关率 100% |
| 难度带 | `openingPairs`、`pmDensity`、`zeroMatch` 落在对应变体目标带内比例 ≥ 95% |
| 跨日差异 | 连续 365 天 × 4 变体的棋盘哈希唯一率 ≥ 99%（允许少量同构重复，但同日全端必须一致） |
| 确定性回放 | 相同 `dateKey + variant` 跑 2 次，`cells` 与 `faces` 序列化逐字节相同 |
| 难度分布 | 用 `mahjong-difficulty-audit.mjs` 的 `scoreRun` 模型抽样评估：首局通关率落在功能设计 §4 区间，无 S 级死锁日 |
| 性能 | 单日生成 P95 < 30 ms（Lua 5.3） |

- **触发时机**：仅在新增/修改 shell、变体参数、种子版本时运行一次；日常日期轮换**不跑任何导出、不新增配表行**。
- **与 GAP 的关系**：门禁做全量快速筛，GAP `mahjong-difficulty-audit.mjs` 抽 5–10 个代表日做真实 UI 注入回归，避免全量跑批的高成本。

---

## 7. 风险与对策

| 风险 | 对策 |
|---|---|
| 玩家改系统时间「刷未来日」 | 纯离线无权威时钟，无法彻底防；用 `challenge_refresh_hour` 与本地状态单调校验（记录已见最大 `day`，回拨不重置）降低收益；真防作弊需 v3 服务端 |
| 后续改表导致老日期棋盘变化 | `effective_month` + `challenge_seed_version` 双版本化；种子含 `effective_month`，轮换按月冻结 |
| `pairs()` 遍历顺序引入平台差异 | 生成链路只用数组顺序（`tileOrder` / `shell_pool` / 已排序主键）；CI 静态检查禁止在 `MahjongChallengeGen.lua` 使用 `pairs` |
| 星牌奖励 / 洗牌破坏同盘对比 | 独立 `playRng`，同操作序列结果一致；`FindBonusPair` 候选按 `tileOrder` 稳定排序 |
| 主线难度报告里的失败弹窗按钮不可见（报告 §6.4） | 挑战纯净模式禁用自动救援后，失败弹窗的恢复路径必须显式可用（撤销 / 重开）；该 UI 问题须在本期一并修复，否则纯净日无法游玩 |
| 棋盘清空但牌槽非空死局（`Mahjong星牌_遗留问题与待办.md` §2） | 星牌奖励触发概率下会被放大；挑战上线前统一判负或强制结算，主模式同修 |

---

## 8. 交付前检查清单

- [ ] 所有新增/修改的 xlsx 严格遵守 4 行固定版式与标准类型，导出后核对 JSON / 工具 Lua / 运行库 Lua 三处一致（本设计未执行导出）。
- [ ] `MahjongChallengeGen.lua` 无 `math.random`、`os.time`、`os.date`、`pairs` 次序依赖。
- [ ] 连续 365 天 × 4 变体离线门禁全绿，抽 5 日 GAP 实机回归通过。
- [ ] 挑战结算后主线 PlayerPrefs 键（`mk_gamelevel` / `mk_score_list` / `mk_mahjong_stars`；纯净/大盘模式下另含 `mk_mahjong_hints` / `mk_mahjong_shuffle`）完全不变。
- [ ] `git diff --check` 通过。

---

## 9. 榜单分与挑战胜利界面（v1.1 增补）

### 9.1 计时

- 计时源：`Challenge.RuntimeNow()` → `CS.UnityEngine.Time.realtimeSinceStartup`（单调秒；离线测试可注入 `_G.ChallengeNowSeconds`）。
- 起点：`MahjongGame:LoadLevel` 挑战分支完成布盘后写入 `challengeState.startAt / pairCount`；每次开新局或重开（`RestartLevel` / `RetryChallenge`）都重新计时，积分与道具次数同步重置。
- 终点：`MahjongGame:OnWin` 挑战分支取 `elapsedSec = now - startAt`，写入本次结算与存档。

### 9.2 榜单分公式（`Challenge.CalcLeaderboard`）

- 标准用时 `parSec = challenge_time_par_base_sec + challenge_time_par_sec_per_pair × pairCount`（pairCount 由当日骨架决定，全员一致）。
- 时间奖励 `timeBonus = clamp(round(max(0, parSec - elapsedSec) × challenge_time_bonus_per_sec), 0, challenge_time_bonus_cap)`。
- 榜单分 `rankScore = score + timeBonus`。慢于标准用时只拿积分，不扣分。
- 默认参数：base 15s / per_pair 3s / per_sec 12 / cap 6000（`mahjong_config` 追加 4 键）。

### 9.3 存档（`mk_challenge_state`）

- 串保持 `v1`，单日记录扩展为 `dateKey:score:stars:trophy:rankScore:rankTimeMs`；旧 4 段记录按缺省 `rankScore=0 / rankTimeMs=0` 兼容读取。
- `rankScore` 取历史最佳；同分时取更短用时。`SaveChallengeResult` 额外返回本次 `score / rankScore / timeBonus / elapsedSec / parSec / newRecord / bestRankScore / bestRankTimeMs`。

### 9.4 UI

- 新窗口 `UI/Mahjong/MahjongChallengeWin`（Config/View/Ctrl + `MahjongChallengeWin.prefab`，prefab 由 `Tools/challenge-gen/build-win-prefab.mjs` 生成）。
- 节点：`Panel/TextTitle`（CHALLENGE CLEAR）、`TextDate`（日期 · 变体）、`TextRankLabel`、`TextRankScore`（榜单分大字）、`TextRecord`（新纪录，非新纪录隐藏）、`TextBreakdown`（积分 + 时间奖励）、`TextTime`（用时 / 标准用时）、`TextStars`、`TextTrophy`（奖杯 / 月度徽章 / 本月进度）、`TextBest`（历史最佳）、`TextFormula`、`ButtonRetry`（再挑战一次）、`ButtonBack`（返回日历）。
- 路由：`MahjongPlayView:OnWinEvent` 与 `MahjongPlayCtrl:OpenWin` 在挑战态打开 `MahjongChallengeWin`，主线仍走 `MahjongWin`。
- 按钮：`Retry` 关闭弹窗后 `MahjongGame:RetryChallenge()`（重置连续重开计数、重新布盘计时）；`BackToCalendar` 关闭牌局并恢复 `MahjongMain` + `MahjongChallenge`。
