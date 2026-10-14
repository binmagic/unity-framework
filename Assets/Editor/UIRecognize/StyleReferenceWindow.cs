/**
 * [INPUT]: 依赖 StyleSnapshot、StyleImageRequest、StyleImageResponse,依赖 ModelSettings 的生图配置
 * [OUTPUT]: 对外提供 StyleReferenceWindow.Open
 * [POS]: 风格参考生图窗口,自持一个请求,不走 EditorHttpPump;结果可另存,也可写回识图窗口并清空其标注
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using System.IO;
using UnityEditor;
using UnityEngine;
using UnityEngine.Networking;

/// <summary>
/// 用布局原图、一张风格参考图和组件清单,生成一张布局不变的新图。
/// </summary>
public sealed class StyleReferenceWindow : EditorWindow
{
    StyleSnapshot snapshot;
    Texture2D layout;
    Texture2D style;
    Texture2D preview;
    byte[] stylePng;
    byte[] png;
    string note = string.Empty;
    string status = "选择一张风格参考图。";
    bool busy;
    Vector2 listScroll;
    UnityWebRequest request;

    public static void Open(StyleSnapshot snapshot)
    {
        var window = GetWindow<StyleReferenceWindow>("风格参考生图");
        window.minSize = new Vector2(720f, 640f);
        window.Load(snapshot);
        window.Focus();
    }

    void Load(StyleSnapshot value)
    {
        Cancel();
        DestroyTexture(ref layout);
        snapshot = value;
        layout = LoadTexture(value == null ? null : value.imagePng);
        status = "选择一张风格参考图。";
        Repaint();
    }

    void OnDisable()
    {
        Cancel();
        DestroyTexture(ref layout);
        DestroyTexture(ref style);
        DestroyTexture(ref preview);
    }

    void OnGUI()
    {
        DrawToolbar();
        DrawImages();
        DrawNodes();
        note = EditorGUILayout.TextField("补充说明", note);
        EditorGUILayout.HelpBox(status, MessageType.None);
        DrawResult();
    }

    void DrawToolbar()
    {
        using (new EditorGUILayout.HorizontalScope())
        {
            if (GUILayout.Button("生图配置", GUILayout.Width(80f)))
            {
                ModelSettingsWindow.Open();
            }

            GUILayout.FlexibleSpace();
            var canGenerate = !busy && stylePng != null && snapshot != null && snapshot.nodes.Count > 0;
            using (new EditorGUI.DisabledScope(!canGenerate))
            {
                if (GUILayout.Button(busy ? "生成中..." : "生成", GUILayout.Width(80f)))
                {
                    Generate();
                }
            }
        }
    }

    void DrawImages()
    {
        using (new EditorGUILayout.HorizontalScope())
        {
            DrawPane("布局原图（只读）", layout, false);
            DrawPane("风格参考图", style, true);
        }
    }

    void DrawPane(string title, Texture2D texture, bool acceptDrop)
    {
        using (new EditorGUILayout.VerticalScope(GUILayout.Height(220f)))
        {
            EditorGUILayout.LabelField(title);
            var area = GUILayoutUtility.GetRect(10f, 160f, GUILayout.ExpandWidth(true));
            GUI.Box(area, GUIContent.none);
            if (texture == null)
            {
                GUI.Label(area, acceptDrop ? "拖入或点「选择参考图」" : "无原图", Centered());
            }
            else
            {
                GUI.DrawTexture(Fit(area, texture.width, texture.height), texture, ScaleMode.ScaleToFit);
            }

            if (acceptDrop)
            {
                HandleDrop(area);
                using (new EditorGUILayout.HorizontalScope())
                {
                    if (GUILayout.Button("选择参考图"))
                    {
                        PickStyle();
                    }

                    using (new EditorGUI.DisabledScope(stylePng == null))
                    {
                        if (GUILayout.Button("清除", GUILayout.Width(60f)))
                        {
                            ClearStyle();
                        }
                    }
                }
            }
        }
    }

    void DrawNodes()
    {
        EditorGUILayout.LabelField("将使用的组件");
        listScroll = EditorGUILayout.BeginScrollView(listScroll, GUILayout.Height(140f));
        var nodes = snapshot == null ? null : snapshot.nodes;
        if (nodes == null || nodes.Count == 0)
        {
            EditorGUILayout.LabelField("没有可生成的组件");
        }
        else
        {
            for (var i = 0; i < nodes.Count; i++)
            {
                var node = nodes[i];
                var text = string.IsNullOrEmpty(node.text) ? "（无文案）" : node.text;
                EditorGUILayout.LabelField(node.name + "    " + node.displayNameZh + "    " + text
                    + "    " + node.x + "," + node.y + "," + node.w + "," + node.h);
            }
        }

        EditorGUILayout.EndScrollView();
    }

    void DrawResult()
    {
        using (new EditorGUILayout.HorizontalScope())
        {
            EditorGUILayout.LabelField("结果预览");
            using (new EditorGUI.DisabledScope(png == null))
            {
                if (GUILayout.Button("写回识别界面", GUILayout.Width(110f)))
                {
                    WriteBack();
                }

                if (GUILayout.Button("保存为 PNG", GUILayout.Width(100f)))
                {
                    SavePng();
                }
            }
        }

        if (preview != null)
        {
            var area = GUILayoutUtility.GetRect(10f, 200f, GUILayout.ExpandWidth(true));
            GUI.DrawTexture(Fit(area, preview.width, preview.height), preview, ScaleMode.ScaleToFit);
        }
    }

    void Generate()
    {
        UnityWebRequest next;
        string error;
        if (!StyleImageRequest.TryBuild(ModelSettings.Load(ModelKind.Image), snapshot, stylePng, note,
            out next, out error))
        {
            status = error;
            return;
        }

        Cancel();
        request = next;
        busy = true;
        status = "生成中...";
        request.SendWebRequest();
        EditorApplication.update += Tick;
        AssemblyReloadEvents.beforeAssemblyReload += Cancel;
        EditorApplication.playModeStateChanged += OnPlayMode;
    }

    void Tick()
    {
        if (request == null)
        {
            EditorApplication.update -= Tick;
            return;
        }

        if (!request.isDone)
        {
            return;
        }

        var done = request;
        request = null;
        busy = false;
        Unhook();
        Apply(done);
    }

    void Apply(UnityWebRequest web)
    {
        try
        {
            if (web.result != UnityWebRequest.Result.Success)
            {
                status = "生图失败: " + web.responseCode + " " + web.error;
                return;
            }

            byte[] next;
            var body = web.downloadHandler == null ? string.Empty : web.downloadHandler.text;
            if (!StyleImageResponse.TryReadPng(body, out next))
            {
                status = "响应里没有图片数据";
                return;
            }

            var texture = new Texture2D(2, 2);
            if (!texture.LoadImage(next))
            {
                DestroyImmediate(texture);
                status = "生图结果无法解析";
                return;
            }

            png = next;
            DestroyTexture(ref preview);
            preview = texture;
            status = "生成完成,可保存为 PNG。";
        }
        catch (Exception ex)
        {
            status = "生图结果无法解析: " + ex.Message;
        }
        finally
        {
            web.Dispose();
            Repaint();
        }
    }

    void Cancel()
    {
        Unhook();
        if (request != null)
        {
            if (!request.isDone)
            {
                request.Abort();
            }

            request.Dispose();
            request = null;
        }

        busy = false;
    }

    void Unhook()
    {
        EditorApplication.update -= Tick;
        AssemblyReloadEvents.beforeAssemblyReload -= Cancel;
        EditorApplication.playModeStateChanged -= OnPlayMode;
    }

    void OnPlayMode(PlayModeStateChange change)
    {
        if (change == PlayModeStateChange.ExitingEditMode)
        {
            Cancel();
        }
    }

    void PickStyle()
    {
        var path = EditorUtility.OpenFilePanel("选择风格参考图", "", "png,jpg,jpeg");
        if (string.IsNullOrEmpty(path))
        {
            return;
        }

        if (!IsImage(path))
        {
            status = "参考图只接受 png / jpg";
            return;
        }

        ApplyStyle(File.ReadAllBytes(path));
    }

    void HandleDrop(Rect area)
    {
        var current = Event.current;
        if (!area.Contains(current.mousePosition))
        {
            return;
        }

        if (current.type != EventType.DragUpdated && current.type != EventType.DragPerform)
        {
            return;
        }

        var texture = DragAndDrop.objectReferences.Length == 0
            ? null
            : DragAndDrop.objectReferences[0] as Texture2D;
        var path = texture == null ? string.Empty : AssetDatabase.GetAssetPath(texture);
        var accepted = texture != null && IsImage(path);
        DragAndDrop.visualMode = accepted ? DragAndDropVisualMode.Copy : DragAndDropVisualMode.Rejected;
        if (current.type == EventType.DragPerform && accepted)
        {
            DragAndDrop.AcceptDrag();
            ApplyStyle(File.ReadAllBytes(path));
        }
        else if (current.type == EventType.DragPerform)
        {
            status = "参考图只接受 png / jpg";
        }

        current.Use();
    }

    void ApplyStyle(byte[] bytes)
    {
        var texture = LoadTexture(bytes);
        if (texture == null)
        {
            status = "参考图无法读取";
            return;
        }

        DestroyTexture(ref style);
        style = texture;
        stylePng = bytes;
        status = "已选择风格参考图。";
    }

    void ClearStyle()
    {
        DestroyTexture(ref style);
        stylePng = null;
        status = "已清除风格参考图。";
    }

    void WriteBack()
    {
        var directory = snapshot == null ? "Assets" : snapshot.imageDirectory;
        if (!directory.StartsWith("Assets", StringComparison.Ordinal) || !Directory.Exists(directory))
        {
            status = "原图不在工程内，无法写回";
            return;
        }

        var assetPath = AssetDatabase.GenerateUniqueAssetPath(
            directory + "/" + (snapshot == null ? "image" : snapshot.imageName) + "_styled.png");
        File.WriteAllBytes(assetPath, png);
        AssetDatabase.ImportAsset(assetPath);
        var texture = AssetDatabase.LoadAssetAtPath<Texture2D>(assetPath);
        var recognize = EditorWindow.GetWindow<UIRecognizeWindow>("识图标注", false);
        recognize.ReplaceImage(texture);
        recognize.Focus();
        status = "已写回 " + assetPath + "，识别结果已清空。";
    }

    void SavePng()
    {
        var directory = snapshot == null ? "Assets" : snapshot.imageDirectory;
        if (!Directory.Exists(directory))
        {
            directory = Path.GetFullPath("Assets");
        }

        var name = (snapshot == null ? "image" : snapshot.imageName) + "_styled.png";
        var path = EditorUtility.SaveFilePanel("保存生成图", directory, name, "png");
        if (string.IsNullOrEmpty(path))
        {
            return;
        }

        File.WriteAllBytes(path, png);
        var project = ProjectPath(path);
        if (!string.IsNullOrEmpty(project))
        {
            AssetDatabase.ImportAsset(project);
        }

        status = "已保存 " + path;
    }

    static string ProjectPath(string absolute)
    {
        var assets = Path.GetFullPath("Assets");
        var full = Path.GetFullPath(absolute);
        if (!full.StartsWith(assets, StringComparison.Ordinal))
        {
            return string.Empty;
        }

        return "Assets" + full.Substring(assets.Length);
    }

    static bool IsImage(string path)
    {
        var extension = Path.GetExtension(path).ToLowerInvariant();
        return extension == ".png" || extension == ".jpg" || extension == ".jpeg";
    }

    static Texture2D LoadTexture(byte[] bytes)
    {
        if (bytes == null || bytes.Length == 0)
        {
            return null;
        }

        var texture = new Texture2D(2, 2);
        if (!texture.LoadImage(bytes))
        {
            DestroyImmediate(texture);
            return null;
        }

        return texture;
    }

    static void DestroyTexture(ref Texture2D texture)
    {
        if (texture != null)
        {
            DestroyImmediate(texture);
            texture = null;
        }
    }

    static Rect Fit(Rect area, int width, int height)
    {
        var scale = Mathf.Min(area.width / width, area.height / height);
        var size = new Vector2(width * scale, height * scale);
        var position = area.center - size / 2f;
        return new Rect(position, size);
    }

    static GUIStyle Centered()
    {
        var style = new GUIStyle(EditorStyles.label);
        style.alignment = TextAnchor.MiddleCenter;
        return style;
    }
}
