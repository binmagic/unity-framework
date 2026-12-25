using System.Collections.Generic;
using UnityEditor;
using UnityEngine;
using UnityEngine.UIElements;

// ⑨ 导入导出面板：打开/另存为/新建 + 从其他关卡导入模板 + 批量替换字符串；版本对比按设计文档优先级最低，本版本暂不支持
public class ImportExportPanel : IStgPanel
{
    public string TabTitle => "⑨ 导入导出";
    public VisualElement Root { get; }

    readonly StgLevelEditorContext m_Context;
    readonly System.Action m_OnModelReloaded;
    readonly System.Action m_OnPreviewCurrentLevel;
    readonly System.Action m_OnRuntimeVerifyCurrentLevel;
    Label m_PathLabel;
    Label m_DirtyLabel;

    public ImportExportPanel(StgLevelEditorContext context, System.Action onModelReloaded, System.Action onPreviewCurrentLevel, System.Action onRuntimeVerifyCurrentLevel)
    {
        m_Context = context;
        m_OnModelReloaded = onModelReloaded;
        m_OnPreviewCurrentLevel = onPreviewCurrentLevel;
        m_OnRuntimeVerifyCurrentLevel = onRuntimeVerifyCurrentLevel;
        Root = new VisualElement();
        Root.style.paddingLeft = 8;
        Root.style.paddingRight = 8;
        Root.style.paddingTop = 8;

        m_Context.OnStatusChanged += RefreshStatus;
        BuildUI();
    }

    void BuildUI()
    {
        Root.Clear();

        var fileRow = new VisualElement();
        fileRow.style.flexDirection = FlexDirection.Row;
        fileRow.style.flexWrap = Wrap.Wrap;
        fileRow.style.marginBottom = 4;

        var openTableButton = new Button(OnOpenTable) { text = "打开配表关卡..." };
        var newTableButton = new Button(OnNewTable) { text = "新增配表关卡..." };
        var saveButton = new Button(OnSave) { text = "保存" };
        var saveAsButton = new Button(OnSaveAs) { text = "另存为..." };
        var saveRuntimeButton = new Button(OnSaveAndRefreshRuntime) { text = "保存并刷新运行时" };
        var previewButton = new Button(OnSaveAndPreview) { text = "保存并预览当前关卡" };
        var runtimeVerifyButton = new Button(OnSaveAndRuntimeVerify) { text = "保存并实战验证" };

        fileRow.Add(openTableButton);
        fileRow.Add(newTableButton);
        fileRow.Add(saveButton);
        fileRow.Add(saveAsButton);
        fileRow.Add(saveRuntimeButton);
        fileRow.Add(previewButton);
        Root.Add(fileRow);

        var verifyRow = new VisualElement();
        verifyRow.style.flexDirection = FlexDirection.Row;
        verifyRow.style.flexWrap = Wrap.Wrap;
        runtimeVerifyButton.name = "stg-runtime-verify";
        verifyRow.Add(runtimeVerifyButton);
        verifyRow.Add(new Button(() =>
        {
            string report = System.IO.Path.Combine(System.IO.Path.GetDirectoryName(Application.dataPath), StgRuntimeBattleVerifier.ReportRelativePath);
            if (System.IO.File.Exists(report)) EditorUtility.RevealInFinder(report);
        }) { text = "查看实战验证报告" });
        Root.Add(verifyRow);
        var choiceBranch = new DropdownField("三选一验证分支", new List<string> { "第一项", "第二项", "第三项" }, StgRuntimeBattleVerifier.ChoiceIndex - 1);
        choiceBranch.RegisterValueChangedCallback(e => StgRuntimeBattleVerifier.ChoiceIndex = choiceBranch.index + 1);
        Root.Add(choiceBranch);
        var routeBranch = new DropdownField("路线门验证分支", new List<string> { "自动", "左侧路线", "右侧路线" }, StgRuntimeBattleVerifier.RouteSide);
        routeBranch.RegisterValueChangedCallback(e => StgRuntimeBattleVerifier.RouteSide = routeBranch.index);
        Root.Add(routeBranch);
        Root.Add(StgUiUtil.HintLabel("实战验证将进入 Play Mode，使用当前英雄阵容自动拖动，并选择指定的三选一分支。该项无收益时改选可用项，实际选择记录在报告中；全部无收益则继续作战。不写入金币与通关存档，结束后自动退出。需从 launcher 场景启动。"));
        var verifyStatus = new Label(StgRuntimeBattleVerifier.Status);
        verifyStatus.style.whiteSpace = WhiteSpace.Normal;
        Root.Add(verifyStatus);
        verifyStatus.schedule.Execute(() => verifyStatus.text = StgRuntimeBattleVerifier.Status).Every(500);

        m_PathLabel = new Label();
        m_PathLabel.style.whiteSpace = WhiteSpace.Normal;
        Root.Add(m_PathLabel);

        m_DirtyLabel = new Label();
        Root.Add(m_DirtyLabel);

        var separator = new VisualElement();
        separator.style.height = 1;
        separator.style.marginTop = 8;
        separator.style.marginBottom = 8;
        separator.style.backgroundColor = new Color(0.3f, 0.3f, 0.3f);
        Root.Add(separator);

        Root.Add(BuildTemplateImportSection());

        var separator2 = new VisualElement();
        separator2.style.height = 1;
        separator2.style.marginTop = 8;
        separator2.style.marginBottom = 8;
        separator2.style.backgroundColor = new Color(0.3f, 0.3f, 0.3f);
        Root.Add(separator2);

        Root.Add(BuildBatchReplaceSection());

        var separator3 = new VisualElement();
        separator3.style.height = 1;
        separator3.style.marginTop = 8;
        separator3.style.marginBottom = 8;
        separator3.style.backgroundColor = new Color(0.3f, 0.3f, 0.3f);
        Root.Add(separator3);

        var comingSoon = new Label("版本对比：优先级最低，本版本暂不支持（详见关卡编辑器设计文档⑨节）。");
        comingSoon.style.color = new Color(0.6f, 0.6f, 0.6f);
        comingSoon.style.whiteSpace = WhiteSpace.Normal;
        Root.Add(comingSoon);

        RefreshStatus();
    }

    // ---------- 从其他关卡导入模板 ----------

    VisualElement BuildTemplateImportSection()
    {
        var box = StgUiUtil.SectionBox("从其他关卡导入模板");

        var hint = StgUiUtil.HintLabel("只导入选中的部分并合并进当前关卡（同ID条目会被跳过，避免覆盖当前正在编辑的数据）。");
        box.Add(hint);

        var importWaveTemplates = new Toggle("小怪波次模板 (enemyWaveTemplates)") { value = true };
        var importBossConfigs = new Toggle("Boss配置 (bossConfigs)") { value = true };
        var importTrapConfigs = new Toggle("机关配置 (trapConfigs)") { value = true };
        var importItemConfigs = new Toggle("物品定义 (itemConfigs)") { value = false };
        var importDropTables = new Toggle("掉落表 (globalDropTables)") { value = false };
        var importSpawnAreas = new Toggle("持续/范围刷怪区域 (spawnAreaConfigs)") { value = false };

        box.Add(importWaveTemplates);
        box.Add(importBossConfigs);
        box.Add(importTrapConfigs);
        box.Add(importItemConfigs);
        box.Add(importDropTables);
        box.Add(importSpawnAreas);

        var resultLabel = StgUiUtil.HintLabel("");
        box.Add(resultLabel);

        var importButton = new Button(() =>
        {
            int picked = StgTableLevelPickerWindow.Pick();
            if (picked <= 0) return;
            if (m_Context.IsTableSource && picked == m_Context.TableLevelId)
            {
                resultLabel.text = "不能从当前正在编辑的关卡导入。";
                return;
            }

            StgLevelEditorModel source;
            try
            {
                source = StgLevelTableIO.LoadFromTables(picked);
            }
            catch (System.Exception e)
            {
                EditorUtility.DisplayDialog("导入失败", e.Message, "确定");
                return;
            }

            int added = 0, skipped = 0;
            var target = m_Context.Model;

            if (importWaveTemplates.value)
                MergeById(source.enemyWaveTemplates, target.enemyWaveTemplates, t => t.templateId, ref added, ref skipped);
            if (importBossConfigs.value)
                MergeById(source.bossConfigs, target.bossConfigs, b => b.bossId, ref added, ref skipped);
            if (importTrapConfigs.value)
                MergeById(source.trapConfigs, target.trapConfigs, t => t.trapId, ref added, ref skipped);
            if (importItemConfigs.value)
                MergeById(source.itemConfigs, target.itemConfigs, i => i.itemId, ref added, ref skipped);
            if (importDropTables.value)
                MergeById(source.globalDropTables, target.globalDropTables, d => d.dropTableId, ref added, ref skipped);
            if (importSpawnAreas.value)
                MergeById(source.spawnAreaConfigs, target.spawnAreaConfigs, s => s.spawnAreaId, ref added, ref skipped);

            resultLabel.text = $"导入完成：新增 {added} 条，跳过 {skipped} 条（ID 已存在）。";
            if (added > 0)
            {
                m_Context.MarkDirty();
                m_Context.NotifyCrossReferencesChanged();
                m_OnModelReloaded?.Invoke();
            }
        })
        { text = "选择配表关卡并导入..." };
        box.Add(importButton);

        return box;
    }

    // 按 ID 合并：source 中 ID 在 target 里不存在的条目追加进 target，已存在的跳过（不覆盖当前正在编辑的数据）
    static void MergeById<T>(List<T> source, List<T> target, System.Func<T, string> idGetter, ref int added, ref int skipped)
    {
        var existingIds = new System.Collections.Generic.HashSet<string>();
        foreach (var item in target) existingIds.Add(idGetter(item));

        foreach (var item in source)
        {
            string id = idGetter(item);
            if (string.IsNullOrEmpty(id) || existingIds.Contains(id))
            {
                skipped++;
                continue;
            }
            target.Add(item);
            existingIds.Add(id);
            added++;
        }
    }

    // ---------- 批量替换 ----------

    VisualElement BuildBatchReplaceSection()
    {
        var box = StgUiUtil.SectionBox("批量替换（字符串级）");

        var hint = StgUiUtil.HintLabel("对关卡内所有预制件路径类字段做字符串替换，用于批量更换美术资源。仅替换完全匹配 oldValue 的字段值。");
        box.Add(hint);

        var oldValueField = new TextField("旧路径 (oldValue)");
        var newValueField = new TextField("新路径 (newValue)");
        box.Add(oldValueField);
        box.Add(newValueField);

        var resultLabel = StgUiUtil.HintLabel("");
        box.Add(resultLabel);

        var replaceButton = new Button(() =>
        {
            string oldValue = oldValueField.value;
            string newValue = newValueField.value;
            if (string.IsNullOrEmpty(oldValue))
            {
                resultLabel.text = "旧路径不能为空。";
                return;
            }

            int count = 0;
            var m = m_Context.Model;

            foreach (var l in m.backgroundLayers)
            {
                // tileSpritePaths 是 List<string>，string 不可变，只能按索引写回
                for (int i = 0; i < l.tileSpritePaths.Count; i++)
                {
                    if (l.tileSpritePaths[i] == oldValue)
                    {
                        l.tileSpritePaths[i] = newValue;
                        count++;
                    }
                }
                foreach (var r in l.scatterRules) count += ReplaceField(ref r.prefabPath, oldValue, newValue);
            }
            foreach (var i in m.itemConfigs) count += ReplaceField(ref i.prefabPath, oldValue, newValue);
            foreach (var t in m.enemyWaveTemplates) count += ReplaceField(ref t.enemyType, oldValue, newValue);
            foreach (var b in m.bossConfigs) count += ReplaceField(ref b.prefabPath, oldValue, newValue);
            foreach (var t in m.trapConfigs) count += ReplaceField(ref t.prefabPath, oldValue, newValue);

            resultLabel.text = $"替换完成：共修改 {count} 处字段。";
            if (count > 0)
            {
                m_Context.MarkDirty();
                m_OnModelReloaded?.Invoke();
            }
        })
        { text = "执行替换" };
        box.Add(replaceButton);

        return box;
    }

    static int ReplaceField(ref string field, string oldValue, string newValue)
    {
        if (field == oldValue)
        {
            field = newValue;
            return 1;
        }
        return 0;
    }

    bool ConfirmDiscardUnsaved()
    {
        if (!m_Context.IsDirty && !m_Context.IsPreviewDirty) return true;
        return EditorUtility.DisplayDialog("未保存的修改", "当前关卡有未保存的修改，确定要丢弃吗？", "丢弃", "取消");
    }

    void OnOpenTable()
    {
        if (!ConfirmDiscardUnsaved()) return;
        int picked = StgTableLevelPickerWindow.Pick();
        if (picked <= 0) return;
        try
        {
            m_Context.LoadFromTables(picked);
            m_OnModelReloaded?.Invoke();
            RefreshStatus();
        }
        catch (System.Exception e)
        {
            string detail = e.Message;
            if (e.InnerException != null) detail += "\n" + e.InnerException.Message;
            Debug.LogError("#STG# 打开配表关异常 " + e);
            EditorUtility.DisplayDialog("打开配表关失败", detail, "确定");
        }
    }

    void OnNewTable()
    {
        if (!ConfirmDiscardUnsaved()) return;
        if (!StgNewTableLevelWindow.TryCreate(out int newId, out int cloneFrom)) return;
        try
        {
            m_Context.CreateTableLevel(newId, cloneFrom);
            m_OnModelReloaded?.Invoke();
            RefreshStatus();
            EditorUtility.DisplayDialog("已新增配表关卡",
                "已写入 xlsx：关卡 id=" + newId + (cloneFrom > 0 ? "（复制自 #" + cloneFrom + "）" : "（空白关）")
                + "\n真机仍读 LuaDatatable，导表后才会进游戏。",
                "确定");
        }
        catch (System.Exception e)
        {
            EditorUtility.DisplayDialog("新增配表关失败", e.Message, "确定");
        }
    }

    void OnSave()
    {
        if (m_Context.IsTableSource)
        {
            SaveTable();
            return;
        }
        if (string.IsNullOrEmpty(m_Context.CurrentFilePath))
        {
            EditorUtility.DisplayDialog("保存", "当前关卡尚未关联 JSON 文件，请使用「另存为...」建立文件。", "确定");
            return;
        }
        if (!ConfirmSaveAfterValidation()) return;
        SaveCurrentFile(m_Context.CurrentFilePath);
        RefreshStatus();
    }

    void OnSaveAs()
    {
        if (m_Context.IsTableSource)
        {
            EditorUtility.DisplayDialog("另存为", "配表关没有 JSON 另存：请使用「保存」直接写回 xlsx。", "确定");
            return;
        }
        if (!ConfirmSaveAfterValidation()) return;

        string defaultName = string.IsNullOrEmpty(m_Context.Model.levelId) ? "level_new" : m_Context.Model.levelId;
        string path = EditorUtility.SaveFilePanel("另存为关卡 JSON", Application.dataPath, defaultName, "json");
        if (string.IsNullOrEmpty(path)) return;

        SaveCurrentFile(path);
        RefreshStatus();
    }

    // 写回配表；返回是否成功，取消/失败时调用方不应继续后续动作
    bool SaveTable(string successMessage = null)
    {
        if (!ConfirmSaveAfterValidation()) return false;
        try
        {
            var result = m_Context.SaveToTables();
            if (!result.Ok)
            {
                EditorUtility.DisplayDialog("保存配表失败", result.Message, "确定");
                return false;
            }
            EditorUtility.DisplayDialog("已写回配表", string.IsNullOrEmpty(successMessage) ? result.Message : successMessage, "确定");
            RefreshStatus();
            return true;
        }
        catch (System.Exception e)
        {
            string detail = e.Message;
            if (e.InnerException != null) detail += "\n" + e.InnerException.Message;
            Debug.LogError("#STG# 保存配表异常 " + e);
            EditorUtility.DisplayDialog("保存配表失败", detail, "确定");
            return false;
        }
    }

    void OnSaveAndRefreshRuntime()
    {
        if (m_Context.IsTableSource)
        {
            SaveTable("已写回 xlsx；真机读取 LuaDatatable，导表后才会生效。");
            return;
        }
        if (string.IsNullOrEmpty(m_Context.CurrentFilePath))
        {
            OnSaveAs();
            return;
        }
        if (!ConfirmSaveAfterValidation()) return;
        SaveCurrentFile(m_Context.CurrentFilePath);
        RefreshStatus();
        EditorUtility.DisplayDialog(
            "运行时配置已刷新",
            m_Context.IsRuntimeResourceFile
                ? "已保存并刷新 Resources/DataTables 下的 JSON。进入战斗时会清除关卡缓存并重新读取。"
                : "文件已保存，但当前路径不在 Assets/Resources/DataTables 下；运行时不会通过 Resources.Load 读取它。",
            "确定");
    }

    void OnSaveAndPreview()
    {
        if (m_Context.IsTableSource)
        {
            if (!SaveTable()) return;
            m_OnPreviewCurrentLevel?.Invoke();
            return;
        }
        if (string.IsNullOrEmpty(m_Context.CurrentFilePath))
        {
            EditorUtility.DisplayDialog("无法预览", "请先打开一个关卡 JSON，或使用“另存为...”建立文件。", "确定");
            return;
        }
        if (!ConfirmSaveAfterValidation()) return;

        SaveCurrentFile(m_Context.CurrentFilePath);
        RefreshStatus();
        m_OnPreviewCurrentLevel?.Invoke();
    }

    void OnSaveAndRuntimeVerify()
    {
        if (m_Context.IsTableSource)
        {
            EditorUtility.DisplayDialog(
                "无法实战验证",
                "配表关暂不支持直接实战验证：保存只写回 xlsx，真机读取 LuaDatatable；请先导表（或生成运行时 JSON）后再验证。",
                "确定");
            return;
        }
        if (string.IsNullOrEmpty(m_Context.CurrentFilePath))
        {
            EditorUtility.DisplayDialog("无法验证", "请先打开一个关卡 JSON，或使用“另存为...”建立文件。", "确定");
            return;
        }
        // 实战验证不能忽略错误，否则会把不完整覆盖误报为验证完成。
        var errors = ValidationPanel.RunValidation(m_Context.Model).FindAll(i => i.Severity == ValidationPanel.Severity.Error);
        if (errors.Count > 0)
        {
            EditorUtility.DisplayDialog("无法实战验证", $"发现 {errors.Count} 个错误，请先在⑧校验与统计中修复。", "确定");
            return;
        }
        SaveCurrentFile(m_Context.CurrentFilePath);
        RefreshStatus();
        m_OnRuntimeVerifyCurrentLevel?.Invoke();
    }

    void SaveCurrentFile(string path)
    {
        m_Context.SaveToFile(path);
        AssetDatabase.Refresh(ImportAssetOptions.ForceUpdate);
    }

    // 保存前自动校验（详见关卡编辑器设计文档 5.2 节）：存在错误级别问题时弹窗提示，可选择强制忽略继续保存
    bool ConfirmSaveAfterValidation()
    {
        var issues = ValidationPanel.RunValidation(m_Context.Model);
        int errorCount = 0;
        foreach (var issue in issues)
        {
            if (issue.Severity == ValidationPanel.Severity.Error) errorCount++;
        }
        if (errorCount == 0) return true;

        return EditorUtility.DisplayDialog(
            "保存前校验发现问题",
            $"发现 {errorCount} 个错误级别的问题（详情见⑧校验与统计面板），继续保存可能导致运行时解析出错。是否仍然保存？",
            "仍然保存", "取消");
    }

    void RefreshStatus()
    {
        if (m_Context.IsTableSource)
        {
            m_PathLabel.text = $"当前：xlsx / table:{m_Context.TableLevelId}";

            if (m_Context.IsDirty)
            {
                m_DirtyLabel.text = "有未保存的关卡改动。小怪 / Boss / 机关请到各自页签点「保存本表」。";
                m_DirtyLabel.style.color = new Color(0.9f, 0.6f, 0.1f);
            }
            else if (m_Context.IsPreviewDirty)
            {
                m_DirtyLabel.text = "仅预览改动（秒数/背景/滚屏），保存不会写入配表";
                m_DirtyLabel.style.color = new Color(0.7f, 0.7f, 0.3f);
            }
            else
            {
                m_DirtyLabel.text = "已保存";
                m_DirtyLabel.style.color = new Color(0.5f, 0.8f, 0.5f);
            }
            return;
        }

        bool hasFile = !string.IsNullOrEmpty(m_Context.CurrentFilePath);
        m_PathLabel.text = hasFile
            ? $"当前文件：{m_Context.CurrentFilePath}"
            : "当前未关联文件（新关卡）";

        string suffix = hasFile
            ? (m_Context.IsRuntimeResourceFile ? " · 运行时路径有效" : " · 非运行时 Resources 路径")
            : "";
        m_DirtyLabel.text = (m_Context.IsDirty ? "有未保存的修改" : "已保存") + suffix;
        m_DirtyLabel.style.color = m_Context.IsDirty ? new Color(0.9f, 0.6f, 0.1f) : new Color(0.5f, 0.8f, 0.5f);
    }

    public void Rebuild()
    {
        RefreshStatus();
    }
}
