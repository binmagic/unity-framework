// [[
// [INPUT]: UnityEditor/UGUI/TextMeshPro API 与 Assets/Main/Fonts/NotoSansSC-Bold SDF.asset
// [OUTPUT]: 生成 Assets/Main/Prefabs/UI/PangMen 下的 Story/Lobby/Levels/Ready/Battle/Idle/Master/Codex/Settings/Market 预制体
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
        SavePrefab(BuildBattle(), "PangMenBattle");
        SavePrefab(BuildIdle(), "PangMenIdle");
        SavePrefab(BuildMaster(), "PangMenMaster");
        SavePrefab(BuildCodex(), "PangMenCodex");
        SavePrefab(BuildSettings(), "PangMenSettings");
        SavePrefab(BuildMarket(), "PangMenMarket");

        AssetDatabase.SaveAssets();
        AssetDatabase.Refresh();
        Debug.Log("PangMen UI: generated 10 prefabs at " + RootDir);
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

    private static RectTransform PlaceCentered(GameObject go, Transform parent, float w, float h)
    {
        var rt = go.GetComponent<RectTransform>();
        rt.SetParent(parent, false);
        rt.anchorMin = new Vector2(0.5f, 0.5f);
        rt.anchorMax = new Vector2(0.5f, 0.5f);
        rt.pivot = new Vector2(0.5f, 0.5f);
        rt.anchoredPosition = Vector2.zero;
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

    private static TMP_InputField AddInput(string name, Transform parent, float x, float y, float w, float h,
        string placeholderText, float fontSize = 24f, bool multiline = false)
    {
        var go = NewUI(name, parent);
        Place(go, parent, x, y, w, h);
        go.SetActive(false);
        var bg = AddImage(go, PanelColor2);
        var input = go.AddComponent<TMP_InputField>();
        input.targetGraphic = bg;
        if (multiline)
        {
            input.contentType = TMP_InputField.ContentType.Standard;
            input.lineType = TMP_InputField.LineType.MultiLineSubmit;
            input.characterLimit = 0;
        }
        else
        {
            input.contentType = TMP_InputField.ContentType.IntegerNumber;
            input.lineType = TMP_InputField.LineType.SingleLine;
            input.characterLimit = 4;
        }
        input.richText = false;

        var area = NewUI("TextArea", go.transform);
        var areaRt = Place(area, go.transform, 15, 10, w - 30, h - 20);
        area.AddComponent<RectMask2D>();

        var textGo = NewUI("Text", area.transform);
        Stretch(textGo);
        var text = textGo.AddComponent<TextMeshProUGUI>();
        text.font = _font;
        text.text = "";
        text.fontSize = fontSize;
        text.color = TextColor;
        text.alignment = multiline ? TextAlignmentOptions.TopLeft : TextAlignmentOptions.Left;
        text.enableWordWrapping = multiline;
        text.raycastTarget = false;

        var placeholderGo = NewUI("Placeholder", area.transform);
        Stretch(placeholderGo);
        var placeholder = placeholderGo.AddComponent<TextMeshProUGUI>();
        placeholder.font = _font;
        placeholder.text = placeholderText;
        placeholder.fontSize = fontSize;
        placeholder.color = MutedColor;
        placeholder.alignment = multiline ? TextAlignmentOptions.TopLeft : TextAlignmentOptions.Left;
        placeholder.enableWordWrapping = multiline;
        placeholder.raycastTarget = false;

        input.textViewport = areaRt;
        input.textComponent = text;
        input.placeholder = placeholder;
        go.SetActive(true);
        return input;
    }

    private static Slider AddSlider(string name, Transform parent, float x, float y, float w, float h)
    {
        var go = NewUI(name, parent);
        Place(go, parent, x, y, w, h);
        go.SetActive(false);
        var bg = AddImage(go, new Color(0.20f, 0.26f, 0.32f, 1f));
        var slider = go.AddComponent<Slider>();
        slider.direction = Slider.Direction.LeftToRight;
        slider.minValue = 0f;
        slider.maxValue = 1f;
        slider.wholeNumbers = false;

        var fillArea = NewUI("FillArea", go.transform);
        Place(fillArea, go.transform, 0, h * 0.35f, w, h * 0.3f);
        var fill = NewUI("Fill", fillArea.transform);
        var fillRt = fill.GetComponent<RectTransform>();
        fillRt.anchorMin = new Vector2(0, 0);
        fillRt.anchorMax = new Vector2(0, 1);
        fillRt.pivot = new Vector2(0, 0.5f);
        fillRt.offsetMin = Vector2.zero;
        fillRt.offsetMax = Vector2.zero;
        AddImage(fill, ButtonColor, false);
        slider.fillRect = fillRt;

        var handleArea = NewUI("HandleSlideArea", go.transform);
        Place(handleArea, go.transform, 0, 0, w, h);
        var handle = NewUI("Handle", handleArea.transform);
        var handleRt = handle.GetComponent<RectTransform>();
        handleRt.anchorMin = new Vector2(0, 0);
        handleRt.anchorMax = new Vector2(0, 1);
        handleRt.pivot = new Vector2(0.5f, 0.5f);
        handleRt.sizeDelta = new Vector2(30, 0);
        handleRt.anchoredPosition = Vector2.zero;
        var handleImage = AddImage(handle, GoldColor);
        slider.handleRect = handleRt;
        slider.targetGraphic = handleImage;

        go.SetActive(true);
        slider.value = 0.5f;
        return slider;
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

    private static GameObject BuildBattle()
    {
        var root = NewRoot("PangMenBattle");

        var board = NewUI("Board", root.transform);
        Place(board, root.transform, 0, 220, 750, 1114);
        var raw = board.AddComponent<RawImage>();
        raw.color = Color.white;
        raw.raycastTarget = true;
        board.AddComponent<PangMenBattleBoard>();
        board.AddComponent<UIEventTrigger>();

        var hud = NewUI("Hud", root.transform);
        Place(hud, root.transform, 0, 0, 750, 220);
        AddImage(hud, new Color(0.02f, 0.03f, 0.04f, 0.88f));
        AddButton("QuitBtn", hud.transform, "退出", 20, 20, 110, 60, ButtonAltColor, 26f);
        AddText("TimerText", hud.transform, "00:00", 140, 20, 140, 50, 30, TextColor, TextAlignmentOptions.Center);
        AddText("PhaseText", hud.transform, "抢房", 280, 20, 260, 50, 26, GoldColor, TextAlignmentOptions.Center);
        AddButton("SpeedBtn", hud.transform, "×1", 550, 20, 180, 60, ButtonAltColor, 26f);
        AddText("LingText", hud.transform, "灵渣：0", 20, 80, 220, 40, 24, TextColor);
        AddText("ShenText", hud.transform, "灵香灰：0", 250, 80, 220, 40, 24, TextColor);
        AddText("RoomText", hud.transform, "未入住", 480, 80, 250, 40, 24, TextColor);
        AddText("DetailText", hud.transform, "", 20, 125, 710, 40, 22, MutedColor);
        AddText("ToastText", hud.transform, "", 20, 170, 710, 40, 22, GoldColor, TextAlignmentOptions.Center);

        var joy = NewUI("JoystickArea", root.transform);
        Place(joy, root.transform, 20, 954, 360, 360);
        AddImage(joy, new Color(0f, 0f, 0f, 0f), true);
        var joyBase = NewUI("JoystickBase", joy.transform);
        PlaceCentered(joyBase, joy.transform, 220, 220);
        AddImage(joyBase, new Color(0.2f, 0.3f, 0.4f, 0.35f), false);
        var joyHandle = NewUI("JoystickHandle", joy.transform);
        PlaceCentered(joyHandle, joy.transform, 80, 80);
        AddImage(joyHandle, new Color(0.7f, 0.8f, 0.9f, 0.6f), false);

        AddButton("RepairBtn", root.transform, "修复", 520, 1150, 200, 80, ButtonAltColor, 26f);
        AddButton("ZoomInBtn", root.transform, "放大", 520, 1060, 95, 70, ButtonAltColor, 22f);
        AddButton("ZoomOutBtn", root.transform, "缩小", 625, 1060, 95, 70, ButtonAltColor, 22f);
        AddButton("CenterBtn", root.transform, "回中", 520, 1240, 200, 70, ButtonAltColor, 24f);

        BuildBuildPanel(root.transform);
        BuildUpgradePanel(root.transform);
        BuildResultPanel(root.transform);
        return root;
    }

    private static GameObject BuildIdle()
    {
        var root = NewRoot("PangMenIdle");
        AddText("TitleText", root.transform, "枯坐修行", 0, 80, 750, 90, 48, GoldColor, TextAlignmentOptions.Center);
        AddText("RateText", root.transform, "", 40, 190, 670, 60, 22, MutedColor);
        AddText("BalanceText", root.transform, "", 40, 255, 670, 50, 24, TextColor);

        var panel = NewUI("Panel", root.transform);
        Place(panel, root.transform, 40, 320, 670, 820);
        AddImage(panel, new Color(0.07f, 0.10f, 0.13f, 0.98f));

        var running = NewUI("RunningPanel", panel.transform);
        Place(running, panel.transform, 20, 90, 630, 300);
        var progressBg = NewUI("ProgressBg", running.transform);
        Place(progressBg, running.transform, 0, 0, 630, 30);
        AddImage(progressBg, PanelColor2, false);
        var progressFill = NewUI("ProgressFill", progressBg.transform);
        Place(progressFill, progressBg.transform, 0, 0, 630, 30);
        var fillImg = AddImage(progressFill, ButtonColor, false);
        fillImg.type = Image.Type.Filled;
        fillImg.fillMethod = Image.FillMethod.Horizontal;
        fillImg.fillAmount = 0f;
        AddText("ProgressText", running.transform, "", 0, 40, 630, 40, 22, TextColor);
        AddText("ClaimText", running.transform, "", 0, 85, 630, 70, 22, TextColor);
        AddText("RunningWarnText", running.transform, "", 0, 155, 630, 50, 22, GoldColor);
        AddButton("ClaimBtn", running.transform, "", 0, 210, 300, 80, ButtonColor, 26f);
        AddButton("CancelBtn", running.transform, "取消挂机", 330, 210, 300, 80, ButtonAltColor, 26f);
        running.SetActive(false);

        var start = NewUI("StartPanel", panel.transform);
        Place(start, panel.transform, 20, 90, 630, 550);
        AddText("StartWarnText", start.transform, "", 0, 0, 630, 60, 22, MutedColor);
        AddButton("Preset1Btn", start.transform, "15 分钟", 0, 80, 140, 70, ButtonAltColor, 24f);
        AddButton("Preset2Btn", start.transform, "30 分钟", 158, 80, 140, 70, ButtonAltColor, 24f);
        AddButton("Preset3Btn", start.transform, "1 小时", 316, 80, 140, 70, ButtonAltColor, 24f);
        AddButton("Preset4Btn", start.transform, "2 小时", 474, 80, 140, 70, ButtonAltColor, 24f);
        AddText("CustomLabel", start.transform, "自定义", 0, 160, 120, 60, 22, MutedColor);
        AddInput("CustomInput", start.transform, 130, 160, 220, 60, "分钟", 24f);
        AddText("PreviewText", start.transform, "", 0, 230, 630, 110, 24, TextColor);
        AddButton("StartBtn", start.transform, "开始挂机", 0, 340, 630, 90, ButtonColor, 30f);
        AddButton("UntilBtn", start.transform, "直到灵石耗光", 0, 440, 630, 90, ButtonAltColor, 28f);

        AddButton("CloseBtn", root.transform, "关闭", 275, 1180, 200, 80, ButtonAltColor, 28f);
        AddText("ToastText", root.transform, "", 40, 1250, 670, 50, 22, GoldColor, TextAlignmentOptions.Center);
        return root;
    }

    private static GameObject BuildMaster()
    {
        var root = NewRoot("PangMenMaster");
        AddText("TitleText", root.transform, "师父", 0, 40, 750, 80, 44, GoldColor, TextAlignmentOptions.Center);
        AddButton("CloseBtn", root.transform, "关闭", 610, 50, 120, 60, ButtonAltColor, 24f);

        var logArea = NewUI("LogArea", root.transform);
        Place(logArea, root.transform, 25, 140, 700, 880);
        AddImage(logArea, PanelColor);
        logArea.AddComponent<RectMask2D>();
        AddText("LogText", logArea.transform, "", 15, 15, 670, 850, 24, TextColor, TextAlignmentOptions.TopLeft);

        AddButton("Question1Btn", root.transform, "", 75, 1050, 600, 80, PanelColor2, 24f);
        AddButton("Question2Btn", root.transform, "", 75, 1140, 600, 80, PanelColor2, 24f);
        AddButton("Question3Btn", root.transform, "", 75, 1230, 600, 80, PanelColor2, 24f);
        AddButton("Question4Btn", root.transform, "", 75, 1320, 600, 80, PanelColor2, 24f);
        AddButton("DoneBtn", root.transform, "没有了", 75, 1410, 600, 80, ButtonAltColor, 28f);
        return root;
    }

    private static GameObject BuildCodex()
    {
        var root = NewRoot("PangMenCodex");
        AddText("TitleText", root.transform, "图鉴", 0, 40, 750, 80, 44, GoldColor, TextAlignmentOptions.Center);
        AddButton("BackBtn", root.transform, "返回", 610, 50, 120, 60, ButtonAltColor, 24f);

        AddButton("Tab1Btn", root.transform, "", 40, 140, 210, 70, PanelColor2, 26f);
        AddButton("Tab2Btn", root.transform, "", 270, 140, 210, 70, PanelColor2, 26f);
        AddButton("Tab3Btn", root.transform, "", 500, 140, 210, 70, PanelColor2, 26f);

        for (int i = 1; i <= 20; i++)
        {
            int row = (i - 1) / 4;
            int col = (i - 1) % 4;
            float x = 40f + col * 170f;
            float y = 230f + row * 170f;
            var card = AddButton("Card" + i + "Btn", root.transform, "", x, y, 160, 160, PanelColor2, 20f);
            var cardLabel = card.transform.Find("Text").GetComponent<TextMeshProUGUI>();
            cardLabel.enableWordWrapping = true;
            cardLabel.fontSize = 18f;
        }

        AddText("EmptyText", root.transform, "", 40, 1110, 670, 60, 22, MutedColor, TextAlignmentOptions.Center);

        var detailMask = NewUI("DetailMask", root.transform);
        Stretch(detailMask);
        var maskBtn = AddButton("DetailMaskBtn", detailMask.transform, "", 0, 0, 750, 1625,
            new Color(0, 0, 0, 0.72f), 1f);
        Stretch(maskBtn.gameObject);
        var box = NewUI("DetailBox", detailMask.transform);
        Place(box, detailMask.transform, 100, 460, 550, 620);
        AddImage(box, PanelColor2);
        AddText("DetailTitle", box.transform, "", 20, 20, 510, 70, 32, GoldColor, TextAlignmentOptions.Center);
        AddText("DetailIcon", box.transform, "", 20, 110, 120, 120, 48, TextColor, TextAlignmentOptions.Center);
        AddText("DetailDesc", box.transform, "", 150, 110, 380, 220, 22, TextColor, TextAlignmentOptions.TopLeft);
        AddText("DetailMeta", box.transform, "", 20, 350, 510, 100, 20, MutedColor, TextAlignmentOptions.TopLeft);
        AddButton("DetailCloseBtn", box.transform, "关闭", 140, 520, 270, 70, ButtonAltColor, 26f);
        detailMask.SetActive(false);
        return root;
    }

    private static GameObject BuildMarket()
    {
        var root = NewRoot("PangMenMarket");
        AddText("TitleText", root.transform, "坊市", 30, 18, 360, 68, 44, GoldColor, TextAlignmentOptions.Left);
        AddText("LingText", root.transform, "", 380, 18, 260, 68, 26, TextColor, TextAlignmentOptions.TopRight);
        AddText("BagInfoText", root.transform, "", 30, 94, 690, 44, 20, MutedColor, TextAlignmentOptions.Left);
        AddButton("CloseBtn", root.transform, "×", 650, 18, 70, 68, ButtonAltColor, 32f);

        var tabs = NewUI("TabsPanel", root.transform);
        Place(tabs, root.transform, 30, 150, 690, 70);
        AddImage(tabs, PanelColor);
        for (int i = 1; i <= 4; i++)
        {
            AddButton("Tab" + i + "Btn", tabs.transform, "", 10 + (i - 1) * 170, 5, 160, 60, ButtonAltColor, 26f);
        }

        var shelf = NewUI("ShelfPanel", root.transform);
        Place(shelf, root.transform, 30, 235, 690, 370);
        AddImage(shelf, PanelColor);
        AddText("ShelfTitle", shelf.transform, "货架", 18, 6, 640, 36, 22, TextColor, TextAlignmentOptions.Left);
        for (int i = 1; i <= 6; i++)
        {
            int col = (i - 1) % 3;
            int row = (i - 1) / 3;
            AddMarketShelfCard(shelf.transform, "Shelf" + i + "Btn", 15 + col * 225, 48 + row * 160, 205, 150);
        }

        var staging = NewUI("StagingPanel", root.transform);
        Place(staging, root.transform, 30, 620, 690, 155);
        AddImage(staging, PanelColor);
        AddText("StagingTitle", staging.transform, "暂存", 18, 6, 640, 32, 22, TextColor, TextAlignmentOptions.Left);
        for (int i = 1; i <= 3; i++)
        {
            AddButton("Staging" + i + "Btn", staging.transform, "", 15 + (i - 1) * 225, 42, 205, 100, PanelColor2, 22f);
        }

        AddText("BagTitle", root.transform, "储物袋", 180, 785, 390, 40, 22, GoldColor, TextAlignmentOptions.Center);
        AddMarketBagViewport(root.transform);

        var temp = NewUI("TempPanel", root.transform);
        Place(temp, root.transform, 30, 1216, 690, 125);
        AddImage(temp, PanelColor);
        AddText("TempTitle", temp.transform, "临时袋子", 18, 6, 640, 32, 22, TextColor, TextAlignmentOptions.Left);
        for (int i = 1; i <= 3; i++)
        {
            AddButton("Temp" + i + "Btn", temp.transform, "", 15 + (i - 1) * 225, 38, 205, 78, PanelColor2, 20f);
        }

        AddText("WarnText", root.transform, "", 180, 1190, 390, 24, 18, GoldColor, TextAlignmentOptions.Center);

        var foot = NewUI("FootPanel", root.transform);
        Place(foot, root.transform, 30, 1342, 690, 100);
        AddImage(foot, PanelColor);
        AddButton("RefreshBtn", foot.transform, "刷新", 10, 8, 205, 64, ButtonColor, 22f);
        AddButton("UpgradeBtn", foot.transform, "升级", 240, 8, 205, 64, ButtonColor, 22f);
        AddButton("ArrangeBtn", foot.transform, "一键整理", 470, 8, 205, 64, ButtonAltColor, 22f);
        AddText("FootTip", foot.transform, "", 12, 74, 666, 26, 15, MutedColor, TextAlignmentOptions.Left);

        var modalMask = NewUI("ModalMask", root.transform);
        Stretch(modalMask);
        AddImage(modalMask, new Color(0, 0, 0, 0.78f));
        AddButton("ModalMaskBtn", modalMask.transform, "", 0, 0, 750, 1625, new Color(0, 0, 0, 0.01f), 1f);
        var modalBox = NewUI("ModalBox", modalMask.transform);
        Place(modalBox, modalMask.transform, 65, 390, 620, 840);
        AddImage(modalBox, PanelColor2);
        AddText("ModalTitle", modalBox.transform, "", 30, 18, 480, 64, 34, GoldColor, TextAlignmentOptions.Left);
        AddButton("ModalCloseBtn", modalBox.transform, "×", 530, 18, 70, 64, ButtonAltColor, 32f);
        AddText("ModalBody", modalBox.transform, "", 30, 90, 560, 480, 22, TextColor, TextAlignmentOptions.TopLeft);
        AddSlider("ModalSlider", modalBox.transform, 30, 585, 560, 50);
        AddText("ModalSliderLabel", modalBox.transform, "", 30, 640, 560, 34, 22, MutedColor, TextAlignmentOptions.Center);
        AddButton("ModalBtn1", modalBox.transform, "", 30, 700, 170, 80, ButtonColor, 22f);
        AddButton("ModalBtn2", modalBox.transform, "", 225, 700, 170, 80, ButtonAltColor, 22f);
        AddButton("ModalBtn3", modalBox.transform, "", 420, 700, 170, 80, ButtonColor, 22f);
        modalMask.SetActive(false);

        AddText("ToastText", root.transform, "", 30, 1510, 690, 60, 22, GoldColor, TextAlignmentOptions.Center);
        return root;
    }

    private static void AddMarketShelfCard(Transform parent, string name, float x, float y, float w, float h)
    {
        var card = AddButton(name, parent, "", x, y, w, h, PanelColor2, 20f);
        var label = card.transform.Find("Text");
        if (label != null)
        {
            Object.DestroyImmediate(label.gameObject);
        }
        AddText("Name", card.transform, "", 10, 8, w - 20, 44, 20, TextColor, TextAlignmentOptions.Left);
        AddText("Price", card.transform, "", 10, 52, w - 20, 28, 16, GoldColor, TextAlignmentOptions.Left);
        AddText("Stock", card.transform, "", 10, 84, w - 20, 56, 14, MutedColor, TextAlignmentOptions.TopLeft);
    }

    private static void AddMarketBagViewport(Transform root)
    {
        var bagViewport = NewUI("BagViewport", root);
        Place(bagViewport, root, 180, 840, 390, 350);
        AddImage(bagViewport, new Color(0.07f, 0.10f, 0.13f, 0.92f));

        var viewport = NewUI("Viewport", bagViewport.transform);
        Stretch(viewport);
        AddImage(viewport, new Color(0, 0, 0, 0), false);
        viewport.AddComponent<RectMask2D>();

        var content = NewUI("Content", viewport.transform);
        Place(content, viewport.transform, 15, 0, 360, 780);
        for (int i = 1; i <= 78; i++)
        {
            AddMarketBagCell(content.transform, i);
        }

        var scroll = bagViewport.AddComponent<ScrollRect>();
        scroll.viewport = viewport.GetComponent<RectTransform>();
        scroll.content = content.GetComponent<RectTransform>();
        scroll.horizontal = false;
        scroll.vertical = true;
        scroll.movementType = ScrollRect.MovementType.Clamped;
        scroll.inertia = true;
        scroll.scrollSensitivity = 25f;
    }

    private static void AddMarketBagCell(Transform parent, int index)
    {
        int col = (index - 1) % 6;
        int row = (index - 1) / 6;
        var cell = AddButton("Cell" + index, parent, "", col * 60, row * 60, 60, 60, new Color(0.14f, 0.18f, 0.22f, 1f), 14f);
        var label = cell.transform.Find("Text");
        if (label != null)
        {
            Object.DestroyImmediate(label.gameObject);
        }
        AddText("Label", cell.transform, "", 2, 4, 56, 52, 14, MutedColor, TextAlignmentOptions.Center);
    }

    private static GameObject BuildSettings()
    {
        var root = NewRoot("PangMenSettings");
        AddText("TitleText", root.transform, "设置", 0, 20, 750, 60, 44, GoldColor, TextAlignmentOptions.Center);
        AddButton("CloseBtn", root.transform, "×", 660, 20, 70, 70, ButtonAltColor, 38f);

        var home = NewUI("HomePanel", root.transform);
        Stretch(home);
        AddSettingsCard(home.transform, "SoundCard", "声音", 20, 120);
        AddSettingsCard(home.transform, "FeelCard", "体验", 340, 120);
        AddSettingsCard(home.transform, "SaveCard", "存档", 20, 300);
        AddSettingsCard(home.transform, "AboutCard", "关于", 340, 300);
        AddText("StatsText", home.transform, "", 40, 500, 670, 60, 22, MutedColor, TextAlignmentOptions.Center);

        var sound = NewUI("SoundPage", root.transform);
        Stretch(sound);
        AddButton("BackBtn", sound.transform, "‹ 设置", 20, 100, 160, 60, ButtonAltColor, 24f);
        AddText("PageTitle", sound.transform, "声音", 200, 100, 380, 60, 32, GoldColor);
        AddText("MusicLabel", sound.transform, "背景音乐", 40, 190, 400, 60, 28, TextColor);
        AddButton("MusicSwitchBtn", sound.transform, "已开启", 500, 190, 210, 60, ButtonAltColor, 24f);
        AddText("MusicVolumeLabel", sound.transform, "音乐音量", 40, 270, 350, 50, 24, TextColor);
        AddText("MusicVolumePct", sound.transform, "35%", 590, 270, 120, 50, 24, MutedColor, TextAlignmentOptions.Right);
        AddSlider("MusicVolumeSlider", sound.transform, 40, 330, 670, 50);
        AddText("SfxLabel", sound.transform, "游戏音效", 40, 430, 400, 60, 28, TextColor);
        AddButton("SfxSwitchBtn", sound.transform, "已开启", 500, 430, 210, 60, ButtonAltColor, 24f);
        AddText("SfxVolumeLabel", sound.transform, "音效音量", 40, 510, 350, 50, 24, TextColor);
        AddText("SfxVolumePct", sound.transform, "70%", 590, 510, 120, 50, 24, MutedColor, TextAlignmentOptions.Right);
        AddSlider("SfxVolumeSlider", sound.transform, 40, 570, 670, 50);
        sound.SetActive(false);

        var feel = NewUI("FeelPage", root.transform);
        Stretch(feel);
        AddButton("BackBtn", feel.transform, "‹ 设置", 20, 100, 160, 60, ButtonAltColor, 24f);
        AddText("PageTitle", feel.transform, "体验", 200, 100, 380, 60, 32, GoldColor);
        AddText("VibrateLabel", feel.transform, "震动反馈", 40, 190, 400, 60, 28, TextColor);
        AddText("VibrateNote", feel.transform, "手机震一下；桌面浏览器无效", 40, 245, 430, 50, 20, MutedColor);
        AddButton("VibrateSwitchBtn", feel.transform, "已开启", 500, 190, 210, 60, ButtonAltColor, 24f);
        AddText("QualityLabel", feel.transform, "画面", 40, 340, 300, 60, 28, TextColor);
        AddText("QualityNote", feel.transform, "流畅＝省电，降低渲染分辨率，低端机更稳", 40, 395, 670, 80, 20, MutedColor);
        AddButton("QualityHighBtn", feel.transform, "", 40, 490, 320, 80, ButtonAltColor, 26f);
        AddButton("QualityLowBtn", feel.transform, "", 380, 490, 320, 80, ButtonAltColor, 26f);
        AddText("GuideLabel", feel.transform, "师父引导", 40, 620, 430, 60, 28, TextColor);
        AddButton("GuideSwitchBtn", feel.transform, "已开启", 500, 620, 210, 60, ButtonAltColor, 24f);
        feel.SetActive(false);

        var save = NewUI("SavePage", root.transform);
        Stretch(save);
        AddButton("BackBtn", save.transform, "‹ 设置", 20, 100, 160, 60, ButtonAltColor, 24f);
        AddText("PageTitle", save.transform, "存档", 200, 100, 380, 60, 32, GoldColor);
        AddText("SaveLabel", save.transform, "本机存档", 40, 190, 400, 60, 28, TextColor);
        AddButton("ExportBtn", save.transform, "导出", 40, 260, 200, 80, ButtonColor, 28f);
        AddButton("ImportBtn", save.transform, "导入", 260, 260, 200, 80, ButtonAltColor, 28f);
        AddButton("ResetBtn", save.transform, "重置", 480, 260, 230, 80, new Color(0.55f, 0.22f, 0.22f, 1f), 28f);
        AddText("SaveNote", save.transform, "导出会把设置一起带走，换设备后不必重新调。", 40, 360, 670, 60, 20, MutedColor);
        AddText("ImportHint", save.transform, "把导出的 JSON 粘贴到下方后点击「导入」", 40, 430, 670, 40, 20, MutedColor);
        AddInput("ImportInput", save.transform, 40, 480, 670, 260, "粘贴存档 JSON", 22f, true);
        save.SetActive(false);

        var about = NewUI("AboutPage", root.transform);
        Stretch(about);
        AddButton("BackBtn", about.transform, "‹ 设置", 20, 100, 160, 60, ButtonAltColor, 24f);
        AddText("PageTitle", about.transform, "关于", 200, 100, 380, 60, 32, GoldColor);
        AddButton("TermsBtn", about.transform, "用户协议 ›", 40, 190, 670, 80, ButtonAltColor, 26f);
        AddButton("PrivacyBtn", about.transform, "隐私政策 ›", 40, 280, 670, 80, ButtonAltColor, 26f);
        AddButton("RatingBtn", about.transform, "适龄提示 · 12+ ›", 40, 370, 670, 80, ButtonAltColor, 26f);
        AddButton("FeedbackBtn", about.transform, "问题反馈 ›", 40, 460, 670, 80, ButtonAltColor, 26f);
        AddText("VersionLabel", about.transform, "版本", 40, 580, 300, 50, 24, MutedColor);
        AddText("VersionText", about.transform, "", 590, 580, 120, 50, 24, MutedColor, TextAlignmentOptions.Right);
        about.SetActive(false);

        var docMask = NewUI("DocMask", root.transform);
        Stretch(docMask);
        AddImage(docMask, new Color(0, 0, 0, 0.72f));
        var docMaskBtn = AddButton("DocMaskBtn", docMask.transform, "", 0, 0, 750, 1625,
            new Color(0, 0, 0, 0), 1f);
        Stretch(docMaskBtn.gameObject);
        var docBox = NewUI("DocBox", docMask.transform);
        Place(docBox, docMask.transform, 25, 220, 700, 980);
        AddImage(docBox, PanelColor2);
        AddText("DocTitle", docBox.transform, "", 30, 20, 560, 60, 34, GoldColor, TextAlignmentOptions.Center);
        AddButton("DocCloseBtn", docBox.transform, "×", 610, 15, 70, 60, ButtonAltColor, 34f);
        AddText("DocBody", docBox.transform, "", 30, 100, 640, 760, 22, TextColor);
        AddButton("DocCopyBtn", docBox.transform, "复制信息", 30, 880, 640, 80, ButtonColor, 28f);
        docMask.SetActive(false);

        var confirmMask = NewUI("ConfirmMask", root.transform);
        Stretch(confirmMask);
        AddImage(confirmMask, new Color(0, 0, 0, 0.72f));
        var confirmBox = NewUI("ConfirmBox", confirmMask.transform);
        Place(confirmBox, confirmMask.transform, 75, 500, 600, 420);
        AddImage(confirmBox, PanelColor2);
        AddText("ConfirmText", confirmBox.transform, "", 30, 30, 540, 220, 26, TextColor, TextAlignmentOptions.Center);
        AddButton("ConfirmYesBtn", confirmBox.transform, "确定", 30, 300, 250, 80, ButtonColor, 28f);
        AddButton("ConfirmNoBtn", confirmBox.transform, "取消", 320, 300, 250, 80, ButtonAltColor, 28f);
        confirmMask.SetActive(false);

        AddText("ToastText", root.transform, "", 30, 1430, 690, 70, 24, GoldColor, TextAlignmentOptions.Center);
        return root;
    }

    private static void AddSettingsCard(Transform parent, string name, string title, float x, float y)
    {
        var card = AddButton(name, parent, "", x, y, 300, 160, PanelColor, 24f);
        var label = card.transform.Find("Text");
        if (label != null)
        {
            Object.DestroyImmediate(label.gameObject);
        }
        AddText("Name", card.transform, title, 20, 20, 260, 50, 28, TextColor);
        AddText("Value", card.transform, "", 20, 80, 260, 60, 20, MutedColor);
    }

    private static void BuildBuildPanel(Transform root)
    {
        var panel = NewUI("BuildPanel", root);
        Place(panel, root, 75, 380, 600, 610);
        AddImage(panel, new Color(0.07f, 0.10f, 0.13f, 0.98f));
        AddText("BuildTitle", panel.transform, "建造", 20, 20, 560, 60, 36, GoldColor, TextAlignmentOptions.Center);
        AddBuildRow(panel.transform, 1, 100);
        AddBuildRow(panel.transform, 2, 220);
        AddBuildRow(panel.transform, 3, 340);
        AddButton("BuildCloseBtn", panel.transform, "关闭", 20, 500, 560, 80, ButtonAltColor, 28f);
        panel.SetActive(false);
    }

    private static void AddBuildRow(Transform parent, int index, float y)
    {
        AddButton("Build" + index + "Btn", parent, "", 20, y, 560, 110, PanelColor, 28f);
        var go = parent.Find("Build" + index + "Btn").gameObject;
        var label = go.transform.Find("Text");
        if (label != null)
        {
            Object.DestroyImmediate(label.gameObject);
        }
        AddText("Build" + index + "Name", go.transform, "", 16, 12, 528, 44, 26, TextColor, TextAlignmentOptions.Left);
        AddText("Build" + index + "Cost", go.transform, "", 16, 58, 528, 36, 20, MutedColor);
    }

    private static void BuildUpgradePanel(Transform root)
    {
        var panel = NewUI("UpgradePanel", root);
        Place(panel, root, 75, 400, 600, 610);
        AddImage(panel, new Color(0.07f, 0.10f, 0.13f, 0.98f));
        AddText("UpgradeTitle", panel.transform, "升级", 20, 20, 560, 60, 36, GoldColor, TextAlignmentOptions.Center);
        AddText("UpgradeName", panel.transform, "", 20, 80, 560, 50, 28, TextColor, TextAlignmentOptions.Center);
        AddText("UpgradeCurrent", panel.transform, "", 20, 135, 560, 80, 22, MutedColor);
        AddText("UpgradeNext", panel.transform, "", 20, 220, 560, 80, 22, TextColor);
        AddText("UpgradeCost", panel.transform, "", 20, 305, 560, 50, 22, GoldColor);
        AddText("UpgradeReason", panel.transform, "", 20, 355, 560, 60, 22, MutedColor);
        AddButton("UpgradeBtn", panel.transform, "升级", 20, 420, 560, 90, ButtonColor, 30f);
        AddButton("UpgradeCloseBtn", panel.transform, "关闭", 20, 520, 560, 70, ButtonAltColor, 26f);
        panel.SetActive(false);
    }

    private static void BuildResultPanel(Transform root)
    {
        var panel = NewUI("ResultPanel", root);
        Place(panel, root, 75, 280, 600, 730);
        AddImage(panel, new Color(0.07f, 0.10f, 0.13f, 0.98f));
        AddText("ResultTitle", panel.transform, "结算", 20, 20, 560, 70, 40, GoldColor, TextAlignmentOptions.Center);
        AddText("ResultText", panel.transform, "", 20, 100, 560, 220, 24, TextColor);
        AddText("ResultReward", panel.transform, "", 20, 330, 560, 180, 22, MutedColor);
        AddButton("AgainBtn", panel.transform, "再来一局", 20, 520, 560, 90, ButtonColor, 30f);
        AddButton("LobbyBtn", panel.transform, "返回大厅", 20, 620, 560, 80, ButtonAltColor, 28f);
        panel.SetActive(false);
    }
}
