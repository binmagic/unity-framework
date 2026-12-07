/**
 * [INPUT]: 依赖 UnityEditor 的 MenuItem/AssetDatabase,依赖 UIRecognizeCatalog、UiComponentKind 与 UiChildTemplate
 * [OUTPUT]: 对外提供菜单 Tools/UI/创建识图组件目录,写出默认 14 条组件语义 catalog
 * [POS]: UIRecognize 的目录播种器,只在资产缺失时创建,避免覆盖人手改过的别名与子节点模板
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.IO;
using UnityEditor;
using UnityEngine;

/// <summary>
/// 默认 catalog。按 UGUI 组件语义分类,不用「顶部导航」这类界面区域语义——
/// 那些最终都落到 Image,没有独立组件,改由别名归并。
/// </summary>
public static class UIRecognizeCatalogFactory
{
    public const string AssetPath = "Assets/Editor/UIRecognize/UIRecognizeCatalog.asset";

    [MenuItem("Tools/UI/创建识图组件目录")]
    public static void CreateDefaultAsset()
    {
        EnsureDefaultAsset();
        EditorUtility.DisplayDialog("识图组件目录", "已就绪: " + AssetPath, "确定");
    }

    public static UIRecognizeCatalog EnsureDefaultAsset()
    {
        var existing = AssetDatabase.LoadAssetAtPath<UIRecognizeCatalog>(AssetPath);
        if (existing != null)
        {
            return existing;
        }

        var directory = Path.GetDirectoryName(AssetPath);
        if (!string.IsNullOrEmpty(directory) && !Directory.Exists(directory))
        {
            Directory.CreateDirectory(directory);
        }

        var catalog = ScriptableObject.CreateInstance<UIRecognizeCatalog>();
        catalog.entries = BuildDefaultEntries();
        AssetDatabase.CreateAsset(catalog, AssetPath);
        AssetDatabase.SaveAssets();
        return catalog;
    }

    public static UiRecognizeEntry[] BuildDefaultEntries()
    {
        return new[]
        {
            Image(),
            Icon(),
            Avatar(),
            RawImage(),
            Text(),
            Label(),
            Title(),
            Button(),
            Toggle(),
            Slider(),
            Input(),
            Dropdown(),
            ScrollView(),
            Panel(),
            Shadow(),
            VerticalGroup(),
            HorizontalGroup(),
            GridGroup(),
            ListItem(),
        };
    }

    // 图片三条都映射 UIImage + Image,区别只在语义与默认尺寸。
    static UiRecognizeEntry Image()
    {
        return Entry("ui-image", "图片", 200, 200, false, string.Empty, "UIImage",
            Kinds(UiComponentKind.Image), false,
            "内容性位图,尺寸较大,常为插画、照片或商品图",
            "image", "img", "picture", "图片", "插画", "照片");
    }

    static UiRecognizeEntry Icon()
    {
        return Entry("ui-icon", "图标", 64, 64, false, string.Empty, "UIImage",
            Kinds(UiComponentKind.Image), false,
            "小方形示意图形,边长接近,常与文字并排或单独作为入口",
            "icon", "图标", "小图标", "badge", "角标", "红点");
    }

    static UiRecognizeEntry Avatar()
    {
        return Entry("ui-avatar", "头像", 96, 96, false, string.Empty, "UIImage",
            Kinds(UiComponentKind.Image), false,
            "圆形或圆角方形的人物像",
            "avatar", "head", "头像", "用户头像");
    }

    static UiRecognizeEntry RawImage()
    {
        return Entry("ui-raw-image", "原始图", 200, 200, false, string.Empty, "UIRawImage",
            Kinds(UiComponentKind.RawImage), false,
            "视频画面或渲染纹理,不是普通精灵图",
            "rawimage", "raw", "原始图", "视频画面");
    }

    // 文本三条都映射 UINewTMPText + NewTMPText,区别只在语义与默认尺寸。
    static UiRecognizeEntry Text()
    {
        return Entry("ui-text", "正文", 200, 40, true, "文本", "UINewTMPText",
            Kinds(UiComponentKind.NewTMPText), false,
            "一般说明文字或字段值,没有背景框和交互",
            "text", "文本", "文字", "正文", "内容");
    }

    static UiRecognizeEntry Label()
    {
        return Entry("ui-label", "标签", 120, 32, true, "标签", "UINewTMPText",
            Kinds(UiComponentKind.NewTMPText), false,
            "字段名或短提示,字号偏小,常紧挨着输入框、开关、数值;一定要输出,不要当成装饰",
            "label", "标签", "字段名", "说明", "提示文字", "单位", "数值");
    }

    static UiRecognizeEntry Title()
    {
        return Entry("ui-title", "标题", 400, 64, true, "标题", "UINewTMPText",
            Kinds(UiComponentKind.NewTMPText), false,
            "字号明显大于周围文字,通常在区块或页面顶部",
            "title", "heading", "标题", "大标题", "页面标题");
    }

    static UiRecognizeEntry Button()
    {
        var entry = Entry("ui-button", "按钮", 200, 64, true, "按钮", "UIButton",
            Kinds(UiComponentKind.NewButton, UiComponentKind.Image), false,
            "可点击触发操作。必须有可点征象:独立背景底板、边框、阴影、圆角色块,"
            + "或典型动作文案(确定/取消/开始/领取/购买)。纯内容图片没有这些征象时是 ui-image,不要当按钮",
            "button", "btn", "按钮", "主按钮", "图片按钮", "异形按钮", "icon-button", "imagebutton");
        entry.allowIrregularSprite = true;
        entry.textChildPath = "Text";
        entry.textChildComponents = Kinds(UiComponentKind.NewTMPText);
        entry.childTemplates = new[]
        {
            Child("Text", Kinds(UiComponentKind.NewTMPText)),
        };
        return entry;
    }

    static UiRecognizeEntry Toggle()
    {
        var entry = Entry("ui-toggle", "开关", 64, 64, false, string.Empty, "UIToggle",
            Kinds(UiComponentKind.Toggle), false,
            "勾选框或开关,有选中与未选中两态",
            "toggle", "switch", "checkbox", "开关", "复选框", "勾选");
        entry.childTemplates = new[]
        {
            Child("Background", Kinds(UiComponentKind.Image), new[]
            {
                Child("Checkmark", Kinds(UiComponentKind.Image)),
            }),
            Child("Label", Kinds(UiComponentKind.NewTMPText)),
        };
        return entry;
    }

    static UiRecognizeEntry Slider()
    {
        var entry = Entry("ui-slider", "滑动条", 300, 32, false, string.Empty, "UISlider",
            Kinds(UiComponentKind.Slider), false,
            "横向长条,内部有一段填充色和一个圆形滑块;进度条也归这里",
            "slider", "滑块", "滑动条", "progress", "progressbar", "进度条");
        entry.childTemplates = new[]
        {
            Child("Background", Kinds(UiComponentKind.Image)),
            Child("Fill Area", Kinds(), new[]
            {
                Bind("Fill", Kinds(UiComponentKind.Image), "fillRect"),
            }),
            Child("Handle Slide Area", Kinds(), new[]
            {
                Bind("Handle", Kinds(UiComponentKind.Image), "handleRect"),
            }),
        };
        return entry;
    }

    static UiRecognizeEntry Input()
    {
        var entry = Entry("ui-input", "输入框", 400, 64, true, "请输入", "UITMPInput",
            Kinds(UiComponentKind.TmpInputField, UiComponentKind.Image), false,
            "可输入文字,通常有边框和占位提示;搜索框与多行输入也归这里",
            "input", "textfield", "输入框", "文本框", "search", "searchbar", "搜索框", "textarea", "多行输入");
        entry.childTemplates = new[]
        {
            Child("Text Area", Kinds(UiComponentKind.RectMask2D), new[]
            {
                Child("Placeholder", Kinds(UiComponentKind.NewTMPText)),
                Bind("Text", Kinds(UiComponentKind.NewTMPText), "textComponent"),
            }),
        };
        return entry;
    }

    static UiRecognizeEntry Dropdown()
    {
        var entry = Entry("ui-dropdown", "下拉框", 300, 56, false, string.Empty, "UITMPDropdown",
            Kinds(UiComponentKind.TmpDropdown, UiComponentKind.Image), false,
            "点开后展开选项列表,右侧通常有向下箭头",
            "dropdown", "select", "下拉", "选择器", "下拉框");
        entry.childTemplates = new[]
        {
            Child("Label", Kinds(UiComponentKind.NewTMPText)),
            Child("Arrow", Kinds(UiComponentKind.Image)),
            Child("Template", Kinds(UiComponentKind.Image, UiComponentKind.ScrollRect), new[]
            {
                Child("Viewport", Kinds(UiComponentKind.Mask, UiComponentKind.Image), new[]
                {
                    Bind("Content", Kinds(UiComponentKind.VerticalLayoutGroup), "content"),
                }),
            }),
        };
        return entry;
    }

    static UiRecognizeEntry ScrollView()
    {
        // 用原生 ScrollRect 而非项目自定义 ScrollView:后者 Awake 里解引用序列化字段 content,裸建会崩。
        var entry = Entry("ui-scroll-view", "滚动区", 400, 600, false, string.Empty, "UIScrollRect",
            Kinds(UiComponentKind.ScrollRect, UiComponentKind.Image), true,
            "可滚动区域,通常有多行等宽内容,边缘被裁切",
            "scroll", "scrollview", "滚动区", "滚动列表", "list", "列表");
        entry.childTemplates = new[]
        {
            Bind("Viewport", Kinds(UiComponentKind.Mask, UiComponentKind.Image), "viewport", new[]
            {
                Bind("Content", Kinds(UiComponentKind.VerticalLayoutGroup), "content"),
            }),
        };
        return entry;
    }

    static UiRecognizeEntry Panel()
    {
        return Entry("ui-panel", "面板", 400, 300, false, string.Empty, "UIImage",
            Kinds(UiComponentKind.Image), true,
            "成片的背景区域,里面还装着别的控件;导航栏、标签栏、卡片都归这里",
            "panel", "card", "container", "面板", "卡片", "navbar", "nav", "header", "顶栏", "导航栏",
            "tabbar", "bottomnav", "标签栏", "底栏", "tabs", "tab", "页签", "选项卡", "divider", "分割线");
    }

    static UiRecognizeEntry Shadow()
    {
        return Entry("ui-shadow", "阴影", 200, 200, false, string.Empty, string.Empty,
            Kinds(), true,
            "只有模糊的深色或半透明边缘,没有文字、没有图标,贴在按钮或面板外侧。不要把它算进按钮或面板的框",
            "shadow", "阴影", "投影");
    }

    static UiRecognizeEntry VerticalGroup()
    {
        return Entry("ui-vertical-group", "纵向布局", 400, 400, false, string.Empty,
            "UIHorizontalOrVerticalLayoutGroup",
            Kinds(UiComponentKind.VerticalLayoutGroup), true,
            "上下等间距排开的一组同类元素",
            "verticalgroup", "vertical", "纵向布局", "竖排");
    }

    static UiRecognizeEntry HorizontalGroup()
    {
        return Entry("ui-horizontal-group", "横向布局", 400, 100, false, string.Empty,
            "UIHorizontalOrVerticalLayoutGroup",
            Kinds(UiComponentKind.HorizontalLayoutGroup), true,
            "左右等间距排开的一组同类元素",
            "horizontalgroup", "horizontal", "横向布局", "横排");
    }

    static UiRecognizeEntry GridGroup()
    {
        return Entry("ui-grid-group", "网格布局", 400, 400, false, string.Empty, "UILayoutElement",
            Kinds(UiComponentKind.GridLayoutGroup), true,
            "按行列铺开的格子,每格大小一致",
            "gridgroup", "grid", "网格", "宫格");
    }

    static UiRecognizeEntry ListItem()
    {
        return Entry("ui-list-item", "列表项", 400, 120, false, string.Empty, "UIImage",
            Kinds(UiComponentKind.Image), true,
            "列表里的一行,同一列表中各行高度接近",
            "listitem", "cell", "row", "列表项", "条目");
    }

    static UiComponentKind[] Kinds(params UiComponentKind[] kinds)
    {
        return kinds;
    }

    static UiChildTemplate Child(string name, UiComponentKind[] components, UiChildTemplate[] children = null)
    {
        return new UiChildTemplate
        {
            name = name,
            components = components,
            children = children ?? new UiChildTemplate[0],
            stretch = true,
            bindField = string.Empty,
        };
    }

    static UiChildTemplate Bind(string name, UiComponentKind[] components, string bindField, UiChildTemplate[] children = null)
    {
        var child = Child(name, components, children);
        child.bindField = bindField;
        return child;
    }

    static UiRecognizeEntry Entry(
        string typeId,
        string nameZh,
        float w,
        float h,
        bool canEdit,
        string defaultText,
        string lua,
        UiComponentKind[] components,
        bool container,
        string hint,
        params string[] aliases)
    {
        return new UiRecognizeEntry
        {
            typeId = typeId,
            displayNameZh = nameZh,
            defaultSize = new Vector2(w, h),
            canEditText = canEdit,
            defaultText = defaultText,
            luaComponent = lua,
            textChildPath = string.Empty,
            components = components,
            textChildComponents = new UiComponentKind[0],
            isContainer = container,
            aliases = aliases,
            childTemplates = new UiChildTemplate[0],
            recognizeHint = hint,
        };
    }
}
