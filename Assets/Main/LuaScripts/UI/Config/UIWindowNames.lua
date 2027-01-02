--[[
-- [INPUT]: 依赖 Framework 的 ConstClass 做只读包装
-- [OUTPUT]: 返回只读 UIWindowNames 常量表（同时注入全局），把每个窗口登记为 Name=\"Name\" 同名常量
-- [POS]: UI 模块的窗口名常量表，与 UIConfig 路由表配对使用；新增窗口先在此登记名字，供 UIManager:OpenWindow 与引导等按名引用，避免硬编码字符串
-- [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
--]]

--[[
-- added by wsh @ 2017-11-30
-- UI窗口名字定义，手动添加
--]]

---@class UIWindowNames
UIWindowNames = {
    -- 麻将消除（阶段4接入）
    MahjongMain = "MahjongMain",
    MahjongPlay = "MahjongPlay",
    MahjongWin = "MahjongWin",
    MahjongLose = "MahjongLose",
    MahjongSettings = "MahjongSettings",
    MahjongAchievements = "MahjongAchievements",
    MahjongProfile = "MahjongProfile",
    MahjongTheme = "MahjongTheme",
    -- 挑战模式日历（按日期确定性生成关卡）
    MahjongChallenge = "MahjongChallenge",
    -- 挑战模式专用胜利弹窗（榜单分 = 积分 + 时间奖励）
    MahjongChallengeWin = "MahjongChallengeWin",
    -- 麻将 Debug 面板（仅骨架，暂无调试功能）
    MahjongDebug = "MahjongDebug",

    -- Demo 演示流程
    DemoLoading = "DemoLoading",
    DemoMain = "DemoMain",
    DemoQuick = "DemoQuick",
    DemoSecond = "DemoSecond",
    -- game-mcp M5 动词验收夹具（只在开发态由验收执行器打开，不进任何业务流程）
    DemoAgentFixture = "DemoAgentFixture",
    -- 通用消息提示条（UIUtil.ShowTips 依赖它，缺失会让所有提示调用报错）
    UICommonMessageBar = "UICommonMessageBar",
    -- [识图生成] 以下由工具维护
    -- [识图生成结束]
}

return ConstClass("UIWindowNames", UIWindowNames)