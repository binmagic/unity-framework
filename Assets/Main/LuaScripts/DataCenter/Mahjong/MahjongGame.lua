--[[
-- 麻将游戏主控（全 Lua 化入口）—— Vita Mahjong 类 4 格牌槽玩法
-- 串联：MahjongData（存档）+ MahjongBoard（算法）+ MahjongView（棋盘渲染）+ MahjongTrayView（牌槽）+ 事件广播
-- 规则：
--   1. 点击当前可选牌（上方无遮挡且左/右侧至少一边畅通）→ 牌飞入顶部 4 格牌槽末尾
--   2. 牌槽内的牌**保持放入顺序**，只有**紧邻的两张**图案相同才消除；
--      中间隔着别的牌（即使图案相同）不能消除
--   3. 消除后右侧牌左移；若因此产生新的相邻同图案对，继续连锁消除
--   4. 牌槽 4 格已满且没有可消除的相邻对 → 失败
--   5. 棋盘清空且牌槽为空 → 胜利
--   6. 撤销可回退到上一次点牌之前（含牌槽、分数、连击）；洗牌重排剩余牌面
--   7. 星牌（特殊奖励牌）：自成一类，整张显示星牌图，**只和星牌配对**；
--      两张星牌配对消除时，额外从棋盘上再消一对（不连锁）
--   8. 任意牌（万能牌）：整张显示任意牌图，**可与任何牌配对**（普通牌 / 星牌 / 任意牌 / 翻面暗牌）；
--      含任意牌的配对不归属图案成就；与星牌配对时星牌奖励照常触发
--   9. 分类万能牌（带分类的万能牌）：普通牌须「同分类 + 同图案」才消除；
--      分类万能牌整张显示所属分类专属图，**只与同分类的牌配对**（同分类普通牌 / 同分类分类万能牌）；
--      全万能牌仍可与任何牌配对；含特殊牌的配对不归属图案成就
-- 对外：MahjongGame.GetInstance()；LoadLevel(level, gridContainer, renderOpts)
--]]
local MahjongGame = {}
MahjongGame.__index = MahjongGame

local Board = require "DataCenter.Mahjong.MahjongBoard"
local View = require "Scene.Mahjong.MahjongView"
local Data = require "DataCenter.Mahjong.MahjongData"
local Assets = require "DataCenter.Mahjong.MahjongAssets"
local Achievements = require "DataCenter.Mahjong.MahjongAchievements"
local Config = require "DataCenter.Mahjong.MahjongConfig"
local Challenge = require "DataCenter.Mahjong.MahjongChallenge"
local Gen = require "DataCenter.Mahjong.MahjongChallengeGen"

-- 牌槽容量：顶部 4 格（配表 mahjong_config.tray_capacity，缺表回退 4）
-- 配表在运行时才可读，故不做模块级常量，改为实例懒加载缓存

-- 调试开关：打开后打印点击/入槽/消除/撤销/洗牌等玩法日志，排查完可置 false
local DEBUG = true
local function DLog(fmt, ...)
    if DEBUG then
        Logger.Log("[MahjongGame] " .. string.format(fmt, ...))
    end
end

function MahjongGame.New(opts)
    local self = setmetatable({}, MahjongGame)
    self.opts = opts or {}
    self.data = Data.New()
    self.board = nil
    self.view = nil
    self.gridContainer = nil
    self.undoStack = {}
    self.tray = {}            -- 牌槽：数组，最多 TRAY_CAPACITY 项，每项 {id, spriteId}
    self.matchCount = 0
    self.busy = false
    self.paused = false       -- 已弹胜负窗 / 结算中，暂停点牌
    self.won = false          -- 本关已通关：锁定撤销 / 洗牌 / 提示，避免存档与局面不一致
    self.loseReason = nil     -- "tray"（牌槽满）/ "nomoves"（无安全可点牌）
    self.trayView = nil       -- 牌槽视图（由 MahjongPlayView 注入）：飞行动画 / 槽位高亮
    self.trayCapacity = nil   -- 牌槽容量缓存（首次使用时读配表）
    self.baseTotal = 0        -- 星级基准分 = 开局对数 × match_score_base（LoadLevel 时一次算定）
    self.starResult = 0       -- 本关结算星级（0..3，仅 OnWin 计算）
    self.comboFxSeq = 0       -- 每次成功消除（含星牌奖励）递增，供 HUD 触发连击飘字
    self.lastPickWorldPos = nil -- 最后选中的棋盘牌世界坐标，作为连击飘字锚点
    self.challenge = nil      -- 挑战态参数 {dateKey, variant, rule, boardSpec, playRng}；主线恒 nil
    self.challengeState = nil -- 挑战局内独立计数（不消耗主线道具库存）
    self.challengeResult = nil -- 最近一次挑战结算（奖杯/徽章/最高分）
    self.challengeSessionRestarts = 0 -- 连续重开次数，用于「无失败重开」三星质量条件
    return self
end

--- 牌槽容量（配表 mahjong_config.tray_capacity，缺表 / 缺键回退 4）
function MahjongGame:GetTrayCapacity()
    if not self.trayCapacity then
        self.trayCapacity = Config.GetNumber("tray_capacity", 4)
    end
    return self.trayCapacity
end

--- 关卡是否可用：主表（mahjong_level）与牌位表（mahjong_level_cell）都存在
function MahjongGame:HasLevel(level)
    return Config.HasLevelCells(level) and Config.GetLevel(level) ~= nil
end

--- 注入牌槽视图（窗口创建时调用；传 nil 解绑）
function MahjongGame:SetTrayView(trayView)
    self.trayView = trayView
end

-- 全局唯一实例（SceneLoader 启动后，各 Lua 窗口 Ctrl 通过此入口取玩法权威）
local _instance = nil
function MahjongGame.GetInstance()
    if not _instance then _instance = MahjongGame.New() end
    return _instance
end
function MahjongGame.SetInstance(inst) _instance = inst end
function MahjongGame.DestroyInstance()
    if _instance then _instance:Destroy() end
    _instance = nil
end

--- 成就事件：挑战模式不写主线成就统计，保证主线存档完全隔离
function MahjongGame:OnAchievementEvent(event, arg)
    if self.challenge then return end
    Achievements.GetInstance():OnEvent(event, arg)
end

--- 启动关卡：topPassedLevel 存 0-based 已通关索引（初始 -1），下一关 1-based = top + 2
function MahjongGame:GetStartLevel()
    local level = self.data:GetTopPassedLevel() + 2
    if level < 1 then level = 1 end
    if not self:HasLevel(level) then level = 1 end
    return level
end

--- 最大可用关卡数（来自关卡主表）
function MahjongGame:GetMaxLevel()
    return Config.GetLevelCount()
end

--- 加载挑战日：从 dateKey 确定性复原棋盘与规则，全程不触碰主线进度与道具库存
function MahjongGame:LoadChallenge(dateKey, gridContainer, renderOpts)
    local ch = Challenge.GetPlayOpts(dateKey, self.data:GetThemeIndex())
    if not ch then
        Logger.LogError("[MahjongGame] 挑战棋盘构建失败: " .. tostring(dateKey))
        return false
    end
    local opts = {}
    for k, v in pairs(renderOpts or {}) do opts[k] = v end
    opts.challenge = ch
    return self:LoadLevel(1, gridContainer, opts)
end

-- 加载关卡（level 从 1 开始）；renderOpts.challenge 存在时进入挑战态
function MahjongGame:LoadLevel(level, gridContainer, renderOpts)
    local ch = (renderOpts and renderOpts.challenge) or self.opts.challenge
    local levelCfg, cells
    if ch then
        self.challenge = ch
        self.challengeResult = nil
        self.challengeState = {
            hintsUsed = 0, shufflesUsed = 0, undosUsed = 0,
            autoRescueUsed = 0, restarts = self.challengeSessionRestarts,
        }
        local cfg = ch.boardSpec.cfg
        levelCfg = {
            vertSize = cfg.vertSize, horSize = cfg.horSize,
            distX = cfg.distX, distY = cfg.distY, scale = cfg.scale,
            backGround = cfg.backGround, fillType = cfg.fillType,
            cells = cfg.cells,
        }
        DLog("LoadLevel challenge dateKey=%s variant=%s cells=%d",
            tostring(ch.dateKey), tostring(ch.rule and ch.rule.variant_id), #cfg.cells)
        Assets.SetThemeIndex(self.data:GetThemeIndex())
        self.board = Board.New(levelCfg)
        if Config.GetCategoryMap then
            self.board:SetCategoryMap(Config.GetCategoryMap(self.data:GetThemeIndex()))
        end
        self.board:SetRng(ch.playRng)
        Gen.ApplyBoardSpec(self.board, ch.boardSpec.faces)
    else
        self.challenge = nil
        self.challengeState = nil
        self.challengeResult = nil
        self.challengeSessionRestarts = 0
        levelCfg = Config.GetLevel(level)
        cells = Config.GetLevelCells(level)
        if not levelCfg or not cells or #cells == 0 then
            Logger.LogError("[MahjongGame] 关卡不存在或牌位为空: " .. tostring(level))
            return false
        end
        DLog("LoadLevel level=%d cells=%d", level, #cells)
        self.data:SetCurrentLevel(level - 1)   -- C# CurrentLevel 从 0 开始
        Assets.SetThemeIndex(self.data:GetThemeIndex())
        -- 几何尺寸来自 mahjong_level；牌位来自 mahjong_level_cell（复合 #string，读取层已解析）
        -- levelCfg 是本层新建的业务表，可安全写入
        levelCfg.cells = cells
        self.board = Board.New(levelCfg)
        -- 从配表注入 spriteId → category，供「同分类 + 同图案」配对与重排同步
        if Config.GetCategoryMap then
            self.board:SetCategoryMap(Config.GetCategoryMap(self.data:GetThemeIndex()))
        end
        self.board:FillSprites(self.opts.themeSpriteCount or Assets.GetSpriteCount())
    end
    -- 星级基准分：开局棋盘牌数恒为偶数，通关时「手动消除 + 星牌奖励」总对数 == 开局对数
    local pairCount = math.floor(self.board:GetTileCount() / 2)
    self.baseTotal = pairCount * Config.GetNumber("match_score_base", 240)
    if self.challenge and self.challengeState then
        -- 挑战单局计时起点：每次开局/重开都重新计时（积分与用时同步重置）
        self.challengeState.startAt = Challenge.RuntimeNow()
        self.challengeState.pairCount = pairCount
    end
    self.starResult = 0
    self.comboFxSeq = 0
    self.lastPickWorldPos = nil
    self.data:SetScore(0)
    self.data:OnFailedMatch()
    self.undoStack = {}
    self.tray = {}
    self.matchCount = 0
    self.busy = false
    self.paused = false
    self.won = false
    self.loseReason = nil
    self.gridContainer = gridContainer
    self.renderOpts = renderOpts or {}
    self.renderOpts.highlightFree = self.data:IsFreeHighlight()
    if self.trayView then self.trayView:ClearHint() end

    if gridContainer then
        -- 若已有旧棋盘（重开关卡），先销毁避免叠加
        if self.view then self.view:Destroy() end
        -- 棋盘容器由 MahjongPlayView 从 prefab 绑定；牌面走 MahjongAssets 桥接自加载
        self.view = View.New(self.board, gridContainer, self.renderOpts)
        -- 暂停棋盘格子底纹（GridCell）：它按 vertSize×horSize 铺满整个逻辑网格，
        -- 但只做静态装饰、不参与点击与配对，空位（尤其棋盘底部）会露出一排排小方格，
        -- 同时每关多创建数百个无玩法职责的 UI 对象。
        -- 仅在此处停用初始化调用，MahjongView:BuildGrid 及 cellObjects 相关代码完整保留；
        -- 若后续需要恢复格子底纹，取消下面这一行注释即可。
        -- self.view:BuildGrid()
        self.view:BuildTiles()
    end
    self:BroadcastPossible()
    self:BroadcastHud()
    return true
end

-- 通知场景 HUD 刷新全部数值（关卡/分数/提示/洗牌/撤销/牌槽）
function MahjongGame:BroadcastHud()
    EventManager:GetInstance():Broadcast(EventId.MahjongHudRefresh)
end

-- 广播当前可成对数（可选牌 + 牌槽内已有牌一起统计）
function MahjongGame:BroadcastPossible()
    EventManager:GetInstance():Broadcast(EventId.MahjongPossibleMatches, self:GetPossibleMatches())
end

--- 是否还存在「点了不会把牌槽撑满」的安全牌
-- 牌槽 ≤2 格时任意点一张都安全；只剩 1 格空位时，新牌必须与牌槽**最后一张**能配对才能消
-- 注意：这里统计**全部**可选牌（含暗牌）——只用于「是否强制洗牌 / 判负」的兜底，
--       不对外显示，因此不会泄露暗牌图案；用暗牌凑对是玩家的合法选择。
function MahjongGame:HasSafeMove()
    if not self.board then return false end
    if #self.tray <= self:GetTrayCapacity() - 2 then return true end
    local last = self.tray[#self.tray]
    if not last then return true end
    for _, t in ipairs(self.board:GetFreeTiles()) do
        if Board:CanMatch(last, t) then return true end
    end
    return false
end

--- 当前可成对数量：可选牌两两可配对 + 能与牌槽**末尾**相邻凑对的牌
-- 只统计**已翻面**的牌：暗牌图案在棋盘上不可见，计入会直接泄露
-- 万能牌单独计数：分类万能牌先同分类成对，全万能牌补剩余落单，尽量保留救手资源
function MahjongGame:GetPossibleMatches()
    if not self.board then return 0 end
    local byKey, wilds, cwByCat = {}, {}, {}
    for _, t in ipairs(self.board:GetRevealedFreeTiles()) do
        if t.wild then
            wilds[#wilds + 1] = t
        elseif t.categoryWild then
            local cat = t.category or ""
            local list = cwByCat[cat]
            if not list then list = {}; cwByCat[cat] = list end
            list[#list + 1] = t
        else
            local key = Board.MatchKey(t)
            local list = byKey[key]
            if not list then list = {}; byKey[key] = list end
            list[#list + 1] = t
        end
    end
    local total = 0
    -- 牌槽末尾那张：只要有一张能配对的可选牌，点进去就相邻可消（该牌被消耗掉）
    -- 策略与 FindHintTiles 一致：优先消耗同图案普通牌，其次分类万能牌，最后全万能牌
    local last = self.tray[#self.tray]
    if last then
        local consumedWild = false
        local consumedKey = nil
        local consumedCwCat = nil
        if last.wild then
            if #wilds > 0 then
                consumedWild = true
            else
                for key, list in pairs(byKey) do
                    if #list > 0 then consumedKey = key; break end
                end
                if not consumedKey then
                    for cat, list in pairs(cwByCat) do
                        if #list > 0 then consumedCwCat = cat; break end
                    end
                end
            end
        elseif last.categoryWild then
            local cat = last.category or ""
            local found = false
            for key, list in pairs(byKey) do
                if key:sub(1, #cat + 1) == cat .. ":" and #list > 0 then
                    consumedKey = key; found = true; break
                end
            end
            if not found and cwByCat[cat] and #cwByCat[cat] > 0 then
                consumedCwCat = cat; found = true
            end
            if not found and #wilds > 0 then consumedWild = true end
        else
            local key = Board.MatchKey(last)
            if byKey[key] and #byKey[key] > 0 then
                consumedKey = key
            elseif last.category and cwByCat[last.category] and #cwByCat[last.category] > 0 then
                consumedCwCat = last.category
            elseif #wilds > 0 then
                consumedWild = true
            end
        end
        if consumedWild then
            table.remove(wilds)
            total = total + 1
        elseif consumedKey then
            table.remove(byKey[consumedKey])
            total = total + 1
        elseif consumedCwCat then
            table.remove(cwByCat[consumedCwCat])
            total = total + 1
        end
    end
    local oddByCat = {}
    for key, list in pairs(byKey) do
        total = total + math.floor(#list / 2)
        if #list % 2 ~= 0 then
            local cat = key:match("^(.-):")
            if cat then oddByCat[cat] = (oddByCat[cat] or 0) + 1 end
        end
    end
    -- 分类万能牌：每个分类内自身成对；多出的 1 张可补同分类落单普通牌，否则留给全万能牌
    local leftoverCw = 0
    for cat, list in pairs(cwByCat) do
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
    -- 每张剩余落单普通牌 / 分类万能牌可由一张全万能牌补对；剩余全万能牌两两互配
    local odd = leftoverCw
    for _, n in pairs(oddByCat) do odd = odd + n end
    local w = #wilds
    local usedWithNormal = math.min(w, odd)
    total = total + usedWithNormal + math.floor((w - usedWithNormal) / 2)
    return total
end

-- 保存撤销快照（点牌前：棋盘 + 牌槽 + 分数/连击/配对数）
function MahjongGame:PushSnapshot()
    local snap = self.board:Snapshot(self.data:GetScore(), self.data:GetCombo())
    snap.tray = {}
    for i, r in ipairs(self.tray) do
        snap.tray[i] = {id = r.id, spriteId = r.spriteId, star = r.star == true,
                        wild = r.wild == true, categoryWild = r.categoryWild == true,
                        category = r.category}
    end
    snap.matchCount = self.matchCount
    self.undoStack[#self.undoStack + 1] = snap
end

-- 点击一张牌（核心交互）：可选牌飞入牌槽 → 尝试配对消除 → 判胜负
function MahjongGame:OnTileClicked(tileId)
    if self.busy or self.paused or self.won or not self.board or #self.tray >= self:GetTrayCapacity() then
        DLog("OnTileClicked ignored busy=%s paused=%s won=%s board=%s tray=%d tileId=%s",
            tostring(self.busy), tostring(self.paused), tostring(self.won),
            tostring(self.board ~= nil), #self.tray, tostring(tileId))
        return
    end
    local tile = self.board:GetTile(tileId)
    if not tile then
        DLog("OnTileClicked missing tileId=%s", tostring(tileId))
        return
    end
    if not self.board:IsFreeToMatch(tile) then
        DLog("OnTileClicked blocked tileId=%d row=%d col=%d layer=%d",
            tileId, tile.row or 0, tile.col or 0, tile.layer or 0)
        -- 不可选反馈：抖动 + 音效（无专门的「不可点」音效，复用弹窗点击音）
        SoundUtil.PlayEffect(SoundAssets.Mahjong_PopUpClick)
        if self.view then self.view:ShakeTile(tileId) end
        return
    end

    DLog("OnTileClicked pick tileId=%d sprite=%d layer=%d faceDown=%s wild=%s categoryWild=%s category=%s trayBefore=%d",
        tileId, tile.spriteId or 0, tile.layer or 0, tostring(tile.faceDown == true),
        tostring(tile.wild == true), tostring(tile.categoryWild == true),
        tostring(tile.category), #self.tray)
    self:PushSnapshot()

    -- 1) 从棋盘移入牌槽**末尾**（牌槽内保持放入顺序，不排序）
    --    先摘下棋盘节点拿到世界坐标，再交给牌槽视图做飞行动画
    --    暗牌：飞行途中仍是牌背，落位后才翻面（牌槽视图按 faceDown 处理）
    local wasFaceDown = tile.faceDown == true
    local wasStar = tile.star == true
    local wasWild = tile.wild == true
    local wasCategoryWild = tile.categoryWild == true
    local wasCategory = tile.category
    local worldPos, lossy = nil, nil
    if self.view then worldPos, lossy = self.view:DetachTile(tileId) end
    self.lastPickWorldPos = worldPos
    self.board:RemoveTile(tileId)
    self.board:RecalcAfterRemoval()
    self.tray[#self.tray + 1] = {id = tileId, spriteId = tile.spriteId, star = wasStar,
                                 wild = wasWild, categoryWild = wasCategoryWild, category = wasCategory}
    local flyIndex = #self.tray
    SoundUtil.PlayEffect(SoundAssets.Mahjong_SelectTile)

    if self.view then
        self.view:ClearHint()
        self.view:RefreshSprites()
    end
    if self.trayView then
        self.trayView:ClearHint()
        if worldPos then
            self.trayView:FlyFrom(worldPos, lossy, tile.spriteId, tileId, flyIndex, function()
                -- 落位后按当前牌槽状态刷新一次（期间可能已被消除 / 撤销）
                if self.trayView then self.trayView:SetTray(self.tray) end
            end, wasFaceDown, wasStar, wasWild, wasCategoryWild, wasCategory)
        end
    end

    -- 2) 牌槽内**相邻**两张可配对 → 消除（消除后右侧左移，可能连锁）
    local cleared = self:ResolveTrayPairs()
    if #cleared > 0 then
        local starTriggers = 0
        for _, rec in ipairs(cleared) do
            local matchedSprite = rec.spriteId
            DLog("Pair cleared sprite=%d trayLeft=%d scoreBefore=%d combo=%d star=%d",
                matchedSprite, #self.tray, self.data:GetScore(), self.data:GetCombo(), rec.starCount or 0)
            SoundUtil.PlayEffect(SoundAssets.Mahjong_JoinTiles)
            self.matchCount = self.matchCount + 1
            self:OnAchievementEvent("match", matchedSprite)
            self.data:AddScore(self.data:GetMatchScore())
            self.data:OnMatch()
            self.comboFxSeq = (self.comboFxSeq or 0) + 1
            starTriggers = starTriggers + (rec.starCount or 0)
        end
        -- 星牌奖励：每张被消除的星牌额外再消一对（一对里两张都是星牌则触发两次）
        if starTriggers > 0 then self:TriggerStarBonus(starTriggers) end
    elseif #self.tray >= self:GetTrayCapacity() then
        -- 3) 牌槽满且没有相邻可消对 → 失败
        DLog("Tray full lose tray=%d", #self.tray)
        self.data:OnFailedMatch()
        self.paused = true
        self.loseReason = "tray"
        self:BroadcastPossible()
        self:BroadcastHud()
        EventManager:GetInstance():Broadcast(EventId.MahjongNoMatches)
        return
    end

    -- 4) 胜利：棋盘清空且牌槽为空
    if self.board:GetTileCount() == 0 and #self.tray == 0 then
        DLog("Win level score=%d matches=%d", self.data:GetScore(), self.matchCount)
        self.paused = true
        self.won = true
        self:OnAchievementEvent("win")
        self:BroadcastPossible()
        self:BroadcastHud()
        self:OnWin()
        return
    end

    -- 5) 已无「点了不会撑满牌槽」的安全牌：自动洗牌救援（按规则闸控次数），仍无解则失败
    if not self:HasSafeMove() then
        local rule = self.challenge and self.challenge.rule
        local maxRescue = 5
        if rule then
            maxRescue = rule.auto_rescue and (rule.auto_rescue_limit or 0) or 0
        end
        local rescued = false
        for attempt = 1, maxRescue do
            if self.board:GetTileCount() <= 0 or not self.board:CanShuffle() then break end
            DLog("No safe move -> auto shuffle attempt=%d", attempt)
            -- 只有牌槽末尾那张能和新牌相邻，洗牌时优先把它的同图案牌换到可选位置
            local tail = self:GetTrayTail()
            self.board:ShuffleRemaining(tail and {tail} or nil)
            if self.challengeState then
                self.challengeState.autoRescueUsed = (self.challengeState.autoRescueUsed or 0) + 1
            end
            if self.view then self.view:RefreshSprites() end
            if self:HasSafeMove() then rescued = true; break end
        end
        if not rescued then
            DLog("No safe move and cannot rescue -> lose")
            self.data:OnFailedMatch()
            self.paused = true
            self.loseReason = "nomoves"
            self:BroadcastPossible()
            self:BroadcastHud()
            EventManager:GetInstance():Broadcast(EventId.MahjongNoMatches)
            return
        end
    end

    self:BroadcastPossible()
    self:BroadcastHud()
end

--- 消除牌槽内所有「相邻且可配对」的对，返回被消除的记录列表（按消除顺序）
-- 规则：牌槽内的牌保持放入顺序，只有紧邻的两张能配对（CanMatch）才能消除；
--       中间隔着别的牌（即使图案相同）不能消除。
--       消除后右侧的牌左移，若因此形成新的相邻可配对，则继续连锁消除。
-- 每条记录：{spriteId = 被消掉的图案（含特殊牌为 0）, starCount, wildCount, categoryWildCount}
function MahjongGame:ResolveTrayPairs()
    local cleared = {}
    local changed = true
    while changed do
        changed = false
        for i = 1, #self.tray - 1 do
            -- CanMatch：全万能牌百搭；分类万能牌只配同分类；星牌只配星牌/全万能牌；普通牌同分类同图案
            local a, b = self.tray[i], self.tray[i + 1]
            if Board:CanMatch(a, b) then
                local stars = (a.star and 1 or 0) + (b.star and 1 or 0)
                local wilds = (a.wild and 1 or 0) + (b.wild and 1 or 0)
                local cws = (a.categoryWild and 1 or 0) + (b.categoryWild and 1 or 0)
                cleared[#cleared + 1] = {
                    spriteId = (stars > 0 or wilds > 0 or cws > 0) and 0 or a.spriteId,
                    starCount = stars,
                    wildCount = wilds,
                    categoryWildCount = cws,
                }
                table.remove(self.tray, i + 1)
                table.remove(self.tray, i)
                changed = true
                break   -- 牌槽顺序已变，重新从头扫描
            end
        end
    end
    return cleared
end

--- 星牌奖励：直接从棋盘上额外消除 times 对牌（不经过牌槽）
-- 这是「节奏加速 + 爽感反馈」的来源：玩家不需要再找这一对。
-- 每消除一对按正常配对计分并累计连击；找不到可消的对时静默结束（不报错、不判负）。
-- 注意：奖励消除**不连锁**——被奖励消掉的那对里即使还有星牌也不再触发，
--       保证「一次星牌 = 一次加速」可预期。
-- 返回实际消除的对数
function MahjongGame:TriggerStarBonus(times)
    times = tonumber(times) or 1
    if times < 1 or not self.board then return 0 end
    local done = 0
    for _ = 1, times do
        local pair = self.board:FindBonusPair()
        if not pair then
            DLog("StarBonus: 棋盘上已无可消的对，本次奖励落空")
            break
        end
        -- 先让渲染层摘节点（播放奖励动画），再从算法层移除
        if self.view then self.view:PlayStarBonus(pair.a, pair.b) end
        self.board:RemoveTile(pair.a)
        self.board:RemoveTile(pair.b)
        self.board:RecalcAfterRemoval()
        self.matchCount = self.matchCount + 1
        self:OnAchievementEvent("match", pair.spriteId)
        self.data:AddScore(self.data:GetMatchScore())
        self.data:OnMatch()
        self.comboFxSeq = (self.comboFxSeq or 0) + 1
        done = done + 1
        DLog("StarBonus cleared a=%d b=%d sprite=%d tilesLeft=%d",
            pair.a, pair.b, pair.spriteId, self.board:GetTileCount())
    end
    if done > 0 then
        SoundUtil.PlayEffect(SoundAssets.Mahjong_GetStar)
        if self.view then
            self.view:ClearHint()
            self.view:RefreshSprites()
        end
        if self.trayView then self.trayView:ClearHint() end
        EventManager:GetInstance():Broadcast(EventId.MahjongStarBonus, done)
    end
    return done
end

function MahjongGame:OnFailedMatch()
    DLog("OnFailedMatch combo->0")
    self.data:OnFailedMatch()
    if self.view then self.view:ClearHint() end
    self:BroadcastHud()
end

--- 牌槽末尾那张牌（新入槽的牌只可能与它相邻）
function MahjongGame:GetTrayTail()
    return self.tray[#self.tray]
end

--- 计算提示：优先提示能与牌槽**末尾**那张相邻凑对的牌，其次提示可选牌中的一对
--- 只在**已翻面**的牌里找：提示暗牌等于直接泄露它的图案
--- 优先级：普通同图案对 → 分类万能牌 → 全万能牌，尽量保留救手资源
---@return table 提示的牌数组
---@return number|nil 需要同步高亮的牌槽格（1..4），仅「与牌槽末尾凑对」时返回
function MahjongGame:FindHintTiles()
    if not self.board then return {}, nil end
    local free = self.board:GetRevealedFreeTiles()
    local byKey, wilds, cwByCat = {}, {}, {}
    for _, t in ipairs(free) do
        if t.wild then
            wilds[#wilds + 1] = t
        elseif t.categoryWild then
            local cat = t.category or ""
            local list = cwByCat[cat]
            if not list then list = {}; cwByCat[cat] = list end
            list[#list + 1] = t
        else
            local key = Board.MatchKey(t)
            local list = byKey[key]
            if not list then list = {}; byKey[key] = list end
            list[#list + 1] = t
        end
    end
    -- 牌槽末尾那张：找一张能配对的当前可选牌（点进去即相邻可消）
    local tail = self:GetTrayTail()
    if tail then
        if tail.wild then
            if #wilds > 0 then return {wilds[1]}, #self.tray end
            for _, list in pairs(byKey) do
                if #list > 0 then return {list[1]}, #self.tray end
            end
            for _, list in pairs(cwByCat) do
                if #list > 0 then return {list[1]}, #self.tray end
            end
        elseif tail.categoryWild then
            local cat = tail.category or ""
            local prefix = cat .. ":"
            for key, list in pairs(byKey) do
                if key:sub(1, #prefix) == prefix and #list > 0 then
                    return {list[1]}, #self.tray
                end
            end
            if cwByCat[cat] and #cwByCat[cat] > 0 then
                return {cwByCat[cat][1]}, #self.tray
            end
            if #wilds > 0 then return {wilds[1]}, #self.tray end
        else
            local list = byKey[Board.MatchKey(tail)]
            if list and #list > 0 then return {list[1]}, #self.tray end
            if tail.category and cwByCat[tail.category] and #cwByCat[tail.category] > 0 then
                return {cwByCat[tail.category][1]}, #self.tray
            end
            if #wilds > 0 then return {wilds[1]}, #self.tray end
        end
    end
    -- 否则找两张能配对的当前可选牌（依次点入即相邻）：
    -- 普通同图案对 → 同分类分类万能牌对 → 分类万能牌 + 同分类普通牌 → 全万能牌对 → 全万能牌补对
    for _, list in pairs(byKey) do
        if #list >= 2 then return {list[1], list[2]}, nil end
    end
    for _, list in pairs(cwByCat) do
        if #list >= 2 then return {list[1], list[2]}, nil end
    end
    for key, list in pairs(byKey) do
        local cat = key:match("^(.-):")
        if cat and cwByCat[cat] and #cwByCat[cat] > 0 and #list > 0 then
            return {list[1], cwByCat[cat][1]}, nil
        end
    end
    if #wilds >= 2 then return {wilds[1], wilds[2]}, nil end
    if #wilds == 1 then
        for _, list in pairs(byKey) do
            if #list >= 1 then return {wilds[1], list[1]}, nil end
        end
        for _, list in pairs(cwByCat) do
            if #list >= 1 then return {wilds[1], list[1]}, nil end
        end
    end
    return {}, nil
end

-- 提示
function MahjongGame:UseHint()
    if not self.board or self.won then return end
    local rule = self.challenge and self.challenge.rule
    local independentHint = false
    if rule then
        if not rule.allow_hint then return end
        if rule.hint_limit >= 0 then
            independentHint = true
            if (self.challengeState.hintsUsed or 0) >= rule.hint_limit then return end
        end
    elseif self.data:GetHints() <= 0 then
        return
    end
    local tiles, trayIndex = self:FindHintTiles()
    if #tiles > 0 then
        if independentHint then
            self.challengeState.hintsUsed = (self.challengeState.hintsUsed or 0) + 1
        else
            self.data:AddHint(-1)
        end
        self:OnAchievementEvent("hint")
        if self.view then self.view:ShowHint(tiles) end
        -- 提示的是「与牌槽末尾凑对」时，同步点亮牌槽对应那一格
        if self.trayView then
            if trayIndex then
                self.trayView:ShowHint(trayIndex)
            else
                self.trayView:ClearHint()
            end
        end
        DLog("UseHint tiles=%d trayIndex=%s hintLeft=%d",
            #tiles, tostring(trayIndex), self:GetHintCount())
        self:BroadcastHud()
    end
end

-- 洗牌：重排棋盘剩余牌面（牌槽内容保持不变）；返回是否成功执行
function MahjongGame:UseShuffle()
    if not self.board or self.won then return false end
    local rule = self.challenge and self.challenge.rule
    local independentShuffle = false
    if rule then
        if not rule.allow_shuffle then return false end
        if rule.shuffle_limit >= 0 then
            independentShuffle = true
            if (self.challengeState.shufflesUsed or 0) >= rule.shuffle_limit then return false end
        end
    elseif self.data:GetShuffles() <= 0 then
        return false
    end
    -- 牌槽已满的失败局面：先回退最后一次点牌腾出槽位，再洗牌救援
    if #self.tray >= self:GetTrayCapacity() then
        if #self.undoStack <= 0 then
            DLog("UseShuffle aborted: tray full and no undo snapshot")
            return false
        end
        self:Undo()
    end
    if independentShuffle then
        self.challengeState.shufflesUsed = (self.challengeState.shufflesUsed or 0) + 1
    else
        self.data:AddShuffle(-1)
    end
    self:OnAchievementEvent("shuffle")
    self.paused = false
    self.loseReason = nil
    -- 只有牌槽末尾那张能和新牌相邻，洗牌时优先把它的同图案牌换到可选位置
    local tail = self:GetTrayTail()
    self.board:ShuffleRemaining(tail and {tail} or nil)
    if self.view then
        self.view:RefreshSprites()
        self.view:ClearHint()
    end
    if self.trayView then self.trayView:ClearHint() end
    -- 不清空撤销栈：快照自带完整棋盘 + 牌槽状态，洗牌后撤销同样一致
    DLog("UseShuffle shuffleLeft=%d tray=%d tiles=%d",
        self:GetShuffleCount(), #self.tray, self.board:GetTileCount())
    self:BroadcastPossible()
    self:BroadcastHud()
    return true
end

-- 撤销：完整恢复上一次点牌前的棋盘、牌槽、分数与连击
function MahjongGame:Undo()
    if self.won then
        DLog("Undo ignored: level already won")
        return
    end
    if not self.board then
        DLog("Undo ignored: board is nil")
        return
    end
    local rule = self.challenge and self.challenge.rule
    if rule then
        if not rule.allow_undo then return end
        if rule.undo_limit >= 0 and (self.challengeState.undosUsed or 0) >= rule.undo_limit then return end
    end
    local snap = table.remove(self.undoStack)
    if not snap then
        DLog("Undo ignored: no snapshot")
        return
    end
    DLog("Undo restore score=%d combo=%d tilesBefore=%d tilesSnap=%d traySnap=%d",
        snap.score or 0, snap.combo or 0, self.board:GetTileCount(),
        #snap.tiles, snap.tray and #snap.tray or 0)
    self.data:SetScore(snap.score or 0)
    self.data:SetCombo(snap.combo or 0)
    self.matchCount = snap.matchCount or 0
    if self.challengeState then
        self.challengeState.undosUsed = (self.challengeState.undosUsed or 0) + 1
    end
    self.paused = false
    self.loseReason = nil
    self.board:Restore(snap)
    self.tray = {}
    if snap.tray then
        for i, r in ipairs(snap.tray) do
            self.tray[i] = {id = r.id, spriteId = r.spriteId, star = r.star == true,
                            wild = r.wild == true, categoryWild = r.categoryWild == true,
                            category = r.category}
        end
    end
    if self.view then
        self.view:RefreshSprites()
        self.view:ClearHint()
    end
    if self.trayView then self.trayView:ClearHint() end
    self:BroadcastPossible()
    self:BroadcastHud()
end

--- 是否处于「已弹失败窗」的暂停状态
function MahjongGame:IsPaused()
    return self.paused == true and self.won ~= true
end

--- 失败窗点「关闭」后继续游戏：回退最后一次点牌，腾出牌槽空位
--- 返回是否成功恢复（无快照可退时保持暂停，需要重开本关）
function MahjongGame:ResumeAfterLose()
    if not self:IsPaused() then return true end
    if #self.undoStack <= 0 then
        DLog("ResumeAfterLose aborted: no undo snapshot")
        return false
    end
    DLog("ResumeAfterLose -> undo one step")
    self:Undo()   -- Undo 内部会解除 paused / loseReason 并刷新 HUD
    return true
end

--- 星级阈值：ROUND_HALF_UP(base_total × ratio)（分值恒正）
local function RoundHalfUp(x)
    return math.floor(x + 0.5)
end

--- 计算本关星级：仅通关有效；通关保底 1 星，未通关 0 星
--- star_ratio_1（1.05）仅作下限参考，不做拦截；2/3 星由 star_ratio_2（1.20）/ star_ratio_3（1.45）判定
function MahjongGame:CalcStars()
    if not self.won then return 0 end
    local base = self.baseTotal or 0
    if base <= 0 then return 1 end
    local score = self.data:GetScore()
    if self.challenge then
        local rule = self.challenge.rule
        local st = self.challengeState or {}
        if score < RoundHalfUp(base * (rule.star_2_ratio or 1.55)) then return 1 end
        local quality = (st.shufflesUsed or 0) <= (rule.max_shuffle_3star or 0)
                    and (st.undosUsed or 0) <= (rule.max_undo_3star or 1)
                    and (not rule.require_no_restart_3star or (st.restarts or 0) == 0)
        if quality and score >= RoundHalfUp(base * (rule.star_3_ratio or 2.05)) then return 3 end
        return 2
    end
    if score >= RoundHalfUp(base * Config.GetNumber("star_ratio_3", 1.45)) then return 3 end
    if score >= RoundHalfUp(base * Config.GetNumber("star_ratio_2", 1.20)) then return 2 end
    return 1
end

--- 本关结算星级（0..3，胜利弹窗读取）
function MahjongGame:GetStars() return self.starResult or 0 end

--- 挑战结算结果（本次榜单分/用时/奖杯/徽章/最佳，胜利弹窗读取）
function MahjongGame:GetChallengeResult() return self.challengeResult end
function MahjongGame:IsChallenge() return self.challenge ~= nil end

--- 挑战胜利后「再挑战一次」：视为全新一次尝试，重置连续重开计数并重载当日棋盘（重新计时）
function MahjongGame:RetryChallenge()
    if not self.challenge then return false end
    local dateKey = self.challenge.dateKey
    self.challengeSessionRestarts = 0
    return self:LoadChallenge(dateKey, self.gridContainer, self.renderOpts)
end

function MahjongGame:OnWin()
    if self.challenge then
        self.starResult = self:CalcStars()
        local dateKey = self.challenge.dateKey
        local today = Challenge.Today()
        local st = self.challengeState or {}
        local now = Challenge.RuntimeNow()
        local elapsedSec = math.max(0, now - (st.startAt or now))
        local pairCount = st.pairCount or math.floor((self.board and self.board:GetTileCount() or 0) / 2)
        local board = Challenge.CalcLeaderboard(pairCount, self.data:GetScore(), elapsedSec)
        self.challengeResult = self.data:SaveChallengeResult(
            dateKey, self.data:GetScore(), self.starResult,
            Challenge.DayIndexOf(dateKey), today.dateKey,
            { elapsedSec = board.elapsedSec, timeBonus = board.timeBonus,
              rankScore = board.rankScore, parSec = board.parSec })
        DLog("Win challenge dateKey=%s stars=%d baseTotal=%d score=%d time=%.1fs bonus=%d rank=%d newRecord=%s newTrophy=%s newBadge=%s",
            tostring(dateKey), self.starResult, self.baseTotal or 0, self.data:GetScore(),
            elapsedSec, board.timeBonus, board.rankScore,
            tostring(self.challengeResult.newRecord),
            tostring(self.challengeResult.newTrophy), tostring(self.challengeResult.newBadge))
        self:BroadcastHud()
        EventManager:GetInstance():Broadcast(EventId.MahjongWin)
        return
    end
    self.data:PassLevel()
    local lv = self.data:GetCurrentLevel() + 1
    self.data:SaveLevelScore(lv, self.data:GetScore())
    self.starResult = self:CalcStars()
    if self.starResult > 0 then
        self.data:SaveStar(lv, self.starResult)
    end
    DLog("Win stars=%d baseTotal=%d score=%d", self.starResult, self.baseTotal or 0, self.data:GetScore())
    self:BroadcastHud()
    EventManager:GetInstance():Broadcast(EventId.MahjongWin)
end

--- 下一关（胜利弹窗使用）：挑战态不切主线关卡，交由胜利弹窗返回日历
function MahjongGame:Restart()
    if self.challenge then return false end
    self:LoadLevel(self:GetStartLevel(), self.gridContainer, self.renderOpts)
    return true
end

--- 重开当前关卡（失败弹窗 / 设置使用；此时未 PassLevel，仍为当前关）
function MahjongGame:RestartLevel()
    if self.challenge then
        self.challengeSessionRestarts = (self.challengeSessionRestarts or 0) + 1
        return self:LoadChallenge(self.challenge.dateKey, self.gridContainer, self.renderOpts)
    end
    self:LoadLevel(self.data:GetCurrentLevel() + 1, self.gridContainer, self.renderOpts)
end

--[[ 供 Lua 窗口 Ctrl 读取/驱动的数据接口 ]]
function MahjongGame:GetData() return self.data end
function MahjongGame:GetTray() return self.tray end
function MahjongGame:GetTrayCount() return #self.tray end
function MahjongGame:GetHintCount()
    local rule = self.challenge and self.challenge.rule
    if rule and rule.hint_limit >= 0 then
        return math.max(0, rule.hint_limit - ((self.challengeState and self.challengeState.hintsUsed) or 0))
    end
    return self.data:GetHints()
end
function MahjongGame:GetShuffleCount()
    local rule = self.challenge and self.challenge.rule
    if rule and rule.shuffle_limit >= 0 then
        return math.max(0, rule.shuffle_limit - ((self.challengeState and self.challengeState.shufflesUsed) or 0))
    end
    return self.data:GetShuffles()
end
function MahjongGame:GetCoins()        return self.data:GetCoins() end
function MahjongGame:GetScore()        return self.data:GetScore() end
function MahjongGame:GetComboLevel()   return self.data:GetComboLevel() end       -- 1-based 连击档
function MahjongGame:GetComboMultiplier() return self.data:GetComboMultiplier() end
function MahjongGame:GetComboFxSeq() return self.comboFxSeq or 0 end
function MahjongGame:GetLastPickWorldPos() return self.lastPickWorldPos end
function MahjongGame:GetCurrentLevel() return self.data:GetCurrentLevel() + 1 end  -- 对外 1-based

--- HUD 关卡标题：挑战态显示「YYYY-MM-DD · 变体名」，主线显示 Level N
function MahjongGame:GetLevelTitle()
    if self.challenge then
        local dk = tostring(self.challenge.dateKey)
        local formatted = dk:sub(1, 4) .. "-" .. dk:sub(5, 6) .. "-" .. dk:sub(7, 8)
        return formatted .. " · " .. tostring(self.challenge.rule and self.challenge.rule.display_name or "挑战")
    end
    return "Level " .. tostring(self:GetCurrentLevel())
end

--- HUD 道具按钮可用态（挑战规则闸）
function MahjongGame:IsPropEnabled(kind)
    local rule = self.challenge and self.challenge.rule
    if not rule then return true end
    if kind == "hint" then
        return rule.allow_hint and self:GetHintCount() > 0
    elseif kind == "shuffle" then
        return rule.allow_shuffle and self:GetShuffleCount() > 0
    elseif kind == "undo" then
        if not rule.allow_undo or #self.undoStack <= 0 then return false end
        if rule.undo_limit >= 0 then
            return (self.challengeState.undosUsed or 0) < rule.undo_limit
        end
        return true
    end
    return true
end

function MahjongGame:GetUndoCount()
    local rule = self.challenge and self.challenge.rule
    if rule and rule.undo_limit >= 0 then
        local remain = math.max(0, rule.undo_limit - ((self.challengeState and self.challengeState.undosUsed) or 0))
        return math.min(#self.undoStack, remain)
    end
    return #self.undoStack
end
function MahjongGame:GetMoveCount()
    if not self.board then return 0 end
    return self.board:GetTileCount() + #self.tray
end
function MahjongGame:GetMatchCount() return self.matchCount or 0 end
function MahjongGame:GetLoseReason() return self.loseReason end
function MahjongGame:GetAchievements() return Achievements.GetInstance() end

--- 可选牌高亮开关变化时刷新渲染
function MahjongGame:RefreshHighlight()
    if self.renderOpts then
        self.renderOpts.highlightFree = self.data:IsFreeHighlight()
    end
    if self.view then self.view:ApplyTileTint() end
end

--- 切换主题：preview=true 仅临时预览（不落库），false 落库并广播
function MahjongGame:ApplyTheme(idx, preview)
    if not preview then self.data:SetThemeIndex(idx) end
    Assets.SetThemeIndex(idx)
    if self.view then self.view:RefreshSprites() end
    self:BroadcastHud()   -- 牌槽牌面随主题刷新（预览时也刷新）
    if not preview then
        EventManager:GetInstance():Broadcast(EventId.MahjongThemeChanged, idx)
    end
end

--[[ ============ Debug：层操作（仅 MahjongDebug 面板调用） ============ ]]

--- Debug：清除最高层的所有牌；返回被清除的张数（0 表示无牌可清）
-- 不触发胜负判定、不动牌槽；清空撤销栈（棋盘结构已被调试改动，旧快照不再可信）
function MahjongGame:DebugClearTopLayer()
    if not self.board then
        DLog("DebugClearTopLayer ignored: board is nil")
        return 0
    end
    local removed = self.board:ClearTopLayer()
    if removed <= 0 then
        DLog("DebugClearTopLayer: nothing to clear")
        return 0
    end
    self.undoStack = {}
    self.paused = false
    self.won = false
    self.loseReason = nil
    if self.view then
        self.view:ClearHint()
        self.view:RefreshSprites()
    end
    if self.trayView then self.trayView:ClearHint() end
    DLog("DebugClearTopLayer removed=%d tilesLeft=%d", removed, self.board:GetTileCount())
    self:BroadcastPossible()
    self:BroadcastHud()
    return removed
end

--- Debug：在最高层之上按牌板规则新增一层；返回新增的张数（0 表示无处可放）
-- 新增牌需要重新分配图案才能保证有解，因此整盘重排牌面（牌槽内容不受影响）；
-- 重排失败时用改动前的棋盘快照整体回滚，避免留下半改写的牌面
function MahjongGame:DebugAddLayer()
    if not self.board then
        DLog("DebugAddLayer ignored: board is nil")
        return 0
    end
    -- 先存快照：FillSprites 会改写全部牌面，失败时必须整体还原
    local snap = self.board:Snapshot(self.data:GetScore(), self.data:GetCombo())
    local created = self.board:AddLayerOnTop()
    if created <= 0 then
        DLog("DebugAddLayer: no valid position")
        return 0
    end
    local spriteCount = self.opts.themeSpriteCount or Assets.GetSpriteCount()
    if not self.board:FillSprites(spriteCount) then
        DLog("DebugAddLayer fill failed -> rollback")
        self.board:Restore(snap)
        if self.view then
            self.view:ClearHint()
            self.view:RefreshSprites()
        end
        self:BroadcastPossible()
        self:BroadcastHud()
        return 0
    end
    self.undoStack = {}
    self.paused = false
    self.won = false
    self.loseReason = nil
    if self.view then
        self.view:ClearHint()
        self.view:RefreshSprites()
    end
    if self.trayView then self.trayView:ClearHint() end
    DLog("DebugAddLayer created=%d tiles=%d", created, self.board:GetTileCount())
    self:BroadcastPossible()
    self:BroadcastHud()
    return created
end

--- Debug：重新生成最高层所有牌的图案；返回被改写的张数（0 表示最高层无牌）
-- 改的是牌对象（tile.spriteId），不是只换 UI 贴图；
-- 牌槽内已有牌参与奇偶性计算，重排后全局每个图案仍为偶数张，棋盘保持有解
function MahjongGame:DebugRefreshTopLayer()
    if not self.board then
        DLog("DebugRefreshTopLayer ignored: board is nil")
        return 0
    end
    local spriteCount = self.opts.themeSpriteCount or Assets.GetSpriteCount()
    -- 牌槽中的普通牌已不在棋盘上，但它们的图案仍参与全局配对，必须一并计入（特殊牌不消耗图案）
    local traySprites = {}
    for _, rec in ipairs(self.tray) do
        if not rec.star and not rec.wild and not rec.categoryWild then
            traySprites[#traySprites + 1] = rec.spriteId
        end
    end
    local changed = self.board:RefreshTopLayerSprites(spriteCount, traySprites)
    if changed <= 0 then
        DLog("DebugRefreshTopLayer: top layer empty")
        return 0
    end
    -- 牌面已被调试改写，旧撤销快照里的牌面不再可信
    self.undoStack = {}
    if self.view then
        self.view:ClearHint()
        self.view:RefreshSprites()
    end
    if self.trayView then self.trayView:ClearHint() end
    DLog("DebugRefreshTopLayer changed=%d tiles=%d", changed, self.board:GetTileCount())
    self:BroadcastPossible()
    self:BroadcastHud()
    return changed
end

--[[ ============ Debug：暗牌（牌背朝上） ============ ]]

--- Debug：把最高层的牌全部设为暗牌；返回被改动的张数
-- 暗牌数量与位置的正式来源暂未接入（配表待定），这里只提供调试入口便于验证表现
function MahjongGame:DebugDarkenTopLayer()
    if not self.board then
        DLog("DebugDarkenTopLayer ignored: board is nil")
        return 0
    end
    local top = self.board:GetTopLayer()
    if top == nil then
        DLog("DebugDarkenTopLayer: board is empty")
        return 0
    end
    local changed = self.board:SetLayerFaceDown(top, true)
    if changed <= 0 then
        DLog("DebugDarkenTopLayer: top layer already face down")
        return 0
    end
    -- 暗牌不参与可配对统计与提示，改动后必须重算，否则 HUD 与提示会停在旧结果
    self.board:RecalcAfterRemoval()
    if self.view then
        self.view:ClearHint()
        self.view:RefreshSprites()
    end
    if self.trayView then self.trayView:ClearHint() end
    DLog("DebugDarkenTopLayer changed=%d faceDown=%d", changed, self.board:GetFaceDownCount())
    self:BroadcastPossible()
    self:BroadcastHud()
    return changed
end

--- Debug：把最高层的牌全部设为任意牌；返回被改动的张数
-- 与 DebugDarkenTopLayer 同规格：只改最高层、刷新牌面与可配对统计，便于快速验证通配表现
function MahjongGame:DebugWildTopLayer()
    if not self.board then
        DLog("DebugWildTopLayer ignored: board is nil")
        return 0
    end
    local top = self.board:GetTopLayer()
    if top == nil then
        DLog("DebugWildTopLayer: board is empty")
        return 0
    end
    local changed = self.board:SetLayerWild(top, true)
    if changed <= 0 then
        DLog("DebugWildTopLayer: top layer already wild")
        return 0
    end
    self.board:RecalcAfterRemoval()
    if self.view then
        self.view:ClearHint()
        self.view:RefreshSprites()
    end
    if self.trayView then self.trayView:ClearHint() end
    DLog("DebugWildTopLayer changed=%d wild=%d", changed, self.board:GetWildCount())
    self:BroadcastPossible()
    self:BroadcastHud()
    return changed
end

--- Debug：把最高层的牌全部设为指定分类的分类万能牌；返回被改动的张数
-- 与 DebugWildTopLayer 同规格：只改最高层、刷新牌面与可配对统计
function MahjongGame:DebugCategoryWildTopLayer(category)
    if not self.board then
        DLog("DebugCategoryWildTopLayer ignored: board is nil")
        return 0
    end
    local top = self.board:GetTopLayer()
    if top == nil then
        DLog("DebugCategoryWildTopLayer: board is empty")
        return 0
    end
    local cat = category or Board.DEFAULT_CATEGORY
    local changed = self.board:SetLayerCategoryWild(top, true, cat)
    if changed <= 0 then
        DLog("DebugCategoryWildTopLayer: top layer already category_wild cat=%s", tostring(cat))
        return 0
    end
    self.board:RecalcAfterRemoval()
    if self.view then
        self.view:ClearHint()
        self.view:RefreshSprites()
    end
    if self.trayView then self.trayView:ClearHint() end
    DLog("DebugCategoryWildTopLayer changed=%d categoryWild=%d cat=%s",
        changed, self.board:GetCategoryWildCount(), tostring(cat))
    self:BroadcastPossible()
    self:BroadcastHud()
    return changed
end

--- Debug：把所有暗牌翻回明牌；返回被改动的张数
function MahjongGame:DebugRevealAll()
    if not self.board then
        DLog("DebugRevealAll ignored: board is nil")
        return 0
    end
    local changed = 0
    for _, id in ipairs(self.board.tileOrder) do
        if self.board.tiles[id].faceDown then
            self.board.tiles[id].faceDown = false
            changed = changed + 1
        end
    end
    if changed <= 0 then
        DLog("DebugRevealAll: no face-down tile")
        return 0
    end
    self.board:RecalcAfterRemoval()
    if self.view then
        self.view:ClearHint()
        self.view:RefreshSprites()
    end
    if self.trayView then self.trayView:ClearHint() end
    DLog("DebugRevealAll changed=%d", changed)
    self:BroadcastPossible()
    self:BroadcastHud()
    return changed
end

--[[ ============ Debug：特殊牌替换 ============ ]]

--- Debug：随机把最高层的一张牌替换成指定种类的特殊牌；返回被替换的牌 id（nil 表示无候选）
-- kind 取自 Board:GetSpecialKinds() 的 key
-- category：仅 kind == "category_wild" 时指定分类万能牌所属分类
function MahjongGame:DebugReplaceRandomTopTile(kind, category)
    if not self.board then
        DLog("DebugReplaceRandomTopTile ignored: board is nil")
        return nil
    end
    local id = self.board:ReplaceRandomTopTile(kind, category)
    if not id then
        DLog("DebugReplaceRandomTopTile: no candidate kind=%s category=%s",
            tostring(kind), tostring(category))
        return nil
    end
    -- 暗牌不参与可配对统计与提示，替换后必须重算，否则 HUD 与提示停在旧结果
    if self.view then
        self.view:ClearHint()
        self.view:RefreshSprites()
    end
    if self.trayView then self.trayView:ClearHint() end
    DLog("DebugReplaceRandomTopTile kind=%s id=%d faceDown=%d star=%d wild=%d categoryWild=%d category=%s",
        tostring(kind), id, self.board:GetFaceDownCount(), self.board:GetStarCount(),
        self.board:GetWildCount(), self.board:GetCategoryWildCount(), tostring(category))
    self:BroadcastPossible()
    self:BroadcastHud()
    return id
end

--- Debug：重制到指定关卡（1-based），并同步通关进度（topPassedLevel = n - 2）
--- 棋盘已激活时立即热重载该关，返回 n, "loaded"；
--- 棋盘未打开（停在主界面 / 已退回地图）时只写进度，不打开游戏页，返回 n, "saved"；
--- 关卡无配置返回 nil, "no_level"
function MahjongGame:DebugResetLevel(level)
    local n = tonumber(level)
    if not n then return nil, "invalid" end
    n = math.floor(n)
    local maxLevel = self:GetMaxLevel()
    if n < 1 then n = 1 end
    if maxLevel > 0 and n > maxLevel then n = maxLevel end
    if not self:HasLevel(n) then
        DLog("DebugResetLevel invalid: level=%d hasLevel=false", n)
        return nil, "no_level"
    end
    -- topPassedLevel 是 0-based 已通关索引；GetStartLevel() = top + 2，故设为 n - 2
    self.data:SetTopPassedLevel(n - 2)
    if self.gridContainer and self.renderOpts then
        if not self:LoadLevel(n, self.gridContainer, self.renderOpts) then
            return nil, "load_failed"
        end
        DLog("DebugResetLevel level=%d reloaded", n)
        return n, "loaded"
    end
    DLog("DebugResetLevel level=%d saved (no active play view)", n)
    return n, "saved"
end

function MahjongGame:Destroy()
    if self.view then self.view:Destroy() end
    self.view = nil
    self.board = nil
    self.gridContainer = nil
    self.renderOpts = nil
    self.trayView = nil
    self.tray = {}
    self.undoStack = {}
    self.baseTotal = 0
    self.starResult = 0
    self.challenge = nil
    self.challengeState = nil
    self.challengeResult = nil
    self.challengeSessionRestarts = 0
end

return MahjongGame
