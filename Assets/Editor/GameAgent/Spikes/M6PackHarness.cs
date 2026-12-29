/**
 * [INPUT]: 依赖 UnityEditor(EditorApplication/SessionState/EditorPrefs/EditorSceneManager)、GameAgentPump、
 *          GameAgentSession、GameAgentJson、GameAgentLua、GameAgentProtocol(GameAgentFault)、
 *          UnityEngine(Screen)
 * [OUTPUT]: 对外提供 M6PackHarness：batchmode 起桥 → 等 DemoMain → 等外部 Node 客户端跑
 *          query / manifest / describe / invoke 验收 → 校验结果 → 写 verdict 并退出
 * [POS]: M6 整体验收的自动化执行器（计划 T6 验收）。菜单 Tools/Game Agent/Spikes/Run M6 Pack Harness
 *        或 batchmode -executeMethod M6PackHarness.RunBatch
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 与 M5 执行器的差别：不需要夹具窗口。Pack 的别名 / macro 都挂在 DemoMain 上，
 * 起播后 DemoMain 就绪即可开跑。
 *
 * 注意：
 *   - batchmode 入口不要加 -quit；状态放 SessionState，跨域重载（进/出 Play）后仍能续跑。
 *   - 会临时改 EditorPrefs 的 GameAgent.Enabled，结束时无论成败都还原。
 *   - 产物一律落 Logs/game-agent/（Temp 会被 Unity 清空）。
 *   - 客户端与 harness 之间用文件通道：ready / lua 请求-应答 / node 结果。这些通道只为验收服务，不进桥协议。
 */

using System;
using System.IO;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;
using UnityEngine.SceneManagement;

/// <summary>M6 Pack 与自定义能力的端到端验收执行器。</summary>
public static class M6PackHarness
{
    private const string LogDirectory = "Logs/game-agent";
    private const string ReadyFileName = "m6-pack-ready.json";
    private const string NodeResultFileName = "m6-pack-node.json";
    private const string VerdictFileName = "m6-pack-verdict.json";
    private const string LuaRequestFileName = "m6-pack-lua.json";
    private const string LuaAckFileName = "m6-pack-lua.ack.json";

    private const string KeyActive = "GameAgent.M6.Active";
    private const string KeyStep = "GameAgent.M6.Step";
    private const string KeyStepTicks = "GameAgent.M6.StepTicks";
    private const string KeyOriginalEnabled = "GameAgent.M6.OriginalEnabled";
    private const string KeyOriginalVerbose = "GameAgent.M6.OriginalVerbose";
    private const string KeyFailures = "GameAgent.M6.Failures";
    private const string KeySceneAttempts = "GameAgent.M6.SceneAttempts";
    private const string KeyKnownIssues = "GameAgent.M6.KnownIssues";

    private const int StepEnterPlay = 1;
    private const int StepWaitBridge = 2;
    private const int StepWaitDemoMain = 3;
    private const int StepWaitClient = 4;
    private const int StepExitPlay = 5;
    private const int StepWaitExited = 6;
    private const int StepDone = 7;

    private const double BridgeTimeoutSeconds = 240;
    private const double DemoMainTimeoutSeconds = 300;
    private const double ClientTimeoutSeconds = 420;
    private const double ExitPlayTimeoutSeconds = 180;

    private const string DemoMainWindow = "DemoMain";

    /// <summary>游戏启动场景。batchmode 起 Unity 时没有打开任何场景，必须先切到它，Lua 虚拟机才会被拉起。</summary>
    private const string LauncherScenePath = "Assets/launcher.unity";

    private static string lastProbeFault;

    [MenuItem("Tools/Game Agent/Spikes/Run M6 Pack Harness")]
    public static void RunMenu()
    {
        if (SessionState.GetBool(KeyActive, false))
        {
            GameAgentLog.Warn("M6 验收已在运行");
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

        GameAgentLog.Info("M6 验收开始");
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
        GameAgentLog.Info("M6 验收：域重载后重新挂载 update（step=" + SessionState.GetInt(KeyStep, 0) + "）");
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
                    GameAgentLog.Info("DemoMain 已就绪，等待 Node 客户端跑 Pack 验收");
                    SetStep(StepWaitClient);
                }
                else if (Expired(StepWaitDemoMain, DemoMainTimeoutSeconds))
                {
                    Fail("等待 DemoMain 就绪超时");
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
    // 客户端控制通道（仅验收用）
    // ------------------------------------------------------------------

    private static void ServiceControlChannel()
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

        WriteText(Path.Combine(DirectoryPath, LuaAckFileName), ack.ToJson());
    }

    private static void CleanupControlFiles()
    {
        string[] names =
        {
            ReadyFileName, NodeResultFileName, VerdictFileName,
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

        // ---- manifest / describe ----
        Check(Flag(result, "manifestAll"), "manifest(all) 列出 queries/actions/aliases/playbooks/events");
        Check(Flag(result, "manifestSection"), "manifest(section=queries) 只回查询");
        Check(Flag(result, "manifestDetail"), "detail=true 才带 params schema");
        Check(Flag(result, "manifestUnknownSection"), "未知 section 回 INVALID_ARGS");
        Check(Flag(result, "describeQuery"), "describe(query) 回 params schema 与 result");
        Check(Flag(result, "describeAction"), "describe(action) 回 risk / execKind / steps / params");
        Check(Flag(result, "describeAlias"), "describe(alias) 回 nodeId");
        Check(Flag(result, "describeUnknown"), "describe 未注册 id 回 NODE_NOT_FOUND");

        // ---- query ----
        Check(Flag(result, "queryCoreSession"), "core.session 回窗口栈与登录态");
        Check(Flag(result, "queryCoreFlow"), "core.flow 回 Pack 注册的 flow");
        Check(Flag(result, "queryCoreLogs"), "core.logs 回事件环最近条目");
        Check(Flag(result, "queryCoreErrors"), "core.errors 回最近一条 error");
        Check(Flag(result, "queryCoreConfig"), "core.config 回配置概况");
        Check(Flag(result, "queryPackGuide"), "Pack query（lianlian.guide）可用");
        Check(Flag(result, "queryAtSeq"), "query 回执带 atSeq");
        Check(Flag(result, "queryUnknown"), "未注册 query id 回明确错误而非空数据");
        Check(Flag(result, "queryBadArgs"), "query 参数不符回 INVALID_ARGS 且点名错误字段");
        Check(Flag(result, "queryLimit"), "query(limit) 对数组结果分页并给 truncated");

        // ---- 注册期校验 ----
        Check(Flag(result, "registerRejectsReserved"), "注册期拒绝 core. / ui. 保留前缀");
        Check(Flag(result, "registerRejectsGm"), "allowGm 关闭时拒绝 gm.*");
        Check(Flag(result, "registerRejectsBadSchema"), "注册期拒绝非法 params schema");
        Check(Flag(result, "registerRejectsMissingTitle"), "注册期拒绝缺 title");
        Check(Flag(result, "gmHiddenInManifest"), "allowGm 关闭时 manifest 里看不到 gm.*");

        // ---- alias ----
        Check(Flag(result, "aliasInObserve"), "observe 的 Control 带 alias 字段");
        Check(Flag(result, "aliasAct"), "act 用 @alias 能点中目标");
        Check(Flag(result, "aliasUnknown"), "未注册别名回 NODE_NOT_FOUND");

        // ---- invoke ----
        Check(Flag(result, "invokeHandler"), "handler 型 invoke 执行并回 result，bypassUi=true");
        Check(Flag(result, "invokeHandlerBadArgs"), "handler 参数不符回 INVALID_ARGS");
        Check(Flag(result, "invokeMacro"), "macro 型 invoke 逐步执行并回 steps[]");
        Check(Flag(result, "invokeMacroEmit"), "macro 的 emit 步骤把事件写进事件环");
        Check(Flag(result, "invokeMacroStopsOnFailure"), "macro 失败即停，回执带失败步 stepIndex / code");
        Check(Flag(result, "invokeDryRun"), "dryRun 不产生任何注入且回将执行的步骤");
        Check(Flag(result, "invokeUnknown"), "未注册 action id 回 NODE_NOT_FOUND");
        Check(Flag(result, "invokePlaceholder"), "占位缺参数回 INVALID_ARGS");

        // ---- 观察面 ----
        Check(Flag(result, "snapshotFlow"), "快照的 flow 来自 Pack 状态提供者");
        Check(Flag(result, "snapshotGameplay"), "快照的 gameplay 来自 Pack summary");
        Check(Flag(result, "snapshotHints"), "快照的 hints 来自 Pack hints 提供者");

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

        GameAgentLog.Info("M6 验收结束: " + (pass ? "PASS" : "FAIL（" + messages.Length + " 项）"));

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
