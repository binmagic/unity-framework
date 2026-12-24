/**
 * [INPUT]: 依赖 RecognizeNode 的框与父子关系,依赖 SliceKind 与 SliceRect,依赖 StyleSnapshot.ToPixels
 * [OUTPUT]: 对外提供 SliceItem 与 SlicePlan.Build
 * [POS]: 切图的计划,从当前树算出每张图的矩形、路径和边距,不读文件也不改节点
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.Collections.Generic;
using System.IO;
using UnityEngine;

/// <summary>
/// 一张待写的切图。矩形是像素,原点在左上。
/// </summary>
public sealed class SliceItem
{
    public string name = string.Empty;
    public string fileName = string.Empty;
    public SliceGroup group;
    public int x;
    public int y;
    public int w;
    public int h;
    public int border;
    public bool shadow;
    public bool tightened;
}

/// <summary>
/// 由节点列表得出切图计划。不修改节点的坐标。
/// </summary>
public static class SlicePlan
{
    public static List<SliceItem> Build(
        IReadOnlyList<RecognizeNode> nodes, int imageWidth, int imageHeight, string directory, string imageName)
    {
        var items = new List<SliceItem>();
        if (nodes == null)
        {
            return items;
        }

        var folder = Path.Combine(string.IsNullOrEmpty(directory) ? "Assets" : directory,
            (string.IsNullOrEmpty(imageName) ? "image" : imageName) + "_slices");
        for (var i = 0; i < nodes.Count; i++)
        {
            var node = nodes[i];
            if (node == null)
            {
                continue;
            }

            var group = SliceKind.Classify(node.typeId, node.isTemplate, node.isInnerLabel);
            if (group == SliceGroup.None)
            {
                continue;
            }

            int x;
            int y;
            int w;
            int h;
            StyleSnapshot.ToPixels(node.x, node.y, node.w, node.h, imageWidth, imageHeight, out x, out y, out w, out h);
            var tightened = true;
            var shadow = FindShadow(node, nodes);
            if (shadow != null && node.typeId != "ui-shadow")
            {
                int sx, sy, sw, sh;
                StyleSnapshot.ToPixels(shadow.x, shadow.y, shadow.w, shadow.h, imageWidth, imageHeight,
                    out sx, out sy, out sw, out sh);
                var rect = SliceRect.Tighten(
                    Rect.MinMaxRect(x, y, x + w, y + h), Rect.MinMaxRect(sx, sy, sx + sw, sy + sh), out tightened);
                x = Mathf.RoundToInt(rect.x);
                y = Mathf.RoundToInt(rect.y);
                w = Mathf.RoundToInt(rect.width);
                h = Mathf.RoundToInt(rect.height);
            }

            items.Add(new SliceItem
            {
                name = node.name ?? string.Empty,
                fileName = Path.Combine(folder, FileName(node, nodes)),
                group = group,
                x = x,
                y = y,
                w = w,
                h = h,
                border = SliceKind.Border(group, w, h, node.isIrregular),
                shadow = node.typeId == "ui-shadow",
                tightened = tightened,
            });
        }

        return items;
    }

    static string FileName(RecognizeNode node, IReadOnlyList<RecognizeNode> nodes)
    {
        if (node.typeId != "ui-shadow")
        {
            return Safe(node.name) + ".png";
        }

        RecognizeNode largest = null;
        var area = 0f;
        for (var i = 0; i < nodes.Count; i++)
        {
            var candidate = nodes[i];
            if (candidate == null || candidate == node || FindShadow(candidate, nodes) != node)
            {
                continue;
            }

            var size = candidate.w * candidate.h;
            if (largest == null || size > area)
            {
                largest = candidate;
                area = size;
            }
        }

        return Safe(largest == null ? node.name : largest.name) + "_shadow.png";
    }

    static RecognizeNode FindShadow(RecognizeNode node, IReadOnlyList<RecognizeNode> nodes)
    {
        var current = Parent(node, nodes);
        var guard = 0;
        while (current != null && guard++ < nodes.Count)
        {
            if (current.typeId == "ui-shadow")
            {
                return current;
            }

            current = Parent(current, nodes);
        }

        return null;
    }

    static RecognizeNode Parent(RecognizeNode node, IReadOnlyList<RecognizeNode> nodes)
    {
        if (node == null || string.IsNullOrEmpty(node.parentId))
        {
            return null;
        }

        for (var i = 0; i < nodes.Count; i++)
        {
            if (nodes[i] != null && nodes[i].id == node.parentId)
            {
                return nodes[i];
            }
        }

        return null;
    }

    static string Safe(string name)
    {
        var text = string.IsNullOrEmpty(name) ? "slice" : name;
        foreach (var ch in Path.GetInvalidFileNameChars())
        {
            text = text.Replace(ch, '_');
        }

        return text;
    }
}
