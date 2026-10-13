/**
 * [INPUT]: 依赖 UnityEditor 的 AssetDatabase,依赖 GenerationManifest 与各 IGenerationStep
 * [OUTPUT]: 对外提供 IGenerationStep 与 GenerationTransaction.Execute
 * [POS]: UIRecognize 的落盘事务,失败时先结束资源批处理再回滚,避免 DeleteAsset 落在批处理窗口里
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.Collections.Generic;
using UnityEditor;

/// <summary>
/// 落盘的一步。测试用抛错的假步骤验证中途失败会回滚。
/// </summary>
public interface IGenerationStep
{
    string Name { get; }
    void Execute(GenerationManifest manifest);
}

/// <summary>
/// 顺序执行步骤。任一步失败:StopAssetEditing → Rollback → 重新抛出。
/// </summary>
public static class GenerationTransaction
{
    public static void Execute(IReadOnlyList<IGenerationStep> steps, GenerationManifest manifest)
    {
        AssetDatabase.StartAssetEditing();
        try
        {
            foreach (var step in steps)
            {
                step.Execute(manifest);
            }
        }
        catch
        {
            AssetDatabase.StopAssetEditing();
            manifest.Rollback();
            throw;
        }

        AssetDatabase.StopAssetEditing();
        AssetDatabase.SaveAssets();
        AssetDatabase.Refresh();
    }
}
