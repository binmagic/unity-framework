--[[
 * [INPUT]: 依赖 Util.GameAgent.Registry（注册 API）、Provider/WindowProvider（窗口枚举）、
 *          Provider/Json、Provider/EventBuffer（只读指标统计）；业务侧只读
 *          DataCenter.Mahjong.MahjongGame.GetInstance() 与
 *          DataCenter.Mahjong.MahjongConfig.GetNumber()（全部 pcall 判空）
 * [OUTPUT]: 对外提供 MahjongPack（注册函数：别名表 / 12 条只读查询 / 10 条 macro 动作 /
 *          summary / state / hints / intro / Widget Map / playbook / 事件类型）
 * [POS]: 麻将游戏专属 Pack。**换游戏时只重写本文件，桥与网关零改动**（M9 T9.3）
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 命名空间用 `mahjong.`：`ui.` / `core.` / `gm.` 是保留前缀（见 Registry）。
 *
 * 遵循设计 §4.4：Pack 只声明与转接，不写业务逻辑。本 Pack 全部动作均为 macro，
 * 只经 ui.click + @alias（或棋盘牌的稳定 nodeId）走真实 UI 注入，零 handler、零 bypassUi；
 * UI 改版只需改别名表，Agent 侧工具面与守则零改动。
 *
 * 暗牌不泄露：查询里 faceDown 的牌 spriteId 为 null；只读提示只取已翻面牌，
 * 与 MahjongGame:GetPossibleMatches / FindHintTiles 的口径一致。
--]]

local WindowProvider = require "Util.GameAgent.Provider.WindowProvider"
local Json = require "Util.GameAgent.Provider.Json"
local EventBuffer = require "Util.GameAgent.Provider.EventBuffer"

local MahjongPack = {}

local EV_PREFIX = "gameplay.mahjong."
local EV_TILE_PICKED = EV_PREFIX .. "tilePicked"
local EV_LEVEL_STARTED = EV_PREFIX .. "levelStarted"
local EV_HINT_USED = EV_PREFIX .. "hintUsed"
local EV_SHUFFLE_USED = EV_PREFIX .. "shuffleUsed"
local EV_UNDO_USED = EV_PREFIX .. "undoUsed"
local EV_NEXT_LEVEL = EV_PREFIX .. "nextLevel"
local EV_BACK_TO_MAP = EV_PREFIX .. "backToMap"

local FOOTER = "MahjongPlay#FooterGui/FooterPanel/PanelScroll/ViewPort/Content/"

--- 常驻调试窗口不参与 flow 推导：否则 core.flow / gameplay.window 恒显示 MahjongDebug，
--- 掩盖真实游戏界面。observe 的 windows 列表仍如实列出它，仅状态推导忽略。
local IGNORED_WINDOWS = { MahjongDebug = true }

--------------------------------------------------------------------------------
-- 只读工具（全部 pcall 判空；取不到就回 null，不编造）
--------------------------------------------------------------------------------

local function orNull(v)
    if v == nil then
        return Json.Null()
    end
    return v
end

--- 安全读字段（跨语言对象 / userdata 一律 pcall）。
local function fieldOf(obj, key)
    if obj == nil then
        return nil
    end
    local ok, value = pcall(function() return obj[key] end)
    if ok then
        return value
    end
    return nil
end

--- 安全调冒号方法；失败 / 不存在返回 nil。
local function safeCall(obj, method, ...)
    if obj == nil then
        return nil
    end
    local okFn, fn = pcall(function() return obj[method] end)
    if not okFn or type(fn) ~= "function" then
        return nil
    end
    local okCall, result = pcall(fn, obj, ...)
    if okCall then
        return result
    end
    return nil
end

--- 取玩法权威单例（未加载时按需 require，失败返回 nil）。
local function mahjongGame()
    local mod = nil
    if package ~= nil and package.loaded ~= nil then
        mod = package.loaded["DataCenter.Mahjong.MahjongGame"]
    end
    if mod == nil then
        local ok, loaded = pcall(require, "DataCenter.Mahjong.MahjongGame")
        if not ok then
            return nil
        end
        mod = loaded
    end
    local ok, inst = pcall(function() return mod.GetInstance() end)
    if not ok then
        return nil
    end
    return inst
end

--- 取棋盘对象（未 LoadLevel 时为 nil）。
local function boardOf(game)
    return fieldOf(game, "board")
end

--- 读 mahjong_config 数值常量，缺表 / 缺键回退 default。
local function configNumber(key, default)
    local ok, mod = pcall(require, "DataCenter.Mahjong.MahjongConfig")
    if not ok or mod == nil then
        return default
    end
    local okNum, value = pcall(mod.GetNumber, key, default)
    if okNum and value ~= nil then
        return value
    end
    return default
end

--- 栈顶就绪窗口名（与 Snapshot.windows 的排序同源，忽略常驻调试窗）。
local function topWindow()
    local entries = WindowProvider.Collect()
    for i = 1, #entries do
        local name = entries[i].name
        if entries[i].ready and not IGNORED_WINDOWS[name] then
            return name
        end
    end
    return nil
end

--- 牌描述。faceDown 为 true 时 spriteId 为 null，避免通过 MCP 泄露暗牌图案。
local function describeTile(t)
    if t == nil then
        return nil
    end
    local id = fieldOf(t, "id")
    local faceDown = fieldOf(t, "faceDown") == true
    return Json.Object({
        id = orNull(id),
        row = orNull(fieldOf(t, "row")),
        col = orNull(fieldOf(t, "col")),
        layer = orNull(fieldOf(t, "layer")),
        faceDown = faceDown,
        star = fieldOf(t, "star") == true,
        wild = fieldOf(t, "wild") == true,
        categoryWild = fieldOf(t, "categoryWild") == true,
        category = orNull(fieldOf(t, "category")),
        spriteId = faceDown and Json.Null() or orNull(fieldOf(t, "spriteId")),
        nodeId = id ~= nil and ("MahjongPlay#Board/MahjongTile_" .. tostring(id)) or Json.Null(),
    })
end

--------------------------------------------------------------------------------
-- query
--------------------------------------------------------------------------------

--- 当前局面：HUD 数值 + 牌槽 + 可选牌。只读，不消耗任何道具。
local function queryState()
    local game = mahjongGame()
    local board = boardOf(game)
    local active = game ~= nil and board ~= nil

    local tray = Json.Array({})
    local freeTiles = Json.Array({})
    if active then
        local rawTray = safeCall(game, "GetTray") or {}
        local trayList = {}
        for i = 1, #rawTray do
            local desc = describeTile(rawTray[i])
            if desc ~= nil then
                trayList[i] = Json.Object({
                    position = i,
                    id = desc.id,
                    spriteId = desc.spriteId,
                    star = desc.star,
                    wild = desc.wild,
                    categoryWild = desc.categoryWild,
                    category = desc.category,
                })
            end
        end
        tray = Json.Array(trayList)

        local rawFree = safeCall(board, "GetFreeTiles") or {}
        local freeList = {}
        for i = 1, #rawFree do
            freeList[i] = describeTile(rawFree[i])
        end
        freeTiles = Json.Array(freeList)
    end

    return Json.Object({
        available = active,
        window = orNull(topWindow()),
        level = active and orNull(safeCall(game, "GetCurrentLevel")) or Json.Null(),
        score = active and orNull(safeCall(game, "GetScore")) or Json.Null(),
        matchCount = active and orNull(safeCall(game, "GetMatchCount")) or Json.Null(),
        possibleMatches = active and orNull(safeCall(game, "GetPossibleMatches")) or Json.Null(),
        comboLevel = active and orNull(safeCall(game, "GetComboLevel")) or Json.Null(),
        comboMultiplier = active and orNull(safeCall(game, "GetComboMultiplier")) or Json.Null(),
        tilesLeft = active and orNull(safeCall(board, "GetTileCount")) or Json.Null(),
        trayCapacity = active and orNull(safeCall(game, "GetTrayCapacity")) or Json.Null(),
        trayCount = active and orNull(safeCall(game, "GetTrayCount")) or Json.Null(),
        hints = active and orNull(safeCall(game, "GetHintCount")) or Json.Null(),
        shuffles = active and orNull(safeCall(game, "GetShuffleCount")) or Json.Null(),
        undoSteps = active and orNull(safeCall(game, "GetUndoCount")) or Json.Null(),
        coins = active and orNull(safeCall(game, "GetCoins")) or Json.Null(),
        won = active and (fieldOf(game, "won") == true) or false,
        paused = active and (fieldOf(game, "paused") == true) or false,
        loseReason = active and orNull(fieldOf(game, "loseReason")) or Json.Null(),
        stars = active and orNull(safeCall(game, "GetStars")) or Json.Null(),
        tray = tray,
        freeTiles = freeTiles,
    })
end

--- 只读提示：复用 FindHintTiles 但不扣次数、不高亮；只取已翻面牌。
local function queryHint()
    local game = mahjongGame()
    local board = boardOf(game)
    if game == nil or board == nil then
        return {
            available = false,
            tiles = Json.Array({}),
            trayIndex = Json.Null(),
            hintsLeft = Json.Null(),
            note = "当前不在牌局中",
        }
    end

    local ok, picked, trayIndex = pcall(function() return game:FindHintTiles() end)
    if not ok or type(picked) ~= "table" then
        return {
            available = false,
            tiles = Json.Array({}),
            trayIndex = Json.Null(),
            hintsLeft = orNull(safeCall(game, "GetHintCount")),
            note = "提示计算失败: " .. tostring(picked),
        }
    end

    local list = {}
    for i = 1, #picked do
        local id = fieldOf(picked[i], "id")
        local tile = id ~= nil and safeCall(board, "GetTile", id) or nil
        list[i] = describeTile(tile or picked[i])
    end

    return {
        available = true,
        tiles = Json.Array(list),
        trayIndex = orNull(trayIndex),
        hintsLeft = orNull(safeCall(game, "GetHintCount")),
        note = "只读提示，不消耗提示次数；要实际高亮请使用 game_invoke(mahjong.useHint)",
    }
end

--- 关卡与存档进度。
local function queryLevel()
    local game = mahjongGame()
    local data = game ~= nil and safeCall(game, "GetData") or nil
    local cfgOk, Config = pcall(require, "DataCenter.Mahjong.MahjongConfig")
    local levelCount = nil
    if cfgOk and Config ~= nil then
        local okCount, count = pcall(Config.GetLevelCount)
        if okCount then
            levelCount = count
        end
    end
    local cur = game ~= nil and safeCall(game, "GetCurrentLevel") or nil
    local topPassed = data ~= nil and safeCall(data, "GetTopPassedLevel") or nil
    local stars = nil
    if data ~= nil and cur ~= nil then
        stars = safeCall(data, "GetStars", cur)
    end

    return {
        available = game ~= nil and data ~= nil,
        currentLevel = orNull(cur),
        startLevel = game ~= nil and orNull(safeCall(game, "GetStartLevel")) or Json.Null(),
        topPassedLevel = orNull(topPassed),
        levelCount = orNull(levelCount),
        hasCurrentLevel = (game ~= nil and cur ~= nil and safeCall(game, "HasLevel", cur) == true) or false,
        stars = orNull(stars),
        themeIndex = data ~= nil and orNull(safeCall(data, "GetThemeIndex")) or Json.Null(),
        fullName = data ~= nil and orNull(safeCall(data, "GetFullName")) or Json.Null(),
    }
end

--- 静态玩法规则（来自 mahjong_config，缺表回默认）。
local function queryRules()
    return {
        game = "Vita Mahjong 4 格牌槽",
        trayCapacity = configNumber("tray_capacity", 4),
        matchScoreBase = configNumber("match_score_base", 240),
        starRatio2 = configNumber("star_ratio_2", 1.20),
        starRatio3 = configNumber("star_ratio_3", 1.45),
        pairRule = "点棋盘可选牌（上方无遮挡且左/右至少一侧畅通）飞入顶部牌槽末尾；牌槽保持放入顺序，只有紧邻两张可配对才消除，消除后右侧左移并连锁",
        loseRule = "牌槽满且无相邻可消对，或无安全可点牌且无法洗牌救援 → 失败",
        winRule = "棋盘清空且牌槽为空 → 胜利；base_total=开局对数×match_score_base，按 1.20 / 1.45 倍评 1–3 星，通关保底 1 星",
        specialTiles = "星牌只与星牌/全万能牌配对并额外消一对；任意牌可与任何牌配对；分类万能牌只与同分类牌配对；暗牌在棋盘上不可见图案，查询与提示均不泄露",
    }
end

--- 当前关卡静态布局（难度评估用）。只输出结构统计：牌数、层数分布、堆叠格与特殊牌数量，
--- 不输出任何 spriteId，暗牌只计入 faceDownCount。
local function queryLevelLayout()
    local game = mahjongGame()
    local board = boardOf(game)
    local active = game ~= nil and board ~= nil
    if not active then
        return { available = false, level = Json.Null() }
    end

    local order = fieldOf(board, "tileOrder") or {}
    local tiles = fieldOf(board, "tiles") or {}
    local layerDist = {}
    local posLayers = {}
    local faceDownCount = 0
    local specialCount = 0
    local stackedCells = 0
    local maxLayer = 0

    for i = 1, #order do
        local t = tiles[order[i]]
        if t ~= nil then
            local layer = fieldOf(t, "layer") or 0
            local key = tostring(layer)
            layerDist[key] = (layerDist[key] or 0) + 1
            if layer > maxLayer then
                maxLayer = layer
            end
            if fieldOf(t, "faceDown") == true then
                faceDownCount = faceDownCount + 1
            end
            if fieldOf(t, "star") == true or fieldOf(t, "wild") == true
                or fieldOf(t, "categoryWild") == true then
                specialCount = specialCount + 1
            end
            local r = fieldOf(t, "row")
            local c = fieldOf(t, "col")
            if r ~= nil and c ~= nil then
                local posKey = tostring(r) .. "," .. tostring(c) .. "," .. tostring(layer)
                posLayers[posKey] = true
            end
        end
    end

    local posCount = {}
    for key in pairs(posLayers) do
        local r, c = string.match(key, "^(%d+),(%d+),")
        if r ~= nil and c ~= nil then
            local cellKey = r .. "," .. c
            posCount[cellKey] = (posCount[cellKey] or 0) + 1
        end
    end
    for _, n in pairs(posCount) do
        if n > 1 then
            stackedCells = stackedCells + 1
        end
    end

    local tileCount = #order
    return {
        available = true,
        level = orNull(safeCall(game, "GetCurrentLevel")),
        vertSize = orNull(fieldOf(board, "vertSize")),
        horSize = orNull(fieldOf(board, "horSize")),
        tileCount = tileCount,
        pairs = math.floor(tileCount / 2),
        maxLayer = maxLayer,
        layerDist = Json.Object(layerDist),
        stackedCells = stackedCells,
        faceDownCount = faceDownCount,
        specialCount = specialCount,
    }
end

--- 观测时钟：只用于难度评估的近似耗时，不触碰游戏逻辑。
local traceClock = { level = nil, start = nil }
local function nowSeconds()
    local ok, value = pcall(function() return UnityEngine.Time.realtimeSinceStartup end)
    if ok and type(value) == "number" then
        return value
    end
    local okClock, clock = pcall(function() return os.clock() end)
    if okClock and type(clock) == "number" then
        return clock
    end
    return nil
end

--- 单步决策轨迹采样（emit 的 dataQuery 与 AI 均可调用；只读、不扣道具）。
--- params.tileId 指定本步点的牌；params.reset=true 在进关 / 重开时重置观测计时。
local function queryTrace(params)
    local game = mahjongGame()
    local board = boardOf(game)
    local active = game ~= nil and board ~= nil
    local level = active and safeCall(game, "GetCurrentLevel") or nil
    local now = nowSeconds()
    if active and (params.reset == true or traceClock.level ~= level or traceClock.start == nil) then
        traceClock.level = level
        traceClock.start = now
    end
    local elapsedMs = Json.Null()
    if active and now ~= nil and traceClock.start ~= nil then
        elapsedMs = math.max(0, math.floor((now - traceClock.start) * 1000))
    end

    local spriteId = Json.Null()
    local tileId = params.tileId
    if active and tileId ~= nil then
        local tile = safeCall(board, "GetTile", tileId)
        local faceDown = fieldOf(tile, "faceDown") == true
        if tile ~= nil and not faceDown then
            spriteId = orNull(fieldOf(tile, "spriteId"))
        else
            -- 已点入牌槽的暗牌会翻面：只从牌槽记录取 spriteId，不从棋盘泄露
            local rawTray = safeCall(game, "GetTray") or {}
            for i = 1, #rawTray do
                if fieldOf(rawTray[i], "id") == tileId then
                    spriteId = orNull(fieldOf(rawTray[i], "spriteId"))
                    break
                end
            end
        end
    end

    return {
        available = active,
        level = orNull(level),
        tileId = orNull(tileId),
        spriteId = spriteId,
        score = active and orNull(safeCall(game, "GetScore")) or Json.Null(),
        trayCount = active and orNull(safeCall(game, "GetTrayCount")) or Json.Null(),
        trayCapacity = active and orNull(safeCall(game, "GetTrayCapacity")) or Json.Null(),
        possibleMatches = active and orNull(safeCall(game, "GetPossibleMatches")) or Json.Null(),
        matchCount = active and orNull(safeCall(game, "GetMatchCount")) or Json.Null(),
        elapsedMs = elapsedMs,
        won = active and (fieldOf(game, "won") == true) or false,
        paused = active and (fieldOf(game, "paused") == true) or false,
    }
end

--- 本关难度指标汇总。完全只读：从 EventBuffer 只读快照里按最后一次 levelStarted
--- 切出本关窗口，不维护 Pack 可变状态，也不推进事件游标。
local function queryMetrics()
    local game = mahjongGame()
    local board = boardOf(game)
    local active = game ~= nil and board ~= nil
    local snap = EventBuffer.Snapshot(nil, EventBuffer.CAPACITY)
    local entries = snap ~= nil and snap.entries or {}
    local startIdx = 1
    for i = 1, #entries do
        if entries[i].type == EV_LEVEL_STARTED then
            startIdx = i
        end
    end

    local picks, shuffles, rescues, undos, hints = 0, 0, 0, 0, 0
    local zeroMatchSamples, trayPeak = 0, Json.Null()
    local lastElapsedMs = Json.Null()
    for i = startIdx, #entries do
        local e = entries[i]
        local d = e.data or {}
        if e.type == EV_TILE_PICKED then
            picks = picks + 1
            if d.possibleMatches == 0 then
                zeroMatchSamples = zeroMatchSamples + 1
            end
            if type(d.trayCount) == "number" then
                if Json.IsNull(trayPeak) or d.trayCount > trayPeak then
                    trayPeak = d.trayCount
                end
            end
            if type(d.elapsedMs) == "number" then
                lastElapsedMs = d.elapsedMs
            end
        elseif e.type == EV_SHUFFLE_USED then
            shuffles = shuffles + 1
            if d.from == "MahjongLose" then
                rescues = rescues + 1
            end
        elseif e.type == EV_UNDO_USED then
            undos = undos + 1
        elseif e.type == EV_HINT_USED then
            hints = hints + 1
        end
    end

    if active then
        local trace = queryTrace({})
        if not Json.IsNull(trace.elapsedMs) then
            lastElapsedMs = trace.elapsedMs
        end
    end

    return {
        available = active,
        level = active and orNull(safeCall(game, "GetCurrentLevel")) or Json.Null(),
        tilesLeft = active and orNull(safeCall(board, "GetTileCount")) or Json.Null(),
        won = active and (fieldOf(game, "won") == true) or false,
        picks = picks,
        shuffles = shuffles,
        rescues = rescues,
        undos = undos,
        hints = hints,
        zeroMatchSamples = zeroMatchSamples,
        trayPeak = trayPeak,
        elapsedMs = lastElapsedMs,
        eventWindow = math.max(0, #entries - startIdx + 1),
        evicted = snap ~= nil and (snap.evicted or 0) or 0,
        note = "从最后一次 gameplay.mahjong.levelStarted 起的只读事件统计；elapsedMs 为 AI 观测近似耗时",
    }
end

--------------------------------------------------------------------------------
-- summary / state / hints
--------------------------------------------------------------------------------

--- 快照 gameplay 摘要：一眼看懂局面，字段与 queryState 一致但只留标量。
local function summary()
    local game = mahjongGame()
    local board = boardOf(game)
    local active = game ~= nil and board ~= nil

    return Json.Object({
        pack = "mahjong",
        window = orNull(topWindow()),
        active = active,
        level = active and orNull(safeCall(game, "GetCurrentLevel")) or Json.Null(),
        score = active and orNull(safeCall(game, "GetScore")) or Json.Null(),
        tilesLeft = active and orNull(safeCall(board, "GetTileCount")) or Json.Null(),
        trayCount = active and orNull(safeCall(game, "GetTrayCount")) or Json.Null(),
        trayCapacity = active and orNull(safeCall(game, "GetTrayCapacity")) or Json.Null(),
        possibleMatches = active and orNull(safeCall(game, "GetPossibleMatches")) or Json.Null(),
        hints = active and orNull(safeCall(game, "GetHintCount")) or Json.Null(),
        shuffles = active and orNull(safeCall(game, "GetShuffleCount")) or Json.Null(),
        won = active and (fieldOf(game, "won") == true) or false,
        paused = active and (fieldOf(game, "paused") == true) or false,
    })
end

--- 流程状态。本游戏无独立状态机，flow 由窗口栈推导，
--- 如实标 machine = "window-stack"，别让 Agent 误以为存在真正的状态机。
local function stateProvider()
    local entries = WindowProvider.Collect()
    local top = nil
    for i = 1, #entries do
        if entries[i].ready and not IGNORED_WINDOWS[entries[i].name] then
            top = entries[i]
            break
        end
    end
    return {
        state = top ~= nil and top.name or nil,
        machine = "window-stack",
    }
end

--- 提示：只报窗口阻塞与牌槽风险，不泄露任何牌面信息。
local function hintsProvider()
    local game = mahjongGame()
    local board = boardOf(game)
    if game == nil or board == nil then
        return {}
    end

    local out = {}
    local top = topWindow()
    if top == "MahjongWin" then
        out[#out + 1] = {
            kind = "notice",
            text = "本关已通关，点「下一关」继续",
            target = "@mahjong.win.next",
        }
        return out
    end
    if top == "MahjongChallengeWin" then
        out[#out + 1] = {
            kind = "notice",
            text = "挑战通关：榜单分 = 积分 + 时间奖励，可「再挑战一次」或「返回日历」",
            target = "@mahjong.challengeWin.back",
        }
        return out
    end
    if top == "MahjongLose" then
        out[#out + 1] = {
            kind = "blocking",
            text = "本关已失败：先洗牌救援，或重开本关",
            target = "@mahjong.lose.shuffle",
        }
        return out
    end

    local trayCount = safeCall(game, "GetTrayCount") or 0
    local capacity = safeCall(game, "GetTrayCapacity") or 4
    if trayCount >= capacity - 1 then
        out[#out + 1] = {
            kind = "warning",
            text = "牌槽只剩 1 格空位：下一张牌必须与槽末相邻可配对，否则立即判负",
            target = "@mahjong.undo",
        }
    end
    return out
end

--------------------------------------------------------------------------------
-- intro / Widget Map
--------------------------------------------------------------------------------

local function introProvider(detail)
    local lines = {
        "这是一款 4 格牌槽的麻将消除游戏（Vita Mahjong 类玩法）。",
        "1. 点击棋盘上「可选」的牌（上方无遮挡，且左/右至少一侧畅通），牌飞入顶部牌槽末尾；牌槽保持放入顺序。",
        "2. 只有牌槽中紧邻的两张牌能配对消除；消除后右侧牌左移，若形成新的相邻可消对则继续连锁。",
        "3. 牌槽 4 格已满且没有相邻可消对 → 失败；棋盘清空且牌槽为空 → 胜利。",
        "4. 特殊牌：星牌只与星牌/全万能牌配对并额外从棋盘消一对；任意牌可与任何牌配对；分类万能牌只与同分类牌配对；暗牌在棋盘上看不到图案，提示不会泄露暗牌。",
        "5. 底部按钮提供洗牌、提示、撤销；连续消除累积连击倍率，通关按分数评 1–3 星。",
        "6. 通过 MCP 操作时：先 game_query(mahjong.state) 看局面与牌槽，再 game_query(mahjong.hint) 取只读提示（不扣次数），"
            .. "用 game_invoke(mahjong.pickTile, {tileId=…}) 走真实点击；牌槽危险时先 game_invoke(mahjong.undo)。",
    }
    if detail then
        lines[#lines + 1] = ""
        lines[#lines + 1] = "推荐上手顺序："
        local steps = {
            "game_help() 读操作守则与能力目录",
            "game_intro(detail=true) 读玩法说明与 Widget Map",
            "game_observe(view=screen) 确认当前窗口与可点控件",
            "game_manifest(section=all) 查看本游戏暴露的查询与 macro 动作",
            "game_query(id=mahjong.state) 读关卡/分数/牌槽/可选牌",
            "game_query(id=mahjong.hint) 取只读提示 → game_invoke(mahjong.pickTile) 点牌",
        }
        for i = 1, #steps do
            lines[#lines + 1] = string.format("%d. %s", i, steps[i])
        end
    end

    return {
        title = "麻将玩法介绍（4 格牌槽）",
        summary = "点可选牌入槽，紧邻成对消除；槽满判负，清盘获胜",
        text = table.concat(lines, "\n"),
        highlights = Json.Array({
            "牌槽只消紧邻对：mahjong.state 的 tray 按放入顺序给出",
            "只读提示不扣次数：mahjong.hint 返回已翻面牌的 tileId 与 nodeId",
            "点牌走真实 UI：mahjong.pickTile / @alias 全部由桥注入",
            "暗牌不泄露：faceDown 牌的 spriteId 恒为 null",
            "难度评估：mahjong.levelLayout / mahjong.metrics 读布局与道具/死局指标，事件带决策轨迹",
        }),
        note = "所有自定义能力由 MahjongPack 声明；换游戏只重写 Pack 文件，桥与网关零改动",
    }
end

local WIDGETS = {
    { id = "@mahjong.start", window = "MahjongMain", title = "开始 / 下一关", kind = "button", target = "MahjongPlay", when = "主界面" },
    { id = "@mahjong.achievements", window = "MahjongMain", title = "成就", kind = "button", target = "MahjongAchievements", when = "主界面" },
    { id = "@mahjong.settings", window = "MahjongMain", title = "设置", kind = "button", target = "MahjongSettings", when = "主界面" },
    { id = "@mahjong.toMap", window = "MahjongPlay", title = "返回主界面", kind = "button", target = "MahjongMain", when = "牌局中" },
    { id = "@mahjong.menu", window = "MahjongPlay", title = "设置菜单", kind = "button", target = "MahjongSettings", when = "牌局中" },
    { id = "@mahjong.hint", window = "MahjongPlay", title = "提示（消耗 1 次）", kind = "button", when = "牌局中" },
    { id = "@mahjong.shuffle", window = "MahjongPlay", title = "洗牌（消耗 1 次）", kind = "button", when = "牌局中" },
    { id = "@mahjong.undo", window = "MahjongPlay", title = "撤销上一步", kind = "button", when = "牌局中有可撤销步" },
    { id = "@mahjong.tile", window = "MahjongPlay", title = "棋盘牌（MahjongTile_<id>）", kind = "button", when = "牌局中，先查 mahjong.state / mahjong.hint 取 tileId" },
    { id = "@mahjong.win.next", window = "MahjongWin", title = "下一关", kind = "button", target = "MahjongPlay", when = "通关弹窗" },
    { id = "@mahjong.challengeWin.retry", window = "MahjongChallengeWin", title = "再挑战一次", kind = "button", target = "MahjongPlay", when = "挑战通关弹窗" },
    { id = "@mahjong.challengeWin.back", window = "MahjongChallengeWin", title = "返回日历", kind = "button", target = "MahjongChallenge", when = "挑战通关弹窗" },
    { id = "@mahjong.lose.close", window = "MahjongLose", title = "关闭并撤销一步", kind = "button", target = "MahjongPlay", when = "失败弹窗" },
    { id = "@mahjong.lose.restart", window = "MahjongLose", title = "重开本关", kind = "button", target = "MahjongPlay", when = "失败弹窗" },
    { id = "@mahjong.lose.shuffle", window = "MahjongLose", title = "洗牌救援", kind = "button", target = "MahjongPlay", when = "失败弹窗且有洗牌次数" },
    { id = "@mahjong.settings.close", window = "MahjongSettings", title = "关闭设置", kind = "button", when = "设置弹窗" },
    { id = "@mahjong.settings.restart", window = "MahjongSettings", title = "重开本关", kind = "button", target = "MahjongPlay", when = "设置弹窗" },
    { id = "@mahjong.settings.theme", window = "MahjongSettings", title = "主题", kind = "button", target = "MahjongTheme", when = "设置弹窗" },
    { id = "@mahjong.settings.music", window = "MahjongSettings", title = "背景音乐开关", kind = "button", when = "设置弹窗" },
    { id = "@mahjong.settings.sound", window = "MahjongSettings", title = "音效开关", kind = "button", when = "设置弹窗" },
    { id = "@mahjong.achievements.close", window = "MahjongAchievements", title = "关闭成就", kind = "button", when = "成就弹窗" },
    { id = "@mahjong.theme.close", window = "MahjongTheme", title = "关闭主题", kind = "button", when = "主题弹窗" },
    { id = "@mahjong.theme.confirm", window = "MahjongTheme", title = "确认主题", kind = "button", when = "主题弹窗" },
    { id = "@mahjong.profile.close", window = "MahjongProfile", title = "关闭资料", kind = "button", when = "资料弹窗" },
    { id = "@mahjong.debug.toggle", window = "MahjongDebug", title = "展开 / 收起调试面板", kind = "button", when = "调试面板" },
}

--------------------------------------------------------------------------------
-- 注册
--------------------------------------------------------------------------------

--- 注册全部能力。由 GameAgentMain 在首次需要时调用（懒加载）。
-- @param Registry table  GameAgentRegistry
function MahjongPack(Registry)
    -- ---- 别名表：nodeId 会随预制体改版变化，Agent 只记 @名字 ----
    Registry.RegisterAlias("@mahjong.start", "MahjongMain#BottomMapGui/ButtonNextLevel", "主界面开始 / 下一关")
    Registry.RegisterAlias("@mahjong.achievements", "MahjongMain#BottomMapGui/ButtonAchievements", "打开成就")
    Registry.RegisterAlias("@mahjong.settings", "MahjongMain#BottomMapGui/ButtonSettings", "打开设置")

    Registry.RegisterAlias("@mahjong.toMap", "MahjongPlay#HeaderGui/ButtonToMap", "返回主界面")
    Registry.RegisterAlias("@mahjong.menu", "MahjongPlay#HeaderGui/ButtonMenu", "打开设置菜单")
    Registry.RegisterAlias("@mahjong.hint", FOOTER .. "HintButton", "使用提示（消耗 1 次）")
    Registry.RegisterAlias("@mahjong.shuffle", FOOTER .. "ShuffleButton", "洗牌（消耗 1 次）")
    Registry.RegisterAlias("@mahjong.undo", FOOTER .. "UndoButton", "撤销上一步")

    Registry.RegisterAlias("@mahjong.win.next", "MahjongWin#GuiMask/Panel/ButtonNextLevel", "胜利弹窗下一关")
    Registry.RegisterAlias("@mahjong.challengeWin.retry", "MahjongChallengeWin#Panel/ButtonRetry", "再挑战一次")
    Registry.RegisterAlias("@mahjong.challengeWin.back", "MahjongChallengeWin#Panel/ButtonBack", "返回挑战日历")
    Registry.RegisterAlias("@mahjong.lose.close", "MahjongLose#GuiMask/SettingsPanel/ButtonClose", "失败弹窗关闭并撤销一步")
    Registry.RegisterAlias("@mahjong.lose.restart", "MahjongLose#GuiMask/SettingsPanel/ButtonRestartLevel", "失败弹窗重开本关")
    Registry.RegisterAlias("@mahjong.lose.shuffle", "MahjongLose#GuiMask/SettingsPanel/ButtonShuffle", "失败弹窗洗牌救援")

    Registry.RegisterAlias("@mahjong.settings.close", "MahjongSettings#GuiMask/SettingsPanel/ButtonClose", "关闭设置")
    Registry.RegisterAlias("@mahjong.settings.restart", "MahjongSettings#GuiMask/SettingsPanel/Buttons/ButtonRestart", "重开本关")
    Registry.RegisterAlias("@mahjong.settings.theme", "MahjongSettings#GuiMask/SettingsPanel/Buttons/ButtonTheme", "打开主题")
    Registry.RegisterAlias("@mahjong.settings.music", "MahjongSettings#GuiMask/SettingsPanel/SoundGUIController/ButtonMusic", "背景音乐开关")
    Registry.RegisterAlias("@mahjong.settings.sound", "MahjongSettings#GuiMask/SettingsPanel/SoundGUIController/ButtonSound", "音效开关")

    Registry.RegisterAlias("@mahjong.achievements.close", "MahjongAchievements#GuiMask/Panel/ButtonClose", "关闭成就")
    Registry.RegisterAlias("@mahjong.theme.close", "MahjongTheme#GuiMask/Panel/ButtonClose", "关闭主题")
    Registry.RegisterAlias("@mahjong.theme.confirm", "MahjongTheme#GuiMask/Panel/ButtonConfirm", "确认主题")
    Registry.RegisterAlias("@mahjong.profile.close", "MahjongProfile#GuiMask/Panel/ButtonClose", "关闭资料")
    Registry.RegisterAlias("@mahjong.debug.toggle", "MahjongDebug#ToggleBtn", "展开 / 收起调试面板")

    -- ---- query：四条只读玩法视图 ----
    Registry.RegisterQuery({
        id = "mahjong.state",
        title = "当前牌局状态",
        summary = "关卡/分数/连击/牌槽/可选牌；暗牌 spriteId 为 null，不泄露图案",
        result = "{ available, window, level, score, matchCount, possibleMatches, comboLevel, comboMultiplier, tilesLeft, trayCapacity, trayCount, hints, shuffles, undoSteps, coins, won, paused, loseReason, stars, tray[], freeTiles[] }",
        cost = "cheap",
        fn = queryState,
    })

    Registry.RegisterQuery({
        id = "mahjong.hint",
        title = "只读提示",
        summary = "复用 FindHintTiles 的提示结果但不扣次数、不高亮，只取已翻面牌",
        result = "{ available, tiles[{id,row,col,layer,spriteId,nodeId,...}], trayIndex, hintsLeft, note }",
        cost = "cheap",
        fn = queryHint,
    })

    Registry.RegisterQuery({
        id = "mahjong.level",
        title = "关卡与进度",
        summary = "当前关/下一关/最高通关/星级/主题，来自 MahjongGame 与存档",
        result = "{ available, currentLevel, startLevel, topPassedLevel, levelCount, hasCurrentLevel, stars, themeIndex, fullName }",
        cost = "cheap",
        fn = queryLevel,
    })

    Registry.RegisterQuery({
        id = "mahjong.rules",
        title = "玩法规则与配表常量",
        summary = "牌槽容量、计分基准、星级比例与配对/胜负/特殊牌规则文本",
        result = "{ trayCapacity, matchScoreBase, starRatio2, starRatio3, pairRule, loseRule, winRule, specialTiles }",
        cost = "cheap",
        fn = queryRules,
    })

    Registry.RegisterQuery({
        id = "mahjong.levelLayout",
        title = "关卡静态布局",
        summary = "牌数、层数分布、堆叠格与特殊牌数量（难度评估用；不输出图案，暗牌只计数）",
        result = "{ available, level, vertSize, horSize, tileCount, pairs, maxLayer, layerDist, stackedCells, faceDownCount, specialCount }",
        cost = "cheap",
        fn = queryLevelLayout,
    })

    Registry.RegisterQuery({
        id = "mahjong.trace",
        title = "单步决策轨迹采样",
        summary = "点击后单步的 spriteId/score/trayCount/possibleMatches/elapsedMs，只读不扣道具；供事件 dataQuery 与 AI 重建轨迹",
        params = {
            tileId = { type = "int", required = false, min = 1, desc = "本步点击的牌 id；不传则不取 spriteId" },
            reset = { type = "bool", required = false, desc = "进关/重开时重置观测计时起点" },
        },
        result = "{ available, level, tileId, spriteId, score, trayCount, trayCapacity, possibleMatches, matchCount, elapsedMs, won, paused }",
        cost = "cheap",
        fn = queryTrace,
    })

    Registry.RegisterQuery({
        id = "mahjong.metrics",
        title = "本关难度指标汇总",
        summary = "基于只读事件环统计本关点牌/洗牌/救援/撤销/提示、零可消对次数、牌槽峰值与观测耗时",
        result = "{ available, level, tilesLeft, won, picks, shuffles, rescues, undos, hints, zeroMatchSamples, trayPeak, elapsedMs, eventWindow, evicted, note }",
        cost = "cheap",
        fn = queryMetrics,
    })

    -- ---- action：全部 macro，经真实 UI 注入；风险按状态改变申报 ----
    local function waitStable()
        return { kind = "ui.wait", params = { ["until"] = "stable", timeoutMs = 3000 } }
    end

    Registry.RegisterAction({
        id = "mahjong.start",
        title = "开始 / 进入下一关",
        summary = "点主界面开始按钮 → 等关卡界面稳定 → 打 gameplay.mahjong.levelStarted 事件",
        risk = "state_changing",
        availableIn = Json.Array({ "MahjongMain" }),
        steps = {
            { kind = "ui.click", node = "@mahjong.start" },
            waitStable(),
            { kind = "emit", type = EV_LEVEL_STARTED, data = { from = "MahjongMain" },
              dataQuery = { id = "mahjong.trace", params = { reset = true }, fields = { "level", "elapsedMs" } } },
        },
        examples = { {} },
    })

    Registry.RegisterAction({
        id = "mahjong.pickTile",
        title = "点选一张棋盘牌",
        summary = "按 tileId 注入真实点击 MahjongPlay#Board/MahjongTile_<tileId> → 等落定 → 打 tilePicked 事件；tileId 从 mahjong.state / mahjong.hint 获取",
        risk = "state_changing",
        availableIn = Json.Array({ "MahjongPlay" }),
        params = {
            tileId = { type = "int", required = true, min = 1, desc = "棋盘牌 id，见 mahjong.state.freeTiles 或 mahjong.hint.tiles" },
        },
        steps = {
            { kind = "ui.click", node = "MahjongPlay#Board/MahjongTile_{{tileId}}" },
            waitStable(),
            { kind = "emit", type = EV_TILE_PICKED, data = { tileId = "{{tileId}}" },
              dataQuery = { id = "mahjong.trace", params = { tileId = "{{tileId}}" },
                            fields = { "spriteId", "score", "trayCount", "possibleMatches", "elapsedMs" } } },
        },
        examples = { { tileId = 1 } },
    })

    Registry.RegisterAction({
        id = "mahjong.useHint",
        title = "使用提示（高亮）",
        summary = "点底部提示按钮（消耗 1 次道具并高亮牌）→ 等稳定 → 打 hintUsed 事件；只读提示请用 mahjong.hint",
        risk = "state_changing",
        availableIn = Json.Array({ "MahjongPlay" }),
        steps = {
            { kind = "ui.click", node = "@mahjong.hint" },
            waitStable(),
            { kind = "emit", type = EV_HINT_USED, data = {},
              dataQuery = { id = "mahjong.trace", fields = { "score", "trayCount", "elapsedMs" } } },
        },
        examples = { {} },
    })

    Registry.RegisterAction({
        id = "mahjong.useShuffle",
        title = "洗牌",
        summary = "点底部洗牌按钮（消耗 1 次道具，重排棋盘剩余牌面）→ 等稳定 → 打 shuffleUsed 事件",
        risk = "state_changing",
        availableIn = Json.Array({ "MahjongPlay" }),
        steps = {
            { kind = "ui.click", node = "@mahjong.shuffle" },
            waitStable(),
            { kind = "emit", type = EV_SHUFFLE_USED, data = {},
              dataQuery = { id = "mahjong.trace", fields = { "score", "trayCount", "elapsedMs" } } },
        },
        examples = { {} },
    })

    Registry.RegisterAction({
        id = "mahjong.undo",
        title = "撤销上一步",
        summary = "点底部撤销按钮（回退上一次点牌前的棋盘、牌槽、分数与连击）→ 等稳定 → 打 undoUsed 事件",
        risk = "state_changing",
        availableIn = Json.Array({ "MahjongPlay" }),
        steps = {
            { kind = "ui.click", node = "@mahjong.undo" },
            waitStable(),
            { kind = "emit", type = EV_UNDO_USED, data = {},
              dataQuery = { id = "mahjong.trace", fields = { "score", "trayCount", "elapsedMs" } } },
        },
        examples = { {} },
    })

    Registry.RegisterAction({
        id = "mahjong.backToMap",
        title = "返回主界面",
        summary = "点牌局返回按钮 → 等稳定 → 打 backToMap 事件",
        risk = "state_changing",
        availableIn = Json.Array({ "MahjongPlay" }),
        steps = {
            { kind = "ui.click", node = "@mahjong.toMap" },
            waitStable(),
            { kind = "emit", type = EV_BACK_TO_MAP, data = {} },
        },
        examples = { {} },
    })

    Registry.RegisterAction({
        id = "mahjong.winNext",
        title = "通关后进入下一关",
        summary = "点胜利弹窗下一关按钮 → 等稳定 → 打 nextLevel 事件",
        risk = "state_changing",
        availableIn = Json.Array({ "MahjongWin" }),
        steps = {
            { kind = "ui.click", node = "@mahjong.win.next" },
            waitStable(),
            { kind = "emit", type = EV_NEXT_LEVEL, data = {},
              dataQuery = { id = "mahjong.trace", params = { reset = true }, fields = { "level", "elapsedMs" } } },
            -- 打进 levelStarted 作为下一关指标窗口起点，否则 mahjong.metrics 会跨关累计
            { kind = "emit", type = EV_LEVEL_STARTED, data = { from = "MahjongWin" },
              dataQuery = { id = "mahjong.trace", fields = { "level", "elapsedMs" } } },
        },
        examples = { {} },
    })

    Registry.RegisterAction({
        id = "mahjong.loseRescue",
        title = "失败弹窗洗牌救援",
        summary = "点失败弹窗洗牌按钮（先撤销一步腾出槽位再洗牌）→ 等稳定 → 打 shuffleUsed 事件",
        risk = "state_changing",
        availableIn = Json.Array({ "MahjongLose" }),
        steps = {
            { kind = "ui.click", node = "@mahjong.lose.shuffle" },
            waitStable(),
            { kind = "emit", type = EV_SHUFFLE_USED, data = { from = "MahjongLose" },
              dataQuery = { id = "mahjong.trace", fields = { "score", "trayCount", "elapsedMs" } } },
        },
        examples = { {} },
    })

    Registry.RegisterAction({
        id = "mahjong.loseUndo",
        title = "失败弹窗关闭并撤销一步",
        summary = "点失败弹窗关闭按钮（自动回退最后一次点牌腾出槽位，无洗牌次数时的救援手段）→ 等稳定 → 打 undoUsed 事件",
        risk = "state_changing",
        availableIn = Json.Array({ "MahjongLose" }),
        steps = {
            { kind = "ui.click", node = "@mahjong.lose.close" },
            waitStable(),
            { kind = "emit", type = EV_UNDO_USED, data = { from = "MahjongLose" },
              dataQuery = { id = "mahjong.trace", fields = { "score", "trayCount", "elapsedMs" } } },
        },
        examples = { {} },
    })

    Registry.RegisterAction({
        id = "mahjong.loseRestart",
        title = "失败后重开本关",
        summary = "点失败弹窗重开按钮 → 等稳定 → 打 levelStarted 事件",
        risk = "state_changing",
        availableIn = Json.Array({ "MahjongLose" }),
        steps = {
            { kind = "ui.click", node = "@mahjong.lose.restart" },
            waitStable(),
            { kind = "emit", type = EV_LEVEL_STARTED, data = { from = "MahjongLose" },
              dataQuery = { id = "mahjong.trace", params = { reset = true }, fields = { "level", "elapsedMs" } } },
        },
        examples = { {} },
    })

    -- ---- summary / state / hints / intro / widget map ----
    Registry.RegisterSummary(summary)
    Registry.RegisterStateProvider(stateProvider)
    Registry.RegisterStateProvider({
        id = "mahjong.screens",
        title = "麻将窗口流程",
        summary = "由窗口栈推导当前停在哪个麻将界面（machine=window-stack，无独立业务状态机）",
        fn = stateProvider,
    })
    Registry.RegisterHintsProvider(hintsProvider)
    Registry.RegisterIntroProvider(introProvider)
    Registry.RegisterWidgetMap(WIDGETS)

    -- ---- 自定义事件类型（必须 gameplay. 前缀） ----
    local eventDefs = {
        { EV_TILE_PICKED, "点牌事件", "mahjong.pickTile 执行完后打的事件，data 带 tileId 与点击后的 spriteId/score/trayCount/possibleMatches/elapsedMs" },
        { EV_LEVEL_STARTED, "进入关卡事件", "开始 / 下一关 / 重开后打的事件，data 带 from" },
        { EV_HINT_USED, "使用提示事件", "点提示按钮后打的事件" },
        { EV_SHUFFLE_USED, "洗牌事件", "点洗牌按钮（含失败弹窗救援）后打的事件" },
        { EV_UNDO_USED, "撤销事件", "点撤销按钮后打的事件" },
        { EV_NEXT_LEVEL, "下一关事件", "点胜利弹窗下一关后打的事件" },
        { EV_BACK_TO_MAP, "返回主界面事件", "点牌局返回按钮后打的事件" },
    }
    for i = 1, #eventDefs do
        Registry.RegisterEventType({
            id = eventDefs[i][1],
            title = eventDefs[i][2],
            summary = eventDefs[i][3],
        })
    end

    -- ---- playbook ----
    Registry.RegisterPlaybook({
        id = "mahjong.firstRound",
        title = "开局打几步",
        summary = "从主界面进关 → 观察局面 → 取只读提示 → 点提示的牌 → 按需撤销",
        steps = {
            "game_observe(view=screen) 确认停在 MahjongMain",
            "game_invoke(id=mahjong.start) 进入关卡，game_wait(until=stable)",
            "game_query(id=mahjong.state) 读 level / score / tray / freeTiles",
            "game_query(id=mahjong.hint) 取只读提示（tileId 与 trayIndex）",
            "game_invoke(id=mahjong.pickTile, params={tileId=<上一步返回的 id>}) 注入真实点击",
            "game_observe(view=screen) 看牌槽与 HUD 变化；牌槽只剩 1 格时 game_invoke(id=mahjong.undo)",
        },
    })

    Registry.RegisterPlaybook({
        id = "mahjong.difficultyAudit",
        title = "AI 难度评估采样",
        summary = "固定策略跑一关并采集布局、决策轨迹与道具/死局指标，用于评估关卡难度",
        steps = {
            "game_query(id=mahjong.levelLayout) 读牌数/层数/堆叠格/特殊牌数量",
            "game_invoke(id=mahjong.start) 进关；game_query(id=mahjong.metrics) 复核窗口起点",
            "循环 game_query(id=mahjong.state) + game_query(id=mahjong.hint) → game_invoke(id=mahjong.pickTile) 按固定策略推进",
            "game_query(id=mahjong.metrics) 读 picks / shuffles / rescues / undos / zeroMatchSamples / trayPeak / elapsedMs",
            "game_events 核对每条 gameplay.mahjong.tilePicked 的 spriteId / score / trayCount / possibleMatches / elapsedMs",
        },
    })

    Registry.RegisterPlaybook({
        id = "mahjong.rescue",
        title = "牌槽危险救援",
        summary = "牌槽只剩 1 格空位时的安全处理：先撤销，再取只读提示或洗牌",
        steps = {
            "game_query(id=mahjong.state) 确认 trayCount >= trayCapacity - 1",
            "game_invoke(id=mahjong.undo) 回退上一次点牌",
            "game_query(id=mahjong.state) 复核 trayCount 与 undoSteps",
            "game_query(id=mahjong.hint) 取只读提示后再 game_invoke(mahjong.pickTile)",
            "无可选配对时 game_invoke(id=mahjong.useShuffle)（消耗 1 次洗牌）",
        },
    })
end

return MahjongPack
