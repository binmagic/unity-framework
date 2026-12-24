/**
 * [INPUT]: 依赖 UnityEditor 的 PrefabUtility/AssetDatabase,依赖 UnityEngine.UI 的 Image,依赖 UiPrefabPlan 与 UiComponentResolver
 * [OUTPUT]: 对外提供 UiPrefabBuilder.Build,把计划落成 prefab 资产并销毁临时对象
 * [POS]: UIRecognize 的执行层薄壳,只按计划挂组件和写 RectTransform,不再决定类型与命名
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.IO;
using TMPro;
using UnityEditor;
using UnityEngine;
using UnityEngine.UI;

/// <summary>
/// 把 UiPrefabPlan 写成 prefab。临时根节点必须销毁,避免污染当前场景。
/// </summary>
public static class UiPrefabBuilder
{
    public static string Build(UiPrefabPlan plan)
    {
        var directory = Path.GetDirectoryName(plan.PrefabPath);
        if (!string.IsNullOrEmpty(directory) && !Directory.Exists(directory))
        {
            Directory.CreateDirectory(directory);
            AssetDatabase.Refresh();
        }

        var root = new GameObject(plan.Root.NodeName, typeof(RectTransform));
        try
        {
            root.layer = 5;
            Apply(root, plan.Root, true);
            var prefab = PrefabUtility.SaveAsPrefabAsset(root, plan.PrefabPath);
            if (prefab == null)
            {
                throw new RecognizeUiException(RecognizeUiError.WriteFailed, "prefab 保存失败: " + plan.PrefabPath);
            }

            return plan.PrefabPath;
        }
        finally
        {
            Object.DestroyImmediate(root);
        }
    }

    static void Apply(GameObject go, UiNodePlan node, bool isRoot)
    {
        var rect = go.GetComponent<RectTransform>();
        rect.anchorMin = node.Rect.AnchorMin;
        rect.anchorMax = node.Rect.AnchorMax;
        rect.pivot = node.Rect.Pivot;
        rect.sizeDelta = node.Rect.SizeDelta;
        rect.anchoredPosition = node.Rect.AnchoredPosition;

        if (node.Components != null)
        {
            foreach (var kind in node.Components)
            {
                if (kind == UiComponentKind.None)
                {
                    continue;
                }

                var type = UiComponentResolver.Resolve(kind);
                if (go.GetComponent(type) == null)
                {
                    go.AddComponent(type);
                }
            }
        }

        WriteText(go, node.Text);
        if (isRoot)
        {
            var image = go.GetComponent<Image>();
            if (image != null)
            {
                image.color = new Color(0.15f, 0.15f, 0.15f, 0.35f);
            }
        }
        else if (node.IsUnknown)
        {
            var image = go.GetComponent<Image>();
            if (image != null)
            {
                image.color = new Color(0.45f, 0.45f, 0.45f, 0.85f);
            }
        }

        if (node.Children == null)
        {
            return;
        }

        foreach (var childPlan in node.Children)
        {
            var child = new GameObject(childPlan.NodeName, typeof(RectTransform));
            child.layer = 5;
            child.transform.SetParent(go.transform, false);
            Apply(child, childPlan, false);
        }
    }

    static void WriteText(GameObject go, string text)
    {
        if (string.IsNullOrEmpty(text))
        {
            return;
        }

        var tmp = go.GetComponent<TMP_Text>();
        if (tmp != null)
        {
            tmp.text = text;
            return;
        }

        var input = go.GetComponent<TMP_InputField>();
        if (input != null)
        {
            input.text = text;
        }
    }
}
