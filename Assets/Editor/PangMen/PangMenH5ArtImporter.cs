// [[
// [INPUT]: H5 工程 Public/Assets/Images/UI 下的底图 png（默认路径来自 H5 仓库），UnityEditor.AssetDatabase
// [OUTPUT]: 把 board-bg-clean.png / main-ui-bg.png 导入为 Assets/_Art_PangMen/UI/ 下可用的 Sprite
// [POS]: 迁移期一次性美术搬运工具；由 PangMenUiPrefabGenerator.GenerateAll 在生成预制体前调用
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
// ]]
using System.IO;
using UnityEditor;
using UnityEngine;

public static class PangMenH5ArtImporter
{
    public const string TargetDir = "Assets/_Art_PangMen/UI";
    private const string H5UiDir = @"C:\Users\baiqiang.dong\Desktop\MyGit\H5Game\旁门仙路\Public\Assets\Images\UI";

    private static readonly string[] Files = { "board-bg-clean.png", "main-ui-bg.png" };

    [MenuItem("Tools/DSH/Import H5 UI Backgrounds")]
    public static void Import()
    {
        if (!Directory.Exists(H5UiDir))
        {
            Debug.LogWarning("[PangMen] H5 美术目录不存在，跳过底图导入: " + H5UiDir);
            return;
        }

        Directory.CreateDirectory(TargetDir);
        foreach (var file in Files)
        {
            var src = Path.Combine(H5UiDir, file);
            var dst = Path.Combine(TargetDir, file);
            if (!File.Exists(src))
            {
                Debug.LogWarning("[PangMen] 缺少 H5 底图: " + src);
                continue;
            }
            if (!File.Exists(dst) || new FileInfo(src).Length != new FileInfo(dst).Length)
            {
                File.Copy(src, dst, true);
                AssetDatabase.ImportAsset(dst, ImportAssetOptions.ForceUpdate);
                Debug.Log("[PangMen] 导入底图: " + dst);
            }

            var importer = AssetImporter.GetAtPath(dst) as TextureImporter;
            if (importer == null) continue;
            var dirty = false;
            if (importer.textureType != TextureImporterType.Sprite)
            {
                importer.textureType = TextureImporterType.Sprite;
                dirty = true;
            }
            if (importer.spriteImportMode != SpriteImportMode.Single)
            {
                importer.spriteImportMode = SpriteImportMode.Single;
                dirty = true;
            }
            if (importer.maxTextureSize < 2048)
            {
                importer.maxTextureSize = 2048;
                dirty = true;
            }
            if (importer.mipmapEnabled)
            {
                importer.mipmapEnabled = false;
                dirty = true;
            }
            if (importer.wrapMode != TextureWrapMode.Clamp)
            {
                importer.wrapMode = TextureWrapMode.Clamp;
                dirty = true;
            }
            if (dirty)
            {
                importer.SaveAndReimport();
            }
        }

        AssetDatabase.Refresh();
    }
}
