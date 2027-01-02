--[[
 * [INPUT]: 依赖 Util.GameAgent.Registry（取 action 声明与别名）、Util.GameAgent.Schema（参数校验）、
 *          Util.GameAgent.Provider.Json
 * [OUTPUT]: 对外提供 GameAgentPlan（Build：macro 展开 + @alias / {{param}} 代入 + 风险与前置声明；
 *          Evaluate：flow.expect / query.check / emit 三类非注入步骤的判定与执行）
 * [POS]: game-mcp M6 的动作计划层。Lua 出计划、桥逐步执行（技术实现 §5.5），
 *        不做 Lua→C# 回调：桥只把 stepJson / stateJson 递回来由本模块判定
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 步骤种类（契约 StepReceipt.kind）：
 *   注入类（桥用 M3/M5 原语执行）：ui.click / ui.input / ui.set / ui.drag / ui.wait
 *   判定类（桥回调 Evaluate）：      flow.expect / query.check / emit
 *
 * 步骤形状：
 *   { kind = "ui.click", node = "@nav.shop" }
 *   { kind = "ui.input", node = "W#Input",  params = { text = "{{who}}", submit = true } }
 *   { kind = "ui.set",   node = "W#Toggle", params = { kind = "toggle", value = true } }
 *   { kind = "ui.drag",  params = { from = "...", to = "...", durationMs = 300 } }
 *   { kind = "ui.wait",  params = { ["until"] = "stable", timeoutMs = 3000 } }
 *   { kind = "flow.expect", state = "lobby" }
 *   { kind = "query.check", id = "pack.q", params = {...}, expect = {...} }
 *   { kind = "emit", type = "gameplay.demo", data = {...}, dataQuery = { id = "pack.q", params = {...}, fields = {"score"} } }
 *
 * emit 的 dataQuery 是通用观测扩展：执行 emit 前先跑一次声明的只读 query，
 * 把 fields 列出的字段并入事件 data（静态 data 同名字段优先，避免被覆盖）。
 * 让事件能带上「点击后的实时数值」，框架层不写任何游戏业务字段。
 *
 * 为什么动词参数放 params 子对象：步骤自己的 `kind` 字段（ui.set）与 set 动词的 `kind` 参数
 * （toggle / slider / select）**同名**，平铺必然撞车。收进 params 后桥按
 * `verbParams.<verb>` 组装 act 请求，与契约 act.params.verbParams 完全同构。
 *
 * Lua 关键字坑：`until` 不能直接作表键，Pack 必须写 `["until"] = "stable"`。
 * 这是契约字段名带来的，无法回避，只能在 Pack 注释里写清楚。
 *
 * 占位代入：
 *   - `{{param}}` 整串时替换成参数原值（保留类型，数字仍是数字）；
 *     嵌在字符串里时按 tostring 拼进去。
 *   - `@alias` 原样保留，交给桥侧解析（别名表在 Registry，桥通过 Resolve 拿 nodeId）。
 *     不在这里展开成 nodeId：macro 每步之间要重新 Resolve，提前展开会把「此刻的 nodeId」
 *     固化成「声明时的 nodeId」，窗口一改版就全错。
--]]

local Registry = require "Util.GameAgent.Registry"
local Schema = require "Util.GameAgent.Schema"
local Json = require "Util.GameAgent.Provider.Json"

local GameAgentPlan = {}

--- 单个 macro 的步骤数硬上限。防一个写错的 Pack 把桥挂到超时。
GameAgentPlan.MAX_STEPS = 64

--------------------------------------------------------------------------------
-- 占位代入
--------------------------------------------------------------------------------

--- 整串是否为单个 `{{name}}` 占位。
local function wholePlaceholder(text)
    if string.sub(text, 1, 2) ~= "{{" then
        return nil
    end
    if string.sub(text, -2) ~= "}}" then
        return nil
    end
    local inner = string.sub(text, 3, -3)
    -- 内部不能再有 {{ }}，否则 "{{a}}{{b}}" 会被当成一个名为 "a}}{{b" 的参数。
    if string.find(inner, "{{", 1, true) ~= nil or string.find(inner, "}}", 1, true) ~= nil then
        return nil
    end
    return inner
end

--- 把 params 代入一个值（递归）。
-- @param value any
-- @param params table
-- @param path string  报错用的字段路径
-- @return any substituted, string|nil error
local function substitute(value, params, path)
    local t = type(value)

    if t == "string" then
        local name = wholePlaceholder(value)
        if name ~= nil then
            local resolved = params[name]
            if resolved == nil then
                return nil, "占位 {{" .. name .. "}} 没有对应参数（" .. path .. "）"
            end
            -- 整串占位：原值直出，保留类型。
            return resolved, nil
        end

        if string.find(value, "{{", 1, true) == nil then
            return value, nil
        end

        -- 嵌在字符串里：逐个替换，缺失即报错（不静默留 {{x}} 给桥，那会变成一个假 nodeId）。
        local missing = nil
        local out = string.gsub(value, "{{([%w_]+)}}", function(key)
            local resolved = params[key]
            if resolved == nil then
                missing = key
                return ""
            end
            if type(resolved) == "table" then
                missing = key
                return ""
            end
            return tostring(resolved)
        end)
        if missing ~= nil then
            return nil, "占位 {{" .. missing .. "}} 没有对应参数（" .. path .. "）"
        end
        return out, nil
    end

    if t == "table" then
        local isArr = Json.IsArray(value)
        local out = isArr and Json.Array({}) or {}
        for k, v in pairs(value) do
            local sub, err = substitute(v, params, path .. "." .. tostring(k))
            if err ~= nil then
                return nil, err
            end
            out[k] = sub
        end
        return out, nil
    end

    return value, nil
end

--------------------------------------------------------------------------------
-- 步骤校验
--------------------------------------------------------------------------------

--- 注入类步骤的必填字段（node 在步骤顶层，其余动词参数在 params 子对象里）。
-- 缺了桥会在执行时回 INVALID_ARGS，但那时的报错已经带着「第 N 步失败」的上下文，
-- 不如在 Plan 阶段就拦住。
local INJECT_REQUIRED = {
    ["ui.click"] = { "node" },
    ["ui.input"] = { "node", "text" },
    ["ui.set"] = { "node", "kind" },
    ["ui.drag"] = { "from", "to" },
    ["ui.wait"] = { "until" },
}

--- 必填字段在 params 里时用的键名（node 除外，它在步骤顶层）。
local PARAM_KEYS = {
    text = true,
    kind = true,
    from = true,
    to = true,
    ["until"] = true,
}

local EVALUATE_KINDS = {
    ["flow.expect"] = true,
    ["query.check"] = true,
    ["emit"] = true,
}

local function isKnownKind(kind)
    return INJECT_REQUIRED[kind] ~= nil or EVALUATE_KINDS[kind] ~= nil
end

--- 取步骤的动词参数：params 子对象优先，退回顶层（兼容平铺写法）。
local function stepParam(step, key)
    if type(step.params) == "table" then
        local v = step.params[key]
        if v ~= nil then
            return v
        end
    end
    if PARAM_KEYS[key] then
        return step[key]
    end
    return nil
end

--- 校验一个已代入的步骤。
local function checkStep(step, index)
    local kind = step.kind
    if not isKnownKind(kind) then
        return "steps[" .. index .. "] 的 kind 未知: " .. tostring(kind) ..
            "（取 ui.click / ui.input / ui.set / ui.drag / ui.wait / flow.expect / query.check / emit）"
    end

    local required = INJECT_REQUIRED[kind]
    if required ~= nil then
        for i = 1, #required do
            local key = required[i]
            local value = key == "node" and step.node or stepParam(step, key)
            if value == nil or Json.IsNull(value) or value == "" then
                local where = key == "node" and "" or ("params." .. key .. " 或顶层 ")
                return "steps[" .. index .. "]（" .. kind .. "）缺少 " .. where .. key
            end
        end
    end

    if kind == "flow.expect" then
        if step.state == nil and step.states == nil then
            return "steps[" .. index .. "]（flow.expect）必须给 state 或 states"
        end
    elseif kind == "query.check" then
        if type(step.id) ~= "string" or step.id == "" then
            return "steps[" .. index .. "]（query.check）必须给 id"
        end
        if step.expect == nil then
            return "steps[" .. index .. "]（query.check）必须给 expect"
        end
    elseif kind == "emit" then
        if type(step.type) ~= "string" or step.type == "" then
            return "steps[" .. index .. "]（emit）必须给 type"
        end
        if string.sub(step.type, 1, 9) ~= "gameplay." then
            return "steps[" .. index .. "]（emit）的 type 必须以 gameplay. 开头: " .. tostring(step.type)
        end
        if step.dataQuery ~= nil then
            if type(step.dataQuery) ~= "table" or type(step.dataQuery.id) ~= "string" or step.dataQuery.id == "" then
                return "steps[" .. index .. "]（emit）的 dataQuery 必须给非空 id"
            end
            if step.dataQuery.fields ~= nil and type(step.dataQuery.fields) ~= "table" then
                return "steps[" .. index .. "]（emit）的 dataQuery.fields 必须是数组"
            end
        end
    end

    return nil
end

--------------------------------------------------------------------------------
-- 对外：Build
--------------------------------------------------------------------------------

--- 生成一次 invoke 的计划。
-- @param id string  action id
-- @param params table|nil  已通过 schema 校验的参数
-- @param dryRun boolean
-- @return table|nil plan, string|nil code, string|nil message, string|nil hint
function GameAgentPlan.Build(id, params, dryRun)
    if type(id) ~= "string" or id == "" then
        return nil, "INVALID_ARGS", "缺少 id", "id 形如 <命名空间>.<名字>"
    end

    local action = Registry.Actions[id]
    if action == nil then
        return nil, "NODE_NOT_FOUND", "动作未注册: " .. id,
            "用 game_manifest(section=actions) 看已注册的动作"
    end

    -- handler：在 Plan 内直接执行完，纯数据返回。
    if action.kind == "handler" then
        if dryRun then
            return {
                kind = "handler",
                risk = action.risk,
                bypassUi = action.bypassUi,
                availableIn = action.availableIn,
                dryRun = true,
                note = "handler 型动作在 Lua 内执行，dryRun 不执行；此处只回声明",
            }, nil, nil, nil
        end

        local ok, result = xpcall(function()
            return action.fn(params or {})
        end, function(err)
            return debug.traceback(tostring(err), 2)
        end)

        if not ok then
            local traceback = tostring(result)
            if #traceback > 1024 then
                traceback = string.sub(traceback, 1, 1024) .. " …[已截断]"
            end
            return nil, "GAME_ERROR", "handler 执行失败: " .. id, traceback
        end

        return {
            kind = "handler",
            risk = action.risk,
            bypassUi = action.bypassUi,
            availableIn = action.availableIn,
            result = result,
        }, nil, nil, nil
    end

    -- macro：展开 steps 并代入参数。
    local declared = action.steps
    if #declared > GameAgentPlan.MAX_STEPS then
        return nil, "INVALID_ARGS",
            "macro 步骤数 " .. #declared .. " 超过上限 " .. GameAgentPlan.MAX_STEPS,
            "拆分动作，或提高 GameAgentPlan.MAX_STEPS"
    end

    local steps = {}
    for i = 1, #declared do
        local step, err = substitute(declared[i], params or {}, "steps[" .. i .. "]")
        if err ~= nil then
            return nil, "INVALID_ARGS", err, "检查 action 的 params 声明与 steps 占位是否对得上"
        end

        local stepErr = checkStep(step, i)
        if stepErr ~= nil then
            return nil, "INVALID_ARGS", stepErr, "这是 Pack 声明问题，不是调用参数问题"
        end

        steps[i] = step
    end

    return {
        kind = "macro",
        risk = action.risk,
        bypassUi = false,
        availableIn = action.availableIn,
        steps = Json.Array(steps),
        dryRun = dryRun == true,
    }, nil, nil, nil
end

--------------------------------------------------------------------------------
-- 对外：Evaluate
--------------------------------------------------------------------------------

--- 浅比较（query.check 的 expect 用）。只支持标量与一层表。
local function looseEquals(actual, expected)
    if actual == expected then
        return true
    end

    local ta, te = type(actual), type(expected)
    if ta ~= te then
        -- 数字与字符串不互相转：query 返回 3 而 expect 写 "3"，应当判失败，
        -- 否则 Agent 会以为断言通过了。
        return false
    end

    if ta ~= "table" then
        return false
    end

    for k, v in pairs(expected) do
        if looseEquals(actual[k], v) == false then
            return false
        end
    end
    return true
end

--- 判定 / 执行一个非注入步骤。
-- @param step table  已代入参数的步骤
-- @param state table  桥侧给的状态摘要 { flow = { state, machine }, ... }
-- @param queryRunner function|nil  function(id, params) -> data, code, message  由 GameAgentMain 注入（避免循环依赖）
-- @param emit function|nil  function(type, data) -> lseq, err
-- @return table { ok, code?, message?, hint?, data? }
function GameAgentPlan.Evaluate(step, state, queryRunner, emit)
    if type(step) ~= "table" then
        return { ok = false, code = "INVALID_ARGS", message = "step 必须是表", hint = nil }
    end

    local kind = step.kind

    if kind == "flow.expect" then
        local current = nil
        if type(state) == "table" and type(state.flow) == "table" then
            current = state.flow.state
        end

        local expected = step.state
        if step.states ~= nil then
            expected = step.states
        end

        local hit = false
        if type(expected) == "table" then
            for i = 1, #expected do
                if expected[i] == current then
                    hit = true
                    break
                end
            end
        else
            hit = expected == current
        end

        if hit then
            return { ok = true, data = { flow = current } }
        end

        return {
            ok = false,
            code = "PRECONDITION_FAILED",
            message = "flow 不符合预期: 期望 " ..
                (type(expected) == "table" and table.concat(expected, " | ") or tostring(expected)) ..
                "，实际 " .. tostring(current),
            hint = "看 game_observe 的 flow 字段；flow 未注册时恒为 null",
        }
    end

    if kind == "query.check" then
        if type(queryRunner) ~= "function" then
            return { ok = false, code = "GAME_ERROR", message = "query.check 没有可用的查询执行器", hint = nil }
        end

        local data, errCode, errMessage = queryRunner(step.id, step.params)
        if data == nil then
            return {
                ok = false,
                code = errCode or "NODE_NOT_FOUND",
                message = "query.check 的查询失败: " .. tostring(step.id),
                hint = errMessage,
            }
        end

        if looseEquals(data, step.expect) then
            return { ok = true, data = data }
        end

        return {
            ok = false,
            code = "PRECONDITION_FAILED",
            message = "query.check 不符合预期: " .. tostring(step.id),
            hint = "期望 " .. Json.Encode(Json.Object(step.expect)) ..
                "，实际 " .. Json.Encode(Json.Object({ value = data })),
        }
    end

    if kind == "emit" then
        if type(emit) ~= "function" then
            return { ok = false, code = "GAME_ERROR", message = "emit 没有可用的写入器", hint = nil }
        end

        -- gameplay. 前缀在 Build 的 checkStep 里已经拦过一遍，这里再拦一次：
        -- Evaluate 是独立入口，桥把 stepJson 原样递回来，不能假设它一定出自 Build。
        -- 这条规则的意义就是「Pack 不能伪造 window.opened / toast」，执行点必须自己守住。
        if type(step.type) ~= "string" or string.sub(step.type, 1, 9) ~= "gameplay." then
            return {
                ok = false,
                code = "INVALID_ARGS",
                message = "emit 的 type 必须以 gameplay. 开头: " .. tostring(step.type),
                hint = "自定义事件不能占用桥内建事件名（window.opened / toast / error 等）",
            }
        end

        local data = step.data
        if type(step.dataQuery) == "table" and type(step.dataQuery.id) == "string"
            and type(queryRunner) == "function" then
            local qdata = queryRunner(step.dataQuery.id, step.dataQuery.params)
            if type(qdata) == "table" and type(step.dataQuery.fields) == "table" then
                local merged = {}
                if type(data) == "table" then
                    for k, v in pairs(data) do
                        merged[k] = v
                    end
                end
                for i = 1, #step.dataQuery.fields do
                    local key = step.dataQuery.fields[i]
                    if type(key) == "string" and merged[key] == nil
                        and qdata[key] ~= nil and not Json.IsNull(qdata[key]) then
                        merged[key] = qdata[key]
                    end
                end
                data = merged
            end
        end

        local lseq, err = emit(step.type, data)
        if lseq == nil then
            return {
                ok = false,
                code = "INVALID_ARGS",
                message = "emit 写入失败: " .. tostring(step.type),
                hint = err,
            }
        end

        return { ok = true, data = { lseq = lseq, type = step.type } }
    end

    return {
        ok = false,
        code = "INVALID_ARGS",
        message = "Evaluate 不处理该步骤种类: " .. tostring(kind),
        hint = "只有 flow.expect / query.check / emit 走 Evaluate",
    }
end

return GameAgentPlan
