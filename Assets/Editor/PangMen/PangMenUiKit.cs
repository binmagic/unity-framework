// [[
// [INPUT]: UnityEditor/UGUI/TextMeshPro API、NotoSansSC-Bold SDF、_Art_PangMen/UIKit 与 _Art_PangMen/UI 贴图
// [OUTPUT]: 旁门 UI 公共主题与节点工厂：色板、字号换算、圆角/描边/渐变按钮、文本、立绘槽位
// [POS]: PangMenLobbyPrefabBuilder 等窗口生成器的公共积木，几何与配色对齐 H5 src/styles/main.css
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
// ]]
using TMPro;
using UnityEditor;
using UnityEngine;
using UnityEngine.UI;

public static class PangMenUiKit
{
    // H5 main.css :root
    public static readonly Color Bg = Hex(0x0b0d0f);
    public static readonly Color Panel = Hex(0x15181b);
    public static readonly Color Panel2 = Hex(0x1c2126);
    public static readonly Color Line = Hex(0x2a3138);
    public static readonly Color TextColor = Hex(0xd9d4c8);
    public static readonly Color Muted = Hex(0x8b8f93);
    public static readonly Color Gold = Hex(0xc8a964);
    public static readonly Color Gold2 = Hex(0xe8cf96);
    public static readonly Color Red = Hex(0xc0554d);
    public static readonly Color Green = Hex(0x6fae7a);
    public static readonly Color DaoColor = Hex(0xb3a37c);
    public static readonly Color SoftText = Hex(0xb9bec3);

    public static readonly Color Dim = new Color(6 / 255f, 8 / 255f, 10 / 255f, 0.45f);
    public static readonly Color ModalScrim = new Color(4 / 255f, 5 / 255f, 6 / 255f, 0.72f);
    public static readonly Color LingBg = new Color(28 / 255f, 33 / 255f, 38 / 255f, 0.9f);
    public static readonly Color SlotBg = new Color(28 / 255f, 33 / 255f, 38 / 255f, 0.92f);
    public static readonly Color JobSideBg = new Color(18 / 255f, 21 / 255f, 24 / 255f, 0.72f);
    public static readonly Color ActiveSlotBg = Hex(0x2b251a);

    public const float DesignWidth = 750f;
    public const float CssScale = 1.5625f;

    public static TMP_FontAsset Font;
    private static Sprite _white;
    private static Sprite _h5Bg;

    /// <summary>H5 的棋盘/序章底图（board-bg-clean.png，由 PangMenH5ArtImporter 导入）；缺失时返回 null</summary>
    public static Sprite H5BoardBg
    {
        get
        {
            if (_h5Bg == null)
            {
                _h5Bg = AssetDatabase.LoadAssetAtPath<Sprite>("Assets/_Art_PangMen/UI/board-bg-clean.png");
            }
            return _h5Bg;
        }
    }

    public static readonly Vector2 TL = new Vector2(0f, 1f);
    public static readonly Vector2 TC = new Vector2(0.5f, 1f);
    public static readonly Vector2 TR = new Vector2(1f, 1f);
    public static readonly Vector2 ML = new Vector2(0f, 0.5f);
    public static readonly Vector2 MC = new Vector2(0.5f, 0.5f);
    public static readonly Vector2 MR = new Vector2(1f, 0.5f);
    public static readonly Vector2 BL = new Vector2(0f, 0f);
    public static readonly Vector2 BC = new Vector2(0.5f, 0f);
    public static readonly Vector2 BR = new Vector2(1f, 0f);

    public static float Px(float css)
    {
        return css * CssScale;
    }

    public static Color Hex(int rgb, float alpha = 1f)
    {
        return new Color(((rgb >> 16) & 0xff) / 255f, ((rgb >> 8) & 0xff) / 255f, (rgb & 0xff) / 255f, alpha);
    }

    public static Color Alpha(Color c, float a)
    {
        c.a = a;
        return c;
    }

    public static void Init()
    {
        Font = AssetDatabase.LoadAssetAtPath<TMP_FontAsset>("Assets/Main/Fonts/NotoSansSC-Bold SDF.asset");
        if (Font == null) Debug.LogError("[PangMen] font asset missing");
    }

    public static Sprite Kit(string name)
    {
        return AssetDatabase.LoadAssetAtPath<Sprite>(PangMenArtSetup.UIKitRoot + "/" + name + ".png");
    }

    public static Sprite Art(string relative)
    {
        return AssetDatabase.LoadAssetAtPath<Sprite>(PangMenArtSetup.Root + "/" + relative);
    }

    public static Sprite White
    {
        get
        {
            if (_white == null) _white = Kit("ui_white");
            return _white;
        }
    }

    public static GameObject Node(string name, Transform parent)
    {
        var go = new GameObject(name, typeof(RectTransform));
        go.layer = 5;
        go.transform.SetParent(parent, false);
        return go;
    }

    public static RectTransform Stretch(GameObject go, Transform parent, float left = 0, float bottom = 0, float right = 0, float top = 0)
    {
        var rt = go.GetComponent<RectTransform>();
        rt.SetParent(parent, false);
        rt.anchorMin = Vector2.zero;
        rt.anchorMax = Vector2.one;
        rt.pivot = new Vector2(0.5f, 0.5f);
        rt.offsetMin = new Vector2(left, bottom);
        rt.offsetMax = new Vector2(-right, -top);
        return rt;
    }

    public static RectTransform At(GameObject go, Transform parent, Vector2 anchor, Vector2 pivot, Vector2 pos, Vector2 size)
    {
        var rt = go.GetComponent<RectTransform>();
        rt.SetParent(parent, false);
        rt.anchorMin = anchor;
        rt.anchorMax = anchor;
        rt.pivot = pivot;
        rt.anchoredPosition = pos;
        rt.sizeDelta = size;
        return rt;
    }

    public static Image Img(GameObject go, Sprite sprite, Color color, Image.Type type = Image.Type.Sliced, bool raycast = true)
    {
        var img = go.AddComponent<Image>();
        img.sprite = sprite;
        img.color = color;
        img.type = type;
        img.raycastTarget = raycast;
        return img;
    }

    public static Image Round(GameObject go, string kit, Color color, bool raycast = true)
    {
        return Img(go, Kit(kit), color, Image.Type.Sliced, raycast);
    }

    public static TextMeshProUGUI Txt(Transform parent, string name, string text,
        Vector2 anchor, Vector2 pivot, Vector2 pos, Vector2 size,
        float fontSize, Color color, TextAlignmentOptions align = TextAlignmentOptions.TopLeft,
        float spacing = 0f, bool wrap = true)
    {
        var go = Node(name, parent);
        At(go, parent, anchor, pivot, pos, size);
        var tmp = go.AddComponent<TextMeshProUGUI>();
        tmp.font = Font;
        tmp.text = text;
        tmp.fontSize = fontSize;
        tmp.color = color;
        tmp.alignment = align;
        tmp.enableWordWrapping = wrap;
        tmp.raycastTarget = false;
        tmp.overflowMode = TextOverflowModes.Overflow;
        tmp.characterSpacing = spacing;
        tmp.richText = false;
        tmp.lineSpacing = 8f;
        return tmp;
    }

    public static TextMeshProUGUI Label(Transform parent, string name, string text, float fontSize, Color color,
        TextAlignmentOptions align = TextAlignmentOptions.Center, float spacing = 0f)
    {
        var go = Node(name, parent);
        Stretch(go, parent);
        var tmp = go.AddComponent<TextMeshProUGUI>();
        tmp.font = Font;
        tmp.text = text;
        tmp.fontSize = fontSize;
        tmp.color = color;
        tmp.alignment = align;
        tmp.enableWordWrapping = false;
        tmp.raycastTarget = false;
        tmp.overflowMode = TextOverflowModes.Overflow;
        tmp.characterSpacing = spacing;
        tmp.richText = false;
        return tmp;
    }

    public class ButtonView
    {
        public GameObject Go;
        public Button Button;
        public Image Fill;
        public Image Border;
        public TextMeshProUGUI Text;
    }

    public static ButtonView Button(Transform parent, string name, string label,
        Vector2 anchor, Vector2 pivot, Vector2 pos, Vector2 size,
        string fillKit, Color fillColor, Color? borderColor,
        float fontSize, Color textColor,
        TextAlignmentOptions align = TextAlignmentOptions.Center,
        float spacing = 0f, float radiusInset = 0f, string borderKit = null)
    {
        var go = Node(name, parent);
        At(go, parent, anchor, pivot, pos, size);
        var view = new ButtonView { Go = go };
        view.Fill = Round(go, fillKit, fillColor, true);
        view.Button = go.AddComponent<Button>();
        view.Button.targetGraphic = view.Fill;
        view.Button.transition = Selectable.Transition.ColorTint;
        var colors = view.Button.colors;
        colors.normalColor = Color.white;
        colors.highlightedColor = new Color(1.06f, 1.06f, 1.06f, 1f);
        colors.pressedColor = new Color(0.85f, 0.85f, 0.85f, 1f);
        colors.selectedColor = Color.white;
        colors.disabledColor = new Color(1f, 1f, 1f, 1f);
        colors.colorMultiplier = 1f;
        view.Button.colors = colors;

        if (borderColor.HasValue)
        {
            var border = Node("Border", go.transform);
            Stretch(border, go.transform, radiusInset, radiusInset, radiusInset, radiusInset);
            var lineKit = string.IsNullOrEmpty(borderKit) ? fillKit + "_line" : borderKit;
            view.Border = Img(border, Kit(lineKit), borderColor.Value, Image.Type.Sliced, false);
        }

        if (label != null)
        {
            view.Text = Label(go.transform, "Text", label, fontSize, textColor, align, spacing);
        }
        return view;
    }

    public static GameObject Border(Transform parent, string name, string lineKit, Color color, float inset = 0f)
    {
        var go = Node(name, parent);
        Stretch(go, parent, inset, inset, inset, inset);
        Img(go, Kit(lineKit), color, Image.Type.Sliced, false);
        return go;
    }

    public static GameObject Separator(Transform parent, string name, Color color, float top, float height = 2f)
    {
        var go = Node(name, parent);
        go.GetComponent<RectTransform>().anchorMin = new Vector2(0f, 1f);
        go.GetComponent<RectTransform>().anchorMax = new Vector2(1f, 1f);
        var rt = go.GetComponent<RectTransform>();
        rt.pivot = new Vector2(0.5f, 1f);
        rt.anchoredPosition = new Vector2(0f, -top);
        rt.sizeDelta = new Vector2(0f, height);
        Img(go, White, color, Image.Type.Simple, false);
        return go;
    }
}
