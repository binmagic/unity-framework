--[[
-- [INPUT]: CS.UnityEngine.PlayerPrefs（Unity 运行时）；无 CS 时退化为进程内表存储
-- [OUTPUT]: 提供 getItem/setItem/removeItem 的存储适配器，供 PangMenProfile 注入
-- [POS]: P3 存档落盘适配层，把 H5 localStorage 语义映射到 Unity PlayerPrefs；纯逻辑测试仍可使用 newMemoryStorage
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenStorage = BaseClass("PangMenStorage")

function PangMenStorage.newMemory()
    local store = {}
    return {
        getItem = function(self, key) return store[key] end,
        setItem = function(self, key, value) store[key] = value end,
        removeItem = function(self, key) store[key] = nil end,
    }
end

function PangMenStorage:__init(prefix)
    self.prefix = prefix or ''
    self.memory = {}
    self.usePlayerPrefs = false
    local cs = rawget(_G, 'CS')
    if cs ~= nil and cs.UnityEngine ~= nil and cs.UnityEngine.PlayerPrefs ~= nil then
        local ok = pcall(function()
            return cs.UnityEngine.PlayerPrefs.GetString('__pangmen_storage_probe__', '')
        end)
        self.usePlayerPrefs = ok
    end
end

function PangMenStorage:__delete()
    self.prefix = nil
    self.memory = nil
    self.usePlayerPrefs = nil
end

function PangMenStorage:keyOf(key)
    return self.prefix .. key
end

function PangMenStorage:getItem(key)
    local k = self:keyOf(key)
    if self.usePlayerPrefs then
        local v = CS.UnityEngine.PlayerPrefs.GetString(k, '')
        if v == '' then return nil end
        return v
    end
    return self.memory[k]
end

function PangMenStorage:setItem(key, value)
    local k = self:keyOf(key)
    if self.usePlayerPrefs then
        CS.UnityEngine.PlayerPrefs.SetString(k, value or '')
        CS.UnityEngine.PlayerPrefs.Save()
        return
    end
    self.memory[k] = value
end

function PangMenStorage:removeItem(key)
    local k = self:keyOf(key)
    if self.usePlayerPrefs then
        CS.UnityEngine.PlayerPrefs.DeleteKey(k)
        CS.UnityEngine.PlayerPrefs.Save()
        return
    end
    self.memory[k] = nil
end

return PangMenStorage
