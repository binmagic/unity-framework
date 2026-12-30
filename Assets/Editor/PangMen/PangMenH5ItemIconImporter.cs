// [[
// [INPUT]: H5 工程 Public/Assets/Images 下 Cushion/Door/Formation/Item/Ore/Shrine/Talismans 的 PNG 道具图标
// [OUTPUT]: 把道具图标导入为 Assets/_Art_PangMen/<分类>/<原名>.png 的 Sprite（256 最大尺寸）
// [POS]: 坊市/储物袋物品格所需的道具图标搬运工具；Market 预制体生成前调用
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
// ]]
using System.IO;
using UnityEditor;
using UnityEngine;

public static class PangMenH5ItemIconImporter
{
    private const string Root = "Assets/_Art_PangMen";
    private const string H5ImagesDir = @"C:\Users\baiqiang.dong\Desktop\MyGit\H5Game\旁门仙路\Public\Assets\Images";

    private static readonly string[] Folders =
    {
        "Cushion", "Door", "Formation", "Item", "Ore", "Shrine", "Talismans",
    };

    [MenuItem("Tools/DSH/Import H5 Item Icons")]
    public static void Import()
    {
        if (!Directory.Exists(H5ImagesDir))
        {
            Debug.LogWarning("[PangMen] H5 美术目录不存在，跳过道具图标导入: " + H5ImagesDir);
            return;
        }

        var imported = 0;
        foreach (var folder in Folders)
        {
            var srcDir = Path.Combine(H5ImagesDir, folder);
            if (!Directory.Exists(srcDir)) continue;

            var targetFolder = Root + "/" + folder;
            EnsureFolder(targetFolder);

            foreach (var srcFile in Directory.GetFiles(srcDir, "*.png"))
            {
                var name = Path.GetFileName(srcFile);
                var dst = targetFolder + "/" + name;
                if (!File.Exists(dst) || new FileInfo(srcFile).Length != new FileInfo(dst).Length)
                {
                    File.Copy(srcFile, dst, true);
                    AssetDatabase.ImportAsset(dst, ImportAssetOptions.ForceUpdate);
                    imported++;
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
                if (importer.maxTextureSize != 256)
                {
                    importer.maxTextureSize = 256;
                    dirty = true;
                }
                if (importer.mipmapEnabled)
                {
                    importer.mipmapEnabled = false;
                    dirty = true;
                }
                if (!importer.alphaIsTransparency)
                {
                    importer.alphaIsTransparency = true;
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
                if (importer.textureCompression != TextureImporterCompression.Compressed)
                {
                    importer.textureCompression = TextureImporterCompression.Compressed;
                    dirty = true;
                }
                if (importer.npotScale != TextureImporterNPOTScale.None)
                {
                    importer.npotScale = TextureImporterNPOTScale.None;
                    dirty = true;
                }
                if (!importer.sRGBTexture)
                {
                    importer.sRGBTexture = true;
                    dirty = true;
                }
                var settings = new TextureImporterSettings();
                importer.ReadTextureSettings(settings);
                if (settings.spriteMeshType != SpriteMeshType.FullRect)
                {
                    settings.spriteMeshType = SpriteMeshType.FullRect;
                    importer.SetTextureSettings(settings);
                    dirty = true;
                }
                if (settings.spriteExtrude != 0)
                {
                    settings.spriteExtrude = 0;
                    importer.SetTextureSettings(settings);
                    dirty = true;
                }
                if (settings.spriteAlignment != (int)SpriteAlignment.Center)
                {
                    settings.spriteAlignment = (int)SpriteAlignment.Center;
                    importer.SetTextureSettings(settings);
                    dirty = true;
                }
                if (dirty) importer.SaveAndReimport();
            }
        }

        AssetDatabase.Refresh();
        Debug.Log("[PangMen] 道具图标导入完成，新复制 " + imported + " 张");
    }

    private static void EnsureFolder(string path)
    {
        if (AssetDatabase.IsValidFolder(path)) return;
        var parts = path.Split('/');
        var cur = parts[0];
        for (var i = 1; i < parts.Length; i++)
        {
            var next = cur + "/" + parts[i];
            if (!AssetDatabase.IsValidFolder(next)) AssetDatabase.CreateFolder(cur, parts[i]);
            cur = next;
        }
    }
}
