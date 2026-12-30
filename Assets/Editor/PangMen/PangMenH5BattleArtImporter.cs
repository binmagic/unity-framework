// [[
// [INPUT]: H5 工程 Public/Assets/Images/Players 与 Monsters 下的角色/怪物图（默认路径来自 H5 仓库）
// [OUTPUT]: 复制到 Assets/_Art_PangMen/Players 与 Monsters，并按精灵表用途设置 TextureImporter
// [POS]: 迁移期战斗美术搬运工具；由 PangMenUiPrefabGenerator.GenerateAll 在生成预制体前调用
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
// ]]
using System.IO;
using UnityEditor;
using UnityEngine;

public static class PangMenH5BattleArtImporter
{
    private const string H5ImageDir = @"C:\Users\baiqiang.dong\Desktop\MyGit\H5Game\旁门仙路\Public\Assets\Images";
    private const string ArtRoot = "Assets/_Art_PangMen";

    private static readonly string[] Folders = { "Players", "Monsters" };

    [MenuItem("Tools/DSH/Import H5 Battle Sprites")]
    public static void Import()
    {
        if (!Directory.Exists(H5ImageDir))
        {
            Debug.LogWarning("[PangMen] H5 美术目录不存在，跳过角色/怪物图导入: " + H5ImageDir);
            return;
        }

        foreach (var folder in Folders)
        {
            var srcDir = Path.Combine(H5ImageDir, folder);
            if (!Directory.Exists(srcDir))
            {
                Debug.LogWarning("[PangMen] 缺少 H5 美术目录: " + srcDir);
                continue;
            }

            var dstDir = ArtRoot + "/" + folder;
            Directory.CreateDirectory(dstDir);
            foreach (var src in Directory.GetFiles(srcDir, "*.png"))
            {
                var name = Path.GetFileName(src);
                var dst = dstDir + "/" + name;
                var srcInfo = new FileInfo(src);
                var dstInfo = new FileInfo(dst);
                if (!dstInfo.Exists || dstInfo.Length != srcInfo.Length)
                {
                    File.Copy(src, dst, true);
                    AssetDatabase.ImportAsset(dst, ImportAssetOptions.ForceUpdate);
                }

                Configure(dst, folder == "Players" || name.IndexOf("8dir", System.StringComparison.OrdinalIgnoreCase) >= 0);
            }
        }

        AssetDatabase.Refresh();
    }

    private static void Configure(string assetPath, bool sheet)
    {
        var importer = AssetImporter.GetAtPath(assetPath) as TextureImporter;
        if (importer == null)
        {
            return;
        }

        var dirty = false;
        if (sheet)
        {
            if (importer.textureType != TextureImporterType.Default)
            {
                importer.textureType = TextureImporterType.Default;
                dirty = true;
            }
            var max = assetPath.IndexOf("/Players/", System.StringComparison.Ordinal) >= 0 ? 2048 : 1024;
            if (importer.maxTextureSize != max)
            {
                importer.maxTextureSize = max;
                dirty = true;
            }
        }
        else
        {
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
            if (importer.maxTextureSize != 512)
            {
                importer.maxTextureSize = 512;
                dirty = true;
            }
        }

        if (importer.npotScale != TextureImporterNPOTScale.None)
        {
            importer.npotScale = TextureImporterNPOTScale.None;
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
        if (importer.filterMode != FilterMode.Bilinear)
        {
            importer.filterMode = FilterMode.Bilinear;
            dirty = true;
        }
        if (!importer.alphaIsTransparency)
        {
            importer.alphaIsTransparency = true;
            dirty = true;
        }
        if (importer.textureCompression != TextureImporterCompression.Compressed)
        {
            importer.textureCompression = TextureImporterCompression.Compressed;
            dirty = true;
        }
        if (importer.isReadable)
        {
            importer.isReadable = false;
            dirty = true;
        }
        if (dirty)
        {
            importer.SaveAndReimport();
        }
    }
}
