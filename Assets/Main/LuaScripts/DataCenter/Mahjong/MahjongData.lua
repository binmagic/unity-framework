--[[
-- 麻将数据管理（全 Lua 化阶段：替代 C# 的 14 个 Holder ScriptableObject）
-- 存档走 CS.UnityEngine.PlayerPrefs，key 与原 C# 完全一致，兼容旧存档：
--   mk_fullname / mk_gamelevel / mk_score / mk_match_coins / mk_fbcoins
--   mk_mahjong_hints / mk_mahjong_shuffle / mk_theme / mk_avatar / free_highlight
--   mk_score_list / mk_mahjong_stars（星级，1-based 关卡号，逗号分隔）
-- 范式：BaseClass 单例 + 懒加载（与 DataCenter Manager 一致），用冒号方法风格
-- 初始值与得分公式来自 mahjong_config 配表（经 DataCenter.Mahjong.MahjongConfig 读取），
-- 配表缺失时回退到代码内默认值，行为与配表化之前一致。
--]]
local BaseClass = BaseClass
local PP = CS.UnityEngine.PlayerPrefs
local Config = require "DataCenter.Mahjong.MahjongConfig"

local MahjongData = BaseClass("MahjongData")

local function __init(self)
    self.loaded = false
    self:Load()
end

-- 读取全部存档
function MahjongData:Load()
    self.loaded = true
    self.fullName = PP.GetString("mk_fullname", "Good Player")
    self.topPassedLevel = PP.GetInt("mk_gamelevel", -1)
    self.currentLevel = 0
    self.coins = PP.GetInt("mk_match_coins", Config.GetNumber("init_coins", 500))
    self.fbCoins = PP.GetInt("mk_fbcoins", 0)
    self.hints = PP.GetInt("mk_mahjong_hints", Config.GetNumber("init_hints", 5))
    self.shuffles = PP.GetInt("mk_mahjong_shuffle", Config.GetNumber("init_shuffles", 5))
    self.themeIndex = PP.GetInt("mk_theme", 0)
    self.avatarIndex = PP.GetInt("mk_avatar", 0)
    self.freeHighlight = PP.GetInt("free_highlight", 0) == 1
    self.score = 0
    self.averageScore = 0
    self.combo = 0
    self.levelScores = self:LoadScores()
    self.stars = self:LoadStars()
    self.gmModeSwitch = nil   -- GM 开关的运行时临时覆盖，不落存档
end

function MahjongData:LoadScores()
    local raw = PP.GetString("mk_score_list", "")
    if raw == "" then return {} end
    local list = {}
    for v in string.gmatch(raw, "([^,]+)") do
        local n = tonumber(v)
        if n then list[#list + 1] = n end
    end
    return list
end

function MahjongData:SaveScores()
    local parts = {}
    for i = 1, #self.levelScores do
        parts[i] = tostring(self.levelScores[i])
    end
    PP.SetString("mk_score_list", table.concat(parts, ","))
    PP.Save()
end

-- 星级存档（独立于 mk_score_list，索引 = 1-based 关卡号，取历史最高值）
function MahjongData:LoadStars()
    local raw = PP.GetString("mk_mahjong_stars", "")
    if raw == "" then return {} end
    local list = {}
    for v in string.gmatch(raw, "([^,]+)") do
        local n = tonumber(v)
        if n then list[#list + 1] = math.floor(n) end
    end
    return list
end

function MahjongData:SaveStars()
    local parts = {}
    for i = 1, #self.stars do
        parts[i] = tostring(self.stars[i])
    end
    PP.SetString("mk_mahjong_stars", table.concat(parts, ","))
    PP.Save()
end

--- 读取某关历史最高星级（level 为 1-based，未记录返回 0）
function MahjongData:GetStars(level)
    local n = tonumber(level)
    if not n or n < 1 then return 0 end
    return self.stars[n] or 0
end

--- 记录某关星级（取历史最高值，0..3；仅通关时由 MahjongGame:OnWin 调用）
function MahjongData:SaveStar(level, stars)
    local n = tonumber(level)
    if not n or n < 1 then return 0 end
    stars = math.floor(tonumber(stars) or 0)
    if stars < 0 then stars = 0 elseif stars > 3 then stars = 3 end
    local old = self.stars[n] or 0
    if stars > old then
        self.stars[n] = stars
        self:SaveStars()
    end
    return self.stars[n]
end

-- 玩家名
function MahjongData:SetFullName(name)
    if not name or name == "" then name = self.fullName end
    if self.fullName ~= name then
        self.fullName = name
        PP.SetString("mk_fullname", name)
        PP.Save()
    end
end
function MahjongData:GetFullName() return self.fullName end

-- 关卡
function MahjongData:GetTopPassedLevel() return self.topPassedLevel end
function MahjongData:SetCurrentLevel(level) self.currentLevel = level end
function MahjongData:GetCurrentLevel() return self.currentLevel end
function MahjongData:PassLevel()
    if self.currentLevel > self.topPassedLevel then
        self.topPassedLevel = self.currentLevel
    end
    PP.SetInt("mk_gamelevel", self.topPassedLevel)
    PP.Save()
end

--- Debug 重制关卡进度：直接写入 0-based 已通关索引并同步存档
--- 传入 level - 2 可使 GetStartLevel() 返回 level（通关该关后自动进入 level + 1）
function MahjongData:SetTopPassedLevel(level)
    self.topPassedLevel = level
    PP.SetInt("mk_gamelevel", self.topPassedLevel)
    PP.Save()
end

-- 分数：ROUND_HALF_UP(base × multiplier(combo_level) + flat_bonus(combo_level))，单对上限 max
-- combo 为 0-based 内部计数，combo_level = combo + 1（1-based，用于倍率查档）
-- 倍率档：1 连 ×1.0 / 2 连 ×match_combo_mult_2（1.5）/ 3 连起 ×match_combo_mult_cap（2.0，封顶）
-- 固定加分：从 match_combo_flat_from（4）连起，每多一连 +match_score_combo_step（40）
local MAX_MULTIPLIER = 2.0

local function GetComboMultiplier(level)
    local cap = Config.GetNumber("match_combo_mult_cap", MAX_MULTIPLIER)
    assert(cap <= MAX_MULTIPLIER, "[MahjongData] match_combo_mult_cap 不得超过 2.0")
    local mult = 1.0
    if level >= 3 then
        mult = cap
    elseif level == 2 then
        mult = Config.GetNumber("match_combo_mult_2", 1.5)
    end
    assert(mult <= cap, "[MahjongData] combo multiplier 不得超过 match_combo_mult_cap")
    return mult
end

local function CalcMatchScore(combo)
    local level = combo + 1
    local base = Config.GetNumber("match_score_base", 240)
    local step = Config.GetNumber("match_score_combo_step", 40)
    local max = Config.GetNumber("match_score_max", 600)
    local flatFrom = Config.GetNumber("match_combo_flat_from", 4)
    local flat = 0
    if level >= flatFrom then
        flat = step * (level - flatFrom + 1)
    end
    local s = math.floor(base * GetComboMultiplier(level) + flat + 0.5)
    if s > max then s = max end
    return s
end

function MahjongData:SetScore(v) self.score = v end
function MahjongData:GetScore() return self.score end
function MahjongData:AddScore(v) self.score = self.score + v end
function MahjongData:SetAverageScore(v) self.averageScore = v end
function MahjongData:GetAverageScore() return self.averageScore end
function MahjongData:SaveLevelScore(level, score)
    self.levelScores[level] = score
    self:SaveScores()
end
function MahjongData:GetMatchScore()
    return CalcMatchScore(self.combo)
end
function MahjongData:OnMatch() self.combo = self.combo + 1 end
function MahjongData:OnFailedMatch() self.combo = 0 end
function MahjongData:SetCombo(v) self.combo = v or 0 end
function MahjongData:GetCombo() return self.combo end
--- 1-based 连击档（用于倍率查档；内部 combo 维持 0-based 以兼容快照与撤销）
function MahjongData:GetComboLevel() return self.combo + 1 end
function MahjongData:GetComboMultiplier() return GetComboMultiplier(self:GetComboLevel()) end
function MahjongData:GetMaxLevelScore(matchesCount)
    local total = 0
    for c = 0, matchesCount - 1 do
        total = total + CalcMatchScore(c)
    end
    return total
end

--[[ ============ GM 预留开关（模式 / 有相有无，默认 0 = 没有） ============ ]]
-- 仅 GM 可切换；非 GM 恒返回 0，不参与连击 / 倍率 / 星级任何公式，不写存档
local function IsGm()
    if LuaEntry and LuaEntry.Player and LuaEntry.Player.GetGMFlag then
        if (LuaEntry.Player:GetGMFlag() or 0) > 0 then return true end
    end
    if _G.GameAgent and _G.GameAgent.IsAllowGm then
        return _G.GameAgent.IsAllowGm() == true
    end
    return false
end

function MahjongData:GetGmModeSwitch()
    if not IsGm() then return 0 end
    if self.gmModeSwitch ~= nil then return self.gmModeSwitch end
    return Config.GetNumber("gm_mode_switch", 0)
end

function MahjongData:SetGmModeSwitch(v)
    if not IsGm() then return 0 end
    self.gmModeSwitch = (tonumber(v) or 0) ~= 0 and 1 or 0
    return self.gmModeSwitch
end

-- 金币 / 提示 / 洗牌（增量与存档）
local function counter(self, key, field)
    return function(delta)
        self[field] = self[field] + delta
        PP.SetInt(key, self[field])
        PP.Save()
    end
end
function MahjongData:AddCoins(v)  counter(self, "mk_match_coins", "coins")(v) end
function MahjongData:GetCoins() return self.coins end
function MahjongData:AddHint(v)   counter(self, "mk_mahjong_hints", "hints")(v) end
function MahjongData:GetHints() return self.hints end
function MahjongData:AddShuffle(v) counter(self, "mk_mahjong_shuffle", "shuffles")(v) end
function MahjongData:GetShuffles() return self.shuffles end

-- 主题 / 头像 / 高亮模式
function MahjongData:SetThemeIndex(v)
    self.themeIndex = v
    PP.SetInt("mk_theme", v); PP.Save()
end
function MahjongData:GetThemeIndex() return self.themeIndex end
function MahjongData:SetAvatarIndex(v)
    self.avatarIndex = v
    PP.SetInt("mk_avatar", v); PP.Save()
end
function MahjongData:GetAvatarIndex() return self.avatarIndex end
function MahjongData:SetFreeHighlight(v)
    self.freeHighlight = v
    PP.SetInt("free_highlight", v and 1 or 0); PP.Save()
end
function MahjongData:IsFreeHighlight() return self.freeHighlight end

MahjongData.__init = __init
return MahjongData
