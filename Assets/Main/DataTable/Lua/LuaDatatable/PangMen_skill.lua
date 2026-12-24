-- 本文件由 Tools/PangMenConfig/build-config.mjs 生成，请勿手改。
-- 源表：Tools/PangMenConfig/Configurations/skill.xlsx（旁门仙路 v0.2.73）
local data_table =
{
    ["order"] = {
        101, 102,
    },
    ["index"] = {
    ["id"] = {1, "number"},
    ["name"] = {2, "string"},
    ["desc"] = {3, "string"},
    ["skillType"] = {4, "string"},
    ["skillParams"] = {5, "[]"},
    ["remark"] = {6, "string"},
    },
    ["data"] = {
        [101] = {101, "狂暴", "增加怪物2倍攻击速度持续5秒", "IncreaseMonsterAttackSpeed", "2,5", ""},
        [102] = {102, "震荡", "将以门为中心横5格竖5格共25格内的炮台眩晕3秒", "VertigoTurret", "5,3", ""},
    },
}

return data_table
