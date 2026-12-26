--[[
-- [INPUT]: 无业务依赖；H5 core/util.js 的 formatNum 与本地数字文本语义
-- [OUTPUT]: 提供 num（万/亿）、numText（整数去 .0）、playerName、id 文本化
-- [POS]: PangMen UI 表现层共用数字/名称格式化工具，避免各窗口重复写 H5 对齐逻辑
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenFormat = {}

function PangMenFormat.num(n)
    if n == nil then return 'nil' end
    if type(n) ~= 'number' or n ~= n then return tostring(n) end
    if n >= 1e8 then return string.format('%.2f', n / 1e8) .. '亿' end
    if n >= 1e4 then return string.format('%.1f', n / 1e4) .. '万' end
    return string.format('%.0f', math.floor(n))
end

function PangMenFormat.numText(n)
    if n == nil then return 'nil' end
    if type(n) == 'number' and n == math.floor(n) then
        return string.format('%.0f', n)
    end
    return tostring(n)
end

function PangMenFormat.playerName(cfg)
    local rows = cfg and cfg.tables and cfg.tables.player or {}
    for _, row in ipairs(rows) do
        if tostring(row.isHuman or ''):upper() == 'TRUE' and row.name and row.name ~= '' then
            return row.name
        end
    end
    return '你'
end

function PangMenFormat.id(v)
    if type(v) == 'number' and v == math.floor(v) then
        return string.format('%.0f', v)
    end
    return tostring(v)
end

-- 取前 count 个「字符」（按 UTF-8 码点，不能用 string.sub 按字节切，否则中文会截出半个字变豆腐块）
function PangMenFormat.first(text, count)
    if type(text) ~= 'string' or text == '' then return '' end
    local n = count or 1
    local finish = utf8.offset(text, n + 1)
    if finish then return text:sub(1, finish - 1) end
    return text
end

return PangMenFormat
