---
--- [INPUT]: 依赖 Game.STG.Render.StgBackgroundLayer 的单层渲染能力，
---          消费 Game.STG.DataCenter.StgLevelConfig 解析出的 cfg.backgroundLayers
--- [OUTPUT]: 对外提供 StgBackgroundRenderer.New / :Setup / :Update / :Destroy
--- [POS]: Game/STG/Render 的背景层总管，被 UI.UIPlaneBattle.View.UIPlaneBattleView 持有；
---        对上承接关卡配置，对下批量驱动 StgBackgroundLayer
--- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
---
--- STG 背景层运行时渲染（多层总管）
--- 职责：读 cfg.backgroundLayers，按 orderInLayer 从后往前创建各层，统一驱动 Update/Destroy。
--- 自身不碰贴图/装饰物的具体逻辑，那些在 StgBackgroundLayer 里。
---
--- 层级：UGUI 的渲染顺序由 sibling index 决定（越靠前越先绘制、越在下层），
--- 所以把各层按 orderInLayer 升序创建，天然形成"远景在下、近景在上"的叠放。
---
--- 用法（见 UIPlaneBattleView:_BuildStgCallbacks 的 OnLevelLoaded）：
---   local renderer = StgBackgroundRenderer.New(backgroundRootTf)
---   renderer:Setup(cfg, function() return cfg.basicScroll.baseSpeed end)
---   renderer:Update(dt)   -- 每帧
---   renderer:Destroy()
---
---@class StgBackgroundRenderer
local StgBackgroundRenderer = {}
StgBackgroundRenderer.__index = StgBackgroundRenderer

local StgBackgroundLayer = require "Game.STG.Render.StgBackgroundLayer"
local GameObject    = CS.UnityEngine.GameObject
local RectTransform = typeof(CS.UnityEngine.RectTransform)
local Vector2       = CS.UnityEngine.Vector2

local SCREEN_HALF_W = 375
local SCREEN_HEIGHT = 1625

local function IsUnitLayerType(layerType)
    return layerType == "unit" or layerType == "player"
end

--- @param parentTransform userdata 背景根节点（UIPlaneBattleView 的 BackgroundRoot）
function StgBackgroundRenderer.New(parentTransform)
    local self = setmetatable({}, StgBackgroundRenderer)
    self.parentTf = parentTransform
    self.layers = {}
    self.unitRootGo = nil
    self.unitRootTf = nil
    self:_EnsureUnitRoot()
    return self
end

--- 单位层根节点：玩家/怪/门/桶/子弹挂这里。清展示层时不销毁，避免把主机一起清掉。
function StgBackgroundRenderer:_EnsureUnitRoot()
    if self.unitRootTf ~= nil and not IsNull(self.unitRootTf) then
        return self.unitRootTf
    end
    if self.parentTf == nil or IsNull(self.parentTf) then
        return nil
    end
    local go = GameObject("UnitLayer", RectTransform)
    go.transform:SetParent(self.parentTf, false)
    local rt = go:GetComponent(RectTransform)
    rt.anchorMin = Vector2(0.5, 0)
    rt.anchorMax = Vector2(0.5, 0)
    rt.pivot     = Vector2(0.5, 0)
    rt.anchoredPosition = Vector2(0, 0)
    rt.sizeDelta = Vector2(SCREEN_HALF_W * 2, SCREEN_HEIGHT)
    self.unitRootGo = go
    self.unitRootTf = go.transform
    return self.unitRootTf
end

function StgBackgroundRenderer:GetUnitRoot()
    return self:_EnsureUnitRoot()
end

--- 按关卡配置重建所有背景层（重进关卡时会再调一次，内部先清旧层）
--- @param cfg table StgLevelConfig.Load 的返回值
--- @param scrollSpeedProvider fun():number 当前基础滚动速度（像素/秒）
function StgBackgroundRenderer:Setup(cfg, scrollSpeedProvider)
    self:ClearLayers()

    if cfg == nil or cfg.backgroundLayers == nil or #cfg.backgroundLayers == 0 then
        -- 没配背景层是合法情况（比如纯黑底关卡），不报错，只记一行便于排查"为什么没背景"
        Logger.Log('#STG# 关卡未配置背景层 levelId=' .. tostring(cfg and cfg.levelId))
        self:_EnsureUnitRoot()
        return
    end

    -- 按 orderInLayer 升序：小的先建（sibling index 靠前）= 画在下层 = 远景
    -- 复制一份再排序，不改动 StgLevelConfig 的缓存表（cfg 是跨关卡复用的缓存对象）
    local sorted = {}
    for _, layer in ipairs(cfg.backgroundLayers) do
        table.insert(sorted, layer)
    end
    table.sort(sorted, function(a, b)
        return (tonumber(a.orderInLayer) or 0) < (tonumber(b.orderInLayer) or 0)
    end)

    local unitOrder = nil
    for _, layerCfg in ipairs(sorted) do
        if IsUnitLayerType(layerCfg.layerType) then
            unitOrder = tonumber(layerCfg.orderInLayer) or 0
            Logger.Log('#STG# 单位层 order=' .. tostring(unitOrder)
                .. ' name=' .. tostring(layerCfg.layerName))
        else
            local layer = StgBackgroundLayer.New(self.parentTf, layerCfg, scrollSpeedProvider)
            table.insert(self.layers, layer)
            local firstTile = layerCfg.tileSpritePaths and layerCfg.tileSpritePaths[1] or ""
            Logger.Log('#STG# 背景层创建 layerId=' .. tostring(layerCfg.layerId)
                .. ' name=' .. tostring(layerCfg.layerName)
                .. ' order=' .. tostring(layerCfg.orderInLayer)
                .. ' tileLoop=' .. tostring(layerCfg.useTileLoop)
                .. ' tiles=' .. tostring(layerCfg.tileSpritePaths and #layerCfg.tileSpritePaths or 0)
                .. ' firstTile=' .. tostring(firstTile)
                .. ' scatter=' .. tostring(layerCfg.enableScatterSpawn)
                .. ' rules=' .. tostring(layerCfg.scatterRules and #layerCfg.scatterRules or 0))
        end
    end

    self:_EnsureUnitRoot()
    if self.unitRootTf ~= nil and not IsNull(self.unitRootTf) then
        if unitOrder == nil then
            unitOrder = #sorted
        end
        self.unitRootTf:SetSiblingIndex(unitOrder)
    end

    Logger.Log('#STG# 背景层就绪 levelId=' .. tostring(cfg.levelId)
        .. ' displayLayers=' .. #self.layers
        .. ' unitOrder=' .. tostring(unitOrder))
end

function StgBackgroundRenderer:Update(dt)
    for _, layer in ipairs(self.layers) do
        layer:Update(dt)
    end
end

--- 清空所有层但保留 renderer 自身（可继续 Setup 重建）。
--- 供 View 在切换关卡/退回选关时复位背景表现，语义上区别于 Destroy 的"整个不要了"。
function StgBackgroundRenderer:ClearLayers()
    for _, layer in ipairs(self.layers) do
        layer:Destroy()
    end
    self.layers = {}
end

function StgBackgroundRenderer:Destroy()
    self:ClearLayers()
    if self.unitRootGo ~= nil and not IsNull(self.unitRootGo) then
        self.unitRootGo:Destroy()
    end
    self.unitRootGo = nil
    self.unitRootTf = nil
    self.parentTf = nil
end

return StgBackgroundRenderer
