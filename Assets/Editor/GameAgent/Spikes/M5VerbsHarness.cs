/**
 * [INPUT]: 依赖 UnityEditor(EditorApplication/SessionState/EditorPrefs/EditorSceneManager)、GameAgentPump、
 *          GameAgentSession、GameAgentJson、GameAgentLua、GameAgentProtocol(GameAgentFault)、
 *          GameAgentObserve(相机/屏幕点)、UnityEngine(RectTransform/Screen)
 * [OUTPUT]: 对外提供 M5VerbsHarness：batchmode 起桥 → 等 DemoMain → 打开 DemoAgentFixture 并等它就绪 →
 *          把夹具缩放到实际屏幕内 → 等外部 Node 客户端跑 input/set/drag 验收 → 校验结果 → 写 verdict 并退出
 * [POS]: M5 整体验收的自动化执行器（计划 T5 验收）。菜单 Tools/Game Agent/Spikes/Run M5 Verbs Harness
 *        或 batchmode -executeMethod M5VerbsHarness.RunBatch
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 注意：
 *   - batchmode 入口不要加 -quit；状态放 SessionState，跨域重载（进/出 Play）后仍能续跑。
 *   - 会临时改 EditorPrefs 的 GameAgent.Enabled，结束时无论成败都还原。
 *   - 产物一律落 Logs/game-agent/（Temp 会被 Unity 清空）。
 *   - 客户端与 harness 之间用文件通道：ready / lua 请求-应答 / pause-resume 请求-应答 / node 结果。
 *     这些通道只为验收服务，不进桥协议。
 *
 * 为什么要缩放夹具：batchmode + -nographics 下分辨率固定 640x480 且改不掉（技术实现 §0.20），
 * 夹具按 750x1624 竖屏设计，直接摆上去下半部分全在屏幕外——drag 靠射线起点，屏幕外必然打不到。
 * 这里在验收运行时把窗口根节点等比缩到屏幕内（不改资产），与 M3 用 TestSetRectSize 让遮罩露出可点区域同一思路。
 */

using System;
using System.IO;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;
using UnityEngine.SceneManagement;

/// <summary>M5 动词能力的端到端验收执行器。</summary>
public static class M5VerbsHarness
{
    private const string LogDirectory = "Logs/game-agent";
    private const string ReadyFileName = "m5-verbs-ready.json";
    private const string NodeResultFileName = "m5-verbs-node.json";
    private const string VerdictFileName = "m5-verbs-verdict.json";
    private const string LuaRequestFileName = "m5-verbs-lua.json";
    private const string LuaAckFileName = "m5-verbs-lua.ack.json";
    private const string PauseRequestFileName = "m5-verbs-pause.request";
    private const string PauseAckFileName = "m5-verbs-pause.ack";
    private const string ResumeRequestFileName = "m5-verbs-resume.request";
    private const string ResumeAckFileName = "m5-verbs-resume.ack";

    private const string KeyActive = "GameAgent.M5.Active";
    private const string KeyStep = "GameAgent.M5.Step";
    private const string KeyStepTicks = "GameAgent.M5.StepTicks";
    private const string KeyOriginalEnabled = "GameAgent.M5.OriginalEnabled";
    private const string KeyOriginalVerbose = "GameAgent.M5.OriginalVerbose";
    private const string KeyFailures = "GameAgent.M5.Failures";
    private const string KeySceneAttempts = "GameAgent.M5.SceneAttempts";
    private const string KeyKnownIssues = "GameAgent.M5.KnownIssues";

    private const int StepEnterPlay = 1;
    private const int StepWaitBridge = 2;
    private const int StepWaitDemoMain = 3;
    private const int StepOpenFixture = 4;
    private const int StepWaitFixture = 5;
    private const int StepWaitClient = 6;
    private const int StepExitPlay = 7;
    private const int StepWaitExited = 8;
    private const int StepDone = 9;

    private const double BridgeTimeoutSeconds = 240;
    private const double DemoMainTimeoutSeconds = 300;
    private const double FixtureTimeoutSeconds = 120;
    private const double ClientTimeoutSeconds = 420;
    private const double ExitPlayTimeoutSeconds = 180;

    private const string DemoMainWindow = "DemoMain";
    private const string FixtureWindow = "DemoAgentFixture";

    /// <summary>游戏启动场景。batchmode 起 Unity 时没有打开任何场景，必须先切到它，Lua 虚拟机才会被拉起。</summary>
    private const string LauncherScenePath = "Assets/launcher.unity";

    private static string lastProbeFault;

    [MenuItem("Tools/Game Agent/Spikes/Run M5 Verbs Harness")]
    public static void RunMenu()
    {
        if (SessionState.GetBool(KeyActive, false))
        {
            GameAgentLog.Warn("M5 验收已在运行");
            return;
        }

        Directory.CreateDirectory(Path.Combine(GameAgentSession.ProjectRoot, LogDirectory));
        CleanupControlFiles();

        SessionState.SetBool(KeyOriginalVerbose, GameAgentLog.Verbose);
        GameAgentLog.Verbose = true;

        SessionState.SetBool(KeyOriginalEnabled, EditorPrefs.GetBool("GameAgent.Enabled", false));
        SessionState.SetString(KeyFailures, string.Empty);
        SessionState.SetString(KeyKnownIssues, string.Empty);
        SessionState.SetInt(KeySceneAttempts, 0);
        SessionState.SetBool(KeyActive, true);
        SetStep(StepEnterPlay);

        EditorApplication.update -= Tick;
        EditorApplication.update += Tick;

        GameAgentLog.Info("M5 验收开始");
    }

    /// <summary>域重载（进/出 Play）会清掉静态字段与 update 订阅，这里按 SessionState 重新挂上。</summary>
    [InitializeOnLoadMethod]
    private static void OnDomainReload()
    {
        if (!SessionState.GetBool(KeyActive, false))
        {
            return;
        }

        EditorApplication.update -= Tick;
        EditorApplication.update += Tick;
        GameAgentLog.Info("M5 验收：域重载后重新挂载 update（step=" + SessionState.GetInt(KeyStep, 0) + "）");
    }

    /// <summary>batchmode 入口。调用方不要加 -quit。</summary>
    public static void RunBatch()
    {
        RunMenu();
    }

    private static void Tick()
    {
        if (!SessionState.GetBool(KeyActive, false))
        {
            EditorApplication.update -= Tick;
            return;
        }

        int step = SessionState.GetInt(KeyStep, 0);

        switch (step)
        {
            case StepEnterPlay:
                if (!EnsureLauncherScene())
                {
                    break;
                }

                EditorPrefs.SetBool("GameAgent.Enabled", true);
                EditorApplication.EnterPlaymode();
                SetStep(StepWaitBridge);
                break;

            case StepWaitBridge:
                if (GameAgentPump.IsRunning && File.Exists(GameAgentSession.SessionPath))
                {
                    GameAgentLog.Info("桥已就绪，端口 " + GameAgentPump.Port + "，等待 DemoMain");
                    SetStep(StepWaitDemoMain);
                }
                else if (Expired(StepWaitBridge, BridgeTimeoutSeconds))
                {
                    Fail("等待桥就绪超时（Enabled=" + GameAgentPump.Enabled +
                         " playing=" + EditorApplication.isPlaying + "）");
                    SetStep(StepExitPlay);
                }

                break;

            case StepWaitDemoMain:
                if (IsWindowReady(DemoMainWindow))
                {
                    GameAgentLog.Info("DemoMain 已就绪，打开夹具窗口");
                    SetStep(StepOpenFixture);
                }
                else if (Expired(StepWaitDemoMain, DemoMainTimeoutSeconds))
                {
                    Fail("等待 DemoMain 就绪超时");
                    SetStep(StepExitPlay);
                }

                break;

            case StepOpenFixture:
            {
                string json;
                GameAgentFault fault;
                if (GameAgentLua.TryCall("GameAgent.TestOpenWindow", new object[] { FixtureWindow }, out json, out fault))
                {
                    SetStep(StepWaitFixture);
                }
                else if (Expired(StepOpenFixture, 30))
                {
                    Fail("打开夹具窗口失败: " + (fault == null ? "?" : fault.Code + " " + fault.Message));
                    SetStep(StepExitPlay);
                }

                break;
            }

            case StepWaitFixture:
                if (IsWindowReady(FixtureWindow))
                {
                    FitFixtureToScreen();
                    WriteReadyMarker();
                    GameAgentLog.Info("夹具窗口已就绪，等待 Node 客户端跑 input/set/drag 验收");
                    SetStep(StepWaitClient);
                }
                else if (Expired(StepWaitFixture, FixtureTimeoutSeconds))
                {
                    Fail("等待夹具窗口就绪超时（预制体或 Lua 路径对不上时窗口会永远卡在 Loading）");
                    SetStep(StepExitPlay);
                }

                break;

            case StepWaitClient:
                ServiceControlChannel();

                if (File.Exists(NodeResultPath))
                {
                    ReadNodeResult();
                    SetStep(StepExitPlay);
                }
                else if (Expired(StepWaitClient, ClientTimeoutSeconds))
                {
                    Fail("等待 Node 客户端结果超时");
                    SetStep(StepExitPlay);
                }

                break;

            case StepExitPlay:
                if (EditorApplication.isPaused)
                {
                    EditorApplication.isPaused = false;
                }

                if (EditorApplication.isPlaying)
                {
                    EditorApplication.ExitPlaymode();
                }

                SetStep(StepWaitExited);
                break;

            case StepWaitExited:
                if (!EditorApplication.isPlaying)
                {
                    Check(!GameAgentPump.IsRunning, "退出播放态后桥已停");
                    Check(!File.Exists(GameAgentSession.SessionPath), "退出播放态后 session.json 已清理");
                    Finish();
                }
                else if (Expired(StepWaitExited, ExitPlayTimeoutSeconds))
                {
                    Fail("退出播放态超时");
                    Finish();
                }

                break;
        }
    }

    // ------------------------------------------------------------------
    // 夹具缩放
    // ------------------------------------------------------------------

    /// <summary>
    /// 把夹具的行容器等比缩到实际屏幕内。batchmode 固定 640x480（技术实现 §0.20），
    /// 而框架会把窗口根节点铺满屏幕、按设计高度往下排的行会整段掉到屏幕外——
    /// drag 靠射线起点，屏幕外必然打不到。缩放的是行容器（FixtureContent），只改运行时 transform，不碰资产。
    /// </summary>
    private static void FitFixtureToScreen()
    {
        RectTransform content = FindFixtureContent();
        if (content == null)
        {
            Fail("找不到夹具行容器 " + M5FixtureBuilder.ContentNodeName);
            return;
        }

        Camera camera = GameAgentObserve.ResolveUiCamera();
        Vector3[] corners = new Vector3[4];
        content.GetWorldCorners(corners);

        Vector2 min = RectTransformUtility.WorldToScreenPoint(camera, corners[0]);
        Vector2 max = RectTransformUtility.WorldToScreenPoint(camera, corners[2]);

        float width = max.x - min.x;
        float height = max.y - min.y;
        if (width <= 0f || height <= 0f)
        {
            Fail("夹具行容器拿不到几何（width=" + width + ", height=" + height + "）");
            return;
        }

        float factor = Mathf.Min(Screen.width * 0.98f / width, Screen.height * 0.98f / height);
        if (factor >= 1f)
        {
            GameAgentLog.Info("夹具无需缩放（屏幕 " + Screen.width + "x" + Screen.height + "）");
            return;
        }

        content.localScale = content.localScale * factor;
        GameAgentLog.Info("夹具行容器已缩放到屏幕内：factor=" + factor.ToString("F3") +
                          "（屏幕 " + Screen.width + "x" + Screen.height + "）");
    }

    private static RectTransform FindFixtureContent()
    {
        RectTransform root = FindRectByName(FixtureWindow);
        if (root == null)
        {
            return null;
        }

        for (int i = 0; i < root.childCount; i++)
        {
            Transform child = root.GetChild(i);
            if (child != null && child.name == M5FixtureBuilder.ContentNodeName)
            {
                return child as RectTransform;
            }
        }

        return null;
    }

    private static RectTransform FindRectByName(string name)
    {
        RectTransform[] all = UnityEngine.Object.FindObjectsOfType<RectTransform>(true);
        for (int i = 0; i < all.Length; i++)
        {
            if (all[i] != null && all[i].name == name)
            {
                return all[i];
            }
        }

        return null;
    }

    // ------------------------------------------------------------------
    // 客户端控制通道（仅验收用）
    // ------------------------------------------------------------------

    private static void ServiceControlChannel()
    {
        string luaRequestPath = Path.Combine(DirectoryPath, LuaRequestFileName);
        if (File.Exists(luaRequestPath))
        {
            string raw;
            try
            {
                raw = File.ReadAllText(luaRequestPath, System.Text.Encoding.UTF8);
                File.Delete(luaRequestPath);
            }
            catch (Exception e)
            {
                GameAgentLog.Warn("读 Lua 请求失败: " + e.Message);
                raw = null;
            }

            if (!string.IsNullOrEmpty(raw))
            {
                HandleLuaRequest(raw);
            }
        }

        if (File.Exists(Path.Combine(DirectoryPath, PauseRequestFileName)))
        {
            TryDelete(Path.Combine(DirectoryPath, PauseRequestFileName));
            EditorApplication.isPaused = true;
            WriteText(Path.Combine(DirectoryPath, PauseAckFileName), DateTime.UtcNow.ToString("o"));
            GameAgentLog.Info("验收通道：Editor 已暂停");
        }

        if (File.Exists(Path.Combine(DirectoryPath, ResumeRequestFileName)))
        {
            TryDelete(Path.Combine(DirectoryPath, ResumeRequestFileName));
            EditorApplication.isPaused = false;
            WriteText(Path.Combine(DirectoryPath, ResumeAckFileName), DateTime.UtcNow.ToString("o"));
            GameAgentLog.Info("验收通道：Editor 已恢复");
        }
    }

    private static void HandleLuaRequest(string raw)
    {
        GameAgentJson request;
        string error;
        if (!GameAgentJson.TryParse(raw, out request, out error) || request == null || !request.IsObject)
        {
            WriteLuaAck("?", false, null, "Lua 请求不是合法 JSON: " + error);
            return;
        }

        string id = request["id"] != null ? request["id"].AsString("?") : "?";
        string path = request["path"] != null ? request["path"].AsString(null) : null;
        if (string.IsNullOrEmpty(path))
        {
            WriteLuaAck(id, false, null, "缺少 path");
            return;
        }

        object[] args = BuildArgs(request["args"]);
        string json;
        GameAgentFault fault;
        bool ok = GameAgentLua.TryCall(path, args, out json, out fault);

        WriteLuaAck(id, ok, json, fault == null ? null : fault.Code + ": " + fault.Message);
    }

    private static object[] BuildArgs(GameAgentJson args)
    {
        if (args == null || !args.IsArray || args.Count == 0)
        {
            return new object[0];
        }

        object[] result = new object[args.Count];
        for (int i = 0; i < args.Count; i++)
        {
            GameAgentJson value = args[i];
            if (value == null || value.IsNull)
            {
                result[i] = null;
            }
            else if (value.IsString)
            {
                result[i] = value.AsString(null);
            }
            else if (value.IsBoolean)
            {
                result[i] = value.AsBool(false);
            }
            else if (value.IsNumber)
            {
                double d = value.AsDouble(0);
                result[i] = Math.Abs(d - Math.Round(d)) < 1e-9 ? (object)(long)Math.Round(d) : d;
            }
            else
            {
                result[i] = value.ToJson();
            }
        }

        return result;
    }

    private static void WriteLuaAck(string id, bool ok, string json, string error)
    {
        GameAgentJson ack = GameAgentJson.NewObject();
        ack.Set("id", id);
        ack.Set("ok", ok);
        ack.Set("json", string.IsNullOrEmpty(json) ? GameAgentJson.Null() : GameAgentJson.From(json));
        ack.Set("error", string.IsNullOrEmpty(error) ? GameAgentJson.Null() : GameAgentJson.From(error));

        WriteText(Path.Combine(DirectoryPath, LuaAckFileName), ack.ToJson());
    }

    private static void CleanupControlFiles()
    {
        string[] names =
        {
            ReadyFileName, NodeResultFileName, VerdictFileName,
            LuaRequestFileName, LuaAckFileName,
            PauseRequestFileName, PauseAckFileName,
            ResumeRequestFileName, ResumeAckFileName
        };

        for (int i = 0; i < names.Length; i++)
        {
            TryDelete(Path.Combine(DirectoryPath, names[i]));
        }
    }

    private static void TryDelete(string path)
    {
        try
        {
            if (File.Exists(path))
            {
                File.Delete(path);
            }
        }
        catch (Exception)
        {
            // 清理失败不影响验收
        }
    }

    private static void WriteText(string path, string content)
    {
        try
        {
            File.WriteAllText(path, content, new System.Text.UTF8Encoding(false));
        }
        catch (Exception e)
        {
            GameAgentLog.Warn("写文件失败 " + path + ": " + e.Message);
        }
    }

    // ------------------------------------------------------------------
    // Node 结果
    // ------------------------------------------------------------------

    private static void ReadNodeResult()
    {
        string json;
        try
        {
            json = File.ReadAllText(NodeResultPath, System.Text.Encoding.UTF8);
        }
        catch (Exception e)
        {
            Fail("读 Node 结果失败: " + e.Message);
            return;
        }

        GameAgentJson result;
        string error;
        if (!GameAgentJson.TryParse(json, out result, out error) || result == null)
        {
            Fail("Node 结果不是合法 JSON: " + error);
            return;
        }

        Check(Flag(result, "hello"), "hello 往返");
        Check(Flag(result, "fixtureReady"), "夹具窗口 observe 能列出 input/toggle/slider/select/scroll 各类控件");

        Check(Flag(result, "inputWrites"), "input 写入并回读一致");
        Check(Flag(result, "inputCallbackFired"), "input 触发了 onValueChanged（Echo 计数）");
        Check(Flag(result, "inputSubmit"), "submit 触发 onEndEdit（Echo 计数）");
        Check(Flag(result, "inputTruncates"), "超 characterLimit 截断并在回执 hint 说明");
        Check(Flag(result, "inputPasswordDenied"), "密码框写入回 POLICY_DENIED");
        Check(Flag(result, "inputMissingText"), "input 缺 text 且未 clear 回 INVALID_ARGS");
        Check(Flag(result, "inputWrongKind"), "对非输入框执行 input 回 INVALID_ARGS");
        Check(Flag(result, "inputClear"), "clear 清空输入框");
        Check(Flag(result, "inputDryRun"), "dryRun 只校验不写入");

        Check(Flag(result, "setToggleOn"), "set(toggle) 写入并回读一致");
        Check(Flag(result, "setToggleNoop"), "值未变时补发回调并标 noop");
        Check(Flag(result, "setSlider"), "set(slider) 写入并回读一致");
        Check(Flag(result, "setSliderOutOfRange"), "滑条越界回 INVALID_ARGS");
        Check(Flag(result, "setSelectByIndex"), "set(select) 按 index 选中");
        Check(Flag(result, "setSelectByValue"), "set(select) 按选项文本选中");
        Check(Flag(result, "setSelectBadIndex"), "下拉 index 越界回 INVALID_ARGS");
        Check(Flag(result, "setKindMismatch"), "set kind 与控件不符回 INVALID_ARGS");
        Check(Flag(result, "setMissingKind"), "set 缺 kind 回 INVALID_ARGS");

        Check(Flag(result, "dragScroll"), "drag 滚动列表（mode=scroll，位置真的变了）");
        Check(Flag(result, "dragGesture"), "drag 手势型（mode=gesture，滑条值真的变了）");
        Check(Flag(result, "dragMissingEndpoint"), "drag 缺端点回 INVALID_ARGS");
        Check(Flag(result, "dragUnsupportedTarget"), "起点不支持拖拽回 INVALID_ARGS");
        Check(Flag(result, "dragAbortPaused"), "拖拽中途 Editor 暂停 → GAME_PAUSED 且带完成比例");
        Check(Flag(result, "dragAbortWindowClosed"), "拖拽中途窗口关闭 → GAME_ERROR 且带完成比例");

        Check(Flag(result, "pausedRejected"), "Editor 暂停时字段类动作回 GAME_PAUSED");
        Check(Flag(result, "readOnlyWhilePaused"), "暂停时只读 observe 仍可用");
        Check(Flag(result, "unknownVerb"), "桥不认识的 verb 回 UNSUPPORTED");

        GameAgentJson errorNode = result["error"];
        string nodeError = errorNode == null ? null : errorNode.AsString(null);
        if (!string.IsNullOrEmpty(nodeError))
        {
            Fail("Node 侧报错: " + nodeError);
        }

        GameAgentJson known = result["knownIssues"];
        if (known != null && known.IsArray)
        {
            for (int i = 0; i < known.Count; i++)
            {
                string text = known[i].AsString(null);
                if (!string.IsNullOrEmpty(text))
                {
                    AddKnownIssue(text);
                }
            }
        }
    }

    // ------------------------------------------------------------------
    // Lua 就绪探测
    // ------------------------------------------------------------------

    private static bool IsWindowReady(string windowName)
    {
        string json;
        GameAgentFault fault;
        if (!GameAgentLua.TryCall("GameAgent.Observe",
                new object[] { "window", "{\"window\":\"" + windowName + "\"}" }, out json, out fault))
        {
            LogProbeFaultOnce(fault == null
                ? "TryCall 返回 false（无 fault）"
                : fault.Code + ": " + fault.Message + (string.IsNullOrEmpty(fault.Hint) ? "" : " | " + fault.Hint));
            return false;
        }

        GameAgentJson envelope;
        string error;
        if (!GameAgentJson.TryParse(json, out envelope, out error) || envelope == null)
        {
            LogProbeFaultOnce("provider 返回的不是合法 JSON: " + error);
            return false;
        }

        if (envelope["ok"] == null || !envelope["ok"].AsBool(false))
        {
            LogProbeFaultOnce("provider 回 ok=false: " + json);
            return false;
        }

        GameAgentJson data = envelope["data"];
        if (data == null || !data.IsObject)
        {
            LogProbeFaultOnce("provider 回 ok=true 但 data 不是对象");
            return false;
        }

        return data["_windowReady"] != null && data["_windowReady"].AsBool(false);
    }

    private static void LogProbeFaultOnce(string message)
    {
        if (message == lastProbeFault)
        {
            return;
        }

        lastProbeFault = message;
        GameAgentLog.Warn("就绪探测失败: " + message);
    }

    // ------------------------------------------------------------------
    // 收尾
    // ------------------------------------------------------------------

    private static void Finish()
    {
        SetStep(StepDone);

        string raw = SessionState.GetString(KeyFailures, string.Empty);
        string[] messages = string.IsNullOrEmpty(raw)
            ? new string[0]
            : raw.Split('\n');

        bool pass = messages.Length == 0;

        GameAgentJson verdict = GameAgentJson.NewObject();
        verdict.Set("pass", pass);
        verdict.Set("failures", messages.Length);

        GameAgentJson list = GameAgentJson.NewArray();
        for (int i = 0; i < messages.Length; i++)
        {
            list.Add(messages[i]);
        }

        verdict.Set("messages", list);

        string rawKnown = SessionState.GetString(KeyKnownIssues, string.Empty);
        string[] known = string.IsNullOrEmpty(rawKnown) ? new string[0] : rawKnown.Split('\n');
        GameAgentJson knownList = GameAgentJson.NewArray();
        for (int i = 0; i < known.Length; i++)
        {
            if (!string.IsNullOrEmpty(known[i]))
            {
                knownList.Add(known[i]);
            }
        }

        verdict.Set("knownIssues", knownList);
        verdict.Set("finishedAtUtc", DateTime.UtcNow.ToString("o"));

        try
        {
            File.WriteAllText(VerdictPath, verdict.ToJson(), new System.Text.UTF8Encoding(false));
        }
        catch (Exception e)
        {
            GameAgentLog.Error("写 verdict 失败: " + e.Message);
        }

        EditorPrefs.SetBool("GameAgent.Enabled", SessionState.GetBool(KeyOriginalEnabled, false));
        GameAgentLog.Verbose = SessionState.GetBool(KeyOriginalVerbose, false);
        SessionState.SetBool(KeyActive, false);
        EditorApplication.update -= Tick;

        GameAgentLog.Info("M5 验收结束: " + (pass ? "PASS" : "FAIL（" + messages.Length + " 项）"));

        // 交互式运行时绝不退出用户的编辑器；只有 batchmode 才用退出码报告结果。
        if (Application.isBatchMode)
        {
            EditorApplication.Exit(pass ? 0 : 1);
        }
    }

    // ------------------------------------------------------------------
    // 辅助
    // ------------------------------------------------------------------

    private static string DirectoryPath
    {
        get { return Path.Combine(GameAgentSession.ProjectRoot, LogDirectory); }
    }

    private static string NodeResultPath
    {
        get { return Path.Combine(DirectoryPath, NodeResultFileName); }
    }

    private static string VerdictPath
    {
        get { return Path.Combine(DirectoryPath, VerdictFileName); }
    }

    private static bool EnsureLauncherScene()
    {
        Scene active = EditorSceneManager.GetActiveScene();
        if (active.path == LauncherScenePath)
        {
            return true;
        }

        if (!File.Exists(Path.Combine(GameAgentSession.ProjectRoot, LauncherScenePath)))
        {
            Fail("找不到启动场景 " + LauncherScenePath);
            SetStep(StepExitPlay);
            return false;
        }

        if (!Application.isBatchMode && active.isDirty &&
            !EditorSceneManager.SaveCurrentModifiedScenesIfUserWantsTo())
        {
            Fail("当前场景有未保存改动，已取消切到 " + LauncherScenePath);
            SetStep(StepExitPlay);
            return false;
        }

        GameAgentLog.Info("切换到启动场景 " + LauncherScenePath + "（原场景 " +
                          (string.IsNullOrEmpty(active.path) ? "<未保存>" : active.path) + "）");
        EditorSceneManager.OpenScene(LauncherScenePath, OpenSceneMode.Single);

        int attempts = SessionState.GetInt(KeySceneAttempts, 0) + 1;
        SessionState.SetInt(KeySceneAttempts, attempts);
        if (attempts > 3)
        {
            Fail("切到 " + LauncherScenePath + " 后活动场景仍是 " + active.path);
            SetStep(StepExitPlay);
        }

        return false;
    }

    private static void WriteReadyMarker()
    {
        GameAgentJson marker = GameAgentJson.NewObject();
        marker.Set("port", GameAgentPump.Port);
        marker.Set("sessionId", GameAgentPump.SessionId);
        marker.Set("sessionPath", GameAgentSession.SessionPath);
        marker.Set("readyAtUtc", DateTime.UtcNow.ToString("o"));
        marker.Set("screenWidth", Screen.width);
        marker.Set("screenHeight", Screen.height);
        marker.Set("window", FixtureWindow);

        WriteText(Path.Combine(DirectoryPath, ReadyFileName), marker.ToJson());
    }

    private static bool Flag(GameAgentJson result, string key)
    {
        GameAgentJson value = result[key];
        return value != null && value.AsBool(false);
    }

    private static void Check(bool condition, string label)
    {
        if (condition)
        {
            GameAgentLog.Info("PASS " + label);
            return;
        }

        Fail(label);
    }

    private static void Fail(string message)
    {
        GameAgentLog.Error("FAIL " + message);

        string raw = SessionState.GetString(KeyFailures, string.Empty);
        SessionState.SetString(KeyFailures, string.IsNullOrEmpty(raw) ? message : raw + "\n" + message);
    }

    private static void AddKnownIssue(string message)
    {
        string raw = SessionState.GetString(KeyKnownIssues, string.Empty);
        SessionState.SetString(KeyKnownIssues, string.IsNullOrEmpty(raw) ? message : raw + "\n" + message);
    }

    private static void SetStep(int step)
    {
        SessionState.SetInt(KeyStep, step);
        SessionState.SetString(KeyStepTicks, DateTime.UtcNow.Ticks.ToString());
    }

    private static bool Expired(int step, double timeoutSeconds)
    {
        string raw = SessionState.GetString(KeyStepTicks, null);
        long ticks;
        if (string.IsNullOrEmpty(raw) || !long.TryParse(raw, out ticks))
        {
            SetStep(step);
            return false;
        }

        return (DateTime.UtcNow - new DateTime(ticks, DateTimeKind.Utc)).TotalSeconds > timeoutSeconds;
    }
}
