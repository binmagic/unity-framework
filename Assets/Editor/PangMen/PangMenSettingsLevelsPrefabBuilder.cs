// [[
// [INPUT]: PangMenUiKit（主题/字号换算/节点与按钮工厂/Kit 贴图）、NotoSansSC-Bold SDF、UGUI Slider、TMP_InputField
// [OUTPUT]: Assets/Main/Prefabs/UI/PangMen/PangMenSettings.prefab（设置居中弹窗）与 PangMenLevels.prefab（选关居中弹窗）
// [POS]: 设置/选关两窗的预制体生成器；几何按 H5 src/styles/main.css §1 设置 / §6 选关 以 1.5625 映射到 750×1333.3，
//        节点名与 PangMenSettingsView / PangMenLevelsView 的 AddComponent 路径一一对应
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
// ]]
using TMPro;
using UnityEditor;
using UnityEngine;
using UnityEngine.UI;

public static class PangMenSettingsLevelsPrefabBuilder
{
    private const string PrefabDir = "Assets/Main/Prefabs/UI/PangMen";
    private const string SettingsPath = PrefabDir + "/PangMenSettings.prefab";
    private const string LevelsPath = PrefabDir + "/PangMenLevels.prefab";

    // ---- H5 px × 1.5625 的公共间距 ----
    private const float PadX = 21.875f;        // 14  左右内边距
    private const float PadTop = 18.75f;       // 12  上内边距
    private const float PadBottom = 25f;       // 16  下内边距
    private const float PkgGap = 12.5f;        // 8   行/卡片间距
    private const float HeadH = 71.25f;        // 12/14 padding + 18px 标题 + 1px 分隔线
    private const float HeadRowH = 34.375f;    // 22  二级页头行高
    private const float SmallBtnH = 45.3125f;  // 29  开关/小按钮高
    private const float SwitchRowH = 45.3125f; // 29  开关行高
    private const float SliderH = 34.375f;     // 22  滑条行高
    private const float VolumeLabelH = 24f;
    private const float LinkRowH = 57.5f;      // 关于页链接行（padding 10 12 + 14px 文本）

    // ---- 设置面板：H5 .set-modal 宽 min(340px,100%-28px)=531、最大高 82%=1093 ----
    private const float SetPanelW = 531f;
    private const float SetPanelH = 520f;      // 由最高的「存档」页内容撑开，远小于 82% 上限
    private const float SetBodyTop = HeadH + PadTop;                       // 90
    private const float SetBodyW = SetPanelW - PadX * 2f;                  // 487.25
    private const float SetBodyH = SetPanelH - SetBodyTop - PadBottom;     // 405
    private const float CardW = (SetBodyW - PkgGap) * 0.5f;                // 237.375
    private const float CardH = 106.25f;                                   // 68 最小高

    // ---- 选关弹窗：H5 .center-box 宽 min(320px,100%-40px)=500、最大高 70%=933 ----
    private const float LvPanelW = 500f;
    private const float LvBodyW = LvPanelW - PadX * 2f;                    // 456.25
    private const float LvRowH = 130f;
    private const float LvRowGap = 6.25f;                                  // 4
    private const float LvBtnsTop = HeadH + PadTop;                        // 90
    private const float LvBackTop = LvBtnsTop + LvRowH * 3f + LvRowGap * 2f + PkgGap;            // 505
    private const float LvPanelH = LvBackTop + SmallBtnH + PadBottom;      // 575.3125

    private static readonly Color CardBg = PangMenUiKit.Panel2;
    private static readonly Color PrimaryBg = PangMenUiKit.Hex(0x3a2f1c);
    private static readonly Color PrimaryBorder = PangMenUiKit.Hex(0x6b5730);
    private static readonly Color TrackBg = PangMenUiKit.Hex(0x232a30);
    private static readonly Color GoldWash = new Color(200 / 255f, 169 / 255f, 100 / 255f, 0.12f);
    private static readonly Color DocInk = PangMenUiKit.Hex(0xd7d2c6);
    private static readonly Color InputBg = PangMenUiKit.Hex(0x0e1114);
    private static readonly Color DangerBorder = new Color(210 / 255f, 90 / 255f, 70 / 255f, 0.55f);
    private static readonly Color Clear = new Color(1f, 1f, 1f, 0f);

    // 当前正在摆放的容器尺寸（锚点 MC 的容器），供 PPos 换算
    private static float _pw = SetPanelW;
    private static float _ph = SetPanelH;

    [MenuItem("PangMen/Generate/PangMenSettings Prefab")]
    public static void GenerateSettingsPrefab()
    {
        EnsureFolder();
        var root = BuildSettings();
        PrefabUtility.SaveAsPrefabAsset(root, SettingsPath);
        Object.DestroyImmediate(root);
        AssetDatabase.SaveAssets();
        Debug.Log("[PangMen] saved " + SettingsPath);
    }

    [MenuItem("PangMen/Generate/PangMenLevels Prefab")]
    public static void GenerateLevelsPrefab()
    {
        EnsureFolder();
        var root = BuildLevels();
        PrefabUtility.SaveAsPrefabAsset(root, LevelsPath);
        Object.DestroyImmediate(root);
        AssetDatabase.SaveAssets();
        Debug.Log("[PangMen] saved " + LevelsPath);
    }

    private static void EnsureFolder()
    {
        if (AssetDatabase.IsValidFolder(PrefabDir)) return;
        if (!AssetDatabase.IsValidFolder("Assets/Main/Prefabs"))
        {
            AssetDatabase.CreateFolder("Assets/Main", "Prefabs");
        }
        if (!AssetDatabase.IsValidFolder("Assets/Main/Prefabs/UI"))
        {
            AssetDatabase.CreateFolder("Assets/Main/Prefabs", "UI");
        }
        AssetDatabase.CreateFolder("Assets/Main/Prefabs/UI", "PangMen");
    }

    private static GameObject NewRoot(string name)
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

    // ------------------------------------------------------------------ 设置

    public static GameObject BuildSettings()
    {
        PangMenUiKit.Init();
        var root = NewRoot("PangMenSettings");

        // H5 .modal-wrap rgba(4,5,6,.72) 全屏遮罩
        var scrim = PangMenUiKit.Node("Mask", root.transform);
        PangMenUiKit.Stretch(scrim, root.transform);
        PangMenUiKit.Img(scrim, PangMenUiKit.White, PangMenUiKit.ModalScrim, Image.Type.Simple, true);

        _pw = SetPanelW;
        _ph = SetPanelH;

        // H5 .set-modal：底 #15181b、边 1px #2a3138、圆角 12(19)
        var box = PangMenUiKit.Node("Box", root.transform);
        PangMenUiKit.At(box, root.transform, PangMenUiKit.MC, PangMenUiKit.MC, Vector2.zero,
            new Vector2(SetPanelW, SetPanelH));
        PangMenUiKit.Img(box, PangMenUiKit.Kit("ui_round12"), PangMenUiKit.Panel, Image.Type.Sliced, true);
        PangMenUiKit.Border(box.transform, "BoxBorder", "ui_round12_line", PangMenUiKit.Line);
        PangMenUiKit.Separator(box.transform, "HeadLine", PangMenUiKit.Line, HeadH, 1.5f);

        // 头部：标题「设置」楷体 18(28.125) #e8cf96 字距 3(4.7)；右侧「关闭」20.3 幽灵按钮
        PText(root.transform, "TitleText", "设置", PadX, PadTop, 300f, 33.75f,
            28.125f, PangMenUiKit.Gold2, TextAlignmentOptions.Left, 4.6875f);
        PButton(root.transform, "CloseBtn", "关闭", SetPanelW - PadX - 72f, 13f, 72f, SmallBtnH,
            "ui_round8", Clear, PangMenUiKit.Line, 20.3125f, PangMenUiKit.TextColor);

        BuildHomePage(root.transform);
        BuildSoundPage(root.transform);
        BuildFeelPage(root.transform);
        BuildSavePage(root.transform);
        BuildAboutPage(root.transform);
        BuildDocMask(root.transform);
        BuildConfirmMask(root.transform);

        // H5 Toast：bottom 96(150)、居中、14(21.875) #d9d4c8
        PangMenUiKit.Txt(root.transform, "ToastText", "", PangMenUiKit.BC, PangMenUiKit.BC,
            new Vector2(0f, 150f), new Vector2(600f, 45f), 21.875f, PangMenUiKit.TextColor,
            TextAlignmentOptions.Center, 0f, true).lineSpacing = 0f;

        return root;
    }

    private static void BuildHomePage(Transform root)
    {
        var page = Page(root, "HomePanel");

        // H5 .set-grid：2 列 gap 8(12.5)；卡片最小高 68(106.25)
        Card(page.transform, "SoundCard", "声音", "音乐 35% · 音效 70%", 0f, 0f);
        Card(page.transform, "FeelCard", "体验", "精细 · 震动开", CardW + PkgGap, 0f);
        Card(page.transform, "SaveCard", "存档", "导出 / 导入 / 重置", 0f, CardH + PkgGap);
        Card(page.transform, "AboutCard", "关于", "v1.0.0", CardW + PkgGap, CardH + PkgGap);

        var gridBottom = CardH * 2f + PkgGap;
        // 底部：「调试 · GM」block 幽灵按钮（宽 100%、padding 12、16(25)）
        var gmTop = gridBottom + PkgGap;
        var gmH = 67.5f;
        PButton(page.transform, "GmBtn", "调试 · GM", 0f, gmTop, SetBodyW, gmH,
            "ui_round8", Clear, PangMenUiKit.Line, 25f, PangMenUiKit.TextColor);
        // 说明 12(18.75) #8b8f93「已通关 N 场 · 失守 N 场」
        PText(page.transform, "StatsText", "", 0f, gmTop + gmH + PkgGap, SetBodyW, 25f,
            18.75f, PangMenUiKit.Muted, TextAlignmentOptions.Center);
    }

    private static void Card(Transform parent, string name, string title, string value, float x, float y)
    {
        // H5 .set-card：边 #2a3138、圆角 10(15.6)、底 #1c2126、padding 12 12 10
        var view = PangMenUiKit.Button(parent, name, null, PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(x, -y), new Vector2(CardW, CardH),
            "ui_round10", CardBg, PangMenUiKit.Line, 0f, PangMenUiKit.TextColor);
        view.Button.navigation = new Navigation { mode = Navigation.Mode.None };

        LocalText(view.Go.transform, "Name", title, PadTop, 15.625f, CardW - 37.5f, 27.5f,
            21.875f, PangMenUiKit.Gold2, TextAlignmentOptions.Left, 0.78125f);
        LocalText(view.Go.transform, "Value", value, PadTop, 46.875f, CardW - 62.5f, 50f,
            17.1875f, PangMenUiKit.Muted, TextAlignmentOptions.TopLeft, 0f, true);
        // 右下箭头「›」13(20.3) #8b8f93
        LocalText(view.Go.transform, "Arrow", "›", CardW - PadTop - 20f, CardH - 15.625f - 28f, 20f, 28f,
            20.3125f, PangMenUiKit.Muted, TextAlignmentOptions.Right);
    }

    private static void BuildSoundPage(Transform root)
    {
        var page = Page(root, "SoundPage");
        var t = page.transform;
        BuildPageHead(t, "声音");

        var switch1 = HeadRowH + PkgGap;
        SwitchRow(t, "MusicLabel", "MusicNote", "MusicSwitchBtn",
            "背景音乐", "大厅与战斗中循环播放", switch1);

        var vol1 = switch1 + SwitchRowH + PkgGap;
        VolumeRow(t, "MusicVolumeLabel", "MusicVolumePct", "MusicVolumeSlider", "音乐音量", "35%", vol1);

        var switch2 = vol1 + VolumeLabelH + 6f + SliderH + PkgGap;
        SwitchRow(t, "SfxLabel", "SfxNote", "SfxSwitchBtn",
            "游戏音效", "点击、建造与战斗音效", switch2);

        var vol2 = switch2 + SwitchRowH + PkgGap;
        VolumeRow(t, "SfxVolumeLabel", "SfxVolumePct", "SfxVolumeSlider", "音效音量", "70%", vol2);

        page.SetActive(false);
    }

    private static void BuildFeelPage(Transform root)
    {
        var page = Page(root, "FeelPage");
        var t = page.transform;
        BuildPageHead(t, "体验");

        var vibTop = HeadRowH + PkgGap;
        SwitchRow(t, "VibrateLabel", "VibrateNote", "VibrateSwitchBtn",
            "震动反馈", "手机震一下；桌面与网页无效", vibTop);

        // 画面档位 chips：gap 6(9.375)、padding 6 12、13(20.3)、圆角 8
        var qTop = vibTop + SwitchRowH + PkgGap;
        PText(t, "QualityLabel", "画面", 0f, qTop, SetBodyW - 120f, 26f,
            21.875f, PangMenUiKit.TextColor, TextAlignmentOptions.Left);
        PText(t, "QualityNote", "流畅＝省电，降低渲染分辨率，低端机更稳", 0f, qTop + 28f, SetBodyW, 46f,
            18f, PangMenUiKit.Muted, TextAlignmentOptions.TopLeft, 0f, true);

        var chipTop = qTop + 28f + 46f + 6f;
        var chipW = (SetBodyW - 9.375f) * 0.5f;
        PButton(t, "QualityHighBtn", "✓ 精细", 0f, chipTop, chipW, 43.75f,
            "ui_round8", GoldWash, PangMenUiKit.Gold, 20.3125f, PangMenUiKit.Gold2);
        PButton(t, "QualityLowBtn", "流畅", chipW + 9.375f, chipTop, chipW, 43.75f,
            "ui_round8", CardBg, PangMenUiKit.Line, 20.3125f, PangMenUiKit.Muted);

        var guideTop = chipTop + 43.75f + PkgGap;
        SwitchRow(t, "GuideLabel", "GuideNote", "GuideSwitchBtn",
            "师父引导", "关闭后跳过全部引导", guideTop);

        page.SetActive(false);
    }

    private static void BuildSavePage(Transform root)
    {
        var page = Page(root, "SavePage");
        var t = page.transform;
        BuildPageHead(t, "存档");

        var labelTop = HeadRowH + PkgGap;
        PText(t, "SaveLabel", "本机存档", 0f, labelTop, SetBodyW, 26f,
            21.875f, PangMenUiKit.TextColor, TextAlignmentOptions.Left);

        // 三个小按钮：导出 / 导入 / 重置（重置为危险样式）
        var btnTop = labelTop + 26f + 6f;
        var btnW = (SetBodyW - 9.375f * 2f) / 3f;
        PButton(t, "ExportBtn", "导出", 0f, btnTop, btnW, SmallBtnH,
            "ui_round8", PrimaryBg, PrimaryBorder, 20.3125f, PangMenUiKit.Gold2);
        PButton(t, "ImportBtn", "导入", btnW + 9.375f, btnTop, btnW, SmallBtnH,
            "ui_round8", PrimaryBg, PrimaryBorder, 20.3125f, PangMenUiKit.Gold2);
        PButton(t, "ResetBtn", "重置", (btnW + 9.375f) * 2f, btnTop, btnW, SmallBtnH,
            "ui_round8", CardBg, DangerBorder, 20.3125f, PangMenUiKit.Red);

        var noteTop = btnTop + SmallBtnH + PkgGap;
        PText(t, "SaveNote", "导出会把设置一起带走，换设备后不必重新调。", 0f, noteTop, SetBodyW, 25f,
            18f, PangMenUiKit.Muted, TextAlignmentOptions.TopLeft, 0f, true);
        var hintTop = noteTop + 25f + 6f;
        PText(t, "ImportHint", "把导出的 JSON 粘贴到下方后点击「导入」", 0f, hintTop, SetBodyW, 25f,
            18f, PangMenUiKit.Muted, TextAlignmentOptions.TopLeft);
        var inputTop = hintTop + 25f + 6f;
        InputField(t, "ImportInput", 0f, inputTop, SetBodyW, Mathf.Max(90f, SetBodyH - inputTop - 6f),
            "粘贴存档 JSON", 18.75f);

        page.SetActive(false);
    }

    private static void BuildAboutPage(Transform root)
    {
        var page = Page(root, "AboutPage");
        var t = page.transform;
        BuildPageHead(t, "关于");

        // H5 .set-link：宽 100%、padding 10 12、14(21.875)、边 #2a3138、圆角 8、底 #1c2126
        var top = HeadRowH + PkgGap;
        var step = LinkRowH + PkgGap;
        LinkRow(t, "TermsBtn", "用户协议", top);
        LinkRow(t, "PrivacyBtn", "隐私政策", top + step);
        LinkRow(t, "RatingBtn", "适龄提示 · 12+", top + step * 2f);
        LinkRow(t, "FeedbackBtn", "问题反馈", top + step * 3f);
        // 末行「版本 v1.x.x」：静态前缀 + 视图层写入的版本号
        var versionTop = top + step * 4f + 6f;
        PText(t, "VersionLabel", "版本", 0f, versionTop, 60f, 26f,
            18.75f, PangMenUiKit.Muted, TextAlignmentOptions.Left);
        PText(t, "VersionText", "", 60f, versionTop, SetBodyW - 60f, 26f,
            18.75f, PangMenUiKit.Muted, TextAlignmentOptions.Left);

        page.SetActive(false);
    }

    private static void LinkRow(Transform parent, string name, string label, float top)
    {
        var view = PButton(parent, name, label, 0f, top, SetBodyW, LinkRowH,
            "ui_round8", CardBg, PangMenUiKit.Line, 21.875f, PangMenUiKit.TextColor, TextAlignmentOptions.Left);
        view.Text.rectTransform.offsetMin = new Vector2(PadTop, 0f);
        view.Text.rectTransform.offsetMax = new Vector2(-PadTop * 3f, 0f);
        // 右侧「›」#8b8f93
        LocalText(view.Go.transform, "Arrow", "›", SetBodyW - PadTop - 20f, 15f, 16f, 27.5f,
            20.3125f, PangMenUiKit.Muted, TextAlignmentOptions.Right);
    }

    private static void BuildPageHead(Transform parent, string pageTitle)
    {
        // H5 二级页头：返回「‹ 设置」楷体 12.5(19.53) #8b8f93；页名楷体 13(20.3) #c8a964 字距 1
        PButton(parent, "BackBtn", "‹ 设置", 0f, 0f, 150f, HeadRowH,
            "ui_round8", Clear, null, 19.53125f, PangMenUiKit.Muted, TextAlignmentOptions.Left);
        var title = PText(parent, "PageTitle", pageTitle, 155f, 3f, 240f, 28.4375f,
            20.3125f, PangMenUiKit.Gold, TextAlignmentOptions.Left, 1.5625f);
        title.lineSpacing = 0f;
    }

    private static void SwitchRow(Transform parent, string labelName, string noteName, string buttonName,
        string label, string note, float top)
    {
        // H5 开关行：左标题 14(21.875) #d9d4c8 + 副标 11.5(18) #8b8f93；右按钮 padding 6 10、13(20.3)、高 29(45.3)
        PText(parent, labelName, label, 0f, top, SetBodyW - 110f, 27.5f,
            21.875f, PangMenUiKit.TextColor, TextAlignmentOptions.Left);
        PText(parent, noteName, note, 0f, top + 27.5f, SetBodyW - 110f, 23f,
            18f, PangMenUiKit.Muted, TextAlignmentOptions.TopLeft);
        PButton(parent, buttonName, "已开启", SetBodyW - 96f, top, 96f, SwitchRowH,
            "ui_round8", PrimaryBg, PrimaryBorder, 20.3125f, PangMenUiKit.Gold2);
    }

    private static void VolumeRow(Transform parent, string labelName, string pctName, string sliderName,
        string label, string pct, float top)
    {
        // H5 音量行：标题行 13(20.3) #8b8f93 + 右侧百分比 #e8cf96；滑条高 22(34.375)
        PText(parent, labelName, label, 0f, top, SetBodyW - 130f, VolumeLabelH,
            20.3125f, PangMenUiKit.Muted, TextAlignmentOptions.Left);
        PText(parent, pctName, pct, SetBodyW - 120f, top, 120f, VolumeLabelH,
            20.3125f, PangMenUiKit.Gold2, TextAlignmentOptions.Right);
        SliderBar(parent, sliderName, 0f, top + VolumeLabelH + 6f, SetBodyW, SliderH);
    }

    private static void BuildDocMask(Transform root)
    {
        _pw = SetPanelW;
        _ph = SetPanelH;

        var mask = PangMenUiKit.Node("DocMask", root);
        PangMenUiKit.Stretch(mask, root);
        PangMenUiKit.Img(mask, PangMenUiKit.White, PangMenUiKit.ModalScrim, Image.Type.Simple, true);

        var maskBtnGo = PangMenUiKit.Node("DocMaskBtn", mask.transform);
        PangMenUiKit.Stretch(maskBtnGo, mask.transform);
        var maskImg = PangMenUiKit.Img(maskBtnGo, PangMenUiKit.White, Clear, Image.Type.Simple, true);
        var maskBtn = maskBtnGo.AddComponent<Button>();
        maskBtn.targetGraphic = maskImg;
        maskBtn.transition = Selectable.Transition.None;
        maskBtn.navigation = new Navigation { mode = Navigation.Mode.None };

        // H5 .doc-modal：宽 min(360px,100%-28px)=562.5、最大高 78%；正文 13(20.3)/1.7 #d7d2c6
        var docW = 562.5f;
        var docH = 872.8125f;
        var box = PangMenUiKit.Node("DocBox", mask.transform);
        PangMenUiKit.At(box, mask.transform, PangMenUiKit.MC, PangMenUiKit.MC, Vector2.zero,
            new Vector2(docW, docH));
        PangMenUiKit.Img(box, PangMenUiKit.Kit("ui_round12"), PangMenUiKit.Panel, Image.Type.Sliced, true);
        PangMenUiKit.Border(box.transform, "BoxBorder", "ui_round12_line", PangMenUiKit.Line);
        PangMenUiKit.Separator(box.transform, "HeadLine", PangMenUiKit.Line, HeadH, 1.5f);

        LocalText(box.transform, "DocTitle", "", PadX, PadTop, docW - PadX * 2f - 110f, 32.8125f,
            25f, PangMenUiKit.Gold2, TextAlignmentOptions.Left);
        LocalButton(box.transform, "DocCloseBtn", "关闭", docW - PadX - 78f, 13f, 78f, SmallBtnH,
            "ui_round8", Clear, PangMenUiKit.Line, 20.3125f, PangMenUiKit.TextColor);

        var bodyTop = HeadH + PadTop;
        var copyTop = docH - PadBottom - SmallBtnH;
        var body = LocalText(box.transform, "DocBody", "", PadX, bodyTop, docW - PadX * 2f,
            copyTop - PkgGap - bodyTop, 20.3125f, DocInk, TextAlignmentOptions.TopLeft, 0f, true);
        body.lineSpacing = 4f;

        LocalButton(box.transform, "DocCopyBtn", "复制信息", PadX, copyTop, docW - PadX * 2f, SmallBtnH,
            "ui_round8", PrimaryBg, PrimaryBorder, 20.3125f, PangMenUiKit.Gold2);

        mask.SetActive(false);
    }

    private static void BuildConfirmMask(Transform root)
    {
        _pw = SetPanelW;
        _ph = SetPanelH;

        var mask = PangMenUiKit.Node("ConfirmMask", root);
        PangMenUiKit.Stretch(mask, root);
        PangMenUiKit.Img(mask, PangMenUiKit.White, PangMenUiKit.ModalScrim, Image.Type.Simple, true);

        var boxW = SetPanelW;
        var boxH = 280f;
        var box = PangMenUiKit.Node("ConfirmBox", mask.transform);
        PangMenUiKit.At(box, mask.transform, PangMenUiKit.MC, PangMenUiKit.MC, Vector2.zero,
            new Vector2(boxW, boxH));
        PangMenUiKit.Img(box, PangMenUiKit.Kit("ui_round12"), PangMenUiKit.Panel, Image.Type.Sliced, true);
        PangMenUiKit.Border(box.transform, "BoxBorder", "ui_round12_line", PangMenUiKit.Line);

        var innerW = boxW - PadX * 2f;
        var btnTop = boxH - PadBottom - SmallBtnH;
        var btnW = (innerW - PkgGap) * 0.5f;
        var text = LocalText(box.transform, "ConfirmText", "", PadX, PadTop, innerW,
            btnTop - PkgGap - PadTop, 21.875f, PangMenUiKit.TextColor, TextAlignmentOptions.Center, 0f, true);
        text.lineSpacing = 4f;
        LocalButton(box.transform, "ConfirmYesBtn", "确定", PadX, btnTop, btnW, SmallBtnH,
            "ui_round8", PrimaryBg, PrimaryBorder, 21.875f, PangMenUiKit.Gold2);
        LocalButton(box.transform, "ConfirmNoBtn", "取消", PadX + btnW + PkgGap, btnTop, btnW, SmallBtnH,
            "ui_round8", CardBg, PangMenUiKit.Line, 21.875f, PangMenUiKit.TextColor);

        mask.SetActive(false);
    }

    // ------------------------------------------------------------------ 选关

    public static GameObject BuildLevels()
    {
        PangMenUiKit.Init();
        var root = NewRoot("PangMenLevels");

        var scrim = PangMenUiKit.Node("Mask", root.transform);
        PangMenUiKit.Stretch(scrim, root.transform);
        PangMenUiKit.Img(scrim, PangMenUiKit.White, PangMenUiKit.ModalScrim, Image.Type.Simple, true);

        _pw = LvPanelW;
        _ph = LvPanelH;

        // H5 .center-box：底 #15181b、边 #2a3138、圆角 12
        var box = PangMenUiKit.Node("Box", root.transform);
        PangMenUiKit.At(box, root.transform, PangMenUiKit.MC, PangMenUiKit.MC, Vector2.zero,
            new Vector2(LvPanelW, LvPanelH));
        PangMenUiKit.Img(box, PangMenUiKit.Kit("ui_round12"), PangMenUiKit.Panel, Image.Type.Sliced, true);
        PangMenUiKit.Border(box.transform, "BoxBorder", "ui_round12_line", PangMenUiKit.Line);
        PangMenUiKit.Separator(box.transform, "HeadLine", PangMenUiKit.Line, HeadH, 1.5f);

        // 标题 18(28.125)（视图层写入「开始游戏」）
        PText(root.transform, "TitleText", "开始游戏", PadX, PadTop, LvBodyW, 33.75f,
            28.125f, PangMenUiKit.Gold2, TextAlignmentOptions.Center, 4.6875f);

        // 第一行：模式按钮（H5 gap 4、padding 18 12、圆角 10、渐变 #3a2f1c→#251e12、边 #6b5730）
        var row1Top = LvBtnsTop;
        var row1 = PangMenUiKit.Button(root.transform, "Row1Btn", null, PangMenUiKit.MC, PangMenUiKit.TL,
            PPos(PadX, row1Top), new Vector2(LvBodyW, LvRowH),
            "ui_grad_mode", Color.white, PrimaryBorder, 0f, PangMenUiKit.Gold2,
            TextAlignmentOptions.Center, 0f, 3f, "ui_round10_line");
        row1.Button.navigation = new Navigation { mode = Navigation.Mode.None };
        LocalText(row1.Go.transform, "Row1Name", "境界突破", 0f, 24f, LvBodyW, 42f,
            34.375f, PangMenUiKit.Gold2, TextAlignmentOptions.Center, 9.375f);
        LocalText(row1.Go.transform, "Row1Sub", "", PadX, 70f, LvBodyW - PadX * 2f, 34f,
            18.75f, PangMenUiKit.Hex(0xc9b88f), TextAlignmentOptions.Center, 0f, true);

        // 第二、三行：黄粱幻境关卡行（H5 纵向左对齐、gap 2、padding 12、圆角 8、底 #1c2126）
        LevelRow(root.transform, "Row2Btn", "Row2Name", "Row2Sub", row1Top + LvRowH + LvRowGap);
        LevelRow(root.transform, "Row3Btn", "Row3Name", "Row3Sub",
            row1Top + (LvRowH + LvRowGap) * 2f);

        // 返回（H5 无此控件，沿用其他弹窗的次按钮样式）
        PButton(root.transform, "BackBtn", "返回", (LvPanelW - 200f) * 0.5f, LvBackTop, 200f, SmallBtnH,
            "ui_round8", CardBg, PangMenUiKit.Line, 21.875f, PangMenUiKit.TextColor);

        return root;
    }

    private static void LevelRow(Transform root, string rowName, string nameNode, string subNode, float top)
    {
        var row = PangMenUiKit.Button(root, rowName, null, PangMenUiKit.MC, PangMenUiKit.TL,
            PPos(PadX, top), new Vector2(LvBodyW, LvRowH),
            "ui_round8", CardBg, PangMenUiKit.Line, 0f, PangMenUiKit.TextColor);
        row.Button.navigation = new Navigation { mode = Navigation.Mode.None };
        LocalText(row.Go.transform, nameNode, "", PadTop, 18.75f, LvBodyW - PadTop * 2f, 34f,
            28.125f, PangMenUiKit.Gold2, TextAlignmentOptions.Left);
        var sub = LocalText(row.Go.transform, subNode, "", PadTop, 55f, LvBodyW - PadTop * 2f, 62f,
            18.75f, PangMenUiKit.Muted, TextAlignmentOptions.TopLeft, 0f, true);
        sub.lineSpacing = 0f;
    }

    // ------------------------------------------------------------------ 控件工厂

    private static Vector2 PPos(float x, float y)
    {
        // 以容器中心为锚点、TL 为 pivot：(x, y) 为容器左上角向内的偏移
        return new Vector2(-_pw * 0.5f + x, _ph * 0.5f - y);
    }

    // 容器内的绝对定位（锚点 MC + pivot TL），用于根节点与各页面
    private static TextMeshProUGUI PText(Transform parent, string name, string text, float x, float y,
        float w, float h, float fontSize, Color color,
        TextAlignmentOptions align = TextAlignmentOptions.Left, float spacing = 0f, bool wrap = false)
    {
        return PangMenUiKit.Txt(parent, name, text, PangMenUiKit.MC, PangMenUiKit.TL,
            PPos(x, y), new Vector2(w, h), fontSize, color, align, spacing, wrap);
    }

    private static PangMenUiKit.ButtonView PButton(Transform parent, string name, string label, float x, float y,
        float w, float h, string fillKit, Color fill, Color? border, float fontSize, Color textColor,
        TextAlignmentOptions align = TextAlignmentOptions.Center, float spacing = 0f)
    {
        var view = PangMenUiKit.Button(parent, name, label, PangMenUiKit.MC, PangMenUiKit.TL,
            PPos(x, y), new Vector2(w, h), fillKit, fill, border, fontSize, textColor, align, spacing);
        view.Button.navigation = new Navigation { mode = Navigation.Mode.None };
        return view;
    }

    // 固定尺寸容器内的绝对定位（锚点 TL + pivot TL）
    private static TextMeshProUGUI LocalText(Transform parent, string name, string text, float x, float y,
        float w, float h, float fontSize, Color color,
        TextAlignmentOptions align = TextAlignmentOptions.Left, float spacing = 0f, bool wrap = false)
    {
        return PangMenUiKit.Txt(parent, name, text, PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(x, -y), new Vector2(w, h), fontSize, color, align, spacing, wrap);
    }

    private static PangMenUiKit.ButtonView LocalButton(Transform parent, string name, string label, float x, float y,
        float w, float h, string fillKit, Color fill, Color? border, float fontSize, Color textColor,
        TextAlignmentOptions align = TextAlignmentOptions.Center, float spacing = 0f)
    {
        var view = PangMenUiKit.Button(parent, name, label, PangMenUiKit.TL, PangMenUiKit.TL,
            new Vector2(x, -y), new Vector2(w, h), fillKit, fill, border, fontSize, textColor, align, spacing);
        view.Button.navigation = new Navigation { mode = Navigation.Mode.None };
        return view;
    }

    // 真实的 UGUI Slider（UISlider 取 Slider.fillRect 上的 Image），轨道即拖拽热区
    private static Slider SliderBar(Transform parent, string name, float x, float y, float w, float h)
    {
        var go = PangMenUiKit.Node(name, parent);
        PangMenUiKit.At(go, parent, PangMenUiKit.MC, PangMenUiKit.TL, PPos(x, y), new Vector2(w, h));
        var track = PangMenUiKit.Round(go, "ui_round8", TrackBg, true);
        PangMenUiKit.Border(go.transform, "Border", "ui_round8_line", PangMenUiKit.Line);

        var fillArea = PangMenUiKit.Node("FillArea", go.transform);
        var fillAreaRt = fillArea.GetComponent<RectTransform>();
        fillAreaRt.SetParent(go.transform, false);
        fillAreaRt.anchorMin = new Vector2(0f, 0.5f);
        fillAreaRt.anchorMax = new Vector2(1f, 0.5f);
        fillAreaRt.pivot = new Vector2(0.5f, 0.5f);
        fillAreaRt.anchoredPosition = Vector2.zero;
        fillAreaRt.sizeDelta = new Vector2(-8f, 16f);

        var fill = PangMenUiKit.Node("Fill", fillArea.transform);
        PangMenUiKit.Stretch(fill, fillArea.transform);
        PangMenUiKit.Round(fill, "ui_round8", PangMenUiKit.Gold, false);

        var handleArea = PangMenUiKit.Node("HandleSlideArea", go.transform);
        var handleAreaRt = handleArea.GetComponent<RectTransform>();
        handleAreaRt.SetParent(go.transform, false);
        handleAreaRt.anchorMin = new Vector2(0f, 0.5f);
        handleAreaRt.anchorMax = new Vector2(1f, 0.5f);
        handleAreaRt.pivot = new Vector2(0.5f, 0.5f);
        handleAreaRt.anchoredPosition = Vector2.zero;
        handleAreaRt.sizeDelta = new Vector2(-28f, h);

        var handle = PangMenUiKit.Node("Handle", handleArea.transform);
        var handleRt = handle.GetComponent<RectTransform>();
        handleRt.SetParent(handleArea.transform, false);
        handleRt.anchorMin = new Vector2(0f, 0f);
        handleRt.anchorMax = new Vector2(0f, 1f);
        handleRt.pivot = new Vector2(0.5f, 0.5f);
        handleRt.anchoredPosition = Vector2.zero;
        handleRt.sizeDelta = new Vector2(28f, 0f);
        var handleImg = PangMenUiKit.Img(handle, PangMenUiKit.Kit("ui_circle"), PangMenUiKit.Gold2,
            Image.Type.Simple, false);

        var slider = go.AddComponent<Slider>();
        slider.direction = Slider.Direction.LeftToRight;
        slider.fillRect = fill.GetComponent<RectTransform>();
        slider.handleRect = handleRt;
        slider.targetGraphic = track;
        slider.minValue = 0f;
        slider.maxValue = 1f;
        slider.wholeNumbers = false;
        slider.interactable = true;
        slider.transition = Selectable.Transition.None;
        slider.navigation = new Navigation { mode = Navigation.Mode.None };
        slider.value = 0.5f;
        handleImg.raycastTarget = false;
        return slider;
    }

    // H5 .set-input：高 40(62.5)+、padding 8 10、圆角 8、边 #2a3138、底 #0e1114、字 14
    private static TMP_InputField InputField(Transform parent, string name, float x, float y, float w, float h,
        string placeholder, float fontSize)
    {
        var go = PangMenUiKit.Node(name, parent);
        PangMenUiKit.At(go, parent, PangMenUiKit.MC, PangMenUiKit.TL, PPos(x, y), new Vector2(w, h));
        var bg = PangMenUiKit.Round(go, "ui_round8", InputBg, true);
        PangMenUiKit.Border(go.transform, "Border", "ui_round8_line", PangMenUiKit.Line);

        var input = go.AddComponent<TMP_InputField>();
        input.targetGraphic = bg;
        input.transition = Selectable.Transition.None;
        input.navigation = new Navigation { mode = Navigation.Mode.None };
        input.contentType = TMP_InputField.ContentType.Standard;
        input.lineType = TMP_InputField.LineType.MultiLineNewline;
        input.characterLimit = 0;
        input.richText = false;

        var area = PangMenUiKit.Node("TextArea", go.transform);
        var areaRt = PangMenUiKit.Stretch(area, go.transform, 12.5f, 12.5f, 12.5f, 12.5f);
        area.AddComponent<RectMask2D>();

        var textGo = PangMenUiKit.Node("Text", area.transform);
        PangMenUiKit.Stretch(textGo, area.transform);
        var text = textGo.AddComponent<TextMeshProUGUI>();
        text.font = PangMenUiKit.Font;
        text.text = "";
        text.fontSize = fontSize;
        text.color = PangMenUiKit.TextColor;
        text.alignment = TextAlignmentOptions.TopLeft;
        text.enableWordWrapping = true;
        text.raycastTarget = false;
        text.overflowMode = TextOverflowModes.Overflow;
        text.richText = false;
        text.lineSpacing = 0f;

        var holderGo = PangMenUiKit.Node("Placeholder", area.transform);
        PangMenUiKit.Stretch(holderGo, area.transform);
        var holder = holderGo.AddComponent<TextMeshProUGUI>();
        holder.font = PangMenUiKit.Font;
        holder.text = placeholder;
        holder.fontSize = fontSize;
        holder.color = PangMenUiKit.Muted;
        holder.alignment = TextAlignmentOptions.TopLeft;
        holder.enableWordWrapping = true;
        holder.raycastTarget = false;
        holder.overflowMode = TextOverflowModes.Overflow;
        holder.richText = false;
        holder.lineSpacing = 0f;

        input.textViewport = areaRt;
        input.textComponent = text;
        input.placeholder = holder;
        return input;
    }

    // 各二级页共用的内容容器：与设置面板正文区等大，锚点 MC 便于随屏居中
    private static GameObject Page(Transform root, string name)
    {
        _pw = SetPanelW;
        _ph = SetPanelH;
        var page = PangMenUiKit.Node(name, root);
        PangMenUiKit.At(page, root, PangMenUiKit.MC, PangMenUiKit.TL,
            PPos(PadX, SetBodyTop), new Vector2(SetBodyW, SetBodyH));
        _pw = SetBodyW;
        _ph = SetBodyH;
        return page;
    }
}
