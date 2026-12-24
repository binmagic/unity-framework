--[[
-- 麻将游戏主控（全 Lua 化入口）
-- 串联：MahjongData（存档）+ MahjongBoard（算法）+ MahjongView（渲染）+ 事件广播
-- 职责：关卡加载、点击配对流程、提示/洗牌/撤销、胜负判定、广播事件给 8 个 Lua 窗口
-- 对外：MahjongGame.New(opts) 得到实例；LoadLevel 的 renderOpts 提供 uiContainer/onTileClick
--]]
local MahjongGame = {}
MahjongGame.__index = MahjongGame

local Levels = require "DataCenter.Mahjong.Config.MahjongLevels"
local Board = require "DataCenter.Mahjong.MahjongBoard"
local View = require "Scene.Mahjong.MahjongView"
local Data = require "DataCenter.Mahjong.MahjongData"
local Assets = require "DataCenter.Mahjong.MahjongAssets"

function MahjongGame.New(opts)
    local self = setmetatable({}, MahjongGame)
    self.opts = opts or {}
    self.data = Data.New()
    self.board = nil
    self.view = nil
    self.gridContainer = nil
    self.undoStack = {}
    self.firstSelectedId = nil
    self.busy = false
    return self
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

--- 启动关卡：取存档已通关的下一关，越界回退到第 1 关
function MahjongGame:GetStartLevel()
    local level = self.data:GetTopPassedLevel() + 1
    if level < 1 then level = 1 end
    if not Levels[level] then level = 1 end
    return level
end

-- 加载关卡（level 从 1 开始）
function MahjongGame:LoadLevel(level, gridContainer, renderOpts)
    if not Levels[level] then
        Logger.LogError("[MahjongGame] 关卡不存在: " .. tostring(level))
        return false
    end
    self.data:SetCurrentLevel(level - 1)   -- C# CurrentLevel 从 0 开始
    self.board = Board.New(Levels[level])
    self.board:FillSprites(self.opts.themeSpriteCount or Assets.GetSpriteCount())
    self.data:SetScore(0)
    self.data:OnFailedMatch()
    self.undoStack = {}
    self.firstSelectedId = nil
    self.gridContainer = gridContainer
    self.renderOpts = renderOpts or {}

    if gridContainer then
        -- 若已有旧棋盘（重开关卡），先销毁避免叠加
        if self.view then self.view:Destroy() end
        -- 棋盘容器由 MahjongPlayView 代码创建在本窗口内；牌面走 MahjongAssets 桥接自加载
        self.view = View.New(self.board, gridContainer, self.renderOpts)
        self.view:BuildGrid()
        self.view:BuildTiles()
    end
    EventManager:GetInstance():Broadcast(EventId.MahjongPossibleMatches, self.board:GetPossibleMatchCount())
    self:BroadcastHud()
    return true
end

-- 通知场景 HUD 刷新全部数值（关卡/分数/提示/洗牌/撤销/可配对数）
function MahjongGame:BroadcastHud()
    EventManager:GetInstance():Broadcast(EventId.MahjongHudRefresh)
end

-- 点击一张牌（核心交互）
function MahjongGame:OnTileClicked(tileId)
    if self.busy or not self.board then return end
    local tile = self.board:GetTile(tileId)
    if not tile or not self.board:IsFreeToMatch(tile) then
        self:OnFailedMatch()
        return
    end
    if not self.firstSelectedId then
        self.firstSelectedId = tileId
        if self.view then self.view:ShowHint({tile}) end
        return
    end
    if self.firstSelectedId == tileId then
        self.firstSelectedId = nil
        if self.view then self.view:ClearHint() end
        return
    end
    local first = self.board:GetTile(self.firstSelectedId)
    if first and self.board:CanMatch(first, tile) then
        self:DoMatch(self.firstSelectedId, tileId)
    else
        self:OnFailedMatch()
    end
end

function MahjongGame:DoMatch(idA, idB)
    self.busy = true
    -- 保存撤销快照（消除前）
    self.undoStack[#self.undoStack + 1] = self.board:Snapshot(self.data:GetScore())
    local win = self.board:Collect(idA, idB)
    self.data:AddScore(self.data:GetMatchScore())
    self.data:OnMatch()
    if self.view then
        self.view:PlayCollect(idA, idB, function()
            self.view:RefreshSprites()
            self.view:ClearHint()
        end)
    end
    self.firstSelectedId = nil
    self.busy = false
    EventManager:GetInstance():Broadcast(EventId.MahjongPossibleMatches, self.board:GetPossibleMatchCount())
    self:BroadcastHud()
    if win then
        self:OnWin()
    elseif self.board:GetPossibleMatchCount() == 0 then
        if self.board:CanShuffle() then
            self.board:ShuffleSprites()
            if self.view then self.view:RefreshSprites() end
        else
            EventManager:GetInstance():Broadcast(EventId.MahjongNoMatches)
        end
    end
end

function MahjongGame:OnFailedMatch()
    self.data:OnFailedMatch()
    self.firstSelectedId = nil
    if self.view then self.view:ClearHint() end
    self:BroadcastHud()
end

-- 提示
function MahjongGame:UseHint()
    if not self.board then return end
    if self.data:GetHints() <= 0 then return end
    local pair = self.board:NextHint()
    if pair then
        self.data:AddHint(-1)
        if self.view then self.view:ShowHint(pair) end
        self:BroadcastHud()
    end
end

-- 洗牌
function MahjongGame:UseShuffle()
    if not self.board then return end
    if self.data:GetShuffles() <= 0 then return end
    if self.board:CanShuffle() then
        self.data:AddShuffle(-1)
        self.board:ShuffleSprites()
        if self.view then self.view:RefreshSprites() end
        self.undoStack = {}
        self:BroadcastHud()
    end
end

-- 撤销
function MahjongGame:Undo()
    local snap = table.remove(self.undoStack)
    if not snap or not self.board then return end
    self.data:SetScore(snap.score)
    -- 重建被消除的牌由渲染层负责（此处恢复算法层状态）
    self.board:Restore(snap)
    if self.view then self.view:RefreshSprites() end
    self:BroadcastHud()
end

function MahjongGame:OnWin()
    self.data:PassLevel()
    local lv = self.data:GetCurrentLevel() + 1
    self.data:SaveLevelScore(lv, self.data:GetScore())
    self:BroadcastHud()
    EventManager:GetInstance():Broadcast(EventId.MahjongWin)
end

--- 下一关（胜利弹窗使用）
function MahjongGame:Restart()
    self:LoadLevel(self.data:GetCurrentLevel() + 1, self.gridContainer, self.renderOpts)
end

--- 重开当前关卡（失败弹窗使用；此时未 PassLevel，仍为当前关）
function MahjongGame:RestartLevel()
    self:LoadLevel(self.data:GetCurrentLevel() + 1, self.gridContainer, self.renderOpts)
end

--[[ 供 Lua 窗口 Ctrl 读取/驱动的数据接口（替代原 C# Holder 桥接） ]]
function MahjongGame:GetData() return self.data end
function MahjongGame:GetHintCount()   return self.data:GetHints() end
function MahjongGame:GetShuffleCount() return self.data:GetShuffles() end
function MahjongGame:GetCoins()        return self.data:GetCoins() end
function MahjongGame:GetScore()        return self.data:GetScore() end
function MahjongGame:GetCurrentLevel() return self.data:GetCurrentLevel() + 1 end  -- 对外 1-based
function MahjongGame:GetUndoCount()    return #self.undoStack end
function MahjongGame:GetPossibleMatches()
    if not self.board then return 0 end
    return self.board:GetPossibleMatchCount()
end
function MahjongGame:GetMoveCount()
    if not self.board then return 0 end
    return self.board:GetTileCount()
end

function MahjongGame:Destroy()
    if self.view then self.view:Destroy() end
    self.view = nil
    self.board = nil
    self.gridContainer = nil
    self.renderOpts = nil
end

return MahjongGame
