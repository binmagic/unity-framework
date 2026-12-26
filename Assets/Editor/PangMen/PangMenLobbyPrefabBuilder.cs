// [[
// [INPUT]: PangMenUiKit（主题/节点工厂）、_Art_PangMen 的 lobby 背景/default/Shifo 立绘、NotoSansSC-Bold SDF
// [OUTPUT]: Assets/Main/Prefabs/UI/PangMen/PangMenLobby.prefab：顶栏、立绘、右侧导航、开始按钮、职业栏、开始/黄粱底部抽屉、头像居中弹窗
// [POS]: 大厅预制体生成器；几何按 H5 src/styles/main.css 的 480 设计宽以 1.5625 映射到 750，节点名与 PangMenLobbyView 对齐
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
// ]]
using TMPro;
using UnityEditor;
using UnityEngine;
using UnityEngine.UI;

public static class PangMenLobbyPrefabBuilder
{
    private const string PrefabPath = "Assets/Main/Prefabs/UI/PangMen/PangMenLobby.prefab";

    private const float HeaderHeight = 110f;
    private const float MainBottom = 219.35f;
    private const float StartBottom = 121.9f;
    private const float StartHeight = 85f;
    private const float JobsBottom = 21.9f;
    private const float JobsHeight = 84f;

    // H5 .center-modal .modal-head：padding 12 14 + title 18px 行高 + 1px 分隔线
    private const float CenterHeadHeight = 71.25f;
    // H5 .start-body /.hl-body / .avatar-body：padding 12 14 16，gap 10
    private const float CenterBodyTop = CenterHeadHeight + 18.75f;
    private const float CenterBodyBottom = 25f;
    private const float CenterPadX = 21.875f;
    private const float CenterBoxWidth = 500f;

    // H5 .sheet/.center-modal：头部 78 + 上 padding 18.75 + 下 padding 25
    private const float SheetHeadHeight = 78f;
    private const float SheetBodyTop = SheetHeadHeight + 18.75f;
    private const float SheetBodyBottom = 25f;
    private const float SheetPadX = 21.875f;

    // H5 mode-btn 高度
    private const float ModeBtnHeight = 133f;

    public static GameObject Build()
    {
        PangMenUiKit.Init();
        var root = new GameObject("PangMenLobby", typeof(RectTransform));
        root.layer = 5;
        var rootRt = root.GetComponent<RectTransform>();
        rootRt.anchorMin = Vector2.zero;
        rootRt.anchorMax = Vector2.one;
        rootRt.offsetMin = Vector2.zero;
        rootRt.offsetMax = Vector2.zero;
        rootRt.pivot = new Vector2(0.5f, 0.5f);

        BuildBackground(root.transform);
        BuildHeader(root.transform);
        BuildMain(root.transform);
        BuildStart(root.transform);
        BuildJobs(root.transform);
        BuildToast(root.transform);
        BuildStartModal(root.transform);
        BuildHuangModal(root.transform);
        BuildAvatarModal(root.transform);
        BuildJobModal(root.transform);
        return root;
    }

    public static void Save()
    {
        var root = Build();
        PrefabUtility.SaveAsPrefabAsset(root, PrefabPath);
        Object.DestroyImmediate(root);
    }

    private static void BuildBackground(Transform root)
    {
        var bg = PangMenUiKit.Node("Background", root);
        PangMenUiKit.Stretch(bg, root);
        var image = bg.AddComponent<Image>();
        image.sprite = PangMenUiKit.Art("UI/main-ui-bg.png");
        image.color = Color.white;
        image.type = Image.Type.Simple;
        image.preserveAspect = false;
        image.raycastTarget = true;
        var fitter = bg.AddComponent<AspectRatioFitter>();
        fitter.aspectMode = AspectRatioFitter.AspectMode.EnvelopeParent;
        fitter.aspectRatio = 406f / 745f;

        var dim = PangMenUiKit.Node("Dim", root);
        PangMenUiKit.Stretch(dim, root);
        PangMenUiKit.Img(dim, PangMenUiKit.White, PangMenUiKit.Dim, Image.Type.Simple, true);
    }

    private static void BuildHeader(Transform root)
    {
        var header = PangMenUiKit.Node("Header", root);
        var rt = header.GetComponent<RectTransform>();
        rt.anchorMin = new Vector2(0f, 1f);
        rt.anchorMax = new Vector2(1f, 1f);
        rt.pivot = new Vector2(0.5f, 1f);
        rt.anchoredPosition = Vector2.zero;
        rt.sizeDelta = new Vector2(0f, HeaderHeight);

        var avatar = PangMenUiKit.Node("AvatarBtn", header.transform);
        PangMenUiKit.At(avatar, header.transform, PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(PangMenUiKit.Px(12f), -PangMenUiKit.Px(10f)),
            new Vector2(PangMenUiKit.Px(50f), PangMenUiKit.Px(50f)));
        var avatarImg = PangMenUiKit.Img(avatar, PangMenUiKit.Kit("ui_circle"),
            PangMenUiKit.Hex(0x171b1f), Image.Type.Simple, true);
        var avatarBtn = avatar.AddComponent<Button>();
        avatarBtn.targetGraphic = avatarImg;
        avatarBtn.transition = Selectable.Transition.None;
        avatar.AddComponent<Mask>().showMaskGraphic = true;

        var stack = PangMenUiKit.Node("AvatarStack", avatar.transform);
        PangMenUiKit.Stretch(stack, avatar.transform, 1.5f, 1.5f, 1.5f, 1.5f);
        for (var i = 0; i < 10; i++)
        {
            var go = PangMenUiKit.Node("realm_" + i, stack.transform);
            PangMenUiKit.Stretch(go, stack.transform);
            var img = PangMenUiKit.Img(go, PangMenUiKit.Art("Portraits/Shifo/realm_" + i + ".png"),
                Color.white, Image.Type.Simple, false);
            img.preserveAspect = true;
        }
        var gu = PangMenUiKit.Node("Gu", stack.transform);
        PangMenUiKit.Stretch(gu, stack.transform);
        PangMenUiKit.Img(gu, PangMenUiKit.Kit("ui_grad_panel"), PangMenUiKit.Hex(0x2c2213), Image.Type.Simple, false);
        PangMenUiKit.Label(gu.transform, "Glyph", "蛊", PangMenUiKit.Px(34f), PangMenUiKit.Alpha(PangMenUiKit.Gold2, 0.85f));
        var def = PangMenUiKit.Node("Default", stack.transform);
        PangMenUiKit.Stretch(def, stack.transform);
        var defImg = PangMenUiKit.Img(def, PangMenUiKit.Art("UI/default.png"), Color.white, Image.Type.Simple, false);
        defImg.preserveAspect = true;
        var glyph = PangMenUiKit.Node("Glyph", stack.transform);
        PangMenUiKit.Stretch(glyph, stack.transform);
        PangMenUiKit.Label(glyph.transform, "Text", "道", PangMenUiKit.Px(30f), PangMenUiKit.Alpha(PangMenUiKit.Gold2, 0.9f));

        var ring = PangMenUiKit.Node("AvatarRing", header.transform);
        PangMenUiKit.At(ring, header.transform, PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(PangMenUiKit.Px(12f), -PangMenUiKit.Px(10f)),
            new Vector2(PangMenUiKit.Px(50f), PangMenUiKit.Px(50f)));
        PangMenUiKit.Img(ring, PangMenUiKit.Kit("ui_circle_line"), PangMenUiKit.Gold, Image.Type.Simple, false);

        PangMenUiKit.Txt(header.transform, "NameText", "道友",
            PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(PangMenUiKit.Px(70f), -13.7f),
            new Vector2(430f, 31.9f), PangMenUiKit.Px(17f), PangMenUiKit.Gold2,
            TextAlignmentOptions.Left, 0f, false);
        PangMenUiKit.Txt(header.transform, "RealmText", "尚未选择职业",
            PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(PangMenUiKit.Px(70f), -45.6f),
            new Vector2(430f, 22.5f), PangMenUiKit.Px(12f), PangMenUiKit.Muted,
            TextAlignmentOptions.Left, 0f, false);
        PangMenUiKit.Txt(header.transform, "DaoText", "道行：0/60",
            PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(PangMenUiKit.Px(70f), -68.1f),
            new Vector2(430f, 24.6f), PangMenUiKit.Px(11f), PangMenUiKit.DaoColor,
            TextAlignmentOptions.Left, 0f, false);

        var ling = PangMenUiKit.Button(header.transform, "LingBtn", null,
            PangMenUiKit.TR, PangMenUiKit.TR, new Vector2(-PangMenUiKit.Px(12f), -32.8f),
            new Vector2(168f, 44f),
            "ui_pill", PangMenUiKit.LingBg, PangMenUiKit.Line, 0f, PangMenUiKit.TextColor);
        ling.Button.navigation = new Navigation { mode = Navigation.Mode.None };
        PangMenUiKit.Txt(ling.Go.transform, "LingLabel", "灵石",
            PangMenUiKit.ML, PangMenUiKit.ML, new Vector2(PangMenUiKit.Px(12f), 0f),
            new Vector2(62f, 32f), PangMenUiKit.Px(13f), PangMenUiKit.Gold,
            TextAlignmentOptions.Left, 0f, false);
        PangMenUiKit.Txt(ling.Go.transform, "LingNum", "0",
            PangMenUiKit.MR, PangMenUiKit.MR, new Vector2(-PangMenUiKit.Px(12f), 0f),
            new Vector2(96f, 34f), PangMenUiKit.Px(15f), PangMenUiKit.Gold2,
            TextAlignmentOptions.Right, 0f, false);
    }

    private static void BuildMain(Transform root)
    {
        var main = PangMenUiKit.Node("Main", root);
        PangMenUiKit.Stretch(main, root, 0f, MainBottom, 0f, HeaderHeight);

        var side = PangMenUiKit.Node("JobSide", main.transform);
        PangMenUiKit.At(side, main.transform, PangMenUiKit.ML, PangMenUiKit.ML,
            new Vector2(PangMenUiKit.Px(10f), 0f), new Vector2(54f, 166f));
        PangMenUiKit.Round(side, "ui_round8", PangMenUiKit.JobSideBg);
        PangMenUiKit.Border(side.transform, "SideBorder", "ui_round8_line", PangMenUiKit.Line);
        PangMenUiKit.Txt(side.transform, "JobSideText", "石\n佛\n道",
            PangMenUiKit.MC, PangMenUiKit.MC, Vector2.zero,
            new Vector2(36f, 146f),
            PangMenUiKit.Px(19f), PangMenUiKit.Gold2, TextAlignmentOptions.Center, 0f, false);

        var portrait = PangMenUiKit.Node("Portrait", main.transform);
        PangMenUiKit.At(portrait, main.transform, PangMenUiKit.MC, PangMenUiKit.MC,
            Vector2.zero, new Vector2(PangMenUiKit.Px(300f), PangMenUiKit.Px(380f)));
        for (var i = 0; i < 10; i++)
        {
            var go = PangMenUiKit.Node("realm_" + i, portrait.transform);
            PangMenUiKit.Stretch(go, portrait.transform);
            var img = PangMenUiKit.Img(go, PangMenUiKit.Art("Portraits/Shifo/realm_" + i + ".png"),
                Color.white, Image.Type.Simple, false);
            img.preserveAspect = true;
        }
        var guPortrait = PangMenUiKit.Node("Gu", portrait.transform);
        PangMenUiKit.Stretch(guPortrait, portrait.transform);
        PangMenUiKit.Img(guPortrait, PangMenUiKit.Kit("ui_grad_panel"),
            PangMenUiKit.Alpha(PangMenUiKit.Panel2, 0.9f), Image.Type.Simple, false);
        PangMenUiKit.Label(guPortrait.transform, "Glyph", "蛊", PangMenUiKit.Px(150f),
            PangMenUiKit.Alpha(PangMenUiKit.Gold, 0.45f));
        var defaultPortrait = PangMenUiKit.Node("Default", portrait.transform);
        PangMenUiKit.Stretch(defaultPortrait, portrait.transform);
        var defaultImg = PangMenUiKit.Img(defaultPortrait, PangMenUiKit.Art("UI/default.png"),
            Color.white, Image.Type.Simple, false);
        defaultImg.preserveAspect = true;

        var nav = PangMenUiKit.Node("Nav", main.transform);
        PangMenUiKit.At(nav, main.transform, PangMenUiKit.MR, PangMenUiKit.MR,
            new Vector2(-PangMenUiKit.Px(10f), 0f), new Vector2(PangMenUiKit.Px(76f), 0f));
        var navNames = new[] { "SettingsBtn", "ShopBtn", "CodexBtn", "MasterBtn", "IdleBtn", "BagBtn" };
        var navLabels = new[] { "设置", "坊市", "图鉴", "师父", "挂机奖励", "储物袋" };
        var itemH = PangMenUiKit.Px(36.8f);
        var gap = PangMenUiKit.Px(8f);
        var total = navNames.Length * itemH + (navNames.Length - 1) * gap;
        nav.GetComponent<RectTransform>().sizeDelta = new Vector2(PangMenUiKit.Px(76f), total);
        for (var i = 0; i < navNames.Length; i++)
        {
            var b = PangMenUiKit.Button(nav.transform, navNames[i], navLabels[i],
                PangMenUiKit.TR, PangMenUiKit.TR, new Vector2(0f, -i * (itemH + gap)),
                new Vector2(PangMenUiKit.Px(76f), itemH),
                "ui_round8", PangMenUiKit.SlotBg, PangMenUiKit.Line,
                PangMenUiKit.Px(14f), PangMenUiKit.TextColor);
            b.Button.navigation = new Navigation { mode = Navigation.Mode.None };
        }
    }

    private static void BuildStart(Transform root)
    {
        var start = PangMenUiKit.Button(root, "StartBtn", "开始游戏",
            PangMenUiKit.BC, PangMenUiKit.BC, new Vector2(0f, StartBottom),
            new Vector2(PangMenUiKit.Px(440f), StartHeight),
            "ui_grad_gold", Color.white, PangMenUiKit.Gold,
            PangMenUiKit.Px(22f), PangMenUiKit.Gold2, TextAlignmentOptions.Center, 36f, 3f, "ui_round10_line");
        start.Button.navigation = new Navigation { mode = Navigation.Mode.None };
    }

    private static void BuildJobs(Transform root)
    {
        var bar = PangMenUiKit.Node("JobBar", root);
        PangMenUiKit.At(bar, root, PangMenUiKit.BC, PangMenUiKit.BC,
            new Vector2(0f, JobsBottom), new Vector2(PangMenUiKit.Px(460f), JobsHeight));
        var gap = PangMenUiKit.Px(6f);
        var slotW = (PangMenUiKit.Px(460f) - 4f * gap) / 5f;
        for (var i = 0; i < 5; i++)
        {
            var slot = PangMenUiKit.Button(bar.transform, "Job" + i, null,
                PangMenUiKit.BL, PangMenUiKit.BL,
                new Vector2(i * (slotW + gap), 0f), new Vector2(slotW, JobsHeight),
                "ui_round8", PangMenUiKit.SlotBg, PangMenUiKit.Line, 0f, PangMenUiKit.TextColor);
            slot.Button.navigation = new Navigation { mode = Navigation.Mode.None };
            PangMenUiKit.Txt(slot.Go.transform, "NameText", "—",
                PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -17.3f),
                new Vector2(slotW, 26.3f), PangMenUiKit.Px(14f), PangMenUiKit.Gold2,
                TextAlignmentOptions.Center, 0f, false);
            PangMenUiKit.Txt(slot.Go.transform, "LvText", "",
                PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -46f),
                new Vector2(slotW, 21f), PangMenUiKit.Px(11f), PangMenUiKit.Muted,
                TextAlignmentOptions.Center, 0f, false);
            PangMenUiKit.Txt(slot.Go.transform, "QText", "?",
                PangMenUiKit.MC, PangMenUiKit.MC, Vector2.zero,
                new Vector2(slotW, PangMenUiKit.Px(30f)), PangMenUiKit.Px(20f), PangMenUiKit.Muted,
                TextAlignmentOptions.Center, 0f, false);
        }
    }

    private static void BuildToast(Transform root)
    {
        var toast = PangMenUiKit.Node("Toast", root);
        PangMenUiKit.At(toast, root, PangMenUiKit.BC, PangMenUiKit.BC,
            new Vector2(0f, PangMenUiKit.Px(96f)), new Vector2(PangMenUiKit.Px(400f), PangMenUiKit.Px(34f)));
        PangMenUiKit.Round(toast, "ui_round8", new Color(10 / 255f, 12 / 255f, 14 / 255f, 0.94f), false);
        PangMenUiKit.Border(toast.transform, "ToastBorder", "ui_round8_line", PangMenUiKit.Line);
        PangMenUiKit.Label(toast.transform, "ToastText", "", PangMenUiKit.Px(14f), PangMenUiKit.TextColor);
        toast.SetActive(false);
    }

    // 底部抽屉（H5 .modal.sheet）：全宽、上圆角、头部 12/14 padding + 分隔线
    // H5 .center-modal .modal.center-box：宽 min(320px, 100%-40px)、居中、12 圆角、max-height 70%
    private static void CenterModal(Transform root, string name, string title, float height,
        out PangMenUiKit.ButtonView close)
    {
        var modal = PangMenUiKit.Node(name, root);
        PangMenUiKit.Stretch(modal, root);
        var scrim = PangMenUiKit.Node("Scrim", modal.transform);
        PangMenUiKit.Stretch(scrim, modal.transform);
        var scrimImg = PangMenUiKit.Img(scrim, PangMenUiKit.White, PangMenUiKit.ModalScrim, Image.Type.Simple, true);
        var scrimBtn = scrim.AddComponent<Button>();
        scrimBtn.targetGraphic = scrimImg;
        scrimBtn.transition = Selectable.Transition.None;

        var box = PangMenUiKit.Node("Box", modal.transform);
        PangMenUiKit.At(box, modal.transform, PangMenUiKit.MC, PangMenUiKit.MC, Vector2.zero,
            new Vector2(CenterBoxWidth, height));
        PangMenUiKit.Img(box, PangMenUiKit.Kit("ui_round12"), PangMenUiKit.Panel, Image.Type.Sliced, true);
        PangMenUiKit.Border(box.transform, "BoxBorder", "ui_round12_line", PangMenUiKit.Line);

        PangMenUiKit.Txt(box.transform, "TitleText", title,
            PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(CenterPadX, -PangMenUiKit.Px(12f)),
            new Vector2(360f, PangMenUiKit.Px(21f)),
            PangMenUiKit.Px(18f), PangMenUiKit.Gold2, TextAlignmentOptions.Left, 16f, false);
        close = PangMenUiKit.Button(box.transform, "CloseBtn", "关闭",
            PangMenUiKit.TR, PangMenUiKit.TR, new Vector2(-PangMenUiKit.Px(14f), -14.1f),
            new Vector2(72f, 43f),
            "ui_round8", new Color(1f, 1f, 1f, 0f), PangMenUiKit.Line,
            PangMenUiKit.Px(13f), PangMenUiKit.Muted, TextAlignmentOptions.Center, 0f, 0f, "ui_round8_line");
        close.Button.transition = Selectable.Transition.None;
        PangMenUiKit.Separator(box.transform, "HeadLine", PangMenUiKit.Line, CenterHeadHeight, 1.5f);
        modal.SetActive(false);
    }

    // 底部抽屉（H5 .modal.sheet）：全宽、底部对齐、上圆角，后续窗口复用时再加
    private static void BuildStartModal(Transform root)
    {
        // 内容高度 = 头 71.25 + 上/下 padding 18.75/25 + 两个 mode-btn 133 + gap 15.6
        var height = CenterBodyTop + ModeBtnHeight * 2f + 15.6f + CenterBodyBottom;
        PangMenUiKit.ButtonView close;
        CenterModal(root, "StartModal", "开始游戏", height, out close);
        var box = root.Find("StartModal/Box");
        var btnW = CenterBoxWidth - CenterPadX * 2f;

        var breakBtn = PangMenUiKit.Button(box, "BreakBtn", null,
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -CenterBodyTop),
            new Vector2(btnW, ModeBtnHeight),
            "ui_grad_mode", Color.white, PangMenUiKit.Hex(0x6b5730), 0f, PangMenUiKit.Gold2,
            TextAlignmentOptions.Center, 0f, 0f, "ui_round10_line");
        breakBtn.Button.navigation = new Navigation { mode = Navigation.Mode.None };
        PangMenUiKit.Txt(breakBtn.Go.transform, "ModeName", "境界突破",
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -28.1f),
            new Vector2(btnW - 40f, 41f), PangMenUiKit.Px(22f), PangMenUiKit.Gold2,
            TextAlignmentOptions.Center, 27f, false);
        PangMenUiKit.Txt(breakBtn.Go.transform, "ModeSub", "",
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -75.35f),
            new Vector2(btnW - 60f, 40f), PangMenUiKit.Px(12f),
            PangMenUiKit.Hex(0xc9b88f), TextAlignmentOptions.Center, 0f, true);

        PangMenUiKit.Txt(box, "BreakHint", "",
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -CenterBodyTop),
            new Vector2(btnW - 40f, 60f), PangMenUiKit.Px(12f), PangMenUiKit.Muted,
            TextAlignmentOptions.Center, 0f, true);

        var huangTop = CenterBodyTop + ModeBtnHeight + 15.6f;
        var huangBtn = PangMenUiKit.Button(box, "HuangBtn", null,
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -huangTop),
            new Vector2(btnW, ModeBtnHeight),
            "ui_grad_mode", Color.white, PangMenUiKit.Hex(0x6b5730), 0f, PangMenUiKit.Gold2,
            TextAlignmentOptions.Center, 0f, 0f, "ui_round10_line");
        huangBtn.Button.navigation = new Navigation { mode = Navigation.Mode.None };
        PangMenUiKit.Txt(huangBtn.Go.transform, "ModeName", "黄粱一梦",
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -28.1f),
            new Vector2(btnW - 40f, 41f), PangMenUiKit.Px(22f), PangMenUiKit.Gold2,
            TextAlignmentOptions.Center, 27f, false);
        PangMenUiKit.Txt(huangBtn.Go.transform, "ModeSub", "不破境，赚灵石与道行",
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -75.35f),
            new Vector2(btnW - 60f, 28f), PangMenUiKit.Px(12f),
            PangMenUiKit.Hex(0xc9b88f), TextAlignmentOptions.Center, 0f, true);
    }

    private static void BuildHuangModal(Transform root)
    {
        var rowH = 120f;
        var height = CenterBodyTop + rowH * 2f + 15.6f + CenterBodyBottom;
        PangMenUiKit.ButtonView close;
        CenterModal(root, "HuangModal", "黄粱幻境", height, out close);
        var box = root.Find("HuangModal/Box");
        var rowW = CenterBoxWidth - CenterPadX * 2f;
        for (var i = 0; i < 4; i++)
        {
            var top = CenterBodyTop + i * (rowH + 15.6f);
            var row = PangMenUiKit.Button(box, "Row" + i, null,
                PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -top),
                new Vector2(rowW, rowH),
                "ui_round8", PangMenUiKit.Panel2, PangMenUiKit.Line, 0f, PangMenUiKit.TextColor);
            row.Button.navigation = new Navigation { mode = Navigation.Mode.None };
            PangMenUiKit.Txt(row.Go.transform, "NameText", "黄粱幻境",
                PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(18.75f, -18.75f),
                new Vector2(rowW - 37.5f, 34.4f), PangMenUiKit.Px(18f), PangMenUiKit.Gold2,
                TextAlignmentOptions.Left, 0f, false);
            PangMenUiKit.Txt(row.Go.transform, "SubText", "",
                PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(18.75f, -55f),
                new Vector2(rowW - 37.5f, 50f), PangMenUiKit.Px(12f), PangMenUiKit.Muted,
                TextAlignmentOptions.TopLeft, 0f, true);
            row.Go.SetActive(false);
        }
    }

    private static void BuildAvatarModal(Transform root)
    {
        // H5 .center-modal .avatar-modal：全宽、直角、max-height 84%
        var boxW = PangMenUiKit.DesignWidth;
        var boxH = 980f;
        var modal = PangMenUiKit.Node("AvatarModal", root);
        PangMenUiKit.Stretch(modal, root);
        var scrim = PangMenUiKit.Node("Scrim", modal.transform);
        PangMenUiKit.Stretch(scrim, modal.transform);
        var scrimImg = PangMenUiKit.Img(scrim, PangMenUiKit.White, PangMenUiKit.ModalScrim, Image.Type.Simple, true);
        var scrimBtn = scrim.AddComponent<Button>();
        scrimBtn.targetGraphic = scrimImg;
        scrimBtn.transition = Selectable.Transition.None;

        var box = PangMenUiKit.Node("Box", modal.transform);
        PangMenUiKit.At(box, modal.transform, PangMenUiKit.MC, PangMenUiKit.MC, Vector2.zero, new Vector2(boxW, boxH));
        PangMenUiKit.Img(box, PangMenUiKit.White, PangMenUiKit.Panel, Image.Type.Simple, true);
        PangMenUiKit.Txt(box.transform, "TitleText", "选择头像",
            PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(SheetPadX, -PangMenUiKit.Px(12f)),
            new Vector2(360f, PangMenUiKit.Px(21f)),
            PangMenUiKit.Px(18f), PangMenUiKit.Gold2, TextAlignmentOptions.Left, 16f, false);
        var closeBtn = PangMenUiKit.Button(box.transform, "CloseBtn", "关闭",
            PangMenUiKit.TR, PangMenUiKit.TR, new Vector2(-PangMenUiKit.Px(14f), -14.1f),
            new Vector2(72f, 43f),
            "ui_round8", new Color(1f, 1f, 1f, 0f), PangMenUiKit.Line,
            PangMenUiKit.Px(13f), PangMenUiKit.Muted, TextAlignmentOptions.Center, 0f, 0f, "ui_round8_line");
        closeBtn.Button.transition = Selectable.Transition.None;
        PangMenUiKit.Separator(box.transform, "HeadLine", PangMenUiKit.Line, CenterHeadHeight, 1.5f);

        PangMenUiKit.Txt(box.transform, "AvatarTip", "选中的头像会显示在左上角；「跟随境界」随当前职业立绘变化。",
            PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(CenterPadX, -CenterBodyTop),
            new Vector2(boxW - CenterPadX * 2f, 34f), PangMenUiKit.Px(12f), PangMenUiKit.Muted,
            TextAlignmentOptions.TopLeft, 0f, true);

        var gap = 12.5f;
        var cellW = (boxW - CenterPadX * 2f - gap * 3f) / 4f;
        var cellH = 125f;
        var startY = CenterBodyTop + 34f + 15.6f;
        for (var i = 0; i < 21; i++)
        {
            var col = i % 4;
            var row = i / 4;
            var go = PangMenUiKit.Node("AvatarOpt" + i, box.transform);
            PangMenUiKit.At(go, box.transform, PangMenUiKit.TL, PangMenUiKit.TL,
                new Vector2(CenterPadX + col * (cellW + gap), -startY - row * (cellH + gap)),
                new Vector2(cellW, cellH));
            var fill = PangMenUiKit.Round(go, "ui_round8", PangMenUiKit.Panel2, true);
            var btn = go.AddComponent<Button>();
            btn.targetGraphic = fill;
            btn.transition = Selectable.Transition.ColorTint;
            btn.navigation = new Navigation { mode = Navigation.Mode.None };
            PangMenUiKit.Border(go.transform, "Border", "ui_round8_line", PangMenUiKit.Line);

            var iconSize = 87.5f;
            var icon = PangMenUiKit.Node("Icon", go.transform);
            PangMenUiKit.At(icon, go.transform, PangMenUiKit.TC, PangMenUiKit.TC,
                new Vector2(0f, -9.4f - iconSize * 0.5f), new Vector2(iconSize, iconSize));
            var iconBg = PangMenUiKit.Img(icon, PangMenUiKit.Kit("ui_circle"), PangMenUiKit.Hex(0x171b1f), Image.Type.Simple, false);
            icon.AddComponent<Mask>().showMaskGraphic = true;
            var photo = PangMenUiKit.Node("Photo", icon.transform);
            PangMenUiKit.Stretch(photo, icon.transform);
            if (i == 0)
            {
                PangMenUiKit.Img(photo, PangMenUiKit.Kit("ui_grad_panel"), PangMenUiKit.Hex(0x2c2213), Image.Type.Simple, false);
                PangMenUiKit.Label(photo.transform, "Glyph", "随", PangMenUiKit.Px(26f), PangMenUiKit.Gold2);
            }
            else
            {
                var sprite = i <= 10
                    ? PangMenUiKit.Art("Portraits/Shifo/realm_" + (i - 1) + ".png")
                    : PangMenUiKit.Art("UI/default.png");
                var img = PangMenUiKit.Img(photo, sprite, Color.white, Image.Type.Simple, false);
                img.preserveAspect = true;
            }
            iconBg.raycastTarget = false;
            var ring = PangMenUiKit.Node("Ring", go.transform);
            PangMenUiKit.At(ring, go.transform, PangMenUiKit.TC, PangMenUiKit.TC,
                new Vector2(0f, -9.4f - iconSize * 0.5f), new Vector2(iconSize, iconSize));
            PangMenUiKit.Img(ring, PangMenUiKit.Kit("ui_circle_line"), PangMenUiKit.Line, Image.Type.Simple, false);
            PangMenUiKit.Txt(go.transform, "NameText", "",
                PangMenUiKit.BC, PangMenUiKit.BC, new Vector2(0f, 6f),
                new Vector2(cellW - 6f, 16f), PangMenUiKit.Px(10f), PangMenUiKit.Muted,
                TextAlignmentOptions.Center, 0f, false);
        }

        modal.SetActive(false);
    }

    // H5 .modal.sheet（职业）：全宽底部抽屉，头 78 + 提示 + 5 张职业卡
    private static void BuildJobModal(Transform root)
    {
        const int rowCount = 5;
        const float rowH = 132f;
        const float rowGap = 9.4f;
        var tipH = PangMenUiKit.Px(9f) + PangMenUiKit.Px(18f) + PangMenUiKit.Px(6f);
        var sheetH = SheetHeadHeight + tipH + rowCount * rowH + (rowCount - 1) * rowGap + 25f;

        var modal = PangMenUiKit.Node("JobModal", root);
        PangMenUiKit.Stretch(modal, root);
        var scrim = PangMenUiKit.Node("Scrim", modal.transform);
        PangMenUiKit.Stretch(scrim, modal.transform);
        var scrimImg = PangMenUiKit.Img(scrim, PangMenUiKit.White, PangMenUiKit.ModalScrim, Image.Type.Simple, true);
        var scrimBtn = scrim.AddComponent<Button>();
        scrimBtn.targetGraphic = scrimImg;
        scrimBtn.transition = Selectable.Transition.None;

        var sheet = PangMenUiKit.Node("Sheet", modal.transform);
        PangMenUiKit.At(sheet, modal.transform, PangMenUiKit.BC, PangMenUiKit.BC, Vector2.zero,
            new Vector2(PangMenUiKit.DesignWidth, sheetH));
        PangMenUiKit.Round(sheet, "ui_round12", PangMenUiKit.Panel, true);

        PangMenUiKit.Txt(sheet.transform, "TitleText", "职业",
            PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(SheetPadX, -PangMenUiKit.Px(12f)),
            new Vector2(300f, PangMenUiKit.Px(21f)),
            PangMenUiKit.Px(21f), PangMenUiKit.Gold2, TextAlignmentOptions.Left, 12f, false);
        var close = PangMenUiKit.Button(sheet.transform, "CloseBtn", "关闭",
            PangMenUiKit.TR, PangMenUiKit.TR, new Vector2(-PangMenUiKit.Px(14f), -14.1f),
            new Vector2(72f, 43f),
            "ui_round8", new Color(1f, 1f, 1f, 0f), PangMenUiKit.Line,
            PangMenUiKit.Px(13f), PangMenUiKit.Muted, TextAlignmentOptions.Center, 0f, 0f, "ui_round8_line");
        close.Button.transition = Selectable.Transition.None;
        PangMenUiKit.Separator(sheet.transform, "HeadLine", PangMenUiKit.Line, SheetHeadHeight, 1.5f);

        PangMenUiKit.Txt(sheet.transform, "TipText", "可以同时拥有多个职业，解锁后可自由切换出战",
            PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(SheetPadX, -SheetHeadHeight - PangMenUiKit.Px(9f)),
            new Vector2(PangMenUiKit.DesignWidth - SheetPadX * 2f, PangMenUiKit.Px(18f)),
            PangMenUiKit.Px(12f), PangMenUiKit.Muted, TextAlignmentOptions.TopLeft, 0f, false);

        var rowW = PangMenUiKit.DesignWidth - SheetPadX * 2f;
        var iconSize = PangMenUiKit.Px(60f);
        var rowTop = SheetHeadHeight + tipH;
        for (var i = 0; i < rowCount; i++)
        {
            var row = PangMenUiKit.Node("Row" + i, sheet.transform);
            PangMenUiKit.At(row, sheet.transform, PangMenUiKit.TL, PangMenUiKit.TL,
                new Vector2(SheetPadX, -rowTop - i * (rowH + rowGap)), new Vector2(rowW, rowH));
            PangMenUiKit.Round(row, "ui_round8", PangMenUiKit.Panel2, true);
            PangMenUiKit.Border(row.transform, "Border", "ui_round8_line", PangMenUiKit.Line);

            var pad = PangMenUiKit.Px(10f);
            var icon = PangMenUiKit.Node("Icon", row.transform);
            PangMenUiKit.At(icon, row.transform, PangMenUiKit.TL, PangMenUiKit.TL,
                new Vector2(pad, -pad), new Vector2(iconSize, iconSize));
            PangMenUiKit.Round(icon, "ui_round8", PangMenUiKit.Hex(0x171b1f), false);
            PangMenUiKit.Label(icon.transform, "Glyph", "", PangMenUiKit.Px(26f), PangMenUiKit.Gold2);
            PangMenUiKit.Border(icon.transform, "IconBorder", "ui_round8_line", PangMenUiKit.Line);

            var textX = pad + iconSize + PangMenUiKit.Px(10f);
            var textW = rowW - textX - 150f - PangMenUiKit.Px(14f);
            PangMenUiKit.Txt(row.transform, "NameText", "",
                PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(textX, -pad),
                new Vector2(textW, PangMenUiKit.Px(16f)),
                PangMenUiKit.Px(16f), PangMenUiKit.TextColor, TextAlignmentOptions.Left, 0f, false);
            PangMenUiKit.Txt(row.transform, "DescText", "",
                PangMenUiKit.TL, PangMenUiKit.TL,
                new Vector2(textX, -pad - PangMenUiKit.Px(16f) - PangMenUiKit.Px(2f)),
                new Vector2(textW, PangMenUiKit.Px(24f)),
                PangMenUiKit.Px(12f), PangMenUiKit.Hex(0xb9bec3), TextAlignmentOptions.TopLeft, 0f, true);
            PangMenUiKit.Txt(row.transform, "MetaText", "",
                PangMenUiKit.BL, PangMenUiKit.BL, new Vector2(textX, pad),
                new Vector2(textW, PangMenUiKit.Px(11f)),
                PangMenUiKit.Px(11f), PangMenUiKit.Muted, TextAlignmentOptions.Left, 0f, false);

            var action = PangMenUiKit.Button(row.transform, "ActionBtn", "解锁",
                PangMenUiKit.MR, PangMenUiKit.MR, new Vector2(-PangMenUiKit.Px(10f), 0f),
                new Vector2(150f, PangMenUiKit.Px(29f)),
                "ui_round8", PangMenUiKit.Hex(0x3a2f1c), PangMenUiKit.Hex(0x6b5730),
                PangMenUiKit.Px(13f), PangMenUiKit.Gold2, TextAlignmentOptions.Center, 0f, 0f, "ui_round8_line");
            action.Button.navigation = new Navigation { mode = Navigation.Mode.None };
            row.SetActive(false);
        }

        modal.SetActive(false);
    }
}
