/**
 * [INPUT]: 依赖 UnityEditor(EditorApplication/EditorPrefs/SessionState/EditorSceneManager)、
 *          UnityEngine(ScreenCapture/Camera/RenderTexture/Texture2D/Screen/Canvas)、
 *          GameAgentPump、GameAgentSession、GameAgentJson、GameAgentLua、GameAgentObserve、System.IO
 * [OUTPUT]: 对外提供 M9CaptureSpike.RunBatch；进 Play → 等 DemoMain 就绪 → 逐条实测截图候选路径 →
 *          结果写 Logs/game-agent/m9-capture-spike.json
 * [POS]: T9.1 的前置 spike（技术实现 §0.16 / §12 R5）。回答「哪条路能拿到含 UI 的画面」，
 *        结论决定 GameAgentCapture 的实现路线；全部失败则 screenshot 长期标 UNSUPPORTED。
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 为什么必须实测而不能推断（写 spike 前已核实的事实）：
 *   - 本工程 m_CustomRenderPipeline = 0 且所有 QualitySettings 的 customRenderPipeline 都是 0，
 *     即 URP 包已安装但未启用，实际跑 Built-in RP。设计文档 R5 假设的 URP 时序问题在本工程不成立。
 *   - UI 预制体 Canvas 为 m_RenderMode: 0（ScreenSpaceOverlay）。Overlay 不经过任何 Camera，
 *     「UI 相机 + RenderTexture 重绘」理论上抓不到 UI——必须实测确认。
 *   - ScreenCapture.CaptureScreenshotAsTexture 文档要求帧末调用，而 EditorApplication.update
 *     不保证帧末时序。
 *
 * 为什么没有「协程 + WaitForEndOfFrame」这条探针（读源码后的结论，不是猜测）：
 *   com.unity.editorcoroutines@1.0.0 的 EditorCoroutine 用 EditorApplication.update 驱动，
 *   其 YieldProcessor 只识别 EditorWaitForSeconds / EditorCoroutine / AsyncOperation；
 *   WaitForEndOfFrame 落到 default 分支（advance = data.current == enumerator.Current），
 *   下一帧 update 就推进——本质与泵里直接调一样，不是真帧末，没有独立价值。
 *   且 StartCoroutineOwnerless 走的构造器不初始化 m_Processor，首次 Current 为 null 会 NRE。
 *   故本 spike 用 ScreenCapture.CaptureScreenshot(path) 异步写盘路径替代：
 *   它由 Unity 自己在帧末抓取并写文件，不要求调用方处于帧末。
 *
 * 注意：
 *   - batchmode 入口不要加 -quit；状态放 SessionState，跨域重载（进/出 Play）后仍能续跑。
 *   - 会临时改 EditorPrefs 的 GameAgent.Enabled，结束时无论成败都还原。
 *   - 产物一律落 Logs/game-agent/（Temp 会被 Unity 清空）。
 *   - 探针不改工程资产：RenderTexture / Texture2D 都是运行时临时对象，用完即释放。
 */

using System;
using System.Collections.Generic;
using System.IO;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;
using UnityEngine.SceneManagement;

public static class M9CaptureSpike
{
    private const string LogDirectory = "Logs/game-agent";
    private const string ReportFileName = "m9-capture-spike.json";

    private const string KeyActive = "GameAgent.M9Spike.Active";
    private const string KeyStep = "GameAgent.M9Spike.Step";
    private const string KeyStepTicks = "GameAgent.M9Spike.StepTicks";
    private const string KeyOriginalEnabled = "GameAgent.M9Spike.OriginalEnabled";
    private const string KeyProbeIndex = "GameAgent.M9Spike.ProbeIndex";
    private const string KeyProbeTicks = "GameAgent.M9Spike.ProbeTicks";
    private const string KeyProbeFrame = "GameAgent.M9Spike.ProbeFrame";

    private const int StepEnterPlay = 1;
    private const int StepWaitBridge = 2;
    private const int StepWaitWindow = 3;
    private const int StepRunProbes = 4;
    private const int StepExitPlay = 5;
    private const int StepWaitExited = 6;
    private const int StepDone = 7;

    private const double BridgeTimeoutSec = 240;
    private const double WindowTimeoutSec = 300;
    private const double ProbeTimeoutSec = 30;
    private const double ExitTimeoutSec = 180;

    private const string DemoMainWindow = "DemoMain";
    private const string LauncherScenePath = "Assets/launcher.unity";

    /// <summary>探针总数。</summary>
    private const int ProbeCount = 5;

    /// <summary>探针之间的间隔帧数：留出几帧让上一条路径的副作用（RT 绑定）排空。</summary>
    private const int FramesBetweenProbes = 3;

    /// <summary>异步写盘探针等文件出现的帧数上限。</summary>
    private const int AsyncFileWaitFrames = 30;

    private static readonly List<string> Failures = new List<string>();
    private static readonly List<GameAgentJson> ProbeResults = new List<GameAgentJson>();

    private static string lastProbeFault;

    /// <summary>异步写盘探针的请求时刻（帧号），用于判断是否该继续等。</summary>
    private static int asyncRequestedAtFrame = -1;

    [MenuItem("Tools/Game Agent/Spikes/Run M9 Capture Spike")]
    public static void RunMenu()
    {
        if (SessionState.GetBool(KeyActive, false))
        {
            GameAgentLog.Warn("M9 截图 spike 已在运行");
            return;
        }

        Directory.CreateDirectory(Path.Combine(GameAgentSession.ProjectRoot, LogDirectory));
        TryDeleteReport();

        Failures.Clear();
        ProbeResults.Clear();
        asyncRequestedAtFrame = -1;

        SessionState.SetBool(KeyOriginalEnabled, EditorPrefs.GetBool("GameAgent.Enabled", false));
        SessionState.SetInt(KeyProbeIndex, 0);
        SessionState.SetInt(KeyProbeFrame, 0);
        SessionState.SetBool(KeyActive, true);
        SetStep(StepEnterPlay);

        EditorApplication.update -= Tick;
        EditorApplication.update += Tick;

        GameAgentLog.Info("M9 截图 spike 开始");
    }

    /// <summary>batchmode 入口：Unity -batchmode -nographics -projectPath &lt;工程&gt;
    /// -executeMethod M9CaptureSpike.RunBatch -logFile ...（不要加 -quit）</summary>
    public static void RunBatch()
    {
        RunMenu();
    }

    [InitializeOnLoadMethod]
    private static void OnDomainReload()
    {
        if (!SessionState.GetBool(KeyActive, false))
        {
            return;
        }

        EditorApplication.update -= Tick;
        EditorApplication.update += Tick;
        GameAgentLog.Info("M9 spike：域重载后重新挂载 update（step=" + SessionState.GetInt(KeyStep, 0) + "）");
    }

    private static void Tick()
    {
        if (!SessionState.GetBool(KeyActive, false))
        {
            EditorApplication.update -= Tick;
            return;
        }

        switch (SessionState.GetInt(KeyStep, 0))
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
                    GameAgentLog.Info("桥已就绪（端口 " + GameAgentPump.Port + "），等待 " + DemoMainWindow);
                    SetStep(StepWaitWindow);
                }
                else if (Expired(KeyStepTicks, BridgeTimeoutSec))
                {
                    Fail("等待桥就绪超时");
                    SetStep(StepExitPlay);
                }

                break;

            case StepWaitWindow:
                if (IsWindowReady(DemoMainWindow))
                {
                    GameAgentLog.Info(DemoMainWindow + " 已就绪，开始截图探针");
                    SetStep(StepRunProbes);
                }
                else if (Expired(KeyStepTicks, WindowTimeoutSec))
                {
                    Fail("等待 " + DemoMainWindow + " 就绪超时");
                    SetStep(StepExitPlay);
                }

                break;

            case StepRunProbes:
                TickProbes();
                break;

            case StepExitPlay:
                if (EditorApplication.isPlaying)
                {
                    EditorApplication.ExitPlaymode();
                }

                SetStep(StepWaitExited);
                break;

            case StepWaitExited:
                if (!EditorApplication.isPlaying)
                {
                    Finish();
                }
                else if (Expired(KeyStepTicks, ExitTimeoutSec))
                {
                    Fail("退出播放态超时");
                    Finish();
                }

                break;
        }
    }

    // ------------------------------------------------------------------
    // 探针编排
    // ------------------------------------------------------------------

    private static void TickProbes()
    {
        int index = SessionState.GetInt(KeyProbeIndex, 0);
        if (index >= ProbeCount)
        {
            SetStep(StepExitPlay);
            return;
        }

        int frame = SessionState.GetInt(KeyProbeFrame, 0);

        // 第 0 帧只记起点，让上一条探针的副作用先排空。
        if (frame == 0)
        {
            SessionState.SetInt(KeyProbeFrame, 1);
            SessionState.SetString(KeyProbeTicks, TicksNow().ToString());
            return;
        }

        if (frame <= FramesBetweenProbes)
        {
            SessionState.SetInt(KeyProbeFrame, frame + 1);
            return;
        }

        if (Expired(KeyProbeTicks, ProbeTimeoutSec))
        {
            Fail("探针 #" + index + " 超时未完成");
            AdvanceProbe(index + 1);
            return;
        }

        // 异步写盘探针：发起一次，然后逐帧等文件落地。
        if (index == 3)
        {
            TickAsyncFileProbe(index, frame);
            return;
        }

        Record(RunSyncProbe(index));
        AdvanceProbe(index + 1);
    }

    private static void AdvanceProbe(int next)
    {
        SessionState.SetInt(KeyProbeIndex, next);
        SessionState.SetInt(KeyProbeFrame, 0);
        asyncRequestedAtFrame = -1;
    }

    private static void Record(GameAgentJson result)
    {
        ProbeResults.Add(result);
        string name = result["name"] != null ? result["name"].AsString("?") : "?";
        bool ok = result["ok"] != null && result["ok"].AsBool(false);
        GameAgentLog.Info("探针 " + name + ": " + (ok ? "OK" : "FAIL") + " — " +
                          (result["detail"] != null ? result["detail"].AsString("") : ""));
    }

    // ------------------------------------------------------------------
    // 各条探针
    // ------------------------------------------------------------------

    private static GameAgentJson RunSyncProbe(int index)
    {
        switch (index)
        {
            case 0:
                return ProbeEnvironment();

            case 1:
                return ProbeCaptureScreenshotAsTextureInPump();

            case 2:
                return ProbeUiCameraRenderTexture();

            case 4:
                return ProbeCanvasTopology();

            default:
                return BuildProbeResult("unknown-" + index, false, "未知探针序号");
        }
    }

    /// <summary>探针 0：把决定后续路线的环境事实记下来（只记录，不判成败）。</summary>
    private static GameAgentJson ProbeEnvironment()
    {
        GameAgentJson result = BuildProbeResult("environment", true, "环境事实");

        try
        {
            result.Set("screenWidth", Screen.width);
            result.Set("screenHeight", Screen.height);
            result.Set("isBatchMode", Application.isBatchMode);
            result.Set("graphicsDeviceType", SystemInfo.graphicsDeviceType.ToString());
            result.Set("graphicsDeviceName", SystemInfo.graphicsDeviceName ?? string.Empty);

            UnityEngine.Rendering.RenderPipelineAsset rp =
                UnityEngine.Rendering.GraphicsSettings.currentRenderPipeline;
            result.Set("renderPipeline", rp == null ? "Built-in" : rp.GetType().FullName);

            UnityEngine.Rendering.RenderPipelineAsset qualityRp = QualitySettings.renderPipeline;
            result.Set("qualityRenderPipeline", qualityRp == null ? "Built-in" : qualityRp.GetType().FullName);

            Camera uiCamera = GameAgentObserve.ResolveUiCamera();
            result.Set("uiCameraFound", uiCamera != null);
            result.Set("uiCamera", uiCamera == null ? string.Empty : uiCamera.name);

            Canvas[] canvases = UnityEngine.Object.FindObjectsOfType<Canvas>();
            int rootCount = 0;
            int overlayCount = 0;
            int cameraCount = 0;
            int worldCount = 0;
            for (int i = 0; i < canvases.Length; i++)
            {
                Canvas c = canvases[i];
                if (c == null)
                {
                    continue;
                }

                if (c.isRootCanvas)
                {
                    rootCount++;
                }

                switch (c.renderMode)
                {
                    case RenderMode.ScreenSpaceOverlay:
                        overlayCount++;
                        break;
                    case RenderMode.ScreenSpaceCamera:
                        cameraCount++;
                        break;
                    case RenderMode.WorldSpace:
                        worldCount++;
                        break;
                }
            }

            result.Set("canvasTotal", canvases.Length);
            result.Set("canvasRoot", rootCount);
            result.Set("canvasOverlay", overlayCount);
            result.Set("canvasScreenSpaceCamera", cameraCount);
            result.Set("canvasWorldSpace", worldCount);
            result.Set("detail",
                "screen=" + Screen.width + "x" + Screen.height +
                " pipeline=" + (rp == null ? "Built-in" : rp.GetType().Name) +
                " uiCamera=" + (uiCamera == null ? "<none>" : uiCamera.name) +
                " canvas(overlay/camera/world)=" + overlayCount + "/" + cameraCount + "/" + worldCount);
        }
        catch (Exception e)
        {
            result.Set("ok", false);
            result.Set("detail", "读取环境事实抛异常: " + e.GetType().Name + ": " + e.Message);
        }

        return result;
    }

    /// <summary>
    /// 探针 1：在 Editor 泵里直接调 CaptureScreenshotAsTexture。
    /// 文档要求帧末调用——这里验证「不在帧末」时到底拿到什么（异常 / 全黑 / 有效画面）。
    /// </summary>
    private static GameAgentJson ProbeCaptureScreenshotAsTextureInPump()
    {
        const string name = "captureScreenshotAsTexture-in-pump";
        Texture2D texture = null;
        try
        {
            texture = ScreenCapture.CaptureScreenshotAsTexture();
            if (texture == null)
            {
                return BuildProbeResult(name, false, "返回 null");
            }

            int width = texture.width;
            int height = texture.height;
            TextureStats stats = Analyze(texture);

            GameAgentJson result = BuildProbeResult(name, stats.HasContent,
                "size=" + width + "x" + height +
                " distinctColors=" + stats.DistinctColors +
                " nonBlackRatio=" + stats.NonBlackRatio.ToString("F4") +
                " meanLuma=" + stats.MeanLuma.ToString("F1"));
            result.Set("width", width);
            result.Set("height", height);
            result.Set("distinctColors", stats.DistinctColors);
            result.Set("nonBlackRatio", stats.NonBlackRatio);
            result.Set("meanLuma", stats.MeanLuma);
            return result;
        }
        catch (Exception e)
        {
            return BuildProbeResult(name, false, "抛异常 " + e.GetType().Name + ": " + e.Message);
        }
        finally
        {
            if (texture != null)
            {
                UnityEngine.Object.DestroyImmediate(texture);
            }
        }
    }

    /// <summary>
    /// 探针 2：UI 相机 + RenderTexture 重绘。
    /// Overlay Canvas 不经过任何 Camera，这条路理论上抓不到 UI——实测确认。
    /// </summary>
    private static GameAgentJson ProbeUiCameraRenderTexture()
    {
        const string name = "uiCamera-renderTexture";
        RenderTexture rt = null;
        RenderTexture previousTarget = null;
        RenderTexture previousActive = null;
        Texture2D readback = null;
        Camera camera = null;

        try
        {
            camera = GameAgentObserve.ResolveUiCamera();
            if (camera == null)
            {
                return BuildProbeResult(name, false, "找不到 UI 相机（ResolveUiCamera 返回 null）");
            }

            int width = Mathf.Max(1, Screen.width);
            int height = Mathf.Max(1, Screen.height);

            rt = new RenderTexture(width, height, 24, RenderTextureFormat.ARGB32);
            rt.Create();

            previousTarget = camera.targetTexture;
            previousActive = RenderTexture.active;

            camera.targetTexture = rt;
            camera.Render();

            RenderTexture.active = rt;
            readback = new Texture2D(width, height, TextureFormat.RGBA32, false);
            readback.ReadPixels(new Rect(0, 0, width, height), 0, 0, false);
            readback.Apply(false, false);

            TextureStats stats = Analyze(readback);

            GameAgentJson result = BuildProbeResult(name, stats.HasContent,
                "camera=" + camera.name + " size=" + width + "x" + height +
                " distinctColors=" + stats.DistinctColors +
                " nonBlackRatio=" + stats.NonBlackRatio.ToString("F4") +
                " meanLuma=" + stats.MeanLuma.ToString("F1"));
            result.Set("camera", camera.name);
            result.Set("width", width);
            result.Set("height", height);
            result.Set("distinctColors", stats.DistinctColors);
            result.Set("nonBlackRatio", stats.NonBlackRatio);
            result.Set("meanLuma", stats.MeanLuma);
            return result;
        }
        catch (Exception e)
        {
            return BuildProbeResult(name, false, "抛异常 " + e.GetType().Name + ": " + e.Message);
        }
        finally
        {
            // 无论成败都要把相机与 active RT 还原，否则后续探针与游戏本身都会看到脏状态。
            if (camera != null && previousTarget != null)
            {
                camera.targetTexture = previousTarget;
            }

            RenderTexture.active = previousActive;

            if (readback != null)
            {
                UnityEngine.Object.DestroyImmediate(readback);
            }

            if (rt != null)
            {
                rt.Release();
                UnityEngine.Object.DestroyImmediate(rt);
            }
        }
    }

    /// <summary>
    /// 探针 3：ScreenCapture.CaptureScreenshot(path) 异步写盘。
    /// 由 Unity 自己在帧末抓取并写文件，不要求调用方处于帧末——这是最可能成立的一条路。
    /// 发起后逐帧等文件落地，再读回分析。
    /// </summary>
    private static void TickAsyncFileProbe(int index, int frame)
    {
        const string name = "captureScreenshot-async-file";
        string path = AsyncCapturePath;

        if (asyncRequestedAtFrame < 0)
        {
            try
            {
                if (File.Exists(path))
                {
                    File.Delete(path);
                }

                ScreenCapture.CaptureScreenshot(path);
                asyncRequestedAtFrame = frame;
                GameAgentLog.Info("已发起异步写盘截图: " + path);
                return;
            }
            catch (Exception e)
            {
                Record(BuildProbeResult(name, false, "发起失败 " + e.GetType().Name + ": " + e.Message));
                AdvanceProbe(index + 1);
                return;
            }
        }

        if (!File.Exists(path))
        {
            if (frame - asyncRequestedAtFrame < AsyncFileWaitFrames)
            {
                SessionState.SetInt(KeyProbeFrame, frame + 1);
                return;
            }

            Record(BuildProbeResult(name, false,
                "发起后 " + AsyncFileWaitFrames + " 帧内文件未出现: " + path));
            AdvanceProbe(index + 1);
            return;
        }

        Texture2D texture = null;
        try
        {
            byte[] bytes = File.ReadAllBytes(path);
            if (bytes.Length == 0)
            {
                // 文件已创建但还没写完，下一帧再试。
                if (frame - asyncRequestedAtFrame < AsyncFileWaitFrames)
                {
                    SessionState.SetInt(KeyProbeFrame, frame + 1);
                    return;
                }

                Record(BuildProbeResult(name, false, "文件始终为空: " + path));
                AdvanceProbe(index + 1);
                return;
            }

            texture = new Texture2D(2, 2, TextureFormat.RGBA32, false);
            bool loaded = texture.LoadImage(bytes);
            if (!loaded)
            {
                Record(BuildProbeResult(name, false, "PNG 解码失败（" + bytes.Length + " 字节）"));
                AdvanceProbe(index + 1);
                return;
            }

            int width = texture.width;
            int height = texture.height;
            TextureStats stats = Analyze(texture);

            GameAgentJson result = BuildProbeResult(name, stats.HasContent,
                "size=" + width + "x" + height + " bytes=" + bytes.Length +
                " waitedFrames=" + (frame - asyncRequestedAtFrame) +
                " distinctColors=" + stats.DistinctColors +
                " nonBlackRatio=" + stats.NonBlackRatio.ToString("F4") +
                " meanLuma=" + stats.MeanLuma.ToString("F1"));
            result.Set("width", width);
            result.Set("height", height);
            result.Set("bytes", bytes.Length);
            result.Set("waitedFrames", frame - asyncRequestedAtFrame);
            result.Set("distinctColors", stats.DistinctColors);
            result.Set("nonBlackRatio", stats.NonBlackRatio);
            result.Set("meanLuma", stats.MeanLuma);

            Record(result);
            AdvanceProbe(index + 1);
        }
        catch (Exception e)
        {
            Record(BuildProbeResult(name, false, "读回失败 " + e.GetType().Name + ": " + e.Message));
            AdvanceProbe(index + 1);
        }
        finally
        {
            if (texture != null)
            {
                UnityEngine.Object.DestroyImmediate(texture);
            }
        }
    }

    /// <summary>探针 4：确认 UI 到底挂在哪种 Canvas 上——解释探针 2 的结果。</summary>
    private static GameAgentJson ProbeCanvasTopology()
    {
        const string name = "canvas-topology";
        try
        {
            Canvas[] canvases = UnityEngine.Object.FindObjectsOfType<Canvas>();
            List<string> roots = new List<string>();
            int overlayRoots = 0;

            for (int i = 0; i < canvases.Length; i++)
            {
                Canvas c = canvases[i];
                if (c == null || !c.isRootCanvas)
                {
                    continue;
                }

                roots.Add(c.name + ":" + c.renderMode +
                          (c.worldCamera == null ? "" : ":cam=" + c.worldCamera.name));
                if (c.renderMode == RenderMode.ScreenSpaceOverlay)
                {
                    overlayRoots++;
                }
            }

            GameAgentJson result = BuildProbeResult(name, true,
                "rootCanvas=" + roots.Count + " overlayRoots=" + overlayRoots);
            GameAgentJson list = GameAgentJson.NewArray();
            for (int i = 0; i < roots.Count; i++)
            {
                list.Add(roots[i]);
            }

            result.Set("roots", list);
            result.Set("overlayRootCount", overlayRoots);
            return result;
        }
        catch (Exception e)
        {
            return BuildProbeResult(name, false, "抛异常 " + e.GetType().Name + ": " + e.Message);
        }
    }

    // ------------------------------------------------------------------
    // 画面分析
    // ------------------------------------------------------------------

    private struct TextureStats
    {
        public int DistinctColors;
        public double NonBlackRatio;
        public double MeanLuma;

        /// <summary>判「有内容」：不是纯色 / 全黑。阈值刻意保守，避免把噪声当画面。</summary>
        public bool HasContent
        {
            get { return DistinctColors >= 8 && NonBlackRatio > 0.01; }
        }
    }

    /// <summary>
    /// 抽样统计一张贴图。整图逐像素太慢（1080p 约 200 万像素），
    /// 按固定步长抽样足够判断「全黑 / 纯色 / 有界面」。
    /// </summary>
    private static TextureStats Analyze(Texture2D texture)
    {
        TextureStats stats = new TextureStats();
        Color32[] pixels;
        try
        {
            pixels = texture.GetPixels32();
        }
        catch (Exception)
        {
            return stats;
        }

        if (pixels == null || pixels.Length == 0)
        {
            return stats;
        }

        int step = Mathf.Max(1, pixels.Length / 20000);
        HashSet<int> colors = new HashSet<int>();
        long nonBlack = 0;
        long sampled = 0;
        double lumaSum = 0;

        for (int i = 0; i < pixels.Length; i += step)
        {
            Color32 p = pixels[i];
            colors.Add((p.r << 16) | (p.g << 8) | p.b);
            sampled++;

            double luma = 0.2126 * p.r + 0.7152 * p.g + 0.0722 * p.b;
            lumaSum += luma;
            if (luma > 8.0)
            {
                nonBlack++;
            }
        }

        stats.DistinctColors = colors.Count;
        stats.NonBlackRatio = sampled == 0 ? 0 : (double)nonBlack / sampled;
        stats.MeanLuma = sampled == 0 ? 0 : lumaSum / sampled;
        return stats;
    }

    private static GameAgentJson BuildProbeResult(string name, bool ok, string detail)
    {
        GameAgentJson result = GameAgentJson.NewObject();
        result.Set("name", name);
        result.Set("ok", ok);
        result.Set("detail", detail ?? string.Empty);
        return result;
    }

    // ------------------------------------------------------------------
    // 收尾
    // ------------------------------------------------------------------

    private static void Finish()
    {
        SetStep(StepDone);

        bool pumpOk = FindProbe("captureScreenshotAsTexture-in-pump");
        bool rtOk = FindProbe("uiCamera-renderTexture");
        bool asyncOk = FindProbe("captureScreenshot-async-file");

        // 优先级：异步写盘 > 泵内直接抓 > RT 重绘。
        // 异步写盘由 Unity 自己保证帧末时序，最稳；RT 重绘在 Overlay Canvas 下预期抓不到 UI。
        string recommended;
        if (asyncOk)
        {
            recommended = "captureScreenshot-async-file";
        }
        else if (pumpOk)
        {
            recommended = "captureScreenshotAsTexture-in-pump";
        }
        else if (rtOk)
        {
            recommended = "uiCamera-renderTexture";
        }
        else
        {
            recommended = "none";
        }

        GameAgentJson verdict = GameAgentJson.NewObject();
        verdict.Set("pass", recommended != "none");
        verdict.Set("recommendedPath", recommended);
        verdict.Set("asyncFileWorks", asyncOk);
        verdict.Set("pumpCaptureWorks", pumpOk);
        verdict.Set("renderTextureWorks", rtOk);

        GameAgentJson probes = GameAgentJson.NewArray();
        for (int i = 0; i < ProbeResults.Count; i++)
        {
            probes.Add(ProbeResults[i]);
        }

        verdict.Set("probes", probes);

        GameAgentJson messages = GameAgentJson.NewArray();
        for (int i = 0; i < Failures.Count; i++)
        {
            messages.Add(Failures[i]);
        }

        verdict.Set("messages", messages);
        verdict.Set("failures", Failures.Count);
        verdict.Set("finishedAtUtc", DateTime.UtcNow.ToString("o"));

        try
        {
            File.WriteAllText(ReportPath, verdict.ToJson(), new System.Text.UTF8Encoding(false));
        }
        catch (Exception e)
        {
            GameAgentLog.Error("写 spike 报告失败: " + e.Message);
        }

        TryDeleteAsyncCapture();

        EditorPrefs.SetBool("GameAgent.Enabled", SessionState.GetBool(KeyOriginalEnabled, false));
        SessionState.SetBool(KeyActive, false);
        EditorApplication.update -= Tick;

        GameAgentLog.Info("M9 截图 spike 结束: 推荐路径=" + recommended +
                          "（async=" + asyncOk + " pump=" + pumpOk + " rt=" + rtOk + "）");
        EditorApplication.Exit(recommended != "none" ? 0 : 1);
    }

    private static bool FindProbe(string name)
    {
        for (int i = 0; i < ProbeResults.Count; i++)
        {
            GameAgentJson probe = ProbeResults[i];
            if (probe["name"] != null && probe["name"].AsString(null) == name)
            {
                return probe["ok"] != null && probe["ok"].AsBool(false);
            }
        }

        return false;
    }

    // ------------------------------------------------------------------
    // 辅助
    // ------------------------------------------------------------------

    private static string ReportPath
    {
        get { return Path.Combine(Path.Combine(GameAgentSession.ProjectRoot, LogDirectory), ReportFileName); }
    }

    /// <summary>异步写盘探针的落点。放 Logs 而不是 Temp，避免 Unity 清 Temp 抢文件。</summary>
    private static string AsyncCapturePath
    {
        get
        {
            return Path.Combine(Path.Combine(GameAgentSession.ProjectRoot, LogDirectory),
                "m9-capture-spike.png");
        }
    }

    private static void TryDeleteReport()
    {
        try
        {
            if (File.Exists(ReportPath))
            {
                File.Delete(ReportPath);
            }
        }
        catch (IOException)
        {
        }
    }

    private static void TryDeleteAsyncCapture()
    {
        try
        {
            if (File.Exists(AsyncCapturePath))
            {
                File.Delete(AsyncCapturePath);
            }
        }
        catch (IOException)
        {
        }
    }

    private static void Fail(string message)
    {
        Failures.Add(message);
        GameAgentLog.Error("M9 spike 失败: " + message);
    }

    private static void SetStep(int step)
    {
        SessionState.SetInt(KeyStep, step);
        SessionState.SetString(KeyStepTicks, TicksNow().ToString());
    }

    private static bool Expired(string ticksKey, double timeoutSec)
    {
        string raw = SessionState.GetString(ticksKey, "0");
        long start;
        if (!long.TryParse(raw, out start) || start == 0)
        {
            return false;
        }

        double elapsed = (TicksNow() - start) * 1000.0 / System.Diagnostics.Stopwatch.Frequency;
        return elapsed >= timeoutSec * 1000.0;
    }

    private static long TicksNow()
    {
        return System.Diagnostics.Stopwatch.GetTimestamp();
    }

    /// <summary>问 Lua 该窗口是否已 Open 且 View 已绑定节点。</summary>
    private static bool IsWindowReady(string windowName)
    {
        string json;
        GameAgentFault fault;
        if (!GameAgentLua.TryCall("GameAgent.Observe",
                new object[] { "window", "{\"window\":\"" + windowName + "\"}" }, out json, out fault))
        {
            LogProbeFaultOnce(fault == null
                ? "TryCall 返回 false（无 fault）"
                : fault.Code + ": " + fault.Message);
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
        if (lastProbeFault == message)
        {
            return;
        }

        lastProbeFault = message;
        GameAgentLog.Warn("就绪探测失败: " + message);
    }

    /// <summary>
    /// 保证当前活动场景是 launcher。返回 true 表示可以直接进 Play；
    /// 返回 false 表示本帧只做了切场景（或失败已记账），调用方应下一帧再判断。
    /// </summary>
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

        GameAgentLog.Info("切换到启动场景 " + LauncherScenePath);
        EditorSceneManager.OpenScene(LauncherScenePath, OpenSceneMode.Single);
        return false;
    }
}
