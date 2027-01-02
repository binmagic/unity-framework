--[[
-- 挑战生成器离线门禁（由 verify.mjs 在 Lua 5.3 VM 中加载运行时代码执行）
-- 校验：几何不变量 / 构造性可解 / 跨端确定性 / 难度带 / 性能
--]]
local Config = require "DataCenter.Mahjong.MahjongConfig"
local Challenge = require "DataCenter.Mahjong.MahjongChallenge"
local Gen = require "DataCenter.Mahjong.MahjongChallengeGen"
local Board = require "DataCenter.Mahjong.MahjongBoard"

_G.Challenge = Challenge

local function serializeCells(cfg)
    local parts = {}
    for _, def in ipairs(cfg.cells) do
        parts[#parts + 1] = string.format("%d;%d;%s", def[1], def[2], table.concat(def[3], ","))
    end
    table.sort(parts)
    return table.concat(parts, "|")
end

local function serializeFaces(board, faces)
    local parts = {}
    for _, id in ipairs(board.tileOrder) do
        local f = faces[id]
        parts[#parts + 1] = string.format("%d:%d:%d:%d:%d:%s:%d",
            id, f.spriteId or 0, f.star and 1 or 0, f.wild and 1 or 0,
            f.categoryWild and 1 or 0, tostring(f.category or ""), f.faceDown and 1 or 0)
    end
    return table.concat(parts, "|")
end

local function checkGeometry(cfg)
    local board = Board.New(cfg)
    local issues = {}
    local n = board:GetTileCount()
    if n % 2 ~= 0 then issues[#issues + 1] = "odd tile count " .. n end
    if #board.tileOrder ~= n then issues[#issues + 1] = "tileOrder mismatch" end
    local layerCounts = {}
    local upper, seam = 0, 0
    for _, id in ipairs(board.tileOrder) do
        local t = board.tiles[id]
        if #t.occupied ~= 4 then issues[#issues + 1] = "tile " .. id .. " occupied=" .. #t.occupied end
        layerCounts[t.layer] = (layerCounts[t.layer] or 0) + 1
        -- 硬约束：4 格全支撑（与 MahjongBoard:AddLayerOnTop 规则 2 一致）
        -- 软指标：>=2 张不同下层牌支撑的骑缝比例（AddLayerOnTop 规则 4 允许退化为 1 张支撑）
        local supporters = {}
        for _, p in ipairs(t.occupied) do
            if t.layer > 0 then
                local below = board:GetLayerObject(board.cells[p[1]][p[2]], t.layer - 1, true)
                if not below then issues[#issues + 1] = "tile " .. id .. " unsupported"; break end
                supporters[below.id] = true
            end
        end
        if t.layer > 0 then
            upper = upper + 1
            local cnt = 0
            for _ in pairs(supporters) do cnt = cnt + 1 end
            if cnt >= 2 then seam = seam + 1 end
        end
    end
    local layers = {}
    for l in pairs(layerCounts) do layers[#layers + 1] = l end
    table.sort(layers)
    for i = 2, #layers do
        if layerCounts[layers[i]] >= layerCounts[layers[i - 1]] then
            issues[#issues + 1] = "layer " .. layers[i] .. " not strictly smaller"
        end
    end
    if not board:CanShuffle() then issues[#issues + 1] = "CanShuffle=false" end
    return issues, n, board, (upper > 0 and seam / upper or 1)
end

local function checkConstructive(spec, variant, themeInfo)
    local board = Board.New(spec.cfg)
    board:SetCategoryMap(themeInfo.categoryMap)
    Gen.ApplyBoardSpec(board, spec.faces)
    local candRng = Gen.NewRng(Gen.FNV1a32(spec.seedMeta .. "|c" .. spec.candidateIndex .. "|" .. spec.candSeed .. "|plan"))
    local order = Gen.BuildRemovalOrder(board, candRng, variant.order_bias)
    if not order then return false, "no removal order" end
    local tray = {}
    for step, pair in ipairs(order) do
        local a, b = board:GetTile(pair[1]), board:GetTile(pair[2])
        if not a or not b then return false, "missing tile at step " .. step end
        if not board:IsFreeToMatch(a) or not board:IsFreeToMatch(b) then
            return false, "pair not free at step " .. step
        end
        if not board:CanMatch(a, b) then return false, "pair cannot match at step " .. step end
        board:RemoveTile(a.id)
        board:RemoveTile(b.id)
        board:RecalcAfterRemoval()
        tray[#tray + 1] = a
        tray[#tray + 1] = b
        if not (board:CanMatch(tray[#tray - 1], tray[#tray])) then
            return false, "tray adjacency broken at step " .. step
        end
        table.remove(tray)
        table.remove(tray)
    end
    if board:GetTileCount() ~= 0 or #tray ~= 0 then return false, "not cleared" end
    return true, "ok"
end

local function bandHit(v, lo, hi)
    if v == nil then return false end
    return v >= lo - 1e-9 and v <= hi + 1e-9
end

-- 主入口：由 JS 注入 ChallengeTestDays 与 ChallengeTestVariants
function ChallengeVerifyRun(days, forceVariants)
    local report = {
        total = 0, geomFail = 0, solvableFail = 0, detFail = 0,
        openingHit = 0, densityHit = 0, zeroHit = 0,
        wonCount = 0, tileMin = 99999, tileMax = 0,
        maxMs = 0, totalMs = 0,
        samples = {}, failures = {},
    }
    local variants = Config.GetChallengeVariants()
    local shells = {}
    for _, v in ipairs(variants) do
        for _, sid in ipairs(v.shell_pool) do shells[sid] = Config.GetChallengeShell(sid) end
    end
    local rotIds = {}
    for _, v in ipairs(variants) do rotIds[#rotIds + 1] = v.id end
    local themeInfo = Config.GetThemeInfo(0)
    local seedVer = Config.GetNumber("challenge_seed_version", 1)
    local candCount = Config.GetNumber("challenge_candidate_count", 24)

    for _, dateKey in ipairs(days) do
        local natVariant = Challenge.VariantForDate(dateKey)
        local list = forceVariants and variants or { natVariant }
        for _, variant in ipairs(list) do
            if variant then
                local t0 = os.clock()
                local spec = Gen.Build(dateKey, variant, shells, themeInfo, rotIds, seedVer, candCount)
                local elapsed = (os.clock() - t0) * 1000
                report.total = report.total + 1
                report.totalMs = report.totalMs + elapsed
                if elapsed > report.maxMs then report.maxMs = elapsed end
                if not spec then
                    report.geomFail = report.geomFail + 1
                    report.failures[#report.failures + 1] = dateKey .. " " .. variant.variant_id .. ": build nil"
                else
                    local issues, n, board = checkGeometry(spec.cfg)
                    if n < report.tileMin then report.tileMin = n end
                    if n > report.tileMax then report.tileMax = n end
                    if #issues > 0 then
                        report.geomFail = report.geomFail + 1
                        report.failures[#report.failures + 1] = dateKey .. " " .. variant.variant_id .. ": " .. table.concat(issues, "; ")
                    end
                    local ok, msg = checkConstructive(spec, variant, themeInfo)
                    if not ok then
                        report.solvableFail = report.solvableFail + 1
                        report.failures[#report.failures + 1] = dateKey .. " " .. variant.variant_id .. ": " .. msg
                    end
                    local m = spec.metrics
                    if m then
                        if bandHit(m.openingPairs, variant.opening_pairs_min, variant.opening_pairs_max) then
                            report.openingHit = report.openingHit + 1
                        end
                        if bandHit(m.pmDensity, variant.pm_density_min, variant.pm_density_max) then
                            report.densityHit = report.densityHit + 1
                        end
                        if m.zeroMatchCount <= (variant.max_zero_match or 99) then
                            report.zeroHit = report.zeroHit + 1
                        end
                        if m.won then report.wonCount = report.wonCount + 1 end
                        if #report.samples < 8 then
                            report.samples[#report.samples + 1] = string.format(
                                "%s %s tiles=%d shell=%d tf=%d c=%d op=%d pm=%.4f zero=%d won=%s cost=%.2f ms=%.1f %s",
                                dateKey, variant.variant_id, n, spec.shellId or 0, spec.transformId or 0,
                                spec.candidateIndex or 0, m.openingPairs, m.pmDensity or 0,
                                m.zeroMatchCount or 0, tostring(m.won), spec.cost or 0, elapsed,
                                "left=" .. tostring(m.tilesLeft) .. "/" .. tostring(m.trayLeft) .. " rescues=" .. tostring(m.rescues))
                        end
                    end
                    -- 确定性回放抽样（每第 37 个）
                    if report.total % 37 == 0 then
                        local spec2 = Gen.Build(dateKey, variant, shells, themeInfo, rotIds, seedVer, candCount)
                        if not spec2
                            or serializeCells(spec.cfg) ~= serializeCells(spec2.cfg)
                            or serializeFaces(board, spec.faces) ~= serializeFaces(Board.New(spec2.cfg), spec2.faces) then
                            report.detFail = report.detFail + 1
                            report.failures[#report.failures + 1] = dateKey .. " " .. variant.variant_id .. ": replay differs"
                        end
                    end
                end
            end
        end
    end
    return report
end

--- 骨架严格门禁：逐骨架报告几何问题数（4 格全支撑 / >=2 骑缝支撑 / 层严格递减 / CanShuffle）
function ChallengeShellAudit()
    local seen, out = {}, {}
    for _, v in ipairs(Config.GetChallengeVariants()) do
        for _, sid in ipairs(v.shell_pool) do
            if not seen[sid] then
                seen[sid] = true
                local sh = Config.GetChallengeShell(sid)
                local cfg = { vertSize = sh.vert_size, horSize = sh.hor_size, cells = sh.cells }
                local issues, n, _, seamRatio = checkGeometry(cfg)
                out[#out + 1] = string.format("shell=%d %s tiles=%d seam=%.2f issues=%d %s",
                    sid, sh.name, n, seamRatio, #issues,
                    #issues > 0 and table.concat(issues, "; ") or "OK")
            end
        end
    end
    table.sort(out)
    return out
end

--- 从源关卡表审计全部关卡的严格几何不变量，用于挑选新骨架
function ChallengeAuditSourceLevels(list)
    local out = {}
    for _, rec in ipairs(list) do
        local cfg = { vertSize = rec.vertSize, horSize = rec.horSize, cells = {} }
        for grp in string.gmatch(rec.cellsRaw, "([^|]+)") do
            local fields = string.split(grp, ";")
            if fields and #fields >= 3 then
                local layers = string.string2array_i(fields[3], ",")
                cfg.cells[#cfg.cells + 1] = { tonumber(fields[1]), tonumber(fields[2]), layers or {} }
            end
        end
        local issues, n = checkGeometry(cfg)
        out[#out + 1] = string.format("L%d tiles=%d issues=%d %s",
            rec.id, n, #issues, #issues == 0 and "CLEAN" or "BAD")
    end
    return out
end

function ChallengeVerifyState()
    local st = _G.ChallengeTestState
    if not st then return "no_state" end
    local d = require "DataCenter.Mahjong.MahjongData"
    local obj = setmetatable({}, getmetatable(d))
    -- 直接复用 __init 以加载测试存档
    d.__init(obj)
    return st(obj)
end
