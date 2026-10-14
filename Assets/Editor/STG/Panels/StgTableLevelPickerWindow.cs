using System.Collections.Generic;
using UnityEditor;
using UnityEngine;

// 简易关卡选择：主线 play_type=1000，返回选中 id，取消返回 0
public class StgTableLevelPickerWindow : EditorWindow
{
    Vector2 m_Scroll;
    string m_Filter = "";
    int m_Picked;
    List<(int id, string name)> m_Levels;

    public static int Pick()
    {
        var window = CreateInstance<StgTableLevelPickerWindow>();
        window.titleContent = new GUIContent("打开配表关卡");
        window.minSize = new Vector2(360, 480);
        try
        {
            window.m_Levels = StgLevelTableIO.ListMainLevels();
        }
        catch (System.Exception e)
        {
            EditorUtility.DisplayDialog("读配表失败", e.Message, "确定");
            return 0;
        }
        window.ShowModal();
        return window.m_Picked;
    }

    void OnGUI()
    {
        EditorGUILayout.LabelField("主线 play_type=1000", EditorStyles.miniLabel);
        m_Filter = EditorGUILayout.TextField("搜索 id", m_Filter);
        m_Scroll = EditorGUILayout.BeginScrollView(m_Scroll);
        if (m_Levels != null)
        {
            foreach (var row in m_Levels)
            {
                if (!string.IsNullOrEmpty(m_Filter) && !row.id.ToString().Contains(m_Filter))
                    continue;
                string label = "#" + row.id + "  name=" + row.name;
                if (GUILayout.Button(label, EditorStyles.miniButton))
                {
                    m_Picked = row.id;
                    Close();
                    return;
                }
            }
        }
        EditorGUILayout.EndScrollView();
        if (GUILayout.Button("取消"))
        {
            m_Picked = 0;
            Close();
        }
    }
}
