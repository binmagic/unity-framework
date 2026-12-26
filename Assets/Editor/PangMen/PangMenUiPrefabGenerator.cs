// [[
// [INPUT]: UnityEditor API、PangMenArtSetup 与六个分窗预制体生成器（Lobby/Story/SettingsLevels/ReadyBattle/IdleMasterCodex/Market）
// [OUTPUT]: 一键重建 Assets/Main/Prefabs/UI/PangMen 下 10 个 PangMen 窗口预制体
// [POS]: PangMen UI 预制体批量入口；具体布局由各分窗生成器按 H5 规格（Docs/pangmen-h5-ui-spec.md）实现
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
// ]]
using TMPro;
using UnityEditor;
using UnityEngine;

public static class PangMenUiPrefabGenerator
{
    private const string RootDir = "Assets/Main/Prefabs/UI/PangMen";
    private const string FontPath = "Assets/Main/Fonts/NotoSansSC-Bold SDF.asset";

    [MenuItem("PangMen/Generate UI Prefabs")]
    public static void GenerateAll()
    {
        var font = AssetDatabase.LoadAssetAtPath<TMP_FontAsset>(FontPath);
        if (font == null)
        {
            Debug.LogError("PangMen UI: font asset not found: " + FontPath);
            return;
        }

        EnsureFolder();
        PangMenArtSetup.SetupAll();
        PangMenH5ArtImporter.Import();

        PangMenLobbyPrefabBuilder.Save();
        PangMenStoryPrefabBuilder.Save();
        PangMenSettingsLevelsPrefabBuilder.GenerateSettingsPrefab();
        PangMenSettingsLevelsPrefabBuilder.GenerateLevelsPrefab();
        PangMenReadyBattlePrefabBuilder.GenerateReady();
        PangMenReadyBattlePrefabBuilder.GenerateBattle();
        PangMenIdleMasterCodexPrefabBuilder.GenerateIdle();
        PangMenIdleMasterCodexPrefabBuilder.GenerateMaster();
        PangMenIdleMasterCodexPrefabBuilder.GenerateCodex();
        PangMenMarketPrefabBuilder.Generate();

        AssetDatabase.SaveAssets();
        AssetDatabase.Refresh();
        Debug.Log("PangMen UI: generated 10 prefabs at " + RootDir);
    }

    private static void EnsureFolder()
    {
        if (!AssetDatabase.IsValidFolder("Assets/Main/Prefabs/UI/PangMen"))
        {
            if (!AssetDatabase.IsValidFolder("Assets/Main/Prefabs/UI"))
            {
                AssetDatabase.CreateFolder("Assets/Main/Prefabs", "UI");
            }
            AssetDatabase.CreateFolder("Assets/Main/Prefabs/UI", "PangMen");
        }
    }
}
