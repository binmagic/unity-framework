/**
 * [INPUT]: 依赖 System 的字符串处理
 * [OUTPUT]: 对外提供 LuaIdentifier 的 PascalCase、字段名与节点名合法性判断
 * [POS]: UIRecognize 命名规则的唯一实现,被归一化层分配节点名、被 Lua 生成器转成 self.xxx 字段
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using System.Text;

/// <summary>
/// typeId 与节点名之间的转换。节点名必须是合法 Lua 标识符片段,字段名是节点名首字母小写。
/// </summary>
public static class LuaIdentifier
{
    public static string ToPascalCase(string kebab)
    {
        if (string.IsNullOrEmpty(kebab))
        {
            return "Node";
        }

        var builder = new StringBuilder(kebab.Length);
        var upperNext = true;
        foreach (var ch in kebab)
        {
            if (ch == '-' || ch == '_' || char.IsWhiteSpace(ch))
            {
                upperNext = true;
                continue;
            }

            if (!char.IsLetterOrDigit(ch))
            {
                continue;
            }

            builder.Append(upperNext ? char.ToUpperInvariant(ch) : ch);
            upperNext = false;
        }

        if (builder.Length == 0)
        {
            return "Node";
        }

        if (char.IsDigit(builder[0]))
        {
            builder.Insert(0, 'N');
        }

        return builder.ToString();
    }

    public static string ToFieldName(string nodeName)
    {
        if (string.IsNullOrEmpty(nodeName))
        {
            return "node";
        }

        if (nodeName.Length == 1)
        {
            return char.ToLowerInvariant(nodeName[0]).ToString();
        }

        return char.ToLowerInvariant(nodeName[0]) + nodeName.Substring(1);
    }

    public static bool IsValidNodeName(string name)
    {
        if (string.IsNullOrEmpty(name) || !IsIdentStart(name[0]))
        {
            return false;
        }

        for (var i = 1; i < name.Length; i++)
        {
            var ch = name[i];
            if (!IsIdentStart(ch) && !char.IsDigit(ch))
            {
                return false;
            }
        }

        return true;
    }

    static bool IsIdentStart(char ch)
    {
        return (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') || ch == '_';
    }
}
