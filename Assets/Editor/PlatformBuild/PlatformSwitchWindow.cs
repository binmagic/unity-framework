/**
 * [INPUT]: 依赖 BuildTargetCatalog / BuildTargetConfig / PlatformSwitcher / PackageSetValidator / PlatformPackageIsolation
 * [OUTPUT]: 对外提供 PlatformSwitchWindow：菜单 Build/切换平台/9. 平台档位面板… 的窗口实现
 *          （含「调试签名」开关，与菜单 Build/环境配置/4. 调试签名 共用 PlatformBuildRunner.DebugSigningEnabled）
 * [POS]: 动态菜单的降级出口与增强视图。Unity 没有公开的运行时菜单注册 API，PlatformSwitcher 用反射注册
 *        「Build/切换平台/*、Build/构建出包/*、Build/打包配置/*」子菜单，失败时本面板仍可完成同样的事；
 *        面板额外显示就绪状态、blockers 与当前档位，并提供「编辑配置」直达 BuildTargetConfigWindow。
 *        档位列表完全来自 BuildTargets.asset，新增平台不需要改本文件。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
using System.Collections.Generic;
using UnityEditor;
using UnityEngine;

public sealed class PlatformSwitchWindow : EditorWindow
{
    private Vector2 _scroll;
    private string _status = "";

    public static void Open()
    {
        PlatformSwitchWindow window = GetWindow<PlatformSwitchWindow>("平台档位");
        window.minSize = new Vector2(620, 360);
        window.Show();
    }

    private void OnEnable()
    {
        // 档位资产可能被改过（新增/改名），开面板时顺手刷新一次动态菜单
        try
        {
            PlatformSwitcher.RefreshMenus();
        }
        catch (System.Exception e)
        {
            _status = "动态菜单刷新失败（面板仍可用）: " + e.Message;
        }
    }

    private void OnGUI()
    {
        BuildTargetCatalog catalog = BuildTargetCatalog.LoadOrDefault();
        BuildTargetKey current = PlatformSwitcher.CurrentKey();

        DrawHeader(current);

        EditorGUILayout.Space(4);
        _scroll = EditorGUILayout.BeginScrollView(_scroll);

        List<BuildTargetConfig> targets = catalog.targets;
        if (targets == null || targets.Count == 0)
        {
            EditorGUILayout.HelpBox("配置里没有任何档位。请先执行 Build/环境配置/2. 生成/刷新 BuildTargets.asset。", MessageType.Warning);
        }
        else
        {
            int index = 0;
            foreach (BuildTargetConfig c in targets)
            {
                if (c == null || c.targetKey == BuildTargetKey.None) continue;
                index++;
                DrawRow(index, c, current);
            }
        }

        EditorGUILayout.EndScrollView();

        if (!string.IsNullOrEmpty(_status))
        {
            EditorGUILayout.Space(4);
            EditorGUILayout.HelpBox(_status, MessageType.Info);
        }
    }

    private void DrawHeader(BuildTargetKey current)
    {
        EditorGUILayout.BeginVertical(EditorStyles.helpBox);

        EditorGUILayout.LabelField("当前档位", current == BuildTargetKey.None ? "（未记录）" : current.ToString());
        EditorGUILayout.LabelField("活动构建目标", EditorUserBuildSettings.activeBuildTarget.ToString());
        EditorGUILayout.LabelField("Package 集合", PackageSetValidator.DetectCurrent());

        string isolation = "";
        foreach (PlatformPackageIsolation.PackageEntry e in PlatformPackageIsolation.LoadRegistry())
        {
            bool embedded = PlatformPackageIsolation.IsEmbedded(e);
            isolation += (isolation.Length > 0 ? "  " : "") + e.key + (embedded ? "=已隔离" : "=未落地");
        }
        EditorGUILayout.LabelField("平台包隔离", string.IsNullOrEmpty(isolation) ? "（注册表为空）" : isolation);

        // 调试签名开关（显式 opt-in，仅 android_official 生效；与菜单 Build/环境配置/4. 调试签名 是同一个开关）
        bool debugSigning = PlatformBuildRunner.DebugSigningEnabled;
        bool newDebugSigning = EditorGUILayout.ToggleLeft(
            "调试签名（仅测试，Android 官方包用 Unity 调试 keystore，不要求密码环境变量；产物不可上架）", debugSigning);
        if (newDebugSigning != debugSigning)
        {
            PlatformBuildRunner.DebugSigningEnabled = newDebugSigning;
            _status = newDebugSigning
                ? "已开启调试签名：仅 android_official 生效，产物仅测试、不可上架。"
                : "已关闭调试签名：Android 官方包恢复要求发布 keystore + 环境变量密码。";
        }

        EditorGUILayout.BeginHorizontal();
        if (GUILayout.Button("刷新动态菜单", GUILayout.Width(120)))
        {
            try
            {
                PlatformSwitcher.RefreshMenus();
                _status = "动态菜单已按当前配置刷新。";
            }
            catch (System.Exception e)
            {
                _status = "动态菜单刷新失败: " + e.Message;
            }
        }

        GUI.enabled = PlatformSwitcher.HasBaseline();
        if (GUILayout.Button("还原 ProjectSettings 基线", GUILayout.Width(180)))
        {
            List<string> problems = PlatformSwitcher.RestoreBaseline();
            _status = problems.Count == 0
                ? "已还原到第一次切换前的状态（活动构建目标未还原）。"
                : "还原失败: " + string.Join("; ", problems.ToArray());
        }
        GUI.enabled = true;

        EditorGUILayout.EndHorizontal();
        EditorGUILayout.EndVertical();
    }

    private void DrawRow(int index, BuildTargetConfig c, BuildTargetKey current)
    {
        bool isCurrent = c.targetKey == current;

        EditorGUILayout.BeginVertical(EditorStyles.helpBox);
        EditorGUILayout.BeginHorizontal();

        EditorGUILayout.LabelField(
            index + ". " + (string.IsNullOrEmpty(c.displayName) ? c.targetKey.ToString() : c.displayName) +
            (isCurrent ? "   ← 当前" : ""),
            EditorStyles.boldLabel);

        if (GUILayout.Button("切换", GUILayout.Width(64)))
        {
            PlatformSwitcher.SwitchResult r = PlatformSwitcher.SwitchTo(c.targetKey);
            _status = r.ToText();
            PlatformSwitcher.Report(r, "切换平台");
            GUIUtility.ExitGUI();
        }

        GUI.enabled = c.ready;
        if (GUILayout.Button("构建", GUILayout.Width(64)))
        {
            BuildContext context;
            List<string> problems = PlatformBuildRunner.BuildByKey(c.targetKey, out context);
            _status = problems.Count == 0 ? "构建完成: " + (context != null ? context.ManifestPath : "") : "构建失败";
            PlatformSwitcher.ReportBuild(c.targetKey, problems, context);
            GUIUtility.ExitGUI();
        }
        GUI.enabled = true;

        if (GUILayout.Button("编辑配置", GUILayout.Width(72)))
        {
            BuildTargetConfigWindow.Open(c.targetKey);
            GUIUtility.ExitGUI();
        }

        EditorGUILayout.EndHorizontal();

        if (c.targetKey == BuildTargetKey.AndroidOfficial && PlatformBuildRunner.DebugSigningEnabled)
        {
            EditorGUILayout.HelpBox("调试签名已开启：本档位构建将使用 Unity 调试 keystore，产物仅测试、不可上架（菜单 Build/环境配置/4. 调试签名 可关闭）。",
                                    MessageType.Warning);
        }

        EditorGUILayout.LabelField("    " + c.targetKey + "    目标 " + c.buildTargetName +
                                   "    集合 " + c.packageSet +
                                   "    宏 " + (string.IsNullOrEmpty(c.defineSymbols) ? "（无）" : c.defineSymbols),
                                   EditorStyles.miniLabel);

        if (!c.ready)
        {
            EditorGUILayout.HelpBox("未就绪" + (string.IsNullOrEmpty(c.blockers) ? "" : "：" + c.blockers),
                                    MessageType.Warning);
        }

        EditorGUILayout.EndVertical();
    }
}
#endif
