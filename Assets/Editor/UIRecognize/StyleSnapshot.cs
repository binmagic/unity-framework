/**
 * [INPUT]: 依赖 RecognizeNode 的框与类型,依赖 UIRecognizeCatalog 的中文名,依赖 AssetDatabase 的 GUID 反查
 * [OUTPUT]: 对外提供 StyleNode、StyleSnapshot、ToPixels 与 Capture
 * [POS]: 风格参考生图的快照,打开瞬间从识图窗口拷走,之后不再读那棵树
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using System.Collections.Generic;
using System.IO;
using UnityEditor;
using UnityEngine;

/// <summary>
/// 送给生图模型的一个组件。坐标已经是像素。
/// </summary>
public sealed class StyleNode
{
    public string name = string.Empty;
    public string typeId = string.Empty;
    public string displayNameZh = string.Empty;
    public string text = string.Empty;
    public bool isUnknown;
    public bool isInnerLabel;
    public int x;
    public int y;
    public int w;
    public int h;
}

/// <summary>
/// 打开风格窗口那一帧的原图与组件清单。值拷贝,与识图窗口断开。
/// </summary>
public sealed class StyleSnapshot
{
    public byte[] imagePng = Array.Empty<byte>();
    public int imageWidth;
    public int imageHeight;
    public string imageName = "image";
    public string imageDirectory = "Assets";
    public readonly List<StyleNode> nodes = new List<StyleNode>();

    /// <summary>
    /// 归一化框换算成像素。负值夹到 0,右下夹到图边界,宽高至少为 1。
    /// </summary>
    public static void ToPixels(
        float x, float y, float w, float h, int imageWidth, int imageHeight,
        out int px, out int py, out int pw, out int ph)
    {
        var width = Math.Max(1, imageWidth);
        var height = Math.Max(1, imageHeight);
        px = Clamp(Mathf.RoundToInt(x * width), 0, width);
        py = Clamp(Mathf.RoundToInt(y * height), 0, height);
        var right = Clamp(Mathf.RoundToInt((x + w) * width), 0, width);
        var bottom = Clamp(Mathf.RoundToInt((y + h) * height), 0, height);
        pw = Math.Max(1, right - px);
        ph = Math.Max(1, bottom - py);
    }

    /// <summary>
    /// 从识图窗口当前状态拷一份。原图读不出像素时返回 null,error 说明原因。
    /// </summary>
    public static StyleSnapshot Capture(
        Texture2D image,
        int imageWidth,
        int imageHeight,
        string imageGuid,
        IReadOnlyList<RecognizeNode> nodes,
        UIRecognizeCatalog catalog,
        out string error)
    {
        error = string.Empty;
        if (image == null)
        {
            error = "找不到原图";
            return null;
        }

        byte[] png;
        try
        {
            png = ReadPng(image);
        }
        catch (Exception ex)
        {
            error = "原图无法读取: " + ex.Message;
            return null;
        }

        if (png == null || png.Length == 0)
        {
            error = "原图无法读取";
            return null;
        }

        var snapshot = new StyleSnapshot();
        snapshot.imagePng = png;
        snapshot.imageWidth = imageWidth > 0 ? imageWidth : image.width;
        snapshot.imageHeight = imageHeight > 0 ? imageHeight : image.height;
        ApplyPath(snapshot, imageGuid, image.name);

        if (nodes != null)
        {
            for (var i = 0; i < nodes.Count; i++)
            {
                var node = nodes[i];
                if (node == null || node.id == RecognizeTree.RootId || node.isTemplate)
                {
                    continue;
                }

                int px;
                int py;
                int pw;
                int ph;
                ToPixels(node.x, node.y, node.w, node.h, snapshot.imageWidth, snapshot.imageHeight,
                    out px, out py, out pw, out ph);
                snapshot.nodes.Add(new StyleNode
                {
                    name = node.name ?? string.Empty,
                    typeId = node.typeId ?? string.Empty,
                    displayNameZh = DisplayName(catalog, node.typeId),
                    text = node.text ?? string.Empty,
                    isUnknown = node.isUnknown,
                    isInnerLabel = node.isInnerLabel,
                    x = px,
                    y = py,
                    w = pw,
                    h = ph,
                });
            }
        }

        if (snapshot.nodes.Count == 0)
        {
            error = "树上没有可生成的组件";
            return null;
        }

        return snapshot;
    }

    /// <summary>
    /// 优先读源文件。导入后的 Texture2D 默认不可读,EncodeToPNG 会直接抛错。
    /// jpg 转成 png,这样后续报文始终是 png 字节。
    /// </summary>
    static byte[] ReadPng(Texture2D image)
    {
        var assetPath = AssetDatabase.GetAssetPath(image);
        if (!string.IsNullOrEmpty(assetPath))
        {
            var absolute = Path.GetFullPath(assetPath);
            if (File.Exists(absolute))
            {
                var bytes = File.ReadAllBytes(absolute);
                var extension = Path.GetExtension(assetPath).ToLowerInvariant();
                if (extension == ".png")
                {
                    return bytes;
                }

                if (bytes.Length > 0 && (extension == ".jpg" || extension == ".jpeg"))
                {
                    var decoded = new Texture2D(2, 2);
                    try
                    {
                        if (decoded.LoadImage(bytes))
                        {
                            return decoded.EncodeToPNG();
                        }
                    }
                    finally
                    {
                        UnityEngine.Object.DestroyImmediate(decoded);
                    }
                }
            }
        }

        return image.EncodeToPNG();
    }

    static void ApplyPath(StyleSnapshot snapshot, string imageGuid, string fallbackName)
    {
        var assetPath = string.IsNullOrEmpty(imageGuid)
            ? string.Empty
            : AssetDatabase.GUIDToAssetPath(imageGuid);
        if (string.IsNullOrEmpty(assetPath))
        {
            snapshot.imageName = string.IsNullOrEmpty(fallbackName) ? "image" : fallbackName;
            snapshot.imageDirectory = "Assets";
            return;
        }

        snapshot.imageName = Path.GetFileNameWithoutExtension(assetPath);
        var directory = Path.GetDirectoryName(assetPath);
        snapshot.imageDirectory = string.IsNullOrEmpty(directory) ? "Assets" : directory;
    }

    static string DisplayName(UIRecognizeCatalog catalog, string typeId)
    {
        if (catalog != null && !string.IsNullOrEmpty(typeId))
        {
            var entry = catalog.Find(typeId);
            if (entry != null && !string.IsNullOrEmpty(entry.displayNameZh))
            {
                return entry.displayNameZh;
            }
        }

        return typeId ?? string.Empty;
    }

    static int Clamp(int value, int min, int max)
    {
        if (value < min)
        {
            return min;
        }

        return value > max ? max : value;
    }
}
