/**
 * [INPUT]: 依赖 BuildTargetCatalog / BuildTargetConfig（BuildTargets.asset 数据模型）、PlatformBuildRunner（DebugSigningEnabled /
 *          MenuValidateConfig）、PlatformSwitcher（保存后刷新动态菜单）；UnityEditor 的 SerializedObject / EditorGUILayout
 * [OUTPUT]: 对外提供 BuildTargetConfigWindow：Build/打包配置/* 菜单打开的打包配置编辑窗口（按档位分组编辑 BuildTargets.asset
 *          字段 + 实时字段校验 + Android 签名状态提示 + 保存后刷新动态菜单），以及菜单 Build/打包配置/0 与 /9
 * [POS]: BuildTargets.asset 的图形化编辑入口（原先只能在 Inspector 裸编辑）；只改配置资产，不切平台、不构建、不写 ProjectSettings。
 *        字段分组与 BuildTargetConfig.cs 的 [Header] 一致；新增字段时在此补一行 PropertyField 即可（字段名必须与 C# 字段一致）。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
using System;
using System.Collections.Generic;
using System.IO;
using UnityEditor;
using UnityEngine;

public sealed class BuildTargetConfigWindow : EditorWindow
{
    private const string WindowTitle = "打包配置";

    private SerializedObject _so;
    private BuildTargetCatalog _catalog;
    private BuildTargetKey _selectedKey = BuildTargetKey.None;
    private static BuildTargetKey s_pendingKey = BuildTargetKey.None;

    private Vector2 _leftScroll;
    private Vector2 _rightScroll;
    private string _status = "";

    private static readonly string[] BuildTargetOptions =
    {
        "WebGL", "Android", "iOS", "Android+iOS", "StandaloneWindows64", "StandaloneWindows",
    };

    private static readonly string[] PackageSetOptions =
    {
        "base", "wechat", "douyin", "taptap", "4399", "taptap_app",
    };

    // ===== 菜单入口 =====

    [MenuItem("Build/打包配置/0. 打包配置编辑器（BuildTargets.asset）…", false, 6000)]
    public static void MenuOpen()
    {
        Open(BuildTargetKey.None);
    }

    [MenuItem("Build/打包配置/9. 在 Inspector 中打开 BuildTargets.asset", false, 6900)]
    public static void MenuOpenAssetInspector()
    {
        BuildTargetCatalog asset = AssetDatabase.LoadAssetAtPath<BuildTargetCatalog>(BuildTargetCatalog.DefaultAssetPath);
        if (asset == null)
        {
            EditorUtility.DisplayDialog("打包配置",
                "尚未生成配置资产 " + BuildTargetCatalog.DefaultAssetPath +
                "\n\n请先执行 Build/环境配置/2. 生成/刷新 BuildTargets.asset，或打开 Build/打包配置/0. 打包配置编辑器… 后点「生成默认资产」。",
                "确定");
            return;
        }
        Selection.activeObject = asset;
        EditorGUIUtility.PingObject(asset);
    }

    // ===== 窗口生命周期 =====

    public static void Open()
    {
        Open(BuildTargetKey.None);
    }

    /// <summary>打开窗口并定位到指定档位（key = None 时保持上次/默认选择）</summary>
    public static void Open(BuildTargetKey key)
    {
        BuildTargetConfigWindow w = GetWindow<BuildTargetConfigWindow>(WindowTitle);
        w.minSize = new Vector2(960, 560);
        if (key != BuildTargetKey.None) s_pendingKey = key;
        w.Show();
    }

    private void OnEnable()
    {
        // 资产可能被重建/重载：下次 OnGUI 时按 targetObject 重新绑定 SerializedObject
        _so = null;
        _catalog = null;
    }

    private void OnGUI()
    {
        BuildTargetCatalog asset = AssetDatabase.LoadAssetAtPath<BuildTargetCatalog>(BuildTargetCatalog.DefaultAssetPath);
        if (asset == null)
        {
            EditorGUILayout.HelpBox("尚未生成配置资产 " + BuildTargetCatalog.DefaultAssetPath +
                                    "（当前 Runner 会用内存默认档位，但改动不会落盘）。", MessageType.Warning);
            if (GUILayout.Button("生成默认 BuildTargets.asset", GUILayout.Width(240)))
            {
                BuildTargetCatalog.SaveDefaultCatalog();
                AssetDatabase.Refresh();
                _so = null;
                Repaint();
            }
            return;
        }

        if (_so == null || _so.targetObject != asset)
        {
            _catalog = asset;
            _so = new SerializedObject(_catalog);
            if (_selectedKey == BuildTargetKey.None || _catalog.Find(_selectedKey) == null)
            {
                _selectedKey = _catalog.targets.Count > 0 ? _catalog.targets[0].targetKey : BuildTargetKey.None;
            }
        }
        _so.Update();

        if (s_pendingKey != BuildTargetKey.None)
        {
            _selectedKey = s_pendingKey;
            s_pendingKey = BuildTargetKey.None;
        }
        if (_catalog.Find(_selectedKey) == null && _catalog.targets.Count > 0)
        {
            _selectedKey = _catalog.targets[0].targetKey;
        }

        DrawToolbar();

        SerializedProperty targetsProp = _so.FindProperty("targets");
        EditorGUILayout.BeginHorizontal();
        DrawTargetList(targetsProp);
        EditorGUILayout.BeginVertical();
        _rightScroll = EditorGUILayout.BeginScrollView(_rightScroll);
        DrawSelectedTarget(targetsProp);
        EditorGUILayout.EndScrollView();
        EditorGUILayout.EndVertical();
        EditorGUILayout.EndHorizontal();

        // 先把本帧的编辑同步回托管对象，下面的校验与底部状态才能看到最新值
        _so.ApplyModifiedProperties();
        DrawValidation();

        if (!string.IsNullOrEmpty(_status))
        {
            EditorGUILayout.Space(2);
            EditorGUILayout.HelpBox(_status, MessageType.Info);
        }
    }

    // ===== 顶部工具条 =====

    private void DrawToolbar()
    {
        EditorGUILayout.BeginHorizontal(EditorStyles.toolbar);

        bool dirty = EditorUtility.IsDirty(_catalog);
        GUI.backgroundColor = dirty ? new Color(1f, 0.85f, 0.4f) : Color.white;
        if (GUILayout.Button(dirty ? "保存 *" : "保存", EditorStyles.toolbarButton, GUILayout.Width(72)))
        {
            Save();
        }
        GUI.backgroundColor = Color.white;

        GUILayout.Label(dirty ? "有未保存修改（关闭窗口不会自动保存）" : "已保存", EditorStyles.miniLabel, GUILayout.Width(240));

        GUILayout.FlexibleSpace();
        if (GUILayout.Button("校验全部档位配置", EditorStyles.toolbarButton, GUILayout.Width(130)))
        {
            PlatformBuildRunner.MenuValidateConfig();
        }
        if (GUILayout.Button("在 Inspector 中打开资产", EditorStyles.toolbarButton, GUILayout.Width(150)))
        {
            Selection.activeObject = _catalog;
            EditorGUIUtility.PingObject(_catalog);
        }
        if (GUILayout.Button("刷新动态菜单", EditorStyles.toolbarButton, GUILayout.Width(100)))
        {
            RefreshMenusSafe();
            _status = "已按当前配置刷新 Build/切换平台 与 Build/构建出包 动态菜单。";
        }
        EditorGUILayout.EndHorizontal();
    }

    private void Save()
    {
        _so.ApplyModifiedProperties();
        EditorUtility.SetDirty(_catalog);
        AssetDatabase.SaveAssets();
        RefreshMenusSafe();
        _status = "已保存 " + BuildTargetCatalog.DefaultAssetPath +
                  " 并刷新动态菜单（档位名 / ready 变化会立即反映到 Build/切换平台 与 Build/构建出包）。";
        Debug.Log("[BuildTargetConfigWindow] " + _status);
        Repaint();
    }

    private static void RefreshMenusSafe()
    {
        try
        {
            PlatformSwitcher.RefreshMenus();
        }
        catch (Exception e)
        {
            Debug.LogWarning("[BuildTargetConfigWindow] 动态菜单刷新失败（配置本身已保存）: " + e.Message);
        }
    }

    // ===== 左侧档位列表 =====

    private void DrawTargetList(SerializedProperty targetsProp)
    {
        EditorGUILayout.BeginVertical(GUILayout.Width(230));
        EditorGUILayout.LabelField("档位（" + targetsProp.arraySize + "）", EditorStyles.boldLabel);

        // 本帧内切换选中项：用局部副本比较，避免已画过的行与未画的行状态不一致
        BuildTargetKey currentSel = _selectedKey;
        BuildTargetKey nextSel = currentSel;
        _leftScroll = EditorGUILayout.BeginScrollView(_leftScroll);
        for (int i = 0; i < targetsProp.arraySize && i < _catalog.targets.Count; i++)
        {
            BuildTargetConfig c = _catalog.targets[i];
            if (c == null || c.targetKey == BuildTargetKey.None) continue;

            string name = string.IsNullOrEmpty(c.displayName) ? c.targetKey.ToString() : c.displayName;
            string label = (i + 1) + ". " + name + (c.ready ? "   ●" : "   ○");
            bool selected = c.targetKey == currentSel;
            bool now = GUILayout.Toggle(selected, label, "Button", GUILayout.Height(24));
            if (now && !selected) nextSel = c.targetKey;
        }
        EditorGUILayout.EndScrollView();
        _selectedKey = nextSel;

        EditorGUILayout.LabelField("● 就绪  ○ 未就绪", EditorStyles.miniLabel);
        EditorGUILayout.EndVertical();
    }

    // ===== 右侧编辑区 =====

    private void DrawSelectedTarget(SerializedProperty targetsProp)
    {
        int index = FindSelectedIndex(targetsProp);
        if (index < 0)
        {
            EditorGUILayout.HelpBox("未选中档位。", MessageType.Info);
            return;
        }

        SerializedProperty p = targetsProp.GetArrayElementAtIndex(index);
        BuildTargetConfig c = _catalog.targets[index];

        EditorGUILayout.LabelField(c.targetKey + " · " + (string.IsNullOrEmpty(c.displayName) ? "（未命名）" : c.displayName),
                                   EditorStyles.boldLabel);

        DrawIdentity(p, c);
        DrawBuild(p);
        DrawNative(p);
        DrawChannelSpecific(p, c);
        DrawStandalone(p, c);
        DrawSigningStatus(c);
    }

    private int FindSelectedIndex(SerializedProperty targetsProp)
    {
        for (int i = 0; i < targetsProp.arraySize; i++)
        {
            SerializedProperty e = targetsProp.GetArrayElementAtIndex(i);
            // 用 intValue（枚举底层值）比较：enumValueIndex 是枚举列表下标，枚举不连续时会错位
            if (e.FindPropertyRelative("targetKey").intValue == (int)_selectedKey) return i;
        }
        return -1;
    }

    /// <summary>选中档位的字段校验（与 BuildTargetConfig.Validate 同口径 + targetKey 唯一性）；无问题时返回空列表</summary>
    private List<string> ValidateSelected()
    {
        List<string> errors = new List<string>();
        int index = _catalog.targets.FindIndex(t => t != null && t.targetKey == _selectedKey);
        if (index < 0) return errors;

        BuildTargetConfig c = _catalog.targets[index];
        errors.AddRange(c.Validate());
        for (int i = 0; i < _catalog.targets.Count; i++)
        {
            BuildTargetConfig other = _catalog.targets[i];
            if (other == null || ReferenceEquals(other, c)) continue;
            if (other.targetKey == c.targetKey)
                errors.Add("targetKey 重复: " + c.targetKey + "（第 " + (i + 1) + " 条与本条相同）");
        }
        return errors;
    }

    private void DrawValidation()
    {
        if (_catalog == null) return;
        List<string> errors = ValidateSelected();
        if (errors.Count > 0)
        {
            EditorGUILayout.HelpBox("当前档位字段校验未通过（" + errors.Count + " 项）：\n- " +
                                    string.Join("\n- ", errors.ToArray()), MessageType.Error);
        }
        else if (_selectedKey != BuildTargetKey.None)
        {
            EditorGUILayout.HelpBox("当前档位字段校验通过。Package 集合 / 平台包隔离 / 旧配置源一致性等运行期检查见 Build/校验检查/1。",
                                    MessageType.Info);
        }
    }

    // ----- 身份 / 就绪 -----

    private static void DrawIdentity(SerializedProperty p, BuildTargetConfig c)
    {
        EditorGUILayout.BeginVertical(EditorStyles.helpBox);
        EditorGUILayout.LabelField("身份与就绪", EditorStyles.boldLabel);
        EditorGUILayout.LabelField("targetKey（只读；枚举数值已入库，不可改）", c.targetKey.ToString());
        EditorGUILayout.PropertyField(p.FindPropertyRelative("runtimeKind"), new GUIContent("runtimeKind", "运行时形态，决定平台分支语义"));
        EditorGUILayout.PropertyField(p.FindPropertyRelative("clientForm"), new GUIContent("clientForm", "产物形态：MiniGame / APK / IPA / Executable"));
        EditorGUILayout.PropertyField(p.FindPropertyRelative("distributionChannel"), new GUIContent("distributionChannel", "发行渠道"));
        EditorGUILayout.PropertyField(p.FindPropertyRelative("displayName"), new GUIContent("displayName", "菜单与日志里的显示名（动态菜单标签直接取它）"));
        EditorGUILayout.PropertyField(p.FindPropertyRelative("ready"), new GUIContent("ready", "true = 具备真实出包条件；false 时 Build 菜单置灰、Runner 只做预检"));
        EditorGUILayout.PropertyField(p.FindPropertyRelative("blockers"), new GUIContent("blockers", "未就绪原因，构建被拒时原样回显"));
        EditorGUILayout.EndVertical();
    }

    // ----- 构建字段 -----

    private void DrawBuild(SerializedProperty p)
    {
        EditorGUILayout.BeginVertical(EditorStyles.helpBox);
        EditorGUILayout.LabelField("构建", EditorStyles.boldLabel);

        DrawStringPopup(p.FindPropertyRelative("buildTargetName"), "buildTargetName",
            "构建目标：WebGL / Android / iOS / Android+iOS（双端渠道档位）/ StandaloneWindows64 / StandaloneWindows",
            BuildTargetOptions);
        DrawStringPopup(p.FindPropertyRelative("packageSet"), "packageSet",
            "Package 集合：base / wechat / douyin / taptap / 4399 / taptap_app（决定 Packages/manifest.json 与平台包来源）",
            PackageSetOptions);

        EditorGUILayout.PropertyField(p.FindPropertyRelative("defineSymbols"), new GUIContent("defineSymbols", "分号分隔，追加到目标 BuildTargetGroup 现有宏（幂等，会剔除其它档位的互斥平台宏）"));
        EditorGUILayout.PropertyField(p.FindPropertyRelative("appId"), new GUIContent("appId", "平台公开 AppID（TapTap 小游戏 1224861）"));
        EditorGUILayout.PropertyField(p.FindPropertyRelative("developerId"), new GUIContent("developerId", "渠道开发者 ID"));
        EditorGUILayout.PropertyField(p.FindPropertyRelative("appVersion"), new GUIContent("appVersion", "三段版本号 x.y.z；会写进 PlayerSettings.bundleVersion"));
        EditorGUILayout.PropertyField(p.FindPropertyRelative("bundleId"), new GUIContent("bundleId", "Android packageName / iOS Bundle Identifier（Android 必须为正式包名，不能留空）"));
        EditorGUILayout.PropertyField(p.FindPropertyRelative("productName"), new GUIContent("productName", "产品显示名（商店 / 安装后名称）"));
        DrawOrientationPopup(p.FindPropertyRelative("orientation"));
        EditorGUILayout.PropertyField(p.FindPropertyRelative("outputDir"), new GUIContent("outputDir", "产物目录（相对工程根或绝对路径）；归档会搬到 <outputDir>-archive/"));
        EditorGUILayout.PropertyField(p.FindPropertyRelative("uploadScript"), new GUIContent("uploadScript", "可选后处理上传命令路径；Runner 只记录，不自动执行真实上传"));
        EditorGUILayout.PropertyField(p.FindPropertyRelative("postSwitchScript"), new GUIContent("postSwitchScript", "切到本档位后执行的平台钩子（相对工程根）；留空按约定找 Tools/platform_hooks/<TargetKey>.py"));

        EditorGUILayout.EndVertical();
    }

    // ----- 原生字段 -----

    private static void DrawNative(SerializedProperty p)
    {
        EditorGUILayout.BeginVertical(EditorStyles.helpBox);
        EditorGUILayout.LabelField("原生签名（密码不进配置资产）", EditorStyles.boldLabel);
        EditorGUILayout.PropertyField(p.FindPropertyRelative("androidKeystoreName"), new GUIContent("androidKeystoreName", "发布 keystore 路径（相对工程根或绝对路径）；与 androidKeyaliasName 成对填写，留空 = 不改工程现状"));
        EditorGUILayout.PropertyField(p.FindPropertyRelative("androidKeyaliasName"), new GUIContent("androidKeyaliasName", "Android keyalias 名；与 androidKeystoreName 成对使用"));
        EditorGUILayout.PropertyField(p.FindPropertyRelative("androidNativeSdk"), new GUIContent("androidNativeSdk", "Android 原生 SDK 注入口径：勾选 = 正式包（SDK 由外部构建注入，出包校验 dex 含 SdkListener）；不勾 = 测试包（运行时自动降级，出包不做 dex 校验）。调试签名构建一律按测试包处理"));
        EditorGUILayout.PropertyField(p.FindPropertyRelative("iosTeamId"), new GUIContent("iosTeamId", "iOS Team ID（Apple Developer 团队 ID）；留空 = 不改工程现状"));
        EditorGUILayout.LabelField("keystore 密码走环境变量 UNITY_ANDROID_KEYSTORE_PASS / UNITY_ANDROID_KEYALIAS_PASS，只在构建路径读取。",
                                   EditorStyles.miniLabel);
        EditorGUILayout.EndVertical();
    }

    // ----- 渠道专属字段 -----

    private static void DrawChannelSpecific(SerializedProperty p, BuildTargetConfig c)
    {
        if (c.targetKey == BuildTargetKey.TapTapMiniGame)
        {
            EditorGUILayout.BeginVertical(EditorStyles.helpBox);
            EditorGUILayout.LabelField("TapTap 小游戏专属（映射到 TapTapBuildInfo / MiniGameConfig.asset）", EditorStyles.boldLabel);
            DrawIntPopup(p.FindPropertyRelative("taptapAssetLoadType"), "taptapAssetLoadType",
                "0 = CDN / 1 = 小游戏包内", new[] { "0 - CDN", "1 - 包内" });
            EditorGUILayout.PropertyField(p.FindPropertyRelative("taptapCdn"), new GUIContent("taptapCdn", "CDN 模式必填（assetLoadType = 0 时）"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("taptapMemorySize"), new GUIContent("taptapMemorySize", "预分配堆 MB，必须 > 0 且 < 1024"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("taptapCompressDataPackage"), new GUIContent("taptapCompressDataPackage", "对齐 ProjectConf.compressDataPackage"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("taptapBuildDescription"), new GUIContent("taptapBuildDescription", "对齐 ProjectConf.buildDescription"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("taptapDevelopBuild"), new GUIContent("taptapDevelopBuild", "对齐 CompileOptions"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("taptapScriptDebugging"), new GUIContent("taptapScriptDebugging", "对齐 CompileOptions"));
            EditorGUILayout.EndVertical();
        }

        if (c.targetKey == BuildTargetKey.MiniGame4399)
        {
            EditorGUILayout.BeginVertical(EditorStyles.helpBox);
            EditorGUILayout.LabelField("4399 小游戏专属（DHMiniSDK 注入参数，字段名对齐官方 d.ts Options）", EditorStyles.boldLabel);
            EditorGUILayout.PropertyField(p.FindPropertyRelative("m4399SdkVersion"), new GUIContent("m4399SdkVersion", "与产物 dh-mini-sdk-for-4399-x.x.x.js 一致的版本号"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("m4399SdkFile"), new GUIContent("m4399SdkFile", "4399 官方单文件 SDK（Assets 下任意位置）"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("m4399GameAppId"), new GUIContent("m4399GameAppId", "4399 开放平台后台的游戏 AppID"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("m4399AppId"), new GUIContent("m4399AppId", "SDK 开放平台侧 AppID（与 gameAppId 是不同实体）"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("m4399PackageName"), new GUIContent("m4399PackageName", "游戏应用包名，如 com.example.abc"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("m4399Channel"), new GUIContent("m4399Channel", "渠道号"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("m4399MainChannel"), new GUIContent("m4399MainChannel", "主渠道号"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("m4399SecondChannel"), new GUIContent("m4399SecondChannel", "次级渠道号"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("m4399HeartbeatEnable"), new GUIContent("m4399HeartbeatEnable", "心跳开关（官方 Options 里唯一非必填项）"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("m4399ReqLogin"), new GUIContent("m4399ReqLogin", "requests.login（须由运营提供）"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("m4399ReqPay"), new GUIContent("m4399ReqPay", "requests.pay（须由运营提供）"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("m4399ReqLog"), new GUIContent("m4399ReqLog", "requests.log（须由运营提供）"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("m4399ReqErrorLog"), new GUIContent("m4399ReqErrorLog", "requests.errorLog（须由运营提供）"));
            EditorGUILayout.EndVertical();
        }
    }

    // ----- 桌面 PlayerSettings -----

    private static void DrawStandalone(SerializedProperty p, BuildTargetConfig c)
    {
        bool standaloneTarget = c.buildTargetName == "StandaloneWindows64" ||
                                c.buildTargetName == "StandaloneWindows" ||
                                c.buildTargetName == "StandaloneWindows32";
        if (!standaloneTarget && !c.standaloneApplyPlayerSettings) return;

        EditorGUILayout.BeginVertical(EditorStyles.helpBox);
        EditorGUILayout.LabelField("桌面（Standalone）PlayerSettings", EditorStyles.boldLabel);
        EditorGUILayout.PropertyField(p.FindPropertyRelative("standaloneApplyPlayerSettings"), new GUIContent("standaloneApplyPlayerSettings", "true = 切到/构建本档位时按下面字段覆盖桌面 PlayerSettings；false = 完全不动工程现状"));
        // 用序列化值判断展开，勾选后本帧即可看到下面字段（c.standaloneApplyPlayerSettings 要到 ApplyModifiedProperties 后才变）
        if (p.FindPropertyRelative("standaloneApplyPlayerSettings").boolValue)
        {
            EditorGUILayout.PropertyField(p.FindPropertyRelative("standaloneScreenWidth"), new GUIContent("standaloneScreenWidth", "默认窗口宽度（像素）；<= 0 表示不改这一项"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("standaloneScreenHeight"), new GUIContent("standaloneScreenHeight", "默认窗口高度（像素）；<= 0 表示不改这一项"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("standaloneFullScreenMode"), new GUIContent("standaloneFullScreenMode", "全屏模式"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("standaloneResizableWindow"), new GUIContent("standaloneResizableWindow", "窗口是否可缩放"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("standaloneRunInBackground"), new GUIContent("standaloneRunInBackground", "失去焦点后是否继续运行"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("standaloneAllowFullscreenSwitch"), new GUIContent("standaloneAllowFullscreenSwitch", "是否允许运行时切换全屏"));
            EditorGUILayout.PropertyField(p.FindPropertyRelative("standaloneIcons"), new GUIContent("standaloneIcons", "应用图标（IconKind.Application）；留空 = 不改图标"), true);
        }
        EditorGUILayout.EndVertical();
    }

    // ----- Android 签名状态（只读提示 + 调试签名开关） -----

    private void DrawSigningStatus(BuildTargetConfig c)
    {
        bool isAndroid = c.buildTargetName == "Android" || c.buildTargetName == "Android+iOS";
        if (!isAndroid) return;

        EditorGUILayout.BeginVertical(EditorStyles.helpBox);
        EditorGUILayout.LabelField("Android 签名状态（只读提示；不写 ProjectSettings）", EditorStyles.boldLabel);

        string keystoreName = (c.androidKeystoreName ?? "").Trim();
        if (keystoreName.Length == 0)
        {
            EditorGUILayout.LabelField("发布 keystore", "未配置（androidKeystoreName 为空）");
        }
        else
        {
            string abs = Path.IsPathRooted(keystoreName)
                ? keystoreName
                : Path.Combine(Path.GetDirectoryName(Application.dataPath), keystoreName.Replace('/', Path.DirectorySeparatorChar));
            bool exists = File.Exists(abs) && new FileInfo(abs).Length > 0;
            EditorGUILayout.LabelField("发布 keystore 文件", exists ? "存在" : "不存在或为空");
            EditorGUILayout.LabelField("    路径", abs, EditorStyles.miniLabel);
        }

        bool ksPass = !string.IsNullOrEmpty(Environment.GetEnvironmentVariable("UNITY_ANDROID_KEYSTORE_PASS"));
        bool aliasPass = !string.IsNullOrEmpty(Environment.GetEnvironmentVariable("UNITY_ANDROID_KEYALIAS_PASS"));
        EditorGUILayout.LabelField("环境变量 UNITY_ANDROID_KEYSTORE_PASS", ksPass ? "已设置" : "未设置");
        EditorGUILayout.LabelField("环境变量 UNITY_ANDROID_KEYALIAS_PASS", aliasPass ? "已设置" : "未设置");
        if (!ksPass || !aliasPass)
        {
            EditorGUILayout.LabelField("    环境变量由启动 Unity 的进程提供；新设置后需重启 Unity 才能读到（Hub 已启动的进程不会自动继承）。",
                                       EditorStyles.miniLabel);
        }

        bool debugSigning = PlatformBuildRunner.DebugSigningEnabled;
        EditorGUILayout.BeginHorizontal();
        EditorGUILayout.LabelField("调试签名（仅测试，不可上架）", debugSigning ? "已开启" : "未开启");
        if (GUILayout.Button(debugSigning ? "关闭调试签名" : "开启调试签名（仅测试）", GUILayout.Width(160)))
        {
            PlatformBuildRunner.DebugSigningEnabled = !debugSigning;
            _status = PlatformBuildRunner.DebugSigningEnabled
                ? "已开启调试签名：仅 android_official 生效，产物 MyUnity-debug.apk、manifest signingMode=debug，不可上架。"
                : "已关闭调试签名：Android 官方包恢复要求发布 keystore + 环境变量密码。";
        }
        EditorGUILayout.EndHorizontal();

        EditorGUILayout.LabelField("不开启调试签名时：必须同时有发布 keystore 文件 + 两个环境变量，否则构建会被发布签名守卫拒绝。",
                                   EditorStyles.miniLabel);
        EditorGUILayout.EndVertical();
    }

    // ===== 字段控件 =====

    private static void DrawStringPopup(SerializedProperty prop, string label, string tooltip, string[] options)
    {
        string current = prop.stringValue ?? "";
        List<string> list = new List<string>(options);
        int idx = list.IndexOf(current);
        if (idx < 0)
        {
            list.Add(current);
            idx = list.Count - 1;
        }
        int newIdx = EditorGUILayout.Popup(new GUIContent(label, tooltip), idx, list.ToArray());
        if (newIdx != idx) prop.stringValue = list[newIdx];
    }

    private static void DrawOrientationPopup(SerializedProperty prop)
    {
        string[] labels = { "0 - 竖屏", "1 - 横屏" };
        int v = prop.intValue;
        if (v < 0 || v > 1)
        {
            EditorGUILayout.PropertyField(prop, new GUIContent("orientation", "0 = 竖屏 / 1 = 横屏"));
            return;
        }
        int newV = EditorGUILayout.Popup(new GUIContent("orientation", "0 = 竖屏 / 1 = 横屏；移动端会写进 PlayerSettings.defaultInterfaceOrientation"), v, labels);
        if (newV != v) prop.intValue = newV;
    }

    private static void DrawIntPopup(SerializedProperty prop, string label, string tooltip, string[] labels)
    {
        int v = prop.intValue;
        if (v < 0 || v >= labels.Length)
        {
            EditorGUILayout.PropertyField(prop, new GUIContent(label, tooltip));
            return;
        }
        int newV = EditorGUILayout.Popup(new GUIContent(label, tooltip), v, labels);
        if (newV != v) prop.intValue = newV;
    }
}
#endif
