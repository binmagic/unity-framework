// [[
// [INPUT]: 由 Editor/PangMen/PangMenBattleArtBuilder 在导入 H5 美术后生成，引用背景、建筑、角色与怪物精灵表
// [OUTPUT]: 提供 PangMenBattleBoard 所需的贴图、帧网格、方向行序与角色 atlas 帧裁切信息
// [POS]: P3 战斗界面美术索引；替代运行时按路径散装加载，保证资源被 Prefab 直接引用进包
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
// ]]
using System.Collections.Generic;
using UnityEngine;

public class PangMenBattleArt : ScriptableObject
{
    [System.Serializable]
    public class Entry
    {
        public string key;
        public Texture2D texture;
        public int cols = 1;
        public int rows = 1;
        public float fps = 8f;
        public string rowDirs = "";
        public int standbyRow;
        public float height = 1f;
        public float offsetY;
        public bool plan;
        public float planScale = 1f;
        public float planCell = 160f;
        public float planPad = 4f;
        public Rect[] frameUv;
        public Rect uv = new Rect(0f, 0f, 1f, 1f);
    }

    public Texture2D background;
    public Texture2D fog;
    public string defaultSprite = "UI/default.png";
    public string defaultPlayer = "Players/player_move_4dir8f.png";
    public List<Entry> entries = new List<Entry>();
}
