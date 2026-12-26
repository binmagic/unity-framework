// [[
// [INPUT]: PangMenUiKit（主题/节点工厂/九宫格圆角贴图）、PangMenBattleBoard、UIEventTrigger、NotoSansSC-Bold SDF
// [OUTPUT]: Assets/Main/Prefabs/UI/PangMen/PangMenReady.prefab 与 PangMenBattle.prefab（H5 准备/战斗版式）
// [POS]: 准备与战斗两窗的预制体生成器；几何按 H5 480 设计宽 ×1.5625 → 750、设计高 1333.3，节点名严格对齐 PangMenReadyView / PangMenBattleView 的绑定路径
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
// ]]
using TMPro;
using UnityEditor;
using UnityEngine;
using UnityEngine.UI;

public static class PangMenReadyBattlePrefabBuilder
{
    private const string ReadyPath = "Assets/Main/Prefabs/UI/PangMen/PangMenReady.prefab";
    private const string BattlePath = "Assets/Main/Prefabs/UI/PangMen/PangMenBattle.prefab";

    private const float DesignWidth = 750f;
    private const float DesignHeight = 1333.3f;  // H5 480×853.3
    private const float HudHeight = 143.75f;     // H5 92px 顶部 HUD 占位

    // H5 §7 / §8 配色
    private static readonly Color ReadyBgColor = PangMenUiKit.Hex(0x0c0f11);
    private static readonly Color BattleBgColor = PangMenUiKit.Hex(0x07080a);
    private static readonly Color HudBgColor = new Color(6 / 255f, 8 / 255f, 10 / 255f, 0.9f);
    private static readonly Color HudBtnBg = new Color(28 / 255f, 33 / 255f, 38 / 255f, 0.92f);
    private static readonly Color PrimaryBg = PangMenUiKit.Hex(0x3a2f1c);
    private static readonly Color PrimaryBorder = PangMenUiKit.Hex(0x6b5730);
    private static readonly Color SeatBg = PangMenUiKit.Hex(0x171b1f);
    private static readonly Color PhaseGold = PangMenUiKit.Hex(0xc8b06a);
    private static readonly Color GoldRing = new Color(255 / 255f, 224 / 255f, 138 / 255f, 0.4f);
    private static readonly Color GoldHandle = new Color(255 / 255f, 224 / 255f, 138 / 255f, 0.42f);
    private static readonly Color GoldHint = new Color(255 / 255f, 224 / 255f, 138 / 255f, 0.5f);
    private static readonly Color JoyBaseColor = new Color(20 / 255f, 25 / 255f, 30 / 255f, 0.55f);
    private static readonly Color RepairBg = PangMenUiKit.Hex(0x23323a);
    private static readonly Color RepairBorder = PangMenUiKit.Hex(0x3c5a68);
    private static readonly Color RepairText = PangMenUiKit.Hex(0xbfe3f2);
    private static readonly Color ResultScrim = new Color(3 / 255f, 4 / 255f, 5 / 255f, 0.8f);
    private static readonly Color Clear = new Color(1f, 1f, 1f, 0f);

    [MenuItem("PangMen/Generate/PangMenReady Prefab")]
    public static void GenerateReady()
    {
        Save(BuildReady(), ReadyPath);
    }

    [MenuItem("PangMen/Generate/PangMenBattle Prefab")]
    public static void GenerateBattle()
    {
        Save(BuildBattle(), BattlePath);
    }

    [MenuItem("PangMen/Generate/PangMen Ready + Battle Prefabs")]
    public static void GenerateBoth()
    {
        Save(BuildReady(), ReadyPath);
        Save(BuildBattle(), BattlePath);
    }

    private static void Save(GameObject root, string path)
    {
        PrefabUtility.SaveAsPrefabAsset(root, path);
        Object.DestroyImmediate(root);
        Debug.Log("[PangMen] prefab saved: " + path);
    }

    // ---------- 基础积木 ----------

    private static GameObject Root(string name)
    {
        var root = new GameObject(name, typeof(RectTransform));
        root.layer = 5;
        var rt = root.GetComponent<RectTransform>();
        rt.anchorMin = Vector2.zero;
        rt.anchorMax = Vector2.one;
        rt.offsetMin = Vector2.zero;
        rt.offsetMax = Vector2.zero;
        rt.pivot = new Vector2(0.5f, 0.5f);
        rt.localPosition = Vector3.zero;
        return root;
    }

    private static GameObject FullImage(Transform parent, string name, Color color, bool raycast)
    {
        var go = PangMenUiKit.Node(name, parent);
        PangMenUiKit.Stretch(go, parent);
        PangMenUiKit.Img(go, PangMenUiKit.White, color, Image.Type.Simple, raycast);
        return go;
    }

    // H5 通用 HUD 按钮：padding 7 12 / 圆角 8(12.5) / 底 rgba(28,33,38,.92) / 边 #2a3138
    private static PangMenUiKit.ButtonView HudButton(Transform parent, string name, string label,
        Vector2 anchor, Vector2 pos, Vector2 size, float fontSize, Color? textColor = null)
    {
        var view = PangMenUiKit.Button(parent, name, label, anchor, anchor, pos, size,
            "ui_round8", HudBtnBg, PangMenUiKit.Line, fontSize, textColor ?? PangMenUiKit.TextColor,
            TextAlignmentOptions.Center, 0f, 0f, "ui_round8_line");
        view.Button.navigation = new Navigation { mode = Navigation.Mode.None };
        return view;
    }

    // H5 禁用态 opacity .5
    private static void SetDimmed(Selectable selectable, float alpha)
    {
        var colors = selectable.colors;
        colors.disabledColor = new Color(1f, 1f, 1f, alpha);
        selectable.colors = colors;
    }

    // 面板内容按「盒内左上角」定位：锚点统一居中，便于与全屏遮罩同级（Lua 绑定路径要求节点是面板的直接子级）
    private static Vector2 BoxPos(float boxW, float boxH, float x, float y, float w, float h)
    {
        return new Vector2(-boxW * 0.5f + x + w * 0.5f, boxH * 0.5f - y - h * 0.5f);
    }

    private static GameObject PanelRoot(Transform root, string name, Color scrimColor)
    {
        var panel = PangMenUiKit.Node(name, root);
        PangMenUiKit.Stretch(panel, root);
        var scrim = PangMenUiKit.Node("Scrim", panel.transform);
        PangMenUiKit.Stretch(scrim, panel.transform);
        PangMenUiKit.Img(scrim, PangMenUiKit.White, scrimColor, Image.Type.Simple, true);
        panel.SetActive(false);
        return panel;
    }

    // H5 .modal 面板：底 #15181b、边 1px #2a3138、圆角 12(19)
    private static GameObject Box(GameObject panel, float w, float h)
    {
        var box = PangMenUiKit.Node("Box", panel.transform);
        PangMenUiKit.At(box, panel.transform, PangMenUiKit.MC, PangMenUiKit.MC, Vector2.zero, new Vector2(w, h));
        PangMenUiKit.Img(box, PangMenUiKit.Kit("ui_round12"), PangMenUiKit.Panel, Image.Type.Sliced, true);
        PangMenUiKit.Border(box.transform, "BoxBorder", "ui_round12_line", PangMenUiKit.Line);
        return box;
    }

    // ---------- 准备（H5 §7） ----------

    public static GameObject BuildReady()
    {
        PangMenUiKit.Init();
        var root = Root("PangMenReady");
        FullImage(root.transform, "Bg", ReadyBgColor, true);

        // 顶栏：左「退出」HUD 按钮 + 中间模式文本楷体 19(29.7) 字距 2(3.1)
        HudButton(root.transform, "BackBtn", "退出", PangMenUiKit.TL,
            new Vector2(18.75f, -18.75f), new Vector2(96f, 50f), 21.9f);
        PangMenUiKit.Txt(root.transform, "ModeText", "",
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -20f), new Vector2(460f, 46f),
            29.7f, PangMenUiKit.Gold2, TextAlignmentOptions.Center, 3.1f, false);
        PangMenUiKit.Txt(root.transform, "LevelText", "",
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -78f), new Vector2(520f, 32f),
            23.4f, PangMenUiKit.Gold, TextAlignmentOptions.Center, 1.5f, false);
        // H5 准备页无独立标题行：TitleText 保留绑定，透明置空避免与 ModeText 重复
        PangMenUiKit.Txt(root.transform, "TitleText", "",
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -112f), new Vector2(400f, 28f),
            18.75f, PangMenUiKit.Alpha(PangMenUiKit.Gold2, 0f), TextAlignmentOptions.Center, 0f, false);

        BuildSeats(root.transform);

        // H5 状态行 13(20.3) muted
        PangMenUiKit.Txt(root.transform, "MonsterText", "",
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -306f), new Vector2(620f, 30f),
            20.3f, PangMenUiKit.Muted, TextAlignmentOptions.Center, 0f, false);
        PangMenUiKit.Txt(root.transform, "RewardText", "",
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -340f), new Vector2(700f, 30f),
            20.3f, PangMenUiKit.Muted, TextAlignmentOptions.Center, 0f, false);
        PangMenUiKit.Txt(root.transform, "TipText", "",
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -376f), new Vector2(700f, 34f),
            20.3f, PangMenUiKit.Muted, TextAlignmentOptions.Center, 0f, true);

        // H5 底部主按钮：左右 20(31)、下 22(34)、渐变 #4a3a1e→#2c2213、边 1px #c8a964、圆角 10(15.6)、楷体 22(34.4) 字距 8(12.5)
        var start = PangMenUiKit.Button(root.transform, "StartBtn", "准备",
            PangMenUiKit.BC, PangMenUiKit.BC, new Vector2(0f, 34f), new Vector2(688f, 92f),
            "ui_grad_gold", Color.white, PangMenUiKit.Gold,
            34.4f, PangMenUiKit.Gold2, TextAlignmentOptions.Center, 12.5f, 0f, "ui_round14_line");
        start.Button.navigation = new Navigation { mode = Navigation.Mode.None };
        SetDimmed(start.Button, 0.5f);

        return root;
    }

    // H5 §7 座位行：宽 54(84.4)、gap 6(9.4)、居中；头像 54 圆形（底 #171b1f、边 2px #2a3138），名字 11(17) muted
    private static void BuildSeats(Transform root)
    {
        const float seatW = 84.4f;
        const float gap = 9.4f;
        const float top = 150f;
        var total = 6f * seatW + 5f * gap;
        var left = (DesignWidth - total) * 0.5f;

        for (var i = 1; i <= 6; i++)
        {
            var seat = PangMenUiKit.Node("Seat" + i, root);
            PangMenUiKit.At(seat, root, PangMenUiKit.TL, PangMenUiKit.TL,
                new Vector2(left + (i - 1) * (seatW + gap), -top), new Vector2(seatW, 142f));

            var avatar = PangMenUiKit.Node("Avatar", seat.transform);
            PangMenUiKit.At(avatar, seat.transform, PangMenUiKit.TL, PangMenUiKit.TL, Vector2.zero,
                new Vector2(seatW, seatW));
            PangMenUiKit.Img(avatar, PangMenUiKit.Kit("ui_circle"), SeatBg, Image.Type.Simple, false);
            var ring = PangMenUiKit.Node("AvatarRing", avatar.transform);
            PangMenUiKit.Stretch(ring, avatar.transform);
            PangMenUiKit.Img(ring, PangMenUiKit.Kit("ui_circle_line"), PangMenUiKit.Line, Image.Type.Simple, false);
            PangMenUiKit.Txt(avatar.transform, "Glyph", "道",
                PangMenUiKit.MC, PangMenUiKit.MC, Vector2.zero, new Vector2(seatW, seatW),
                20f, PangMenUiKit.Alpha(PangMenUiKit.Muted, 0.6f), TextAlignmentOptions.Center, 0f, false);

            PangMenUiKit.Txt(seat.transform, "Seat" + i + "Name", "空位",
                PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(0f, -(seatW + 6.25f)),
                new Vector2(seatW, 24f), 17.2f, PangMenUiKit.Muted,
                TextAlignmentOptions.Center, 0f, false);
            PangMenUiKit.Txt(seat.transform, "Seat" + i + "State", "",
                PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(0f, -(seatW + 30f)),
                new Vector2(seatW, 24f), 15.6f, PangMenUiKit.Alpha(PangMenUiKit.Muted, 0.85f),
                TextAlignmentOptions.Center, 0f, false);
        }
    }

    // ---------- 战斗（H5 §8） ----------

    public static GameObject BuildBattle()
    {
        PangMenUiKit.Init();
        var root = Root("PangMenBattle");
        FullImage(root.transform, "Bg", BattleBgColor, true);

        // 棋盘：全宽，从 HUD 底边铺到屏幕底（H5 棋盘 canvas 占满舞台）
        var board = PangMenUiKit.Node("Board", root.transform);
        PangMenUiKit.Stretch(board, root.transform, 0f, 0f, 0f, HudHeight);
        var raw = board.AddComponent<RawImage>();
        raw.color = Color.white;
        raw.raycastTarget = true;
        board.AddComponent<PangMenBattleBoard>();
        board.AddComponent<UIEventTrigger>();

        BuildHud(root.transform);
        BuildJoystick(root.transform);
        BuildBattleButtons(root.transform);
        BuildBuildPanel(root.transform);
        BuildUpgradePanel(root.transform);
        BuildResultPanel(root.transform);
        return root;
    }

    private static void BuildHud(Transform root)
    {
        var hud = PangMenUiKit.Node("Hud", root);
        var rt = hud.GetComponent<RectTransform>();
        rt.anchorMin = new Vector2(0f, 1f);
        rt.anchorMax = new Vector2(1f, 1f);
        rt.pivot = new Vector2(0.5f, 1f);
        rt.anchoredPosition = Vector2.zero;
        rt.sizeDelta = new Vector2(0f, HudHeight);
        PangMenUiKit.Img(hud, PangMenUiKit.White, HudBgColor, Image.Type.Simple, true);

        HudButton(hud.transform, "QuitBtn", "退出", PangMenUiKit.TL,
            new Vector2(10f, -8f), new Vector2(96f, 40f), 18.75f);
        PangMenUiKit.Txt(hud.transform, "TimerText", "00:00",
            PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(116f, -11f), new Vector2(130f, 34f),
            21.9f, PangMenUiKit.Gold2, TextAlignmentOptions.Left, 0f, false);
        HudButton(hud.transform, "SpeedBtn", "×1", PangMenUiKit.TR,
            new Vector2(-10f, -8f), new Vector2(74f, 40f), 20.3f, PangMenUiKit.Gold2);

        // H5 第三行：阶段文字 11(17) 居中，金色强调
        PangMenUiKit.Txt(hud.transform, "PhaseText", "",
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -52f), new Vector2(420f, 26f),
            17.2f, PhaseGold, TextAlignmentOptions.Center, 1.5f, false);

        // H5 第一行资源胶囊（本工程只有文本节点，做成紧凑资源行）
        PangMenUiKit.Txt(hud.transform, "LingText", "灵渣：0",
            PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(12f, -82f), new Vector2(152f, 24f),
            18.75f, PangMenUiKit.TextColor, TextAlignmentOptions.Left, 0f, false);
        PangMenUiKit.Txt(hud.transform, "ShenText", "灵香灰：0",
            PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(172f, -82f), new Vector2(186f, 24f),
            18.75f, PangMenUiKit.TextColor, TextAlignmentOptions.Left, 0f, false);
        PangMenUiKit.Txt(hud.transform, "RoomText", "未入住",
            PangMenUiKit.TR, PangMenUiKit.TR, new Vector2(-12f, -82f), new Vector2(200f, 24f),
            18.75f, PangMenUiKit.TextColor, TextAlignmentOptions.Right, 0f, false);

        PangMenUiKit.Txt(hud.transform, "DetailText", "",
            PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(12f, -110f), new Vector2(726f, 24f),
            17.2f, PangMenUiKit.Muted, TextAlignmentOptions.Left, 0f, false);

        // H5 §0 战斗内 Toast 贴在 HUD 下方（HUD 只占顶部 143.75，Toast 作为 Hud 的子级不参与 HUD 底色）
        PangMenUiKit.Txt(hud.transform, "ToastText", "",
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -150f), new Vector2(560f, 40f),
            21.9f, PangMenUiKit.Gold2, TextAlignmentOptions.Center, 0f, false);
    }

    // H5 §8 摇杆：停靠 (屏宽/2, 顶HUD + (高-顶HUD)*0.68)，基座半径 60→93.75、把心 0.4R
    private static void BuildJoystick(Transform root)
    {
        var area = PangMenUiKit.Node("JoystickArea", root);
        PangMenUiKit.At(area, root, PangMenUiKit.BC, PangMenUiKit.BC,
            new Vector2(0f, 230.6f), new Vector2(300f, 300f));
        PangMenUiKit.Img(area, PangMenUiKit.White, new Color(0f, 0f, 0f, 0f), Image.Type.Simple, true);
        area.AddComponent<UIEventTrigger>();

        var baseGo = PangMenUiKit.Node("JoystickBase", area.transform);
        PangMenUiKit.At(baseGo, area.transform, PangMenUiKit.MC, PangMenUiKit.MC, Vector2.zero,
            new Vector2(180f, 180f));
        PangMenUiKit.Img(baseGo, PangMenUiKit.Kit("ui_circle"), JoyBaseColor, Image.Type.Simple, false);
        var ring = PangMenUiKit.Node("JoystickRing", baseGo.transform);
        PangMenUiKit.Stretch(ring, baseGo.transform);
        PangMenUiKit.Img(ring, PangMenUiKit.Kit("ui_circle_line"), GoldRing, Image.Type.Simple, false);

        var handle = PangMenUiKit.Node("JoystickHandle", area.transform);
        PangMenUiKit.At(handle, area.transform, PangMenUiKit.MC, PangMenUiKit.MC, Vector2.zero,
            new Vector2(72f, 72f));
        PangMenUiKit.Img(handle, PangMenUiKit.Kit("ui_circle"), GoldHandle, Image.Type.Simple, false);

        PangMenUiKit.Txt(area.transform, "JoyHint", "按住拖动走动",
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -12f), new Vector2(280f, 28f),
            18.75f, GoldHint, TextAlignmentOptions.Center, 0f, false);
    }

    private static void BuildBattleButtons(Transform root)
    {
        // H5 右下「修门」：68×68(106) 圆形、底 #23323a、边 2px #3c5a68、字 #bfe3f2 15(23.4)
        var repair = PangMenUiKit.Button(root, "RepairBtn", "修门",
            PangMenUiKit.BR, PangMenUiKit.BR, new Vector2(-25f, 34f), new Vector2(106f, 106f),
            "ui_circle", RepairBg, RepairBorder, 23.4f, RepairText,
            TextAlignmentOptions.Center, 0f, 0f, "ui_circle_line");
        repair.Button.navigation = new Navigation { mode = Navigation.Mode.None };
        SetDimmed(repair.Button, 0.5f);

        // 镜头小按钮：HUD 按钮样式，右侧竖排，互不重叠
        HudButton(root, "ZoomInBtn", "＋", PangMenUiKit.BR,
            new Vector2(-106f, 150f), new Vector2(71f, 44f), 21.9f, PangMenUiKit.Gold2);
        HudButton(root, "ZoomOutBtn", "－", PangMenUiKit.BR,
            new Vector2(-25f, 150f), new Vector2(71f, 44f), 21.9f, PangMenUiKit.Gold2);
        HudButton(root, "CenterBtn", "回中", PangMenUiKit.BR,
            new Vector2(-25f, 202f), new Vector2(152f, 44f), 18.75f);
    }

    private static void BuildBuildPanel(Transform root)
    {
        const float boxW = 562.5f;
        const float boxH = 486f;
        const float rowH = 92f;
        const float rowGap = 12.5f;
        var rowW = boxW - 43.8f;

        var panel = PanelRoot(root, "BuildPanel", PangMenUiKit.ModalScrim);
        Box(panel, boxW, boxH);
        var t = panel.transform;

        PangMenUiKit.Txt(t, "BuildTitle", "建造",
            PangMenUiKit.MC, PangMenUiKit.MC, BoxPos(boxW, boxH, 21.9f, 18.75f, rowW, 40f),
            new Vector2(rowW, 40f), 26.6f, PangMenUiKit.Gold2, TextAlignmentOptions.Center, 3f, false);

        for (var i = 1; i <= 3; i++)
        {
            var top = 74f + (i - 1) * (rowH + rowGap);
            var btn = PangMenUiKit.Button(t, "Build" + i + "Btn", null,
                PangMenUiKit.MC, PangMenUiKit.MC, BoxPos(boxW, boxH, 21.9f, top, rowW, rowH),
                new Vector2(rowW, rowH),
                "ui_round8", PangMenUiKit.Panel2, PangMenUiKit.Line, 0f, PangMenUiKit.TextColor,
                TextAlignmentOptions.Center, 0f, 0f, "ui_round8_line");
            btn.Button.navigation = new Navigation { mode = Navigation.Mode.None };
            SetDimmed(btn.Button, 0.5f);
            PangMenUiKit.Txt(btn.Go.transform, "Build" + i + "Name", "",
                PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(18.75f, -14f), new Vector2(rowW - 37.5f, 34f),
                21.9f, PangMenUiKit.Gold2, TextAlignmentOptions.Left, 0f, false);
            PangMenUiKit.Txt(btn.Go.transform, "Build" + i + "Cost", "",
                PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(18.75f, -50f), new Vector2(rowW - 37.5f, 28f),
                18f, PangMenUiKit.Muted, TextAlignmentOptions.Left, 0f, false);
        }

        var close = PangMenUiKit.Button(t, "BuildCloseBtn", "关闭",
            PangMenUiKit.MC, PangMenUiKit.MC, BoxPos(boxW, boxH, 21.9f, boxH - 18.75f - 56f, rowW, 56f),
            new Vector2(rowW, 56f),
            "ui_round8", Clear, PangMenUiKit.Line, 20.3f, PangMenUiKit.Muted,
            TextAlignmentOptions.Center, 0f, 0f, "ui_round8_line");
        close.Button.navigation = new Navigation { mode = Navigation.Mode.None };
    }

    private static void BuildUpgradePanel(Transform root)
    {
        const float boxW = 562.5f;
        const float boxH = 500f;
        var rowW = boxW - 43.8f;
        var panel = PanelRoot(root, "UpgradePanel", PangMenUiKit.ModalScrim);
        Box(panel, boxW, boxH);
        var t = panel.transform;

        PangMenUiKit.Txt(t, "UpgradeTitle", "升级",
            PangMenUiKit.MC, PangMenUiKit.MC, BoxPos(boxW, boxH, 21.9f, 18.75f, rowW, 40f),
            new Vector2(rowW, 40f), 26.6f, PangMenUiKit.Gold2, TextAlignmentOptions.Center, 3f, false);
        PangMenUiKit.Txt(t, "UpgradeName", "",
            PangMenUiKit.MC, PangMenUiKit.MC, BoxPos(boxW, boxH, 21.9f, 66f, rowW, 38f),
            new Vector2(rowW, 38f), 25f, PangMenUiKit.Gold2, TextAlignmentOptions.Left, 1f, false);
        PangMenUiKit.Txt(t, "UpgradeCurrent", "",
            PangMenUiKit.MC, PangMenUiKit.MC, BoxPos(boxW, boxH, 21.9f, 108f, rowW, 52f),
            new Vector2(rowW, 52f), 20.3f, PangMenUiKit.Muted, TextAlignmentOptions.TopLeft, 0f, true);
        PangMenUiKit.Txt(t, "UpgradeNext", "",
            PangMenUiKit.MC, PangMenUiKit.MC, BoxPos(boxW, boxH, 21.9f, 164f, rowW, 52f),
            new Vector2(rowW, 52f), 20.3f, PangMenUiKit.TextColor, TextAlignmentOptions.TopLeft, 0f, true);
        PangMenUiKit.Txt(t, "UpgradeCost", "",
            PangMenUiKit.MC, PangMenUiKit.MC, BoxPos(boxW, boxH, 21.9f, 220f, rowW, 32f),
            new Vector2(rowW, 32f), 20.3f, PangMenUiKit.Gold, TextAlignmentOptions.Left, 0f, false);
        PangMenUiKit.Txt(t, "UpgradeReason", "",
            PangMenUiKit.MC, PangMenUiKit.MC, BoxPos(boxW, boxH, 21.9f, 256f, rowW, 52f),
            new Vector2(rowW, 52f), 17.2f, PangMenUiKit.Muted, TextAlignmentOptions.TopLeft, 0f, true);

        // H5 小号主按钮：底 #3a2f1c、边 #6b5730、字 #e8cf96
        var upgrade = PangMenUiKit.Button(t, "UpgradeBtn", "升级",
            PangMenUiKit.MC, PangMenUiKit.MC, BoxPos(boxW, boxH, 21.9f, boxH - 88f - 64f, rowW, 64f),
            new Vector2(rowW, 64f),
            "ui_round8", PrimaryBg, PrimaryBorder, 25f, PangMenUiKit.Gold2,
            TextAlignmentOptions.Center, 0f, 0f, "ui_round8_line");
        upgrade.Button.navigation = new Navigation { mode = Navigation.Mode.None };
        SetDimmed(upgrade.Button, 0.5f);

        var close = PangMenUiKit.Button(t, "UpgradeCloseBtn", "关闭",
            PangMenUiKit.MC, PangMenUiKit.MC, BoxPos(boxW, boxH, 21.9f, boxH - 16f - 56f, rowW, 56f),
            new Vector2(rowW, 56f),
            "ui_round8", Clear, PangMenUiKit.Line, 20.3f, PangMenUiKit.Muted,
            TextAlignmentOptions.Center, 0f, 0f, "ui_round8_line");
        close.Button.navigation = new Navigation { mode = Navigation.Mode.None };
    }

    private static void BuildResultPanel(Transform root)
    {
        const float boxW = 656f;
        const float boxH = 520f;
        var rowW = boxW - 43.8f;
        var panel = PanelRoot(root, "ResultPanel", ResultScrim);
        Box(panel, boxW, boxH);
        var t = panel.transform;

        // H5 结算标题：楷体 26(40.6) 字距 6(9.4)
        PangMenUiKit.Txt(t, "ResultTitle", "",
            PangMenUiKit.MC, PangMenUiKit.MC, BoxPos(boxW, boxH, 21.9f, 22f, rowW, 60f),
            new Vector2(rowW, 60f), 40.6f, PangMenUiKit.Gold2, TextAlignmentOptions.Center, 9.4f, false);
        PangMenUiKit.Txt(t, "ResultText", "",
            PangMenUiKit.MC, PangMenUiKit.MC, BoxPos(boxW, boxH, 21.9f, 92f, rowW, 124f),
            new Vector2(rowW, 124f), 20.3f, PangMenUiKit.TextColor, TextAlignmentOptions.Top, 0f, true);
        PangMenUiKit.Txt(t, "ResultReward", "",
            PangMenUiKit.MC, PangMenUiKit.MC, BoxPos(boxW, boxH, 21.9f, 224f, rowW, 110f),
            new Vector2(rowW, 110f), 20.3f, PangMenUiKit.Muted, TextAlignmentOptions.Top, 0f, true);

        var again = PangMenUiKit.Button(t, "AgainBtn", "再来一局",
            PangMenUiKit.MC, PangMenUiKit.MC, BoxPos(boxW, boxH, 21.9f, boxH - 84f - 68f, rowW, 68f),
            new Vector2(rowW, 68f),
            "ui_grad_mode", Color.white, PrimaryBorder, 25f, PangMenUiKit.Gold2,
            TextAlignmentOptions.Center, 0f, 0f, "ui_round8_line");
        again.Button.navigation = new Navigation { mode = Navigation.Mode.None };

        var lobby = PangMenUiKit.Button(t, "LobbyBtn", "返回大厅",
            PangMenUiKit.MC, PangMenUiKit.MC, BoxPos(boxW, boxH, 21.9f, boxH - 16f - 56f, rowW, 56f),
            new Vector2(rowW, 56f),
            "ui_round8", Clear, PangMenUiKit.Line, 20.3f, PangMenUiKit.Muted,
            TextAlignmentOptions.Center, 0f, 0f, "ui_round8_line");
        lobby.Button.navigation = new Navigation { mode = Navigation.Mode.None };
    }
}
