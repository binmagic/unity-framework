--[[
-- 麻将数据管理（全 Lua 化阶段：替代 C# 的 14 个 Holder ScriptableObject）
-- 存档走 CS.UnityEngine.PlayerPrefs，key 与原 C# 完全一致，兼容旧存档：
--   mk_fullname / mk_gamelevel / mk_score / mk_match_coins / mk_fbcoins
--   mk_mahjong_hints / mk_mahjong_shuffle / mk_theme / mk_avatar / free_highlight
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

-- 分数：base + step * combo，上限 max（配表 mahjong_config，默认 240 / 40 / 600）
local function CalcMatchScore(combo)
    local s = Config.GetNumber("match_score_base", 240)
        + Config.GetNumber("match_score_combo_step", 40) * combo
    local max = Config.GetNumber("match_score_max", 600)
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
function MahjongData:GetMaxLevelScore(matchesCount)
    local total = 0
    for c = 0, matchesCount - 1 do
        total = total + CalcMatchScore(c)
    end
    return total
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
