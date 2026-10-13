/**
 * [INPUT]: 依赖 UnityEngine 的 ScriptableObject/Vector2,依赖 UiComponentKind
 * [OUTPUT]: 对外提供 UIRecognizeCatalog 资产、UiRecognizeEntry 记录,以及 Validate/TryResolveTypeId/Find/AllTypeIds
 * [POS]: UIRecognize 的类型白名单唯一数据源,prompt 清单、别名归一、prefab 组件选择都从这里读,禁止手抄第二份
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using System.Collections.Generic;
using UnityEngine;

/// <summary>
/// catalog 的一条类型。首版不含模板 prefab:被排除的 Slider/ScrollView 之外,其余类型裸构建安全。
/// </summary>
/// <summary>
/// 一个类型要自动生成的子节点。Slider 的 Fill、InputField 的 Text Area 都靠它描述,
/// 使标注树与真实 UGUI 的 Hierarchy 一致。
/// </summary>
[Serializable]
public sealed class UiChildTemplate
{
    public string name;
    public UiComponentKind[] components;
    public UiChildTemplate[] children;

    /// <summary>true 则四边拉伸填满父节点,false 用 relativeRect。</summary>
    public bool stretch = true;

    /// <summary>相对父节点的归一化位置,stretch 为 false 时生效。</summary>
    public Rect relativeRect;

    /// <summary>
    /// 对应主组件的序列化字段,如 Slider.fillRect、ScrollRect.content。
    /// 本轮只做标注不生成 prefab,这里只记录;生成 prefab 时必须据此赋值,否则组件仍会解引用 null。
    /// </summary>
    public string bindField;
}

[Serializable]
public sealed class UiRecognizeEntry
{
    public string typeId;
    public string displayNameZh;
    public Vector2 defaultSize;
    public bool canEditText;
    public string defaultText;
    public string luaComponent;
    public string textChildPath;
    public UiComponentKind[] components;
    public UiComponentKind[] textChildComponents;
    public bool isContainer;
    public string[] aliases;

    /// <summary>该类型要生成的子节点树。</summary>
    public UiChildTemplate[] childTemplates;

    /// <summary>这一条的识别要点,拼进 prompt 提高区分度。</summary>
    public string recognizeHint;

    /// <summary>
    /// 背景是否允许异形贴图。只作记录,不影响类型判断;
    /// 生成 prefab 时据此决定九宫格还是整图。
    /// </summary>
    public bool allowIrregularSprite;
}

/// <summary>
/// 识图组件白名单。typeId 是唯一键,别名归一与节点组件都从这份资产出。
/// </summary>
public sealed class UIRecognizeCatalog : ScriptableObject
{
    public UiRecognizeEntry[] entries = Array.Empty<UiRecognizeEntry>();

    public bool Validate(out string[] errors)
    {
        var list = new List<string>();
        var ids = new HashSet<string>(StringComparer.Ordinal);
        var aliasKeys = new HashSet<string>(StringComparer.Ordinal);

        if (entries == null)
        {
            errors = new[] { "entries 为空" };
            return false;
        }

        foreach (var entry in entries)
        {
            if (entry == null || string.IsNullOrEmpty(entry.typeId))
            {
                list.Add("存在空 typeId");
                continue;
            }

            if (!IsKebab(entry.typeId))
            {
                list.Add(entry.typeId + " 不是 kebab-case");
            }

            if (!ids.Add(entry.typeId))
            {
                list.Add("typeId 重复: " + entry.typeId);
            }

            if (string.IsNullOrEmpty(entry.luaComponent))
            {
                list.Add(entry.typeId + " 缺少 luaComponent");
            }

            if (entry.canEditText && string.IsNullOrEmpty(entry.defaultText))
            {
                list.Add(entry.typeId + " 可写文案但 defaultText 为空");
            }

            CollectAlias(entry.typeId, entry.typeId, aliasKeys, list);
            if (entry.aliases == null)
            {
                continue;
            }

            foreach (var alias in entry.aliases)
            {
                CollectAlias(entry.typeId, alias, aliasKeys, list);
            }
        }

        errors = list.ToArray();
        return list.Count == 0;
    }

    public bool TryResolveTypeId(string rawType, out string typeId)
    {
        typeId = null;
        if (string.IsNullOrEmpty(rawType) || entries == null)
        {
            return false;
        }

        var key = NormalizeAlias(rawType);
        foreach (var entry in entries)
        {
            if (entry == null)
            {
                continue;
            }

            if (NormalizeAlias(entry.typeId) == key)
            {
                typeId = entry.typeId;
                return true;
            }

            if (entry.aliases == null)
            {
                continue;
            }

            foreach (var alias in entry.aliases)
            {
                if (NormalizeAlias(alias) == key)
                {
                    typeId = entry.typeId;
                    return true;
                }
            }
        }

        return false;
    }

    public UiRecognizeEntry Find(string typeId)
    {
        if (entries == null || string.IsNullOrEmpty(typeId))
        {
            return null;
        }

        foreach (var entry in entries)
        {
            if (entry != null && entry.typeId == typeId)
            {
                return entry;
            }
        }

        return null;
    }

    public IReadOnlyList<string> AllTypeIds()
    {
        var ids = new List<string>();
        if (entries == null)
        {
            return ids;
        }

        foreach (var entry in entries)
        {
            if (entry != null && !string.IsNullOrEmpty(entry.typeId))
            {
                ids.Add(entry.typeId);
            }
        }

        return ids;
    }

    static void CollectAlias(string typeId, string alias, HashSet<string> seen, List<string> errors)
    {
        var key = NormalizeAlias(alias);
        if (string.IsNullOrEmpty(key))
        {
            return;
        }

        if (!seen.Add(key))
        {
            errors.Add(typeId + " 的别名与其他条目冲突: " + alias);
        }
    }

    public static string NormalizeAlias(string raw)
    {
        if (string.IsNullOrEmpty(raw))
        {
            return string.Empty;
        }

        var chars = new List<char>(raw.Length);
        foreach (var ch in raw.Trim())
        {
            if (char.IsWhiteSpace(ch) || ch == '-' || ch == '_')
            {
                continue;
            }

            chars.Add(char.ToLowerInvariant(ToHalfWidth(ch)));
        }

        return new string(chars.ToArray());
    }

    static char ToHalfWidth(char ch)
    {
        if (ch == '　')
        {
            return ' ';
        }

        if (ch >= '！' && ch <= '～')
        {
            return (char)(ch - 0xFEE0);
        }

        return ch;
    }

    static bool IsKebab(string value)
    {
        if (string.IsNullOrEmpty(value) || !value.StartsWith("ui-", StringComparison.Ordinal))
        {
            return false;
        }

        for (var i = 3; i < value.Length; i++)
        {
            var ch = value[i];
            var ok = (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '-';
            if (!ok)
            {
                return false;
            }
        }

        return value.Length > 3 && !value.EndsWith("-", StringComparison.Ordinal);
    }
}
