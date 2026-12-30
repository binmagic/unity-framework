using System;
using System.IO;
using System.Text;
using System.Reflection;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;
using UnityEngine.UI;
using TMPro;

public static class DshVerifyHelper
{
    // 编辑器启动时用 -executeMethod 调起 UnitySkills 服务（面板里手动停过时 AutoStart 不会自动开）
    public static void StartSkillsServer()
    {
        try
        {
            var type = Type.GetType("UnitySkills.SkillsHttpServer, UnitySkills.Editor");
            var start = type == null ? null : type.GetMethod("Start", BindingFlags.Public | BindingFlags.Static);
            if (start == null)
            {
                Debug.LogWarning("[DSH] SkillsHttpServer.Start not found");
                return;
            }
            start.Invoke(null, new object[] { 8090, true });
            Debug.Log("[DSH] skills server start invoked, url=" + type.GetProperty("Url")?.GetValue(null));
        }
        catch (Exception e)
        {
            Debug.LogError("[DSH] start skills server failed: " + e);
        }
    }

    [MenuItem("Tools/DSH/Set Game View Portrait")]
    public static void SetGameViewPortrait()
    {
        TrySetGameViewSize(1080, 1920, "1080x1920 Portrait");
    }

    [MenuItem("Tools/DSH/Prepare Launcher")]
    public static void PrepareLauncher()
    {
        try
        {
            EditorSceneManager.OpenScene("Assets/launcher.unity", OpenSceneMode.Single);
            Debug.Log("[DSH] launcher scene opened");
        }
        catch (Exception e)
        {
            Debug.LogError("[DSH] open launcher failed: " + e);
        }

        try
        {
            EditorPrefs.SetString("UnitySkills_OperatingMode", "Bypass");
            Debug.Log("[DSH] UnitySkills mode set to Bypass");
        }
        catch (Exception e)
        {
            Debug.LogWarning("[DSH] set skills mode failed: " + e.Message);
        }

        TrySetGameViewSize(1080, 1920, "1080x1920 Portrait");
    }

    [MenuItem("Tools/DSH/Click/Story Next")]
    public static void StoryNext() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenStory/NextBtn"); }

    [MenuItem("Tools/DSH/Click/Story Job1")]
    public static void StoryJob1() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenStory/ChoosePanel/Box/Job1Btn"); }

    [MenuItem("Tools/DSH/Click/Story Job2")]
    public static void StoryJob2() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenStory/ChoosePanel/Box/Job2Btn"); }

    [MenuItem("Tools/DSH/Click/Story Confirm")]
    public static void StoryConfirm() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenStory/ChoosePanel/Box/ConfirmBtn"); }

    [MenuItem("Tools/DSH/Click/Story Skip")]
    public static void StorySkip() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenStory/SkipBtn"); }

    [MenuItem("Tools/DSH/Open Lobby")]
    public static void OpenLobby()
    {
        StorySkip();
        StoryConfirm();
    }

    [MenuItem("Tools/DSH/Click/Lobby Start")]
    public static void LobbyStart() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenLobby/StartBtn"); }

    [MenuItem("Tools/DSH/Click/Lobby Break")]
    public static void LobbyBreak() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenLobby/StartModal/Box/BreakBtn"); }

    [MenuItem("Tools/DSH/Click/Lobby Huang")]
    public static void LobbyHuang() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenLobby/StartModal/Box/HuangBtn"); }

    [MenuItem("Tools/DSH/Click/Lobby Huang Row1")]
    public static void LobbyHuangRow1() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenLobby/HuangModal/Box/Row0"); }

    [MenuItem("Tools/DSH/Click/Lobby Avatar")]
    public static void LobbyAvatar() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenLobby/Header/AvatarBtn"); }

    [MenuItem("Tools/DSH/Click/Lobby Close")]
    public static void LobbyClose() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenLobby/StartModal/Box/CloseBtn"); }

    [MenuItem("Tools/DSH/Click/Lobby Job2")]
    public static void LobbyJob2() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenLobby/JobBar/Job1"); }

    [MenuItem("Tools/DSH/Click/Nav Settings")]
    public static void NavSettings() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenLobby/Main/Nav/SettingsBtn"); }

    [MenuItem("Tools/DSH/Click/Nav Shop")]
    public static void NavShop() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenLobby/Main/Nav/ShopBtn"); }

    [MenuItem("Tools/DSH/Click/Nav Codex")]
    public static void NavCodex() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenLobby/Main/Nav/CodexBtn"); }

    [MenuItem("Tools/DSH/Click/Nav Master")]
    public static void NavMaster() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenLobby/Main/Nav/MasterBtn"); }

    [MenuItem("Tools/DSH/Click/Nav Idle")]
    public static void NavIdle() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenLobby/Main/Nav/IdleBtn"); }

    [MenuItem("Tools/DSH/Click/Nav Bag")]
    public static void NavBag() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenLobby/Main/Nav/BagBtn"); }

    [MenuItem("Tools/DSH/Click/Lobby Job Sheet")]
    public static void LobbyJobSheet() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenLobby/JobBar/Job1"); }

    [MenuItem("Tools/DSH/Click/Lobby Job Sheet Unlock")]
    public static void LobbyJobSheetUnlock() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenLobby/JobModal/Sheet/Row1/ActionBtn"); }

    [MenuItem("Tools/DSH/Click/Lobby Job Sheet Close")]
    public static void LobbyJobSheetClose() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenLobby/JobModal/Sheet/CloseBtn"); }

    [MenuItem("Tools/DSH/Click/Ready Start")]
    public static void ReadyStart() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenReady/StartBtn"); }

    [MenuItem("Tools/DSH/Click/Ready Back")]
    public static void ReadyBack() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenReady/BackBtn"); }

    [MenuItem("Tools/DSH/Click/Battle Quit")]
    public static void BattleQuit() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenBattle/Hud/QuitBtn"); }

    [MenuItem("Tools/DSH/Click/Battle Repair")]
    public static void BattleRepair() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenBattle/RepairBtn"); }

    [MenuItem("Tools/DSH/Click/Battle Speed")]
    public static void BattleSpeed() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenBattle/Hud/SpeedBtn"); }

    [MenuItem("Tools/DSH/Click/Battle Build1")]
    public static void BattleBuild1() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenBattle/BuildPanel/Sheet/Row1/Row1BuildBtn"); }

    [MenuItem("Tools/DSH/Click/Battle Build2")]
    public static void BattleBuild2() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenBattle/BuildPanel/Sheet/Row2/Row2BuildBtn"); }

    [MenuItem("Tools/DSH/Click/Battle Build3")]
    public static void BattleBuild3() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenBattle/BuildPanel/Sheet/Row3/Row3BuildBtn"); }

    [MenuItem("Tools/DSH/Click/Battle Build4")]
    public static void BattleBuild4() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenBattle/BuildPanel/Sheet/Row4/Row4BuildBtn"); }

    [MenuItem("Tools/DSH/Click/Battle Build Close")]
    public static void BattleBuildClose() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenBattle/BuildPanel/Sheet/BuildCloseBtn"); }

    [MenuItem("Tools/DSH/Click/Battle Upgrade Close")]
    public static void BattleUpgradeClose() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenBattle/UpgradePanel/Sheet/UpgradeCloseBtn"); }

    [MenuItem("Tools/DSH/Click/Battle Build Tab1")]
    public static void BattleBuildTab1() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenBattle/BuildPanel/Sheet/Tab1Btn"); }

    [MenuItem("Tools/DSH/Click/Battle Build Tab2")]
    public static void BattleBuildTab2() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenBattle/BuildPanel/Sheet/Tab2Btn"); }

    [MenuItem("Tools/DSH/Click/Battle Upgrade")]
    public static void BattleUpgrade() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenBattle/UpgradePanel/Sheet/UpgradeBtn"); }

    [MenuItem("Tools/DSH/Click/Battle Result Lobby")]
    public static void BattleResultLobby() { ClickButton("GameFramework2D/UI/UIContainer/Normal/PangMenBattle/ResultPanel/Box/LobbyBtn"); }

    [MenuItem("Tools/DSH/Close Top Window")]
    public static void CloseTopWindow()
    {
        var container = FindGO("GameFramework2D/UI/UIContainer");
        if (container == null)
        {
            Debug.LogWarning("[DSH] container not found");
            return;
        }
        Transform top = null;
        foreach (Transform layer in container.transform)
        {
            for (var i = 0; i < layer.childCount; i++)
            {
                var child = layer.GetChild(i);
                if (!child.gameObject.activeSelf) continue;
                if (child.name == "PangMenLobby") continue;
                top = child;
            }
        }
        if (top == null)
        {
            Debug.LogWarning("[DSH] no modal window open");
            return;
        }
        foreach (var btn in top.GetComponentsInChildren<Button>(true))
        {
            var n = btn.name.ToLowerInvariant();
            if (n.Contains("close") || n.Contains("back"))
            {
                btn.onClick.Invoke();
                Debug.Log("[DSH] closed " + top.name + " via " + btn.name);
                return;
            }
        }
        Debug.LogWarning("[DSH] no close button in " + top.name);
    }

    [MenuItem("Tools/DSH/Dump Lobby Layout")]
    public static void DumpLobbyLayout()
    {
        var root = FindGO("GameFramework2D/UI/UIContainer/Normal/PangMenLobby");
        if (root == null)
        {
            Debug.LogWarning("[DSH] lobby not found");
            return;
        }
        var sb = new StringBuilder();
        var canvas = root.GetComponentInParent<Canvas>();
        var scaler = canvas != null ? canvas.GetComponent<CanvasScaler>() : null;
        sb.AppendLine("screen=" + Screen.width + "x" + Screen.height);
        if (scaler != null)
        {
            sb.AppendLine("canvas ref=" + scaler.referenceResolution + " match=" + scaler.matchWidthOrHeight
                + " mode=" + scaler.uiScaleMode + " scaleFactor=" + canvas.scaleFactor);
        }
        DumpNode(root.transform, sb, 0);
        var path = "Assets/Screenshots/lobby-layout.txt";
        File.WriteAllText(path, sb.ToString());
        Debug.Log("[DSH] lobby layout dumped: " + path + " (" + sb.Length + " chars)");
    }

    [MenuItem("Tools/DSH/Dump UI Windows")]
    public static void DumpUiWindows()
    {
        var sb = new StringBuilder();
        sb.AppendLine("screen=" + Screen.width + "x" + Screen.height);
        var container = FindGO("GameFramework2D/UI/UIContainer");
        if (container == null)
        {
            sb.AppendLine("UIContainer not found");
        }
        else
        {
            foreach (var layer in container.GetComponentsInChildren<Transform>(true))
            {
                if (layer.parent != container.transform) continue;
                foreach (Transform w in layer)
                {
                    sb.AppendLine(layer.name + "/" + w.name + " active=" + w.gameObject.activeSelf);
                }
            }
        }
        var path = "Assets/Screenshots/ui-windows.txt";
        File.WriteAllText(path, sb.ToString());
        Debug.Log("[DSH] ui windows dumped: " + path);
    }

    [MenuItem("Tools/DSH/Reset PangMen Save")]
    public static void ResetPangMenSave()
    {
        // PangMenStorage 走 PlayerPrefs，键名来自 PangMenProfile 的 KEY 常量
        PlayerPrefs.DeleteKey("pangmen-xianlu/profile/v1");
        PlayerPrefs.Save();
        Debug.Log("[DSH] pangmen save cleared, hasKey=" + PlayerPrefs.HasKey("pangmen-xianlu/profile/v1") + " -> next play shows story");
    }

    [MenuItem("Tools/DSH/Dump Story Prefab")]
    public static void DumpStoryPrefab()
    {
        DumpPrefab("Assets/Main/Prefabs/UI/PangMen/PangMenStory.prefab", "Assets/Screenshots/story-prefab.txt");
    }

    [MenuItem("Tools/DSH/Dump Lobby Prefab")]
    public static void DumpLobbyPrefab()
    {
        DumpPrefab("Assets/Main/Prefabs/UI/PangMen/PangMenLobby.prefab", "Assets/Screenshots/lobby-prefab.txt");
    }

    [MenuItem("Tools/DSH/Rebuild Lobby Prefab")]
    public static void RebuildLobbyPrefab()
    {
        PangMenLobbyPrefabBuilder.Save();
        AssetDatabase.Refresh();
        Debug.Log("[DSH] rebuilt PangMenLobby prefab");
    }

    [MenuItem("Tools/DSH/Rebuild Story Prefab")]
    public static void RebuildStoryPrefab()
    {
        PangMenStoryPrefabBuilder.Save();
        AssetDatabase.Refresh();
        Debug.Log("[DSH] rebuilt PangMenStory prefab");
    }

    static void DumpPrefab(string prefabPath, string outPath)
    {
        var prefab = AssetDatabase.LoadAssetAtPath<GameObject>(prefabPath);
        if (prefab == null)
        {
            Debug.LogWarning("[DSH] prefab not found: " + prefabPath);
            return;
        }
        var sb = new StringBuilder();
        sb.AppendLine("prefab=" + prefabPath);
        DumpNode(prefab.transform, sb, 0);
        File.WriteAllText(outPath, sb.ToString());
        Debug.Log("[DSH] prefab layout dumped: " + outPath + " (" + sb.Length + " chars)");
    }

    [MenuItem("Tools/DSH/Close All Modals")]
    public static void CloseAllModals()
    {
        var container = FindGO("GameFramework2D/UI/UIContainer");
        if (container == null)
        {
            Debug.LogWarning("[DSH] container not found");
            return;
        }
        var closed = 0;
        foreach (Transform layer in container.transform)
        {
            for (var i = layer.childCount - 1; i >= 0; i--)
            {
                var win = layer.GetChild(i);
                if (!win.gameObject.activeSelf) continue;
                if (win.name == "PangMenLobby" || win.name.Contains("MessageBar")) continue;
                var done = false;
                foreach (var btn in win.GetComponentsInChildren<Button>(true))
                {
                    var n = btn.name.ToLowerInvariant();
                    if (!n.Contains("close") && !n.Contains("back")) continue;
                    btn.onClick.Invoke();
                    Debug.Log("[DSH] closed " + win.name + " via " + btn.name);
                    closed++;
                    done = true;
                    break;
                }
                if (!done) Debug.LogWarning("[DSH] no close button in " + win.name);
            }
        }
        Debug.Log("[DSH] close all modals: closed=" + closed);
    }

    [MenuItem("Tools/DSH/Dump All PangMen Prefabs")]
    public static void DumpAllPangMenPrefabs()
    {
        var dir = "Assets/Main/Prefabs/UI/PangMen";
        var files = Directory.GetFiles(dir, "*.prefab", SearchOption.TopDirectoryOnly);
        foreach (var file in files)
        {
            var name = Path.GetFileNameWithoutExtension(file);
            DumpPrefab(file.Replace('\\', '/'), "Assets/Screenshots/prefab-" + name + ".txt");
        }
        Debug.Log("[DSH] all pangmen prefabs dumped: " + files.Length);
    }

    [MenuItem("Tools/DSH/Dump Story Layout")]
    public static void DumpStoryLayout()
    {
        var root = FindGO("GameFramework2D/UI/UIContainer/Normal/PangMenStory");
        if (root == null)
        {
            Debug.LogWarning("[DSH] story not found");
            return;
        }
        var sb = new StringBuilder();
        DumpNode(root.transform, sb, 0);
        var path = "Assets/Screenshots/story-layout.txt";
        File.WriteAllText(path, sb.ToString());
        Debug.Log("[DSH] story layout dumped: " + path);
    }

    static void DumpNode(Transform t, StringBuilder sb, int depth)
    {
        if (depth > 6) return;
        var rt = t as RectTransform;
        var sbIndent = new string(' ', depth * 2);
        var corners = rt != null ? new Vector3[4] : null;
        if (rt != null) rt.GetWorldCorners(corners);
        var rectText = rt != null
            ? string.Format("rect=({0:F0},{1:F0})-({2:F0},{3:F0}) size=({4:F1},{5:F1})",
                corners[0].x, corners[0].y, corners[2].x, corners[2].y, rt.rect.width, rt.rect.height)
            : "no-rect";
        var img = t.GetComponent<Image>();
        var imgText = img != null
            ? string.Format(" img={0} color=({1:F2},{2:F2},{3:F2},{4:F2})",
                img.sprite != null ? img.sprite.name : "null", img.color.r, img.color.g, img.color.b, img.color.a)
            : "";
        var tmp = t.GetComponent<TextMeshProUGUI>();
        var textText = "";
        if (tmp != null)
        {
            var str = (tmp.text ?? "").Replace("\n", "\\n");
            if (str.Length > 60) str = str.Substring(0, 60) + "…";
            textText = string.Format(" text=\"{0}\" fontSize={1:F1} spacing={2:F1} color=({3:F2},{4:F2},{5:F2},{6:F2})",
                str, tmp.fontSize, tmp.characterSpacing, tmp.color.r, tmp.color.g, tmp.color.b, tmp.color.a);
        }
        sb.AppendLine(sbIndent + t.name + " active=" + t.gameObject.activeSelf + " " + rectText + imgText + textText);
        for (var i = 0; i < t.childCount; i++) DumpNode(t.GetChild(i), sb, depth + 1);
    }

    [MenuItem("Tools/DSH/Test Raycast")]
    public static void TestRaycast()
    {
        var es = UnityEngine.EventSystems.EventSystem.current;
        if (es == null) { Debug.LogWarning("[DSH] no EventSystem"); return; }
        var ped = new UnityEngine.EventSystems.PointerEventData(es)
        {
            position = new Vector2(Screen.width / 2f, Screen.height / 2f),
            pressPosition = new Vector2(Screen.width / 2f, Screen.height / 2f),
            button = UnityEngine.EventSystems.PointerEventData.InputButton.Left
        };
        var results = new System.Collections.Generic.List<UnityEngine.EventSystems.RaycastResult>();
        try
        {
            es.RaycastAll(ped, results);
            var names = "";
            for (int i = 0; i < results.Count; i++) names += results[i].gameObject.name + " @" + results[i].gameObject.transform.position + "; ";
            Debug.Log("[DSH] raycast OK hits=" + results.Count + " :: " + names);
        }
        catch (Exception e)
        {
            Debug.LogError("[DSH] raycast THREW: " + e.GetType().Name + ": " + e.Message);
        }
    }

    // 通用点击：路径写在 Assets/Screenshots/click-path.txt 第一行，无需为每个节点改代码重建
    [MenuItem("Tools/DSH/Click From File")]
    public static void ClickFromFile()
    {
        var file = "Assets/Screenshots/click-path.txt";
        if (!File.Exists(file)) { Debug.LogWarning("[DSH] click-path.txt missing"); return; }
        var path = File.ReadAllText(file).Trim().Trim('\uFEFF');
        if (string.IsNullOrEmpty(path)) { Debug.LogWarning("[DSH] click-path.txt empty"); return; }
        ClickButton(path);
    }

    // 通用点击：按 Screen 坐标射线命中 UGUI 节点（用于没有 Button 组件的可点区域）
    [MenuItem("Tools/DSH/Click At File")]
    public static void ClickAtFile()
    {
        var file = "Assets/Screenshots/click-at.txt";
        if (!File.Exists(file)) { Debug.LogWarning("[DSH] click-at.txt missing"); return; }
        var raw = File.ReadAllText(file).Trim().Trim('\uFEFF');
        var parts = raw.Split(new[] { ',', ' ' }, StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length < 2) { Debug.LogWarning("[DSH] click-at.txt needs x,y"); return; }
        float x, y;
        if (!float.TryParse(parts[0], out x) || !float.TryParse(parts[1], out y))
        {
            Debug.LogWarning("[DSH] click-at.txt invalid: " + raw);
            return;
        }
        var es = UnityEngine.EventSystems.EventSystem.current;
        if (es == null) { Debug.LogWarning("[DSH] no EventSystem"); return; }
        var ped = new UnityEngine.EventSystems.PointerEventData(es)
        {
            position = new Vector2(x, y),
            pressPosition = new Vector2(x, y),
            button = UnityEngine.EventSystems.PointerEventData.InputButton.Left
        };
        var results = new System.Collections.Generic.List<UnityEngine.EventSystems.RaycastResult>();
        es.RaycastAll(ped, results);
        if (results.Count == 0) { Debug.LogWarning("[DSH] click-at no hit: " + raw); return; }
        var target = results[0].gameObject;
        var go = target;
        UnityEngine.EventSystems.ExecuteEvents.ExecuteHierarchy(target, ped, UnityEngine.EventSystems.ExecuteEvents.pointerClickHandler);
        Debug.Log("[DSH] clicked-at: " + raw + " -> " + GetPath(go) + " (depth " + results.Count + ")");
    }

    static GameObject _dragTarget;
    static Vector2 _dragLast;
    static bool _dragActive;

    // 模拟摇杆拖拽：Assets/Screenshots/drag-at.txt 写 x1,y1,x2,y2（屏幕坐标，原点左下）。
    // 按下起点后拖到终点，方向保持到 Tools/DSH/Drag Release 松手。
    [MenuItem("Tools/DSH/Drag At File")]
    public static void DragAtFile()
    {
        var file = "Assets/Screenshots/drag-at.txt";
        if (!File.Exists(file)) { Debug.LogWarning("[DSH] drag-at.txt missing"); return; }
        var raw = File.ReadAllText(file).Trim().Trim('\uFEFF');
        var parts = raw.Split(new[] { ',', ' ' }, StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length < 4) { Debug.LogWarning("[DSH] drag-at.txt needs x1,y1,x2,y2"); return; }
        float x1, y1, x2, y2;
        if (!float.TryParse(parts[0], out x1) || !float.TryParse(parts[1], out y1)
                || !float.TryParse(parts[2], out x2) || !float.TryParse(parts[3], out y2))
        {
            Debug.LogWarning("[DSH] drag-at.txt invalid: " + raw);
            return;
        }
        var es = UnityEngine.EventSystems.EventSystem.current;
        if (es == null) { Debug.LogWarning("[DSH] no EventSystem"); return; }
        var start = new Vector2(x1, y1);
        var end = new Vector2(x2, y2);
        var ped = new UnityEngine.EventSystems.PointerEventData(es)
        {
            position = start,
            pressPosition = start,
            button = UnityEngine.EventSystems.PointerEventData.InputButton.Left
        };
        var results = new System.Collections.Generic.List<UnityEngine.EventSystems.RaycastResult>();
        es.RaycastAll(ped, results);
        if (results.Count == 0) { Debug.LogWarning("[DSH] drag-at no hit: " + raw); return; }
        _dragTarget = results[0].gameObject;
        UnityEngine.EventSystems.ExecuteEvents.ExecuteHierarchy(_dragTarget, ped, UnityEngine.EventSystems.ExecuteEvents.pointerDownHandler);
        UnityEngine.EventSystems.ExecuteEvents.ExecuteHierarchy(_dragTarget, ped, UnityEngine.EventSystems.ExecuteEvents.initializePotentialDrag);
        ped.dragging = true;
        ped.position = end;
        ped.delta = end - start;
        UnityEngine.EventSystems.ExecuteEvents.ExecuteHierarchy(_dragTarget, ped, UnityEngine.EventSystems.ExecuteEvents.beginDragHandler);
        UnityEngine.EventSystems.ExecuteEvents.ExecuteHierarchy(_dragTarget, ped, UnityEngine.EventSystems.ExecuteEvents.dragHandler);
        _dragLast = end;
        _dragActive = true;
        Debug.Log("[DSH] drag-at: " + raw + " -> " + GetPath(_dragTarget));
    }

    [MenuItem("Tools/DSH/Drag Release")]
    public static void DragRelease()
    {
        if (!_dragActive || _dragTarget == null) { Debug.LogWarning("[DSH] drag release: nothing active"); return; }
        var es = UnityEngine.EventSystems.EventSystem.current;
        var ped = new UnityEngine.EventSystems.PointerEventData(es)
        {
            position = _dragLast,
            pressPosition = _dragLast,
            button = UnityEngine.EventSystems.PointerEventData.InputButton.Left
        };
        UnityEngine.EventSystems.ExecuteEvents.ExecuteHierarchy(_dragTarget, ped, UnityEngine.EventSystems.ExecuteEvents.pointerUpHandler);
        UnityEngine.EventSystems.ExecuteEvents.ExecuteHierarchy(_dragTarget, ped, UnityEngine.EventSystems.ExecuteEvents.endDragHandler);
        _dragActive = false;
        _dragTarget = null;
        Debug.Log("[DSH] drag released");
    }

    // ---- 战斗自动入住：读棋盘/实体串，BFS 找最近洞府核心，用摇杆拖动模拟真人抢房 ----
    static PangMenBattleBoard _autoBoard;
    static bool _autoWalking;
    static float _autoEndAt;
    static float _autoNextTick;
    static System.Collections.Generic.List<Vector2Int> _autoPath;
    static int _autoPathIdx;
    static Vector2 _autoJoyStart;
    static Vector2Int _autoTarget;
    static System.Collections.Generic.HashSet<int> _autoTried = new System.Collections.Generic.HashSet<int>();
    static float _autoStartAt;
    static int _autoCols;
    static Vector2 _autoLastPos;
    static float _autoStuckSince;
    static float _autoVerifyAt;

    // H5 入住后 HUD 的房间文本会从「未入住」变为「洞府 N」；用它确认真的抢到房，而不是站在已被抢的核心上
    static bool HumanRoomOwned()
    {
        var go = FindGO("GameFramework2D/UI/UIContainer/Normal/PangMenBattle/Hud/RoomText");
        if (go == null) return false;
        var tmp = go.GetComponent<TextMeshProUGUI>();
        return tmp != null && !string.IsNullOrEmpty(tmp.text) && tmp.text != "未入住";
    }

    [MenuItem("Tools/DSH/Battle Auto Enter")]
    public static void BattleAutoEnter()
    {
        var board = UnityEngine.Object.FindObjectOfType<PangMenBattleBoard>();
        if (board == null) { Debug.LogWarning("[DSH] auto-enter: no board"); return; }
        if (_autoBoard != board) { _autoTried.Clear(); }
        var t = typeof(PangMenBattleBoard);
        const BindingFlags F = BindingFlags.NonPublic | BindingFlags.Instance;
        var cells = (string)t.GetField("_cells", F).GetValue(board);
        var rows = (int)t.GetField("_rows", F).GetValue(board);
        var cols = (int)t.GetField("_cols", F).GetValue(board);
        _autoCols = cols;
        var entities = (string)t.GetField("_entities", F).GetValue(board);
        if (string.IsNullOrEmpty(cells) || rows <= 0 || cols <= 0) { Debug.LogWarning("[DSH] auto-enter: grid empty"); return; }

        Vector2 player = new Vector2(-1f, -1f);
        foreach (var part in (entities ?? "").Split(';'))
        {
            var f = part.Split(',');
            if (f.Length < 3) continue;
            if (f[2] == "P")
            {
                player = new Vector2(float.Parse(f[0], System.Globalization.CultureInfo.InvariantCulture),
                                     float.Parse(f[1], System.Globalization.CultureInfo.InvariantCulture));
                break;
            }
        }
        if (player.x < 0f) { Debug.LogWarning("[DSH] auto-enter: player not found"); return; }

        // 其它玩家（AI）位置、门/建筑格：门与建筑不可穿行
        var ai = new System.Collections.Generic.List<Vector2>();
        var blocked = new bool[rows * cols];
        for (int i = 0; i < blocked.Length; i++) blocked[i] = cells[i] == '1';
        foreach (var part in (entities ?? "").Split(';'))
        {
            var f = part.Split(',');
            if (f.Length < 3) continue;
            float ex = float.Parse(f[0], System.Globalization.CultureInfo.InvariantCulture);
            float ey = float.Parse(f[1], System.Globalization.CultureInfo.InvariantCulture);
            if (f[2] == "p") ai.Add(new Vector2(ex, ey));
            else if (f[2] == "d" || f[2] == "b")
            {
                int ix = Mathf.FloorToInt(ex), iy = Mathf.FloorToInt(ey);
                if (ix >= 0 && iy >= 0 && ix < cols && iy < rows) blocked[iy * cols + ix] = true;
            }
        }

        // 房间是否已被入住：核心所在房间（内部 '2' + 入口 '5' + 核心 '4'）里出现门或建筑
        var taken = new bool[rows * cols];
        for (int y = 0; y < rows; y++)
        {
            for (int x = 0; x < cols; x++)
            {
                int idx = y * cols + x;
                if (cells[idx] != '4' || taken[idx]) continue;
                var seen = new bool[rows * cols];
                var rq = new System.Collections.Generic.Queue<int>();
                rq.Enqueue(idx); seen[idx] = true;
                bool owned = false;
                while (rq.Count > 0)
                {
                    int cur = rq.Dequeue();
                    if (blocked[cur]) owned = true;
                    int cx0 = cur % cols, cy0 = cur / cols;
                    for (int k = 0; k < 4; k++)
                    {
                        int nx = cx0 + (k == 0 ? 1 : k == 1 ? -1 : 0);
                        int ny = cy0 + (k == 2 ? 1 : k == 3 ? -1 : 0);
                        if (nx < 0 || ny < 0 || nx >= cols || ny >= rows) continue;
                        int ni = ny * cols + nx;
                        if (seen[ni]) continue;
                        char c = cells[ni];
                        if (c != '2' && c != '4' && c != '5') continue;
                        seen[ni] = true;
                        rq.Enqueue(ni);
                    }
                }
                if (owned)
                {
                    for (int i = 0; i < seen.Length; i++) if (seen[i]) taken[i] = true;
                }
            }
        }

        // 候选核心：未试过、未入住；按“离我近 + 比 AI 近”打分
        var cand = new System.Collections.Generic.List<System.Collections.Generic.KeyValuePair<float, Vector2Int>>();
        for (int y = 0; y < rows; y++)
        {
            for (int x = 0; x < cols; x++)
            {
                int idx = y * cols + x;
                if (cells[idx] != '4' || taken[idx] || _autoTried.Contains(idx)) continue;
                float our = Vector2.Distance(player, new Vector2(x + 0.5f, y + 0.5f));
                float nearAi = float.MaxValue;
                foreach (var a in ai) nearAi = Mathf.Min(nearAi, Vector2.Distance(a, new Vector2(x + 0.5f, y + 0.5f)));
                float score = our + (nearAi < our ? (our - nearAi) * 2f : 0f);
                cand.Add(new System.Collections.Generic.KeyValuePair<float, Vector2Int>(score, new Vector2Int(x, y)));
            }
        }
        cand.Sort((p1, p2) => p1.Key.CompareTo(p2.Key));
        {
            var sbCand = new StringBuilder();
            for (int y = 0; y < rows; y++)
            {
                for (int x = 0; x < cols; x++)
                {
                    int idx = y * cols + x;
                    if (cells[idx] != '4') continue;
                    sbCand.Append(x + "," + y + (taken[idx] ? "T" : "") + (_autoTried.Contains(idx) ? "X" : "") + " ");
                }
            }
            Debug.Log("[DSH] auto-enter cores: " + sbCand + " ai=" + ai.Count + " cand=" + cand.Count);
        }

        int sx = Mathf.FloorToInt(player.x), sy = Mathf.FloorToInt(player.y);
        int startIdx = sy * cols + sx;
        int[] prev = null;
        int goalIdx = -1;
        int bestX = -1, bestY = -1;
        foreach (var c in cand)
        {
            int gx = c.Value.x, gy = c.Value.y;
            var pr = new int[rows * cols];
            for (int i = 0; i < pr.Length; i++) pr[i] = -2;
            var queue = new System.Collections.Generic.Queue<int>();
            pr[startIdx] = -1;
            queue.Enqueue(startIdx);
            int gi = gy * cols + gx;
            while (queue.Count > 0)
            {
                int cur = queue.Dequeue();
                if (cur == gi) break;
                int cx0 = cur % cols, cy0 = cur / cols;
                for (int k = 0; k < 4; k++)
                {
                    int nx = cx0 + (k == 0 ? 1 : k == 1 ? -1 : 0);
                    int ny = cy0 + (k == 2 ? 1 : k == 3 ? -1 : 0);
                    if (nx < 0 || ny < 0 || nx >= cols || ny >= rows) continue;
                    int ni = ny * cols + nx;
                    if (pr[ni] != -2) continue;
                    if (blocked[ni]) continue;
                    pr[ni] = cur;
                    queue.Enqueue(ni);
                }
            }
            if (pr[gi] == -2)
            {
                _autoTried.Add(gi);
                continue;
            }
            prev = pr; goalIdx = gi; bestX = gx; bestY = gy;
            break;
        }
        if (prev == null) { Debug.LogWarning("[DSH] auto-enter: no reachable room (tried=" + _autoTried.Count + ")"); return; }

        var path = new System.Collections.Generic.List<Vector2Int>();
        for (int cur = goalIdx; cur >= 0; cur = prev[cur])
        {
            path.Add(new Vector2Int(cur % cols, cur / cols));
            if (cur == startIdx) break;
        }
        path.Reverse();

        // 摇杆：按 JoystickArea 的屏幕中心按下
        var joyGo = FindGO("GameFramework2D/UI/UIContainer/Normal/PangMenBattle/JoystickArea");
        if (joyGo == null) { Debug.LogWarning("[DSH] auto-enter: no joystick"); return; }
        var rt = joyGo.GetComponent<RectTransform>();
        var es = UnityEngine.EventSystems.EventSystem.current;
        if (rt == null || es == null) { Debug.LogWarning("[DSH] auto-enter: no rect/eventsystem"); return; }
        var canvas = joyGo.GetComponentInParent<Canvas>();
        Camera uiCam = null;
        if (canvas != null && canvas.renderMode != RenderMode.ScreenSpaceOverlay) uiCam = canvas.worldCamera;
        var center = UnityEngine.RectTransformUtility.WorldToScreenPoint(uiCam, rt.position);
        var ped = new UnityEngine.EventSystems.PointerEventData(es)
        {
            position = center,
            pressPosition = center,
            button = UnityEngine.EventSystems.PointerEventData.InputButton.Left
        };
        var hits = new System.Collections.Generic.List<UnityEngine.EventSystems.RaycastResult>();
        es.RaycastAll(ped, hits);
        if (hits.Count == 0) { Debug.LogWarning("[DSH] auto-enter: joystick not hit at " + center); return; }
        var target = hits[0].gameObject;
        UnityEngine.EventSystems.ExecuteEvents.ExecuteHierarchy(target, ped, UnityEngine.EventSystems.ExecuteEvents.pointerDownHandler);
        UnityEngine.EventSystems.ExecuteEvents.ExecuteHierarchy(target, ped, UnityEngine.EventSystems.ExecuteEvents.initializePotentialDrag);

        _autoBoard = board;
        _autoPath = path;
        _autoPathIdx = 0;
        _autoJoyStart = center;
        _autoTarget = new Vector2Int(bestX, bestY);
        _dragTarget = target;
        _dragActive = true;
        _autoWalking = true;
        _autoNextTick = 0f;
        _autoLastPos = player;
        _autoStuckSince = 0f;
        _autoEndAt = Time.realtimeSinceStartup + 20f;
        EditorApplication.update += AutoWalkTick;
        Debug.Log("[DSH] auto-enter: core=" + bestX + "," + bestY + " player=" + player.x.ToString("F2") + "," + player.y.ToString("F2") + " path=" + path.Count + " joy=" + center);
    }

    static void AutoWalkTick()
    {
        if (!_autoWalking) { EditorApplication.update -= AutoWalkTick; return; }
        if (_autoBoard == null || Time.realtimeSinceStartup > _autoEndAt) { StopAutoWalk("timeout"); return; }
        if (Time.realtimeSinceStartup < _autoNextTick) return;
        _autoNextTick = Time.realtimeSinceStartup + 0.06f;
        if (HumanRoomOwned()) { StopAutoWalk("occupied"); return; }

        var t = typeof(PangMenBattleBoard);
        const BindingFlags F = BindingFlags.NonPublic | BindingFlags.Instance;
        var entities = (string)t.GetField("_entities", F).GetValue(_autoBoard);
        Vector2 player = new Vector2(-1f, -1f);
        foreach (var part in (entities ?? "").Split(';'))
        {
            var f = part.Split(',');
            if (f.Length >= 3 && f[2] == "P")
            {
                player = new Vector2(float.Parse(f[0], System.Globalization.CultureInfo.InvariantCulture),
                                     float.Parse(f[1], System.Globalization.CultureInfo.InvariantCulture));
                break;
            }
        }
        if (player.x < 0f) return;

        // 入住判定：入住后 HUD 房间文本变为「洞府 N」；站在已被抢的核心上则换下一间
        if (_autoVerifyAt > 0f)
        {
            if (Time.realtimeSinceStartup < _autoVerifyAt) return;
            _autoVerifyAt = 0f;
            if (HumanRoomOwned()) { StopAutoWalk("occupied"); return; }
            _autoTried.Add(_autoTarget.y * _autoCols + _autoTarget.x);
            StopAutoWalk("taken, retry");
            EditorApplication.delayCall += BattleAutoEnter;
            return;
        }
        float coreDist = Vector2.Distance(player, new Vector2(_autoTarget.x + 0.5f, _autoTarget.y + 0.5f));
        if (coreDist < 0.2f)
        {
            _autoVerifyAt = Time.realtimeSinceStartup + 0.5f;
            return;
        }
        if (Vector2.Distance(player, _autoLastPos) < 0.1f)
        {
            if (_autoStuckSince <= 0f) _autoStuckSince = Time.realtimeSinceStartup;
            else if (Time.realtimeSinceStartup - _autoStuckSince > 1.2f)
            {
                _autoTried.Add(_autoTarget.y * _autoCols + _autoTarget.x);
                StopAutoWalk("blocked, retry");
                return;
            }
        }
        else
        {
            _autoStuckSince = 0f;
            _autoLastPos = player;
        }
        while (_autoPathIdx < _autoPath.Count - 1
                && Vector2.Distance(player, new Vector2(_autoPath[_autoPathIdx].x + 0.5f, _autoPath[_autoPathIdx].y + 0.5f)) < 0.35f)
        {
            _autoPathIdx++;
        }
        var wp = _autoPath[_autoPathIdx];
        var dir = new Vector2(wp.x + 0.5f, wp.y + 0.5f) - player;
        if (dir.sqrMagnitude < 0.0001f) return;
        dir.Normalize();

        var es = UnityEngine.EventSystems.EventSystem.current;
        var ped = new UnityEngine.EventSystems.PointerEventData(es)
        {
            position = _autoJoyStart + new Vector2(dir.x, -dir.y) * 220f,
            pressPosition = _autoJoyStart,
            button = UnityEngine.EventSystems.PointerEventData.InputButton.Left,
            dragging = true,
            delta = new Vector2(dir.x, -dir.y) * 220f
        };
        UnityEngine.EventSystems.ExecuteEvents.ExecuteHierarchy(_dragTarget, ped, UnityEngine.EventSystems.ExecuteEvents.dragHandler);
    }

    static void StopAutoWalk(string reason)
    {
        if (!_autoWalking) return;
        _autoWalking = false;
        EditorApplication.update -= AutoWalkTick;
        if (_dragTarget != null)
        {
            var es = UnityEngine.EventSystems.EventSystem.current;
            var ped = new UnityEngine.EventSystems.PointerEventData(es)
            {
                position = _autoJoyStart,
                pressPosition = _autoJoyStart,
                button = UnityEngine.EventSystems.PointerEventData.InputButton.Left
            };
            UnityEngine.EventSystems.ExecuteEvents.ExecuteHierarchy(_dragTarget, ped, UnityEngine.EventSystems.ExecuteEvents.pointerUpHandler);
            UnityEngine.EventSystems.ExecuteEvents.ExecuteHierarchy(_dragTarget, ped, UnityEngine.EventSystems.ExecuteEvents.endDragHandler);
        }
        _dragTarget = null;
        _dragActive = false;
        Debug.Log("[DSH] auto-enter done: " + reason);
    }

    // 找出缺少 CanvasRenderer 的 Graphic（会让 GraphicRaycaster 抛异常，导致 UI 点击全失效）
    [MenuItem("Tools/DSH/Audit UI Graphics")]
    public static void AuditGraphics()
    {
        var sb = new StringBuilder();
        foreach (var g in Resources.FindObjectsOfTypeAll<Graphic>())
        {
            if (g == null || !g.gameObject.scene.IsValid()) continue;
            if (g.GetComponent<CanvasRenderer>() != null) continue;
            sb.AppendLine("NO_CANVASRENDERER " + GetPath(g.gameObject) + " active=" + g.gameObject.activeInHierarchy
                + " type=" + g.GetType().Name);
        }
        foreach (var t in Resources.FindObjectsOfTypeAll<Transform>())
        {
            if (t == null || !t.gameObject.scene.IsValid()) continue;
            if (t.name.StartsWith("Placeholder")) sb.AppendLine("PLACEHOLDER " + GetPath(t.gameObject) + " active=" + t.gameObject.activeInHierarchy);
        }
        File.WriteAllText("Assets/Screenshots/graphics-audit.txt", sb.ToString(), new UTF8Encoding(false));
        Debug.Log("[DSH] graphics audit bytes=" + sb.Length);
    }

    [MenuItem("Tools/DSH/Battle Dump Board")]
    public static void BattleDumpBoard()
    {
        var board = UnityEngine.Object.FindObjectOfType<PangMenBattleBoard>();
        if (board == null) { Debug.LogWarning("[DSH] dump board: no board"); return; }
        var t = typeof(PangMenBattleBoard);
        const BindingFlags F = BindingFlags.NonPublic | BindingFlags.Instance;
        var cells = (string)t.GetField("_cells", F).GetValue(board);
        var rows = (int)t.GetField("_rows", F).GetValue(board);
        var cols = (int)t.GetField("_cols", F).GetValue(board);
        var entities = (string)t.GetField("_entities", F).GetValue(board);
        var sb = new StringBuilder();
        sb.AppendLine("rows=" + rows + " cols=" + cols);
        for (int y = 0; y < rows; y++) sb.AppendLine(cells.Substring(y * cols, cols));
        sb.AppendLine("entities=" + entities);
        File.WriteAllText("Assets/Screenshots/board.txt", sb.ToString(), new UTF8Encoding(false));
        Debug.Log("[DSH] board dumped");
    }

    // 棋盘格点击：board-click.txt 写 "x,y"（地图格），按 RawImage uvRect 换算成屏幕坐标并点击
    // 点击玩家当前洞府里离自己最近的可建造格（'2'），用于开建造/升级面板
    [MenuItem("Tools/DSH/Battle Click Own Slot")]
    public static void BattleClickOwnSlot()
    {
        var board = UnityEngine.Object.FindObjectOfType<PangMenBattleBoard>();
        if (board == null) { Debug.LogWarning("[DSH] own-slot: no board"); return; }
        var t = typeof(PangMenBattleBoard);
        const BindingFlags F = BindingFlags.NonPublic | BindingFlags.Instance;
        var cells = (string)t.GetField("_cells", F).GetValue(board);
        var rows = (int)t.GetField("_rows", F).GetValue(board);
        var cols = (int)t.GetField("_cols", F).GetValue(board);
        var entities = (string)t.GetField("_entities", F).GetValue(board);
        if (string.IsNullOrEmpty(cells) || rows <= 0 || cols <= 0) { Debug.LogWarning("[DSH] own-slot: grid empty"); return; }
        int px = -1, py = -1;
        foreach (var part in (entities ?? "").Split(';'))
        {
            var f = part.Split(',');
            if (f.Length >= 3 && f[2] == "P")
            {
                px = Mathf.FloorToInt(float.Parse(f[0], System.Globalization.CultureInfo.InvariantCulture));
                py = Mathf.FloorToInt(float.Parse(f[1], System.Globalization.CultureInfo.InvariantCulture));
                break;
            }
        }
        if (px < 0) { Debug.LogWarning("[DSH] own-slot: no P entity"); return; }
        int bx = -1, by = -1;
        for (int r = 1; r <= 8 && bx < 0; r++)
        {
            for (int dy = -r; dy <= r && bx < 0; dy++)
            {
                for (int dx = -r; dx <= r; dx++)
                {
                    if (Mathf.Max(Mathf.Abs(dx), Mathf.Abs(dy)) != r) continue;
                    int x = px + dx, y = py + dy;
                    if (x < 0 || y < 0 || x >= cols || y >= rows) continue;
                    if (cells[y * cols + x] == '2') { bx = x; by = y; break; }
                }
            }
        }
        if (bx < 0) { Debug.LogWarning("[DSH] own-slot: no slot near player"); return; }
        File.WriteAllText("Assets/Screenshots/board-click.txt", bx + "," + by);
        Debug.Log("[DSH] own-slot: click " + bx + "," + by + " from player " + px + "," + py);
        BattleClickCell();
    }

    [MenuItem("Tools/DSH/Battle Click Cell")]
    public static void BattleClickCell()
    {
        var file = "Assets/Screenshots/board-click.txt";
        if (!File.Exists(file)) { Debug.LogWarning("[DSH] board-click.txt missing"); return; }
        var raw = File.ReadAllText(file).Trim().Trim('\uFEFF');
        var parts = raw.Split(new[] { ',', ' ' }, StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length < 2) { Debug.LogWarning("[DSH] board-click.txt needs x,y"); return; }
        int cx, cy;
        if (!int.TryParse(parts[0], out cx) || !int.TryParse(parts[1], out cy)) { Debug.LogWarning("[DSH] board-click.txt invalid: " + raw); return; }
        var board = UnityEngine.Object.FindObjectOfType<PangMenBattleBoard>();
        if (board == null) { Debug.LogWarning("[DSH] board-click: no board"); return; }
        var t = typeof(PangMenBattleBoard);
        const BindingFlags F = BindingFlags.NonPublic | BindingFlags.Instance;
        var image = (RawImage)t.GetField("_image", F).GetValue(board);
        var rows = (int)t.GetField("_rows", F).GetValue(board);
        var cols = (int)t.GetField("_cols", F).GetValue(board);
        if (image == null || rows <= 0 || cols <= 0) { Debug.LogWarning("[DSH] board-click: no image/grid"); return; }
        var rt = image.rectTransform;
        var canvas = rt.GetComponentInParent<Canvas>();
        Camera cam = null;
        if (canvas != null && canvas.renderMode != RenderMode.ScreenSpaceOverlay) cam = canvas.worldCamera;
        Rect uv = image.uvRect;
        float uu = ((cx + 0.5f) / cols - uv.x) / uv.width;
        float vv = ((1f - (cy + 0.5f) / rows) - uv.y) / uv.height;
        Vector2 local = new Vector2(rt.rect.xMin + uu * rt.rect.width, rt.rect.yMin + vv * rt.rect.height);
        Vector2 screen = UnityEngine.RectTransformUtility.WorldToScreenPoint(cam, rt.TransformPoint(local));
        var es = UnityEngine.EventSystems.EventSystem.current;
        if (es == null) { Debug.LogWarning("[DSH] board-click: no EventSystem"); return; }
        var ped = new UnityEngine.EventSystems.PointerEventData(es)
        {
            position = screen,
            pressPosition = screen,
            button = UnityEngine.EventSystems.PointerEventData.InputButton.Left
        };
        // 编辑器里 TopMost/UICommonMessageBar 有缺失 Prefab 的占位 Graphic，GraphicRaycaster 会抛异常；
        // 直接对 Board 发 pointerClick，效果同真实点击（Lua 侧仍用 eventData.position 做 PickCell）。
        var target = FindGO("GameFramework2D/UI/UIContainer/Normal/PangMenBattle/Board");
        if (target == null) { Debug.LogWarning("[DSH] board-click: Board not found"); return; }
        // Unity 的 pressEventCamera 由 pointerPressRaycast.module.eventCamera 推导；必须补上，否则 Lua 侧 PickCell 拿到 null 相机会点偏
        var raycaster = canvas != null ? canvas.GetComponent<GraphicRaycaster>() : null;
        if (raycaster != null)
        {
            ped.pointerPressRaycast = new UnityEngine.EventSystems.RaycastResult
            {
                gameObject = target,
                module = raycaster,
                screenPosition = screen,
                worldPosition = rt.TransformPoint(local),
                worldNormal = Vector3.back,
                distance = 0f
            };
            ped.pointerPress = target;
        }
        var diag = "renderMode=" + (canvas != null ? canvas.renderMode.ToString() : "null") + " cam=" + (cam != null ? cam.name : "null")
            + " pickCam=" + board.PickCell(screen, cam) + " pickNull=" + board.PickCell(screen, null)
            + " pressCam=" + (ped.pressEventCamera != null ? ped.pressEventCamera.name : "null");
        var allBoards = UnityEngine.Object.FindObjectsOfType<PangMenBattleBoard>();
        var centerScreen = UnityEngine.RectTransformUtility.WorldToScreenPoint(cam, rt.TransformPoint(rt.rect.center));
        diag += " uvNow=" + image.uvRect + " rect=" + rt.rect + " boardCenter=" + centerScreen
            + " pickCenter=" + board.PickCell(centerScreen, cam) + " boards=" + allBoards.Length
            + " active=" + board.gameObject.activeInHierarchy + " boardPath=" + GetPath(board.gameObject);
        var trig = target.GetComponent<UIEventTrigger>();
        diag += " trig=" + (trig != null) + " cb=" + (trig != null && trig.onPointerClick != null) + " enabled=" + (trig != null && trig.enabled);
        Debug.Log("[DSH] board-click-diag: " + diag);
        if (trig != null) trig.OnPointerClick(ped);
        else UnityEngine.EventSystems.ExecuteEvents.ExecuteHierarchy(target, ped, UnityEngine.EventSystems.ExecuteEvents.pointerClickHandler);
        Debug.Log("[DSH] board-click: cell=" + raw + " screen=" + screen + " uv=" + uv + " -> " + GetPath(target));
    }

    // 通用文本快照：窗口名写在 Assets/Screenshots/dump-window.txt，输出该窗口下所有可见 TMP 文本
    [MenuItem("Tools/DSH/Dump Window Texts")]
    public static void DumpWindowTexts()
    {
        var file = "Assets/Screenshots/dump-window.txt";
        if (!File.Exists(file)) { Debug.LogWarning("[DSH] dump-window.txt missing"); return; }
        var windowName = File.ReadAllText(file).Trim().Trim('\uFEFF');
        GameObject root = null;
        foreach (var go in Resources.FindObjectsOfTypeAll<GameObject>())
        {
            if (go == null || !go.scene.IsValid()) continue;
            if (go.name == windowName && go.transform.parent != null
                    && go.transform.parent.name == "Normal")
            {
                root = go;
                break;
            }
        }
        if (root == null) { Debug.LogWarning("[DSH] window not found: " + windowName); return; }
        WriteWindowTexts(root, windowName);
        Debug.Log("[DSH] window texts dumped: " + windowName);
    }

    [MenuItem("Tools/DSH/Dump Top Window Texts")]
    public static void DumpTopWindowTexts()
    {
        var normal = FindGO("GameFramework2D/UI/UIContainer/Normal");
        if (normal == null) { Debug.LogWarning("[DSH] Normal not found"); return; }
        GameObject root = null;
        for (int i = 0; i < normal.transform.childCount; i++)
        {
            var c = normal.transform.GetChild(i);
            if (c.gameObject.activeInHierarchy) root = c.gameObject;
        }
        if (root == null) { Debug.LogWarning("[DSH] no active window"); return; }
        WriteWindowTexts(root, root.name);
        Debug.Log("[DSH] top window texts dumped: " + root.name);
    }

    static void WriteWindowTexts(GameObject root, string windowName)
    {
        var sb = new StringBuilder();
        sb.AppendLine("window=" + windowName + " active=" + root.activeInHierarchy);
        foreach (var t in root.GetComponentsInChildren<TMP_Text>(true))
        {
            if (t == null) continue;
            var p = GetPath(t.gameObject);
            var cut = p.IndexOf(windowName, StringComparison.Ordinal);
            if (cut >= 0) p = p.Substring(cut + windowName.Length).TrimStart('/');
            sb.AppendLine(p + " | active=" + t.gameObject.activeInHierarchy + " | " + (t.text ?? "").Replace("\n", "\\n"));
        }
        File.WriteAllText("Assets/Screenshots/window-texts.txt", sb.ToString(), new UTF8Encoding(false));
    }

    [MenuItem("Tools/DSH/Toggle MessageBar")]
    public static void ToggleMessageBar()
    {
        var go = FindGO("GameFramework2D/UI/UIContainer/TopMost/UICommonMessageBar");
        if (go == null) { Debug.LogWarning("[DSH] message bar not found"); return; }
        go.SetActive(!go.activeSelf);
        Debug.Log("[DSH] message bar active=" + go.activeSelf);
    }

    static void ClickButton(string path)
    {
        var go = FindGO(path);
        if (go == null) { Debug.LogWarning("[DSH] not found: " + path); return; }
        if (!go.activeInHierarchy) { Debug.LogWarning("[DSH] inactive: " + path); return; }
        var btn = go.GetComponent<Button>();
        if (btn == null) { Debug.LogWarning("[DSH] no Button: " + path); return; }
        btn.onClick.Invoke();
        Debug.Log("[DSH] clicked: " + path);
    }

    static GameObject FindGO(string path)
    {
        foreach (var go in Resources.FindObjectsOfTypeAll<GameObject>())
        {
            if (go == null || !go.scene.IsValid()) continue;
            if (GetPath(go) == path) return go;
        }
        return null;
    }

    static string GetPath(GameObject go)
    {
        var t = go.transform;
        var s = t.name;
        while (t.parent != null)
        {
            t = t.parent;
            s = t.name + "/" + s;
        }
        return s;
    }

    static void TrySetGameViewSize(int width, int height, string label)
    {
        try
        {
            var asm = typeof(Editor).Assembly;
            var sizesType = asm.GetType("UnityEditor.GameViewSizes");
            var sizeType = asm.GetType("UnityEditor.GameViewSize");
            var sizeTypeEnum = asm.GetType("UnityEditor.GameViewSizeType");
            if (sizesType == null || sizeType == null || sizeTypeEnum == null) { Debug.LogWarning("[DSH] GameView types not found"); return; }

            var singleton = typeof(ScriptableSingleton<>).MakeGenericType(sizesType);
            var instance = singleton.GetProperty("instance").GetValue(null);
            var currentGroup = sizesType.GetProperty("currentGroup", BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic).GetValue(instance);
            var groupType = currentGroup.GetType();
            int before = (int)groupType.GetMethod("GetTotalCount").Invoke(currentGroup, null);

            var ctor = sizeType.GetConstructor(new[] { sizeTypeEnum, typeof(int), typeof(int), typeof(string) });
            var size = ctor.Invoke(new object[] { Enum.Parse(sizeTypeEnum, "FixedResolution"), width, height, label });
            groupType.GetMethod("AddCustomSize").Invoke(currentGroup, new[] { size });

            var sel = sizesType.GetProperty("selectedSizeIndex", BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);
            if (sel != null) sel.SetValue(instance, before);

            var gvType = asm.GetType("UnityEditor.GameView");
            if (gvType != null)
            {
                var cb = gvType.GetMethod("SizeSelectionCallback", BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);
                foreach (var obj in Resources.FindObjectsOfTypeAll(gvType))
                {
                    if (cb != null) cb.Invoke(obj, new object[] { before, null });
                    var ew = obj as EditorWindow;
                    if (ew != null) ew.Repaint();
                }
            }
            Debug.Log("[DSH] Game view size set: " + label);
        }
        catch (Exception e)
        {
            Debug.LogWarning("[DSH] set Game view size failed: " + e.Message);
        }
    }

}
