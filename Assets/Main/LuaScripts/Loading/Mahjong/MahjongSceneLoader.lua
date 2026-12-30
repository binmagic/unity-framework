--[[
-- 麻将玩法入口（全 Lua 化，对齐窗口内 UI 棋盘范式）
-- 职责：由 AppStartupLoading 的 EnterGameState 调用，打开 MahjongMain 主界面
--       （对应原项目 1_Map_Simple），点击 Start 再进入 MahjongPlay。
--       棋盘容器、牌、HUD 全部由 MahjongPlayView / MahjongView 在窗口内用代码动态创建；
--       玩法权威 MahjongGame 由窗口 View 启动；点击走 UIButton，无相机射线与每帧轮询。
--
-- 设计要点（对齐框架规范）：
-- - launcher 是唯一启动场景；GameFramework2D.prefab 由 ApplicationLaunch.InitFrameworkEnv()
--   运行时实例化，UI 窗口由 UIManager 加载并挂到 GameFramework2D/UI/UIContainer/<Layer> 下。
-- - 不存在 MahjongRoot / GridContainer / MahjongCamera 这类独立场景节点；
--   所有玩法资源都在 MahjongPlay 窗口节点下，随窗口创建与销毁。
-- - 不使用协程、不注册 UpdateManager 回调；资源加载与点击均走框架 UI / VEngine 既有能力。
-- - 全程 XPCALL 保护：开窗失败只记录错误日志，不影响启动流程。
--]]
local MahjongSceneLoader = {}

function MahjongSceneLoader.Load()
    local ok, err = xpcall(function()
        UIManager:GetInstance():OpenWindow(UIWindowNames.MahjongMain)
        -- Debug 面板：左上角开关按钮 + 空面板，暂无调试功能
        UIManager:GetInstance():OpenWindow(UIWindowNames.MahjongDebug)
    end, debug.traceback)
    if not ok then
        Logger.LogError("[MahjongSceneLoader] start failed: " .. tostring(err))
    end
end

return MahjongSceneLoader
