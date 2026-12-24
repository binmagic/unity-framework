/**
 * [INPUT]: 依赖 UIRecognizeCatalog 的 typeId/中文名/识别要点,依赖 RecognizePromptSettings 的规则段
 * [OUTPUT]: 对外提供 RecognizeUiPromptBuilder.Build,拼出完整 system prompt
 * [POS]: UIRecognize 的提示词出口,类型清单只从 catalog 生成,禁止手抄第二份;规则段可在窗口里改
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.Text;

/// <summary>
/// 识图 system prompt。模型只被允许输出 catalog 里的 typeId,对不上的用中文猜测名。
/// </summary>
public static class RecognizeUiPromptBuilder
{
    public static string Build(UIRecognizeCatalog catalog)
    {
        return BuildWith(RecognizePromptSettings.Rules, catalog);
    }

    /// <summary>
    /// 用指定规则段拼 prompt。窗口预览走这条,不必先保存规则。
    /// </summary>
    public static string BuildWith(string rules, UIRecognizeCatalog catalog)
    {
        var prompt = new StringBuilder();
        prompt.AppendLine(rules ?? string.Empty);
        prompt.AppendLine();
        prompt.AppendLine("可用 type:");
        if (catalog != null && catalog.entries != null)
        {
            foreach (var entry in catalog.entries)
            {
                if (entry == null || string.IsNullOrEmpty(entry.typeId))
                {
                    continue;
                }

                prompt.Append("- ").Append(entry.typeId).Append(' ').Append(entry.displayNameZh);
                if (!string.IsNullOrEmpty(entry.recognizeHint))
                {
                    prompt.Append("：").Append(entry.recognizeHint);
                }

                prompt.AppendLine();
            }
        }

        return prompt.ToString();
    }
}
