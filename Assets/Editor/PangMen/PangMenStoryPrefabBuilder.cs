// [[
// [INPUT]: PangMenUiKit（主题/节点工厂）、_Art_PangMen 的立绘与 default、NotoSansSC-Bold SDF
// [OUTPUT]: Assets/Main/Prefabs/UI/PangMen/PangMenStory.prefab：序章正文（幕名/台词/提示/跳过+继续）与居中职业选择弹窗
// [POS]: 序章预制体生成器；按 H5 src/styles/main.css 的 story-* / story-modal / job-pick 规则以 1.5625 映射到 750
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
// ]]
using TMPro;
using UnityEditor;
using UnityEngine;
using UnityEngine.UI;

public static class PangMenStoryPrefabBuilder
{
    private const string PrefabPath = "Assets/Main/Prefabs/UI/PangMen/PangMenStory.prefab";

    private const float PadX = 25f;      // 16px
    private const float PadTop = 28.1f;  // 18px
    private const float PadBottom = 28.1f;
    private const float LineGap = 15.6f; // 10px

    private static readonly Color Ink = PangMenUiKit.Gold2;
    private static readonly Color Body = new Color(228 / 255f, 223 / 255f, 210 / 255f, 1f);
    private static readonly Color DescColor = new Color(185 / 255f, 190 / 255f, 195 / 255f, 1f);
    private static readonly Color PrimaryBg = new Color(58 / 255f, 47 / 255f, 28 / 255f, 1f);
    private static readonly Color PrimaryBorder = new Color(107 / 255f, 87 / 255f, 48 / 255f, 1f);

    public static void Save()
    {
        var root = Build();
        PrefabUtility.SaveAsPrefabAsset(root, PrefabPath);
        Object.DestroyImmediate(root);
    }

    // CSS background-size: cover —— 按较大的缩放比铺满目标框，居中放置
    private static void CoverFill(RectTransform rt, Vector2 spriteSize, float boxW, float boxH)
    {
        if (spriteSize.x <= 0f || spriteSize.y <= 0f) return;
        var scale = Mathf.Max(boxW / spriteSize.x, boxH / spriteSize.y);
        rt.sizeDelta = new Vector2(spriteSize.x * scale, spriteSize.y * scale);
        rt.anchoredPosition = Vector2.zero;
    }

    public static GameObject Build()
    {
        PangMenUiKit.Init();
        var root = new GameObject("PangMenStory", typeof(RectTransform));
        root.layer = 5;
        var rt = root.GetComponent<RectTransform>();
        rt.anchorMin = Vector2.zero;
        rt.anchorMax = Vector2.one;
        rt.offsetMin = Vector2.zero;
        rt.offsetMax = Vector2.zero;
        rt.pivot = new Vector2(0.5f, 0.5f);
        rt.localPosition = Vector3.zero;

        var bg = PangMenUiKit.Node("Bg", root.transform);
        PangMenUiKit.Stretch(bg, root.transform);
        // H5: background: #07080a url(board-bg-clean.png) center/cover + 中心亮四周暗的径向压暗
        var bgSprite = PangMenUiKit.H5BoardBg;
        if (bgSprite != null)
        {
            // cover：等比放大到铺满，超出部分由 RectMask2D 裁掉（直接拉伸会把 3:2 底图压变形）
            bg.AddComponent<RectMask2D>();
            var art = PangMenUiKit.Node("BgArt", bg.transform);
            PangMenUiKit.At(art, bg.transform, PangMenUiKit.MC, PangMenUiKit.MC, Vector2.zero, Vector2.zero);
            var artImg = art.AddComponent<Image>();
            artImg.sprite = bgSprite;
            artImg.color = Color.white;
            artImg.type = Image.Type.Simple;
            artImg.raycastTarget = false;
            CoverFill(art.GetComponent<RectTransform>(), bgSprite.rect.size, PangMenUiKit.DesignWidth, 1333f);
        }
        else
        {
            PangMenUiKit.Img(bg, PangMenUiKit.White, new Color(0.02f, 0.024f, 0.027f, 1f),
                Image.Type.Simple, true);
        }
        var bgShade = PangMenUiKit.Node("BgShade", bg.transform);
        PangMenUiKit.Stretch(bgShade, bg.transform);
        PangMenUiKit.Img(bgShade, PangMenUiKit.White, new Color(4 / 255f, 5 / 255f, 6 / 255f, 0.72f),
            Image.Type.Simple, false);

        var stageText = PangMenUiKit.Txt(root.transform, "StageText", "",
            PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(PadX, -PadTop),
            new Vector2(700f, 21.9f), PangMenUiKit.Px(14f), PangMenUiKit.Gold,
            TextAlignmentOptions.Left, 42.9f, false);

        var lineTop = PadTop + 21.9f + 18.75f;
        var lineArea = PangMenUiKit.Node("LineArea", root.transform);
        PangMenUiKit.At(lineArea, root.transform, PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(PadX, -lineTop), new Vector2(700f, 866f));
        // H5 .story-line：谁（2.4em 定宽）+ 台词（1.7 行高），逐行独立节点，旧行 0.42 透明
        for (var i = 1; i <= 12; i++)
        {
            var row = PangMenUiKit.Node("Row" + i, lineArea.transform);
            PangMenUiKit.At(row, lineArea.transform, PangMenUiKit.TL, PangMenUiKit.TL, Vector2.zero,
                new Vector2(700f, 48f));
            PangMenUiKit.Txt(row.transform, "Who", "",
                PangMenUiKit.TL, PangMenUiKit.TL, Vector2.zero,
                new Vector2(60f, 30f), PangMenUiKit.Px(16f), Ink,
                TextAlignmentOptions.TopLeft, 0f, false);
            var txt = PangMenUiKit.Txt(row.transform, "Txt", "",
                PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(75.6f, 0f),
                new Vector2(624.4f, 48f), PangMenUiKit.Px(18f), Body,
                TextAlignmentOptions.TopLeft, 0f, true);
            txt.lineSpacing = 20f;
            row.SetActive(false);
        }

        PangMenUiKit.Txt(root.transform, "HintText", "轻点画面任意处继续",
            PangMenUiKit.BR, PangMenUiKit.BR, new Vector2(-PadX, PadBottom + 69.4f + 12f),
            new Vector2(500f, 18.75f), PangMenUiKit.Px(12f), PangMenUiKit.Muted,
            TextAlignmentOptions.Right, 1.56f, false);

        var skip = PangMenUiKit.Button(root.transform, "SkipBtn", "跳过剧情",
            PangMenUiKit.BR, PangMenUiKit.BR, new Vector2(-(PadX + 131f + 15.6f), PadBottom),
            new Vector2(131f, 54.4f),
            "ui_round8", new Color(1f, 1f, 1f, 0f), PangMenUiKit.Line,
            PangMenUiKit.Px(14f), PangMenUiKit.TextColor, TextAlignmentOptions.Center, 0f, 0f, "ui_round8_line");
        skip.Button.navigation = new Navigation { mode = Navigation.Mode.None };

        var next = PangMenUiKit.Button(root.transform, "NextBtn", "继续",
            PangMenUiKit.BR, PangMenUiKit.BR, new Vector2(-PadX, PadBottom),
            new Vector2(131f, 54.4f),
            "ui_round8", PrimaryBg, PrimaryBorder,
            PangMenUiKit.Px(14f), PangMenUiKit.Gold2, TextAlignmentOptions.Center, 0f, 0f, "ui_round8_line");
        next.Button.navigation = new Navigation { mode = Navigation.Mode.None };

        BuildChoose(root.transform);
        return root;
    }

    private static void BuildChoose(Transform root)
    {
        // H5 .story-modal-wrap：全屏 rgba(4,5,6,.86)，居中 width min(360px,100%) 的金边弹窗
        var panel = PangMenUiKit.Node("ChoosePanel", root);
        PangMenUiKit.Stretch(panel, root);
        PangMenUiKit.Img(panel, PangMenUiKit.White, new Color(4 / 255f, 5 / 255f, 6 / 255f, 0.86f), Image.Type.Simple, true);

        var boxW = 562.5f;
        var boxH = 1116f;
        var box = PangMenUiKit.Node("Box", panel.transform);
        PangMenUiKit.At(box, panel.transform, PangMenUiKit.MC, PangMenUiKit.MC, Vector2.zero, new Vector2(boxW, boxH));
        PangMenUiKit.Img(box, PangMenUiKit.Kit("ui_round12"), PangMenUiKit.Panel, Image.Type.Sliced, true);
        PangMenUiKit.Border(box.transform, "BoxBorder", "ui_round12_line", PangMenUiKit.Gold);

        var headH = 71.2f;
        var title = PangMenUiKit.Txt(box.transform, "ChooseTitle", "择一道传承",
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -12f),
            new Vector2(boxW - 50f, 32.8f), PangMenUiKit.Px(21f), PangMenUiKit.Gold2,
            TextAlignmentOptions.Center, 19f, false);
        PangMenUiKit.Separator(box.transform, "HeadLine", PangMenUiKit.Line, headH, 1.5f);

        var bodyTop = headH;
        var bodyW = boxW - 43.75f;
        var tipTop = bodyTop + 18.75f;
        PangMenUiKit.Txt(box.transform, "ChooseTip", "",
            PangMenUiKit.TL, PangMenUiKit.TL, new Vector2(21.9f, -tipTop),
            new Vector2(bodyW, 44f), PangMenUiKit.Px(13f), Body,
            TextAlignmentOptions.TopLeft, 0f, true);

        var noteTop = tipTop + 50f;
        PangMenUiKit.Txt(box.transform, "ChooseNote", "上下滑动查看全部传承",
            PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -noteTop),
            new Vector2(bodyW, 17.2f), PangMenUiKit.Px(11f), PangMenUiKit.Muted,
            TextAlignmentOptions.Center, 0f, false);

        var cardW = bodyW;
        var cardH = 400f;
        var cardTop = noteTop + 34f;
        for (var i = 1; i <= 2; i++)
        {
            var top = cardTop + (i - 1) * (cardH + 18.75f);
            var card = PangMenUiKit.Button(box.transform, "Job" + i + "Btn", null,
                PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -top),
                new Vector2(cardW, cardH),
                "ui_round12", new Color(18 / 255f, 21 / 255f, 24 / 255f, 0.9f), PangMenUiKit.Line, 0f, PangMenUiKit.TextColor);
            card.Button.navigation = new Navigation { mode = Navigation.Mode.None };

            var photoW = 150f;
            var photoH = photoW * 380f / 300f;
            var photo = PangMenUiKit.Node("Job" + i + "Photo", card.Go.transform);
            PangMenUiKit.At(photo, card.Go.transform, PangMenUiKit.TC, PangMenUiKit.TC,
                new Vector2(0f, -12f), new Vector2(photoW, photoH));
            var sprite = i == 1
                ? PangMenUiKit.Art("Portraits/Shifo/realm_0.png")
                : PangMenUiKit.Art("UI/default.png");
            var img = PangMenUiKit.Img(photo, sprite, Color.white, Image.Type.Simple, false);
            img.preserveAspect = true;

            PangMenUiKit.Txt(card.Go.transform, "Job" + i + "Name", "",
                PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -(12f + photoH + 6f)),
                new Vector2(cardW - 50f, 37.5f), PangMenUiKit.Px(20f), PangMenUiKit.Gold2,
                TextAlignmentOptions.Center, 15f, false);
            var desc = PangMenUiKit.Txt(card.Go.transform, "Job" + i + "Desc", "",
                PangMenUiKit.TC, PangMenUiKit.TC, new Vector2(0f, -(12f + photoH + 6f + 37.5f + 6f)),
                new Vector2(cardW - 50f, 132f), PangMenUiKit.Px(13f), DescColor,
                TextAlignmentOptions.Top, 0f, true);
            desc.lineSpacing = 10f;
        }

        var footH = 10f + 84.4f + 14f;
        var footTop = boxH - footH;
        PangMenUiKit.Separator(box.transform, "FootLine", PangMenUiKit.Line, footTop, 1.5f);
        var confirm = PangMenUiKit.Button(box.transform, "ConfirmBtn", "就选这条路",
            PangMenUiKit.BC, PangMenUiKit.BC, new Vector2(0f, 14f),
            new Vector2(boxW - 43.75f, 84.4f),
            "ui_round8", PrimaryBg, PrimaryBorder,
            PangMenUiKit.Px(16f), PangMenUiKit.Gold2, TextAlignmentOptions.Center, 0f, 0f, "ui_round8_line");
        confirm.Button.navigation = new Navigation { mode = Navigation.Mode.None };

        panel.SetActive(false);
    }
}
