--[[
-- [INPUT]: 依赖全局 BaseClass；无业务配置依赖
-- [OUTPUT]: 提供 on/off/emit 的轻量事件基类，on 返回取消订阅闭包
-- [POS]: PangMen 纯逻辑层的 Emitter，供 Profile/StorageBag 广播 change 等事件；不依赖框架 EventManager
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenEmitter = BaseClass("PangMenEmitter")

function PangMenEmitter:__init()
    self._handlers = {}
end

function PangMenEmitter:__delete()
    self._handlers = nil
end

function PangMenEmitter:on(name, fn)
    if not self._handlers[name] then self._handlers[name] = {} end
    local list = self._handlers[name]
    list[#list + 1] = fn
    return function()
        self:off(name, fn)
    end
end

function PangMenEmitter:off(name, fn)
    local list = self._handlers[name]
    if not list then return end
    for i = 1, #list do
        if list[i] == fn then
            table.remove(list, i)
            return
        end
    end
end

function PangMenEmitter:emit(name, payload)
    local list = self._handlers[name]
    if not list then return end
    local copy = {}
    for i = 1, #list do copy[i] = list[i] end
    for i = 1, #copy do copy[i](payload) end
end

return PangMenEmitter
