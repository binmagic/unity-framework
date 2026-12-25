using System;
using System.Collections.Generic;
using System.Linq;
using UnityEditor;
using UnityEngine;

public enum StgLevelSourceKind
{
    Json,
    Table,
}

// 持有当前编辑中的关卡数据、文件路径、脏标记，并提供跨面板引用查询（模板ID/掉落表ID/BossID等）
// 面板不直接互相引用，统一通过本 Context 查询，避免耦合（详见关卡编辑器设计文档 4.3 节）
public class StgLevelEditorContext
{
    public StgLevelEditorModel Model { get; private set; }
    public string CurrentFilePath { get; private set; }
    public StgLevelSourceKind SourceKind { get; private set; } = StgLevelSourceKind.Json;
    public int TableLevelId { get; private set; }

    // 可写回配表的改动：顺序 / offsetX / 怪池 / 门 para
    public bool IsDirty { get; private set; }
    // 仅预览、保存时不进表：time / 背景 / 滚屏
    public bool IsPreviewDirty { get; private set; }

    public bool IsTableSource => SourceKind == StgLevelSourceKind.Table;

    public string DisplayPath
    {
        get
        {
            if (SourceKind == StgLevelSourceKind.Table)
                return "table:" + TableLevelId;
            return CurrentFilePath;
        }
    }

    // 模型整体被替换（New/Open）时触发，面板据此重建自身视图
    public event Action OnModelReloaded;
    // 某个面板新增/删除/改名了一个可被跨面板引用的 ID（模板/掉落表/Boss/机关等）时触发，供下拉选项刷新
    public event Action OnCrossReferencesChanged;
    public event Action OnStatusChanged;

    public StgLevelEditorContext()
    {
        Model = new StgLevelEditorModel();
    }

    public void NewLevel()
    {
        Model = new StgLevelEditorModel();
        CurrentFilePath = null;
        SourceKind = StgLevelSourceKind.Json;
        TableLevelId = 0;
        IsDirty = false;
        IsPreviewDirty = false;
        OnModelReloaded?.Invoke();
        OnStatusChanged?.Invoke();
    }

    public void LoadFromFile(string path)
    {
        Model = StgLevelJsonIO.LoadFromFile(path);
        CurrentFilePath = path;
        SourceKind = StgLevelSourceKind.Json;
        TableLevelId = 0;
        IsDirty = false;
        IsPreviewDirty = false;
        OnModelReloaded?.Invoke();
        OnStatusChanged?.Invoke();
    }

    public void LoadFromTables(int levelId)
    {
        Model = StgLevelTableIO.LoadFromTables(levelId);
        CurrentFilePath = null;
        SourceKind = StgLevelSourceKind.Table;
        TableLevelId = levelId;
        IsDirty = false;
        IsPreviewDirty = false;
        OnModelReloaded?.Invoke();
        OnStatusChanged?.Invoke();
    }

    public void CreateTableLevel(int newLevelId, int cloneFromLevelId)
    {
        StgLevelTableIO.CreateLevel(newLevelId, cloneFromLevelId);
        LoadFromTables(newLevelId);
    }

    public void SaveToFile(string path)
    {
        StgLevelJsonIO.SaveToFile(Model, path);
        // 运行时通过 Resources.Load 读取关卡 JSON。保存到 Assets 下时立即刷新导入，
        // 避免编辑器里已保存、但下一次运行仍拿到旧 TextAsset 的情况。
        if (!string.IsNullOrEmpty(path) && path.StartsWith(Application.dataPath, System.StringComparison.OrdinalIgnoreCase))
        {
            AssetDatabase.ImportAsset("Assets" + path.Substring(Application.dataPath.Length).Replace('\\', '/'), ImportAssetOptions.ForceUpdate);
        }
        CurrentFilePath = path;
        if (SourceKind != StgLevelSourceKind.Table)
        {
            SourceKind = StgLevelSourceKind.Json;
            TableLevelId = 0;
            IsDirty = false;
            IsPreviewDirty = false;
        }
        OnStatusChanged?.Invoke();
    }

    public StgLevelTableIO.SaveResult SaveToTables()
    {
        if (SourceKind != StgLevelSourceKind.Table)
            throw new InvalidOperationException("当前不是配表关，不能写回配表。");
        var result = StgLevelTableIO.SaveToTables(Model, TableLevelId);
        if (result.Ok)
        {
            IsDirty = false;
            IsPreviewDirty = false;
            OnStatusChanged?.Invoke();
        }
        return result;
    }

    public StgLevelTableIO.SaveResult SaveWaveTable()
    {
        RequireTable();
        return StgLevelTableIO.SaveWaveTable(Model);
    }

    public StgLevelTableIO.SaveResult SaveBossTable()
    {
        RequireTable();
        return StgLevelTableIO.SaveBossTable(Model, TableLevelId);
    }

    public StgLevelTableIO.SaveResult SaveTrapTable()
    {
        RequireTable();
        return StgLevelTableIO.SaveTrapTable(Model);
    }

    void RequireTable()
    {
        if (SourceKind != StgLevelSourceKind.Table)
            throw new InvalidOperationException("当前不是配表关，不能写回配表。");
    }

    // persistable=false 且当前是配表关：只脏预览（time/背景/滚屏），保存不进表
    public void MarkEdit(bool persistable)
    {
        if (IsTableSource && !persistable)
            IsPreviewDirty = true;
        else
            IsDirty = true;
        OnStatusChanged?.Invoke();
    }

    public bool IsRuntimeResourceFile
    {
        get
        {
            if (string.IsNullOrEmpty(CurrentFilePath)) return false;
            string normalized = CurrentFilePath.Replace('\\', '/');
            string resourcesRoot = Application.dataPath.Replace('\\', '/') + "/Resources/DataTables/";
            return normalized.StartsWith(resourcesRoot, System.StringComparison.OrdinalIgnoreCase)
                && normalized.EndsWith(".json", System.StringComparison.OrdinalIgnoreCase);
        }
    }

    public void MarkDirty()
    {
        MarkEdit(true);
    }

    public void MarkPreviewDirty()
    {
        MarkEdit(false);
    }

    public void ClearPreviewDirty()
    {
        IsPreviewDirty = false;
        OnStatusChanged?.Invoke();
    }

    public void NotifyCrossReferencesChanged()
    {
        OnCrossReferencesChanged?.Invoke();
    }

    // ---------- 跨面板引用查询 ----------

    public List<string> GetWaveTemplateIds()
    {
        return Model.enemyWaveTemplates.Select(t => t.templateId).Where(id => !string.IsNullOrEmpty(id)).ToList();
    }

    public List<string> GetDropTableIds()
    {
        return Model.globalDropTables.Select(d => d.dropTableId).Where(id => !string.IsNullOrEmpty(id)).ToList();
    }

    public List<string> GetBossIds()
    {
        return Model.bossConfigs.Select(b => b.bossId).Where(id => !string.IsNullOrEmpty(id)).ToList();
    }

    public List<string> GetTrapIds()
    {
        return Model.trapConfigs.Select(t => t.trapId).Where(id => !string.IsNullOrEmpty(id)).ToList();
    }

    public List<string> GetSpawnAreaIds()
    {
        return Model.spawnAreaConfigs.Select(s => s.spawnAreaId).Where(id => !string.IsNullOrEmpty(id)).ToList();
    }

    public List<string> GetItemIds()
    {
        return Model.itemConfigs.Select(i => i.itemId).Where(id => !string.IsNullOrEmpty(id)).ToList();
    }

    // 供③时间轴 drop_digital_gate 事件下拉引用：仅列出标记为"可复用模板"的数字门配置
    public List<string> GetReusableGateTrapIds()
    {
        return Model.trapConfigs
            .Where(t => t.type == "digital_gate" && t.isReusableGateTemplate)
            .Select(t => t.trapId)
            .Where(id => !string.IsNullOrEmpty(id))
            .ToList();
    }
}
