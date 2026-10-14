/**
 * [INPUT]: 依赖 StyleSnapshot 的组件清单
 * [OUTPUT]: 对外提供 StylePrompt.Build
 * [POS]: 风格参考生图的提示词,三段职责固定在前,补充说明只能追加在末尾
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.Text;

/// <summary>
/// 把布局、风格、文案三条约束和组件清单拼成一段提示词。
/// </summary>
public static class StylePrompt
{
    public static string Build(StyleSnapshot snapshot, string note)
    {
        var text = new StringBuilder();
        text.Append("按三张输入重绘这张 UI，输出一张图。\n");
        text.Append("输出尺寸与布局原图一致：")
            .Append(snapshot == null ? 0 : snapshot.imageWidth).Append('×')
            .Append(snapshot == null ? 0 : snapshot.imageHeight).Append("。\n");
        text.Append("组件数量与下面的清单条数一致，不得增删，不得对调左右。\n\n");
        text.Append("布局原图（第一张图）决定每个组件的位置、大小和外形。\n");
        text.Append("每个组件都画在清单给出的像素框内。\n\n");
        text.Append("风格参考图（第二张图）只提供配色、材质、描边和光影。\n");
        text.Append("不要抄它的布局，不要抄它上面的文字。\n\n");
        text.Append("组件清单的文案必须原样出现，一个字不改。\n");
        text.Append("坐标是像素，原点在左上，相对整图。\n\n");
        text.Append("组件清单：\n");
        var nodes = snapshot == null ? null : snapshot.nodes;
        if (nodes != null)
        {
            for (var i = 0; i < nodes.Count; i++)
            {
                var node = nodes[i];
                var label = string.IsNullOrEmpty(node.text) ? "（无文案）" : "「" + node.text + "」";
                text.Append("- ")
                    .Append(node.name)
                    .Append('｜')
                    .Append(node.displayNameZh)
                    .Append('｜')
                    .Append(label)
                    .Append('｜')
                    .Append(node.x).Append(',')
                    .Append(node.y).Append(',')
                    .Append(node.w).Append(',')
                    .Append(node.h)
                    .Append('\n');
                if (!string.IsNullOrEmpty(node.text))
                {
                    text.Append("  「").Append(node.text).Append("」必须原样绘制，不得翻译、不得改写。\n");
                }
            }
        }

        if (!string.IsNullOrWhiteSpace(note))
        {
            text.Append("\n补充说明：").Append(note.Trim());
        }

        return text.ToString();
    }
}
