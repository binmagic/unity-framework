--[[
-- 挑战模式关卡确定性生成器（纯 Lua 5.3，位精确，跨平台同盘）
--
-- 三层管线：
--   1) 几何骨架：cfg.cells（来自 mahjong_challenge_shell）+ 4 种保格变换
--   2) 构造性拆除序：从 GetFreeToFill 反推合法成对拆除序列 O，沿 O 分配牌面
--      => 100% 可解，且存在牌槽峰值恒为 2 的通关路径
--   3) 难度带筛选：K 个候选各跑一次固定策略 4 格牌槽仿真，取最贴合变体目标带者
--
-- 确定性硬约束：
--   - 禁用 math.random / os.time / os.date
--   - 只用 FNV1a32 + Xorshift32 纯整数位运算（Lua 5.3 整数）
--   - 凡涉及顺序一律遍历数组（tileOrder / shell_pool / 已排序主键），禁止 pairs() 参与次序决定
--   - 生成流 genRng 与局内流 playRng 分离；候选仿真使用独立种子，不污染生成流
--]]
local Board = require "DataCenter.Mahjong.MahjongBoard"

local M = {}

local CATEGORY_FALLBACK = { "bamboo", "dots", "symbol", "honor" }

--[[ ============ 1. 跨平台确定性 PRNG ============ ]]

--- FNV-1a 32-bit：对 ASCII 标识符稳定哈希
function M.FNV1a32(s)
    local h = 0x811c9dc5
    for i = 1, #s do
        h = ((h ~ s:byte(i)) * 0x01000193) & 0xFFFFFFFF
    end
    return h
end

local Rng = {}
Rng.__index = Rng

--- Xorshift32：状态非 0；仅 32 位整数与位运算，逐位一致
function M.NewRng(seed)
    local st = (tonumber(seed) or 0) & 0xFFFFFFFF
    if st == 0 then st = 0x9E3779B9 end
    return setmetatable({ st = st }, Rng)
end

function Rng:NextU32()
    local st = self.st
    st = (st ~ ((st << 13) & 0xFFFFFFFF)) & 0xFFFFFFFF
    st = (st ~ (st >> 17)) & 0xFFFFFFFF
    st = (st ~ ((st << 5) & 0xFFFFFFFF)) & 0xFFFFFFFF
    self.st = st
    return st
end

--- [1, n] 均匀整数（n <= 200，取模偏差可接受且确定）
function Rng:NextInt(n)
    if n == nil or n < 1 then return 1 end
    return (self:NextU32() % n) + 1
end

function Rng:Shuffle(t)
    for i = #t, 2, -1 do
        local j = self:NextInt(i)
        t[i], t[j] = t[j], t[i]
    end
    return t
end

--[[ ============ 2. 骨架保格变换 ============ ]]
-- def 坐标下：一张牌覆盖 1-based 行 [d, d+1]、列 [c+1, c+2]。
-- 于是 4 种变换为：
--   1=恒等          (r, c)
--   2=水平镜像      (r, horSize - 2 - c)
--   3=垂直镜像      (vertSize - r, c)
--   4=180° 旋转     (vertSize - r, horSize - 2 - c)
-- 均保持 2x2 牌阵晶格、4 格全支撑与 4 格边界合法性；不做 90° 旋转（会翻转行列奇偶）。

function M.TransformCells(cells, vertSize, horSize, transformId)
    local out = {}
    for i = 1, #cells do
        local def = cells[i]
        local r, c, layers = def[1], def[2], def[3]
        if transformId == 2 or transformId == 4 then c = horSize - 2 - c end
        if transformId == 3 or transformId == 4 then r = vertSize - r end
        local cp = {}
        for j = 1, #layers do cp[j] = layers[j] end
        out[i] = { r, c, cp }
    end
    return out
end

--[[ ============ 3. 构造性拆除序 ============ ]]

local function tileWeight(t, bias)
    local layer = t.layer or 0
    if bias == "top" then
        return 1 + (layer + 1) * (layer + 1) * 2
    elseif bias == "edge" then
        local openSides = 0
        if #t.rawLeft == 0 or #t.rawRight == 0 then openSides = openSides + 1 end
        return 1 + openSides * 3 + layer
    end
    return 1
end

--- 按权重从 free 数组确定性抽一张（不含 excludeId）
local function WeightedPick(free, rng, bias, excludeId)
    local total, last = 0, nil
    for i = 1, #free do
        local t = free[i]
        if t.id ~= excludeId then
            total = total + tileWeight(t, bias)
            last = t
        end
    end
    if not last then return nil end
    local roll = rng:NextU32() % total
    for i = 1, #free do
        local t = free[i]
        if t.id ~= excludeId then
            roll = roll - tileWeight(t, bias)
            if roll < 0 then return t end
        end
    end
    return last
end

--- 反推合法成对拆除序 O；每一步两张牌在 GetFreeToFill 口径下同时自由
function M.BuildRemovalOrder(board, rng, bias)
    local order = {}
    local n = #board.tileOrder
    if n % 2 ~= 0 then return nil end
    for _, id in ipairs(board.tileOrder) do board.tiles[id].excluded = false end
    for _ = 1, n / 2 do
        local free = board:GetFreeToFill()
        if #free < 2 then
            for _, id in ipairs(board.tileOrder) do board.tiles[id].excluded = false end
            return nil
        end
        local a = WeightedPick(free, rng, bias or "spread", nil)
        local b = WeightedPick(free, rng, bias or "spread", a.id)
        if not b then
            for _, id in ipairs(board.tileOrder) do board.tiles[id].excluded = false end
            return nil
        end
        order[#order + 1] = { a.id, b.id }
        a.excluded = true
        b.excluded = true
    end
    for _, id in ipairs(board.tileOrder) do board.tiles[id].excluded = false end
    return order
end

--[[ ============ 4. 牌面分配 ============ ]]

--- 抽取 step 下标：尽量满足最小间隔，失败则逐级放宽
local function PickSpacedSteps(total, count, rng, minGap)
    local ids = {}
    for i = 1, total do ids[i] = i end
    rng:Shuffle(ids)
    local picked = {}
    local function try(gap)
        local taken = {}
        for _, idx in ipairs(ids) do
            if #picked >= count then return true end
            local ok = true
            for _, p in ipairs(picked) do
                if math.abs(idx - p) < gap then ok = false; break end
            end
            if ok then
                picked[#picked + 1] = idx
                taken[idx] = true
            end
        end
        return #picked >= count
    end
    if not try(minGap or 3) then
        picked = {}
        if not try(2) then
            picked = {}
            try(1)
        end
    end
    table.sort(picked)
    return picked
end

--- 沿拆除序 O 写回特殊牌与普通牌面
--  特殊牌（star / wild / categoryWild）不消耗图案，按「对」分配，保证普通牌对数仍成对；
--  暗牌 faceDown 是「普通牌 + 牌背朝上」，仍消耗一对图案（与 MahjongBoard:FillSprites 一致）。
function M.ApplyPairPlan(board, order, variant, rng, themeSpriteCount, categoryMap, categories)
    local total = #order
    if themeSpriteCount == nil or themeSpriteCount < 1 then themeSpriteCount = 1 end
    local specialPairs = (variant.star_pairs or 0) + (variant.wild_pairs or 0)
                       + (variant.category_wild_pairs or 0)
    if specialPairs > total then specialPairs = total end
    local faceDownPairs = variant.face_down_pairs or 0

    local stepKind = {}
    for i = 1, total do stepKind[i] = "normal" end
    for _, idx in ipairs(PickSpacedSteps(total, specialPairs, rng, 3)) do
        stepKind[idx] = "special"
    end

    local specialList = {}
    for _ = 1, variant.star_pairs or 0 do specialList[#specialList + 1] = "star" end
    for _ = 1, variant.wild_pairs or 0 do specialList[#specialList + 1] = "wild" end
    for _ = 1, variant.category_wild_pairs or 0 do specialList[#specialList + 1] = "cw" end
    rng:Shuffle(specialList)

    local normalSteps = {}
    for i = 1, total do
        if stepKind[i] == "normal" then normalSteps[#normalSteps + 1] = i end
    end
    local darkSteps = {}
    for _, idx in ipairs(PickSpacedSteps(#normalSteps, math.min(faceDownPairs, #normalSteps), rng, 2)) do
        darkSteps[normalSteps[idx]] = true
    end

    local cats = {}
    if categories and #categories > 0 then
        for _, c in ipairs(categories) do
            if categoryMap == nil or categoryMap[c] ~= nil or next(categoryMap) == nil then
                cats[#cats + 1] = c
            end
        end
    end
    if #cats == 0 then cats = CATEGORY_FALLBACK end

    local normalPairCount = total - #specialList
    local pool = {}
    for i = 1, normalPairCount do
        local sid = ((i - 1) % themeSpriteCount) + 1
        pool[i] = { sid, sid }
    end
    rng:Shuffle(pool)

    local sIdx, pIdx = 0, 0
    for step = 1, total do
        local a = board.tiles[order[step][1]]
        local b = board.tiles[order[step][2]]
        a.star, b.star = false, false
        a.wild, b.wild = false, false
        a.categoryWild, b.categoryWild = false, false
        a.category, b.category = nil, nil
        a.faceDown, b.faceDown = false, false

        if stepKind[step] == "special" then
            sIdx = sIdx + 1
            local kind = specialList[sIdx]
            if kind == "star" then
                a.star, b.star = true, true
            elseif kind == "wild" then
                a.wild, b.wild = true, true
            else
                local cat = cats[rng:NextInt(#cats)]
                a.categoryWild, b.categoryWild = true, true
                a.category, b.category = cat, cat
            end
            a.spriteId, b.spriteId = 0, 0
        else
            pIdx = pIdx + 1
            a.spriteId, b.spriteId = pool[pIdx][1], pool[pIdx][2]
            board:SyncCategory(a)
            board:SyncCategory(b)
            if darkSteps[step] then
                a.faceDown, b.faceDown = true, true
            end
        end
        a.groupId, b.groupId = 0, 0
    end
    board:CalcPossibleMatches()
    return true
end

--[[ ============ 5. 固定策略仿真与难度带筛选 ============ ]]

--- 只刷新遮挡缓存（仿真每步调用，跳过 CalcPossibleMatches 的 O(free^2) 重算）
local function RecalcBlockersOnly(board)
    for _, id in ipairs(board.tileOrder) do
        board:CacheRawBlockers(board.tiles[id])
    end
end

--- 单次遍历 free 得到：可配对数 pm（口径同 MahjongGame:GetPossibleMatches）+ 确定性提示对
--- 所有键显式排序，不依赖 pairs() 次序
local function AnalyzeFree(board, tray)
    local free = board:GetRevealedFreeTiles()
    local groups, wilds, cwByCat = {}, {}, {}
    local keys, cwKeys = {}, {}
    for _, t in ipairs(free) do
        if t.wild then
            wilds[#wilds + 1] = t
        elseif t.categoryWild then
            local cat = t.category or ""
            if not cwByCat[cat] then cwByCat[cat] = {}; cwKeys[#cwKeys + 1] = cat end
            cwByCat[cat][#cwByCat[cat] + 1] = t
        else
            local key = Board.MatchKey(t)
            if not groups[key] then groups[key] = {}; keys[#keys + 1] = key end
            groups[key][#groups[key] + 1] = t
        end
    end
    table.sort(keys)
    table.sort(cwKeys)

    -- 提示对（稳定顺序）：普通同图案 → 同分类分类万能 → 分类万能+同分类普通 → 全万能
    local hint = nil
    for _, key in ipairs(keys) do
        if #groups[key] >= 2 then hint = { groups[key][1], groups[key][2] }; break end
    end
    if not hint then
        for _, cat in ipairs(cwKeys) do
            if #cwByCat[cat] >= 2 then hint = { cwByCat[cat][1], cwByCat[cat][2] }; break end
        end
    end
    if not hint then
        for _, key in ipairs(keys) do
            local cat = key:match("^(.-):")
            if cat and cwByCat[cat] and #cwByCat[cat] > 0 then
                hint = { groups[key][1], cwByCat[cat][1] }; break
            end
        end
    end
    if not hint and #wilds >= 2 then hint = { wilds[1], wilds[2] } end
    if not hint and #wilds == 1 then
        for _, key in ipairs(keys) do
            if groups[key] and #groups[key] > 0 then hint = { wilds[1], groups[key][1] }; break end
        end
    end

    local total = 0
    local last = tray[#tray]
    if last then
        local consumed = false
        if last.wild then
            if #wilds > 0 then
                table.remove(wilds); consumed = true
            else
                for _, key in ipairs(keys) do
                    if #groups[key] > 0 then table.remove(groups[key]); consumed = true; break end
                end
                if not consumed then
                    for _, cat in ipairs(cwKeys) do
                        if #cwByCat[cat] > 0 then table.remove(cwByCat[cat]); consumed = true; break end
                    end
                end
            end
        elseif last.categoryWild then
            local cat = last.category or ""
            local prefix = cat .. ":"
            for _, key in ipairs(keys) do
                if key:sub(1, #prefix) == prefix and #groups[key] > 0 then
                    table.remove(groups[key]); consumed = true; break
                end
            end
            if not consumed and cwByCat[cat] and #cwByCat[cat] > 0 then
                table.remove(cwByCat[cat]); consumed = true
            end
            if not consumed and #wilds > 0 then table.remove(wilds); consumed = true end
        else
            local key = Board.MatchKey(last)
            if groups[key] and #groups[key] > 0 then
                table.remove(groups[key]); consumed = true
            elseif last.category and cwByCat[last.category] and #cwByCat[last.category] > 0 then
                table.remove(cwByCat[last.category]); consumed = true
            elseif #wilds > 0 then
                table.remove(wilds); consumed = true
            end
        end
        if consumed then total = total + 1 end
    end

    local oddByCat, oddCats = {}, {}
    for _, key in ipairs(keys) do
        local list = groups[key]
        total = total + math.floor(#list / 2)
        if #list % 2 ~= 0 then
            local cat = key:match("^(.-):")
            if cat then
                if not oddByCat[cat] then oddByCat[cat] = 0; oddCats[#oddCats + 1] = cat end
                oddByCat[cat] = oddByCat[cat] + 1
            end
        end
    end
    table.sort(oddCats)
    local leftoverCw = 0
    for _, cat in ipairs(cwKeys) do
        local list = cwByCat[cat]
        total = total + math.floor(#list / 2)
        if #list % 2 ~= 0 then
            if (oddByCat[cat] or 0) > 0 then
                oddByCat[cat] = oddByCat[cat] - 1
                total = total + 1
            else
                leftoverCw = leftoverCw + 1
            end
        end
    end
    local odd = leftoverCw
    for _, cat in ipairs(oddCats) do odd = odd + oddByCat[cat] end
    local w = #wilds
    local usedWithNormal = math.min(w, odd)
    total = total + usedWithNormal + math.floor((w - usedWithNormal) / 2)
    return free, total, hint
end

local function ClearTrayAdjacent(board, tray)
    local changed = true
    while changed do
        changed = false
        for i = 1, #tray - 1 do
            if board:CanMatch(tray[i], tray[i + 1]) then
                local stars = (tray[i].star and 1 or 0) + (tray[i + 1].star and 1 or 0)
                table.remove(tray, i + 1)
                table.remove(tray, i)
                if stars > 0 then
                    for _ = 1, stars do
                        local pair = board:FindBonusPair()
                        if not pair then break end
                        board:RemoveTile(pair.a)
                        board:RemoveTile(pair.b)
                        RecalcBlockersOnly(board)
                    end
                end
                changed = true
                break
            end
        end
    end
end

--- baseline-v1 同构固定策略仿真（4 格牌槽 + 自动救援，不依赖任何全局随机源）
--@param board 已按 ApplyPairPlan 填好牌面的棋盘
--@param variant 变体行（读取 auto_rescue / auto_rescue_limit）
-- 返回 { openingPairs, avgPossibleMatches, pmDensity, zeroMatchCount, won, trayPeak, rescues }
function M.SimulateFixedStrategy(board, variant)
    local capacity = 4
    local pairsTotal = math.max(1, math.floor(board:GetTileCount() / 2))
    local tray = {}
    local pmSum, pmSamples, zeroCount, trayPeak, rescues = 0, 0, 0, 0, 0
    local free0, openingPairs = AnalyzeFree(board, tray)
    local rescueMax = 0
    if variant then
        -- 仿真把「自动救援 + 主动洗牌库存」合并成固定策略的救援预算；
        -- 纯净日两者皆禁，预算为 0，真实反映其死局压力
        if variant.auto_rescue ~= false then
            local active = variant.shuffle_limit or 0
            if active < 0 then active = 5 end
            rescueMax = (variant.auto_rescue_limit or 5) + active
        end
    end
    local steps, maxSteps = 0, board:GetTileCount() + 24

    while steps < maxSteps do
        if board:GetTileCount() == 0 and #tray == 0 then break end
        local free, pm, hint = AnalyzeFree(board, tray)
        pmSum = pmSum + pm
        pmSamples = pmSamples + 1
        if pm == 0 then zeroCount = zeroCount + 1 end
        if #tray > trayPeak then trayPeak = #tray end

        local last = tray[#tray]
        local pick = nil
        if last then
            for _, t in ipairs(free) do
                if board:CanMatch(t, last) then pick = t; break end
            end
        end
        if not pick and hint then pick = hint[1] end

        -- 危险态或零可消对：确定性洗牌救援（与真实玩法 HasSafeMove + ShuffleRemaining 同源）
        local danger = (#tray >= capacity - 1 and not pick) or (pm == 0 and #tray <= 2)
        if not pick and danger and rescues < rescueMax and board:CanShuffle() then
            board:ShuffleRemaining(last and { last } or nil)
            RecalcBlockersOnly(board)
            rescues = rescues + 1
        elseif pick then
            board:RemoveTile(pick.id)
            RecalcBlockersOnly(board)
            tray[#tray + 1] = pick
            ClearTrayAdjacent(board, tray)
        else
            -- 缓冲一张：优先明牌，layer 最高且 row 最小；全为暗牌时退到全部可选牌
            local pool = free
            if #pool == 0 then pool = board:GetFreeTiles() end
            local best = nil
            for _, t in ipairs(pool) do
                if not best or t.layer > best.layer
                    or (t.layer == best.layer and t.row < best.row)
                    or (t.layer == best.layer and t.row == best.row and t.id < best.id) then
                    best = t
                end
            end
            if not best then break end
            board:RemoveTile(best.id)
            RecalcBlockersOnly(board)
            tray[#tray + 1] = best
            ClearTrayAdjacent(board, tray)
        end
        if #tray >= capacity then break end
        steps = steps + 1
    end

    return {
        openingPairs = openingPairs,
        avgPossibleMatches = pmSamples > 0 and (pmSum / pmSamples) or 0,
        pmDensity = pmSamples > 0 and (pmSum / pmSamples / pairsTotal) or 0,
        zeroMatchCount = zeroCount,
        won = (board:GetTileCount() == 0 and #tray == 0),
        trayPeak = trayPeak,
        rescues = rescues,
        tilesLeft = board:GetTileCount(),
        trayLeft = #tray,
        steps = steps,
    }
end

local function BandPenalty(v, lo, hi)
    if v < lo then return lo - v end
    if v > hi then return v - hi end
    return 0
end

function M.ScreenCandidate(board, variant)
    local r = M.SimulateFixedStrategy(board, variant)
    -- pmDensity 已在仿真里按开局对数归一
    local opening = r.openingPairs
    local cost = BandPenalty(opening, variant.opening_pairs_min or 0, variant.opening_pairs_max or 99) * 4
              + BandPenalty(r.pmDensity, variant.pm_density_min or 0, variant.pm_density_max or 1) * 200
              + math.max(0, r.zeroMatchCount - (variant.max_zero_match or 99)) * 3
              + (r.won and 0 or 2)
              + (r.tilesLeft or 0) * 0.02
    return cost, r
end

--[[ ============ 6. 对外构建入口 ============ ]]

--- 导出稳定牌面描述：{ [tileId] = {spriteId, star, wild, categoryWild, category, faceDown} }
function M.ExportFacePlan(board)
    local faces = {}
    for _, id in ipairs(board.tileOrder) do
        local t = board.tiles[id]
        faces[id] = {
            spriteId = t.spriteId or 0,
            star = t.star == true,
            wild = t.wild == true,
            categoryWild = t.categoryWild == true,
            category = t.category,
            faceDown = t.faceDown == true,
        }
    end
    return faces
end

--- 按 boardSpec.faces 精确写回棋盘（跳过 FillSprites）
function M.ApplyBoardSpec(board, faces)
    for id, f in pairs(faces) do
        local t = board.tiles[id]
        if t then
            t.spriteId = f.spriteId or 0
            t.star = f.star == true
            t.wild = f.wild == true
            t.categoryWild = f.categoryWild == true
            t.category = f.category
            t.faceDown = f.faceDown == true
            t.groupId = 0
        end
    end
    for _, id in ipairs(board.tileOrder) do board.tiles[id].excluded = false end
    board:CalcPossibleMatches()
    return true
end

--- 生成某挑战日的唯一棋盘描述
--@param dateKey string "YYYYMMDD"
--@param variant table 变体行（MahjongConfig.GetChallengeVariantById 输出）
--@param shellsById table { [shellId] = shell行 }
--@param themeInfo table { spriteCount, categoryMap, categories }
--@param keyList number[] 参与轮换的变体 id 列表（有序）
--@param seedVersion number
--@param candidateCount number
function M.Build(dateKey, variant, shellsById, themeInfo, keyList, seedVersion, candidateCount)
    local keys = {}
    for _, k in ipairs(keyList or {}) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    local meta = string.format("%s|%s|v%d|m%s|k%s", dateKey, tostring(variant.variant_id),
                               tonumber(seedVersion) or 1, tostring(variant.effective_month),
                               table.concat(keys, ","))
    local genRng = M.NewRng(M.FNV1a32(meta))
    local playRng = M.NewRng(M.FNV1a32(meta .. "|play"))
    candidateCount = tonumber(candidateCount) or 24

    local pool = variant.shell_pool or {}
    if #pool == 0 then return nil end
    local primaryShellId = pool[genRng:NextInt(#pool)]

    local best = nil
    for k = 1, candidateCount do
        -- 候选级扩大搜索空间：壳池 + 4 种保格变换 + 拆除序/牌面分配均由独立确定性流派生
        local candSeed = genRng:NextU32()
        local candRng = M.NewRng(M.FNV1a32(meta .. "|c" .. k .. "|" .. candSeed))
        local shellId = (k == 1) and primaryShellId or pool[candRng:NextInt(#pool)]
        local chosenShell = shellsById[shellId]
        if chosenShell then
            local transformId = candRng:NextInt(4)
            local cfg = {
                vertSize = chosenShell.vert_size,
                horSize = chosenShell.hor_size,
                distX = 0, distY = 0,
                scale = chosenShell.scale or 0.7,
                backGround = 0, fillType = 2,
                cells = M.TransformCells(chosenShell.cells, chosenShell.vert_size,
                                         chosenShell.hor_size, transformId),
            }
            local board = Board.New(cfg)
            board:SetCategoryMap(themeInfo.categoryMap)
            board:SetRng(M.NewRng(M.FNV1a32(meta .. "|c" .. k .. "|play")))
            local planRng = M.NewRng(M.FNV1a32(meta .. "|c" .. k .. "|" .. candSeed .. "|plan"))
            local order = M.BuildRemovalOrder(board, planRng, variant.order_bias)
            if order then
                M.ApplyPairPlan(board, order, variant, planRng,
                                themeInfo.spriteCount, themeInfo.categoryMap, themeInfo.categories)
                local faces = M.ExportFacePlan(board)
                local cost, metrics = M.ScreenCandidate(board, variant)
                if not best or cost < best.cost then
                    best = {
                        cfg = cfg,
                        faces = faces,
                        cost = cost,
                        metrics = metrics,
                        seedMeta = meta,
                        transformId = transformId,
                        shellId = chosenShell.id,
                        candidateIndex = k,
                        candSeed = candSeed,
                    }
                end
            end
        end
    end
    if best then best.playRng = playRng end
    return best
end

return M
