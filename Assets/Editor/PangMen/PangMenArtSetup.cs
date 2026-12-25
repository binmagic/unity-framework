// [[
// [INPUT]: UnityEditor AssetDatabase/TextureImporter 与 Assets/_Art_PangMen 下的 PNG/JPG 源图
// [OUTPUT]: 把旁门 UI/立绘源图导入为 Sprite，并生成九宫格圆角/胶囊/圆环/渐变 UI Kit 贴图
// [POS]: PangMen UI 美术底座；PangMenUiPrefabGenerator.GenerateAll 与 PangMenLobbyPrefabBuilder 的前置步骤
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
// ]]
using System.IO;
using UnityEditor;
using UnityEngine;

public static class PangMenArtSetup
{
    public const string Root = "Assets/_Art_PangMen";
    public const string UIKitRoot = Root + "/UIKit";
    public const string UiRoot = Root + "/UI";
    public const string PortraitRoot = Root + "/Portraits/Shifo";

    [MenuItem("PangMen/Setup UI Art")]
    public static void SetupAll()
    {
        EnsureFolder(UIKitRoot);
        GenerateUIKit();
        ConfigureSprites();
        AssetDatabase.SaveAssets();
        AssetDatabase.Refresh();
        Debug.Log("[PangMen] art setup done");
    }

    private static void EnsureFolder(string path)
    {
        if (AssetDatabase.IsValidFolder(path)) return;
        var parts = path.Split('/');
        var cur = parts[0];
        for (var i = 1; i < parts.Length; i++)
        {
            var next = cur + "/" + parts[i];
            if (!AssetDatabase.IsValidFolder(next)) AssetDatabase.CreateFolder(cur, parts[i]);
            cur = next;
        }
    }

    private static void ConfigureSprites()
    {
        ConfigureFolder(UiRoot, 2048, false);
        ConfigureFolder(UiRoot + "/Market", 2048, false);
        ConfigureFolder(PortraitRoot, 512, true);
        ConfigureFolder(UIKitRoot, 128, false);
    }

    private static void ConfigureFolder(string folder, int maxSize, bool crunch)
    {
        if (!AssetDatabase.IsValidFolder(folder)) return;
        foreach (var guid in AssetDatabase.FindAssets("t:Texture2D", new[] { folder }))
        {
            var path = AssetDatabase.GUIDToAssetPath(guid);
            if (path.IndexOf(folder, System.StringComparison.Ordinal) != 0) continue;
            var imp = AssetImporter.GetAtPath(path) as TextureImporter;
            if (imp == null) continue;
            imp.textureType = TextureImporterType.Sprite;
            imp.spriteImportMode = SpriteImportMode.Single;
            imp.mipmapEnabled = false;
            imp.alphaIsTransparency = true;
            imp.wrapMode = TextureWrapMode.Clamp;
            imp.filterMode = FilterMode.Bilinear;
            imp.maxTextureSize = maxSize;
            imp.textureCompression = TextureImporterCompression.Compressed;
            imp.crunchedCompression = crunch;
            imp.compressionQuality = 50;
            imp.npotScale = TextureImporterNPOTScale.None;
            imp.sRGBTexture = true;
            var settings = new TextureImporterSettings();
            imp.ReadTextureSettings(settings);
            settings.spriteMeshType = SpriteMeshType.FullRect;
            settings.spriteExtrude = 0;
            settings.spriteAlignment = (int)SpriteAlignment.Center;
            imp.SetTextureSettings(settings);
            var name = Path.GetFileNameWithoutExtension(path);
            if (name.StartsWith("ui_round") || name.StartsWith("ui_pill") || name.StartsWith("ui_grad"))
            {
                var border = BorderFor(name);
                imp.spriteBorder = border;
            }
            imp.SaveAndReimport();
        }
    }

    private static Vector4 BorderFor(string name)
    {
        if (name.Contains("round8")) return new Vector4(9, 9, 9, 9);
        if (name.Contains("round10")) return new Vector4(11, 11, 11, 11);
        if (name.Contains("round12")) return new Vector4(13, 13, 13, 13);
        if (name.Contains("round14")) return new Vector4(15, 15, 15, 15);
        if (name.Contains("pill")) return new Vector4(21, 21, 21, 21);
        if (name.StartsWith("ui_sheet")) return new Vector4(17, 17, 17, 17);
        return Vector4.zero;
    }

    private static void GenerateUIKit()
    {
        Save("ui_round8", RoundRect(24, 24, 8, Color.white, 0f), 9);
        Save("ui_round8_line", RoundRect(24, 24, 8, new Color(1, 1, 1, 0), 1f), 9);
        Save("ui_round10", RoundRect(28, 28, 10, Color.white, 0f), 11);
        Save("ui_round10_line", RoundRect(28, 28, 10, new Color(1, 1, 1, 0), 1f), 11);
        Save("ui_round12", RoundRect(32, 32, 12, Color.white, 0f), 13);
        Save("ui_round12_line", RoundRect(32, 32, 12, new Color(1, 1, 1, 0), 1f), 13);
        Save("ui_round14", RoundRect(36, 36, 14, Color.white, 0f), 15);
        Save("ui_round14_line", RoundRect(36, 36, 14, new Color(1, 1, 1, 0), 1f), 15);
        Save("ui_sheet", TopRoundRect(64, 64, 16, Color.white, 0f), 17);
        Save("ui_sheet_line", TopRoundRect(64, 64, 16, new Color(1, 1, 1, 0), 1f), 17);
        Save("ui_pill", RoundRect(64, 48, 20, Color.white, 0f), 21);
        Save("ui_pill_line", RoundRect(64, 48, 20, new Color(1, 1, 1, 0), 1f), 21);
        Save("ui_circle", Circle(64, Color.white, 0f), 0);
        Save("ui_circle_line", Circle(64, new Color(1, 1, 1, 0), 2f), 0);
        Save("ui_white", Solid(4, 4, Color.white), 0);
        Save("ui_grad_gold", VerticalGradient(Hex(0x4a3a1e), Hex(0x2c2213)), 0);
        Save("ui_grad_mode", VerticalGradient(Hex(0x3a2f1c), Hex(0x251e12)), 0);
        Save("ui_grad_panel", VerticalGradient(Hex(0x1c2126), Hex(0x15181b)), 0);
    }

    private static void Save(string name, Texture2D tex, int border)
    {
        var path = UIKitRoot + "/" + name + ".png";
        File.WriteAllBytes(path, tex.EncodeToPNG());
        Object.DestroyImmediate(tex);
        AssetDatabase.ImportAsset(path, ImportAssetOptions.ForceUpdate);
        var imp = AssetImporter.GetAtPath(path) as TextureImporter;
        if (imp == null) return;
        imp.textureType = TextureImporterType.Sprite;
        imp.spriteImportMode = SpriteImportMode.Single;
        imp.mipmapEnabled = false;
        imp.alphaIsTransparency = true;
        imp.wrapMode = TextureWrapMode.Clamp;
        imp.filterMode = FilterMode.Bilinear;
        imp.maxTextureSize = 128;
        imp.textureCompression = TextureImporterCompression.Uncompressed;
        imp.npotScale = TextureImporterNPOTScale.None;
        imp.spriteBorder = new Vector4(border, border, border, border);
        imp.SaveAndReimport();
    }

    private static Texture2D Solid(int w, int h, Color color)
    {
        var tex = new Texture2D(w, h, TextureFormat.RGBA32, false);
        var px = new Color32[w * h];
        for (var i = 0; i < px.Length; i++) px[i] = color;
        tex.SetPixels32(px);
        tex.Apply();
        return tex;
    }

    private static Texture2D VerticalGradient(Color top, Color bottom)
    {
        const int w = 8;
        const int h = 256;
        var tex = new Texture2D(w, h, TextureFormat.RGBA32, false);
        var px = new Color32[w * h];
        for (var y = 0; y < h; y++)
        {
            var t = y / (float)(h - 1);
            var c = Color.Lerp(bottom, top, t);
            for (var x = 0; x < w; x++) px[y * w + x] = c;
        }
        tex.SetPixels32(px);
        tex.Apply();
        return tex;
    }

    private static Texture2D Circle(int size, Color fill, float stroke)
    {
        var tex = new Texture2D(size, size, TextureFormat.RGBA32, false);
        var px = new Color32[size * size];
        var radius = size * 0.5f - 1f;
        var center = new Vector2(size * 0.5f, size * 0.5f);
        for (var y = 0; y < size; y++)
        {
            for (var x = 0; x < size; x++)
            {
                var d = Vector2.Distance(new Vector2(x + 0.5f, y + 0.5f), center) - radius;
                px[y * size + x] = Compose(fill, stroke, d);
            }
        }
        tex.SetPixels32(px);
        tex.Apply();
        return tex;
    }

    private static Texture2D RoundRect(int w, int h, float radius, Color fill, float stroke)
    {
        var tex = new Texture2D(w, h, TextureFormat.RGBA32, false);
        var px = new Color32[w * h];
        var halfW = w * 0.5f;
        var halfH = h * 0.5f;
        for (var y = 0; y < h; y++)
        {
            for (var x = 0; x < w; x++)
            {
                var qx = Mathf.Abs(x + 0.5f - halfW) - (halfW - radius);
                var qy = Mathf.Abs(y + 0.5f - halfH) - (halfH - radius);
                var outside = new Vector2(Mathf.Max(qx, 0f), Mathf.Max(qy, 0f)).magnitude;
                var d = outside + Mathf.Min(Mathf.Max(qx, qy), 0f) - radius;
                px[y * w + x] = Compose(fill, stroke, d);
            }
        }
        tex.SetPixels32(px);
        tex.Apply();
        return tex;
    }

    // 只有上方两角圆角的抽屉：H5 底部弹窗 .modal 的 14px 上圆角
    private static Texture2D TopRoundRect(int w, int h, float radius, Color fill, float stroke)
    {
        var tex = new Texture2D(w, h, TextureFormat.RGBA32, false);
        var px = new Color32[w * h];
        for (var y = 0; y < h; y++)
        {
            for (var x = 0; x < w; x++)
            {
                var fx = x + 0.5f;
                var fy = y + 0.5f;
                var d = Mathf.Max(Mathf.Max(-fx, fx - w), Mathf.Max(-fy, fy - h));
                if (fy > h - radius && (fx < radius || fx > w - radius))
                {
                    var cx = fx < radius ? radius : w - radius;
                    d = Vector2.Distance(new Vector2(fx, fy), new Vector2(cx, h - radius)) - radius;
                }
                px[y * w + x] = Compose(fill, stroke, d);
            }
        }
        tex.SetPixels32(px);
        tex.Apply();
        return tex;
    }

    // d < 0 为形状内部；stroke 为向内描边宽度，0 表示不描边
    private static Color32 Compose(Color fill, float stroke, float d)
    {
        var fillA = fill.a * Mathf.Clamp01(0.5f - d);
        var strokeA = 0f;
        if (stroke > 0f)
        {
            strokeA = Mathf.Clamp01(stroke * 0.5f - Mathf.Abs(d + stroke * 0.5f) + 0.5f);
        }
        var outA = fillA * (1f - strokeA) + strokeA;
        if (outA <= 0.0001f) return new Color32(0, 0, 0, 0);
        var fillRgb = (Vector4)fill * fillA * (1f - strokeA);
        var strokeRgb = new Vector4(1f, 1f, 1f, 1f) * strokeA;
        var rgb = (fillRgb + strokeRgb) / outA;
        return new Color(rgb.x, rgb.y, rgb.z, outA);
    }

    private static Color Hex(int rgb)
    {
        return new Color(((rgb >> 16) & 0xff) / 255f, ((rgb >> 8) & 0xff) / 255f, (rgb & 0xff) / 255f, 1f);
    }
}
