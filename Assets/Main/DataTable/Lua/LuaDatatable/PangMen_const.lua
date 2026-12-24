-- 本文件由 Tools/PangMenConfig/build-config.mjs 生成，请勿手改。
-- 源表：Tools/PangMenConfig/Configurations/const.xlsx（旁门仙路 v0.2.73）
local data_table =
{
    ["order"] = {
        "TheGameName", "PrepareSeconds", "RushTimeout", "AiPickDelay", "ChaseSpeed", "CatchRadius", "ChaseRepath", "EscapeHpRatio", "EscapeHealPerSec", "AttackSkillTime", "GiveUpAfterSkill", "CoreBuildingId", "DoorBaseId", "WindFormationRadius", "ProjectileSpeed", "TalismanRange", "AvatarSpeed", "SimTick", "ReadyBotWindow", "ReadyStartDelay", "ViewTileCount", "LobbyJobSlots", "AvatarSpriteHumanOnly", "BagCols", "MarketStagingSlots", "TempBagSlots", "MarketAutoRefreshHours", "MarketAutoRefreshStack", "MarketFreeRefreshPerDay", "MarketRefreshLingShi", "MarketRefreshItemCount", "MarketStockMaterial", "MarketStockOther", "DaoXingName", "DefaultImage",
    },
    ["index"] = {
    ["name"] = {1, "string"},
    ["value"] = {2, "string"},
    ["desc"] = {3, "string"},
    ["remark"] = {4, "string"},
    },
    ["data"] = {
        ["AiPickDelay"] = {"AiPickDelay", "1", "AI开始选房延迟（秒）", ""},
        ["AttackSkillTime"] = {"AttackSkillTime", "20", "怪物攻门多久后释放技能（秒）", ""},
        ["AvatarSpeed"] = {"AvatarSpeed", "5", "角色移动速度（格/秒）", ""},
        ["AvatarSpriteHumanOnly"] = {"AvatarSpriteHumanOnly", "TRUE", "角色移动精灵表是否只给真人用（FALSE 则 AI 座位共用）", ""},
        ["BagCols"] = {"BagCols", "6", "储物袋固定列数（行数由背包表按等级给）", ""},
        ["CatchRadius"] = {"CatchRadius", "0.6", "怪物追击时碰到角色的判定距离（格）", ""},
        ["ChaseRepath"] = {"ChaseRepath", "0.35", "追击时重新寻路的间隔（秒）", ""},
        ["ChaseSpeed"] = {"ChaseSpeed", "6", "怪物追击未入住角色时的移动速度（格/秒，应高于 AvatarSpeed）", ""},
        ["CoreBuildingId"] = {"CoreBuildingId", "10001", "洞府核心建筑id（蒲团，核心身份固定）", ""},
        ["DaoXingName"] = {"DaoXingName", "道行", "道行的显示名（道行是经验，不是道具）", ""},
        ["DefaultImage"] = {"DefaultImage", "default.png", "缺图时的兜底图片，路径相对 Public/Assets/Images/", "局内人物精灵图 / 立绘都缺时，最后用这张图"},
        ["DoorBaseId"] = {"DoorBaseId", "11001", "门建筑基础id", ""},
        ["EscapeHealPerSec"] = {"EscapeHealPerSec", "50", "怪物在出生点每秒回血比例（%最大生命）", ""},
        ["EscapeHpRatio"] = {"EscapeHpRatio", "30", "怪物逃离血量阈值（%最大生命）", ""},
        ["GiveUpAfterSkill"] = {"GiveUpAfterSkill", "5", "技能后多久未破门则放弃换目标（秒）", ""},
        ["LobbyJobSlots"] = {"LobbyJobSlots", "5", "大厅底部职业栏格数（职业不足时补「?」占位）", ""},
        ["MarketAutoRefreshHours"] = {"MarketAutoRefreshHours", "6", "坊市每个页签的自动刷新间隔（小时）", ""},
        ["MarketAutoRefreshStack"] = {"MarketAutoRefreshStack", "3", "坊市每个页签自动刷新最多累计次数", ""},
        ["MarketFreeRefreshPerDay"] = {"MarketFreeRefreshPerDay", "3", "坊市每个页签每日免费手动刷新次数", ""},
        ["MarketRefreshItemCount"] = {"MarketRefreshItemCount", "6", "商店每个页签每次刷新独立抽出的商品件数（每次按权重抽一件，可重复）", ""},
        ["MarketRefreshLingShi"] = {"MarketRefreshLingShi", "10", "坊市每个页签免费次数用完后每次刷新消耗的灵石", ""},
        ["MarketStagingSlots"] = {"MarketStagingSlots", "3", "坊市暂存架格数（买完先落这里，最多几件）", ""},
        ["MarketStockMaterial"] = {"MarketStockMaterial", "99", "灵材类商品每次刷新出来的默认库存（件）", ""},
        ["MarketStockOther"] = {"MarketStockOther", "5", "其他商品每次刷新出来的默认库存（件）", ""},
        ["PrepareSeconds"] = {"PrepareSeconds", "30", "开局准备总时长（秒）：期间可抢房与建造，时间到怪物出现", ""},
        ["ProjectileSpeed"] = {"ProjectileSpeed", "18", "子弹飞行速度（格/秒）", ""},
        ["ReadyBotWindow"] = {"ReadyBotWindow", "2", "准备界面：玩家点「准备」后其他座位全部亮起的最长时长（秒）", ""},
        ["ReadyStartDelay"] = {"ReadyStartDelay", "0.4", "准备界面：全员准备后多久开局（秒）", ""},
        ["RushTimeout"] = {"RushTimeout", "20", "抢房阶段最长秒数，超时后进入准备阶段（不再自动分配空房）", ""},
        ["SimTick"] = {"SimTick", "0.05", "模拟固定步长（秒）；联机与回放的最小时间单位", ""},
        ["TalismanRange"] = {"TalismanRange", "12", "符箓触发射程（格）", ""},
        ["TempBagSlots"] = {"TempBagSlots", "3", "临时背包格数（战局结算时储物袋放不下的物品先放这里，按件占格、与形状无关）", ""},
        ["TheGameName"] = {"TheGameName", "旁门仙路", "游戏的名字", ""},
        ["ViewTileCount"] = {"ViewTileCount", "8", "幻界整场唯一倍率：视口横向格数", ""},
        ["WindFormationRadius"] = {"WindFormationRadius", "1", "疾风阵影响半径（格，切比雪夫距离）", ""},
    },
}

return data_table
