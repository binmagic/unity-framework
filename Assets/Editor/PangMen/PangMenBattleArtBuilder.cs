// [[
// [INPUT]: Assets/_Art_PangMen 下已导入的建筑/角色/怪物/UI 贴图与 H5 资源表约定
// [OUTPUT]: 生成 PangMenBattleArt 资产（背景、雾、静态建筑裁边、玩家 4 行帧裁切、怪物 8 向精灵表信息）
// [POS]: 战斗美术索引构建器；由 PangMenUiPrefabGenerator.GenerateAll 调用，保证 Prefab 直接引用贴图
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
// ]]
using System;
using System.Collections.Generic;
using System.IO;
using UnityEditor;
using UnityEngine;

public static class PangMenBattleArtBuilder
{
    public const string ArtRoot = "Assets/_Art_PangMen";
    public const string AssetPath = ArtRoot + "/PangMenBattleArt.asset";

    private static readonly string[] BuildingFolders =
    {
        "Cushion", "Door", "Formation", "Ore", "Shrine", "Talismans"
    };

    private static readonly string[] UiFiles =
    {
        "board-bg-clean2.png", "lair-mist-alpha.png", "default.png"
    };

    private const int PlanCols = 8;
    private const int PlanRows = 4;
    private const int PlanCell = 160;
    private const int PlanPad = 4;
    private const byte AlphaCut = 8;

    [MenuItem("Tools/DSH/Build PangMen Battle Art Registry")]
    public static void Build()
    {
        PangMenH5BattleArtImporter.Import();

        var art = AssetDatabase.LoadAssetAtPath<PangMenBattleArt>(AssetPath);
        if (art == null)
        {
            art = ScriptableObject.CreateInstance<PangMenBattleArt>();
            AssetDatabase.CreateAsset(art, AssetPath);
        }

        art.entries = new List<PangMenBattleArt.Entry>();
        foreach (var folder in BuildingFolders)
        {
            AddStaticFolder(art, folder, true);
        }
        AddPlayers(art);
        AddMonsters(art);
        AddUi(art);

        art.entries.Sort((a, b) => string.CompareOrdinal(a.key, b.key));
        art.background = LoadTexture(ArtRoot + "/UI/board-bg-clean2.png");
        art.fog = LoadTexture(ArtRoot + "/UI/lair-mist-alpha.png");
        art.defaultSprite = "UI/default.png";
        art.defaultPlayer = "Players/player_move_4dir8f.png";

        EditorUtility.SetDirty(art);
        AssetDatabase.SaveAssets();
        Debug.Log("[PangMen] 战斗美术索引已生成: " + art.entries.Count + " 项");
    }

    private static void AddStaticFolder(PangMenBattleArt art, string folder, bool trim)
    {
        var dir = ArtRoot + "/" + folder;
        if (!Directory.Exists(dir))
        {
            Debug.LogWarning("[PangMen] 缺少美术目录: " + dir);
            return;
        }

        foreach (var file in Directory.GetFiles(dir, "*.png"))
        {
            var assetPath = dir + "/" + Path.GetFileName(file);
            AddEntry(art, assetPath, trim);
        }
    }

    private static void AddEntry(PangMenBattleArt art, string assetPath, bool trim)
    {
        var texture = LoadTexture(assetPath);
        if (texture == null)
        {
            return;
        }

        var entry = new PangMenBattleArt.Entry
        {
            key = assetPath.Substring(ArtRoot.Length + 1).Replace('\\', '/'),
            texture = texture,
            cols = 1,
            rows = 1,
            uv = new Rect(0f, 0f, 1f, 1f),
        };
        if (trim)
        {
            Rect uv;
            if (ComputeAlphaBounds(assetPath, out uv))
            {
                entry.uv = uv;
            }
        }
        art.entries.Add(entry);
    }

    private static void AddPlayers(PangMenBattleArt art)
    {
        var dir = ArtRoot + "/Players";
        if (!Directory.Exists(dir))
        {
            return;
        }

        foreach (var file in Directory.GetFiles(dir, "*.png"))
        {
            var assetPath = dir + "/" + Path.GetFileName(file);
            var texture = LoadTexture(assetPath);
            if (texture == null)
            {
                continue;
            }

            var entry = new PangMenBattleArt.Entry
            {
                key = assetPath.Substring(ArtRoot.Length + 1).Replace('\\', '/'),
                texture = texture,
                cols = PlanCols,
                rows = PlanRows,
                fps = 8f,
                rowDirs = "S,N,W,E",
                standbyRow = 0,
                height = 1.8f,
                offsetY = 0f,
                plan = true,
                planCell = PlanCell,
                planPad = PlanPad,
            };

            Rect[] frames;
            float scale;
            if (BuildPlayerPlan(assetPath, entry.cols, entry.rows, out frames, out scale))
            {
                entry.frameUv = frames;
                entry.planScale = scale;
            }
            art.entries.Add(entry);
        }
    }

    private static void AddMonsters(PangMenBattleArt art)
    {
        var dir = ArtRoot + "/Monsters";
        if (!Directory.Exists(dir))
        {
            return;
        }

        foreach (var file in Directory.GetFiles(dir, "*.png"))
        {
            var assetPath = dir + "/" + Path.GetFileName(file);
            var texture = LoadTexture(assetPath);
            if (texture == null)
            {
                continue;
            }

            var entry = new PangMenBattleArt.Entry
            {
                key = assetPath.Substring(ArtRoot.Length + 1).Replace('\\', '/'),
                texture = texture,
                cols = 1,
                rows = 1,
                uv = new Rect(0f, 0f, 1f, 1f),
            };
            if (Path.GetFileName(assetPath).IndexOf("8dir", StringComparison.OrdinalIgnoreCase) >= 0)
            {
                entry.cols = 8;
                entry.rows = 8;
                entry.fps = 8f;
                entry.rowDirs = "S,SW,W,NW,N,NE,E,SE";
            }
            art.entries.Add(entry);
        }
    }

    private static void AddUi(PangMenBattleArt art)
    {
        foreach (var file in UiFiles)
        {
            var assetPath = ArtRoot + "/UI/" + file;
            if (File.Exists(assetPath))
            {
                AddEntry(art, assetPath, false);
            }
        }
    }

    private static Texture2D LoadTexture(string assetPath)
    {
        var texture = AssetDatabase.LoadAssetAtPath<Texture2D>(assetPath);
        if (texture == null)
        {
            Debug.LogWarning("[PangMen] 无法加载贴图: " + assetPath);
        }
        return texture;
    }

    private static bool LoadReadable(string assetPath, out Texture2D texture)
    {
        texture = null;
        if (!File.Exists(assetPath))
        {
            return false;
        }
        var data = File.ReadAllBytes(assetPath);
        texture = new Texture2D(2, 2, TextureFormat.RGBA32, false);
        if (!ImageConversion.LoadImage(texture, data, false))
        {
            UnityEngine.Object.DestroyImmediate(texture);
            texture = null;
            return false;
        }
        return true;
    }

    private static bool ComputeAlphaBounds(string assetPath, out Rect uv)
    {
        uv = new Rect(0f, 0f, 1f, 1f);
        Texture2D texture;
        if (!LoadReadable(assetPath, out texture))
        {
            return false;
        }

        var width = texture.width;
        var height = texture.height;
        var pixels = texture.GetPixels32();
        var minX = width;
        var minY = height;
        var maxX = -1;
        var maxY = -1;
        for (var y = 0; y < height; y++)
        {
            var row = y * width;
            for (var x = 0; x < width; x++)
            {
                if (pixels[row + x].a <= AlphaCut)
                {
                    continue;
                }
                if (x < minX) minX = x;
                if (x > maxX) maxX = x;
                if (y < minY) minY = y;
                if (y > maxY) maxY = y;
            }
        }
        UnityEngine.Object.DestroyImmediate(texture);
        if (maxX < minX || maxY < minY)
        {
            return false;
        }

        uv = new Rect(
            minX / (float)width,
            minY / (float)height,
            (maxX - minX + 1) / (float)width,
            (maxY - minY + 1) / (float)height);
        return true;
    }

    private static bool BuildPlayerPlan(string assetPath, int cols, int rows, out Rect[] frames, out float scale)
    {
        frames = null;
        scale = 1f;
        Texture2D texture;
        if (!LoadReadable(assetPath, out texture))
        {
            return false;
        }

        var width = texture.width;
        var height = texture.height;
        var pixels = texture.GetPixels32();
        var cellW = width / (float)cols;
        var cellH = height / (float)rows;
        var count = cols * rows;
        frames = new Rect[count];
        var maxDim = 0;
        for (var i = 0; i < count; i++)
        {
            frames[i] = Rect.zero;
        }

        for (var row = 0; row < rows; row++)
        {
            var y0 = Mathf.FloorToInt(row * cellH);
            var y1 = Mathf.Min(height, Mathf.FloorToInt((row + 1) * cellH));
            for (var col = 0; col < cols; col++)
            {
                var x0 = Mathf.FloorToInt(col * cellW);
                var x1 = Mathf.Min(width, Mathf.FloorToInt((col + 1) * cellW));
                var minX = x1;
                var minY = y1;
                var maxX = x0 - 1;
                var maxY = y0 - 1;
                for (var y = y0; y < y1; y++)
                {
                    var pixelRow = y * width;
                    for (var x = x0; x < x1; x++)
                    {
                        if (pixels[pixelRow + x].a <= AlphaCut)
                        {
                            continue;
                        }
                        if (x < minX) minX = x;
                        if (x > maxX) maxX = x;
                        if (y < minY) minY = y;
                        if (y > maxY) maxY = y;
                    }
                }
                if (maxX < minX || maxY < minY)
                {
                    continue;
                }

                // Texture2D 像素自下而上；H5 的行序自上而下，索引统一按自上而下存放。
                var topRow = rows - 1 - row;
                var w = maxX - minX + 1;
                var h = maxY - minY + 1;
                frames[topRow * cols + col] = new Rect(
                    minX / (float)width,
                    minY / (float)height,
                    w / (float)width,
                    h / (float)height);
                maxDim = Mathf.Max(maxDim, Mathf.Max(w, h));
            }
        }

        UnityEngine.Object.DestroyImmediate(texture);
        if (maxDim <= 0)
        {
            return false;
        }
        scale = (PlanCell - PlanPad * 2) / (float)maxDim;
        return true;
    }
}
