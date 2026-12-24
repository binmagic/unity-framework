/**
 * [INPUT]: 依赖 UnityEditor 的 EditorWindow,依赖 ModelSettings 的生图配置与 EditorHttpPump
 * [OUTPUT]: 对外提供菜单 Tools/UI/生图 打开的 ImageGenerateWindow
 * [POS]: UIRecognize 的生图入口,只读生图配置,不使用聊天配置,也不改标注树
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using System.IO;
using System.Text;
using UnityEditor;
using UnityEngine;
using UnityEngine.Networking;

/// <summary>
/// 用生图配置调用 OpenAI 兼容的 images/generations 接口,结果存成 png。
/// </summary>
public sealed class ImageGenerateWindow : EditorWindow
{
    string prompt = string.Empty;
    string status = "使用「模型设置」里的生图配置。";
    bool busy;
    Texture2D preview;
    byte[] png;

    [MenuItem("Tools/UI/生图")]
    public static void Open()
    {
        var window = GetWindow<ImageGenerateWindow>("生图");
        window.minSize = new Vector2(420f, 360f);
    }

    void OnDisable()
    {
        EditorHttpPump.Abort();
        busy = false;
    }

    void OnGUI()
    {
        if (GUILayout.Button("生图配置", GUILayout.Width(80f)))
        {
            ModelSettingsWindow.Open();
        }

        prompt = EditorGUILayout.TextArea(prompt, GUILayout.Height(80f));
        using (new EditorGUI.DisabledScope(busy || string.IsNullOrEmpty(prompt)))
        {
            if (GUILayout.Button(busy ? "生成中..." : "生成"))
            {
                Generate();
            }
        }

        EditorGUILayout.HelpBox(status, MessageType.None);
        if (preview != null)
        {
            GUILayout.Label(preview, GUILayout.Width(256f), GUILayout.Height(256f));
        }

        using (new EditorGUI.DisabledScope(png == null))
        {
            if (GUILayout.Button("保存为 PNG"))
            {
                SavePng();
            }
        }
    }

    void Generate()
    {
        if (!ModelSettings.IsReady(ModelKind.Image))
        {
            status = "请先在模型设置的「生图」页签保存配置";
            return;
        }

        var config = ModelSettings.Load(ModelKind.Image);
        var body = Encoding.UTF8.GetBytes("{\"model\":" + Quote(config.Model) + ",\"prompt\":" + Quote(prompt) + ",\"size\":\"1024x1024\"}");
        var endpoint = (config.Endpoint ?? string.Empty).TrimEnd('/');
        var web = new UnityWebRequest(endpoint + "/v1/images/generations", UnityWebRequest.kHttpVerbPOST);
        web.uploadHandler = new UploadHandlerRaw(body);
        web.downloadHandler = new DownloadHandlerBuffer();
        web.SetRequestHeader("content-type", "application/json");
        web.SetRequestHeader("authorization", "Bearer " + config.ApiKey);
        web.timeout = 120;
        busy = true;
        status = "正在生成...";
        EditorHttpPump.Send(web, OnGenerated);
    }

    void OnGenerated(UnityWebRequest web)
    {
        busy = false;
        try
        {
            if (web.result != UnityWebRequest.Result.Success)
            {
                status = "生图失败: " + web.responseCode + " " + web.error;
                return;
            }

            var encoded = ReadData(web.downloadHandler.text);
            if (string.IsNullOrEmpty(encoded))
            {
                status = "响应里没有图片数据";
                return;
            }

            png = Convert.FromBase64String(encoded);
            preview = new Texture2D(2, 2);
            preview.LoadImage(png);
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

    void SavePng()
    {
        var path = EditorUtility.SaveFilePanelInProject("保存生成图", "Generated", "png", "选择 png 位置");
        if (string.IsNullOrEmpty(path))
        {
            return;
        }

        File.WriteAllBytes(path, png);
        AssetDatabase.ImportAsset(path);
        status = "已保存 " + path;
    }

    static string ReadData(string json)
    {
        var marker = "\"b64_json\":";
        var start = (json ?? string.Empty).IndexOf(marker, StringComparison.Ordinal);
        if (start < 0)
        {
            return string.Empty;
        }

        start = json.IndexOf('"', start + marker.Length);
        var end = start < 0 ? -1 : json.IndexOf('"', start + 1);
        return start < 0 || end < 0 ? string.Empty : json.Substring(start + 1, end - start - 1);
    }

    static string Quote(string value)
    {
        var text = value ?? string.Empty;
        return "\"" + text.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\n", "\\n").Replace("\r", "\\r") + "\"";
    }
}
