/**
 * [INPUT]: 依赖 UnityEditor.TestTools.TestRunner.Api、UnityEditor、System.IO、GameAgentJson
 * [OUTPUT]: 对外提供 M8EditModeHarness.RunBatch；执行全部 EditMode 测试（含 GameAgentEngineeringTests），
 *          结果写 Logs/game-agent/m8-editmode-verdict.json
 * [POS]: T8.3 单测执行器。ProjectSettings 下 UTF 1.1.33 的 -runTests 命令行在本机 Unity
 *        2022.3.62f3c1 未触发执行，改用 TestRunnerApi 显式跑，能拿到确切通过/失败数与失败明细
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 */

using System;
using System.Collections.Generic;
using System.IO;
using UnityEditor;
using UnityEditor.TestTools.TestRunner.Api;
using UnityEngine;

public static class M8EditModeHarness
{
    private sealed class Callback : ICallbacks
    {
        public void RunStarted(ITestAdaptor testsToRun) { }

        public void RunFinished(ITestResultAdaptor result)
        {
            GameAgentJson root = GameAgentJson.NewObject();
            root.Set("pass", result.FailCount == 0 && result.PassCount > 0);
            root.Set("passCount", result.PassCount);
            root.Set("failCount", result.FailCount);
            root.Set("skipCount", result.SkipCount);
            root.Set("resultState", result.ResultState);

            GameAgentJson failures = GameAgentJson.NewArray();
            CollectFailures(result, failures);
            root.Set("failures", failures);

            string dir = Path.Combine(Path.GetDirectoryName(Application.dataPath), "Logs", "game-agent");
            Directory.CreateDirectory(dir);
            File.WriteAllText(Path.Combine(dir, "m8-editmode-verdict.json"), root.ToJson());

            Debug.Log("[M8EditMode] pass=" + result.PassCount + " fail=" + result.FailCount +
                      " skip=" + result.SkipCount + " state=" + result.ResultState);
            EditorApplication.Exit(result.FailCount == 0 && result.PassCount > 0 ? 0 : 1);
        }

        public void TestStarted(ITestAdaptor test) { }

        public void TestFinished(ITestResultAdaptor result) { }

        private static void CollectFailures(ITestResultAdaptor node, GameAgentJson list)
        {
            if (node.HasChildren)
            {
                foreach (ITestResultAdaptor child in node.Children)
                {
                    CollectFailures(child, list);
                }
                return;
            }
            if (node.ResultState == "Failed")
            {
                GameAgentJson item = GameAgentJson.NewObject();
                item.Set("name", node.FullName);
                item.Set("message", node.Message);
                list.Add(item);
            }
        }
    }

    /// <summary>
    /// batchmode 入口：Unity -batchmode -nographics -projectPath &lt;工程&gt;
    /// -executeMethod M8EditModeHarness.RunBatch -logFile ...（会自行 Exit）
    /// </summary>
    public static void RunBatch()
    {
        TestRunnerApi api = ScriptableObject.CreateInstance<TestRunnerApi>();
        api.RegisterCallbacks(new Callback());
        api.Execute(new ExecutionSettings(new Filter { testMode = TestMode.EditMode }));
    }
}
