--[[
-- [INPUT]: 依赖 PangMenConfig 的 tables.plot 与 PangMenProfile 的 tutorialDone/markTutorial；不依赖 DOM
-- [OUTPUT]: 事件驱动剧情引擎：按 trigger/nextTrigger 收集线性演出序列、识别 PopUp* UI 动作、fireOnce 一次性标记
-- [POS]: PangMen 剧情服务，对应 H5 core/plot.js；表现层用 row/collect 的返回自行渲染
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenPlot = BaseClass("PangMenPlot")

local ACTION_PREFIX = 'PopUp'

local HL_ALIAS = {
    ['职业选择弹窗'] = '职业选择',
    ['职业选择'] = '职业选择',
    ['挂机按钮'] = '挂机',
    ['挂机'] = '挂机',
    ['黄粱一梦'] = '开始游戏',
    ['开始游戏'] = '开始游戏',
    ['怪物首次出现'] = '机制提示',
    ['机制提示'] = '机制提示',
    ['神龛建筑'] = '神龛建筑',
    ['坊市按钮'] = '商店分类',
    ['商店分类'] = '商店分类',
}

function PangMenPlot:__init(cfg, profile)
    self.cfg = cfg
    self.profile = profile
    self.rows = (cfg and cfg.tables and cfg.tables.plot) or {}
    self.byTrigger = {}
    for _, r in ipairs(self.rows) do
        if r.trigger and r.trigger ~= '' then
            self.byTrigger[r.trigger] = r
        end
    end
    self.actions = {}
    for _, r in ipairs(self.rows) do
        local n = r.nextTrigger
        if n and n ~= 'null' and not self.byTrigger[n] then
            self.actions[n] = true
        end
    end
    self.onAction = nil
end

function PangMenPlot:__delete()
    self.cfg = nil
    self.profile = nil
    self.rows = nil
    self.byTrigger = nil
    self.actions = nil
    self.onAction = nil
end

function PangMenPlot:row(trigger)
    return self.byTrigger[trigger] or nil
end

function PangMenPlot:isAction(trigger)
    if self.actions[trigger] then return true end
    return type(trigger) == 'string' and trigger:sub(1, #ACTION_PREFIX) == ACTION_PREFIX
end

function PangMenPlot:hl(name)
    return HL_ALIAS[name] or name or ''
end

function PangMenPlot:collect(trigger, opts)
    if not trigger or trigger == 'null' then
        return { lines = {}, action = nil }
    end
    local limit = 64
    if opts and opts.limit ~= nil then limit = opts.limit end
    local lines = {}
    local seen = {}
    local t = trigger
    local action = nil
    while t and t ~= 'null' and #lines < limit do
        if seen[t] then break end
        seen[t] = true
        local row = self.byTrigger[t]
        if not row then
            if self:isAction(t) then action = t end
            break
        end
        lines[#lines + 1] = row
        t = row.nextTrigger
    end
    return { lines = lines, action = action }
end

function PangMenPlot:fireOnce(trigger)
    if not trigger or trigger == 'null' then
        return { lines = {}, action = nil, fired = false }
    end
    local key = 'plot:' .. trigger
    if self.profile and self.profile:tutorialDone(key) then
        return { lines = {}, action = nil, fired = false }
    end
    if self.profile then self.profile:markTutorial(key) end
    local out = self:collect(trigger)
    out.fired = true
    return out
end

function PangMenPlot:done(trigger)
    return self.profile and self.profile:tutorialDone('plot:' .. trigger) and true or false
end

return PangMenPlot
