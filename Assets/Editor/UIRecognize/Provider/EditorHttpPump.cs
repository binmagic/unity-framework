/**
 * [INPUT]: 依赖 UnityEditor 的 EditorApplication/AssemblyReloadEvents,依赖 UnityEngine.Networking
 * [OUTPUT]: 对外提供 EditorHttpPump.Send 与 LogEnabled 开关,在编辑器 update 里等请求结束
 * [POS]: UIRecognize 的编辑器 HTTP 泵,域重载与进播放态时主动中止;所有模型请求都经由此处,日志在这里统一打印
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using System.Text;
using UnityEditor;
using UnityEngine;
using UnityEngine.Networking;

/// <summary>
/// 编辑器非播放态没有 MonoBehaviour 可挂协程,用 EditorApplication.update 泵送 UnityWebRequest。
/// </summary>
public static class EditorHttpPump
{
    const string LogPref = "UIRecognize.HttpLog";
    static readonly string[] AuthHeaders = { "authorization", "x-api-key", "x-goog-api-key", "anthropic-version", "content-type" };

    static UnityWebRequest current;
    static Action<UnityWebRequest> onDone;

    /// <summary>
    /// 是否把模型请求打印到 Console。密钥只显示首尾各 4 位。
    /// </summary>
    public static bool LogEnabled
    {
        get { return EditorPrefs.GetBool(LogPref, true); }
        set { EditorPrefs.SetBool(LogPref, value); }
    }

    public static void Send(UnityWebRequest request, Action<UnityWebRequest> callback)
    {
        Abort();
        current = request;
        onDone = callback;
        LogRequest(request);
        request.SendWebRequest();
        EditorApplication.update += Tick;
        AssemblyReloadEvents.beforeAssemblyReload += Abort;
        EditorApplication.playModeStateChanged += OnPlayMode;
    }

    static void LogRequest(UnityWebRequest request)
    {
        if (!LogEnabled)
        {
            return;
        }

        var text = new StringBuilder();
        text.Append("[UIRecognize] 请求 ").Append(request.method).Append(' ').Append(request.url);
        foreach (var name in AuthHeaders)
        {
            var value = request.GetRequestHeader(name);
            if (!string.IsNullOrEmpty(value))
            {
                text.Append('\n').Append(name).Append(": ").Append(Mask(name, value));
            }
        }

        var upload = request.uploadHandler;
        if (upload != null && upload.data != null)
        {
            text.Append("\n正文 ").Append(upload.data.Length).Append(" 字节");
        }

        Debug.Log(text.ToString());
    }

    static void LogResponse(UnityWebRequest request)
    {
        if (!LogEnabled)
        {
            return;
        }

        var body = request.downloadHandler == null ? string.Empty : request.downloadHandler.text ?? string.Empty;
        if (body.Length > 500)
        {
            body = body.Substring(0, 500) + "...";
        }

        var text = "[UIRecognize] 响应 HTTP " + request.responseCode + " " + request.result
            + (string.IsNullOrEmpty(request.error) ? string.Empty : "  " + request.error)
            + (string.IsNullOrEmpty(body) ? string.Empty : "\n" + body);
        if (request.result == UnityWebRequest.Result.Success)
        {
            Debug.Log(text);
        }
        else
        {
            Debug.LogError(text);
        }
    }

    /// <summary>
    /// 密钥只留首尾各 4 位,避免整串进 Console 与日志文件。
    /// </summary>
    static string Mask(string header, string value)
    {
        if (header == "anthropic-version" || header == "content-type")
        {
            return value;
        }

        var prefix = string.Empty;
        var secret = value;
        if (value.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase))
        {
            prefix = value.Substring(0, 7);
            secret = value.Substring(7);
        }

        if (secret.Length <= 8)
        {
            return prefix + "****（长度 " + secret.Length + "）";
        }

        return prefix + secret.Substring(0, 4) + "****" + secret.Substring(secret.Length - 4)
            + "（长度 " + secret.Length + "）";
    }

    public static void Abort()
    {
        EditorApplication.update -= Tick;
        AssemblyReloadEvents.beforeAssemblyReload -= Abort;
        EditorApplication.playModeStateChanged -= OnPlayMode;
        if (current != null && !current.isDone)
        {
            current.Abort();
        }

        current = null;
        onDone = null;
    }

    static void Tick()
    {
        if (current == null)
        {
            EditorApplication.update -= Tick;
            return;
        }

        if (!current.isDone)
        {
            return;
        }

        var done = current;
        var callback = onDone;
        current = null;
        onDone = null;
        EditorApplication.update -= Tick;
        LogResponse(done);
        if (callback != null)
        {
            callback(done);
        }
    }

    static void OnPlayMode(PlayModeStateChange change)
    {
        if (change == PlayModeStateChange.ExitingEditMode)
        {
            Abort();
        }
    }
}
