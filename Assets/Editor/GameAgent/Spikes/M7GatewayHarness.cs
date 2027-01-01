/**
 * [INPUT]: 依赖 UnityEditor(EditorApplication/SessionState/EditorPrefs/EditorSceneManager)、GameAgentPump、
 *          GameAgentSession、GameAgentJson、GameAgentLua、GameAgentProtocol(GameAgentFault)、
 *          GameAgentObserve(相机/屏幕点)、M5FixtureBuilder(行容器名)、UnityEngine(RectTransform/Screen)
 * [OUTPUT]: 对外提供 M7GatewayHarness：batchmode 起桥 → 等 DemoMain → 等外部 Node 客户端用
 *          **MCP 网关**（stdio）跑完 13 工具验收 → 校验结果 → 写 verdict 并退出
 * [POS]: M7 整体验收的自动化执行器（计划 T7 验收）。菜单 Tools/Game Agent/Spikes/Run M7 Gateway Harness
 *        或 batchmode -executeMethod M7GatewayHarness.RunBatch
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 与 M5 / M6 执行器的差别：
 *   - 客户端不再是「直连桥的裸 WebSocket」，而是拉起 `Tools/game-mcp/dist/game-mcp.js` 走 stdio MCP，
 *     所以这里验的是「Agent 真正看到的那一层」：13 工具面、双通道输出、错误码、守则、策略闸与审计。
 *   - **不预先打开 M5 夹具**：先让客户端在 DemoMain 独占栈顶时跑完 observe / query / click / invoke，
 *     再由客户端通过控制通道请求「打开 DemoAgentFixture + 缩放到屏幕内」跑 input / set / drag。
 *     夹具一旦先开，DemoMain 就被遮住，click 会回 NODE_OCCLUDED。
 *
 * 注意：
 *   - batchmode 入口不要加 -quit；状态放 SessionState，跨域重载（进/出 Play）后仍能续跑。
 *   - 会临时改 EditorPrefs 的 GameAgent.Enabled，结束时无论成败都还原。
 *   - 产物一律落 Logs/game-agent/（Temp 会被 Unity 清空）。
 *   - 客户端与 harness 之间用文件通道：ready / 控制请求-应答（openFixture / closeFixture）/
 *     lua 请求-应答 / node 结果。这些通道只为验收服务，不进桥协议。
 */

using System;
using System.IO;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;
using UnityEngine.SceneManagement;

/// <summary>M7 网关（game-mcp）的端到端验收执行器。</summary>
public static class M7GatewayHarness
{
    private const string LogDirectory = "Logs/game-agent";
    private const string ReadyFileName = "m7-gateway-ready.json";
    private const string NodeResultFileName = "m7-gateway-node.json";
    private const string VerdictFileName = "m7-gateway-verdict.json";
    private const string ControlRequestFileName = "m7-gateway-control.json";
    private const string ControlAckFileName = "m7-gateway-control.ack.json";
    private const string LuaRequestFileName = "m7-gateway-lua.json";
    private const string LuaAckFileName = "m7-gateway-lua.ack.json";

    private const string KeyActive = "GameAgent.M7.Active";
    private const string KeyStep = "GameAgent.M7.Step";
    private const string KeyStepTicks = "GameAgent.M7.StepTicks";
    private const string KeyOriginalEnabled = "GameAgent.M7.OriginalEnabled";
    private const string KeyOriginalVerbose = "GameAgent.M7.OriginalVerbose";
    private const string KeyFailures = "GameAgent.M7.Failures";
    private const string KeySceneAttempts = "GameAgent.M7.SceneAttempts";
    private const string KeyKnownIssues = "GameAgent.M7.KnownIssues";

    // 控制通道子状态机（openFixture 要跨帧：开窗 → 等就绪 → 缩放）
    private const string KeyControlId = "GameAgent.M7.ControlId";
    private const string KeyControlOp = "GameAgent.M7.ControlOp";
    private const string KeyControlState = "GameAgent.M7.ControlState";
    private const string KeyControlTicks = "GameAgent.M7.ControlTicks";

    private const int ControlIdle = 0;
    private const int ControlOpening = 1;
    private const int ControlWaitingReady = 2;

    private const int StepEnterPlay = 1;
    private const int StepWaitBridge = 2;
    private const int StepWaitDemoMain = 3;
    private const int StepWaitClient = 4;
    private const int StepExitPlay = 5;
    private const int StepWaitExited = 6;
    private const int StepDone = 7;

    private const double BridgeTimeoutSeconds = 240;
    private const double DemoMainTimeoutSeconds = 300;

    /// <summary>客户端要跑两个网关实例 + doctor，留足时间。</summary>
    private const double ClientTimeoutSeconds = 900;

    private const double ExitPlayTimeoutSeconds = 180;
    private const double FixtureTimeoutSeconds = 120;

    private const string DemoMainWindow = "DemoMain";
    private const string FixtureWindow = "DemoAgentFixture";

    /// <summary>游戏启动场景。batchmode 起 Unity 时没有打开任何场景，必须先切到它，Lua 虚拟机才会被拉起。</summary>
    private const string LauncherScenePath = "Assets/launcher.unity";

    private static string lastProbeFault;

    [MenuItem("Tools/Game Agent/Spikes/Run M7 Gateway Harness")]
    public static void RunMenu()
    {
        if (SessionState.GetBool(KeyActive, false))
        {
            GameAgentLog.Warn("M7 验收已在运行");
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
        SessionState.SetInt(KeyControlState, ControlIdle);
        SessionState.SetBool(KeyActive, true);
        SetStep(StepEnterPlay);

        EditorApplication.update -= Tick;
        EditorApplication.update += Tick;

        GameAgentLog.Info("M7 验收开始");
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
        GameAgentLog.Info("M7 验收：域重载后重新挂载 update（step=" + SessionState.GetInt(KeyStep, 0) + "）");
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
                    WriteReadyMarker();
                    GameAgentLog.Info("DemoMain 已就绪，等待 Node 客户端用 MCP 网关跑验收");
                    SetStep(StepWaitClient);
                }
                else if (Expired(StepWaitDemoMain, DemoMainTimeoutSeconds))
                {
                    Fail("等待 DemoMain 就绪超时");
                    SetStep(StepExitPlay);
                }

                break;

            case StepWaitClient:
                ServiceLuaChannel();
                ServiceControlRequest();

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
    // 控制通道：openFixture / closeFixture（仅验收用）
    // ------------------------------------------------------------------

    /// <summary>读控制请求；同一时刻只处理一个，跨帧推进。</summary>
    private static void ServiceControlRequest()
    {
        int state = SessionState.GetInt(KeyControlState, ControlIdle);

        if (state == ControlIdle)
        {
            string requestPath = Path.Combine(DirectoryPath, ControlRequestFileName);
            if (!File.Exists(requestPath))
            {
                return;
            }

            string raw;
            try
            {
                raw = File.ReadAllText(requestPath, System.Text.Encoding.UTF8);
                File.Delete(requestPath);
            }
            catch (Exception e)
            {
                GameAgentLog.Warn("读控制请求失败: " + e.Message);
                return;
            }

            if (string.IsNullOrEmpty(raw))
            {
                return;
            }

            GameAgentJson request;
            string error;
            if (!GameAgentJson.TryParse(raw, out request, out error) || request == null || !request.IsObject)
            {
                WriteControlAck("?", false, "?", "控制请求不是合法 JSON: " + error);
                return;
            }

            string id = request["id"] != null ? request["id"].AsString("?") : "?";
            string op = request["op"] != null ? request["op"].AsString(null) : null;
            if (string.IsNullOrEmpty(op))
            {
                WriteControlAck(id, false, "?", "缺少 op");
                return;
            }

            SessionState.SetString(KeyControlId, id);
            SessionState.SetString(KeyControlOp, op);
            SessionState.SetString(KeyControlTicks, DateTime.UtcNow.Ticks.ToString());

            if (op == "closeFixture")
            {
                // 单步即可完成：直接调 Lua 关窗。
                string json;
                GameAgentFault fault;
                bool ok = GameAgentLua.TryCall("GameAgent.TestCloseWindow", new object[] { FixtureWindow }, out json, out fault);
                WriteControlAck(id, ok, op, ok ? null : (fault == null ? "关窗失败" : fault.Code + ": " + fault.Message));
                return;
            }

            if (op != "openFixture")
            {
                WriteControlAck(id, false, op, "未知 op: " + op);
                return;
            }

            SessionState.SetInt(KeyControlState, ControlOpening);
            state = ControlOpening;
        }

        string currentId = SessionState.GetString(KeyControlId, "?");
        string currentOp = SessionState.GetString(KeyControlOp, "?");

        if (state == ControlOpening)
        {
            string json;
            GameAgentFault fault;
            if (GameAgentLua.TryCall("GameAgent.TestOpenWindow", new object[] { FixtureWindow }, out json, out fault))
            {
                SessionState.SetInt(KeyControlState, ControlWaitingReady);
                SessionState.SetString(KeyControlTicks, DateTime.UtcNow.Ticks.ToString());
            }
            else if (ControlExpired(30))
            {
                WriteControlAck(currentId, false, currentOp,
                    "打开夹具窗口失败: " + (fault == null ? "?" : fault.Code + " " + fault.Message));
                SessionState.SetInt(KeyControlState, ControlIdle);
            }

            return;
        }

        if (state == ControlWaitingReady)
        {
            if (IsWindowReady(FixtureWindow))
            {
                string fitError = FitFixtureToScreen();
                WriteControlAck(currentId, fitError == null, currentOp, fitError);
                SessionState.SetInt(KeyControlState, ControlIdle);
            }
            else if (ControlExpired(FixtureTimeoutSeconds))
            {
                WriteControlAck(currentId, false, currentOp,
                    "等待夹具窗口就绪超时（预制体或 Lua 路径对不上时窗口会永远卡在 Loading）");
                SessionState.SetInt(KeyControlState, ControlIdle);
            }
        }
    }

    private static bool ControlExpired(double timeoutSeconds)
    {
        string raw = SessionState.GetString(KeyControlTicks, null);
        long ticks;
        if (string.IsNullOrEmpty(raw) || !long.TryParse(raw, out ticks))
        {
            SessionState.SetString(KeyControlTicks, DateTime.UtcNow.Ticks.ToString());
            return false;
        }

        return (DateTime.UtcNow - new DateTime(ticks, DateTimeKind.Utc)).TotalSeconds > timeoutSeconds;
    }

    private static void WriteControlAck(string id, bool ok, string op, string error)
    {
        GameAgentJson ack = GameAgentJson.NewObject();
        ack.Set("id", id);
        ack.Set("ok", ok);
        ack.Set("op", op);
        ack.Set("error", string.IsNullOrEmpty(error) ? GameAgentJson.Null() : GameAgentJson.From(error));
        ack.Set("atUtc", DateTime.UtcNow.ToString("o"));

        WriteTextAtomic(Path.Combine(DirectoryPath, ControlAckFileName), ack.ToJson());
        GameAgentLog.Info("验收通道：" + op + " -> " + (ok ? "ok" : "失败 " + error));
    }

    // ------------------------------------------------------------------
    // 夹具缩放（与 M5 同源）
    // ------------------------------------------------------------------

    /// <summary>
    /// 把夹具的行容器等比缩到实际屏幕内。batchmode 固定 640x480（技术实现 §0.20），
    /// 而框架会把窗口根节点铺满屏幕、按设计高度往下排的行会整段掉到屏幕外——drag 靠射线起点，
    /// 屏幕外必然打不到。缩放的是行容器（FixtureContent），只改运行时 transform，不碰资产。
    /// </summary>
    private static string FitFixtureToScreen()
    {
        RectTransform content = FindFixtureContent();
        if (content == null)
        {
            return "找不到夹具行容器 " + M5FixtureBuilder.ContentNodeName;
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
            return "夹具行容器拿不到几何（width=" + width + ", height=" + height + "）";
        }

        float factor = Mathf.Min(Screen.width * 0.98f / width, Screen.height * 0.98f / height);
        if (factor >= 1f)
        {
            GameAgentLog.Info("夹具无需缩放（屏幕 " + Screen.width + "x" + Screen.height + "）");
            return null;
        }

        content.localScale = content.localScale * factor;
        GameAgentLog.Info("夹具行容器已缩放到屏幕内：factor=" + factor.ToString("F3") +
                          "（屏幕 " + Screen.width + "x" + Screen.height + "）");
        return null;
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
    // Lua 通道（仅验收用）
    // ------------------------------------------------------------------

    private static void ServiceLuaChannel()
    {
        string luaRequestPath = Path.Combine(DirectoryPath, LuaRequestFileName);
        if (!File.Exists(luaRequestPath))
        {
            return;
        }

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
        // json 是 Lua 入口返回的 JSON 字符串。GameAgentJson.From(string) 造的是「字符串节点」，
        // 不解析——直接塞进 ack 会让客户端拿到一个字符串而不是对象，读 ack.json.ok 永远是 undefined。
        GameAgentJson parsed = null;
        string parseError = null;
        if (!string.IsNullOrEmpty(json))
        {
            GameAgentJson.TryParse(json, out parsed, out parseError);
        }

        GameAgentJson ack = GameAgentJson.NewObject();
        ack.Set("id", id);
        ack.Set("ok", ok);
        ack.Set("json", parsed ?? GameAgentJson.Null());
        ack.Set("raw", string.IsNullOrEmpty(json) ? GameAgentJson.Null() : GameAgentJson.From(json));
        ack.Set("parseError", string.IsNullOrEmpty(parseError) ? GameAgentJson.Null() : GameAgentJson.From(parseError));
        ack.Set("error", string.IsNullOrEmpty(error) ? GameAgentJson.Null() : GameAgentJson.From(error));

        WriteTextAtomic(Path.Combine(DirectoryPath, LuaAckFileName), ack.ToJson());
    }

    private static void CleanupControlFiles()
    {
        string[] names =
        {
            ReadyFileName, NodeResultFileName, VerdictFileName,
            ControlRequestFileName, ControlAckFileName,
            LuaRequestFileName, LuaAckFileName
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

    /// <summary>先写临时文件再改名：客户端轮询时不会读到写了一半的 JSON。</summary>
    private static void WriteTextAtomic(string path, string content)
    {
        string tmp = path + ".tmp";
        try
        {
            File.WriteAllText(tmp, content, new System.Text.UTF8Encoding(false));
            if (File.Exists(path))
            {
                File.Delete(path);
            }

            File.Move(tmp, path);
        }
        catch (Exception e)
        {
            GameAgentLog.Warn("写文件失败 " + path + ": " + e.Message);
            WriteText(path, content);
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

        // ---- 工具面与守则 ----
        Check(Flag(result, "helloInstructions"), "server instructions 自成一段且要求先调 game_help");
        Check(Flag(result, "toolSurface14"), "工具面恒定 14 个且每个都有 description / inputSchema");
        Check(Flag(result, "helpRules"), "game_help 回守则且与 instructions 同源");
        Check(Flag(result, "helpManifest"), "game_help 回能力目录摘要");

        // ---- manifest / describe ----
        Check(Flag(result, "manifestAll"), "game_manifest(all) 列出 queries/actions/aliases/playbooks/events");
        Check(Flag(result, "manifestDetail"), "game_manifest(detail=true) 才带 params schema 与 risk");
        Check(Flag(result, "describeAction"), "game_describe(action) 回 risk / execKind / steps / params");
        Check(Flag(result, "describeUnknown"), "game_describe 未注册 id 回 NODE_NOT_FOUND");
        Check(Flag(result, "intro"), "game_intro 返回自足的玩法说明文本、Widget Map 与 IntroResult");

        // ---- observe ----
        Check(Flag(result, "observeScreenText"), "game_observe(screen) 文本自足可读（seq / 窗口 / 控件行）");
        Check(Flag(result, "observeStructured"), "game_observe 的 structuredContent 带 seq / windows / controls");
        Check(Flag(result, "observeAlias"), "observe 的 Control 带 alias 字段");
        Check(Flag(result, "observeNode"), "game_observe(view=node) 回单控件全字段");
        Check(Flag(result, "observeTree"), "game_observe(view=tree) 回层级");
        Check(Flag(result, "observeDiff"), "game_observe(view=diff) 回 _diff 与 digest");
        Check(Flag(result, "observeFilter"), "game_observe(filter) 网关侧过滤并标 _gatewayFilter");

        // ---- query / events / wait / screenshot ----
        Check(Flag(result, "queryCore"), "game_query(core.session) 回数据与 atSeq");
        Check(Flag(result, "queryPack"), "game_query(Pack query) 可用");
        Check(Flag(result, "queryUnknown"), "未注册 query id 回 NODE_NOT_FOUND");
        Check(Flag(result, "events"), "game_events 回事件数组与 lastSeq");
        Check(Flag(result, "eventsCursor"), "game_events 缺省 since 时用上次 lastSeq（只回更新的事件）");
        Check(Flag(result, "waitStable"), "game_wait(until=stable) 收敛并回状态");
        Check(Flag(result, "screenshotUnsupported"), "game_screenshot 如实回 UNSUPPORTED，不伪造");

        // ---- click ----
        Check(Flag(result, "clickNode"), "game_click(nodeId) 注入成功并回执带 target");
        Check(Flag(result, "clickAlias"), "game_click(@alias) 点中同一目标");
        Check(Flag(result, "clickUnknown"), "未注册节点回 NODE_NOT_FOUND");
        Check(Flag(result, "clickDryRun"), "dryRun 零注入且回执标 dryRun");
        Check(Flag(result, "clickExpectSeqAhead"), "expectSeq 超前回 INVALID_ARGS");

        // ---- 字段类动词（夹具）----
        Check(Flag(result, "inputFixture"), "game_input 写入并回读一致");
        Check(Flag(result, "setFixture"), "game_set(toggle) 写入并回读一致");
        Check(Flag(result, "dragFixture"), "game_drag 滚动列表且 mode=scroll");

        // ---- invoke ----
        Check(Flag(result, "invokeMacro"), "game_invoke(macro) 逐步执行并回 steps[]");
        Check(Flag(result, "invokeHandler"), "game_invoke(handler) 执行并回 result，bypassUi=true");
        Check(Flag(result, "invokeDryRun"), "game_invoke(dryRun) 零注入且回将执行的步骤");
        Check(Flag(result, "invokeUnknown"), "未注册 action id 回 NODE_NOT_FOUND");

        // ---- 策略与审计 ----
        Check(Flag(result, "policyDenyNode"), "denyNodes 命中时网关侧直接 POLICY_DENIED");
        Check(Flag(result, "policyConfirm"), "requireConfirmRisk 命中时先拒、带 confirm=true 才放行");
        Check(Flag(result, "auditWritten"), "审计留痕：动作与被拒都写、输入文本只记长度、只读不写");

        // ---- doctor ----
        Check(Flag(result, "doctor"), "doctor 无阻断项且如实报告 screenshot 未实现");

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
        SessionState.SetInt(KeyControlState, ControlIdle);
        EditorApplication.update -= Tick;

        GameAgentLog.Info("M7 验收结束: " + (pass ? "PASS" : "FAIL（" + messages.Length + " 项）"));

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
        marker.Set("window", DemoMainWindow);

        WriteTextAtomic(Path.Combine(DirectoryPath, ReadyFileName), marker.ToJson());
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
