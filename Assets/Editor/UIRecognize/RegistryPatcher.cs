/**
 * [INPUT]: 依赖 System.IO 与 System.Text,依赖 RecognizeUiError
 * [OUTPUT]: 对外提供 RegistryPatch、RegistryPatcher 的样本注入与整文件还原
 * [POS]: UIRecognize 的注册表写入器,所有方法收路径参数,靠锚点定位,不猜插入位置
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.IO;
using System.Text;

/// <summary>
/// 一次注册表注入的回滚凭证:原字节整份保留。
/// </summary>
public sealed class RegistryPatch
{
    public string FilePath;
    public string InsertedLine;
    public byte[] OriginalBytes;
    public bool WasNoOp;
}

/// <summary>
/// 在锚点之间插入一行。UIWindowNames 用 4 空格,UIConfig 用 TAB,两表都是 CRLF。
/// </summary>
public static class RegistryPatcher
{
    public const string AnchorBegin = "-- [识图生成] 以下由工具维护";
    public const string AnchorEnd = "-- [识图生成结束]";
    public const string Crlf = "\r\n";
    static readonly Encoding Utf8 = new UTF8Encoding(false);

    public static RegistryPatch PatchWindowNames(string filePath, string windowName)
    {
        var line = "    " + windowName + " = \"" + windowName + "\"," + Crlf;
        return Patch(filePath, line);
    }

    public static RegistryPatch PatchUiConfig(string filePath, string windowName)
    {
        var line = "\t[UIWindowNames." + windowName + "] = \"UI.Generated." + windowName + ".Config\"," + Crlf;
        return Patch(filePath, line);
    }

    public static void Restore(RegistryPatch patch)
    {
        if (patch == null || patch.WasNoOp || patch.OriginalBytes == null)
        {
            return;
        }

        File.WriteAllBytes(patch.FilePath, patch.OriginalBytes);
    }

    public static bool TryInsertLine(
        byte[] original,
        string anchorEndMarker,
        string lineToInsert,
        out byte[] result,
        out bool alreadyPresent)
    {
        result = null;
        alreadyPresent = false;
        var text = Utf8.GetString(original ?? new byte[0]);
        var end = text.IndexOf(anchorEndMarker, System.StringComparison.Ordinal);
        var begin = text.IndexOf(AnchorBegin, System.StringComparison.Ordinal);
        if (begin < 0 || end < 0 || end < begin)
        {
            return false;
        }

        var line = lineToInsert ?? string.Empty;
        if (text.IndexOf(line, System.StringComparison.Ordinal) >= 0)
        {
            alreadyPresent = true;
            result = original;
            return true;
        }

        text = text.Insert(end, line);
        result = Utf8.GetBytes(text);
        return true;
    }

    static RegistryPatch Patch(string filePath, string line)
    {
        var original = File.ReadAllBytes(filePath);
        byte[] updated;
        bool already;
        if (!TryInsertLine(original, AnchorEnd, line, out updated, out already))
        {
            throw new RecognizeUiException(
                RecognizeUiError.RegistryAnchorMissing,
                RecognizeUiErrorText.ToUserMessage(RecognizeUiError.RegistryAnchorMissing));
        }

        if (!already)
        {
            File.WriteAllBytes(filePath, updated);
        }

        return new RegistryPatch
        {
            FilePath = filePath,
            InsertedLine = line,
            OriginalBytes = original,
            WasNoOp = already,
        };
    }
}
