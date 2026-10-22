using System.Collections.Generic;
using UnityEditor;
using UnityEngine;

// 从 stg_level_backgroup.xlsx 挑一行，拷进当前关作为新层
public class StgBackgroundLayerPickerWindow : EditorWindow
{
    Vector2 m_Scroll;
    string m_Filter = "";
    StgBackgroundLayer m_Picked;
    List<StgLevelTableIO.BackgroundLayerCatalogEntry> m_Rows;

    public static StgBackgroundLayer Pick()
    {
        var window = CreateInstance<StgBackgroundLayerPickerWindow>();
        window.titleContent = new GUIContent("选择视差层");
        window.minSize = new Vector2(520, 480);
        try
        {
            window.m_Rows = StgLevelTableIO.ListAllBackgroundLayers();
        }
        catch (System.Exception e)
        {
            EditorUtility.DisplayDialog("读背景表失败", e.Message, "确定");
            return null;
        }
        window.ShowModal();
        return window.m_Picked;
    }

    void OnGUI()
    {
        EditorGUILayout.LabelField("stg_level_backgroup.xlsx 全部层", EditorStyles.miniLabel);
        m_Filter = EditorGUILayout.TextField("搜索", m_Filter);
        m_Scroll = EditorGUILayout.BeginScrollView(m_Scroll);
        if (m_Rows != null)
        {
            if (m_Rows.Count == 0)
                EditorGUILayout.HelpBox("背景表是空的。", MessageType.Info);
            foreach (var row in m_Rows)
            {
                if (!Matches(row, m_Filter)) continue;
                if (GUILayout.Button(LabelOf(row), EditorStyles.miniButton, GUILayout.Height(22)))
                {
                    m_Picked = row.Layer != null ? row.Layer.Clone() : null;
                    Close();
                    return;
                }
            }
        }
        EditorGUILayout.EndScrollView();
        if (GUILayout.Button("取消"))
        {
            m_Picked = null;
            Close();
        }
    }

    static bool Matches(StgLevelTableIO.BackgroundLayerCatalogEntry row, string filter)
    {
        if (string.IsNullOrEmpty(filter)) return true;
        if (row.RowId.ToString().Contains(filter)) return true;
        if (row.BackgroundId.ToString().Contains(filter)) return true;
        var layer = row.Layer;
        if (layer == null) return false;
        if (!string.IsNullOrEmpty(layer.layerId) && layer.layerId.IndexOf(filter, System.StringComparison.OrdinalIgnoreCase) >= 0)
            return true;
        if (!string.IsNullOrEmpty(layer.layerName) && layer.layerName.IndexOf(filter, System.StringComparison.OrdinalIgnoreCase) >= 0)
            return true;
        return false;
    }

    static string LabelOf(StgLevelTableIO.BackgroundLayerCatalogEntry row)
    {
        var layer = row.Layer;
        if (layer == null)
            return "#" + row.RowId + "  bg=" + row.BackgroundId;
        string typeLabel = layer.layerType == "player" ? "玩家" : "视差";
        string scatterMark = layer.enableScatterSpawn ? "+散布" : "";
        int tileCount = layer.tileSpritePaths != null ? layer.tileSpritePaths.Count : 0;
        int ruleCount = layer.scatterRules != null ? layer.scatterRules.Count : 0;
        string name = string.IsNullOrEmpty(layer.layerName) ? layer.layerId : layer.layerName;
        return "#" + row.RowId
            + "  bg=" + row.BackgroundId
            + "  " + name
            + "  [" + typeLabel + scatterMark + "]"
            + "  speed=" + layer.speedCoefficient
            + "  tiles=" + tileCount
            + "  rules=" + ruleCount;
    }
}
