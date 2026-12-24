/**
 * [INPUT]: 依赖 UnityEngine 的 Vector2,依赖 UIRecognizeCatalog 的别名归一
 * [OUTPUT]: 对外提供 RectTransformValues 与 RectTransformMapper 的根尺寸/子节点换算
 * [POS]: UIRecognize 计划层的几何内核,把归一化框换成左上锚点的 RectTransform 数值,不创建任何 Unity 对象
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using UnityEngine;

/// <summary>
/// 一份 RectTransform 的数值快照。计划层只产这个,执行层再写到组件上。
/// </summary>
public readonly struct RectTransformValues
{
    public readonly Vector2 AnchorMin;
    public readonly Vector2 AnchorMax;
    public readonly Vector2 Pivot;
    public readonly Vector2 SizeDelta;
    public readonly Vector2 AnchoredPosition;

    public RectTransformValues(
        Vector2 anchorMin,
        Vector2 anchorMax,
        Vector2 pivot,
        Vector2 sizeDelta,
        Vector2 anchoredPosition)
    {
        AnchorMin = anchorMin;
        AnchorMax = anchorMax;
        Pivot = pivot;
        SizeDelta = sizeDelta;
        AnchoredPosition = anchoredPosition;
    }
}

/// <summary>
/// 归一化坐标到固定尺寸根节点的换算。
/// 参考框 750×1350 取自 LianLianMain.prefab 根节点,与 CanvasScaler 的三份分裂分辨率解耦。
/// </summary>
public static class RectTransformMapper
{
    public const float ReferenceWidth = 750f;
    public const float ReferenceHeight = 1350f;
    /// <summary>短边下限。单行小字在参考框里只有几像素高,这里不能设太大。</summary>
    public const int MinShortSidePixels = 4;

    static readonly Vector2 Center = new Vector2(0.5f, 0.5f);
    static readonly Vector2 TopLeft = new Vector2(0f, 1f);
    static readonly Vector2 Zero = Vector2.zero;
    static readonly Vector2 One = Vector2.one;

    public static void ComputeRootSize(int imageWidth, int imageHeight, out int rootW, out int rootH)
    {
        if (imageWidth <= 0 || imageHeight <= 0)
        {
            rootW = Mathf.RoundToInt(ReferenceWidth);
            rootH = Mathf.RoundToInt(ReferenceHeight);
            return;
        }

        var scale = Mathf.Min(ReferenceWidth / imageWidth, ReferenceHeight / imageHeight);
        rootW = Mathf.RoundToInt(imageWidth * scale);
        rootH = Mathf.RoundToInt(imageHeight * scale);
    }

    public static RectTransformValues RootValues(int rootW, int rootH)
    {
        return new RectTransformValues(Center, Center, Center, new Vector2(rootW, rootH), Zero);
    }

    public static RectTransformValues MapChild(float x, float y, float w, float h, int rootW, int rootH)
    {
        var left = Mathf.Clamp(Mathf.RoundToInt(x * rootW), 0, rootW);
        var top = Mathf.Clamp(Mathf.RoundToInt(y * rootH), 0, rootH);
        var right = Mathf.Clamp(Mathf.RoundToInt((x + w) * rootW), 0, rootW);
        var bottom = Mathf.Clamp(Mathf.RoundToInt((y + h) * rootH), 0, rootH);
        var width = Mathf.Max(0, right - left);
        var height = Mathf.Max(0, bottom - top);
        return new RectTransformValues(TopLeft, TopLeft, TopLeft, new Vector2(width, height), new Vector2(left, -top));
    }

    public static RectTransformValues StretchFull()
    {
        return new RectTransformValues(Zero, One, Center, Zero, Zero);
    }
}
