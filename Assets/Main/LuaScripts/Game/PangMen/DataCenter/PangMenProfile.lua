--[[
-- [INPUT]: 依赖 BaseClass、PangMenEmitter、PangMenJson、PangMenTime、PangMenConfig；storage 需提供 getItem/setItem
-- [OUTPUT]: 玩家档案：灵石/道行/职业境界/储物袋/暂存架/坊市/图鉴/挂机/设置/引导/结算，含 v3-v7 存档迁移
-- [POS]: PangMen 数据层的唯一档案源，对应 H5 core/profile.js；无 localStorage/Date 硬依赖，可注入存储与时钟
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenEmitter = require "Game.PangMen.DataCenter.PangMenEmitter"
local PangMenJson = require "Game.PangMen.Util.PangMenJson"
local PangMenTime = require "Game.PangMen.Util.PangMenTime"
local PangMenConfig = require "Game.PangMen.Config.PangMenConfig"

local LING_KEY = 'currency:lingShi'
local KEY = 'pangmen-xianlu/profile/v1'

local PangMenProfile = BaseClass("PangMenProfile", PangMenEmitter)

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

local function isFiniteNumber(n)
    return type(n) == 'number' and n == n and n ~= math.huge and n ~= -math.huge
end

local function jsTruthy(v)
    if v == nil or v == false then return false end
    if type(v) == 'number' then return v ~= 0 and v == v end
    if type(v) == 'string' then return #v > 0 end
    return true
end

local function jsOr(a, b)
    if jsTruthy(a) then return a end
    return b
end

local function round(n)
    return math.floor(n + 0.5)
end

local function clamp(n, lo, hi)
    if n < lo then return lo end
    if n > hi then return hi end
    return n
end

local function formatNum(n)
    if n == nil then return 'nil' end
    if type(n) ~= 'number' or n ~= n then return tostring(n) end
    if n == math.floor(n) and math.abs(n) < 1e15 then
        return string.format('%.0f', n)
    end
    return tostring(n)
end

local function idKey(id)
    local n = toNumber(id)
    if n ~= nil and n == n and n == math.floor(n) then
        return string.format('%.0f', n)
    end
    return tostring(id)
end

local function sameId(a, b)
    local na = toNumber(a)
    local nb = toNumber(b)
    return na ~= nil and nb ~= nil and na == nb
end

local function isArray(t)
    if type(t) ~= 'table' then return false end
    local n = 0
    for k in pairs(t) do
        if type(k) ~= 'number' or k < 1 or k % 1 ~= 0 then return false end
        n = n + 1
    end
    for i = 1, n do
        if t[i] == nil then return false end
    end
    return true
end

local function isNonEmptyArray(t)
    if type(t) ~= 'table' then return false end
    local n = 0
    for k in pairs(t) do
        if type(k) ~= 'number' or k < 1 or k % 1 ~= 0 then return false end
        n = n + 1
    end
    if n == 0 then return false end
    for i = 1, n do
        if t[i] == nil then return false end
    end
    return true
end

local function isObject(t)
    return type(t) == 'table' and not isNonEmptyArray(t)
end

local function copyTable(t)
    local out = {}
    if type(t) == 'table' then
        for k, v in pairs(t) do out[k] = v end
    end
    return out
end

local function bagMapOf(data, kind)
    if kind == 'shop' then return data.shop end
    if kind == 'treasure' then return data.treasures end
    if kind == 'material' then return data.materials end
    return nil
end

local function defaultSettings()
    return {
        musicOn = true,
        musicVolume = 0.35,
        sfxOn = true,
        sfxVolume = 0.7,
        vibrateOn = true,
        quality = 'high',
    }
end

local function normalizeSettings(raw)
    local src = isObject(raw) and raw or {}
    local def = defaultSettings()
    local function volume(v, fallback)
        local n = toNumber(v)
        if isFiniteNumber(n) then return clamp(n, 0, 1) end
        return fallback
    end
    return {
        musicOn = src.musicOn ~= false,
        musicVolume = volume(src.musicVolume, def.musicVolume),
        sfxOn = src.sfxOn ~= false,
        sfxVolume = volume(src.sfxVolume, def.sfxVolume),
        vibrateOn = src.vibrateOn ~= false,
        quality = src.quality == 'low' and 'low' or 'high',
    }
end

local function defaultData()
    return {
        version = 7,
        items = { [LING_KEY] = 0 },
        daoXing = 0,
        avatarKey = 'auto',
        storyDone = false,
        currentJob = '',
        jobs = {},
        shop = {},
        treasures = {},
        materials = {},
        bagLevel = 1,
        bagLayout = {},
        bagStaging = {},
        tempBag = {},
        market = {
            nextAt = 0,
            stack = 0,
            day = '',
            freeUsed = 0,
            roll = 0,
            refreshItems = {},
            dayItems = {},
            totals = {},
            shelf = {},
        },
        adUsed = { day = '', total = 0, items = {} },
        monsters = {},
        parts = {},
        idleSec = 0,
        idleAnchor = 0,
        idleMode = '',
        idleStartAt = 0,
        idlePlanPeriods = 0,
        chainBreak = 0,
        tutorial = {},
        guideOn = true,
        settings = defaultSettings(),
        stats = { wins = 0, losses = 0 },
    }
end

local function logWarn(msg)
    if Logger and Logger.LogWarning then Logger.LogWarning(msg) end
end

function PangMenProfile.newMemoryStorage()
    local store = {}
    return {
        getItem = function(self, key) return store[key] end,
        setItem = function(self, key, value) store[key] = value end,
    }
end

function PangMenProfile.defaultStorage()
    return PangMenProfile.newMemoryStorage()
end

function PangMenProfile:__init(cfg, storage, options)
    options = options or {}
    self.cfg = cfg or PangMenConfig:GetInstance()
    self._key = options.key or KEY
    self.storage = storage or PangMenProfile.defaultStorage()
    self._now = options.now or PangMenTime.nowMs
    local nowFn = self._now
    self._todayStr = options.todayStr or function()
        return PangMenTime.dateStr(nowFn())
    end
    self.data = defaultData()
    self:load()
end

function PangMenProfile:load()
    local ok, raw = pcall(function() return self.storage:getItem(self._key) end)
    if not ok then
        logWarn('存档读取失败，使用新档: ' .. tostring(raw))
        self:_normalize(nil)
        return
    end
    if not raw or raw == '' then
        self:_normalize(nil)
        return
    end
    local parsed, err = PangMenJson.decode(raw)
    if parsed == nil then
        logWarn('存档读取失败，使用新档: ' .. tostring(err))
        self:_normalize(nil)
        return
    end
    self:_normalize(parsed)
end

function PangMenProfile:exportSave()
    return PangMenJson.encode(self.data, true)
end

function PangMenProfile:importSave(raw)
    local obj
    if type(raw) == 'string' then
        local err
        obj, err = PangMenJson.decode(raw)
        if obj == nil then
            return { ok = false, reason = '存档内容不是合法 JSON' }
        end
    elseif type(raw) == 'table' then
        obj = raw
    else
        return { ok = false, reason = '存档格式不正确' }
    end
    if type(obj) ~= 'table' or isNonEmptyArray(obj) then
        return { ok = false, reason = '存档格式不正确' }
    end
    if obj.items == nil and obj.lingShi == nil and obj.jobs == nil and obj.version == nil and obj.storyDone == nil then
        return { ok = false, reason = '这不是《旁门仙路》的存档文件' }
    end
    self:_normalize(obj)
    self:save()
    return {
        ok = true,
        lingShi = self:lingShi(),
        daoXing = self:daoXing(),
        realm = self:realmOf(),
        job = self.data.currentJob,
    }
end

function PangMenProfile:save(silent)
    local ok, err = pcall(function()
        self.storage:setItem(self._key, PangMenJson.encodeCompact(self.data))
    end)
    if not ok then
        logWarn('存档写入失败: ' .. tostring(err))
    end
    if not silent then self:emit('change') end
end

function PangMenProfile:reset()
    self.data = defaultData()
    self:ensureJobs()
    self:save()
end

-- ---- 存档整理与旧档迁移 ----
function PangMenProfile:_normalize(raw)
    local src = isObject(raw) and raw or {}
    local data = defaultData()
    for k, v in pairs(src) do data[k] = v end
    local ver = toNumber(data.version)
    if ver ~= nil and ver < 3 then
        if type(data.lingShi) ~= 'number' then
            data.lingShi = math.max(0, toNumber(data.daoXing) or 0)
        end
        data.daoXing = 0
        data.version = 3
    end
    data.items = isObject(data.items) and data.items or {}
    ver = toNumber(data.version)
    if ver ~= nil and ver < 4 then
        local legacy = math.max(0, round(toNumber(data.lingShi) or 0))
        data.items[LING_KEY] = math.max(0, round(toNumber(data.items[LING_KEY]) or 0)) + legacy
        data.version = 4
    end
    data.lingShi = nil
    for k, v in pairs(data.items) do
        data.items[k] = math.max(0, round(toNumber(v) or 0))
    end
    if data.items[LING_KEY] == nil then data.items[LING_KEY] = 0 end
    ver = toNumber(data.version)
    if ver ~= nil and ver < 5 then
        data.packLayout = nil
        data.version = 5
    end
    data.daoXing = math.max(0, round(toNumber(data.daoXing) or 0))
    for _, key in ipairs({ 'jobs', 'shop', 'treasures', 'materials', 'bagLayout', 'monsters', 'parts', 'tutorial' }) do
        if not isObject(data[key]) then data[key] = {} end
    end
    data.bagLevel = math.min(self.cfg:maxBagLevel(), math.max(1, round(toNumber(data.bagLevel) or 1)))
    local materialKeys = {}
    for k in pairs(data.materials) do materialKeys[#materialKeys + 1] = k end
    for _, k in ipairs(materialKeys) do
        local n = math.max(0, round(toNumber(data.materials[k]) or 0))
        if n > 0 then data.materials[k] = n else data.materials[k] = nil end
    end
    ver = toNumber(data.version)
    if ver ~= nil and ver < 6 then
        local layoutKeys = {}
        for k in pairs(data.bagLayout) do layoutKeys[#layoutKeys + 1] = k end
        for _, key in ipairs(layoutKeys) do
            local p = data.bagLayout[key]
            if p and not isArray(p) then
                local kind, idRaw = tostring(key):match('^([^:]*):(.*)$')
                if kind then
                    local id = kind == 'currency' and idRaw or toNumber(idRaw)
                    local map = kind == 'currency' and nil or bagMapOf(data, kind)
                    local n
                    if kind == 'currency' then
                        n = math.max(0, round(toNumber(data.items[LING_KEY]) or 0))
                    else
                        n = math.max(0, round(toNumber(map and map[idKey(id)] or nil) or 0))
                    end
                    local slot = copyTable(p)
                    slot.n = math.max(1, n)
                    data.bagLayout[key] = { slot }
                end
            end
        end
        data.version = 6
    end
    ver = toNumber(data.version)
    if ver ~= nil and ver < 7 then
        local rename = { shifo = '100001', gudao = '200001' }
        for oldId, newId in pairs(rename) do
            if data.jobs[oldId] and not data.jobs[newId] then data.jobs[newId] = data.jobs[oldId] end
            data.jobs[oldId] = nil
            local parts = {}
            for k, v in pairs(data.parts) do
                local jid, seq = tostring(k):match('^([^:]*):(.*)$')
                if jid == oldId then
                    parts[newId .. ':' .. (seq or '')] = v
                else
                    parts[k] = v
                end
            end
            data.parts = parts
        end
        if rename[data.currentJob] then data.currentJob = rename[data.currentJob] end
        data.version = 7
    end
    local layoutKeys = {}
    for k in pairs(data.bagLayout) do layoutKeys[#layoutKeys + 1] = k end
    for _, key in ipairs(layoutKeys) do
        local rawSlot = data.bagLayout[key]
        local list = isArray(rawSlot) and rawSlot or { rawSlot }
        local clean = {}
        for _, s in ipairs(list) do
            if type(s) == 'table' and s.x ~= nil and s.y ~= nil then
                clean[#clean + 1] = {
                    x = math.max(0, round(toNumber(s.x) or 0)),
                    y = math.max(0, round(toNumber(s.y) or 0)),
                    rot = ((round(toNumber(s.rot) or 0) % 4) + 4) % 4,
                    n = math.max(1, round(toNumber(s.n) or 1)),
                }
            end
        end
        if #clean > 0 then data.bagLayout[key] = clean else data.bagLayout[key] = nil end
    end
    local staging = isArray(data.bagStaging) and data.bagStaging or {}
    local filteredStaging = {}
    for _, e in ipairs(staging) do
        if type(e) == 'table' and (e.kind == 'shop' or e.kind == 'treasure' or e.kind == 'material') then
            local count = math.max(0, round(toNumber(e.count) or 0))
            if count > 0 then
                filteredStaging[#filteredStaging + 1] = {
                    kind = e.kind,
                    id = toNumber(e.id) or 0,
                    count = count,
                }
            end
        end
    end
    local mergedStaging = {}
    for _, e in ipairs(filteredStaging) do
        local hit
        for _, x in ipairs(mergedStaging) do
            if x.kind == e.kind and x.id == e.id then hit = x; break end
        end
        if hit then hit.count = hit.count + e.count else mergedStaging[#mergedStaging + 1] = e end
    end
    data.bagStaging = mergedStaging
    local temp = isArray(data.tempBag) and data.tempBag or {}
    local filteredTemp = {}
    for _, e in ipairs(temp) do
        if type(e) == 'table' and (e.kind == 'shop' or e.kind == 'treasure' or e.kind == 'material') then
            local count = math.max(0, round(toNumber(e.count) or 0))
            if count > 0 then
                filteredTemp[#filteredTemp + 1] = {
                    kind = e.kind,
                    id = toNumber(e.id) or 0,
                    count = count,
                }
            end
        end
    end
    local nextTemp = {}
    for _, e in ipairs(filteredTemp) do
        local stackable = self.cfg:stackableOf(e.kind, e.id)
        if jsTruthy(stackable) then
            local hit
            for _, x in ipairs(nextTemp) do
                if x.kind == e.kind and x.id == e.id then hit = x; break end
            end
            if hit then hit.count = hit.count + e.count
            else nextTemp[#nextTemp + 1] = { kind = e.kind, id = e.id, count = e.count } end
        else
            local room = self:tempBagSlots() - #nextTemp
            for _ = 1, math.min(e.count, room) do
                nextTemp[#nextTemp + 1] = { kind = e.kind, id = e.id, count = 1 }
            end
        end
        if #nextTemp >= self:tempBagSlots() then break end
    end
    local trimmedTemp = {}
    for i = 1, math.min(#nextTemp, self:tempBagSlots()) do trimmedTemp[i] = nextTemp[i] end
    data.tempBag = trimmedTemp
    local mk = type(data.market) == 'table' and data.market or {}
    data.market = {
        nextAt = math.max(0, toNumber(mk.nextAt) or 0),
        stack = math.max(0, round(toNumber(mk.stack) or 0)),
        day = type(mk.day) == 'string' and mk.day or '',
        freeUsed = math.max(0, round(toNumber(mk.freeUsed) or 0)),
        roll = math.max(0, round(toNumber(mk.roll) or 0)),
        refreshItems = type(mk.refreshItems) == 'table' and mk.refreshItems or {},
        dayItems = type(mk.dayItems) == 'table' and mk.dayItems or {},
        totals = type(mk.totals) == 'table' and mk.totals or {},
        shelf = type(mk.shelf) == 'table' and not isNonEmptyArray(mk.shelf) and mk.shelf or {},
    }
    local ad = type(data.adUsed) == 'table' and data.adUsed or {}
    data.adUsed = {
        day = type(ad.day) == 'string' and ad.day or '',
        total = math.max(0, round(toNumber(ad.total) or 0)),
        items = type(ad.items) == 'table' and not isNonEmptyArray(ad.items) and ad.items or {},
    }
    local maxRealm = #self.cfg.tables.realm
    local jobKeys = {}
    for k in pairs(data.jobs) do jobKeys[#jobKeys + 1] = k end
    for _, id in ipairs(jobKeys) do
        local st = data.jobs[id]
        if type(st) ~= 'table' or isNonEmptyArray(st) then
            data.jobs[id] = nil
        else
            st.unlocked = jsTruthy(st.unlocked)
            st.realm = math.min(maxRealm, math.max(0, round(toNumber(st.realm) or 0)))
        end
    end
    if type(data.stats) ~= 'table' then data.stats = { wins = 0, losses = 0 } end
    data.stats.wins = math.max(0, round(toNumber(data.stats.wins) or 0))
    data.stats.losses = math.max(0, round(toNumber(data.stats.losses) or 0))
    data.storyDone = jsTruthy(data.storyDone)
    data.guideOn = data.guideOn ~= false
    data.settings = normalizeSettings(data.settings)
    data.avatarKey = type(data.avatarKey) == 'string' and data.avatarKey or 'auto'
    data.idleMode = (data.idleMode == 'untilEmpty' or data.idleMode == 'fixed') and data.idleMode or ''
    data.idlePlanPeriods = math.max(0, math.floor(toNumber(data.idlePlanPeriods) or 0))
    data.idleStartAt = math.max(0, toNumber(data.idleStartAt) or 0)
    self.data = data
    self:ensureJobs()
    return data
end

-- ---- 职业与剧情 ----
function PangMenProfile:ensureJobs()
    local jobs = self.cfg.tables.job
    local keep = {}
    for _, j in ipairs(jobs) do keep[idKey(j.id)] = true end
    local jobKeys = {}
    for id in pairs(self.data.jobs) do jobKeys[#jobKeys + 1] = id end
    for _, id in ipairs(jobKeys) do
        if not keep[idKey(id)] then self.data.jobs[id] = nil end
    end
    local partKeys = {}
    for key in pairs(self.data.parts) do partKeys[#partKeys + 1] = key end
    for _, key in ipairs(partKeys) do
        local jid = tostring(key):match('^([^:]+)')
        if not keep[idKey(jid)] then self.data.parts[key] = nil end
    end
    for _, j in ipairs(jobs) do
        local id = idKey(j.id)
        if not self.data.jobs[id] then self.data.jobs[id] = { unlocked = false, realm = 0 } end
    end
    if not jsTruthy(self.data.storyDone) then
        for _, st in pairs(self.data.jobs) do
            if type(st) == 'table' and jsTruthy(st.unlocked) then
                self.data.storyDone = true
                break
            end
        end
    end
    if not jsTruthy(self.data.storyDone) then
        self.data.currentJob = ''
    elseif not jsTruthy(self.data.currentJob)
        or not (self.data.jobs[self.data.currentJob] and jsTruthy(self.data.jobs[self.data.currentJob].unlocked)) then
        local owned
        for _, j in ipairs(jobs) do
            local id = idKey(j.id)
            if self.data.jobs[id] and jsTruthy(self.data.jobs[id].unlocked) then owned = j; break end
        end
        local def = owned
        if not def then
            for _, j in ipairs(jobs) do
                if jsTruthy(j.isDefault) then def = j; break end
            end
        end
        def = def or jobs[1]
        self.data.currentJob = def and idKey(def.id) or ''
        if def then
            local id = idKey(def.id)
            if not (self.data.jobs[id] and self.data.jobs[id].unlocked) then
                self.data.jobs[id].unlocked = true
            end
        end
    end
    if not jsTruthy(self.data.idleAnchor) then self.data.idleAnchor = self:_now() end
end

function PangMenProfile:storyDone() return jsTruthy(self.data.storyDone) end
function PangMenProfile:hasJob() return jsTruthy(self.data.currentJob) end

function PangMenProfile:chooseFirstJob(jobId)
    local j = self.cfg:job(jobId)
    if not j then return { ok = false, reason = '职业不存在' } end
    if jsTruthy(self.data.storyDone) then return { ok = false, reason = '已经选过职业了' } end
    local id = idKey(jobId)
    self.data.jobs[id] = { unlocked = true, realm = 0 }
    self.data.currentJob = id
    self.data.storyDone = true
    self:save()
    return { ok = true, job = j }
end

function PangMenProfile:lingShi()
    local items = self.data.items
    local v = items and items[LING_KEY]
    return math.max(0, round(toNumber(v) or 0))
end

function PangMenProfile:_setLingShi(n)
    if type(self.data.items) ~= 'table' then self.data.items = {} end
    self.data.items[LING_KEY] = math.max(0, round(toNumber(n) or 0))
end

function PangMenProfile:lingShiItem()
    return { key = LING_KEY, count = self:lingShi() }
end

function PangMenProfile:addLingShi(n)
    self:_setLingShi(self:lingShi() + (toNumber(n) or 0))
    self:save()
end

function PangMenProfile:daoXing()
    return math.max(0, toNumber(self.data.daoXing) or 0)
end

function PangMenProfile:daoXingCap(jobId)
    return self:daoXingNeed(jobId or self.data.currentJob)
end

function PangMenProfile:_gainDaoXing(n)
    local add = math.max(0, round(toNumber(n) or 0))
    local cap = self:daoXingCap()
    if add <= 0 or cap <= 0 then return 0 end
    local before = self:daoXing()
    self.data.daoXing = math.min(cap, before + add)
    return self.data.daoXing - before
end

function PangMenProfile:addDaoXing(n)
    local add = math.max(0, round(toNumber(n) or 0))
    local gained = self:_gainDaoXing(add)
    self:save()
    return { gained = gained, wasted = math.max(0, add - gained) }
end

function PangMenProfile:avatarKey()
    if jsTruthy(self.data.avatarKey) then return self.data.avatarKey end
    return 'auto'
end

function PangMenProfile:setAvatarKey(key)
    self.data.avatarKey = jsTruthy(key) and key or 'auto'
    self:save()
end

function PangMenProfile:jobState(jobId)
    jobId = jobId or self.data.currentJob
    local st = self.data.jobs[idKey(jobId)]
    if st then return st end
    return { unlocked = false, realm = 0 }
end

function PangMenProfile:realmOf(jobId)
    return self:jobState(jobId).realm
end

function PangMenProfile:levelOf(jobId)
    return self:jobState(jobId).realm
end

function PangMenProfile:maxRealm()
    local max = 0
    for _, st in pairs(self.data.jobs) do
        if type(st) == 'table' and jsTruthy(st.unlocked) then
            local r = toNumber(st.realm) or 0
            if r > max then max = r end
        end
    end
    return max
end

function PangMenProfile:realmName(jobId)
    local r = self:realmOf(jobId)
    if r <= 0 then return '凡人' end
    local row = self.cfg:realm(r)
    if row and jsTruthy(row.name) then return row.name end
    return string.format('第%s境', formatNum(r))
end

function PangMenProfile:stageName(jobId)
    local r = self:realmOf(jobId)
    if r <= 0 then return '未入境' end
    local row = self.cfg:realm(r)
    return row and row.stage or ''
end

function PangMenProfile:daoXingNeed(jobId)
    local row = self.cfg:realm(self:realmOf(jobId) + 1)
    return row and math.max(0, toNumber(row.breakDaoXing) or 0) or 0
end

function PangMenProfile:daoXingFull(jobId)
    local need = self:daoXingNeed(jobId)
    return need > 0 and self:daoXing() >= need
end

function PangMenProfile:canBreakthrough(jobId)
    jobId = jobId or self.data.currentJob
    local id = idKey(jobId)
    if not jsTruthy(jobId) or not (self.data.jobs[id] and jsTruthy(self.data.jobs[id].unlocked)) then
        return { ok = false, reason = '尚未选择职业' }
    end
    local realm = self:realmOf(jobId)
    if not self.cfg:realm(realm + 1) then return { ok = false, reason = '已至此道尽头' } end
    if not self.cfg:breakLevelFor(realm) then return { ok = false, reason = '该境暂无破境幻境' } end
    if not self:daoXingFull(jobId) then
        return {
            ok = false,
            reason = string.format('道行未满（%s/%s）', formatNum(self:daoXing()), formatNum(self:daoXingNeed(jobId))),
        }
    end
    return { ok = true }
end

function PangMenProfile:doBreakthrough(jobId, levelId)
    jobId = jobId or self.data.currentJob
    local id = idKey(jobId)
    local st = self.data.jobs[id]
    if not jsTruthy(jobId) or not (st and jsTruthy(st.unlocked)) then
        return { ok = false, reason = '尚未选择职业' }
    end
    if st.realm >= #self.cfg.tables.realm then return { ok = false, reason = '已至此道尽头' } end
    st.realm = st.realm + 1
    self.data.daoXing = 0
    self:unlockPart(jobId, st.realm, levelId)
    self:save()
    local row = self.cfg:realm(st.realm)
    return {
        ok = true,
        realm = st.realm,
        name = row and row.name and row.name or '',
    }
end

function PangMenProfile:gmRealmUp(jobId)
    return self:doBreakthrough(jobId)
end

function PangMenProfile:gmAddItem(id, count)
    local n = math.max(1, round(toNumber(count) or 1))
    if id == 'daoxing' or id == 'daoXing' then
        local res = self:addDaoXing(n)
        return { ok = true, kind = 'daoxing', name = '道行', count = n, gained = res.gained, wasted = res.wasted }
    end
    local item = self.cfg:item(id)
    if not item then return { ok = false, reason = '道具表中没有这件物品' } end
    if toNumber(id) == 90001 then
        self:addLingShi(n)
        return { ok = true, kind = 'currency', name = item.name, count = n }
    end
    local kind = self:bagKindOf(id)
    if not kind then
        return { ok = false, reason = (item.name or '') .. ' 是幻境内资源，请在幻境内 GM 添加' }
    end
    local res = self:addToBag(kind, id, n)
    if not res.ok then return res end
    return { ok = true, kind = kind, name = item.name, count = n }
end

function PangMenProfile:partsOf(jobId)
    jobId = jobId or self.data.currentJob
    local out = {}
    for _, p in ipairs(self.cfg.tables.part) do
        local key = idKey(p.jobId) .. ':' .. idKey(p.realmSeq)
        if idKey(p.jobId) == idKey(jobId) and self.data.parts[key] then
            out[#out + 1] = p
        end
    end
    table.sort(out, function(a, b)
        return (toNumber(a.realmSeq) or 0) < (toNumber(b.realmSeq) or 0)
    end)
    return out
end

function PangMenProfile:unlockedJobs()
    local out = {}
    for _, j in ipairs(self.cfg.tables.job) do
        local id = idKey(j.id)
        if self.data.jobs[id] and jsTruthy(self.data.jobs[id].unlocked) then out[#out + 1] = j end
    end
    return out
end

function PangMenProfile:setCurrentJob(jobId)
    local id = idKey(jobId)
    if self.data.jobs[id] and jsTruthy(self.data.jobs[id].unlocked) then
        self.data.currentJob = id
        self:save()
        return { ok = true }
    end
    return { ok = false, reason = '尚未解锁该职业' }
end

function PangMenProfile:unlockJob(jobId)
    local j = self.cfg:job(jobId)
    local id = idKey(jobId)
    local st = self.data.jobs[id]
    if not j or not st then return { ok = false, reason = '职业不存在' } end
    if jsTruthy(st.unlocked) then return { ok = false, reason = '已拥有' } end
    if not jsTruthy(self.data.storyDone) then return { ok = false, reason = '先完成入门' } end
    local price = toNumber(j.unlockLingShi) or 0
    if self:lingShi() < price then
        return { ok = false, reason = string.format('灵石不足，还差 %s', formatNum(price - self:lingShi())) }
    end
    self:_setLingShi(self:lingShi() - price)
    st.unlocked = true
    self:save()
    return { ok = true }
end

-- ---- 关卡解锁与连破 ----
function PangMenProfile:canEnter(level, jobId)
    jobId = jobId or self.data.currentJob
    local id = idKey(jobId)
    if not jsTruthy(jobId) or not (self.data.jobs[id] and jsTruthy(self.data.jobs[id].unlocked)) then
        return { ok = false, reason = '尚未选择职业' }
    end
    if level.mode == '破境幻境' then
        local realm
        for _, r in ipairs(self.cfg.tables.realm) do
            if r.name == level.level then realm = r; break end
        end
        if not realm then return { ok = false, reason = '境界表缺少该境界' } end
        local cur = self:realmOf(jobId)
        if cur < realm.seq - 1 then
            local prev = self.cfg:realm(realm.seq - 1)
            return { ok = false, reason = '需先突破' .. ((prev and prev.name) or '前一境') }
        end
        if cur > realm.seq - 1 then return { ok = false, reason = '已突破此境' } end
        local chk = self:canBreakthrough(jobId)
        if not chk.ok then return chk end
        return { ok = true }
    end
    return { ok = true }
end

function PangMenProfile:chainBreak()
    return self.data.chainBreak
end

function PangMenProfile:enterBreak()
    self.data.chainBreak = (toNumber(self.data.chainBreak) or 0) + 1
    self:save()
    return self.data.chainBreak
end

function PangMenProfile:resetChain()
    if self.data.chainBreak ~= 0 then
        self.data.chainBreak = 0
        self:save()
    end
end

-- ---- 坊市暂存架与袋内记账 ----
function PangMenProfile:shopOwned(buildingId)
    local v = self.data.shop[idKey(buildingId)]
    if v == nil then return 0 end
    return v
end

function PangMenProfile:treasureOwned(id)
    local map = self.data.treasures
    local v = map and map[idKey(id)]
    if v == nil then return 0 end
    return v
end

function PangMenProfile:materialOwned(id)
    local map = self.data.materials
    local v = map and map[idKey(id)]
    if v == nil then return 0 end
    return v
end

function PangMenProfile:materialCountOfTier(tier)
    local n = 0
    for _, m in ipairs(self.cfg:materialsOfTier(toNumber(tier) or 0)) do
        n = n + self:materialOwned(m.id)
    end
    return n
end

function PangMenProfile:bagLevel()
    return math.max(1, round(toNumber(self.data.bagLevel) or 1))
end

function PangMenProfile:bagRows()
    return self.cfg:bagRows(self:bagLevel())
end

function PangMenProfile:bagCols()
    return self.cfg:bagCols()
end

function PangMenProfile:bagCells()
    return self:bagRows() * self:bagCols()
end

function PangMenProfile:bagUpgradeInfo()
    local up = self.cfg:bagUpgrade(self:bagLevel())
    if not up then return nil end
    local items = {}
    local count = 0
    local have = 0
    local allOk = true
    for _, p in ipairs(up.items or {}) do
        local item = self.cfg:item(p.id)
        local x = {
            id = p.id,
            n = p.n,
            have = self:materialOwned(p.id),
            name = (item and item.name) or tostring(p.id),
        }
        if x.have < x.n then allOk = false end
        count = count + x.n
        have = have + math.min(x.have, x.n)
        items[#items + 1] = x
    end
    return {
        tier = up.tier,
        count = count,
        have = have,
        items = items,
        ok = allOk,
        nextLevel = up.nextLevel,
        rows = self.cfg:bagRows(up.nextLevel),
        cells = self.cfg:bagCells(up.nextLevel),
    }
end

function PangMenProfile:upgradeBag()
    local up = self:bagUpgradeInfo()
    if not up then return { ok = false, reason = '储物袋已满级' } end
    if not up.ok then
        local lack = {}
        for _, x in ipairs(up.items) do
            if x.have < x.n then
                lack[#lack + 1] = string.format('%s 差 %s', x.name, formatNum(x.n - x.have))
            end
        end
        return {
            ok = false,
            reason = '升级材料不足：' .. table.concat(lack, '、'),
            lack = up.count - up.have,
        }
    end
    for _, x in ipairs(up.items) do
        local rest = x.have - x.n
        local key = idKey(x.id)
        if rest > 0 then self.data.materials[key] = rest else self.data.materials[key] = nil end
    end
    self.data.bagLevel = self:bagLevel() + 1
    self:save()
    return { ok = true, level = self.data.bagLevel }
end

function PangMenProfile:addToBag(kind, id, count)
    local map = bagMapOf(self.data, kind)
    if not map then return { ok = false, reason = '未知物品类型' } end
    local n = math.max(1, round(toNumber(count) or 1))
    local key = idKey(id)
    map[key] = math.max(0, round(toNumber(map[key]) or 0)) + n
    self:save()
    return { ok = true, count = map[key] }
end

function PangMenProfile:bagKindOf(itemId)
    local it = self.cfg:item(itemId)
    local t = ((it and it.itemType1) or '') .. ((it and it.itemType2) or '')
    if t:find('珍宝', 1, true) then return 'treasure' end
    if t:find('灵材', 1, true) then return 'material' end
    if t:find('建筑', 1, true) then return 'shop' end
    return nil
end

function PangMenProfile:rewardItemList(list)
    local out = {}
    for _, p in ipairs(list or {}) do
        local kind = self:bagKindOf(p.id)
        if kind then
            local id = toNumber(p.id) or 0
            local item = self.cfg:item(id)
            out[#out + 1] = {
                kind = kind,
                id = id,
                count = math.max(1, round(toNumber(p.n) or 1)),
                name = (item and item.name) or tostring(id),
                sellPrice = math.max(0, toNumber(self.cfg:sellPriceOf(kind, id)) or 0),
            }
        end
    end
    return out
end

function PangMenProfile:tempBagSlots()
    local raw = self.cfg:num('TempBagSlots', 3)
    return math.max(1, round(jsOr(toNumber(raw), 3)))
end

function PangMenProfile:tempBagList()
    local out = {}
    for _, e in ipairs(self.data.tempBag or {}) do
        out[#out + 1] = { kind = e.kind, id = e.id, count = e.count }
    end
    return out
end

function PangMenProfile:tempBagCountOf(kind, id)
    local n = 0
    for _, e in ipairs(self.data.tempBag or {}) do
        if e.kind == kind and sameId(e.id, id) then n = n + (toNumber(e.count) or 0) end
    end
    return n
end

function PangMenProfile:tempBagAdd(kind, id, count)
    local n = math.max(1, round(toNumber(count) or 1))
    local list = self.data.tempBag or {}
    self.data.tempBag = list
    local stackable = self.cfg:stackableOf(kind, toNumber(id))
    if jsTruthy(stackable) then
        local hit
        for _, x in ipairs(list) do
            if x.kind == kind and sameId(x.id, id) then hit = x; break end
        end
        if hit then
            hit.count = (toNumber(hit.count) or 0) + n
            self:save()
            return { ok = true, added = n, stacked = true, count = hit.count }
        end
        if #list >= self:tempBagSlots() then
            local slots = self:tempBagSlots()
            return {
                ok = false, added = 0, stacked = true, count = 0, full = true,
                reason = string.format('临时背包已满（%s/%s）', formatNum(slots), formatNum(slots)),
            }
        end
        list[#list + 1] = { kind = kind, id = toNumber(id) or 0, count = n }
        self:save()
        return { ok = true, added = n, stacked = false, count = n }
    end
    local added = 0
    while added < n and #list < self:tempBagSlots() do
        list[#list + 1] = { kind = kind, id = toNumber(id) or 0, count = 1 }
        added = added + 1
    end
    if added > 0 then self:save() end
    if added == 0 then
        local slots = self:tempBagSlots()
        return {
            ok = false, added = 0, stacked = false, count = 0, full = true,
            reason = string.format('临时背包已满（%s/%s）', formatNum(slots), formatNum(slots)),
        }
    end
    return { ok = true, added = added, stacked = false, count = added, full = added < n }
end

function PangMenProfile:tempBagTake(kind, id, count)
    local list = self.data.tempBag or {}
    local index
    for i, x in ipairs(list) do
        if x.kind == kind and sameId(x.id, id) then index = i; break end
    end
    if not index then return { ok = false, reason = '临时背包里没有这件东西' } end
    local n = math.min(list[index].count, math.max(1, round(toNumber(count) or 1)))
    list[index].count = list[index].count - n
    if list[index].count <= 0 then table.remove(list, index) end
    self:save()
    return { ok = true, left = self:tempBagCountOf(kind, id) }
end

function PangMenProfile:takeFromBag(kind, id, count)
    local map = bagMapOf(self.data, kind)
    if not map then return { ok = false, reason = '未知物品类型' } end
    local key = idKey(id)
    local cur = math.max(0, round(toNumber(map[key]) or 0))
    local n = math.min(cur, math.max(1, round(toNumber(count) or 1)))
    if n <= 0 then return { ok = false, reason = '储物袋里没有这件东西' } end
    if cur - n > 0 then
        map[key] = cur - n
    else
        map[key] = nil
        self.data.bagLayout[self:_slotKey(kind, id)] = nil
    end
    self:save()
    return { ok = true, left = cur - n }
end

function PangMenProfile:stagingSlots()
    local raw = self.cfg:num('MarketStagingSlots', 3)
    return math.max(1, round(jsOr(toNumber(raw), 3)))
end

function PangMenProfile:stagingList()
    local out = {}
    for _, e in ipairs(self.data.bagStaging or {}) do
        out[#out + 1] = { kind = e.kind, id = e.id, count = e.count }
    end
    return out
end

function PangMenProfile:stagingHas(kind, id)
    for _, e in ipairs(self.data.bagStaging or {}) do
        if e.kind == kind and sameId(e.id, id) then return true end
    end
    return false
end

function PangMenProfile:stagingFull()
    return #(self.data.bagStaging or {}) >= self:stagingSlots()
end

function PangMenProfile:stagingCountOf(kind, id)
    for _, e in ipairs(self.data.bagStaging or {}) do
        if e.kind == kind and sameId(e.id, id) then return e.count end
    end
    return 0
end

function PangMenProfile:stagingAdd(kind, id, count)
    if not self.data.bagStaging then self.data.bagStaging = {} end
    local key = toNumber(id) or 0
    local n = math.max(1, round(toNumber(count) or 1))
    for _, e in ipairs(self.data.bagStaging) do
        if e.kind == kind and e.id == key then
            e.count = e.count + n
            self:save()
            return { ok = true }
        end
    end
    if self:stagingFull() then
        return { ok = false, reason = '暂存架已满，先收进储物袋', full = true }
    end
    self.data.bagStaging[#self.data.bagStaging + 1] = { kind = kind, id = key, count = n }
    self:save()
    return { ok = true }
end

function PangMenProfile:stagingTake(kind, id, count)
    local list = self.data.bagStaging or {}
    local index
    for i, e in ipairs(list) do
        if e.kind == kind and sameId(e.id, id) then index = i; break end
    end
    if not index then return { ok = false, reason = '暂存架里没有这件东西' } end
    local n = math.min(list[index].count, math.max(1, round(toNumber(count) or 1)))
    list[index].count = list[index].count - n
    if list[index].count <= 0 then table.remove(list, index) end
    self:save()
    return { ok = true, count = n }
end

-- ---- 坊市购买 ----
function PangMenProfile:todayStr()
    return self._todayStr()
end

function PangMenProfile:rollMarketDay()
    local day = self:todayStr()
    local m = self.data.market
    if m.day ~= day then
        m.day = day
        m.freeUsed = 0
        m.dayItems = {}
    end
    local ad = self.data.adUsed
    if ad.day ~= day then
        ad.day = day
        ad.total = 0
        ad.items = {}
    end
    return day
end

function PangMenProfile:adUsedCount(kind, id)
    local ad = self.data.adUsed
    local items = ad and ad.items
    local v = items and items[kind .. ':' .. idKey(id)]
    return toNumber(v) or 0
end

function PangMenProfile:marketRow(kind, id)
    if kind == 'treasure' then return self.cfg:treasure(id) end
    if kind == 'material' then return self.cfg:material(id) end
    return self.cfg:shopOf(id)
end

function PangMenProfile:limitState(kind, id, row)
    local m = self.data.market
    local key = kind .. ':' .. idKey(id)
    local lpr = toNumber(row.limitPerRefresh) or 0
    local lpd = toNumber(row.limitPerDay) or 0
    local lpt = toNumber(row.limitTotal) or 0
    if lpr > 0 and (toNumber(m.refreshItems[key]) or 0) >= lpr then
        return { reach = true, reason = '本次刷新已售罄' }
    end
    if lpd > 0 and (toNumber(m.dayItems[key]) or 0) >= lpd then
        return { reach = true, reason = '今日已达限购' }
    end
    if lpt > 0 and (toNumber(m.totals[key]) or 0) >= lpt then
        return { reach = true, reason = '已达总限购' }
    end
    return { reach = false }
end

function PangMenProfile:canBuyItem(kind, id, mode)
    mode = mode or 'lingShi'
    local row = self:marketRow(kind, id)
    if not row then return { ok = false, reason = '坊市未上架' } end
    local unlockRealm = toNumber(row.unlockRealm) or 0
    if self:maxRealm() < unlockRealm then
        local rr = self.cfg:realm(unlockRealm)
        return { ok = false, reason = '需达到' .. ((rr and rr.name) or '更高境界') }
    end
    local lim = self:limitState(kind, id, row)
    if lim.reach then return { ok = false, reason = lim.reason } end
    if self:stagingFull() and not self:stagingHas(kind, id) then
        return { ok = false, reason = '暂存架已满，先收进储物袋', full = true }
    end
    if mode == 'ad' then
        if not jsTruthy(row.adAllowed) then return { ok = false, reason = '该商品不支持看广告' } end
        local cap = toNumber(row.adLimitPerDay) or 0
        if cap > 0 and self:adUsedCount(kind, id) >= cap then
            return { ok = false, reason = '今日广告次数已用完' }
        end
    else
        if row.currencyType == 'ad' then return { ok = false, reason = '该商品只能看广告购买' } end
        local price = toNumber(row.lingShiPrice) or 0
        if self:lingShi() < price then
            local lack = price - self:lingShi()
            return { ok = false, reason = '灵石不足，还差 ' .. formatNum(lack), lack = lack }
        end
    end
    return { ok = true, row = row }
end

function PangMenProfile:limitRemaining(kind, id, row)
    local m = self.data.market
    local key = kind .. ':' .. idKey(id)
    local left = math.huge
    local lpr = toNumber(row.limitPerRefresh) or 0
    local lpd = toNumber(row.limitPerDay) or 0
    local lpt = toNumber(row.limitTotal) or 0
    if lpr > 0 then left = math.min(left, lpr - (toNumber(m.refreshItems[key]) or 0)) end
    if lpd > 0 then left = math.min(left, lpd - (toNumber(m.dayItems[key]) or 0)) end
    if lpt > 0 then left = math.min(left, lpt - (toNumber(m.totals[key]) or 0)) end
    return math.max(0, left)
end

function PangMenProfile:maxBuyCount(kind, id, mode)
    mode = mode or 'lingShi'
    self:rollMarketDay()
    local row = self:marketRow(kind, id)
    if not row then return 0 end
    if self:maxRealm() < (toNumber(row.unlockRealm) or 0) then return 0 end
    if mode == 'ad' then
        if not jsTruthy(row.adAllowed) then return 0 end
        local cap = toNumber(row.adLimitPerDay) or 0
        if cap > 0 and self:adUsedCount(kind, id) >= cap then return 0 end
        return 1
    end
    if row.currencyType == 'ad' then return 0 end
    if self:stagingFull() and not self:stagingHas(kind, id) then return 0 end
    local max = self:limitRemaining(kind, id, row)
    local price = toNumber(row.lingShiPrice) or 0
    if price > 0 then max = math.min(max, math.floor(self:lingShi() / price)) end
    if not isFiniteNumber(max) then max = 999 end
    return math.max(0, math.floor(max))
end

function PangMenProfile:buyItem(kind, id, mode, count)
    mode = mode or 'lingShi'
    self:rollMarketDay()
    local n = math.max(1, math.floor(toNumber(count) or 1))
    local max = self:maxBuyCount(kind, id, mode)
    if max <= 0 then return self:canBuyItem(kind, id, mode) end
    if n > max then return { ok = false, reason = '最多只能买 ' .. formatNum(max) .. ' 件' } end
    local row = self:marketRow(kind, id)
    local key = kind .. ':' .. idKey(id)
    if mode == 'ad' then
        self.data.adUsed.items[key] = self:adUsedCount(kind, id) + 1
        self.data.adUsed.total = (toNumber(self.data.adUsed.total) or 0) + 1
    else
        self:_setLingShi(self:lingShi() - (toNumber(row.lingShiPrice) or 0) * n)
    end
    local put = self:stagingAdd(kind, id, n)
    if not put.ok then return put end
    local m = self.data.market
    m.refreshItems[key] = (toNumber(m.refreshItems[key]) or 0) + n
    m.dayItems[key] = (toNumber(m.dayItems[key]) or 0) + n
    m.totals[key] = (toNumber(m.totals[key]) or 0) + n
    self.data.chainBreak = 0
    self:save()
    return { ok = true, count = n }
end

function PangMenProfile:canBuy(buildingId) return self:canBuyItem('shop', buildingId, 'lingShi') end
function PangMenProfile:buy(buildingId) return self:buyItem('shop', buildingId, 'lingShi') end
function PangMenProfile:canBuyMaterial(id) return self:canBuyItem('material', id, 'lingShi') end
function PangMenProfile:buyMaterial(id) return self:buyItem('material', id, 'lingShi') end

function PangMenProfile:bagStock()
    return copyTable(self.data.shop)
end

-- ---- 坊市刷新 ----
function PangMenProfile:marketTick()
    self:rollMarketDay()
    local hours = math.max(1, jsOr(toNumber(self.cfg:num('MarketAutoRefreshHours', 6)), 6))
    local cap = math.max(1, round(jsOr(toNumber(self.cfg:num('MarketAutoRefreshStack', 3)), 3)))
    local period = hours * 3600 * 1000
    local m = self.data.market
    local nextAt = toNumber(m.nextAt) or 0
    if not (nextAt > 0) then
        m.nextAt = self:_now() + period
        self:save(true)
        return
    end
    local guard = 0
    while self:_now() >= m.nextAt and guard < 64 do
        m.stack = math.min(cap, (toNumber(m.stack) or 0) + 1)
        m.nextAt = m.nextAt + period
        m.refreshItems = {}
        m.shelf = {}
        m.roll = (toNumber(m.roll) or 0) + 1
        guard = guard + 1
    end
    self:save(true)
end

function PangMenProfile:marketRefresh(manual)
    self:rollMarketDay()
    local m = self.data.market
    if jsTruthy(manual) then
        local free = math.max(0, round(jsOr(toNumber(self.cfg:num('MarketFreeRefreshPerDay', 2)), 2)))
        local cost = math.max(0, round(jsOr(toNumber(self.cfg:num('MarketRefreshLingShi', 50)), 50)))
        local used = toNumber(m.freeUsed) or 0
        if used < free then
            m.freeUsed = used + 1
        else
            if self:lingShi() < cost then
                return { ok = false, reason = '灵石不足：刷新要 ' .. formatNum(cost) .. ' 灵石' }
            end
            self:_setLingShi(self:lingShi() - cost)
        end
    end
    m.refreshItems = {}
    m.shelf = {}
    m.roll = (toNumber(m.roll) or 0) + 1
    local hours = math.max(1, jsOr(toNumber(self.cfg:num('MarketAutoRefreshHours', 6)), 6))
    m.nextAt = self:_now() + hours * 3600 * 1000
    self:save()
    return { ok = true }
end

function PangMenProfile:shelfKey(tab)
    local roll = math.max(0, round(toNumber(self.data.market and self.data.market.roll) or 0))
    return idKey(tab) .. ':' .. idKey(roll)
end

function PangMenProfile:shelfDefaultStock(kind)
    local raw
    if kind == 'material' then
        raw = self.cfg:num('MarketStockMaterial', 99)
    else
        raw = self.cfg:num('MarketStockOther', 5)
    end
    return math.max(1, round(toNumber(raw) or 0))
end

function PangMenProfile:shelfLimitOf(it)
    local row = (it and it.row) or it
    local out = {}
    for _, k in ipairs({ 'limitPerRefresh', 'limitPerDay', 'limitWeek', 'limitMonth', 'limitTotal' }) do
        local n = toNumber(row and row[k]) or 0
        if n > 0 then out[#out + 1] = n end
    end
    if #out == 0 then return 0 end
    local min = out[1]
    for i = 2, #out do if out[i] < min then min = out[i] end end
    return min
end

function PangMenProfile:shelfEnsure(tab, items)
    local m = self.data.market
    if type(m.shelf) ~= 'table' then m.shelf = {} end
    local key = self:shelfKey(tab)
    local list = isArray(items) and items or {}
    local shelf = m.shelf[key]
    if not isArray(shelf) or #shelf ~= #list then
        local counts = {}
        local remaining = {}
        for _, it in ipairs(list) do
            local itemKey = it.kind .. ':' .. idKey(it.id)
            counts[itemKey] = (counts[itemKey] or 0) + 1
            if remaining[itemKey] == nil then
                local limit = self:shelfLimitOf(it)
                remaining[itemKey] = limit > 0 and limit or math.huge
            end
        end
        shelf = {}
        for i, it in ipairs(list) do
            local itemKey = it.kind .. ':' .. idKey(it.id)
            local total = remaining[itemKey]
            local stock
            if total == math.huge then
                stock = self:shelfDefaultStock(it.kind)
            else
                local slotsLeft = counts[itemKey] or 1
                stock = math.ceil(total / slotsLeft)
                remaining[itemKey] = math.max(0, total - stock)
                counts[itemKey] = math.max(0, slotsLeft - 1)
            end
            shelf[i] = { kind = it.kind, id = toNumber(it.id) or 0, stock = stock }
        end
        m.shelf[key] = shelf
        self:save(true)
    end
    local out = {}
    for i, it in ipairs(list) do
        local s = shelf[i]
        local stock = math.max(0, math.floor(toNumber(s and s.stock) or 0))
        if s and stock > 0 then
            local e = copyTable(it)
            e.shelfKey = key
            e.shelfSlot = i - 1
            e.stock = stock
            out[#out + 1] = e
        end
    end
    return out
end

function PangMenProfile:shelfStockOf(key, slot)
    local shelf = self.data.market and self.data.market.shelf and self.data.market.shelf[key]
    local idx = toNumber(slot)
    local s = (isArray(shelf) and idx ~= nil) and shelf[idx + 1] or nil
    return math.max(0, math.floor(toNumber(s and s.stock) or 0))
end

function PangMenProfile:shelfTake(key, slot, count)
    local shelf = self.data.market and self.data.market.shelf and self.data.market.shelf[key]
    local idx = toNumber(slot)
    local s = (isArray(shelf) and idx ~= nil) and shelf[idx + 1] or nil
    if not s then return { ok = false, reason = '货架商品已刷新' } end
    local n = math.max(1, math.floor(toNumber(count) or 1))
    local cur = math.max(0, math.floor(toNumber(s.stock) or 0))
    if cur < n then return { ok = false, reason = '货架只剩 ' .. formatNum(cur) .. ' 件' } end
    s.stock = cur - n
    self:save()
    return { ok = true, stock = s.stock }
end

function PangMenProfile:buyShelfItem(key, slot, mode, count)
    local shelf = self.data.market and self.data.market.shelf and self.data.market.shelf[key]
    local idx = toNumber(slot)
    local s = (isArray(shelf) and idx ~= nil) and shelf[idx + 1] or nil
    if not s then return { ok = false, reason = '货架商品已刷新' } end
    local n = math.max(1, math.floor(toNumber(count) or 1))
    local cur = math.max(0, math.floor(toNumber(s.stock) or 0))
    if cur <= 0 then return { ok = false, reason = '已售罄' } end
    if n > cur then return { ok = false, reason = '货架只剩 ' .. formatNum(cur) .. ' 件' } end
    s.stock = cur - n
    local res = self:buyItem(s.kind, s.id, mode, n)
    if not res.ok then s.stock = cur end
    return res
end

function PangMenProfile:canBuyTreasure(id) return self:canBuyItem('treasure', id, 'lingShi') end
function PangMenProfile:buyTreasure(id) return self:buyItem('treasure', id, 'lingShi') end

-- ---- 售卖 / 摆放 / 合成 ----
function PangMenProfile:applySale(kind, id, qty, price)
    local map = bagMapOf(self.data, kind)
    local key = idKey(id)
    local cur = math.max(0, math.floor(toNumber(map and map[key]) or 0))
    local n = toNumber(qty)
    if not map or n == nil or not isFiniteNumber(n) then
        return { ok = false, reason = '售卖数量无效' }
    end
    n = math.floor(n)
    if n < 1 or n > cur then return { ok = false, reason = '售卖数量无效' } end
    local unit = math.max(0, math.floor(toNumber(price) or 0))
    local gained = n * unit
    if cur - n > 0 then
        map[key] = cur - n
    else
        map[key] = nil
        self.data.bagLayout[self:_slotKey(kind, id)] = nil
    end
    self:_setLingShi(self:lingShi() + gained)
    self.data.chainBreak = 0
    self:save()
    return { ok = true, gained = gained, left = map[key] or 0, discarded = unit == 0 }
end

function PangMenProfile:bagCountOf(kind, id)
    if kind == 'currency' then return self:lingShi() end
    local map = bagMapOf(self.data, kind)
    if not map then return 0 end
    return math.max(0, round(toNumber(map[idKey(id)]) or 0))
end

function PangMenProfile:_slotKey(kind, id)
    if kind == 'currency' then return kind .. ':' .. tostring(id) end
    return kind .. ':' .. idKey(id)
end

function PangMenProfile:_normSlot(s, fallbackN)
    if fallbackN == nil then fallbackN = 1 end
    local out = {
        x = nil,
        y = nil,
        rot = 0,
        n = math.max(1, round(jsOr(toNumber(s and s.n), fallbackN))),
    }
    if type(s) == 'table' and s.x ~= nil and s.y ~= nil then
        local x = toNumber(s.x)
        local y = toNumber(s.y)
        if isFiniteNumber(x) and isFiniteNumber(y) then
            out.x = math.max(0, round(x))
            out.y = math.max(0, round(y))
        end
    end
    out.rot = ((round(jsOr(toNumber(s and s.rot), 0)) % 4) + 4) % 4
    return out
end

function PangMenProfile:bagSlotsOf(kind, id)
    local raw = self.data.bagLayout[self:_slotKey(kind, id)]
    if not raw then return {} end
    if isArray(raw) then
        local out = {}
        for _, s in ipairs(raw) do out[#out + 1] = self:_normSlot(s) end
        return out
    end
    return { self:_normSlot(raw, math.max(1, self:bagCountOf(kind, id))) }
end

function PangMenProfile:setBagSlots(kind, id, slots)
    if type(self.data.bagLayout) ~= 'table' then self.data.bagLayout = {} end
    local key = self:_slotKey(kind, id)
    local clean = {}
    for _, s in ipairs(slots or {}) do
        local norm = self:_normSlot(s)
        if norm.n > 0 then clean[#clean + 1] = norm end
    end
    if #clean == 0 then self.data.bagLayout[key] = nil else self.data.bagLayout[key] = clean end
end

function PangMenProfile:bagPosOf(kind, id)
    for _, s in ipairs(self:bagSlotsOf(kind, id)) do
        if s.x ~= nil and s.y ~= nil then return { x = s.x, y = s.y, rot = s.rot } end
    end
    return nil
end

function PangMenProfile:setBagPos(kind, id, pos)
    local slots = self:bagSlotsOf(kind, id)
    if not pos then
        if #slots > 0 then
            table.remove(slots, 1)
            self:setBagSlots(kind, id, slots)
        end
    elseif #slots > 0 then
        slots[1].x = math.max(0, round(toNumber(pos.x) or 0))
        slots[1].y = math.max(0, round(toNumber(pos.y) or 0))
        slots[1].rot = ((round(toNumber(pos.rot) or 0) % 4) + 4) % 4
        self:setBagSlots(kind, id, slots)
    else
        self:setBagSlots(kind, id, { { x = pos.x, y = pos.y, rot = pos.rot or 0, n = 1 } })
    end
    self:save(true)
end

function PangMenProfile:canMergeItem(kind, id)
    local row = self:marketRow(kind, id)
    if not row then return { ok = false, reason = '物品不在配置表中' } end
    local recipe = self.cfg:mergeRecipeOf(id)
    if not recipe or not jsTruthy(recipe.toId) then return { ok = false, reason = '该物品没有合成配方' } end
    local target = toNumber(recipe.toId) or 0
    local need = math.max(2, round(toNumber(recipe.fromCount) or 2))
    local owned
    if kind == 'treasure' then owned = self:treasureOwned(id)
    elseif kind == 'material' then owned = self:materialOwned(id)
    else owned = self:shopOwned(id) end
    if owned < need then
        return { ok = false, reason = string.format('需要 %s 个相同物品，袋里只有 %s 个', formatNum(need), formatNum(owned)) }
    end
    local cost = math.max(0, round(toNumber(recipe.costLingShi) or 0))
    if self:lingShi() < cost then
        return { ok = false, reason = '灵石不足，还差 ' .. formatNum(cost - self:lingShi()) }
    end
    local targetRow = self:marketRow(kind, target)
    if not targetRow then return { ok = false, reason = '合成产物未配置' } end
    return { ok = true, need = need, target = target, cost = cost, targetRow = targetRow }
end

function PangMenProfile:mergeItem(kind, id)
    local chk = self:canMergeItem(kind, id)
    if not chk.ok then return chk end
    local take = self:takeFromBag(kind, id, chk.need)
    if not take.ok then return take end
    if chk.cost > 0 then self:_setLingShi(self:lingShi() - chk.cost) end
    self:addToBag(kind, chk.target, 1)
    self:save()
    return { ok = true, target = chk.target, need = chk.need, cost = chk.cost }
end

-- ---- 图鉴 ----
function PangMenProfile:seeMonster(monsterId, levelId)
    local id = toNumber(monsterId) or 0
    local key = idKey(id)
    local rec = self.data.monsters[key]
    local first = not rec
    if not rec then
        rec = { first = self:_now(), levels = {} }
        self.data.monsters[key] = rec
    end
    if jsTruthy(levelId) then
        local found = false
        for _, v in ipairs(rec.levels or {}) do
            if v == levelId then found = true; break end
        end
        if not found then
            rec.levels = rec.levels or {}
            rec.levels[#rec.levels + 1] = levelId
        end
    end
    if first then self:save() end
    return first
end

function PangMenProfile:seenMonsterIds()
    local out = {}
    for k in pairs(self.data.monsters) do
        local n = toNumber(k)
        if n ~= nil then out[#out + 1] = n end
    end
    table.sort(out)
    return out
end

function PangMenProfile:unlockPart(jobId, realmSeq, levelId)
    local key = idKey(jobId) .. ':' .. idKey(realmSeq)
    if jsTruthy(self.data.parts[key]) then return false end
    self.data.parts[key] = { time = self:_now(), levelId = levelId }
    self:save()
    return true
end

function PangMenProfile:hasPart(jobId, realmSeq)
    return jsTruthy(self.data.parts[idKey(jobId) .. ':' .. idKey(realmSeq)])
end

-- ---- 挂机 ----
function PangMenProfile:idleRates()
    local lingPer5m = 0
    local daoPer5m = 0
    for jobId, st in pairs(self.data.jobs) do
        if type(st) == 'table' and jsTruthy(st.unlocked) then
            local j = self.cfg:job(jobId)
            if j then
                lingPer5m = lingPer5m + (toNumber(j.idleLingShiPer5m) or 0)
                daoPer5m = daoPer5m + (toNumber(j.idleDaoXingPer5m) or 0)
            end
        end
    end
    return { lingPer5m = lingPer5m, daoPer5m = daoPer5m }
end

function PangMenProfile:idleAffordablePeriods()
    local lingPer5m = self:idleRates().lingPer5m
    if lingPer5m <= 0 then return 0 end
    return math.floor(self:lingShi() / lingPer5m)
end

function PangMenProfile:clearIdle()
    self.data.idleMode = ''
    self.data.idlePlanPeriods = 0
    self.data.idleStartAt = 0
end

function PangMenProfile:startIdle(mode, minutes)
    mode = mode or 'fixed'
    minutes = minutes or 0
    local rates = self:idleRates()
    if rates.daoPer5m <= 0 then return { ok = false, reason = '当前没有可产出的已解锁职业' } end
    if rates.lingPer5m <= 0 then return { ok = false, reason = '当前挂机不消耗灵石' } end
    if (toNumber(self.data.idlePlanPeriods) or 0) > 0 then
        return { ok = false, reason = '已有挂机任务在进行，请先领取或取消' }
    end
    local cap = self:daoXingCap()
    if cap <= 0 then return { ok = false, reason = '已至最高境，道行不再积累' } end
    if self:daoXing() >= cap then return { ok = false, reason = '道行已满，先突破境界再来枯坐' } end
    local affordable = self:idleAffordablePeriods()
    if affordable <= 0 then
        local lack = math.max(0, rates.lingPer5m - self:lingShi())
        return {
            ok = false,
            lack = lack,
            reason = string.format(
                '灵石不足：挂满一轮需 %s 灵石，现有 %s，还差 %s',
                formatNum(rates.lingPer5m), formatNum(self:lingShi()), formatNum(lack)
            ),
        }
    end
    local periods
    local capped = false
    local requestedPeriods = 0
    if mode == 'untilEmpty' then
        periods = affordable
    else
        requestedPeriods = math.max(1, math.floor((toNumber(minutes) or 0) / 5))
        periods = math.min(requestedPeriods, affordable)
        capped = periods < requestedPeriods
    end
    self.data.idleMode = mode == 'untilEmpty' and 'untilEmpty' or 'fixed'
    self.data.idlePlanPeriods = periods
    self.data.idleStartAt = self:_now()
    self:save()
    return {
        ok = true,
        mode = self.data.idleMode,
        periods = periods,
        minutes = periods * 5,
        cost = periods * rates.lingPer5m,
        daoGain = periods * rates.daoPer5m,
        affordable = affordable,
        capped = capped,
        requestedPeriods = requestedPeriods,
    }
end

function PangMenProfile:cancelIdle()
    if not jsTruthy(self.data.idlePlanPeriods) then
        return { ok = false, reason = '当前没有挂机任务' }
    end
    self:clearIdle()
    self:save()
    return { ok = true }
end

function PangMenProfile:idleStatus()
    local rates = self:idleRates()
    local now = self:_now()
    local running = (toNumber(self.data.idlePlanPeriods) or 0) > 0
    local startAt = self.data.idleStartAt
    if not jsTruthy(startAt) then startAt = now end
    local passedSec = running and math.max(0, (now - startAt) / 1000) or 0
    local passedPeriods = math.floor(passedSec / 300)
    local planPeriods = running and (toNumber(self.data.idlePlanPeriods) or 0) or 0
    local affordable = self:idleAffordablePeriods()
    local cap = self:daoXingCap()
    local remainExp = math.max(0, cap - self:daoXing())
    local capPeriods = rates.daoPer5m > 0 and math.ceil(remainExp / rates.daoPer5m) or 0
    local claimable = math.min(passedPeriods, planPeriods, affordable, capPeriods)
    local cost = claimable * rates.lingPer5m
    local daoGain = math.min(claimable * rates.daoPer5m, remainExp)
    return {
        running = running,
        mode = self.data.idleMode,
        rates = rates,
        passedSec = passedSec,
        passedPeriods = passedPeriods,
        planPeriods = planPeriods,
        planSec = planPeriods * 300,
        remainSec = math.max(0, planPeriods * 300 - passedSec),
        claimable = claimable,
        lingCost = cost,
        daoGain = daoGain,
        affordable = affordable,
        remainExp = remainExp,
        cap = cap,
        daoFull = cap <= 0 or remainExp <= 0,
        broke = running and passedPeriods > affordable,
    }
end

function PangMenProfile:claimIdle()
    local st = self:idleStatus()
    if not st.running then return { ok = false, reason = '尚未开始挂机' } end
    if st.daoFull then
        self:clearIdle()
        self:save()
        return { ok = false, stopped = true, reason = '道行已满，挂机已停止' }
    end
    if st.claimable <= 0 then
        if st.affordable <= 0 then
            self:clearIdle()
            self:save()
            return { ok = false, stopped = true, reason = '灵石已耗尽，挂机已停止' }
        end
        return { ok = false, reason = '未满 5 分钟，暂无可领收益' }
    end
    if self:lingShi() < st.lingCost then
        local lack = st.lingCost - self:lingShi()
        self:clearIdle()
        self:save()
        return {
            ok = false, stopped = true, lack = lack,
            reason = '灵石不足（还差 ' .. formatNum(lack) .. '），挂机已停止',
        }
    end
    self:_setLingShi(self:lingShi() - st.lingCost)
    local daoGained = self:_gainDaoXing(st.daoGain)
    self.data.idleStartAt = (toNumber(self.data.idleStartAt) or 0) + st.claimable * 300000
    self.data.chainBreak = 0
    local cap = self:daoXingCap()
    local fullNow = cap > 0 and self:daoXing() >= cap
    local planLeft = math.max(0, st.planPeriods - st.claimable)
    local leftover = self:idleAffordablePeriods()
    local remainPeriods = math.min(planLeft, leftover)
    local done = false
    local stopped = false
    local reason = ''
    if fullNow then
        self:clearIdle()
        stopped = true
        reason = '道行已满，挂机已停止'
    elseif remainPeriods <= 0 then
        self:clearIdle()
        done = planLeft <= 0
        stopped = planLeft > 0
        reason = stopped and '灵石已不足以继续挂机，任务已停止' or ''
    else
        self.data.idlePlanPeriods = remainPeriods
    end
    self:save()
    return {
        ok = true,
        periods = st.claimable,
        lingSpent = st.lingCost,
        daoGained = daoGained,
        daoWasted = math.max(0, st.daoGain - daoGained),
        remainPeriods = self.data.idlePlanPeriods,
        done = done,
        stopped = stopped,
        reason = reason,
    }
end

-- ---- 引导与设置 ----
function PangMenProfile:guideOn()
    return self.data.guideOn ~= false
end

function PangMenProfile:setGuideOn(on)
    self.data.guideOn = jsTruthy(on)
    self:save()
end

function PangMenProfile:settings()
    return self.data.settings
end

function PangMenProfile:quality()
    return self.data.settings.quality
end

function PangMenProfile:lowQuality()
    return self.data.settings.quality == 'low'
end

function PangMenProfile:updateSettings(patch, opts)
    opts = opts or {}
    local merged = copyTable(self.data.settings or {})
    for k, v in pairs(patch or {}) do merged[k] = v end
    self.data.settings = normalizeSettings(merged)
    self:save(jsTruthy(opts.silent))
    return self.data.settings
end

function PangMenProfile:tutorialDone(key)
    return jsTruthy(self.data.tutorial[key])
end

function PangMenProfile:markTutorial(key)
    if jsTruthy(self.data.tutorial[key]) then return end
    self.data.tutorial[key] = true
    self:save()
end

-- ---- 结算 ----
function PangMenProfile:applyWin(level, jobId)
    jobId = jobId or self.data.currentJob
    local id = idKey(jobId)
    local st = self.data.jobs[id]
    local lingShi = toNumber(level.winRewardLingShi) or 0
    local daoXingWanted = toNumber(level.winRewardDaoXing) or 0
    self:_setLingShi(self:lingShi() + lingShi)
    local daoXing = self:_gainDaoXing(daoXingWanted)
    self.data.stats.wins = (toNumber(self.data.stats.wins) or 0) + 1
    local loot = self:rewardItemList(level.winRewardItemList)
    if not st or not jsTruthy(st.unlocked) then
        self:save()
        return {
            jobId = jobId,
            realmBefore = 0,
            realmAfter = 0,
            newParts = {},
            lingShi = lingShi,
            daoXing = daoXing,
            daoXingWanted = daoXingWanted,
            items = level.winRewardItems,
            loot = loot,
        }
    end
    local before = st.realm
    local newParts = {}
    local gainedRealm
    if level.mode == '破境幻境' then
        gainedRealm = math.max(1, toNumber(level.winRewardLevel) or 0)
    else
        gainedRealm = toNumber(level.winRewardLevel) or 0
    end
    for _ = 1, gainedRealm do
        local res = self:doBreakthrough(jobId, level.id)
        if not res.ok then break end
        newParts[#newParts + 1] = res.realm
    end
    self:save()
    return {
        jobId = jobId,
        realmBefore = before,
        realmAfter = st.realm,
        newParts = newParts,
        lingShi = lingShi,
        daoXing = daoXing,
        daoXingWanted = daoXingWanted,
        items = level.winRewardItems,
        loot = loot,
    }
end

function PangMenProfile:applyLose(level)
    local lingShi = toNumber(level.loseRewardLingShi) or 0
    local daoXingWanted = toNumber(level.loseRewardDaoXing) or 0
    self:_setLingShi(self:lingShi() + lingShi)
    local daoXing = self:_gainDaoXing(daoXingWanted)
    self.data.stats.losses = (toNumber(self.data.stats.losses) or 0) + 1
    local loot = self:rewardItemList(level.loseRewardItemList)
    self:save()
    return {
        lingShi = lingShi,
        daoXing = daoXing,
        daoXingWanted = daoXingWanted,
        items = level.loseRewardItems,
        loot = loot,
    }
end

PangMenProfile.LING_KEY = LING_KEY
PangMenProfile.KEY = KEY
PangMenProfile.defaultData = defaultData
PangMenProfile.defaultSettings = defaultSettings
PangMenProfile.normalizeSettings = normalizeSettings

return PangMenProfile
