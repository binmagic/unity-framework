/**
 * [INPUT]: 依赖 UnityEditor 的 EditorPrefs、UnityEngine.Networking,依赖 ProviderConfig 与 VisionProviders
 * [OUTPUT]: 对外提供 ModelKind、ModelSettings 与菜单 Tools/UI/模型设置
 * [POS]: UIRecognize 的模型配置,聊天与生图分开存放;测试按钮按协议拉模型列表验证配置
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using UnityEditor;
using UnityEngine;
using UnityEngine.Networking;

/// <summary>
/// 模型用途。聊天用于识图对话,生图单独保存,互不覆盖。
/// </summary>
public enum ModelKind
{
    Chat = 0,
    Image = 1,
}

/// <summary>
/// 按用途读写 endpoint、model、API Key。值只在本机 EditorPrefs,不进工程。
/// </summary>
public static class ModelSettings
{
    const string ChatEndpoint = "UIRecognize.Chat.Endpoint";
    const string ChatModel = "UIRecognize.Chat.Model";
    const string ChatKey = "UIRecognize.Chat.ApiKey";
    const string ChatProtocol = "UIRecognize.Chat.Protocol";
    const string ImageEndpoint = "UIRecognize.Image.Endpoint";
    const string ImageModel = "UIRecognize.Image.Model";
    const string ImageKey = "UIRecognize.Image.ApiKey";
    const string ImageProtocol = "UIRecognize.Image.Protocol";

    public static ProviderConfig Load(ModelKind kind)
    {
        if (kind == ModelKind.Image)
        {
            return Read(ImageProtocol, ImageEndpoint, ImageModel, ImageKey, ModelProtocol.OpenAI);
        }

        return Read(ChatProtocol, ChatEndpoint, ChatModel, ChatKey, ModelProtocol.Anthropic);
    }

    public static void Save(ModelKind kind, ProviderConfig config)
    {
        if (kind == ModelKind.Image)
        {
            Write(ImageProtocol, ImageEndpoint, ImageModel, ImageKey, config);
            return;
        }

        Write(ChatProtocol, ChatEndpoint, ChatModel, ChatKey, config);
    }

    public static bool IsReady(ModelKind kind)
    {
        var config = Load(kind);
        return !string.IsNullOrEmpty(config.Endpoint)
            && !string.IsNullOrEmpty(config.Model)
            && !string.IsNullOrEmpty(config.ApiKey);
    }

    static ProviderConfig Read(string protocolKey, string endpointKey, string modelKey, string keyKey, ModelProtocol fallback)
    {
        var protocol = (ModelProtocol)EditorPrefs.GetInt(protocolKey, (int)fallback);
        return new ProviderConfig
        {
            Protocol = protocol,
            Endpoint = EditorPrefs.GetString(endpointKey, VisionProviders.DefaultEndpoint(protocol)),
            Model = EditorPrefs.GetString(modelKey, VisionProviders.DefaultModel(protocol)),
            ApiKey = EditorPrefs.GetString(keyKey, string.Empty),
        };
    }

    static void Write(string protocolKey, string endpointKey, string modelKey, string keyKey, ProviderConfig config)
    {
        EditorPrefs.SetInt(protocolKey, (int)config.Protocol);
        EditorPrefs.SetString(endpointKey, config.Endpoint ?? string.Empty);
        EditorPrefs.SetString(modelKey, config.Model ?? string.Empty);
        EditorPrefs.SetString(keyKey, config.ApiKey ?? string.Empty);
    }
}

/// <summary>
/// 聊天与生图的模型配置窗口。
/// </summary>
public sealed class ModelSettingsWindow : EditorWindow
{
    int tab;
    string ruleDraft = string.Empty;
    bool promptPreviewOpen;
    Vector2 ruleScroll;
    ModelKind kind = ModelKind.Chat;
    ProviderConfig chat = new ProviderConfig();
    ProviderConfig image = new ProviderConfig();
    string testResult = string.Empty;
    bool testing;
    ProviderConfig testConfig;
    bool testFellBack;

    [MenuItem("Tools/UI/模型设置")]
    public static void Open()
    {
        var window = GetWindow<ModelSettingsWindow>("模型设置");
        window.minSize = new Vector2(420f, 180f);
        window.LoadDraft();
    }

    void OnEnable()
    {
        LoadDraft();
    }

    void OnDisable()
    {
        EditorHttpPump.Abort();
        testing = false;
    }

    void OnGUI()
    {
        var nextTab = GUILayout.Toolbar(tab, new[] { "聊天", "生图", "识图规则" });
        if (nextTab != tab)
        {
            tab = nextTab;
            testResult = string.Empty;
            GUI.FocusControl(null);
        }

        if (tab == 2)
        {
            DrawRules();
            return;
        }

        var next = tab == 1 ? ModelKind.Image : ModelKind.Chat;
        if (next != kind)
        {
            kind = next;
        }

        var draft = kind == ModelKind.Image ? image : chat;
        EditorGUILayout.Space(6f);
        var protocol = (ModelProtocol)EditorGUILayout.EnumPopup("协议", draft.Protocol);
        if (protocol != draft.Protocol)
        {
            var wasDefaultEndpoint = draft.Endpoint == VisionProviders.DefaultEndpoint(draft.Protocol);
            var wasDefaultModel = draft.Model == VisionProviders.DefaultModel(draft.Protocol);
            draft.Protocol = protocol;
            if (wasDefaultEndpoint)
            {
                draft.Endpoint = VisionProviders.DefaultEndpoint(protocol);
            }

            if (wasDefaultModel)
            {
                draft.Model = VisionProviders.DefaultModel(protocol);
            }
        }

        draft.Endpoint = EditorGUILayout.TextField("Endpoint", draft.Endpoint);
        draft.Model = EditorGUILayout.TextField("Model", draft.Model);
        draft.ApiKey = EditorGUILayout.TextField("API Key", draft.ApiKey);
        EditorGUILayout.LabelField(" ", "长度 " + (draft.ApiKey ?? string.Empty).Length
            + (HasStrayChars(draft.ApiKey) ? "，含空格或换行，请清理" : string.Empty));
        EditorGUILayout.LabelField("请求地址", RequestHint(draft));
        EditorHttpPump.LogEnabled = EditorGUILayout.Toggle("打印请求日志", EditorHttpPump.LogEnabled);
        EditorGUILayout.HelpBox(kind == ModelKind.Chat
            ? "识图使用这一套。需要能看图的对话模型。"
            : "生图单独保存,当前识图不会使用这一套。", MessageType.Info);
        using (new EditorGUILayout.HorizontalScope())
        {
            if (GUILayout.Button("保存"))
            {
                draft.ApiKey = (draft.ApiKey ?? string.Empty).Trim();
                draft.Endpoint = (draft.Endpoint ?? string.Empty).Trim();
                draft.Model = (draft.Model ?? string.Empty).Trim();
                ModelSettings.Save(kind, draft);
                ShowNotification(new GUIContent("已保存"));
            }

            using (new EditorGUI.DisabledScope(testing))
            {
                if (GUILayout.Button(testing ? "测试中..." : "测试"))
                {
                    RunTest(draft);
                }
            }
        }

        if (!string.IsNullOrEmpty(testResult))
        {
            EditorGUILayout.LabelField("测试结果", testResult);
        }
    }

    void RunTest(ProviderConfig draft)
    {
        draft.ApiKey = (draft.ApiKey ?? string.Empty).Trim();
        if (string.IsNullOrEmpty(draft.Endpoint) || string.IsNullOrEmpty(draft.ApiKey))
        {
            testResult = "请先填写 Endpoint 与 API Key";
            return;
        }

        testing = true;
        testResult = "正在请求模型列表...";
        testConfig = draft;
        testFellBack = false;
        EditorHttpPump.Send(VisionProviders.ModelsRequest(draft), OnTested);
    }

    void OnTested(UnityWebRequest web)
    {
        var retry = false;
        try
        {
            var code = web.responseCode;
            if (web.result == UnityWebRequest.Result.Success)
            {
                var count = VisionProviders.CountModels(web.downloadHandler.text);
                testResult = "HTTP " + code + "，返回 " + count + " 个模型"
                    + (testFellBack ? "（经 /v1/models）" : string.Empty);
                testing = false;
            }
            else if (code == 404 && !testFellBack && testConfig != null && testConfig.Protocol == ModelProtocol.Gemini)
            {
                // Gemini 官方的 /v1beta/models 在中转网关上常常不存在,回退到 /v1/models 再试一次。
                // 这里只置标记:EditorHttpPump.Send 开头会 Abort 当前请求,
                // 必须等 finally 里的 Dispose 走完才能重发。
                // 注意 try 块内不要 return,否则方法直接结束,下面的 if (retry) 不可达。
                testFellBack = true;
                retry = true;
                testResult = "/v1beta/models 不存在，正在改用 /v1/models...";
            }
            else if (code == 401 || code == 403)
            {
                testing = false;
                testResult = "HTTP " + code + "，鉴权失败。检查 API Key，或协议与该服务不符";
            }
            else if (code == 404)
            {
                testing = false;
                testResult = "HTTP 404，地址不存在。检查 Endpoint 与协议是否匹配";
            }
            else
            {
                testing = false;
                testResult = "HTTP " + code + " " + web.error;
            }
        }
        finally
        {
            web.Dispose();
            Repaint();
        }

        if (retry)
        {
            EditorHttpPump.Send(VisionProviders.ModelsFallbackRequest(testConfig), OnTested);
        }
    }

    void DrawRules()
    {
        EditorGUILayout.HelpBox(
            "识图 prompt 的规则段。类型清单由组件目录自动生成,不在这里填,避免两处漂移。",
            MessageType.Info);
        if (string.IsNullOrEmpty(ruleDraft))
        {
            ruleDraft = RecognizePromptSettings.Rules;
        }

        ruleScroll = EditorGUILayout.BeginScrollView(ruleScroll, GUILayout.Height(200f));
        ruleDraft = EditorGUILayout.TextArea(ruleDraft, GUILayout.ExpandHeight(true));
        EditorGUILayout.EndScrollView();

        using (new EditorGUILayout.HorizontalScope())
        {
            if (GUILayout.Button("保存规则"))
            {
                RecognizePromptSettings.Rules = ruleDraft;
                ShowNotification(new GUIContent("已保存"));
            }

            if (GUILayout.Button("恢复默认"))
            {
                RecognizePromptSettings.Reset();
                ruleDraft = RecognizePromptSettings.DefaultRules;
                GUI.FocusControl(null);
            }
        }

        promptPreviewOpen = EditorGUILayout.Foldout(promptPreviewOpen, "预览完整 prompt");
        if (!promptPreviewOpen)
        {
            return;
        }

        // 预览用草稿拼,不写 EditorPrefs:中途异常不会把已保存的规则弄坏。
        var catalog = UIRecognizeCatalogFactory.EnsureDefaultAsset();
        var full = RecognizeUiPromptBuilder.BuildWith(ruleDraft, catalog);
        EditorGUILayout.SelectableLabel(full, EditorStyles.textArea, GUILayout.Height(240f));
    }

    void LoadDraft()
    {
        chat = ModelSettings.Load(ModelKind.Chat);
        image = ModelSettings.Load(ModelKind.Image);
        ruleDraft = RecognizePromptSettings.Rules;
    }

    /// <summary>
    /// 粘贴 Key 时常把空格、制表或换行一起带进来,长度对不上就是这个原因。
    /// </summary>
    static bool HasStrayChars(string key)
    {
        if (string.IsNullOrEmpty(key))
        {
            return false;
        }

        foreach (var ch in key)
        {
            if (char.IsWhiteSpace(ch) || ch == '"' || ch == '\'')
            {
                return true;
            }
        }

        return false;
    }

    static string RequestHint(ProviderConfig config)
    {
        var endpoint = (config.Endpoint ?? string.Empty).TrimEnd('/');
        switch (config.Protocol)
        {
            case ModelProtocol.OpenAI:
            case ModelProtocol.DeepSeek:
                return endpoint + "/v1/chat/completions   Bearer";
            case ModelProtocol.Gemini:
                return endpoint + "/v1beta/models/" + config.Model + ":generateContent   x-goog-api-key";
            default:
                return endpoint + "/v1/messages   x-api-key";
        }
    }
}
