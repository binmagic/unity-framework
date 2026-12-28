/**
 * [INPUT]: 依赖 UnityEditor(EditorApplication/EditorSettings/EnterPlayModeOptions/SessionState/
 *          EditorSceneManager)、GameAgentPump、GameAgentSession、System.IO
 * [OUTPUT]: 对外提供 M8LifecycleHarness.RunBatch；两种域重载配置各跑一遍进出播放态，
 *          结果写 Logs/game-agent/m8-lifecycle-verdict.json
 * [POS]: T8.3 生命周期专项验收（技术实现 §10.1 R8）：
 *        配置 A = 默认域重载；配置 B = 关闭域重载（DisableDomainReload | DisableSceneReload）。
 *        每种配置都断言「进入 Play 后桥起 + session.json 存在」与「退出 Play 后桥停 + session.json 清理」，
 *        最后还原原始 EditorSettings。所有进度放 SessionState，跨域重载不丢
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 */

using System;
using System.Collections.Generic;
using System.IO;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;

public static class M8LifecycleHarness
{
    private const string KeyActive = "GameAgent.M8Lifecycle.Active";
    private const string KeyBatch = "GameAgent.M8Lifecycle.Batch";
    private const string KeyStep = "GameAgent.M8Lifecycle.Step";
    private const string KeyConfig = "GameAgent.M8Lifecycle.Config";
    private const string KeyStepTicks = "GameAgent.M8Lifecycle.StepTicks";
    private const string KeyStartTicks = "GameAgent.M8Lifecycle.StartTicks";
    private const string KeyOrigEnabled = "GameAgent.M8Lifecycle.OrigEnabled";
    private const string KeyOrigOptions = "GameAgent.M8Lifecycle.OrigOptions";

    private const int StepWaitBridge = 1;
    private const int StepWaitExited = 2;
    private const int StepDone = 3;

    private const double EnterPlayTimeoutSec = 180;
    private const double BridgeTimeoutSec = 90;
    private const double ExitTimeoutSec = 90;
    private const double OverallTimeoutSec = 900;

    [InitializeOnLoadMethod]
    private static void OnEditorLoad()
    {
        EditorApplication.update -= OnUpdate;
        EditorApplication.update += OnUpdate;
        EditorApplication.playModeStateChanged -= OnPlayModeChanged;
        EditorApplication.playModeStateChanged += OnPlayModeChanged;
    }

    /// <summary>
    /// batchmode 入口：Unity -batchmode -nographics -projectPath &lt;工程&gt;
    /// -executeMethod M8LifecycleHarness.RunBatch -logFile ...（不要加 -quit）
    /// </summary>
    public static void RunBatch()
    {
        // 原始设置也存 SessionState（域重载会清静态字段）
        SessionState.SetBool(KeyOrigEnabled, EditorSettings.enterPlayModeOptionsEnabled);
        SessionState.SetInt(KeyOrigOptions, (int)EditorSettings.enterPlayModeOptions);

        SessionState.SetBool(KeyActive, true);
        SessionState.SetBool(KeyBatch, true);
        SessionState.SetString(KeyStartTicks, DateTime.UtcNow.Ticks.ToString());
        SessionState.SetInt(KeyConfig, 0);

        EnsureLauncherScene();
        ApplyConfig(0);
        SetStep(StepWaitBridge);
        Debug.Log("[M8Lifecycle] 进入 Play 模式（配置 0：默认域重载）…");
        EditorApplication.EnterPlaymode();
    }

    private static void OnUpdate()
    {
        if (!SessionState.GetBool(KeyActive, false))
        {
            return;
        }

        if (ElapsedFromKey(KeyStartTicks) > OverallTimeoutSec)
        {
            Fail("overall timeout");
            return;
        }

        int step = SessionState.GetInt(KeyStep, 0);
        int configIndex = SessionState.GetInt(KeyConfig, 0);

        if (!EditorApplication.isPlaying)
        {
            if (step >= StepWaitExited)
            {
                Finish();
                return;
            }
            if (ElapsedFromKey(KeyStepTicks) > EnterPlayTimeoutSec)
            {
                Fail("配置 " + configIndex + " 未能进入 Play 模式");
            }
            return;
        }

        if (step == StepWaitBridge)
        {
            if (GameAgentPump.IsRunning && File.Exists(GameAgentSession.SessionPath))
            {
                SessionState.SetBool("GameAgent.M8Lifecycle.BridgeUp" + configIndex, true);
                Debug.Log("[M8Lifecycle] 配置 " + configIndex + " 桥已启动，session=" + GameAgentSession.SessionPath);
                SetStep(StepWaitExited);
                EditorApplication.ExitPlaymode();
                return;
            }
            if (ElapsedFromKey(KeyStepTicks) > BridgeTimeoutSec)
            {
                Fail("配置 " + configIndex + " 等待桥起来超时");
            }
            return;
        }

        if (step == StepWaitExited && ElapsedFromKey(KeyStepTicks) > ExitTimeoutSec)
        {
            Fail("配置 " + configIndex + " 退出播放态超时，session.json 未清理");
        }
    }

    private static void OnPlayModeChanged(PlayModeStateChange state)
    {
        if (!SessionState.GetBool(KeyActive, false))
        {
            return;
        }
        if (state == PlayModeStateChange.EnteredEditMode && SessionState.GetInt(KeyStep, 0) == StepWaitExited)
        {
            int configIndex = SessionState.GetInt(KeyConfig, 0);
            bool stopped = !GameAgentPump.IsRunning && !File.Exists(GameAgentSession.SessionPath);
            SessionState.SetBool("GameAgent.M8Lifecycle.CleanExit" + configIndex, stopped);
            if (!stopped)
            {
                Debug.LogError("[M8Lifecycle] 配置 " + configIndex + " 退出后桥仍在运行或 session.json 未清理");
            }
            AdvanceConfig();
        }
    }

    private static void ApplyConfig(int index)
    {
        if (index == 0)
        {
            EditorSettings.enterPlayModeOptionsEnabled = false;
            SessionState.SetInt("GameAgent.M8Lifecycle.Options" + index, 0);
        }
        else
        {
            EditorSettings.enterPlayModeOptionsEnabled = true;
            EditorSettings.enterPlayModeOptions =
                EnterPlayModeOptions.DisableDomainReload | EnterPlayModeOptions.DisableSceneReload;
            SessionState.SetInt("GameAgent.M8Lifecycle.Options" + index, (int)EditorSettings.enterPlayModeOptions);
        }
    }

    private static void AdvanceConfig()
    {
        int next = SessionState.GetInt(KeyConfig, 0) + 1;
        if (next >= 2)
        {
            Finish();
            return;
        }

        SessionState.SetInt(KeyConfig, next);
        ApplyConfig(next);
        SetStep(StepWaitBridge);
        Debug.Log("[M8Lifecycle] 进入 Play 模式（配置 " + next + "：关闭域重载）…");
        EditorApplication.EnterPlaymode();
    }

    private static void Finish()
    {
        int failures = 0;
        for (int i = 0; i < 2; i++)
        {
            if (!SessionState.GetBool("GameAgent.M8Lifecycle.BridgeUp" + i, false) ||
                !SessionState.GetBool("GameAgent.M8Lifecycle.CleanExit" + i, false))
            {
                failures++;
            }
        }
        bool pass = failures == 0;

        GameAgentJson root = GameAgentJson.NewObject();
        root.Set("pass", pass);
        root.Set("failures", failures);
        GameAgentJson records = GameAgentJson.NewArray();
        for (int i = 0; i < 2; i++)
        {
            GameAgentJson r = GameAgentJson.NewObject();
            r.Set("name", i == 0 ? "默认域重载" : "关闭域重载");
            r.Set("optionsEnabled", SessionState.GetInt("GameAgent.M8Lifecycle.Options" + i, 0) != 0);
            r.Set("bridgeUp", SessionState.GetBool("GameAgent.M8Lifecycle.BridgeUp" + i, false));
            r.Set("cleanExit", SessionState.GetBool("GameAgent.M8Lifecycle.CleanExit" + i, false));
            records.Add(r);
        }
        root.Set("records", records);
        WriteVerdict(root);
        RestoreSettings();

        Debug.Log("[M8Lifecycle] verdict=" + (pass ? "PASS" : "FAIL") + " failures=" + failures);
        SessionState.SetBool(KeyActive, false);
        SessionState.SetInt(KeyStep, StepDone);

        if (SessionState.GetBool(KeyBatch, false))
        {
            EditorApplication.Exit(pass ? 0 : 1);
        }
    }

    private static void Fail(string reason)
    {
        Debug.LogError("[M8Lifecycle] FAIL: " + reason);
        GameAgentJson root = GameAgentJson.NewObject();
        root.Set("pass", false);
        root.Set("failures", 3);
        root.Set("error", reason);
        WriteVerdict(root);
        RestoreSettings();
        SessionState.SetBool(KeyActive, false);
        SessionState.SetInt(KeyStep, StepDone);

        if (SessionState.GetBool(KeyBatch, false))
        {
            EditorApplication.Exit(1);
            return;
        }
        if (EditorApplication.isPlaying)
        {
            EditorApplication.ExitPlaymode();
        }
    }

    private static void RestoreSettings()
    {
        EditorSettings.enterPlayModeOptionsEnabled = SessionState.GetBool(KeyOrigEnabled, false);
        EditorSettings.enterPlayModeOptions = (EnterPlayModeOptions)SessionState.GetInt(KeyOrigOptions, 0);
    }

    private static void WriteVerdict(GameAgentJson root)
    {
        string dir = Path.Combine(Path.GetDirectoryName(Application.dataPath), "Logs", "game-agent");
        Directory.CreateDirectory(dir);
        File.WriteAllText(Path.Combine(dir, "m8-lifecycle-verdict.json"), root.ToJson());
    }

    private static void SetStep(int step)
    {
        SessionState.SetInt(KeyStep, step);
        SessionState.SetString(KeyStepTicks, DateTime.UtcNow.Ticks.ToString());
    }

    private static double ElapsedFromKey(string key)
    {
        string s = SessionState.GetString(key, string.Empty);
        long ticks;
        if (!long.TryParse(s, out ticks))
        {
            return 0;
        }
        return (DateTime.UtcNow - new DateTime(ticks, DateTimeKind.Utc)).TotalSeconds;
    }

    private static void EnsureLauncherScene()
    {
        const string scene = "Assets/launcher.unity";
        string full = Path.Combine(Path.GetDirectoryName(Application.dataPath), scene);
        if (EditorSceneManager.GetActiveScene().path != scene && File.Exists(full))
        {
            EditorSceneManager.OpenScene(scene, OpenSceneMode.Single);
        }
    }
}
