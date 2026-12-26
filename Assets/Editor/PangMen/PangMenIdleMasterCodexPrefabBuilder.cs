// [[
// [INPUT]: PangMenUiKit（主题/节点工厂）、PangMenArtSetup 的 UIKit 圆角/胶囊/渐变贴图、NotoSansSC-Bold SDF
// [OUTPUT]: Assets/Main/Prefabs/UI/PangMen/PangMenIdle.prefab、PangMenMaster.prefab、PangMenCodex.prefab（底部抽屉×2 + 整屏图鉴）
// [POS]: P4 挂机/师父/图鉴三窗口预制体生成器；按 Docs/pangmen-h5-ui-spec.md §4/§5 与 §3 以 1.5625 映射到 750 设计宽
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
// ]]
using TMPro;
using UnityEditor;
using UnityEngine;
using UnityEngine.UI;

public static class PangMenIdleMasterCodexPrefabBuilder
{
    private const string PrefabDir = "Assets/Main/Prefabs/UI/PangMen";
    private const float DesignW = 750f;
    private const float DesignH = 1333.3f;

    // H5 main.css 数值（480 设计宽）× 1.5625 = Unity 750 设计宽
    private const float PadX = 21.875f;       // 14px
    private const float PadTop = 18.75f;      // 12px
    private const float PadBottom = 25f;      // 16px
    private const float LineGap = 15.6f;      // 10px
    private const float HeadH = 78f;          // 头部：padding 12 + 楷体 21（33）行 + 分隔线
    private const float HeadTitleSize = 33f;  // 楷体 21px
    private const float BlockBtnH = 68f;      // 主按钮 block：padding 12 + 楷体 16px
    private const float BodySize = 21.9f;     // 14px
    private const float SubSize = 18.75f;     // 12px
    private const float NoteSize = 20.3f;     // 13px
    private const float SmallBtnH = 44f;      // 「关闭」小按钮

    private static readonly Color ScrimFill = new Color(4 / 255f, 5 / 255f, 6 / 255f, 0.72f);
    private static readonly Color PageBg = PangMenUiKit.Hex(0x0a0c0e);
    private static readonly Color PrimaryFill = PangMenUiKit.Hex(0x3a2f1c);
    private static readonly Color PrimaryLine = PangMenUiKit.Hex(0x6b5730);
    private static readonly Color InputFill = PangMenUiKit.Hex(0x0e1114);
    private static readonly Color TrackFill = PangMenUiKit.Hex(0x1f252b);
    private static readonly Color ProgressFill = PangMenUiKit.Hex(0xd9bb7c);
    private static readonly Color InsetFill = new Color(8 / 255f, 10 / 255f, 12 / 255f, 0.5f);
    private static readonly Color LogFill = new Color(8 / 255f, 10 / 255f, 12 / 255f, 0.5f);
    private static readonly Color GhostFill = new Color(1f, 1f, 1f, 0.02f);
    private static readonly Color TopBtnFill = new Color(28 / 255f, 33 / 255f, 38 / 255f, 0.92f);
    private static readonly Color GridFill = PangMenUiKit.Hex(0x0d0f12);

    // ===================================================================
    // 菜单入口
    // ===================================================================

    [MenuItem("PangMen/Generate/PangMenIdle Prefab")]
    public static void GenerateIdle()
    {
        Save(BuildIdle(), "PangMenIdle");
    }

    [MenuItem("PangMen/Generate/PangMenMaster Prefab")]
    public static void GenerateMaster()
    {
        Save(BuildMaster(), "PangMenMaster");
    }

    [MenuItem("PangMen/Generate/PangMenCodex Prefab")]
    public static void GenerateCodex()
    {
        Save(BuildCodex(), "PangMenCodex");
    }

    // ===================================================================
    // 挂机奖励（H5 底部抽屉 .modal.sheet，spec §4）
    // ===================================================================

    private static GameObject BuildIdle()
    {
        var root = Root("PangMenIdle");
        var t = root.transform;

        Scrim(t);

        const float rateH = 56f;      // 说明行 14px，两行
        const float balanceH = 23f;   // 副行 12px
        const float warnH = 26f;
        const float chipH = 52.4f;
        const float inputH = 62.5f;
        const float previewH = 60f;

        // 运行态：进度条 10(15.6) + 进度文字 + 可领说明 + 警示 + 按钮行
        var runningH = 15.6f + LineGap + warnH + LineGap + warnH + LineGap + 24f + LineGap + BlockBtnH;
        // 起始态：警示 + 四个预设 + 自定义输入 + 预览 + 开始 + 直到
        var startH = warnH + LineGap + chipH + LineGap + inputH + LineGap + previewH + LineGap
            + BlockBtnH + LineGap + BlockBtnH;
        var panelH = Mathf.Max(runningH, startH);

        var bodyH = rateH + LineGap + balanceH + LineGap + panelH;
        var sheetH = HeadH + PadTop + bodyH + PadBottom;
        var sheetTop = DesignH - sheetH;

        var bodyW = DesignW - PadX * 2f;

        Sheet(t, sheetH, "ui_sheet");

        // 头部：标题「枯坐修行」楷体 21(33) 字距 3(4.7) + 「关闭」小按钮
        Label(t, "TitleText", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(PadX, -(sheetTop + PadTop)), new Vector2(300f, 39.6f),
            HeadTitleSize, PangMenUiKit.Gold2, TextAlignmentOptions.Left, 4.7f, false).text = "枯坐修行";
        Button(t, "CloseBtn", "关闭", PangMenUiKit.TR, PangMenUiKit.TR,
            new Vector2(-PadX, -(sheetTop + 17f)), new Vector2(72f, SmallBtnH),
            "ui_round8", GhostFill, PangMenUiKit.Line, NoteSize, PangMenUiKit.Muted);
        PangMenUiKit.Separator(t, "HeadLine", PangMenUiKit.Line, sheetTop + HeadH, 1.56f);

        var rateTop = sheetTop + PadTop + HeadH;
        Label(t, "RateText", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(PadX, -rateTop), new Vector2(bodyW, rateH),
            BodySize, PangMenUiKit.TextColor, TextAlignmentOptions.TopLeft, 0f, true, 12f);
        var balanceTop = rateTop + rateH + LineGap;
        Label(t, "BalanceText", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(PadX, -balanceTop), new Vector2(bodyW, balanceH),
            SubSize, PangMenUiKit.Muted, TextAlignmentOptions.TopLeft);

        // Panel / RunningPanel / StartPanel 路径被 PangMenIdleView 绑定，必须保持根下两层
        var panelTop = balanceTop + balanceH + LineGap;
        var panel = PangMenUiKit.Node("Panel", t);
        PangMenUiKit.At(panel, t, PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(PadX, -panelTop), new Vector2(bodyW, panelH));
        BuildIdleRunning(panel.transform, bodyW, runningH);
        BuildIdleStart(panel.transform, bodyW, warnH, chipH, inputH, previewH);

        // H5 通用 Toast：居中、bottom 96(150)、max-width 86%。
        // Idle 视图只绑定 ToastText 一个 TMP 节点，且靠清空文字隐藏，不会关掉底板；
        // 因此这里不挂深色胶囊底（否则空文案时会留一块常驻底板），仅保留文字节点。
        Label(t, "ToastText", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(52.5f, -(DesignH - 150f - 51f)), new Vector2(645f, 51f),
            21.9f, PangMenUiKit.TextColor, TextAlignmentOptions.Center, 0f, true);

        return root;
    }

    private static void BuildIdleRunning(Transform panel, float width, float height)
    {
        var running = PangMenUiKit.Node("RunningPanel", panel);
        PangMenUiKit.At(running, panel, PangMenUiKit.TL, PangMenUiKit.TL,
            Vector2.zero, new Vector2(width, height));
        // 运行态与起始态互斥，默认只显示 StartPanel；PangMenIdleView:RefreshView 会切换
        running.SetActive(false);

        // 进度条：高 10(15.6)、圆角 999、边 #2a3138、填充金色
        var bg = Frame("ProgressBg", running.transform, PangMenUiKit.TL, PangMenUiKit.TL,
            Vector2.zero, new Vector2(width, 15.6f), "ui_pill", TrackFill, PangMenUiKit.Line);
        var fill = PangMenUiKit.Node("ProgressFill", bg);
        PangMenUiKit.Stretch(fill, bg, 1.56f, 1.56f, 1.56f, 1.56f);
        var fillImg = PangMenUiKit.Img(fill, PangMenUiKit.Kit("ui_pill"), ProgressFill, Image.Type.Filled, false);
        fillImg.fillMethod = Image.FillMethod.Horizontal;
        fillImg.fillOrigin = (int)Image.OriginHorizontal.Left;
        fillImg.fillAmount = 0f;

        var top = 15.6f + LineGap;
        Label(running.transform, "ProgressText", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(0f, -top), new Vector2(width, 26f),
            BodySize, PangMenUiKit.TextColor, TextAlignmentOptions.Left, 0f, false);
        top += 26f + LineGap;
        Label(running.transform, "ClaimText", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(0f, -top), new Vector2(width, 26f),
            BodySize, PangMenUiKit.TextColor, TextAlignmentOptions.Left, 0f, false);
        top += 26f + LineGap;
        Label(running.transform, "RunningWarnText", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(0f, -top), new Vector2(width, 24f),
            NoteSize, PangMenUiKit.Red, TextAlignmentOptions.Left, 0f, false);
        top += 24f + LineGap;

        var halfW = (width - 12.5f) * 0.5f;
        Button(running.transform, "ClaimBtn", string.Empty, PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(0f, -top), new Vector2(halfW, BlockBtnH),
            "ui_round8", PrimaryFill, PrimaryLine, 25f, PangMenUiKit.Gold2);
        Button(running.transform, "CancelBtn", "取消挂机", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(halfW + 12.5f, -top), new Vector2(halfW, BlockBtnH),
            "ui_round8", GhostFill, PangMenUiKit.Line, BodySize, PangMenUiKit.TextColor);
    }

    private static void BuildIdleStart(Transform panel, float width, float warnH, float chipH, float inputH, float previewH)
    {
        var start = PangMenUiKit.Node("StartPanel", panel);
        var startH = warnH + LineGap + chipH + LineGap + inputH + LineGap + previewH + LineGap
            + BlockBtnH + LineGap + BlockBtnH;
        PangMenUiKit.At(start, panel, PangMenUiKit.TL, PangMenUiKit.TL,
            Vector2.zero, new Vector2(width, startH));

        Label(start.transform, "StartWarnText", PangMenUiKit.TL, PangMenUiKit.TL,
            Vector2.zero, new Vector2(width, warnH),
            NoteSize, PangMenUiKit.Red, TextAlignmentOptions.Left, 0f, false);

        // 快捷时长 chips：4 列、gap 6(9.4)、padding 9 2、圆角 8
        var chipGap = 9.4f;
        var chipW = (width - chipGap * 3f) / 4f;
        var presets = new[] { "15 分钟", "30 分钟", "1 小时", "2 小时" };
        var chipTop = warnH + LineGap;
        for (var i = 0; i < 4; i++)
        {
            Button(start.transform, "Preset" + (i + 1) + "Btn", presets[i],
                PangMenUiKit.TL, PangMenUiKit.TL,
                new Vector2(i * (chipW + chipGap), -chipTop), new Vector2(chipW, chipH),
                "ui_round8", PangMenUiKit.Panel2, PangMenUiKit.Line, NoteSize, PangMenUiKit.TextColor);
        }

        // 自定义分钟输入：高 40(62.5)、圆角 8、边 #2a3138、底 #0e1114
        var inputTop = chipTop + chipH + LineGap;
        Input(start.transform, "CustomInput", new Vector2(0f, -inputTop), new Vector2(width, inputH),
            "自定义分钟（≥5）");

        var previewTop = inputTop + inputH + LineGap;
        Label(start.transform, "PreviewText", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(0f, -previewTop), new Vector2(width, previewH),
            BodySize, PangMenUiKit.TextColor, TextAlignmentOptions.TopLeft, 0f, true, 20f);

        var startTop = previewTop + previewH + LineGap;
        Button(start.transform, "StartBtn", "开始挂机", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(0f, -startTop), new Vector2(width, BlockBtnH),
            "ui_round8", PrimaryFill, PrimaryLine, 25f, PangMenUiKit.Gold2);
        var untilTop = startTop + BlockBtnH + LineGap;
        Button(start.transform, "UntilBtn", "直到灵石耗光", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(0f, -untilTop), new Vector2(width, BlockBtnH),
            "ui_round8", GhostFill, PangMenUiKit.Line, BodySize, PangMenUiKit.TextColor);
    }

    // ===================================================================
    // 师父问答（与挂机同款底部抽屉，spec §5 头部规则）
    // ===================================================================

    private static GameObject BuildMaster()
    {
        var root = Root("PangMenMaster");
        var t = root.transform;

        // 抽屉高度按内容自适应（H5 .modal.sheet 由内容撑高）：聊天区 330 + 4 问 + 关闭
        const float logH = 330f;
        var sheetH = Mathf.Round(DesignH * 0.84f) - (590f - logH);
        var sheetTop = DesignH - sheetH;
        const float questionH = BlockBtnH;
        const float questionGap = 12.5f;
        var bodyW = DesignW - PadX * 2f;

        Scrim(t);
        Sheet(t, sheetH, "ui_sheet");

        Label(t, "TitleText", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(PadX, -(sheetTop + PadTop)), new Vector2(300f, 39.6f),
            HeadTitleSize, PangMenUiKit.Gold2, TextAlignmentOptions.Left, 4.7f, false).text = "师父";
        Button(t, "CloseBtn", "关闭", PangMenUiKit.TR, PangMenUiKit.TR,
            new Vector2(-PadX, -(sheetTop + 17f)), new Vector2(72f, SmallBtnH),
            "ui_round8", GhostFill, PangMenUiKit.Line, NoteSize, PangMenUiKit.Muted);
        PangMenUiKit.Separator(t, "HeadLine", PangMenUiKit.Line, sheetTop + HeadH, 1.56f);

        // 聊天记录：LogArea 内 ScrollRect（viewport = LogArea，content = LogText）
        var logTop = sheetTop + PadTop + HeadH;
        var logArea = Frame("LogArea", t, PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(PadX, -logTop), new Vector2(bodyW, logH),
            "ui_round8", LogFill, PangMenUiKit.Line);
        logArea.gameObject.AddComponent<RectMask2D>();
        var logText = Label(logArea, "LogText", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(15.6f, -15.6f), new Vector2(bodyW - 31.25f, 1000f),
            SubSize, PangMenUiKit.TextColor, TextAlignmentOptions.TopLeft, 0f, true, 20f);
        var scroll = logArea.gameObject.AddComponent<ScrollRect>();
        scroll.viewport = logArea;
        scroll.content = logText.rectTransform;
        scroll.horizontal = false;
        scroll.vertical = true;
        scroll.movementType = ScrollRect.MovementType.Clamped;
        scroll.inertia = true;
        scroll.scrollSensitivity = 25f;

        // 四个问题按钮 + 「没有了」
        var questionTop = logTop + logH + LineGap;
        for (var i = 0; i < 4; i++)
        {
            var top = questionTop + i * (questionH + questionGap);
            var view = Button(t, "Question" + (i + 1) + "Btn", null,
                PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(PadX, -top),
                new Vector2(bodyW, questionH),
                "ui_round8", PangMenUiKit.Panel2, PangMenUiKit.Line, BodySize, PangMenUiKit.TextColor);
            Label(view.Go.transform, "Text", PangMenUiKit.TL, PangMenUiKit.TL,
                new Vector2(18.75f, -12f), new Vector2(bodyW - 37.5f, questionH - 24f),
                BodySize, PangMenUiKit.TextColor, TextAlignmentOptions.Left, 0f, true, 18f);
        }

        var doneTop = questionTop + 4f * (questionH + questionGap) - questionGap + LineGap;
        Button(t, "DoneBtn", "没有了", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(PadX, -doneTop), new Vector2(bodyW, BlockBtnH),
            "ui_round8", PrimaryFill, PrimaryLine, 25f, PangMenUiKit.Gold2);

        return root;
    }

    // ===================================================================
    // 图鉴（H5 整屏页，spec §3）
    // ===================================================================

    private static GameObject BuildCodex()
    {
        var root = Root("PangMenCodex");
        var t = root.transform;

        var bg = PangMenUiKit.Node("Bg", t);
        PangMenUiKit.Stretch(bg, t);
        PangMenUiKit.Img(bg, PangMenUiKit.White, PageBg, Image.Type.Simple, true);

        // 顶栏：padding 12 14、底部 1px 分隔线、标题楷体 24(37.5) 居中、右侧「返回」
        const float topBarH = 86f;
        const float topMargin = 18.75f; // 12px
        Label(t, "TitleText", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2((DesignW - 400f) * 0.5f, -(topBarH - 45f) * 0.5f), new Vector2(400f, 45f),
            37.5f, PangMenUiKit.Gold2, TextAlignmentOptions.Center, 6.25f, false).text = "图鉴";
        Button(t, "BackBtn", "返回", PangMenUiKit.TR, PangMenUiKit.TR,
            new Vector2(-PadX, -19f), new Vector2(88f, 48f),
            "ui_round8", TopBtnFill, PangMenUiKit.Line, BodySize, PangMenUiKit.TextColor);
        PangMenUiKit.Separator(t, "TopBarLine", PangMenUiKit.Line, topBarH, 1.56f);

        // 页签：3 等分、gap 8(12.5)、外层 padding 10 12
        const float tabBarH = 87.3f;
        const float tabH = 56f;
        var tabGap = 12.5f;
        var tabW = (DesignW - topMargin * 2f - tabGap * 2f) / 3f;
        var tabs = new[] { "怪物", "职业", "珍宝" };
        for (var i = 0; i < 3; i++)
        {
            Button(t, "Tab" + (i + 1) + "Btn", tabs[i], PangMenUiKit.TL, PangMenUiKit.TL,
                new Vector2(topMargin + i * (tabW + tabGap), -(topBarH + 15.6f)),
                new Vector2(tabW, tabH),
                "ui_round8", PangMenUiKit.Panel2, PangMenUiKit.Line, 23.4f, PangMenUiKit.Muted);
        }

        // 网格外框：外边距 12(18.75)、padding 8(12.5)、边 1px、圆角 8
        var gridTop = topBarH + tabBarH;
        var gridH = DesignH - gridTop - topMargin;
        const float gridPad = 12.5f;
        var gridW = DesignW - topMargin * 2f;
        Frame("GridBox", t, PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(topMargin, -gridTop), new Vector2(gridW, gridH),
            "ui_round8", GridFill, PangMenUiKit.Line);

        Label(t, "EmptyText", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2((DesignW - 600f) * 0.5f, -(gridTop + gridH * 0.5f - 13f)),
            new Vector2(600f, 26f),
            BodySize, PangMenUiKit.Muted, TextAlignmentOptions.Center, 0f, false);

        // 4 列方形卡片：单格 161.7(103.5×1.5625)，gap 8(12.5)，共 20 格
        // 注意：PangMenCodexView 以 "Card{N}Btn" 相对根节点绑定（Transform.Find 不做递归），
        // 因此卡片必须是根的直接子节点，不能再套一层 ScrollRect/Content 容器。
        var cardGap = 12.5f;
        var cardSize = (gridW - gridPad * 2f - cardGap * 3f) / 4f;
        var gridInnerTop = gridTop + gridPad;
        var gridInnerLeft = topMargin + gridPad;
        for (var i = 0; i < 20; i++)
        {
            var col = i % 4;
            var row = i / 4;
            var view = Button(t, "Card" + (i + 1) + "Btn", string.Empty,
                PangMenUiKit.TL, PangMenUiKit.TL,
                new Vector2(gridInnerLeft + col * (cardSize + cardGap),
                    -(gridInnerTop + row * (cardSize + cardGap))),
                new Vector2(cardSize, cardSize),
                "ui_round8", PangMenUiKit.Panel2, PangMenUiKit.Line, SubSize, PangMenUiKit.TextColor);
            if (view.Text != null)
            {
                view.Text.enableWordWrapping = true;
                view.Text.lineSpacing = 14f;
                view.Text.margin = new Vector4(7.8f, 15.6f, 7.8f, 15.6f);
            }
        }

        BuildCodexDetail(t);
        return root;
    }

    private static void BuildCodexDetail(Transform root)
    {
        // 详情弹窗：宽 min(360px,100%-32px)=562.5、底 #15181b、边 #c8a964、圆角 12
        var mask = PangMenUiKit.Node("DetailMask", root);
        PangMenUiKit.Stretch(mask, root);

        var maskBtn = PangMenUiKit.Node("DetailMaskBtn", mask.transform);
        PangMenUiKit.Stretch(maskBtn, mask.transform);
        var maskImg = PangMenUiKit.Img(maskBtn, PangMenUiKit.White, ScrimFill, Image.Type.Simple, true);
        var maskButton = maskBtn.AddComponent<Button>();
        maskButton.targetGraphic = maskImg;
        maskButton.transition = Selectable.Transition.None;
        maskButton.navigation = new Navigation { mode = Navigation.Mode.None };

        const float boxW = 562.5f;
        const float boxH = 625f;
        var box = PangMenUiKit.Node("DetailBox", mask.transform);
        PangMenUiKit.At(box, mask.transform, PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2((DesignW - boxW) * 0.5f, -(DesignH - boxH) * 0.5f),
            new Vector2(boxW, boxH));
        PangMenUiKit.Img(box, PangMenUiKit.Kit("ui_round12"), PangMenUiKit.Panel, Image.Type.Sliced, true);
        PangMenUiKit.Border(box.transform, "BoxBorder", "ui_round12_line", PangMenUiKit.Gold);

        const float contentW = boxW - 43.75f;
        Label(box.transform, "DetailTitle", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(21.875f, -21.875f), new Vector2(contentW, 37.5f),
            28f, PangMenUiKit.Gold2, TextAlignmentOptions.Center, 3f, false);

        var iconSize = 218.75f;
        Label(box.transform, "DetailIcon", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2((boxW - iconSize) * 0.5f, -74.975f), new Vector2(iconSize, iconSize),
            62.5f, PangMenUiKit.TextColor, TextAlignmentOptions.Center, 0f, false);

        // 描述区：min-height 140、padding 10(15.6)、边 #2a3138、圆角 6、底 rgba(8,10,12,.5)
        // DetailDesc 被视图绑定为 TMP 节点，底板另起同级节点（一个 GameObject 只能有一个 Graphic）
        var descTop = 312.475f;
        var descRect = new Vector2(21.875f, -descTop);
        var descSize = new Vector2(contentW, 140f);
        Frame("DetailDescBg", box.transform, PangMenUiKit.TL, PangMenUiKit.TL, descRect, descSize,
            "ui_round8", InsetFill, PangMenUiKit.Line);
        var descText = Label(box.transform, "DetailDesc", PangMenUiKit.TL, PangMenUiKit.TL,
            descRect, descSize, NoteSize, PangMenUiKit.TextColor,
            TextAlignmentOptions.TopLeft, 0f, true, 16f);
        descText.margin = new Vector4(15.6f, 15.6f, 15.6f, 15.6f);

        Label(box.transform, "DetailMeta", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(21.875f, -468.075f), new Vector2(contentW, 60f),
            SubSize, PangMenUiKit.Muted, TextAlignmentOptions.TopLeft, 0f, true, 16f);

        Button(box.transform, "DetailCloseBtn", "关闭", PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2((boxW - 180f) * 0.5f, -546.825f), new Vector2(180f, 56f),
            "ui_round8", PrimaryFill, PrimaryLine, 25f, PangMenUiKit.Gold2);

        mask.SetActive(false);
    }

    // ===================================================================
    // 共用积木
    // ===================================================================

    private static GameObject Root(string name)
    {
        PangMenUiKit.Init();
        var root = new GameObject(name, typeof(RectTransform));
        root.layer = 5;
        var rt = root.GetComponent<RectTransform>();
        rt.anchorMin = Vector2.zero;
        rt.anchorMax = Vector2.one;
        rt.pivot = new Vector2(0.5f, 0.5f);
        rt.offsetMin = Vector2.zero;
        rt.offsetMax = Vector2.zero;
        rt.localPosition = Vector3.zero;
        rt.localScale = Vector3.one;
        return root;
    }

    private static void Scrim(Transform root)
    {
        var scrim = PangMenUiKit.Node("Scrim", root);
        PangMenUiKit.Stretch(scrim, root);
        PangMenUiKit.Img(scrim, PangMenUiKit.White, ScrimFill, Image.Type.Simple, true);
    }

    // H5 .modal.sheet：全宽、贴底、上圆角 14(22)、底 #15181b、上边 1px #2a3138
    private static void Sheet(Transform root, float height, string kit)
    {
        var sheet = PangMenUiKit.Node("Sheet", root);
        var rt = sheet.GetComponent<RectTransform>();
        rt.anchorMin = new Vector2(0f, 0f);
        rt.anchorMax = new Vector2(1f, 0f);
        rt.pivot = new Vector2(0.5f, 0f);
        rt.anchoredPosition = Vector2.zero;
        rt.sizeDelta = new Vector2(0f, height);
        PangMenUiKit.Img(sheet, PangMenUiKit.Kit(kit), PangMenUiKit.Panel, Image.Type.Sliced, true);
        PangMenUiKit.Border(sheet.transform, "SheetBorder", kit + "_line", PangMenUiKit.Line);
    }

    private static RectTransform Node(string name, Transform parent, Vector2 anchor, Vector2 pivot,
        Vector2 pos, Vector2 size)
    {
        var go = PangMenUiKit.Node(name, parent);
        return PangMenUiKit.At(go, parent, anchor, pivot, pos, size);
    }

    private static RectTransform Frame(string name, Transform parent, Vector2 anchor, Vector2 pivot,
        Vector2 pos, Vector2 size, string kit, Color fill, Color? border)
    {
        var rt = Node(name, parent, anchor, pivot, pos, size);
        PangMenUiKit.Img(rt.gameObject, PangMenUiKit.Kit(kit), fill, Image.Type.Sliced, true);
        if (border.HasValue)
        {
            PangMenUiKit.Border(rt, "Border", kit + "_line", border.Value);
        }
        return rt;
    }

    private static TextMeshProUGUI Label(Transform parent, string name, Vector2 anchor, Vector2 pivot,
        Vector2 pos, Vector2 size, float fontSize, Color color,
        TextAlignmentOptions align = TextAlignmentOptions.TopLeft, float spacing = 0f,
        bool wrap = true, float lineSpacing = 0f)
    {
        var tmp = PangMenUiKit.Txt(parent, name, string.Empty, anchor, pivot, pos, size,
            fontSize, color, align, spacing, wrap);
        if (lineSpacing > 0f) tmp.lineSpacing = lineSpacing;
        return tmp;
    }

    private static PangMenUiKit.ButtonView Button(Transform parent, string name, string label,
        Vector2 anchor, Vector2 pivot, Vector2 pos, Vector2 size,
        string kit, Color fill, Color? border, float fontSize, Color textColor,
        TextAlignmentOptions align = TextAlignmentOptions.Center, float spacing = 0f)
    {
        var view = PangMenUiKit.Button(parent, name, label, anchor, pivot, pos, size,
            kit, fill, border, fontSize, textColor, align, spacing);
        view.Button.navigation = new Navigation { mode = Navigation.Mode.None };
        return view;
    }

    // TMP_InputField（UITMPInput 绑定在 CustomInput 节点自身）
    private static TMP_InputField Input(Transform parent, string name, Vector2 pos, Vector2 size, string placeholder)
    {
        var rt = Frame(name, parent, PangMenUiKit.TL, PangMenUiKit.TL, pos, size,
            "ui_round8", InputFill, PangMenUiKit.Line);
        var input = rt.gameObject.AddComponent<TMP_InputField>();
        input.targetGraphic = rt.GetComponent<Image>();
        input.transition = Selectable.Transition.ColorTint;
        input.navigation = new Navigation { mode = Navigation.Mode.None };
        input.contentType = TMP_InputField.ContentType.IntegerNumber;
        input.lineType = TMP_InputField.LineType.SingleLine;
        input.characterLimit = 4;
        input.richText = false;

        var area = Node("TextArea", rt, PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(15.6f, -10.9f), new Vector2(size.x - 31.25f, size.y - 21.9f));
        area.gameObject.AddComponent<RectMask2D>();

        var text = TextArea("Text", area, string.Empty, PangMenUiKit.TextColor, BodySize);
        var hint = TextArea("Placeholder", area, placeholder, PangMenUiKit.Muted, BodySize);

        input.textViewport = area;
        input.textComponent = text;
        input.placeholder = hint;
        return input;
    }

    private static TextMeshProUGUI TextArea(string name, Transform parent, string value, Color color, float size)
    {
        var rt = PangMenUiKit.Node(name, parent);
        PangMenUiKit.Stretch(rt, parent);
        var tmp = rt.AddComponent<TextMeshProUGUI>();
        StyleText(tmp, size, color, TextAlignmentOptions.Left, 0f, false, 0f);
        tmp.text = value;
        return tmp;
    }

    private static void StyleText(TextMeshProUGUI tmp, float size, Color color, TextAlignmentOptions align,
        float spacing, bool wrap, float lineSpacing)
    {
        tmp.font = PangMenUiKit.Font;
        tmp.text = string.Empty;
        tmp.fontSize = size;
        tmp.color = color;
        tmp.alignment = align;
        tmp.enableWordWrapping = wrap;
        tmp.raycastTarget = false;
        tmp.overflowMode = TextOverflowModes.Overflow;
        tmp.characterSpacing = spacing;
        tmp.richText = false;
        tmp.lineSpacing = lineSpacing > 0f ? lineSpacing : 8f;
    }

    private static void EnsureFolder()
    {
        if (AssetDatabase.IsValidFolder(PrefabDir)) return;
        if (!AssetDatabase.IsValidFolder("Assets/Main/Prefabs/UI"))
        {
            AssetDatabase.CreateFolder("Assets/Main/Prefabs", "UI");
        }
        AssetDatabase.CreateFolder("Assets/Main/Prefabs/UI", "PangMen");
    }

    private static void Save(GameObject root, string name)
    {
        EnsureFolder();
        var path = PrefabDir + "/" + name + ".prefab";
        PrefabUtility.SaveAsPrefabAsset(root, path);
        Object.DestroyImmediate(root);
        AssetDatabase.SaveAssets();
        Debug.Log("[PangMen] prefab generated: " + path);
    }
}
