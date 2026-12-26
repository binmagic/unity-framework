--[[
-- [INPUT]: 无业务依赖；时间戳优先取 C# DateTimeOffset，缺失时退回 Lua os.time
-- [OUTPUT]: 提供 nowMs/todayStr/dateStr，统一毫秒时间与本地日期串
-- [POS]: PangMen 纯逻辑层的时间工具，供 Profile 存档/挂机/坊市按天刷新使用；不直接读 UnityEngine.Time
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenTime = {}

--- 当前毫秒时间戳。C# 可用时用 UTC 纪元毫秒，离线/测试环境退回 os.time。
function PangMenTime.nowMs()
    if CS and CS.System and CS.System.DateTimeOffset then
        return CS.System.DateTimeOffset.UtcNow:ToUnixTimeMilliseconds()
    end
    return os.time() * 1000.0
end

--- 把毫秒时间戳转成本地日期串，格式与 H5 todayStr 一致：YYYY-M-D（月/日不补零）。
function PangMenTime.dateStr(ms)
    local t = os.date("*t", math.floor((ms or PangMenTime.nowMs()) / 1000))
    return string.format("%d-%d-%d", t.year, t.month, t.day)
end

--- 当前本地日期串。
function PangMenTime.todayStr()
    return PangMenTime.dateStr(PangMenTime.nowMs())
end

return PangMenTime
