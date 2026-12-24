--[[
-- [INPUT]: 依赖 PangMenPlot 的 row/fireOnce/hl、PangMenProfile 的 guideOn/tutorialDone/markTutorial；不依赖 DOM
-- [OUTPUT]: 师父引导状态机：剧情链入队、一次性/本局去重、逐句推进、跳过、高亮别名与 UI 回调
-- [POS]: PangMen 引导服务，对应 H5 ui/guide.js 的非 DOM 部分；渲染由表现层通过 onShow/onHide/onHighlight 接管
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenGuide = BaseClass("PangMenGuide")

function PangMenGuide:__init(cfg, profile, plot)
    self.cfg = cfg
    self.profile = profile
    self.plot = plot
    self.host = nil
    self.queue = {}
    self.current = nil
    self.highlight = ''
    self.onHighlight = nil
    self.onPlotAction = nil
    self.onShow = nil
    self.onHide = nil
    self.onTimer = nil
    self.onCancelTimer = nil
    self.sessionShown = {}
    self.timer = nil
    self.enabled = true
    self.autoAdvanceSeconds = 9
end

function PangMenGuide:__delete()
    self.cfg = nil
    self.profile = nil
    self.plot = nil
    self.host = nil
    self.queue = nil
    self.current = nil
    self.highlight = nil
    self.onHighlight = nil
    self.onPlotAction = nil
    self.onShow = nil
    self.onHide = nil
    self.onTimer = nil
    self.onCancelTimer = nil
    self.sessionShown = nil
    self.timer = nil
    self.enabled = nil
    self.autoAdvanceSeconds = nil
end

function PangMenGuide:mount(host)
    self.host = host
    if host and host.clear then host:clear() end
end

function PangMenGuide:newSession()
    self.sessionShown = {}
    self.queue = {}
    self.current = nil
    self:hide()
end

function PangMenGuide:sayPlot(trigger)
    if not self.enabled or not self.host then return false end
    if self.profile and self.profile:guideOn() == false then return false end
    local fired = self.plot and self.plot:fireOnce(trigger)
    if not fired or #fired.lines == 0 then return false end
    self.queue = {}
    for i, row in ipairs(fired.lines) do self.queue[i] = row end
    if fired.action and self.onPlotAction then self.onPlotAction(fired.action) end
    self:showNext()
    return true
end

function PangMenGuide:say(trigger, opts)
    if not self.enabled or not self.host then return false end
    if self.profile and self.profile:guideOn() == false then return false end
    local row = self.plot and self.plot:row(trigger)
    if not row then
        local rows = (self.cfg and self.cfg.tables and self.cfg.tables.plot) or {}
        for _, r in ipairs(rows) do
            if r.trigger == trigger then row = r; break end
        end
    end
    local rows = row and { row } or {}
    if #rows == 0 then return false end
    local isFirst = type(trigger) == 'string' and trigger:sub(-6) == '_first'
    if isFirst then
        if self.profile and self.profile:tutorialDone(trigger) then return false end
    elseif self.sessionShown[trigger] then
        return false
    end
    self.sessionShown[trigger] = true
    if isFirst and self.profile then self.profile:markTutorial(trigger) end
    self.queue = {}
    for i, r in ipairs(rows) do self.queue[i] = r end
    self:showNext()
    return true
end

function PangMenGuide:clearTimer()
    if self.timer ~= nil and self.onCancelTimer then self.onCancelTimer(self.timer) end
    self.timer = nil
end

function PangMenGuide:scheduleNext()
    self:clearTimer()
    if self.onTimer then
        self.timer = self.onTimer(self.autoAdvanceSeconds, function() self:next() end)
    end
end

function PangMenGuide:showNext()
    self:clearTimer()
    local row = table.remove(self.queue, 1)
    if not row then
        self:hide()
        return
    end
    self.current = row
    if self.onShow then self.onShow(row) end
    self:setHighlight(row.highlight or '')
    self:scheduleNext()
end

function PangMenGuide:next()
    self:clearTimer()
    self:showNext()
end

function PangMenGuide:skipAll()
    self:clearTimer()
    self.queue = {}
    self.current = nil
    self:hide()
end

function PangMenGuide:hide()
    if self.host and self.host.hide then self.host:hide() end
    if self.onHide then self.onHide() end
    self:setHighlight('')
end

function PangMenGuide:setHighlight(name)
    local key = self.plot and self.plot:hl(name) or name or ''
    self.highlight = key
    if self.host and self.host.setHighlight then self.host:setHighlight(key) end
    if self.onHighlight then self.onHighlight(key) end
end

return PangMenGuide
