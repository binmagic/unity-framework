--[[
 * [INPUT]: 依赖 Util.GameAgent.Registry（注册 API）、Provider/WindowProvider（窗口枚举）、
 *          Provider/Json；业务侧只读 DataCenter.GuideManager / LuaEntry.Player（全部 pcall 判空）
 * [OUTPUT]: 对外提供 LianLianPack（注册函数：别名表 / 一条 query / 一条 macro / 一条 handler /
 *          summary / state provider / hints provider / playbook / 事件类型）
 * [POS]: game-mcp M6 的首个 Pack。**换游戏时只重写本文件，桥与网关零改动**（T6.7 验收点）
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 命名空间用 `lianlian.`：`ui.` / `core.` / `gm.` 是保留前缀（见 Registry）。
 *
 * 本工程是连连看简化流程：GuideManager 的 __init 是字段桩，InGuide 依赖的
 * GuideEndId / GuideTestEndId / GuideClickEndId 等枚举已被注释掉，直接调会抛
 * 「attempt to compare nil with number」。因此 hints 一律 pcall 包住，取不到就降级为空——
 * 观察路径不能因为引导存根而不可用。
--]]

local WindowProvider = require "Util.GameAgent.Provider.WindowProvider"
local Json = require "Util.GameAgent.Provider.Json"

local LianLianPack = {}

--- 事件类型：macro 的 emit 步骤与测试钩子共用。
local EVENT_DEMO = "gameplay.demo"

--------------------------------------------------------------------------------
-- 工具
--------------------------------------------------------------------------------

local function orNull(v)
    if v == nil then
        return Json.Null()
    end
    return v
end

--- 安全读字段（跨语言对象 / userdata 一律 pcall）。
local function tryGet(obj, key)
    if obj == nil then
        return nil
    end
    local ok, value = pcall(function() return obj[key] end)
    if ok then
        return value
    end
    return nil
end

--- 取引导管理器（未注册 / 未初始化返回 nil）。
local function guideManager()
    if DataCenter == nil then
        return nil
    end
    local ok, mgr = pcall(function() return DataCenter.GuideManager end)
    if not ok then
        return nil
    end
    return mgr
end

--------------------------------------------------------------------------------
-- query：lianlian.guide
--------------------------------------------------------------------------------

--- 引导状态。本工程引导是存根，字段大多为 nil——如实回 null，不编造。
local function queryGuide()
    local mgr = guideManager()
    if mgr == nil then
        return {
            available = false,
            note = "DataCenter.GuideManager 未注册",
        }
    end

    local guideId = tryGet(mgr, "guideId")
    local template = tryGet(mgr, "template")
    local isNoOpenUI = tryGet(mgr, "isNoOpenUI")
    local isInitEnd = tryGet(mgr, "isInitEnd")

    -- InGuide 依赖本工程已注释的枚举，失败就回 null 而不是让整个查询报错。
    local inGuide = nil
    local okIn, resIn = pcall(function() return mgr:InGuide() end)
    if okIn then
        inGuide = resIn == true
    end

    return {
        available = true,
        guideId = orNull(guideId),
        hasTemplate = template ~= nil,
        templateId = orNull(template ~= nil and tryGet(template, "id") or nil),
        inGuide = orNull(inGuide),
        isNoOpenUI = orNull(isNoOpenUI),
        isInitEnd = orNull(isInitEnd),
        note = "本工程引导为存根；inGuide 取不到时为 null",
    }
end

--------------------------------------------------------------------------------
-- summary / state / hints
--------------------------------------------------------------------------------

--- gameplay 摘要（契约 Snapshot.gameplay）。
local function summary()
    local entries = WindowProvider.Collect()

    local player = tryGet(LuaEntry, "Player")
    local mgr = guideManager()

    return {
        player = player ~= nil and Json.Object({
            uid = orNull(tryGet(player, "uid")),
            name = orNull(tryGet(player, "name")),
            level = orNull(tryGet(player, "level")),
        }) or Json.Null(),
        windowCount = #entries,
        guideId = orNull(mgr ~= nil and tryGet(mgr, "guideId") or nil),
        pack = "lianlian",
    }
end

--- 流程状态。本工程没有业务状态机，flow 由窗口栈推导：
-- 栈顶就绪窗口名即当前状态。这不是「游戏流程状态」，只是「当前停在哪一屏」——
-- 如实标注 machine = "window-stack"，别让 Agent 误以为存在真正的状态机。
local function stateProvider()
    local entries = WindowProvider.Collect()

    local top = nil
    for i = 1, #entries do
        if entries[i].ready then
            top = entries[i]
            break
        end
    end

    return {
        state = top ~= nil and top.name or nil,
        machine = "window-stack",
    }
end

--- hints：只保留 IsCanOpenUI 的结果作为 blocking 提示。
-- GuideManager 在本工程是存根，取不到就返回空数组（降级，不报错）。
local function hintsProvider()
    local mgr = guideManager()
    if mgr == nil then
        return {}
    end

    local entries = WindowProvider.Collect()
    local out = {}

    for i = 1, #entries do
        local name = entries[i].name
        -- 跳过提示条自己：它几乎总是开着，报成 blocking 会永远刷屏。
        if name ~= "UICommonMessageBar" then
            local ok, canOpen = pcall(function() return mgr:IsCanOpenUI(name) end)
            if ok and canOpen == false then
                out[#out + 1] = {
                    kind = "blocking",
                    text = "引导中，界面 " .. name .. " 暂不可打开",
                    target = name,
                }
            end
        end
    end

    return out
end

--------------------------------------------------------------------------------
-- 注册
--------------------------------------------------------------------------------

--- 注册全部能力。由 GameAgentMain 在首次需要时调用（懒加载）。
-- @param Registry table  GameAgentRegistry
function LianLianPack(Registry)
    -- ---- 别名表 ----
    -- nodeId 会随预制体改版变化，Agent 只记 @名字。
    Registry.RegisterAlias("@nav.quick", "DemoMain#Content/QuickBtn", "打开快捷模态界面")
    Registry.RegisterAlias("@nav.next", "DemoMain#Content/NextBtn", "跳到第二个界面")
    Registry.RegisterAlias("@nav.title", "DemoMain#Content/Title", "主界面标题")

    -- ---- query ----
    Registry.RegisterQuery({
        id = "lianlian.guide",
        title = "新手引导状态",
        summary = "引导 id / 是否在引导中 / 是否禁止开界面；本工程引导为存根，取不到为 null",
        result = "{ available, guideId, hasTemplate, templateId, inGuide, isNoOpenUI, isInitEnd }",
        cost = "cheap",
        fn = queryGuide,
    })

    -- ---- action：macro ----
    -- 演示「注入 + 等待 + 事件」三段式。参数经 {{tag}} 代入 emit 的 data。
    Registry.RegisterAction({
        id = "lianlian.openQuick",
        title = "打开快捷界面",
        summary = "点主界面快捷按钮 → 等界面稳定 → 打一条 gameplay.demo 事件",
        risk = "state_changing",
        params = {
            tag = { type = "string", required = false, default = "manual", max = 32,
                    desc = "写进 gameplay.demo 事件的标签，便于事后对账" },
        },
        steps = {
            { kind = "ui.click", node = "@nav.quick" },
            { kind = "ui.wait", params = { ["until"] = "stable", timeoutMs = 3000 } },
            { kind = "emit", type = EVENT_DEMO, data = { tag = "{{tag}}", from = "lianlian.openQuick" } },
        },
        examples = {
            { tag = "smoke" },
        },
    })

    -- ---- action：handler ----
    -- handler 在 Lua 内执行完才返回，不碰 UI；回执 bypassUi 恒为 true。
    Registry.RegisterAction({
        id = "lianlian.echo",
        title = "回声（handler 通路自检）",
        summary = "原样回传参数，用于验证 handler 型动作链路；不产生任何界面副作用",
        risk = "safe",
        bypassUi = true,
        params = {
            text = { type = "string", required = true, min = 1, max = 64, desc = "要回传的文本" },
        },
        fn = function(params)
            return { echoed = params.text, length = #params.text }
        end,
        examples = {
            { text = "hello" },
        },
    })

    -- ---- summary / state / hints ----
    Registry.RegisterSummary(summary)
    Registry.RegisterStateProvider(stateProvider)
    Registry.RegisterHintsProvider(hintsProvider)

    -- ---- 事件类型 ----
    Registry.RegisterEventType({
        id = EVENT_DEMO,
        title = "Demo 动作事件",
        summary = "lianlian.openQuick 执行完后打的事件，data 带 tag 与来源",
        data = "{ tag, from }",
    })

    -- ---- playbook ----
    Registry.RegisterPlaybook({
        id = "lianlian.demoTour",
        title = "走一遍 Demo 三屏",
        summary = "主界面 → 快捷界面 → 第二个界面，每步后等稳定",
        steps = {
            "game_observe(view=screen) 确认停在 DemoMain",
            "game_click(node=@nav.quick) 打开快捷界面",
            "game_wait(until=stable) 等动画结束",
            "game_observe(view=screen) 确认 DemoQuick 在栈顶",
        },
    })
end

return LianLianPack
