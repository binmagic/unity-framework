--[[
-- PlayerInfo - 玩家自身数据实体
-- 存放玩家核心信息：uid、等级、VIP 等，由 LuaEntry.Player 持有。
-- 登录消息回来时通过 Parse(message) 从网络下发数据填充。
--]]

---@class PlayerInfo
local PlayerInfo = BaseClass("PlayerInfo")

local function __init(self)
    self.uid = 0            -- 玩家唯一 ID
    self.name = ""          -- 玩家昵称
    self.level = 1          -- 玩家等级
    self.exp = 0            -- 当前经验
    self.vip = 0            -- VIP 等级
    self.vipExp = 0         -- VIP 经验
    self.avatar = ""        -- 头像
    self.power = 0          -- 战力

    -- 框架读表 AB 测试逻辑期望的成员（GetABTestTableName）
    self.abTest = 0         -- AB 分组（0=A 组，不切换 B 表）
    self.gmFlag = 0         -- GM 标记（0=非 GM，不走 GM 表）
end

local function __delete(self)
    self.uid = nil
    self.name = nil
    self.level = nil
    self.exp = nil
    self.vip = nil
    self.vipExp = nil
    self.avatar = nil
    self.power = nil
    self.abTest = nil
    self.gmFlag = nil
end

--- 获取 GM 标记（框架读表 AB 逻辑用；0=非 GM）
--- @return number
local function GetGMFlag(self)
    return self.gmFlag or 0
end

--- 从网络下发数据解析填充
--- @param message table 服务器下发的玩家数据
local function Parse(self, message)
    if message == nil then return end
    if message["uid"] ~= nil then self.uid = message["uid"] end
    if message["name"] ~= nil then self.name = message["name"] end
    if message["level"] ~= nil then self.level = message["level"] end
    if message["exp"] ~= nil then self.exp = message["exp"] end
    if message["vip"] ~= nil then self.vip = message["vip"] end
    if message["vipExp"] ~= nil then self.vipExp = message["vipExp"] end
    if message["avatar"] ~= nil then self.avatar = message["avatar"] end
    if message["power"] ~= nil then self.power = message["power"] end
end

PlayerInfo.__init = __init
PlayerInfo.__delete = __delete
PlayerInfo.Parse = Parse
PlayerInfo.GetGMFlag = GetGMFlag

return PlayerInfo
