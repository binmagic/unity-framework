--[[
-- [INPUT]: 依赖 UIWindowNames 的窗口名常量作为键、Framework 的 ConstClass 做只读包装
-- [OUTPUT]: 返回只读 UIConfig 路由表，把窗口名映射到其 Config 类 require 路径（Demo 窗口统一 UI.Demo.XXX.Config）
-- [POS]: UI 模块的窗口路由表，与 UIWindowNames 配对；UIManager 开窗时据此定位 Config 类。路径前缀仅允许 UI.，Demo 窗口用 UI.Demo. 前缀
-- [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
--]]

--[[
-- added by wsh @ 2017-11-30
-- UI模块配置表，添加新UI模块时需要在此处加入
--]]

local UIConfig = {
	-- 麻将消除（阶段4接入）
	[UIWindowNames.MahjongMain] = "UI.Mahjong.MahjongMain.Config",
	[UIWindowNames.MahjongPlay] = "UI.Mahjong.MahjongPlay.Config",
	[UIWindowNames.MahjongWin] = "UI.Mahjong.MahjongWin.Config",
	[UIWindowNames.MahjongLose] = "UI.Mahjong.MahjongLose.Config",
	[UIWindowNames.MahjongSettings] = "UI.Mahjong.MahjongSettings.Config",
	[UIWindowNames.MahjongAchievements] = "UI.Mahjong.MahjongAchievements.Config",
	[UIWindowNames.MahjongProfile] = "UI.Mahjong.MahjongProfile.Config",
	[UIWindowNames.MahjongTheme] = "UI.Mahjong.MahjongTheme.Config",
	-- 挑战模式日历
	[UIWindowNames.MahjongChallenge] = "UI.Mahjong.MahjongChallenge.Config",
	-- 挑战模式胜利弹窗
	[UIWindowNames.MahjongChallengeWin] = "UI.Mahjong.MahjongChallengeWin.Config",
	-- 麻将 Debug 面板（仅骨架，暂无调试功能）
	[UIWindowNames.MahjongDebug] = "UI.Mahjong.MahjongDebug.Config",

	-- Demo 演示流程
	[UIWindowNames.DemoLoading] = "UI.Demo.DemoLoading.Config",
	[UIWindowNames.DemoMain] = "UI.Demo.DemoMain.Config",
	[UIWindowNames.DemoQuick] = "UI.Demo.DemoQuick.Config",
	[UIWindowNames.DemoSecond] = "UI.Demo.DemoSecond.Config",

	-- game-mcp M5 动词验收夹具（只在开发态由验收执行器打开）
	[UIWindowNames.DemoAgentFixture] = "UI.Demo.DemoAgentFixture.Config",

	-- 通用消息提示条（UIUtil.ShowTips 依赖）
	[UIWindowNames.UICommonMessageBar] = "UI.UICommonMessageBar.Config",
	-- [识图生成] 以下由工具维护
	-- [识图生成结束]
}
--[[
local UIConfig = {}
for _,ui_module in pairs(UIModule) do 
	for _,ui_config in pairs(ui_module) do
		local ui_name = ui_config.Name
		assert(UIConfig.ui_name == nil, "Aready exsits : "..ui_name)
		if ui_config.View then
			assert(ui_config.PrefabPath ~= nil and #ui_config.PrefabPath > 0, ui_name.." PrefabPath empty.")
		end
		UIConfig[ui_name] = ui_config
	end
end
]]
return ConstClass("UIConfig", UIConfig)