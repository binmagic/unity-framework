/**
 * [INPUT]: 依赖 UnityEditor.AssetImporters 的 ScriptedImporter,依赖 UIRecognizeWindow
 * [OUTPUT]: 对外提供 RecognizeProjectImporter,让 Project 认出 .uirecognize 并能双击打开
 * [POS]: UIRecognize 项目文件的 Unity 资产入口,不把节点拆成子资产
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.IO;
using UnityEditor;
using UnityEditor.AssetImporters;
using UnityEditor.Callbacks;
using UnityEngine;

/// <summary>
/// 把 .uirecognize 显示为工程资产。双击时打开标注窗口。
/// </summary>
[ScriptedImporter(1, "uirecognize")]
public sealed class RecognizeProjectImporter : ScriptedImporter
{
    public override void OnImportAsset(AssetImportContext ctx)
    {
        var asset = ScriptableObject.CreateInstance<RecognizeProjectAsset>();
        asset.sourcePath = ctx.assetPath;
        ctx.AddObjectToAsset("main", asset);
        ctx.SetMainObject(asset);
    }

    [OnOpenAsset]
    static bool Open(int instanceId, int line)
    {
        var path = AssetDatabase.GetAssetPath(instanceId);
        if (!string.Equals(Path.GetExtension(path), ".uirecognize", System.StringComparison.OrdinalIgnoreCase))
        {
            return false;
        }

        UIRecognizeWindow.OpenProject(path);
        return true;
    }
}

/// <summary>
/// .uirecognize 在 Project 窗口里的代表对象。节点数据仍在文本文件里。
/// </summary>
public sealed class RecognizeProjectAsset : ScriptableObject
{
    public string sourcePath;
}
