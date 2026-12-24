/**
 * [INPUT]: 依赖 System 的集合,依赖 UIRecognizeCatalog 做别名归一
 * [OUTPUT]: 对外提供 UiElementDraft、UiElementKind、RecognizedUiElement、NormalizeResult 与 UiElementNormalizer
 * [POS]: UIRecognize 的识别结果清洗层,把模型草稿收成可落地的元素列表,过滤噪声并派生节点名
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using System.Collections.Generic;

public enum UiElementKind
{
    Mapped = 1,
    Unknown = 2,
}

/// <summary>
/// 模型输出的一条草稿,字段可能缺失或非法,必须先过 Normalize。
/// </summary>
[Serializable]
public sealed class UiElementDraft
{
    public string type;
    public float x;
    public float y;
    public float w;
    public float h;
    public string text;

    /// <summary>"regular" 或 "irregular"。模型不给时按 regular 处理。</summary>
    public string shape;

    /// <summary>
    /// 文字高度占全图高度的比例,由模型估。
    /// 模型判不准正文/标签/标题,所以只让它出这个事实,类型由工具按全图中位数定。
    /// </summary>
    public float textScale;

    /// <summary>该文字是否紧邻输入框、开关、下拉等可输入控件。</summary>
    public bool nearInput;
}

/// <summary>
/// 归一化后的一条元素。坐标已 clamp,节点名已分配。
/// </summary>
public sealed class RecognizedUiElement
{
    public UiElementKind Kind;
    public string TypeId = string.Empty;
    public string GuessedName = string.Empty;
    public float X;
    public float Y;
    public float W;
    public float H;
    public string Text = string.Empty;
    public string NodeName = string.Empty;
    public bool Included = true;

    /// <summary>背景是异形贴图。只作记录,类型仍按功能判定。</summary>
    public bool IsIrregular;

    /// <summary>文字高度占全图高度的比例,用于定文本子类。</summary>
    public float TextScale;

    /// <summary>紧邻可输入控件。</summary>
    public bool NearInput;

    public float Area
    {
        get { return W * H; }
    }
}

public sealed class NormalizeResult
{
    public IReadOnlyList<RecognizedUiElement> Elements { get; }
    public bool Truncated { get; }
    public int DroppedCount { get; }

    public NormalizeResult(IReadOnlyList<RecognizedUiElement> elements, bool truncated, int droppedCount)
    {
        Elements = elements;
        Truncated = truncated;
        DroppedCount = droppedCount;
    }
}

/// <summary>
/// 识别结果的过滤与命名。阈值沿用设计:面积 0.001、短边 8px、上限 80、整屏容器面积 0.9 丢弃。
/// </summary>
public static class UiElementNormalizer
{
    /// <summary>面积下限。放得较松以便接住 Label、数值、单位这类小号文字。</summary>
    public const float MinArea = 0.0002f;

    public const float FullScreenArea = 0.9f;

    /// <summary>条数上限。细识别后元素变多,截断按面积降序,先砍掉的正是小文字,所以留足余量。</summary>
    public const int MaxElements = 200;
    public const int MaxGuessedNameChars = 20;

    /// <summary>字高达到全图中位数的这个倍数,判为标题。</summary>
    public const float TitleScaleRatio = 1.4f;

    public static NormalizeResult Normalize(
        IReadOnlyList<UiElementDraft> drafts,
        UIRecognizeCatalog catalog,
        int rootWidth,
        int rootHeight)
    {
        var kept = new List<RecognizedUiElement>();
        var dropped = 0;
        if (drafts != null)
        {
            foreach (var draft in drafts)
            {
                RecognizedUiElement element;
                if (!TryNormalizeOne(draft, catalog, rootWidth, rootHeight, out element))
                {
                    dropped++;
                    continue;
                }

                kept.Add(element);
            }
        }

        kept.Sort((a, b) => b.Area.CompareTo(a.Area));
        var truncated = kept.Count > MaxElements;
        if (truncated)
        {
            dropped += kept.Count - MaxElements;
            kept.RemoveRange(MaxElements, kept.Count - MaxElements);
        }

        ClassifyTextElements(kept);
        AssignNodeNames(kept);
        return new NormalizeResult(kept, truncated, dropped);
    }

    static bool TryNormalizeOne(
        UiElementDraft draft,
        UIRecognizeCatalog catalog,
        int rootWidth,
        int rootHeight,
        out RecognizedUiElement element)
    {
        element = null;
        if (draft == null || !IsFinite(draft.x) || !IsFinite(draft.y) || !IsFinite(draft.w) || !IsFinite(draft.h))
        {
            return false;
        }

        var x = MathfClamp01(draft.x);
        var y = MathfClamp01(draft.y);
        var w = MathfClamp01(draft.w);
        var h = MathfClamp01(draft.h);
        if (x + w > 1f)
        {
            w = 1f - x;
        }

        if (y + h > 1f)
        {
            h = 1f - y;
        }

        if (w <= 0f || h <= 0f || w * h < MinArea)
        {
            return false;
        }

        var mapped = RectTransformMapper.MapChild(x, y, w, h, rootWidth, rootHeight);
        var shortSide = MathfMin(mapped.SizeDelta.x, mapped.SizeDelta.y);
        if (shortSide < RectTransformMapper.MinShortSidePixels)
        {
            return false;
        }

        string typeId = string.Empty;
        var resolved = catalog != null && catalog.TryResolveTypeId(draft.type, out typeId);
        if (resolved)
        {
            var entry = catalog.Find(typeId);
            if (entry != null && entry.isContainer && w * h >= FullScreenArea)
            {
                return false;
            }
        }

        element = new RecognizedUiElement
        {
            X = x,
            Y = y,
            W = w,
            H = h,
            IsIrregular = string.Equals(draft.shape, "irregular", StringComparison.OrdinalIgnoreCase),
            TextScale = IsFinite(draft.textScale) ? draft.textScale : 0f,
            NearInput = draft.nearInput,
        };

        if (resolved)
        {
            var entry = catalog.Find(typeId);
            element.Kind = UiElementKind.Mapped;
            element.TypeId = typeId;
            element.Text = entry != null && entry.canEditText ? CleanText(draft.text) : string.Empty;
            if (string.IsNullOrEmpty(element.Text) && entry != null && entry.canEditText)
            {
                element.Text = entry.defaultText ?? string.Empty;
            }
        }
        else
        {
            element.Kind = UiElementKind.Unknown;
            element.GuessedName = CleanGuess(draft.type);
        }

        return true;
    }

    /// <summary>
    /// 把文本类细分成正文/标签/标题。
    /// 模型判不准「字号偏小」「明显大于周围」这类相对量——它逐框判断时没有全图参照,
    /// 所以只让它出 textScale 与 nearInput 两个事实,这里按全图中位数定类型。
    /// 用中位数而非固定阈值:不同图的字号基准差很多。
    /// </summary>
    public static void ClassifyTextElements(IList<RecognizedUiElement> elements)
    {
        var texts = new List<RecognizedUiElement>();
        var scales = new List<float>();
        foreach (var element in elements)
        {
            if (element.Kind != UiElementKind.Mapped || !IsTextType(element.TypeId))
            {
                continue;
            }

            texts.Add(element);
            if (element.TextScale > 0f)
            {
                scales.Add(element.TextScale);
            }
        }

        // 只有一条文本时没有对比基准;模型没给 textScale 时不猜,一律保持正文。
        if (texts.Count < 2 || scales.Count == 0)
        {
            return;
        }

        scales.Sort();
        var median = scales[scales.Count / 2];
        foreach (var element in texts)
        {
            if (element.TextScale > 0f && element.TextScale >= median * TitleScaleRatio)
            {
                element.TypeId = "ui-title";
            }
            else if (element.NearInput)
            {
                element.TypeId = "ui-label";
            }
            else
            {
                element.TypeId = "ui-text";
            }
        }
    }

    static bool IsTextType(string typeId)
    {
        return typeId == "ui-text" || typeId == "ui-label" || typeId == "ui-title";
    }

    public static void AssignNodeNames(IList<RecognizedUiElement> elements)
    {
        var counts = new Dictionary<string, int>(StringComparer.Ordinal);
        foreach (var element in elements)
        {
            var stem = element.Kind == UiElementKind.Unknown
                ? "Unknown"
                : LuaIdentifier.ToPascalCase(StripPrefix(element.TypeId));
            int count;
            counts.TryGetValue(stem, out count);
            count++;
            counts[stem] = count;
            element.NodeName = stem + count.ToString();
        }
    }

    static string StripPrefix(string typeId)
    {
        if (!string.IsNullOrEmpty(typeId) && typeId.StartsWith("ui-", StringComparison.Ordinal))
        {
            return typeId.Substring(3);
        }

        return typeId ?? string.Empty;
    }

    static string CleanText(string text)
    {
        if (string.IsNullOrEmpty(text))
        {
            return string.Empty;
        }

        return text.Replace("\r", " ").Replace("\n", " ").Trim();
    }

    static string CleanGuess(string raw)
    {
        var text = CleanText(raw);
        if (text.StartsWith("ui-", StringComparison.OrdinalIgnoreCase))
        {
            text = text.Substring(3);
        }

        if (text.Length > MaxGuessedNameChars)
        {
            text = text.Substring(0, MaxGuessedNameChars);
        }

        return text;
    }

    static bool IsFinite(float value)
    {
        return !float.IsNaN(value) && !float.IsInfinity(value);
    }

    static float MathfClamp01(float value)
    {
        if (value < 0f)
        {
            return 0f;
        }

        if (value > 1f)
        {
            return 1f;
        }

        return value;
    }

    static float MathfMin(float a, float b)
    {
        return a < b ? a : b;
    }
}
