// [[
// [INPUT]: PangMenUiKit（色板/节点工厂）、PangMenArtSetup 的 UIKit 贴图（ui_round8/ui_round8_line/ui_round10_line/ui_round12/ui_round12_line/ui_circle/ui_circle_line/ui_white/ui_grad_gold）、NotoSansSC-Bold SDF
// [OUTPUT]: Assets/Main/Prefabs/UI/PangMen/PangMenMarket.prefab：全屏遮罩 + 719×1290 木色面板、浮动头部（标题/灵石/关闭）、4 页签、6 货架卡、3 暂存槽、储物袋 ScrollRect（78 格 60px 网格）、3 临时格、底栏、子弹窗（标题/正文/滑条/3 按钮/关闭）、Toast
// [POS]: 坊市/储物袋预制体生成器；几何按 Docs/pangmen-h5-ui-spec.md §2（H5 480×1.5625→750，面板 460×860→719×1344，画布高 1333.3 时取 719×1290），节点层级与 PangMenMarketView.lua 的 AddComponent 路径逐条对齐
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
// ]]
using TMPro;
using UnityEditor;
using UnityEngine;
using UnityEngine.UI;

public static class PangMenMarketPrefabBuilder
{
    private const string PrefabPath = "Assets/Main/Prefabs/UI/PangMen/PangMenMarket.prefab";

    // 设计画布：H5 480 宽 × 1.5625 = 750；高 750 * 1333.333 / 750
    private const float CanvasW = 750f;
    private const float CanvasH = 1333.3f;

    // H5 .mk-panel = 460×min(860,96vh) → 719×1344；画布只有 1333.3，取 719×1290 居中
    private const float PanelW = 719f;
    private const float PanelH = 1290f;
    private const float PanelLeft = (CanvasW - PanelW) * 0.5f;  // 15.5
    private const float PanelTop = (CanvasH - PanelH) * 0.5f;   // 21.65

    // H5 面板 padding 0 20 → 左右 31；内容宽 657
    private const float PadX = 31f;
    private const float InnerW = PanelW - PadX * 2f;            // 657
    private const float InnerLeft = PanelLeft + PadX;           // 46.5

    // 纵向分块（面板内 y）：头部 144 / 页签 53 / 货架 268 / 暂存 132 /
    // 储物袋标题 24 + 视口 350 / 提示 24 / 临时袋 134 / 底栏 84
    private const float TabsTop = 150f;
    private const float TabsH = 53f;
    private const float ShelfTop = 211f;
    private const float ShelfH = 268f;
    private const float StagingTop = 487f;
    private const float StagingH = 132f;
    private const float BagTitleTop = 627f;
    private const float BagTop = 659f;
    private const float BagH = 350f;
    private const float WarnTop = 1017f;
    private const float TempTop = 1049f;
    private const float TempH = 134f;
    private const float FootTop = 1191f;
    private const float FootH = 84f;

    // H5 商品 72×72 / 槽位 58×62 / 临时格 64 / 关闭 34 / 页签最小宽 58
    private const float PieceSize = 112.5f;
    private const float StagingSlotW = 90.6f;
    private const float StagingSlotH = 96.9f;
    private const float TempSlotSize = 100f;
    private const float CloseSize = 53f;
    private const float TabW = 91f;
    private const float TabH = 45f;
    private const float TabGap = 4.7f;

    // 储物袋：Lua CELL = 60，Content = cols*CELL × rows*CELL；78 格 6 列
    private const float CellSize = 60f;
    private const int BagCols = 6;
    private const int BagCellCount = 78;   // PangMenMarketView.CELL_COUNT
    private const int BagVisible = 30;     // 默认 6×5，其余由 Lua 按 info 开关

    private const float BagW = 390f;
    private const float BagLeft = PanelLeft + (PanelW - BagW) * 0.5f;   // 180（与 Lua 的 anchoredPosition.x 一致）

    // ---------------- 色板（H5 §0 / §2，禁用旧蓝紫） ----------------
    private static readonly Color Scrim = new Color(6 / 255f, 6 / 255f, 9 / 255f, 0.72f);
    private static readonly Color PanelBrown = PangMenUiKit.Hex(0x3a2117);
    private static readonly Color BagChrome = PangMenUiKit.Hex(0x241d15);
    private static readonly Color BagLine = PangMenUiKit.Hex(0x4a3d29);
    private static readonly Color DialogPanel = PangMenUiKit.Hex(0x15181b);
    private static readonly Color DialogLine = PangMenUiKit.Hex(0x43392a);
    private static readonly Color Gold = PangMenUiKit.Hex(0xc8a964);
    private static readonly Color Gold2 = PangMenUiKit.Hex(0xe8cf96);
    private static readonly Color HeadGold = PangMenUiKit.Hex(0xffdca0);
    private static readonly Color SoftGold = PangMenUiKit.Hex(0xffe0a8);
    private static readonly Color BagInfo = PangMenUiKit.Hex(0xcfc4ad);
    private static readonly Color Muted = PangMenUiKit.Hex(0x8b8f93);
    private static readonly Color BodyText = PangMenUiKit.Hex(0xd9d4c8);
    private static readonly Color SlotFill = new Color(20 / 255f, 16 / 255f, 12 / 255f, 0.55f);
    private static readonly Color CellFill = new Color(10 / 255f, 8 / 255f, 6 / 255f, 0.35f);
    private static readonly Color CellLine = PangMenUiKit.Hex(0x3a2f21);
    private static readonly Color CellText = PangMenUiKit.Hex(0xfff3d0);
    private static readonly Color TabFill = PangMenUiKit.Hex(0xf6efdd);
    private static readonly Color TabBorder = PangMenUiKit.Hex(0x6b4726);
    private static readonly Color TabUnderline = PangMenUiKit.Hex(0x4a3018);
    private static readonly Color TabTextColor = PangMenUiKit.Hex(0x2b2117);
    private static readonly Color FootBtnFill = new Color(30 / 255f, 18 / 255f, 12 / 255f, 0.78f);
    private static readonly Color FootBtnLine = PangMenUiKit.Hex(0x7a522e);
    private static readonly Color FootTipColor = PangMenUiKit.Hex(0xe8c98f);
    private static readonly Color DialogBtnFill = PangMenUiKit.Hex(0x2e261c);
    private static readonly Color CloseTop = PangMenUiKit.Hex(0xff9a3c);
    private static readonly Color CloseBottom = PangMenUiKit.Hex(0xe2601a);
    private static readonly Color CloseRing = PangMenUiKit.Hex(0xffd9a0);
    private static readonly Color CloseGlyph = PangMenUiKit.Hex(0xfff3df);
    private static readonly Color SliderTrack = PangMenUiKit.Hex(0x2e261c);

    [MenuItem("PangMen/Generate/PangMenMarket Prefab")]
    public static void Generate()
    {
        var root = Build();
        PrefabUtility.SaveAsPrefabAsset(root, PrefabPath);
        Object.DestroyImmediate(root);
        AssetDatabase.SaveAssets();
        AssetDatabase.Refresh();
        Debug.Log("[PangMen] PangMenMarket prefab generated: " + PrefabPath);
    }

    public static GameObject Build()
    {
        PangMenUiKit.Init();
        var root = new GameObject("PangMenMarket", typeof(RectTransform));
        root.layer = 5;
        var rt = root.GetComponent<RectTransform>();
        rt.SetParent(null, false);
        rt.anchorMin = Vector2.zero;
        rt.anchorMax = Vector2.one;
        rt.offsetMin = Vector2.zero;
        rt.offsetMax = Vector2.zero;
        rt.pivot = new Vector2(0.5f, 0.5f);

        BuildBackdrop(root.transform);
        BuildHead(root.transform);
        BuildTabs(root.transform);
        BuildShelf(root.transform);
        BuildStaging(root.transform);
        BuildBag(root.transform);
        BuildTemp(root.transform);
        BuildFoot(root.transform);
        BuildModal(root.transform);
        BuildToast(root.transform);
        return root;
    }

    // ------------------------------------------------------------------ 工具

    // 面板内 y → 根坐标 y（节点全部挂在窗口根下，与 Lua 的 anchoredPosition 语义一致）
    private static float F(float localTop)
    {
        return PanelTop + localTop;
    }

    private static RectTransform Place(GameObject go, Transform parent, float left, float top, float w, float h)
    {
        return PangMenUiKit.At(go, parent, PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(left, -top), new Vector2(w, h));
    }

    private static GameObject Node(Transform parent, string name, float left, float top, float w, float h)
    {
        var go = PangMenUiKit.Node(name, parent);
        Place(go, parent, left, top, w, h);
        return go;
    }

    // 九宫格贴图填充（raycast 默认关，只有按钮/遮罩打开）
    private static Image Patch(GameObject go, string kit, Color color, bool raycast = false)
    {
        return PangMenUiKit.Img(go, PangMenUiKit.Kit(kit), color, Image.Type.Sliced, raycast);
    }

    private static Image SolidFill(GameObject go, Color color, bool raycast = false)
    {
        return PangMenUiKit.Img(go, PangMenUiKit.Kit("ui_white"), color, Image.Type.Simple, raycast);
    }

    private static TextMeshProUGUI Txt(Transform parent, string name, string text, float left, float top, float w, float h,
        float size, Color color, TextAlignmentOptions align = TextAlignmentOptions.Center,
        float spacing = 0f, bool wrap = false)
    {
        return PangMenUiKit.Txt(parent, name, text,
            PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(left, -top), new Vector2(w, h),
            size, color, align, spacing, wrap);
    }

    // label == null 时不生成 Text 子节点（货架卡/格子自带 Name/Price/Stock/Label）
    private static PangMenUiKit.ButtonView Btn(Transform parent, string name, string label,
        float left, float top, float w, float h,
        string fillKit, Color fillColor, Color? borderColor,
        float fontSize, Color textColor,
        TextAlignmentOptions align = TextAlignmentOptions.Center, float spacing = 0f,
        string borderKit = null, float radiusInset = 0f)
    {
        var view = PangMenUiKit.Button(parent, name, label,
            PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(left, -top), new Vector2(w, h),
            fillKit, fillColor, borderColor, fontSize, textColor, align, spacing, radiusInset, borderKit);
        view.Button.navigation = new Navigation { mode = Navigation.Mode.None };
        return view;
    }

    // ------------------------------------------------------------------ 遮罩 + 面板

    private static void BuildBackdrop(Transform root)
    {
        // H5 .mk-overlay：rgba(6,6,9,.72)
        var scrim = PangMenUiKit.Node("Scrim", root);
        PangMenUiKit.Stretch(scrim, root);
        SolidFill(scrim, Scrim, true);

        // H5 .mk-panel：底 #3a2117、无边框、圆角 8 → 12.5
        var panel = Node(root, "Panel", PanelLeft, PanelTop, PanelW, PanelH);
        Patch(panel, "ui_round12", PanelBrown, true);
    }

    // ------------------------------------------------------------------ 头部（浮动，无背景条）

    private static void BuildHead(Transform root)
    {
        // 标题：H5 无标题条，这里给「坊市/储物袋」留出左上位置
        Txt(root, "TitleText", "坊市", InnerLeft, F(74f), 300f, 34f, 28f, Gold2,
            TextAlignmentOptions.Left, 1f);
        // 容量摘要（Lua: info.headerText）
        Txt(root, "BagInfoText", "容量：6×5", InnerLeft, F(108f), 300f, 24f, 18.75f, BagInfo,
            TextAlignmentOptions.Left);

        // H5 灵石胶囊：右 54(84) / 上 62(97)，字 12(18.75) #ffdca0 + 18(28) 铜钱图标
        // 图标紧跟文字左侧（右对齐文字会让图标飘到中间），关闭按钮左边界 660 前收住
        const float lingW = 150f;
        const float lingLeft = 498f;
        var icon = Node(root, "LingIcon", lingLeft - 34f, F(94f), 28f, 28f);
        PangMenUiKit.Img(icon, PangMenUiKit.Kit("ui_circle"),
            PangMenUiKit.Alpha(HeadGold, 0.16f), Image.Type.Simple, false);
        PangMenUiKit.Label(icon.transform, "Glyph", "灵", 16f, HeadGold);
        Txt(root, "LingText", "灵石 0", lingLeft, F(94f), lingW, 28f, 18.75f, HeadGold,
            TextAlignmentOptions.Left);

        BuildCloseBtn(root);
    }

    private static void BuildCloseBtn(Transform root)
    {
        // H5：34×34(53×53)、圆角 50%、边 2px #ffd9a0、橙渐变 #ff9a3c→#e2601a、字 22(34) #fff3df
        // right 14(22) / top 56(87.5)
        var left = PanelLeft + PanelW - 22f - CloseSize;
        var go = Node(root, "CloseBtn", left, F(84.5f), CloseSize, CloseSize);
        var img = PangMenUiKit.Img(go, PangMenUiKit.Kit("ui_circle"), CloseBottom, Image.Type.Simple, true);
        var mask = go.AddComponent<Mask>();
        mask.showMaskGraphic = true;
        var btn = go.AddComponent<Button>();
        btn.targetGraphic = img;
        btn.transition = Selectable.Transition.ColorTint;
        var colors = btn.colors;
        colors.normalColor = Color.white;
        colors.highlightedColor = new Color(1.08f, 1.08f, 1.08f, 1f);
        colors.pressedColor = new Color(0.86f, 0.86f, 0.86f, 1f);
        colors.selectedColor = Color.white;
        colors.disabledColor = new Color(1f, 1f, 1f, 1f);
        btn.colors = colors;
        btn.navigation = new Navigation { mode = Navigation.Mode.None };

        // 上半 #ff9a3c + 底座 #e2601a，靠 Mask 裁成圆
        var grad = Node(go.transform, "Gradient", 0f, 0f, CloseSize, 28f);
        SolidFill(grad, CloseTop);

        var ring = PangMenUiKit.Node("Ring", go.transform);
        PangMenUiKit.Stretch(ring, go.transform);
        PangMenUiKit.Img(ring, PangMenUiKit.Kit("ui_circle_line"), CloseRing, Image.Type.Simple, false);

        PangMenUiKit.Label(go.transform, "Text", "×", 34f, CloseGlyph);
    }

    // ------------------------------------------------------------------ 页签行

    private static void BuildTabs(Transform root)
    {
        // H5 .mk-tabs：高 34(53)、gap 3(4.7)、居中；页签最小宽 58(91)、纸片渐变 #fffdf6→#e7d9b9、边 #6b4726、下边 2px #4a3018
        var tabs = Node(root, "TabsPanel", InnerLeft, F(TabsTop), InnerW, TabsH);
        var rowW = 4 * TabW + 3 * TabGap;                       // 378.1
        var startX = (InnerW - rowW) * 0.5f;                    // 139.45
        for (var i = 0; i < 4; i++)
        {
            var left = startX + i * (TabW + TabGap);
            var tab = Btn(tabs.transform, "Tab" + (i + 1) + "Btn", "",
                left, 8f, TabW, TabH,
                "ui_round8", TabFill, TabBorder, 21.9f, TabTextColor,
                TextAlignmentOptions.Center, 0f, "ui_round8_line");
            tab.Text.enableWordWrapping = false;
            var underline = Node(tab.Go.transform, "Underline", 2f, TabH - 3.5f, TabW - 4f, 2f);
            SolidFill(underline, TabUnderline);
        }
    }

    // ------------------------------------------------------------------ 货架（6 件商品）

    private static void BuildShelf(Transform root)
    {
        // H5 .mk-goods：flex:2 的散货区；每件 72×72(112.5×112.5)
        var shelf = Node(root, "ShelfPanel", InnerLeft, F(ShelfTop), InnerW, ShelfH);
        Patch(shelf, "ui_round8", BagChrome, true);
        PangMenUiKit.Border(shelf.transform, "ShelfBorder", "ui_round8_line", BagLine);

        Txt(shelf.transform, "ShelfTitle", "货架 · 本轮 0 件", 16f, 8f, InnerW - 32f, 22f, 18.75f, SoftGold,
            TextAlignmentOptions.Left);

        // 3 列 × 2 行，列间距均分到货架宽度（H5 是散落堆，这里保持等距网格）
        var gapX = (InnerW - 32f - PieceSize * 3f) / 2f;         // 143.75
        var rowTop = new[] { 34f, 151.5f };
        for (var i = 0; i < 6; i++)
        {
            var col = i % 3;
            var row = i / 3;
            var card = Btn(shelf.transform, "Shelf" + (i + 1) + "Btn", null,
                16f + col * (PieceSize + gapX), rowTop[row], PieceSize, PieceSize,
                "ui_round8", SlotFill, BagLine, 0f, BodyText,
                TextAlignmentOptions.Center, 0f, "ui_round8_line", 1f);
            var w = PieceSize - 8f;
            Txt(card.Go.transform, "Name", "—", 4f, 6f, w, 46f, 17f, SoftGold,
                TextAlignmentOptions.Center, 0f, true);
            Txt(card.Go.transform, "Price", "", 4f, 52f, w, 26f, 17f, HeadGold,
                TextAlignmentOptions.Center);
            Txt(card.Go.transform, "Stock", "", 4f, 78f, w, 26f, 15f, PangMenUiKit.Hex(0xffe6a8),
                TextAlignmentOptions.Center);
        }
    }

    // ------------------------------------------------------------------ 暂存木台（3 槽）

    private static void BuildStaging(Transform root)
    {
        // H5 .mk-stage：固定高 88(137.5)、左右铺满；槽 58×62(90.6×96.9)、槽距 16(25)
        var staging = Node(root, "StagingPanel", PanelLeft, F(StagingTop), PanelW, StagingH);
        Patch(staging, "ui_round8", BagChrome, true);
        var topLine = Node(staging.transform, "TopLine", 0f, 0f, PanelW, 1.5f);
        SolidFill(topLine, BagLine);
        var bottomLine = Node(staging.transform, "BottomLine", 0f, StagingH - 1.5f, PanelW, 1.5f);
        SolidFill(bottomLine, BagLine);

        Txt(staging.transform, "StagingTitle", "暂存 0/3 · 点击入袋", 16f, 4f, PanelW - 32f, 22f, 17f, SoftGold,
            TextAlignmentOptions.Left);

        var rowW = 3 * StagingSlotW + 2 * 25f;                  // 321.8
        var startX = (PanelW - rowW) * 0.5f;                    // 198.6
        for (var i = 0; i < 3; i++)
        {
            Btn(staging.transform, "Staging" + (i + 1) + "Btn", "",
                startX + i * (StagingSlotW + 25f), 30f, StagingSlotW, StagingSlotH,
                "ui_round8", SlotFill, BagLine, 17f, BodyText,
                TextAlignmentOptions.Center, 0f, "ui_round8_line", 1f);
        }
    }

    // ------------------------------------------------------------------ 储物袋（标题 + 78 格网格）

    private static void BuildBag(Transform root)
    {
        Txt(root, "BagTitle", "储物袋 · 6×5 · 30 格", BagLeft, F(BagTitleTop), BagW, 24f, 18.75f, SoftGold,
            TextAlignmentOptions.Center);

        // H5 .mk-bag 视口：边 1px #4a3d29；Lua 运行时改 sizeDelta（390×350 / 390×750）
        var bag = Node(root, "BagViewport", BagLeft, F(BagTop), BagW, BagH);
        Patch(bag, "ui_round8", BagChrome, true);
        PangMenUiKit.Border(bag.transform, "BagBorder", "ui_round8_line", BagLine);

        var viewport = Node(bag.transform, "Viewport", 8f, 8f, BagW - 16f, BagH - 16f);
        viewport.AddComponent<RectMask2D>();

        var contentW = BagCols * CellSize;                      // 360
        var contentH = 5 * CellSize;                            // 300
        var contentLeft = (BagW - 16f - contentW) * 0.5f;       // 7：6 列网格在视口内居中
        var content = Node(viewport.transform, "Content", contentLeft, 0f, contentW, contentH);

        for (var i = 0; i < BagCellCount; i++)
        {
            var col = i % BagCols;
            var row = i / BagCols;
            var cell = Btn(content.transform, "Cell" + (i + 1), null,
                col * CellSize, row * CellSize, CellSize, CellSize,
                "ui_round12", CellFill, CellLine, 0f, CellText,
                TextAlignmentOptions.Center, 0f, "ui_round12_line", 1f);
            PangMenUiKit.Label(cell.Go.transform, "Label", "", 15.6f, CellText);
            // 默认只亮 6×5，其余由 Lua 按 info.rows/cols 开关
            cell.Go.SetActive(i < BagVisible);
        }

        var scroll = bag.AddComponent<ScrollRect>();
        scroll.viewport = viewport.GetComponent<RectTransform>();
        scroll.content = content.GetComponent<RectTransform>();
        scroll.horizontal = false;
        scroll.vertical = true;
        scroll.movementType = ScrollRect.MovementType.Clamped;
        scroll.inertia = true;
        scroll.scrollSensitivity = 25f;

        // 储物袋不足时的警示条（Lua: RefreshBag 里 SetActive）
        Txt(root, "WarnText", "", BagLeft, F(WarnTop), BagW, 24f, 18f, FootTipColor,
            TextAlignmentOptions.Center);
    }

    // ------------------------------------------------------------------ 临时袋子（3 槽）

    private static void BuildTemp(Transform root)
    {
        // H5 .mk-temp：上/下边 1px #4a3d29，标题楷体 12(18.75) #cfc4ad 居中压在线上，槽 64(100)、边 1px #4a3d29、圆角 2
        var temp = Node(root, "TempPanel", PanelLeft, F(TempTop), PanelW, TempH);
        Patch(temp, "ui_round8", BagChrome, true);
        var topLine = Node(temp.transform, "TopLine", 0f, 12f, PanelW, 1.5f);
        SolidFill(topLine, BagLine);
        var bottomLine = Node(temp.transform, "BottomLine", 0f, TempH - 1.5f, PanelW, 1.5f);
        SolidFill(bottomLine, BagLine);

        var titleBg = Node(temp.transform, "TitleBg", 289.5f, 0f, 140f, 26f);
        SolidFill(titleBg, PanelBrown);
        Txt(temp.transform, "TempTitle", "临时袋子 0/3", 289.5f, 0f, 140f, 26f, 18.75f, BagInfo,
            TextAlignmentOptions.Center);

        var rowW = 3 * TempSlotSize + 2 * 25f;                  // 350
        var startX = (PanelW - rowW) * 0.5f;                    // 184.5
        for (var i = 0; i < 3; i++)
        {
            Btn(temp.transform, "Temp" + (i + 1) + "Btn", "",
                startX + i * (TempSlotSize + 25f), 30f, TempSlotSize, TempSlotSize,
                "ui_round8", SlotFill, BagLine, 17f, BodyText,
                TextAlignmentOptions.Center, 0f, "ui_round8_line", 1f);
        }
    }

    // ------------------------------------------------------------------ 底栏

    private static void BuildFoot(Transform root)
    {
        // H5 底部：gap 6、居中、padding-top 8；按钮 4/10 padding、11(17) 字、底 rgba(30,18,12,.78)、边 #7a522e、字 #ffdca0
        var foot = Node(root, "FootPanel", InnerLeft, F(FootTop), InnerW, FootH);

        // 「刷新」「升级」互斥显示，三枚按钮居中排一行（Lua 控制 active）
        var btnW = new[] { 140f, 140f, 180f };
        var names = new[] { "RefreshBtn", "UpgradeBtn", "ArrangeBtn" };
        var labels = new[] { "刷新", "升级", "一键整理" };
        var total = btnW[0] + btnW[1] + btnW[2] + 12f;          // 472
        var x = (InnerW - total) * 0.5f;                        // 92.5
        for (var i = 0; i < 3; i++)
        {
            Btn(foot.transform, names[i], labels[i], x, 0f, btnW[i], 44f,
                "ui_round8", FootBtnFill, FootBtnLine, 17f, HeadGold,
                TextAlignmentOptions.Center, 0f, "ui_round8_line", 1f);
            x += btnW[i] + 6f;
        }

        Txt(foot.transform, "FootTip",
            "点货架购买；点暂存物品入袋；点袋内物品查看详情/售卖/移动", 0f, 50f, InnerW, 26f,
            15.6f, FootTipColor, TextAlignmentOptions.Center, 0f, false);
    }

    // ------------------------------------------------------------------ 子弹窗

    private static void BuildModal(Transform root)
    {
        var mask = PangMenUiKit.Node("ModalMask", root);
        PangMenUiKit.Stretch(mask, root);
        SolidFill(mask, Scrim, true);

        var maskBtn = PangMenUiKit.Node("ModalMaskBtn", mask.transform);
        PangMenUiKit.Stretch(maskBtn, mask.transform);
        SolidFill(maskBtn, new Color(1f, 1f, 1f, 0f), true);
        var maskButton = maskBtn.AddComponent<Button>();
        maskButton.targetGraphic = maskBtn.GetComponent<Image>();
        maskButton.transition = Selectable.Transition.None;
        maskButton.navigation = new Navigation { mode = Navigation.Mode.None };

        // H5 .mk-sub：宽 min(400,100%)(625)、底 #1a1712→按任务用 #15181b、边 #43392a、圆角 12
        const float boxW = 625f;
        const float boxH = 506f;
        var box = Node(mask.transform, "ModalBox", (CanvasW - boxW) * 0.5f, (CanvasH - boxH) * 0.5f, boxW, boxH);
        Patch(box, "ui_round12", DialogPanel, true);
        PangMenUiKit.Border(box.transform, "BoxBorder", "ui_round12_line", DialogLine);

        Txt(box.transform, "ModalTitle", "", 12f, 12f, 460f, 32f, 26.6f, Gold2,
            TextAlignmentOptions.Left, 1f);
        Btn(box.transform, "ModalCloseBtn", "关闭", 541f, 10f, 72f, 36f,
            "ui_round8", new Color(1f, 1f, 1f, 0f), DialogLine, 18.75f, BodyText,
            TextAlignmentOptions.Center, 0f, "ui_round8_line", 1f);

        Txt(box.transform, "ModalBody", "", 12f, 56f, 601f, 300f, 20.3f, BodyText,
            TextAlignmentOptions.TopLeft, 0f, true);

        BuildSlider(box.transform, "ModalSlider", 12f, 362f, 601f, 34f);
        Txt(box.transform, "ModalSliderLabel", "", 12f, 400f, 601f, 26f, 18.75f, Muted,
            TextAlignmentOptions.Center);

        var btnNames = new[] { "ModalBtn1", "ModalBtn2", "ModalBtn3" };
        for (var i = 0; i < 3; i++)
        {
            Btn(box.transform, btnNames[i], "", 12f + i * 200f, 436f, 180f, 56f,
                "ui_round8", DialogBtnFill, BagLine, 18.75f, Gold2,
                TextAlignmentOptions.Center, 0f, "ui_round8_line", 1f);
        }

        mask.SetActive(false);
    }

    // UISlider 在 Lua 侧 OnCreate 里直接读 fillRect 的 Image，必须把 fillRect/handleRect 接好
    private static void BuildSlider(Transform parent, string name, float left, float top, float w, float h)
    {
        var go = Node(parent, name, left, top, w, h);
        Patch(go, "ui_round8", SliderTrack, true);
        var slider = go.AddComponent<Slider>();
        slider.direction = Slider.Direction.LeftToRight;
        slider.minValue = 0f;
        slider.maxValue = 1f;
        slider.wholeNumbers = true;
        slider.transition = Selectable.Transition.None;
        slider.navigation = new Navigation { mode = Navigation.Mode.None };

        var fillArea = PangMenUiKit.Node("FillArea", go.transform);
        var fillAreaRt = PangMenUiKit.Stretch(fillArea, go.transform, 6f, 0f, 6f, 0f);
        var fill = PangMenUiKit.Node("Fill", fillArea.transform);
        var fillRt = fill.GetComponent<RectTransform>();
        fillRt.SetParent(fillArea.transform, false);
        fillRt.anchorMin = Vector2.zero;
        fillRt.anchorMax = Vector2.one;
        fillRt.pivot = new Vector2(0.5f, 0.5f);
        fillRt.offsetMin = Vector2.zero;
        fillRt.offsetMax = Vector2.zero;
        Patch(fill, "ui_round8", Gold, false);
        slider.fillRect = fillRt;

        var handleArea = PangMenUiKit.Node("HandleSlideArea", go.transform);
        var handleAreaRt = PangMenUiKit.Stretch(handleArea, go.transform, 12f, 0f, 12f, 0f);
        var handle = PangMenUiKit.Node("Handle", handleArea.transform);
        var handleRt = handle.GetComponent<RectTransform>();
        handleRt.SetParent(handleArea.transform, false);
        handleRt.anchorMin = new Vector2(0f, 0f);
        handleRt.anchorMax = new Vector2(0f, 1f);
        handleRt.pivot = new Vector2(0.5f, 0.5f);
        handleRt.sizeDelta = new Vector2(24f, 0f);
        handleRt.anchoredPosition = Vector2.zero;
        var handleImg = PangMenUiKit.Img(handle, PangMenUiKit.Kit("ui_circle"), Gold2, Image.Type.Simple, true);
        slider.handleRect = handleRt;
        slider.targetGraphic = handleImg;
        slider.value = 0f;

        // 变量避免未使用告警
        if (fillAreaRt == null || handleAreaRt == null) Debug.LogWarning("[PangMen] slider area missing");
    }

    // ------------------------------------------------------------------ Toast

    private static void BuildToast(Transform root)
    {
        // H5 Toast：left 50% / bottom 96(150) / 字 14(21.9) #d9d4c8；Lua 只绑文本，故无底框
        Txt(root, "ToastText", "", 100f, 1146.65f, 550f, 34f, 21.9f, BodyText,
            TextAlignmentOptions.Center, 0f, false);
    }
}
