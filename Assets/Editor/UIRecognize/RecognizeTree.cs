/**
 * [INPUT]: 依赖 RecognizeNode 与 UiElementNormalizer 产出的 RecognizedUiElement
 * [OUTPUT]: 对外提供 RecognizeTree 的建树、改父级、增加子节点、命中与相对父坐标
 * [POS]: UIRecognize 标注层级的唯一规则实现,窗口只调用这里,不自己改 parentId 或塞节点
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using System.Collections.Generic;

/// <summary>
/// 一次标注的节点表。父子级初值来自框的包含关系,之后只随用户拖拽变化。
/// </summary>
public sealed class RecognizeTree
{
    public const string RootId = "root";
    readonly List<RecognizeNode> nodes = new List<RecognizeNode>();

    public IReadOnlyList<RecognizeNode> Nodes
    {
        get { return nodes; }
    }

    public static RecognizeTree FromElements(
        IList<RecognizedUiElement> elements,
        string imageName,
        int imageWidth,
        int imageHeight,
        UIRecognizeCatalog catalog = null)
    {
        var tree = new RecognizeTree();
        tree.nodes.Add(new RecognizeNode
        {
            id = RootId,
            name = imageName ?? "原图",
            x = 0f,
            y = 0f,
            w = 1f,
            h = 1f,
            expanded = true,
        });
        if (elements == null)
        {
            return tree;
        }

        var created = new List<RecognizeNode>();
        var index = 1;
        foreach (var element in elements)
        {
            if (element == null || !element.Included)
            {
                continue;
            }

            created.Add(new RecognizeNode
            {
                id = "n" + index.ToString(),
                name = element.NodeName,
                typeId = element.TypeId ?? string.Empty,
                guessedName = element.GuessedName ?? string.Empty,
                isUnknown = element.Kind == UiElementKind.Unknown,
                x = element.X,
                y = element.Y,
                w = element.W,
                h = element.H,
                text = element.Text ?? string.Empty,
                isIrregular = element.IsIrregular,
            });
            index++;
        }

        created.Sort((a, b) => (b.w * b.h).CompareTo(a.w * a.h));
        var placed = new List<RecognizeNode>();
        foreach (var node in created)
        {
            node.parentId = FindParent(node, placed, imageWidth, imageHeight);
            placed.Add(node);
            tree.nodes.Add(node);
        }

        tree.OrderSiblings();
        tree.MergeInnerLabels(catalog, imageWidth, imageHeight);
        if (catalog != null)
        {
            foreach (var node in placed)
            {
                tree.RebuildTemplates(node, catalog);
            }
        }

        return tree;
    }

    /// <summary>
    /// 把落在控件框内的文字并入宿主控件:挂成子节点、填宿主的文案字段,
    /// 并顶替模板里的同名 Text,避免树里出现两个文本节点。
    /// </summary>
    void MergeInnerLabels(UIRecognizeCatalog catalog, int imageWidth, int imageHeight)
    {
        if (catalog == null)
        {
            return;
        }

        foreach (var label in nodes)
        {
            if (label.isTemplate || label.isUnknown || !IsTextType(label.typeId))
            {
                continue;
            }

            var host = FindTextHost(label, catalog, imageWidth, imageHeight);
            if (host == null)
            {
                continue;
            }

            label.parentId = host.id;
            label.isInnerLabel = true;
            var entry = catalog.Find(host.typeId);
            var slot = entry == null ? null : entry.textChildPath;
            label.name = string.IsNullOrEmpty(slot) ? label.name : slot;
            if (!string.IsNullOrEmpty(label.text))
            {
                host.text = label.text;
            }
        }
    }

    RecognizeNode FindTextHost(RecognizeNode label, UIRecognizeCatalog catalog, int imageWidth, int imageHeight)
    {
        RecognizeNode best = null;
        var bestArea = float.MaxValue;
        foreach (var candidate in nodes)
        {
            if (candidate.id == label.id || candidate.id == RootId || candidate.isTemplate || candidate.isUnknown)
            {
                continue;
            }

            var entry = catalog.Find(candidate.typeId);
            // 只并入真正的控件:容器与文本本身不当宿主,否则面板会把说明文字吞掉。
            if (entry == null || entry.isContainer || IsTextType(candidate.typeId))
            {
                continue;
            }

            if (!Contains(candidate, label, imageWidth, imageHeight))
            {
                continue;
            }

            var area = candidate.w * candidate.h;
            if (area < bestArea)
            {
                best = candidate;
                bestArea = area;
            }
        }

        return best;
    }

    static bool IsTextType(string typeId)
    {
        return typeId == "ui-label" || typeId == "ui-text" || typeId == "ui-title";
    }

    bool HasInnerLabelAt(string parentId, string slotName)
    {
        foreach (var node in nodes)
        {
            if (node.isInnerLabel && node.parentId == parentId && node.name == slotName)
            {
                return true;
            }
        }

        return false;
    }

    /// <summary>
    /// 按 catalog 的 childTemplates 重建某个节点的结构子节点。改类型后要再调一次。
    /// </summary>
    public void RebuildTemplates(RecognizeNode node, UIRecognizeCatalog catalog)
    {
        if (node == null || node.isTemplate)
        {
            return;
        }

        RemoveTemplates(node.id);
        var entry = node.isUnknown || catalog == null ? null : catalog.Find(node.typeId);
        if (entry == null || entry.childTemplates == null || entry.childTemplates.Length == 0)
        {
            return;
        }

        AddTemplates(node, entry.childTemplates);
    }

    void AddTemplates(RecognizeNode parent, UiChildTemplate[] templates)
    {
        for (var i = 0; i < templates.Length; i++)
        {
            var template = templates[i];
            if (template == null || string.IsNullOrEmpty(template.name))
            {
                continue;
            }

            // 该槽位已被识别出的内部文字顶替,不再生成模板节点,否则树里会有两个文本。
            if (HasInnerLabelAt(parent.id, template.name))
            {
                continue;
            }

            var child = new RecognizeNode
            {
                id = parent.id + "/t" + i.ToString(),
                parentId = parent.id,
                name = template.name,
                isTemplate = true,
                bindField = template.bindField ?? string.Empty,
                siblingIndex = 1000 + i,
                expanded = true,
            };
            if (template.stretch)
            {
                child.x = parent.x;
                child.y = parent.y;
                child.w = parent.w;
                child.h = parent.h;
            }
            else
            {
                child.x = parent.x + template.relativeRect.x * parent.w;
                child.y = parent.y + template.relativeRect.y * parent.h;
                child.w = template.relativeRect.width * parent.w;
                child.h = template.relativeRect.height * parent.h;
            }

            nodes.Add(child);
            if (template.children != null && template.children.Length > 0)
            {
                AddTemplates(child, template.children);
            }
        }
    }

    void RemoveTemplates(string parentId)
    {
        for (var i = nodes.Count - 1; i >= 0; i--)
        {
            var node = nodes[i];
            if (node.isTemplate && (node.parentId == parentId || IsAncestor(parentId, node.id)))
            {
                nodes.RemoveAt(i);
            }
        }
    }

    public RecognizeNode TryAddChild(string parentId)
    {
        var parent = Find(parentId);
        if (parent == null || parent.isTemplate)
        {
            return null;
        }

        var index = NextNodeIndex();
        var child = new RecognizeNode
        {
            id = "n" + index.ToString(),
            parentId = parent.id,
            name = "Node" + index.ToString(),
            guessedName = "Node" + index.ToString(),
            isUnknown = true,
            expanded = true,
        };
        if (!PlaceInsideParent(child, parent))
        {
            child.TrySetRect(parent.x, parent.y, parent.w < 0.01f ? 0.01f : parent.w, parent.h < 0.01f ? 0.01f : parent.h);
        }

        var siblings = Children(parent.id);
        var insert = siblings.Count;
        for (var i = 0; i < siblings.Count; i++)
        {
            if (siblings[i].isTemplate)
            {
                insert = i;
                break;
            }
        }

        child.siblingIndex = insert;
        for (var i = 0; i < siblings.Count; i++)
        {
            if (siblings[i].siblingIndex >= insert)
            {
                siblings[i].siblingIndex++;
            }
        }

        parent.expanded = true;
        nodes.Add(child);
        return child;
    }

    public RecognizeNode Find(string id)
    {
        foreach (var node in nodes)
        {
            if (node.id == id)
            {
                return node;
            }
        }

        return null;
    }

    public bool IsAncestor(string ancestorId, string nodeId)
    {
        var current = Find(nodeId);
        while (current != null && !string.IsNullOrEmpty(current.parentId))
        {
            if (current.parentId == ancestorId)
            {
                return true;
            }

            current = Find(current.parentId);
        }

        return false;
    }

    public bool TryReparent(string nodeId, string newParentId, int insertIndex)
    {
        var node = Find(nodeId);
        var parent = Find(newParentId);
        if (node == null || parent == null || node.id == RootId)
        {
            return false;
        }

        // 模板节点由 catalog 决定,既不能被拖走,也不能当作新的父级。
        if (node.isTemplate || parent.isTemplate)
        {
            return false;
        }

        if (node.id == newParentId || IsAncestor(node.id, newParentId))
        {
            return false;
        }

        var oldX = node.x;
        var oldY = node.y;
        var oldW = node.w;
        var oldH = node.h;
        node.parentId = newParentId;
        var siblings = Children(newParentId);
        siblings.Remove(node);
        if (insertIndex < 0 || insertIndex > siblings.Count)
        {
            insertIndex = siblings.Count;
        }

        siblings.Insert(insertIndex, node);
        for (var i = 0; i < siblings.Count; i++)
        {
            siblings[i].siblingIndex = i;
        }

        node.x = oldX;
        node.y = oldY;
        node.w = oldW;
        node.h = oldH;
        return true;
    }

    public List<RecognizeNode> Children(string parentId)
    {
        var list = new List<RecognizeNode>();
        foreach (var node in nodes)
        {
            if (node.parentId == parentId)
            {
                list.Add(node);
            }
        }

        list.Sort((a, b) => a.siblingIndex.CompareTo(b.siblingIndex));
        return list;
    }

    public bool Remove(string nodeId)
    {
        var target = Find(nodeId);
        if (nodeId == RootId || target == null || target.isTemplate)
        {
            return false;
        }

        for (var i = nodes.Count - 1; i >= 0; i--)
        {
            if (nodes[i].id == nodeId || IsAncestor(nodeId, nodes[i].id))
            {
                nodes.RemoveAt(i);
            }
        }

        return true;
    }

    int NextNodeIndex()
    {
        var max = 0;
        foreach (var node in nodes)
        {
            int index;
            if (TryParseNodeIndex(node.id, out index) && index > max)
            {
                max = index;
            }
        }

        return max + 1;
    }

    static bool TryParseNodeIndex(string id, out int index)
    {
        index = 0;
        if (string.IsNullOrEmpty(id) || id[0] != 'n' || id.Length < 2)
        {
            return false;
        }

        for (var i = 1; i < id.Length; i++)
        {
            if (id[i] < '0' || id[i] > '9')
            {
                return false;
            }
        }

        return int.TryParse(id.Substring(1), out index);
    }

    static bool PlaceInsideParent(RecognizeNode child, RecognizeNode parent)
    {
        return child.TrySetRect(
            parent.x + parent.w * 0.2f,
            parent.y + parent.h * 0.2f,
            parent.w * 0.6f,
            parent.h * 0.6f);
    }

    public RecognizeNode Hit(float x, float y)
    {
        RecognizeNode best = null;
        var bestArea = float.MaxValue;
        foreach (var node in nodes)
        {
            if (node.id == RootId || node.isTemplate)
            {
                continue;
            }

            if (x < node.x || y < node.y || x > node.x + node.w || y > node.y + node.h)
            {
                continue;
            }

            var area = node.w * node.h;
            if (area < bestArea)
            {
                best = node;
                bestArea = area;
            }
        }

        return best;
    }

    public bool TryParentLocal(RecognizeNode node, out float x, out float y, out float w, out float h)
    {
        x = y = w = h = 0f;
        var parent = node == null ? null : Find(node.parentId);
        if (parent == null || parent.w <= 0f || parent.h <= 0f)
        {
            return false;
        }

        x = (node.x - parent.x) / parent.w;
        y = (node.y - parent.y) / parent.h;
        w = node.w / parent.w;
        h = node.h / parent.h;
        return true;
    }

    public void Replace(IList<RecognizeNode> loaded)
    {
        nodes.Clear();
        if (loaded == null)
        {
            return;
        }

        foreach (var node in loaded)
        {
            if (node != null && !string.IsNullOrEmpty(node.id))
            {
                nodes.Add(node);
            }
        }
    }

    static string FindParent(RecognizeNode child, List<RecognizeNode> largerFirst, int imageWidth, int imageHeight)
    {
        RecognizeNode best = null;
        var bestArea = float.MaxValue;
        foreach (var candidate in largerFirst)
        {
            if (candidate.id == child.id || candidate.w * candidate.h <= child.w * child.h)
            {
                continue;
            }

            if (child.w * child.h >= candidate.w * candidate.h * 0.95f)
            {
                continue;
            }

            if (!Contains(candidate, child, imageWidth, imageHeight))
            {
                continue;
            }

            var area = candidate.w * candidate.h;
            if (area < bestArea)
            {
                best = candidate;
                bestArea = area;
            }
        }

        return best == null ? RootId : best.id;
    }

    static bool Contains(RecognizeNode parent, RecognizeNode child, int imageWidth, int imageHeight)
    {
        var slackX = imageWidth > 0 ? 2f / imageWidth : 0f;
        var slackY = imageHeight > 0 ? 2f / imageHeight : 0f;
        return child.x >= parent.x - slackX
            && child.y >= parent.y - slackY
            && child.x + child.w <= parent.x + parent.w + slackX
            && child.y + child.h <= parent.y + parent.h + slackY;
    }

    void OrderSiblings()
    {
        var groups = new Dictionary<string, List<RecognizeNode>>();
        foreach (var node in nodes)
        {
            if (node.id == RootId)
            {
                continue;
            }

            List<RecognizeNode> group;
            if (!groups.TryGetValue(node.parentId ?? string.Empty, out group))
            {
                group = new List<RecognizeNode>();
                groups[node.parentId ?? string.Empty] = group;
            }

            group.Add(node);
        }

        foreach (var group in groups.Values)
        {
            group.Sort((a, b) =>
            {
                var byY = a.y.CompareTo(b.y);
                return byY != 0 ? byY : a.x.CompareTo(b.x);
            });
            for (var i = 0; i < group.Count; i++)
            {
                group[i].siblingIndex = i;
            }
        }
    }
}
