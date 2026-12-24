--[[
-- [INPUT]: 依赖 BaseClass、PangMenEmitter 与 cfg；cfg 提供 tables.player 与 num('PlayerCount'/'ReadyBotWindow'/'ReadyBotIdleWindow'/'ReadyStartDelay')，rng 可选
-- [OUTPUT]: 准备房间纯逻辑：按关卡座位数布座、种子决定机器人准备顺序/间隔、真人准备后压缩机器人准备窗口、推进到点准备与全员就绪
-- [POS]: 进入幻界前的 ReadyRoom，对应 H5 src/game/ready.js；只广播 ready/allReady，表现层订阅，联机时替换 setReady 来源
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenEmitter = require "Game.PangMen.DataCenter.PangMenEmitter"

local PangMenReadyRoom = BaseClass("PangMenReadyRoom", PangMenEmitter)

local function toNumber(v)
    if v == nil then return nil end
    if type(v) == 'number' then return v end
    if type(v) == 'boolean' then return v and 1 or 0 end
    if type(v) == 'string' then
        local s = v:match('^%s*(.-)%s*$')
        if s == '' then return 0 end
        return tonumber(s)
    end
    return nil
end

--- H5 ready.js 的 truthy：仅 true 或字符串 "TRUE"（忽略大小写）为真。
local function truthy(v)
    if v == true then return true end
    return string.upper(tostring(v)) == 'TRUE'
end

local function clamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end

local function round(n)
    return math.floor(n + 0.5)
end

local function slice(t, n)
    local out = {}
    for i = 1, math.min(#t, n) do out[i] = t[i] end
    return out
end

function PangMenReadyRoom:__init(options)
    options = options or {}
    local cfg = options.cfg
    self.cfg = cfg
    self.time = 0
    self.allReadyAt = nil

    local playerMax = math.max(1, #cfg.tables.player)
    local level = options.level
    local rawNum = level and toNumber(level.playerNum)
    if rawNum == nil or rawNum == 0 or rawNum ~= rawNum then
        rawNum = toNumber(cfg:num('PlayerCount', 6))
    end
    local playerNum = math.max(1, math.min(playerMax, round(rawNum or 0)))
    local rows = options.roster or slice(cfg.tables.player, playerNum)
    if #rows == 0 then rows = slice(cfg.tables.player, playerNum) end

    self.seats = {}
    for i, r in ipairs(rows) do
        local isHuman = truthy(r.isHuman)
        local playerId = toNumber(r.playerId)
        if playerId == nil then playerId = toNumber(r.id) end
        if playerId == nil then playerId = i end
        local bot
        if r.bot == nil then
            bot = not isHuman
        else
            bot = truthy(r.bot)
        end
        self.seats[i] = {
            playerId = playerId,
            name = r.name,
            color = r.color,
            isHuman = isHuman,
            bot = bot,
            ready = false,
            readyAt = nil,
            dueAt = nil,
        }
    end

    local localPlayerId = toNumber(options.localPlayerId)
    if localPlayerId == nil then
        for _, s in ipairs(self.seats) do
            if s.isHuman then localPlayerId = s.playerId; break end
        end
    end
    if localPlayerId == nil then
        localPlayerId = self.seats[1] and self.seats[1].playerId or 0
    end
    self.localPlayerId = localPlayerId

    self.window = math.max(0.4, toNumber(cfg:num('ReadyBotWindow', 2)) or 2)
    self.idleWindow = math.max(self.window, toNumber(cfg:num('ReadyBotIdleWindow', 8)) or 8)

    local bots = {}
    for _, s in ipairs(self.seats) do
        if s.bot then bots[#bots + 1] = s end
    end
    local order
    if options.rng then
        order = options.rng:shuffle(bots)
    else
        order = {}
        for i, s in ipairs(bots) do order[i] = s end
    end
    local n = #order
    for i, s in ipairs(order) do
        local jitter = 0
        if options.rng then jitter = options.rng:next() - 0.5 end
        s.planDelay = clamp(self.window * i / (n + 1) + jitter * self.window / (n + 1), 0.05, self.window)
        s.startDelay = clamp(self.idleWindow * (i - 0.5) / n + jitter * self.idleWindow / n, 0.05, self.idleWindow)
        s.dueAt = s.startDelay
    end
end

function PangMenReadyRoom:__delete()
    self.cfg = nil
    self.time = nil
    self.allReadyAt = nil
    self.seats = nil
    self.localPlayerId = nil
    self.window = nil
    self.idleWindow = nil
end

--- H5 的 room.local getter；local 是 Lua 关键字，故改用方法名。
function PangMenReadyRoom:localSeat()
    for _, s in ipairs(self.seats) do
        if s.playerId == self.localPlayerId then return s end
    end
    return nil
end

function PangMenReadyRoom:seatOf(playerId)
    local id = toNumber(playerId)
    for _, s in ipairs(self.seats) do
        if s.playerId == id then return s end
    end
    return nil
end

function PangMenReadyRoom:readyCount()
    local n = 0
    for _, s in ipairs(self.seats) do
        if s.ready then n = n + 1 end
    end
    return n
end

function PangMenReadyRoom:isAllReady()
    if #self.seats == 0 then return false end
    for _, s in ipairs(self.seats) do
        if not s.ready then return false end
    end
    return true
end

function PangMenReadyRoom:startDelay()
    return toNumber(self.cfg:num('ReadyStartDelay', 0.8)) or 0.8
end

function PangMenReadyRoom:shouldStart()
    return self.allReadyAt ~= nil and self.time - self.allReadyAt >= self:startDelay()
end

function PangMenReadyRoom:setReady(playerId, ready)
    if ready == nil then ready = true end
    local s = self:seatOf(playerId)
    if not s or s.ready == ready then return false end
    s.ready = ready
    s.readyAt = ready and self.time or nil
    if ready and s.playerId == self.localPlayerId then self:scheduleBots() end
    self:emit('ready', { seat = s, ready = ready })
    if self:isAllReady() then
        self.allReadyAt = self.time
        self:emit('allReady', { time = self.time })
    else
        self.allReadyAt = nil
    end
    return true
end

--- 真人准备后，把尚未准备的机器人压缩到 ReadyBotWindow 秒内补完。
function PangMenReadyRoom:scheduleBots()
    local pending = {}
    for _, s in ipairs(self.seats) do
        if s.bot and not s.ready then pending[#pending + 1] = s end
    end
    if #pending == 0 then return end
    local maxPlan = 0.01
    for _, s in ipairs(pending) do
        local pd = s.planDelay
        if pd == nil then pd = 0.2 end
        if pd > maxPlan then maxPlan = pd end
    end
    for _, s in ipairs(pending) do
        local pd = s.planDelay
        if pd == nil then pd = 0.2 end
        s.dueAt = self.time + math.max(0.05, self.window * (pd / maxPlan))
    end
end

function PangMenReadyRoom:update(dt)
    if self.allReadyAt ~= nil and self:shouldStart() then return end
    self.time = self.time + dt
    for _, s in ipairs(self.seats) do
        if s.bot and not s.ready and s.dueAt ~= nil and self.time >= s.dueAt then
            self:setReady(s.playerId, true)
        end
    end
end

return PangMenReadyRoom
