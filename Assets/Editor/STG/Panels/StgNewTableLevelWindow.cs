using System.Collections.Generic;
using UnityEditor;
using UnityEngine;

// 新增配表关卡：往 aps_pve_level_old.xlsx 追加一行，并写 lw_monster_born。
public class StgNewTableLevelWindow : EditorWindow
{
    int m_NewId;
    int m_CloneFrom;
    List<(int id, string name)> m_Levels;
    Vector2 m_Scroll;
    string m_Filter = "";
    bool m_Confirmed;

    public static bool TryCreate(out int newLevelId, out int cloneFromLevelId)
    {
        newLevelId = 0;
        cloneFromLevelId = 0;
        var window = CreateInstance<StgNewTableLevelWindow>();
        window.titleContent = new GUIContent("新增配表关卡");
        window.minSize = new Vector2(380, 420);
        try
        {
            window.m_Levels = StgLevelTableIO.ListMainLevels();
            window.m_NewId = StgLevelTableIO.SuggestNextLevelId();
        }
        catch (System.Exception e)
        {
            EditorUtility.DisplayDialog("读配表失败", e.Message, "确定");
            return false;
        }
        window.ShowModal();
        if (!window.m_Confirmed) return false;
        newLevelId = window.m_NewId;
        cloneFromLevelId = window.m_CloneFrom;
        return true;
    }

    void OnGUI()
    {
        EditorGUILayout.HelpBox("会在 Assets/Resources/STG/Levels/aps_pve_level_old.xlsx 追加一行（play_type=1000），并在 lw_monster_born.xlsx 补出生点。真机仍读 LuaDatatable，需导表后才会进游戏。", MessageType.Info);

        m_NewId = EditorGUILayout.IntField("新关卡 id", m_NewId);
        EditorGUILayout.LabelField("复制来源（可选）", m_CloneFrom <= 0 ? "空白关（一只默认怪）" : "#" + m_CloneFrom);

        if (GUILayout.Button("不复制，空白关"))
            m_CloneFrom = 0;

        m_Filter = EditorGUILayout.TextField("搜索复制来源 id", m_Filter);
        m_Scroll = EditorGUILayout.BeginScrollView(m_Scroll);
        if (m_Levels != null)
        {
            foreach (var row in m_Levels)
            {
                if (!string.IsNullOrEmpty(m_Filter) && !row.id.ToString().Contains(m_Filter))
                    continue;
                string mark = m_CloneFrom == row.id ? "  ← 已选" : "";
                if (GUILayout.Button("#" + row.id + "  name=" + row.name + mark, EditorStyles.miniButton))
                    m_CloneFrom = row.id;
            }
        }
        EditorGUILayout.EndScrollView();

        using (new EditorGUILayout.HorizontalScope())
        {
            if (GUILayout.Button("创建"))
            {
                if (m_NewId <= 0)
                {
                    EditorUtility.DisplayDialog("新增失败", "关卡 id 必须为正整数。", "确定");
                    return;
                }
                m_Confirmed = true;
                Close();
                return;
            }
            if (GUILayout.Button("取消"))
            {
                m_Confirmed = false;
                Close();
            }
        }
    }
}
