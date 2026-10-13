/**
 * [INPUT]: 依赖 RecognizedUiElement、UIRecognizeCatalog、RectTransformMapper、LuaIdentifier、RecognizeUiPaths
 * [OUTPUT]: 对外提供 UiPrefabPlanner.BuildPlan,把识别元素收成节点树与绑定列表
 * [POS]: UIRecognize 的计划层,决定挂什么组件、节点叫什么、Lua 绑哪条路径;执行层不得再做这些判断
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.Collections.Generic;

/// <summary>
/// 从识别结果生成 prefab 计划。未知项只做灰底+文字,不产生 Lua 绑定。
/// </summary>
public static class UiPrefabPlanner
{
    public static UiPrefabPlan BuildPlan(
        string windowName,
        IReadOnlyList<RecognizedUiElement> elements,
        UIRecognizeCatalog catalog,
        int rootW,
        int rootH)
    {
        var children = new List<UiNodePlan>();
        var bindings = new List<UiBindingPlan>();
        if (elements != null)
        {
            foreach (var element in elements)
            {
                if (element == null || !element.Included)
                {
                    continue;
                }

                children.Add(BuildNode(element, catalog, rootW, rootH, bindings));
            }
        }

        return new UiPrefabPlan
        {
            WindowName = windowName,
            PrefabPath = RecognizeUiPaths.PrefabPath(windowName),
            LuaDirPath = RecognizeUiPaths.LuaDir(windowName),
            Root = new UiNodePlan
            {
                NodeName = windowName,
                Rect = RectTransformMapper.RootValues(rootW, rootH),
                Components = new[] { UiComponentKind.Image },
                Children = children.ToArray(),
            },
            Bindings = bindings,
        };
    }

    static UiNodePlan BuildNode(
        RecognizedUiElement element,
        UIRecognizeCatalog catalog,
        int rootW,
        int rootH,
        List<UiBindingPlan> bindings)
    {
        var node = new UiNodePlan
        {
            NodeName = element.NodeName,
            TypeId = element.TypeId ?? string.Empty,
            IsUnknown = element.Kind == UiElementKind.Unknown,
            Rect = RectTransformMapper.MapChild(element.X, element.Y, element.W, element.H, rootW, rootH),
        };

        if (node.IsUnknown)
        {
            node.Components = new[] { UiComponentKind.Image };
            node.Children = new[]
            {
                new UiNodePlan
                {
                    NodeName = "Text",
                    Rect = RectTransformMapper.StretchFull(),
                    Components = new[] { UiComponentKind.NewTMPText },
                    Text = string.IsNullOrEmpty(element.GuessedName) ? "未知" : "未知: " + element.GuessedName,
                },
            };
            return node;
        }

        var entry = catalog == null ? null : catalog.Find(element.TypeId);
        node.Components = entry != null && entry.components != null
            ? entry.components
            : new[] { UiComponentKind.Image };

        if (entry != null && !string.IsNullOrEmpty(entry.textChildPath))
        {
            node.Children = new[]
            {
                new UiNodePlan
                {
                    NodeName = entry.textChildPath,
                    Rect = RectTransformMapper.StretchFull(),
                    Components = entry.textChildComponents ?? new[] { UiComponentKind.NewTMPText },
                    Text = element.Text ?? string.Empty,
                },
            };
        }
        else if (entry != null && entry.canEditText && HasTextComponent(node.Components))
        {
            node.Text = element.Text ?? string.Empty;
        }

        if (entry != null && !string.IsNullOrEmpty(entry.luaComponent))
        {
            var textOnChild = !string.IsNullOrEmpty(entry.textChildPath);
            bindings.Add(new UiBindingPlan
            {
                FieldName = LuaIdentifier.ToFieldName(node.NodeName),
                LuaComponent = entry.luaComponent,
                NodePath = node.NodeName,
                EmitOnClick = element.TypeId == "ui-button",
                Text = !textOnChild && entry.canEditText ? element.Text ?? string.Empty : string.Empty,
            });
            if (textOnChild && entry.canEditText)
            {
                bindings.Add(new UiBindingPlan
                {
                    FieldName = LuaIdentifier.ToFieldName(node.NodeName) + "Text",
                    LuaComponent = "UINewTMPText",
                    NodePath = node.NodeName + "/" + entry.textChildPath,
                    EmitOnClick = false,
                    Text = element.Text ?? string.Empty,
                });
            }
        }

        return node;
    }

    static bool HasTextComponent(UiComponentKind[] components)
    {
        if (components == null)
        {
            return false;
        }

        foreach (var component in components)
        {
            if (component == UiComponentKind.NewTMPText || component == UiComponentKind.TmpInputField)
            {
                return true;
            }
        }

        return false;
    }
}
