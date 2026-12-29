/**
 * [INPUT]: 依赖 GameAgentJson、GameAgentProtocol(GameAgentRequest)、GameAgentObserve(起点快照)、
 *          GameAgentPump(CreateContext)、GameAgentSession(ProjectRoot)、GameAgentLog、System.IO、UnityEditor(EditorPrefs)
 * [OUTPUT]: 对外提供 GameAgentRecord（录制开关、请求/回执挂钩、脚本落盘、脚本读取）
 * [POS]: game-mcp M9 T9.2 的录制器。桥侧被动录：Agent 走成功的动作序列（act / invoke / wait）
 *        在回执发出前被固化成脚本，供 GameAgentReplay 在无 Agent 参与下重放。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 为什么不走协议：契约 gap-v1.json 是 frozen（只增不改）。录制/回放与 gm.* 同类——从网络侧能触发
 * 「自动重放动作序列」等于给 Agent 一个绕过逐次决策的执行器，风险高于收益。所以开关只走 Editor 菜单
 * / EditorPrefs（与 Enabled / AllowGm 一致），不新增 method。
 *
 * 录什么：method ∈ {act, invoke, wait}，且回执成功（无 error）、非 dryRun、非 replayed。
 *   wait 也要录：回放时动作之间的等待是脚本的一部分，丢掉它时序就乱了。
 *   observe / query / events / screenshot / manifest / describe 是只读探测，录了只会让脚本膨胀。
 *
 * 剥掉两个字段（否则回放会假成功）：
 *   requestId —— 幂等键。带着它回放会命中 Pump 的幂等缓存，直接返回录制时的旧响应，动作根本不执行。
 *   expectSeq —— 回放时 seq 必然不同，必然 NODE_STALE。
 *
 * 脚本头记录制起点状态（flow / windows）：回放前必须校验起点一致，
 * 否则「在错误的界面上重放动作」既会失败又难排查。起点在 Start() 时取一次真实快照
 * （取不到就留空，回放跳过起点校验——宁可少一个断言，也不要拿不到快照就拒绝录制）。
 *
 * 断言只比 flow / windows / 事件类型序列；digest 只记录不断言（含控件状态位与值摘要，跨次运行易漂）。
 */

using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using UnityEditor;

/// <summary>动作序列的录制器。</summary>
public static class GameAgentRecord
{
    public const string ScriptSchema = "gap-replay/1";

    private const string RecordingPref = "GameAgent.Recording";
    private const string DirectoryName = "replays";

    /// <summary>单个脚本的步数上限，防止跑飞。</summary>
    public const int MaxSteps = 2000;

    private static readonly List<GameAgentJson> Steps = new List<GameAgentJson>();

    private static string recordedAtUtc;
    private static GameAgentJson startState;
    private static bool warnedOverflow;

    /// <summary>当前是否在录制。</summary>
    public static bool IsRecording
    {
        get { return EditorPrefs.GetBool(RecordingPref, false); }
    }

    /// <summary>已录步数。</summary>
    public static int StepCount
    {
        get { return Steps.Count; }
    }

    /// <summary>脚本目录（工程根下的 Tools/game-mcp/replays）。</summary>
    public static string ScriptDirectory
    {
        get
        {
            string root = GameAgentSession.ProjectRoot;
            return string.IsNullOrEmpty(root)
                ? null
                : Path.Combine(Path.Combine(root, "Tools"), Path.Combine("game-mcp", DirectoryName));
        }
    }

    // ------------------------------------------------------------------
    // 开关
    // ------------------------------------------------------------------

    /// <summary>开录。已开则清空重录（幂等）。</summary>
    public static void Start()
    {
        Steps.Clear();
        recordedAtUtc = DateTime.UtcNow.ToString("o");
        warnedOverflow = false;
        startState = CaptureStartState();
        EditorPrefs.SetBool(RecordingPref, true);
        GameAgentLog.Info("开始录制动作序列");
    }

    /// <summary>
    /// 取录制起点的界面状态（flow + windows）。取不到（不在播放态 / 桥未起）时返回 null，
    /// 回放时跳过起点校验——宁可少一个断言，也不要拿不到快照就拒绝录制。
    /// </summary>
    private static GameAgentJson CaptureStartState()
    {
        GameAgentJson snapshot;
        GameAgentFault fault;
        bool cached;
        if (!GameAgentObserve.TrySnapshot("screen", null, null, false, GameAgentPump.CreateContext(), true,
                out snapshot, out fault, out cached))
        {
            GameAgentLog.Warn("录制起点快照取不到，回放将跳过起点校验: " +
                (fault == null ? "?" : fault.Code + " " + fault.Message));
            return null;
        }

        GameAgentJson state = GameAgentObserve.BuildStateSummary(snapshot);
        GameAgentJson start = GameAgentJson.NewObject();
        start.Set("flow", state["flow"] ?? GameAgentJson.Null());
        start.Set("windows", state["windows"] ?? GameAgentJson.NewArray());
        return start;
    }
    /// <summary>停录并落盘。返回脚本路径；未录到任何步骤时返回 null（不写空脚本）。</summary>
    public static string Stop(string name)
    {
        EditorPrefs.SetBool(RecordingPref, false);

        if (Steps.Count == 0)
        {
            GameAgentLog.Warn("录制期间没有录到任何动作，不写空脚本");
            Steps.Clear();
            recordedAtUtc = null;
            startState = null;
            return null;
        }

        string path = Write(name);
        Steps.Clear();
        recordedAtUtc = null;
        startState = null;
        return path;
    }

    /// <summary>丢弃录制（不落盘）。</summary>
    public static void Discard()
    {
        EditorPrefs.SetBool(RecordingPref, false);
        Steps.Clear();
        recordedAtUtc = null;
        startState = null;
        GameAgentLog.Info("已丢弃录制");
    }

    /// <summary>清空内存状态（退出播放态 / 域重载）。EditorPrefs 开关不动。</summary>
    public static void Reset()
    {
        Steps.Clear();
        recordedAtUtc = null;
        startState = null;
    }

    // ------------------------------------------------------------------
    // 挂钩（由 GameAgentPump 在回执发出前调用）
    // ------------------------------------------------------------------

    /// <summary>
    /// 一条请求的最终响应已就绪（同步响应或延迟回执）。录制开启且该请求值得录时记一步。
    /// 在回执发出前调用，录到的是「Agent 真正走过的那一次」。
    /// </summary>
    public static void Observe(GameAgentRequest request, string responseJson)
    {
        if (!IsRecording || request == null || string.IsNullOrEmpty(responseJson))
        {
            return;
        }

        if (!IsRecordableMethod(request.Method))
        {
            return;
        }

        GameAgentJson response;
        string error;
        if (!GameAgentJson.TryParse(responseJson, out response, out error) || response == null || !response.IsObject)
        {
            return;
        }

        // 只录成功的：错误响应录进脚本，回放必然失败且掩盖真实问题。
        if (response["error"] != null && response["error"].IsObject)
        {
            return;
        }

        GameAgentJson result = response["result"];
        if (result == null || !result.IsObject)
        {
            return;
        }

        // dryRun 没有真正执行，录了回放时会真的执行——语义不同，不能混。
        if (result["dryRun"] != null && result["dryRun"].IsBoolean && result["dryRun"].AsBool(false))
        {
            return;
        }

        // replayed 是幂等缓存重放，不是新动作；录进去会让同一步重复。
        if (result["replayed"] != null && result["replayed"].IsBoolean && result["replayed"].AsBool(false))
        {
            return;
        }

        if (Steps.Count >= MaxSteps)
        {
            if (!warnedOverflow)
            {
                warnedOverflow = true;
                GameAgentLog.Warn("录制步数已达上限 " + MaxSteps + "，后续动作不再录");
            }

            return;
        }

        Steps.Add(BuildStep(request, result));
    }

    private static bool IsRecordableMethod(string method)
    {
        return method == "act" || method == "invoke" || method == "wait";
    }

    private static GameAgentJson BuildStep(GameAgentRequest request, GameAgentJson result)
    {
        GameAgentJson step = GameAgentJson.NewObject();
        step.Set("method", request.Method);

        // 深拷贝 params 后剥掉 requestId / expectSeq。
        GameAgentJson paramsCopy = CloneStripped(request.Params);
        step.Set("params", paramsCopy ?? GameAgentJson.NewObject());

        // 断言材料：录制时这一步之后的可感知结果。
        GameAgentJson expect = GameAgentJson.NewObject();

        GameAgentJson state = result["state"];
        if (state != null && state.IsObject)
        {
            GameAgentJson flow = state["flow"];
            expect.Set("flow", flow == null ? GameAgentJson.Null() : flow);

            GameAgentJson windows = state["windows"];
            if (windows != null && windows.IsArray)
            {
                expect.Set("windows", CloneJson(windows));
            }
        }

        GameAgentJson effects = result["effects"];
        if (effects != null && effects.IsArray)
        {
            // 只断言事件类型序列，不比对 data（toast 文案、error 堆栈跨次运行不稳定）。
            GameAgentJson types = GameAgentJson.NewArray();
            for (int i = 0; i < effects.Count; i++)
            {
                GameAgentJson item = effects[i];
                if (item == null || !item.IsObject || item["type"] == null)
                {
                    continue;
                }

                types.Add(GameAgentJson.From(item["type"].AsString("?")));
            }

            expect.Set("effectTypes", types);
        }

        GameAgentJson digestAfter = result["digestAfter"];
        if (digestAfter != null && digestAfter.IsString)
        {
            // 只记录不断言：排障时能看出「录的时候界面到哪一步了」。
            expect.Set("digestAfter", digestAfter);
        }

        step.Set("expect", expect);
        return step;
    }

    /// <summary>深拷贝 params 并剥掉回放必须丢弃的字段。</summary>
    private static GameAgentJson CloneStripped(GameAgentJson paramsNode)
    {
        if (paramsNode == null)
        {
            return null;
        }

        GameAgentJson copy = CloneJson(paramsNode);
        if (copy == null || !copy.IsObject)
        {
            return copy;
        }

        // GameAgentJson 的成员只能 Set 不能删，只能重建一个不含这两个键的对象。
        GameAgentJson stripped = GameAgentJson.NewObject();
        IList<string> keys = copy.Keys;
        for (int i = 0; i < keys.Count; i++)
        {
            string key = keys[i];
            if (key == "requestId" || key == "expectSeq")
            {
                continue;
            }

            stripped.Set(key, copy[key]);
        }

        return stripped;
    }

    /// <summary>经序列化往返的深拷贝（GameAgentJson 没有 Clone）。</summary>
    private static GameAgentJson CloneJson(GameAgentJson node)
    {
        if (node == null)
        {
            return null;
        }

        GameAgentJson copy;
        string error;
        return GameAgentJson.TryParse(node.ToJson(), out copy, out error) ? copy : null;
    }

    // ------------------------------------------------------------------
    // 落盘 / 读取
    // ------------------------------------------------------------------

    private static string Write(string name)
    {
        string directory = ScriptDirectory;
        if (string.IsNullOrEmpty(directory))
        {
            GameAgentLog.Error("找不到工程根，无法落盘脚本");
            return null;
        }

        string fileName = string.IsNullOrEmpty(name)
            ? "replay-" + DateTime.UtcNow.ToString("yyyyMMdd-HHmmss")
            : name;
        if (!fileName.EndsWith(".json", StringComparison.OrdinalIgnoreCase))
        {
            fileName += ".json";
        }

        string path = Path.Combine(directory, fileName);

        GameAgentJson root = GameAgentJson.NewObject();
        root.Set("schema", ScriptSchema);
        root.Set("recordedAtUtc", recordedAtUtc ?? DateTime.UtcNow.ToString("o"));
        root.Set("gapVersion", GameAgentProtocol.GapVersion);
        root.Set("start", startState ?? GameAgentJson.Null());

        GameAgentJson list = GameAgentJson.NewArray();
        for (int i = 0; i < Steps.Count; i++)
        {
            list.Add(Steps[i]);
        }

        root.Set("steps", list);

        try
        {
            Directory.CreateDirectory(directory);
            File.WriteAllText(path, root.ToJson(), new UTF8Encoding(false));
            GameAgentLog.Info("已录制 " + Steps.Count + " 步 → " + path);
            return path;
        }
        catch (Exception e)
        {
            GameAgentLog.Error("写回放脚本失败: " + e.Message);
            return null;
        }
    }

    /// <summary>读一份脚本。失败时 fault 说明原因。</summary>
    public static bool TryRead(string path, out GameAgentJson script, out GameAgentFault fault)
    {
        script = null;
        fault = null;

        string text;
        try
        {
            text = File.ReadAllText(path, Encoding.UTF8);
        }
        catch (Exception e)
        {
            fault = GameAgentFault.Create("INVALID_ARGS", "读脚本失败: " + e.Message, "确认路径存在且可读");
            return false;
        }

        GameAgentJson root;
        string error;
        if (!GameAgentJson.TryParse(text, out root, out error) || root == null || !root.IsObject)
        {
            fault = GameAgentFault.Create("INVALID_ARGS", "脚本不是合法 JSON: " + error, "脚本由本工具录制，不要手改结构");
            return false;
        }

        string schema = root["schema"].AsString(null);
        if (!string.Equals(schema, ScriptSchema, StringComparison.Ordinal))
        {
            fault = GameAgentFault.Create("INVALID_ARGS",
                "脚本 schema 不符: " + (schema ?? "<缺失>") + "，期望 " + ScriptSchema,
                "脚本由本工具录制，不要手改结构");
            return false;
        }

        GameAgentJson steps = root["steps"];
        if (steps == null || !steps.IsArray)
        {
            fault = GameAgentFault.Create("INVALID_ARGS", "脚本缺 steps 数组", "脚本由本工具录制，不要手改结构");
            return false;
        }

        for (int i = 0; i < steps.Count; i++)
        {
            GameAgentJson step = steps[i];
            if (step == null || !step.IsObject || step["method"] == null)
            {
                fault = GameAgentFault.Create("INVALID_ARGS",
                    "第 " + i + " 步缺 method", "脚本由本工具录制，不要手改结构");
                return false;
            }

            string method = step["method"].AsString(null);
            if (!IsRecordableMethod(method))
            {
                fault = GameAgentFault.Create("INVALID_ARGS",
                    "第 " + i + " 步的 method 不允许回放: " + method,
                    "只回放 act / invoke / wait；其它 method 不会产生状态变化");
                return false;
            }
        }

        script = root;
        return true;
    }
}
