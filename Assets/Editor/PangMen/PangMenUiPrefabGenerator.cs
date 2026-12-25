// [[
// [INPUT]: UnityEditor/UGUI/TextMeshPro API 与 Assets/Main/Fonts/NotoSansSC-Bold SDF.asset
// [OUTPUT]: 生成 Assets/Main/Prefabs/UI/PangMen 下的 PangMenLobby/Story/Levels/Ready 预制体
// [POS]: P3 阶段 PangMen UI 预制体生成器；批量模式入口 PangMenUiPrefabGenerator.GenerateAll
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
// ]]
using TMPro;
using UnityEditor;
using UnityEngine;
using UnityEngine.UI;

public static class PangMenUiPrefabGenerator
{
    private const string RootDir = "Assets/Main/Prefabs/UI/PangMen";
    private const string FontPath = "Assets/Main/Fonts/NotoSansSC-Bold SDF.asset";
    private static TMP_FontAsset _font;

    private static readonly Color BgColor = new Color(0.055f, 0.075f, 0.10f, 1f);
    private static readonly Color PanelColor = new Color(0.10f, 0.14f, 0.18f, 1f);
    private static readonly Color PanelColor2 = new Color(0.14f, 0.20f, 0.26f, 1f);
    private static readonly Color ButtonColor = new Color(0.18f, 0.38f, 0.52f, 1f);
    private static readonly Color ButtonAltColor = new Color(0.30f, 0.28f, 0.42f, 1f);
    private static readonly Color TextColor = new Color(0.92f, 0.94f, 0.96f, 1f);
    private static readonly Color MutedColor = new Color(0.62f, 0.68f, 0.74f, 1f);
    private static readonly Color GoldColor = new Color(0.95f, 0.78f, 0.38f, 1f);

    [MenuItem("PangMen/Generate UI Prefabs")]
    public static void GenerateAll()
    {
        _font = AssetDatabase.LoadAssetAtPath<TMP_FontAsset>(FontPath);
        if (_font == null)
        {
            Debug.LogError("PangMen UI: font asset not found: " + FontPath);
            return;
        }

        EnsureFolder();
        SavePrefab(BuildLobby(), "PangMenLobby");
        SavePrefab(BuildStory(), "PangMenStory");
        SavePrefab(BuildLevels(), "PangMenLevels");
        SavePrefab(BuildReady(), "PangMenReady");

        AssetDatabase.SaveAssets();
        AssetDatabase.Refresh();
        Debug.Log("PangMen UI: generated 4 prefabs at " + RootDir);
    }

    private static void EnsureFolder()
    {
        if (!AssetDatabase.IsValidFolder("Assets/Main/Prefabs/UI/PangMen"))
        {
            if (!AssetDatabase.IsValidFolder("Assets/Main/Prefabs/UI"))
            {
                AssetDatabase.CreateFolder("Assets/Main/Prefabs", "UI");
            }
            AssetDatabase.CreateFolder("Assets/Main/Prefabs/UI", "PangMen");
        }
    }

    private static void SavePrefab(GameObject root, string name)
    {
        string path = RootDir + "/" + name + ".prefab";
        PrefabUtility.SaveAsPrefabAsset(root, path);
        Object.DestroyImmediate(root);
    }

    private static GameObject NewUI(string name, Transform parent)
    {
        var go = new GameObject(name, typeof(RectTransform));
        go.transform.SetParent(parent, false);
        go.layer = 5;
        return go;
    }

    private static RectTransform Stretch(GameObject go)
    {
        var rt = go.GetComponent<RectTransform>();
        rt.anchorMin = Vector2.zero;
        rt.anchorMax = Vector2.one;
        rt.offsetMin = Vector2.zero;
        rt.offsetMax = Vector2.zero;
        rt.pivot = new Vector2(0.5f, 0.5f);
        return rt;
    }

    private static RectTransform Place(GameObject go, Transform parent, float x, float y, float w, float h)
    {
        var rt = go.GetComponent<RectTransform>();
        rt.SetParent(parent, false);
        rt.anchorMin = new Vector2(0f, 1f);
        rt.anchorMax = new Vector2(0f, 1f);
        rt.pivot = new Vector2(0f, 1f);
        rt.anchoredPosition = new Vector2(x, -y);
        rt.sizeDelta = new Vector2(w, h);
        return rt;
    }

    private static Image AddImage(GameObject go, Color color, bool raycast = true)
    {
        var img = go.AddComponent<Image>();
        img.color = color;
        img.raycastTarget = raycast;
        return img;
    }

    private static TextMeshProUGUI AddText(string name, Transform parent, string text, float x, float y, float w, float h,
        float size, Color color, TextAlignmentOptions align = TextAlignmentOptions.TopLeft)
    {
        var go = NewUI(name, parent);
        Place(go, parent, x, y, w, h);
        var tmp = go.AddComponent<TextMeshProUGUI>();
        tmp.font = _font;
        tmp.text = text;
        tmp.fontSize = size;
        tmp.color = color;
        tmp.alignment = align;
        tmp.enableWordWrapping = true;
        tmp.raycastTarget = false;
        tmp.overflowMode = TextOverflowModes.Overflow;
        return tmp;
    }

    private static Button AddButton(string name, Transform parent, string label, float x, float y, float w, float h,
        Color bg, float fontSize = 30f, Color? textColor = null)
    {
        var go = NewUI(name, parent);
        Place(go, parent, x, y, w, h);
        var img = AddImage(go, bg);
        var btn = go.AddComponent<Button>();
        btn.targetGraphic = img;
        btn.transition = Selectable.Transition.ColorTint;
        var cb = btn.colors;
        cb.normalColor = Color.white;
        cb.highlightedColor = new Color(1.08f, 1.08f, 1.08f, 1f);
        cb.pressedColor = new Color(0.82f, 0.82f, 0.82f, 1f);
        cb.selectedColor = Color.white;
        cb.disabledColor = new Color(0.45f, 0.45f, 0.45f, 0.75f);
        btn.colors = cb;

        var labelGo = NewUI("Text", go.transform);
        var rt = Stretch(labelGo);
        var tmp = labelGo.AddComponent<TextMeshProUGUI>();
        tmp.font = _font;
        tmp.text = label;
        tmp.fontSize = fontSize;
        tmp.color = textColor ?? TextColor;
        tmp.alignment = TextAlignmentOptions.Center;
        tmp.enableWordWrapping = false;
        tmp.raycastTarget = false;
        return btn;
    }

    private static GameObject NewRoot(string name)
    {
        var root = new GameObject(name, typeof(RectTransform));
        root.layer = 5;
        Stretch(root);
        AddImage(root, BgColor);
        return root;
    }

    private static GameObject BuildLobby()
    {
        var root = NewRoot("PangMenLobby");
        AddText("TitleText", root.transform, "旁门仙路", 0, 300, 750, 110, 78, TextColor, TextAlignmentOptions.Center);
        AddText("SubTitleText", root.transform, "大道三千，旁门亦可登仙", 0, 410, 750, 50, 26, MutedColor, TextAlignmentOptions.Center);

        var header = NewUI("Header", root.transform);
        Place(header, root.transform, 30, 30, 690, 250);
        AddImage(header, new Color(0.08f, 0.11f, 0.14f, 0.92f));
        AddText("NameText", header.transform, "道友", 24, 18, 420, 56, 40, TextColor);
        AddText("RealmText", header.transform, "尚未选择职业", 24, 76, 640, 40, 28, GoldColor);
        AddText("DaoText", header.transform, "道行：0/60", 24, 120, 640, 40, 26, TextColor);
        AddText("LingShiText", header.transform, "灵石：0", 24, 162, 640, 40, 26, TextColor);
        AddText("JobText", header.transform, "职业：—", 24, 204, 640, 36, 24, MutedColor);

        var avatar = NewUI("Avatar", root.transform);
        Place(avatar, root.transform, 275, 500, 200, 200);
        AddImage(avatar, new Color(0.16f, 0.25f, 0.32f, 1f));
        AddText("AvatarText", avatar.transform, "道", 0, 36, 200, 120, 96, new Color(0.75f, 0.82f, 0.88f, 1f), TextAlignmentOptions.Center);

        AddButton("StartBtn", root.transform, "开始游戏", 125, 760, 500, 112, ButtonColor, 40f);
        AddButton("MarketBtn", root.transform, "坊市", 125, 900, 240, 88, ButtonAltColor);
        AddButton("BagBtn", root.transform, "储物袋", 385, 900, 240, 88, ButtonAltColor);
        AddButton("CodexBtn", root.transform, "图鉴", 125, 1008, 240, 88, ButtonAltColor);
        AddButton("IdleBtn", root.transform, "挂机", 385, 1008, 240, 88, ButtonAltColor);
        AddButton("MasterBtn", root.transform, "师父", 125, 1116, 240, 88, ButtonAltColor);
        AddButton("SettingsBtn", root.transform, "设置", 385, 1116, 240, 88, ButtonAltColor);

        AddText("IdleStatusText", root.transform, "挂机：未开始", 30, 1240, 690, 90, 24, MutedColor);
        AddText("TipText", root.transform, "点击开始游戏，进入黄粱一梦", 30, 1480, 690, 80, 22, MutedColor, TextAlignmentOptions.Center);
        return root;
    }

    private static GameObject BuildStory()
    {
        var root = NewRoot("PangMenStory");
        var rootButton = root.AddComponent<Button>();
        rootButton.targetGraphic = root.GetComponent<Image>();
        rootButton.transition = Selectable.Transition.None;
        AddText("StageText", root.transform, "序章", 40, 40, 670, 60, 30, GoldColor);
        AddText("LineText", root.transform, "……", 40, 130, 670, 620, 34, TextColor);
        AddText("HintText", root.transform, "轻点画面任意处继续", 40, 780, 670, 50, 24, MutedColor, TextAlignmentOptions.Center);
        AddButton("NextBtn", root.transform, "继续", 125, 860, 500, 100, ButtonColor, 34f);
        AddButton("SkipBtn", root.transform, "跳过剧情", 225, 990, 300, 80, ButtonAltColor, 28f);

        var choose = NewUI("ChoosePanel", root.transform);
        Stretch(choose);
        AddImage(choose, new Color(0f, 0f, 0f, 0.78f));
        AddText("ChooseTitle", choose.transform, "择一道传承", 40, 150, 670, 80, 54, TextColor, TextAlignmentOptions.Center);
        AddText("ChooseTip", choose.transform, "", 40, 250, 670, 180, 28, MutedColor);

        AddButton("Job1Btn", choose.transform, "", 125, 450, 500, 170, PanelColor, 32f);
        var job1 = choose.transform.Find("Job1Btn").gameObject;
        SetJobButton(job1, "Job1Name", "Job1Desc");

        AddButton("Job2Btn", choose.transform, "", 125, 640, 500, 170, PanelColor, 32f);
        var job2 = choose.transform.Find("Job2Btn").gameObject;
        SetJobButton(job2, "Job2Name", "Job2Desc");

        AddButton("ConfirmBtn", choose.transform, "就选这条路", 125, 900, 500, 100, ButtonColor, 34f);
        choose.SetActive(false);
        return root;
    }

    private static void SetJobButton(GameObject buttonGo, string nameText, string descText)
    {
        var label = buttonGo.transform.Find("Text");
        if (label != null)
        {
            Object.DestroyImmediate(label.gameObject);
        }
        AddText(nameText, buttonGo.transform, "传承", 20, 18, 460, 60, 36, TextColor, TextAlignmentOptions.Center);
        AddText(descText, buttonGo.transform, "", 20, 82, 460, 76, 22, MutedColor);
    }

    private static GameObject BuildLevels()
    {
        var root = NewRoot("PangMenLevels");
        AddText("TitleText", root.transform, "开始游戏", 0, 50, 750, 80, 50, TextColor, TextAlignmentOptions.Center);
        AddLevelRow(root.transform, "Row1Btn", "Row1Name", "Row1Sub", 170);
        AddLevelRow(root.transform, "Row2Btn", "Row2Name", "Row2Sub", 330);
        AddLevelRow(root.transform, "Row3Btn", "Row3Name", "Row3Sub", 490);
        AddButton("BackBtn", root.transform, "返回", 225, 760, 300, 80, ButtonAltColor, 30f);
        return root;
    }

    private static void AddLevelRow(Transform parent, string row, string nameNode, string subNode, float y)
    {
        AddButton(row, parent, "", 75, y, 600, 140, PanelColor, 30f);
        var go = parent.Find(row).gameObject;
        var label = go.transform.Find("Text");
        if (label != null)
        {
            Object.DestroyImmediate(label.gameObject);
        }
        AddText(nameNode, go.transform, "关卡名", 20, 18, 560, 50, 32, TextColor, TextAlignmentOptions.Center);
        AddText(subNode, go.transform, "", 20, 70, 560, 56, 20, MutedColor);
    }

    private static void AddSeat(Transform parent, int index, float x, float y)
    {
        var seat = NewUI("Seat" + index, parent);
        Place(seat, parent, x, y, 320, 80);
        AddImage(seat, new Color(0.12f, 0.16f, 0.20f, 0.95f));
        AddText("Seat" + index + "Name", seat.transform, "空位", 16, 8, 288, 36, 24, TextColor);
        AddText("Seat" + index + "State", seat.transform, "", 16, 44, 288, 30, 20, MutedColor);
    }

    private static GameObject BuildReady()
    {
        var root = NewRoot("PangMenReady");
        AddText("TitleText", root.transform, "准备", 0, 50, 750, 80, 50, TextColor, TextAlignmentOptions.Center);
        AddText("LevelText", root.transform, "黄粱幻境", 40, 170, 670, 70, 36, GoldColor);
        AddText("ModeText", root.transform, "", 40, 240, 670, 50, 26, MutedColor);
        AddSeat(root.transform, 1, 40, 310);
        AddSeat(root.transform, 2, 390, 310);
        AddSeat(root.transform, 3, 40, 410);
        AddSeat(root.transform, 4, 390, 410);
        AddSeat(root.transform, 5, 40, 510);
        AddSeat(root.transform, 6, 390, 510);
        AddText("MonsterText", root.transform, "", 40, 620, 670, 70, 22, TextColor);
        AddText("RewardText", root.transform, "", 40, 690, 670, 70, 22, TextColor);
        AddText("TipText", root.transform, "准备就绪后进入幻境", 40, 770, 670, 50, 22, MutedColor, TextAlignmentOptions.Center);
        AddButton("StartBtn", root.transform, "准备", 125, 840, 500, 100, ButtonColor, 38f);
        AddButton("BackBtn", root.transform, "返回", 225, 960, 300, 70, ButtonAltColor, 30f);
        return root;
    }
}
