/**
 * [INPUT]: 依赖 UnityEditor 的 AssetDatabase,依赖 RegistryPatcher
 * [OUTPUT]: 对外提供 GenerationManifest 与 RollbackReport,记录产物并按「先注册表、后资产」回滚
 * [POS]: UIRecognize 的失败补偿器,事务中途抛错时用它把工程恢复到生成前
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.Collections.Generic;
using System.IO;
using UnityEditor;

/// <summary>
/// 回滚结果。单项失败记入 Failures,不中断其余清理。
/// </summary>
public sealed class RollbackReport
{
    public readonly List<string> RestoredFiles = new List<string>();
    public readonly List<string> DeletedAssets = new List<string>();
    public readonly List<string> Failures = new List<string>();
}

/// <summary>
/// 一次生成的副作用清单。OperationLog 供测试断言回滚顺序。
/// </summary>
public sealed class GenerationManifest
{
    readonly List<string> assets = new List<string>();
    readonly List<RegistryPatch> patches = new List<RegistryPatch>();
    readonly List<string> log = new List<string>();

    public string WindowName;
    public IReadOnlyList<string> CreatedAssetPaths { get { return assets; } }
    public IReadOnlyList<RegistryPatch> RegistryPatches { get { return patches; } }
    public IReadOnlyList<string> OperationLog { get { return log; } }

    public void RecordAsset(string assetPath)
    {
        if (!string.IsNullOrEmpty(assetPath))
        {
            assets.Add(assetPath);
        }
    }

    public void RecordPatch(RegistryPatch patch)
    {
        if (patch != null)
        {
            patches.Add(patch);
        }
    }

    public RollbackReport Rollback()
    {
        var report = new RollbackReport();
        for (var i = patches.Count - 1; i >= 0; i--)
        {
            var patch = patches[i];
            try
            {
                RegistryPatcher.Restore(patch);
                log.Add("restore:" + patch.FilePath);
                report.RestoredFiles.Add(patch.FilePath);
            }
            catch (System.Exception ex)
            {
                report.Failures.Add(patch.FilePath + " " + ex.Message);
            }
        }

        for (var i = assets.Count - 1; i >= 0; i--)
        {
            if (DeleteAsset(assets[i], report))
            {
                log.Add("delete:" + assets[i]);
            }
        }

        AssetDatabase.Refresh();
        return report;
    }

    static bool DeleteAsset(string assetPath, RollbackReport report)
    {
        try
        {
            if (AssetDatabase.LoadAssetAtPath<UnityEngine.Object>(assetPath) != null
                || AssetDatabase.IsValidFolder(assetPath))
            {
                AssetDatabase.DeleteAsset(assetPath);
            }
            else if (File.Exists(assetPath) || Directory.Exists(assetPath))
            {
                FileUtil.DeleteFileOrDirectory(assetPath);
                FileUtil.DeleteFileOrDirectory(assetPath + ".meta");
            }

            report.DeletedAssets.Add(assetPath);
            return true;
        }
        catch (System.Exception ex)
        {
            report.Failures.Add(assetPath + " " + ex.Message);
            return false;
        }
    }
}
