/**
 * [INPUT]: 依赖节点的 typeId 与 isIrregular
 * [OUTPUT]: 对外提供 SliceGroup、SliceKind.Classify 与 Border
 * [POS]: 切图的分组规则,决定一张图走九宫格、整图、RawImage 还是不切
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */

/// <summary>
/// 一张切图的去向。
/// </summary>
public enum SliceGroup
{
    None = 0,
    Sliced = 1,
    Whole = 2,
    Raw = 3,
}

/// <summary>
/// typeId 到切图分组。内部文字和模板节点不切。
/// </summary>
public static class SliceKind
{
    public static SliceGroup Classify(string typeId, bool isTemplate, bool isInnerLabel)
    {
        if (isTemplate || isInnerLabel)
        {
            return SliceGroup.None;
        }

        switch (typeId)
        {
            case "ui-button":
            case "ui-panel":
            case "ui-input":
            case "ui-slider":
            case "ui-toggle":
            case "ui-dropdown":
            case "ui-list-item":
            case "ui-shadow":
                return SliceGroup.Sliced;
            case "ui-icon":
            case "ui-avatar":
            case "ui-image":
                return SliceGroup.Whole;
            case "ui-raw-image":
                return SliceGroup.Raw;
            default:
                return SliceGroup.None;
        }
    }

    /// <summary>
    /// 九宫格四边的边距。异形图不拉伸,边距为 0。
    /// </summary>
    public static int Border(SliceGroup group, int width, int height, bool irregular)
    {
        if (group != SliceGroup.Sliced || irregular)
        {
            return 0;
        }

        var shortSide = width < height ? width : height;
        var border = shortSide / 4;
        return border < 1 ? 1 : border;
    }
}
