/**
 * [INPUT]: 依赖 UnityEditor 的 EditorWindow/Selection/EditorPrefs,依赖识别请求、RecognizeTree、RecognizeBoxDrag 与 RecognizeProjectFile
 * [OUTPUT]: 对外提供菜单 Tools/UI/识图生成 UI,OpenProject 供双击 .uirecognize 恢复标注,以及 ReplaceImage 供风格图写回
 * [POS]: UIRecognize 的编辑器入口,左栏画原图和绿框,选中后可拖动/缩放;右栏可增加/删除节点、拖拽层级;工具栏「参考图」打开风格生图;不生成 prefab 或 Lua
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.Collections.Generic;
using System.IO;
using UnityEditor;
using UnityEngine;

/// <summary>
/// 识图标注窗口。识别结果停在绿框和树上,保存为 .uirecognize 项目文件。
/// </summary>
public sealed class UIRecognizeWindow : EditorWindow
{
    const string DragKey = "uirecognize-node";
    const string NameFieldControl = "uirecognize-name";
    const string TextFieldControl = "uirecognize-text";
    static readonly Color NormalBox = new Color(0.25f, 0.6f, 1f, 1f);
    static readonly Color SelectedBox = new Color(0.2f, 0.9f, 0.35f, 1f);
    static GUIStyle templateRowStyle;

    string note = string.Empty;
    string status = "选中一张 png / jpg,或打开已有标注。";
    string projectPath = string.Empty;
    string imageGuid = string.Empty;
    string selectedId = string.Empty;
    Texture2D image;
    int imageWidth;
    int imageHeight;
    bool busy;
    Vector2 treeScroll;
    RecognizeTree tree = RecognizeTree.FromElements(null, "原图", 0, 0);
    RecognizeBoxDrag boxDrag = new RecognizeBoxDrag();
    UIRecognizeCatalog catalog;

    [MenuItem("Tools/UI/识图生成 UI")]
    public static void Open()
    {
        var window = GetWindow<UIRecognizeWindow>("识图标注");
        window.minSize = new Vector2(860f, 560f);
    }

    public static void OpenProject(string path)
    {
        var window = GetWindow<UIRecognizeWindow>("识图标注");
        window.LoadProject(path);
    }

    void OnEnable()
    {
        catalog = UIRecognizeCatalogFactory.EnsureDefaultAsset();
    }

    void OnDisable()
    {
        EditorHttpPump.Abort();
        boxDrag.Abort();
        busy = false;
    }

    public override void SaveChanges()
    {
        if (string.IsNullOrEmpty(projectPath))
        {
            projectPath = EditorUtility.SaveFilePanelInProject(
                "保存标注", "标注", "uirecognize", "选择标注项目文件的位置", "Assets/Editor/UIRecognize");
        }

        if (string.IsNullOrEmpty(projectPath))
        {
            return;
        }

        var project = new RecognizeProject
        {
            Path = projectPath,
            ImageGuid = imageGuid,
            ImageWidth = imageWidth,
            ImageHeight = imageHeight,
            SelectedId = selectedId,
        };
        foreach (var node in tree.Nodes)
        {
            project.Nodes.Add(node);
        }

        RecognizeProjectFile.Save(projectPath, project);
        AssetDatabase.ImportAsset(projectPath);
        hasUnsavedChanges = false;
        base.SaveChanges();
    }

    void OnGUI()
    {
        // 放在最前面:属性区的控件一旦绘制就会占住键盘事件,这里先把 Delete 收掉。
        HandleTreeShortcuts();
        DrawToolbar();
        var left = new Rect(0f, 36f, position.width * 0.58f, position.height - 68f);
        var right = new Rect(left.xMax + 4f, 36f, position.width - left.width - 8f, left.height);
        if (image == null)
        {
            UseProjectSelection();
        }

        DrawImage(left);
        HandleImageDrop(left);
        DrawTree(right);
        GUILayout.BeginArea(new Rect(0f, position.height - 28f, position.width, 24f));
        EditorGUILayout.LabelField(status);
        GUILayout.EndArea();
    }

    void HandleImageDrop(Rect area)
    {
        var current = Event.current;
        if (!area.Contains(current.mousePosition))
        {
            return;
        }

        if (current.type != EventType.DragUpdated && current.type != EventType.DragPerform)
        {
            return;
        }

        var texture = DraggedTexture();
        if (texture == null)
        {
            return;
        }

        DragAndDrop.visualMode = DragAndDropVisualMode.Copy;
        if (current.type == EventType.DragPerform)
        {
            DragAndDrop.AcceptDrag();
            AssignImage(texture);
        }

        current.Use();
    }

    static Texture2D DraggedTexture()
    {
        if (DragAndDrop.objectReferences == null)
        {
            return null;
        }

        foreach (var reference in DragAndDrop.objectReferences)
        {
            var texture = reference as Texture2D;
            if (texture == null)
            {
                continue;
            }

            var extension = Path.GetExtension(AssetDatabase.GetAssetPath(texture)).ToLowerInvariant();
            if (extension == ".png" || extension == ".jpg" || extension == ".jpeg")
            {
                return texture;
            }
        }

        return null;
    }

    void AssignImage(Texture2D selected)
    {
        if (selected == null || selected == image)
        {
            return;
        }

        var path = AssetDatabase.GetAssetPath(selected);
        var extension = Path.GetExtension(path).ToLowerInvariant();
        if (extension != ".png" && extension != ".jpg" && extension != ".jpeg")
        {
            return;
        }

        image = selected;
        imageWidth = selected.width;
        imageHeight = selected.height;
        imageGuid = AssetDatabase.AssetPathToGUID(path);
        ResetTree(selected.name, selected.width, selected.height);
        hasUnsavedChanges = false;
        boxDrag.Abort();
    }

    /// <summary>
    /// 风格生图写回。换成新图并清空框和层级，原图文件不动。
    /// </summary>
    public void ReplaceImage(Texture2D selected)
    {
        if (selected == null)
        {
            return;
        }

        var path = AssetDatabase.GetAssetPath(selected);
        image = selected;
        imageWidth = selected.width;
        imageHeight = selected.height;
        imageGuid = AssetDatabase.AssetPathToGUID(path);
        ResetTree(selected.name, selected.width, selected.height);
        boxDrag.Abort();
        MarkDirty();
        status = "已换成风格图，识别结果已清空。";
        Repaint();
    }

    void ResetTree(string imageName, int width, int height)
    {
        tree = RecognizeTree.FromElements(null, imageName, width, height, catalog);
        selectedId = string.Empty;
    }

    void UseProjectSelection()
    {
        if (image == null)
        {
            AssignImage(Selection.activeObject as Texture2D);
        }
    }

    void DrawToolbar()
    {
        using (new EditorGUILayout.HorizontalScope())
        {
            if (GUILayout.Button("打开", GUILayout.Width(60f)))
            {
                OpenFromDialog();
            }

            if (GUILayout.Button("保存", GUILayout.Width(60f)))
            {
                SaveChanges();
            }

            if (GUILayout.Button("模型", GUILayout.Width(60f)))
            {
                ModelSettingsWindow.Open();
            }

            using (new EditorGUI.DisabledScope(!CanOpenStyle()))
            {
                if (GUILayout.Button("参考图", GUILayout.Width(60f)))
                {
                    OpenStyle();
                }
            }

            using (new EditorGUI.DisabledScope(!CanSlice()))
            {
                if (GUILayout.Button("切图", GUILayout.Width(60f)))
                {
                    Slice();
                }
            }

            note = EditorGUILayout.TextField(note);
            using (new EditorGUI.DisabledScope(busy || tree.Nodes.Count <= 1))
            {
                if (GUILayout.Button("清空", GUILayout.Width(60f)))
                {
                    ClearAnnotations();
                }
            }

            using (new EditorGUI.DisabledScope(busy || image == null))
            {
                if (GUILayout.Button(busy ? "识别中..." : "识别", GUILayout.Width(80f)))
                {
                    StartRecognize();
                }
            }
        }

        titleContent = new GUIContent(FileName() + (hasUnsavedChanges ? "*" : string.Empty));
    }

    bool CanOpenStyle()
    {
        return image != null && !busy && HasStyleSource(tree);
    }

    static bool HasStyleSource(RecognizeTree source)
    {
        var nodes = source == null ? null : source.Nodes;
        if (nodes == null)
        {
            return false;
        }

        for (var i = 0; i < nodes.Count; i++)
        {
            var node = nodes[i];
            if (node != null && node.id != RecognizeTree.RootId && !node.isTemplate)
            {
                return true;
            }
        }

        return false;
    }

    void OpenStyle()
    {
        string error;
        var snapshot = StyleSnapshot.Capture(
            image, imageWidth, imageHeight, imageGuid, tree.Nodes, catalog, out error);
        if (snapshot == null)
        {
            status = error;
            EditorUtility.DisplayDialog("无法打开参考图", error, "确定");
            return;
        }

        StyleReferenceWindow.Open(snapshot);
    }

    bool CanSlice()
    {
        return image != null && !busy && SlicePlan.Build(tree.Nodes, imageWidth, imageHeight, "Assets", "image").Count > 0;
    }

    void Slice()
    {
        var source = SliceWriter.LoadSource(image);
        if (source == null)
        {
            status = "原图无法读取";
            return;
        }

        var directory = string.IsNullOrEmpty(imageGuid) ? "Assets" : Path.GetDirectoryName(AssetDatabase.GUIDToAssetPath(imageGuid));
        var items = SlicePlan.Build(tree.Nodes, source.width, source.height, directory, image.name);
        var writer = new SliceWriter(items, source, message =>
        {
            status = message;
            Repaint();
        });
        writer.Run();
    }

    void DrawImage(Rect area)
    {
        GUI.Box(area, GUIContent.none);
        if (image == null)
        {
            GUI.Label(area, "找不到原图。请选中 png / jpg，或从 Project 拖进来。");
            return;
        }

        var dest = Fit(area, image.width, image.height);
        GUI.DrawTexture(dest, image, ScaleMode.ScaleToFit);
        foreach (var node in tree.Nodes)
        {
            if (node.id == RecognizeTree.RootId || node.isTemplate)
            {
                continue;
            }

            var selected = node.id == selectedId;
            var color = selected ? SelectedBox : NormalBox;
            Handles.color = color;
            var rect = RecognizeBoxDrag.ToScreen(dest, node);
            if (node.isUnknown)
            {
                DrawDashed(rect, color);
            }
            else
            {
                Handles.DrawSolidRectangleWithOutline(rect, new Color(0f, 0f, 0f, 0f), color);
            }

            if (selected)
            {
                Handles.DrawAAPolyLine(3f, Corner(rect));
                if (!busy)
                {
                    boxDrag.DrawHandles(rect);
                }
            }
        }

        bool changed;
        if (boxDrag.HandleEvent(dest, tree, ref selectedId, busy, out changed))
        {
            if (changed)
            {
                MarkDirty();
            }

            Repaint();
        }
    }

    void DrawTree(Rect area)
    {
        GUI.Box(area, GUIContent.none);
        GUILayout.BeginArea(area);
        treeScroll = EditorGUILayout.BeginScrollView(treeScroll);
        var root = tree.Find(RecognizeTree.RootId);
        if (root != null)
        {
            DrawRow(root, 0);
            if (root.expanded)
            {
                DrawRows(RecognizeTree.RootId, 1);
            }
        }

        EditorGUILayout.EndScrollView();
        DrawInspector();
        GUILayout.EndArea();
    }

    void DrawRows(string parentId, int depth)
    {
        foreach (var node in tree.Children(parentId))
        {
            DrawRow(node, depth);
        }
    }

    void DrawRow(RecognizeNode node, int depth)
    {
        var row = GUILayoutUtility.GetRect(20f, 20f);
        if (node.id == selectedId)
        {
            EditorGUI.DrawRect(row, new Color(0.2f, 0.45f, 0.25f, 0.35f));
        }

        var label = new Rect(row.x + depth * 16f, row.y, row.width, row.height);
        var children = tree.Children(node.id);
        if (children.Count > 0 && GUI.Button(new Rect(label.x, label.y, 16f, 16f), node.expanded ? "▾" : "▸", EditorStyles.label))
        {
            node.expanded = !node.expanded;
            MarkDirty();
        }

        var style = node.isTemplate ? TemplateRowStyle() : EditorStyles.label;
        GUI.Label(new Rect(label.x + 18f, label.y, label.width - 18f, label.height),
            node.name + "   " + TypeLabel(node), style);
        if (!node.isTemplate)
        {
            HandleRow(row, node);
        }

        if (node.id != RecognizeTree.RootId && node.expanded)
        {
            DrawRows(node.id, depth + 1);
        }
    }

    /// <summary>
    /// 选中节点后按 Delete 删除。Mac 的 Delete 键发 Backspace,Windows 发 Delete,两个都收。
    /// 属性区正在输入时(keyboardControl 非 0)不拦,否则退格删不了字符。
    /// </summary>
    void HandleTreeShortcuts()
    {
        var current = Event.current;
        if (current.type != EventType.KeyDown || string.IsNullOrEmpty(selectedId))
        {
            return;
        }

        if (current.keyCode != KeyCode.Delete && current.keyCode != KeyCode.Backspace)
        {
            return;
        }

        // 只有焦点确实在名称/文案输入框时才放行按键(退格要删字符)。
        // 不能用 GUIUtility.keyboardControl != 0 判断:它是「当前键盘控件 id」,
        // 属性区的 Slider 与 TextField 每帧都申请 id,那个条件会把删除全拦下。
        var focused = GUI.GetNameOfFocusedControl();
        if (focused == NameFieldControl || focused == TextFieldControl
            || (!string.IsNullOrEmpty(focused) && focused.StartsWith(RecognizeBoxDrag.RectFieldPrefix)))
        {
            return;
        }

        // 删不动的(根、模板节点)不吞事件,留给其他控件处理。
        if (!tree.Remove(selectedId))
        {
            return;
        }

        selectedId = string.Empty;
        MarkDirty();
        current.Use();
        Repaint();
    }

    void AddChildUnder(string parentId)
    {
        var child = tree.TryAddChild(parentId);
        if (child == null)
        {
            return;
        }

        selectedId = child.id;
        MarkDirty();
        Repaint();
    }

    void HandleRow(Rect row, RecognizeNode node)
    {
        var current = Event.current;
        if (current.type == EventType.MouseDown && row.Contains(current.mousePosition) && current.button == 1)
        {
            selectedId = node.id;
            var menu = new GenericMenu();
            menu.AddItem(new GUIContent("增加"), false, () => AddChildUnder(node.id));
            if (node.id == RecognizeTree.RootId)
            {
                menu.AddDisabledItem(new GUIContent("删除"));
            }
            else
            {
                menu.AddItem(new GUIContent("删除"), false, () =>
                {
                    if (tree.Remove(node.id))
                    {
                        selectedId = string.Empty;
                        MarkDirty();
                    }
                });
            }

            menu.ShowAsContext();
            current.Use();
            return;
        }

        if (current.type == EventType.MouseDown && row.Contains(current.mousePosition) && current.button == 0)
        {
            selectedId = node.id;
            // 从名称/文案框点回树时要放掉焦点,否则 Delete 会被当成编辑文字而放行。
            GUI.FocusControl(null);
            if (node.id != RecognizeTree.RootId)
            {
                DragAndDrop.PrepareStartDrag();
                DragAndDrop.SetGenericData(DragKey, node.id);
                DragAndDrop.StartDrag(node.name);
            }

            current.Use();
        }

        if (!row.Contains(current.mousePosition) || DragAndDrop.GetGenericData(DragKey) == null)
        {
            return;
        }

        var dragged = (string)DragAndDrop.GetGenericData(DragKey);
        var rejected = dragged == node.id || tree.IsAncestor(dragged, node.id);
        if (current.type == EventType.DragUpdated)
        {
            DragAndDrop.visualMode = rejected ? DragAndDropVisualMode.Rejected : DragAndDropVisualMode.Move;
            current.Use();
        }

        if (current.type != EventType.DragPerform || rejected)
        {
            return;
        }

        var local = (current.mousePosition.y - row.y) / row.height;
        if (node.id == RecognizeTree.RootId || (local >= 0.25f && local <= 0.75f))
        {
            node.expanded = true;
            tree.TryReparent(dragged, node.id, tree.Children(node.id).Count);
        }
        else if (local < 0.25f)
        {
            tree.TryReparent(dragged, node.parentId, node.siblingIndex);
        }
        else
        {
            tree.TryReparent(dragged, node.parentId, node.siblingIndex + 1);
        }

        DragAndDrop.AcceptDrag();
        MarkDirty();
        current.Use();
    }

    void DrawInspector()
    {
        var node = tree.Find(selectedId);
        if (node == null || node.id == RecognizeTree.RootId)
        {
            return;
        }

        if (node.isTemplate)
        {
            EditorGUILayout.LabelField("名称", node.name);
            EditorGUILayout.LabelField("来源", "组件目录的结构节点，不可编辑");
            if (!string.IsNullOrEmpty(node.bindField))
            {
                EditorGUILayout.LabelField("绑定字段", node.bindField);
            }

            return;
        }

        EditorGUI.BeginChangeCheck();
        GUI.SetNextControlName(NameFieldControl);
        node.name = EditorGUILayout.TextField("名称", node.name);
        GUI.SetNextControlName(TextFieldControl);
        node.text = EditorGUILayout.TextField("文案", node.text);
        DrawTypePopup(node);
        if (node.isIrregular)
        {
            EditorGUILayout.LabelField("背景", "异形贴图");
        }

        if (node.isInnerLabel)
        {
            EditorGUILayout.LabelField("归属", "控件内部文字，已并入上级控件");
        }

        var rectChanged = RecognizeBoxDrag.DrawPixelRect(node, imageWidth, imageHeight);
        if (rectChanged || EditorGUI.EndChangeCheck())
        {
            MarkDirty();
        }

        float px, py, pw, ph;
        if (tree.TryParentLocal(node, out px, out py, out pw, out ph))
        {
            EditorGUILayout.LabelField("相对父级", px.ToString("0.###") + ", " + py.ToString("0.###") + ", " + pw.ToString("0.###") + ", " + ph.ToString("0.###"));
        }
    }

    void DrawTypePopup(RecognizeNode node)
    {
        var labels = new List<string> { "未知" };
        var ids = new List<string> { string.Empty };
        if (catalog != null && catalog.entries != null)
        {
            foreach (var entry in catalog.entries)
            {
                if (entry == null)
                {
                    continue;
                }

                labels.Add(entry.displayNameZh);
                ids.Add(entry.typeId);
            }
        }

        var current = node.isUnknown ? 0 : ids.IndexOf(node.typeId);
        if (current < 0)
        {
            current = 0;
        }

        var next = EditorGUILayout.Popup("类型", current, labels.ToArray());
        if (next == current)
        {
            return;
        }

        node.isUnknown = next == 0;
        node.typeId = ids[next];
        if (node.isUnknown && string.IsNullOrEmpty(node.guessedName))
        {
            node.guessedName = node.name;
        }

        // 换了类型,原来的结构子节点就不对了,整批重建。
        tree.RebuildTemplates(node, catalog);
        MarkDirty();
    }

    void ClearAnnotations()
    {
        if (!EditorUtility.DisplayDialog("清空", "删除当前项目中的框和层级？", "清空", "取消"))
        {
            return;
        }

        tree = RecognizeTree.FromElements(
            null, image != null ? image.name : "原图", imageWidth, imageHeight, catalog);
        selectedId = string.Empty;
        boxDrag.Abort();
        MarkDirty();
        status = "已清空识别结果。";
        Repaint();
    }

    void StartRecognize()
    {
        if (!ModelSettings.IsReady(ModelKind.Chat))
        {
            status = "请先在「模型」里保存聊天配置";
            return;
        }

        if (tree.Nodes.Count > 1 && !EditorUtility.DisplayDialog("重新识别", "覆盖当前项目中的框和层级？", "覆盖", "取消"))
        {
            return;
        }

        var path = AssetDatabase.GetAssetPath(image);
        var bytes = File.ReadAllBytes(path);
        var extension = Path.GetExtension(path).ToLowerInvariant();
        busy = true;
        boxDrag.Abort();
        var config = ModelSettings.Load(ModelKind.Chat);
        var provider = VisionProviders.Create(config);
        var request = new VisionRequest
        {
            SystemPrompt = RecognizeUiPromptBuilder.Build(catalog),
            UserText = note,
            ImageBytes = bytes,
            MediaType = extension == ".png" ? "image/png" : "image/jpeg",
        };
        EditorHttpPump.Send(provider.BuildRequest(request, config), web => OnRecognized(provider, web));
    }

    void OnRecognized(IVisionProvider provider, UnityEngine.Networking.UnityWebRequest web)
    {
        busy = false;
        try
        {
            if (web.result != UnityEngine.Networking.UnityWebRequest.Result.Success)
            {
                status = RecognizeUiErrorText.ToUserMessage(provider.ClassifyError(web));
                return;
            }

            var drafts = RecognizeUiResponseParser.Parse(provider.ExtractText(web.downloadHandler.text));
            var normalized = UiElementNormalizer.Normalize(drafts, catalog, imageWidth, imageHeight);
            if (normalized.Elements.Count == 0)
            {
                status = RecognizeUiErrorText.ToUserMessage(RecognizeUiError.RecognitionEmpty);
                return;
            }

            tree = RecognizeTree.FromElements(
                new List<RecognizedUiElement>(normalized.Elements), image.name, imageWidth, imageHeight, catalog);
            selectedId = string.Empty;
            boxDrag.Abort();
            MarkDirty();
            status = "识别到 " + normalized.Elements.Count + " 个组件。";
        }
        catch (RecognizeUiException ex)
        {
            status = RecognizeUiErrorText.ToUserMessage(ex.Code);
        }
        finally
        {
            web.Dispose();
            Repaint();
        }
    }

    void OpenFromDialog()
    {
        var absolute = EditorUtility.OpenFilePanel("打开标注", "Assets", "uirecognize");
        if (string.IsNullOrEmpty(absolute))
        {
            return;
        }

        var data = Application.dataPath;
        if (!absolute.StartsWith(data))
        {
            status = "请选择工程 Assets 目录里的标注文件";
            return;
        }

        LoadProject("Assets" + absolute.Substring(data.Length));
    }

    void LoadProject(string path)
    {
        RecognizeProject project;
        string error;
        if (!RecognizeProjectFile.TryLoad(path, out project, out error))
        {
            EditorUtility.DisplayDialog("无法打开标注", error, "确定");
            return;
        }

        boxDrag.Abort();
        projectPath = path;
        imageGuid = project.ImageGuid;
        imageWidth = project.ImageWidth;
        imageHeight = project.ImageHeight;
        selectedId = project.SelectedId;
        tree.Replace(project.Nodes);
        var imagePath = AssetDatabase.GUIDToAssetPath(imageGuid);
        image = string.IsNullOrEmpty(imagePath) ? null : AssetDatabase.LoadAssetAtPath<Texture2D>(imagePath);
        hasUnsavedChanges = false;
        status = image == null ? "找不到原图" : "已打开 " + Path.GetFileName(path);
        Repaint();
    }

    void MarkDirty()
    {
        hasUnsavedChanges = true;
    }

    string FileName()
    {
        return string.IsNullOrEmpty(projectPath) ? "未保存标注" : Path.GetFileName(projectPath);
    }

    static GUIStyle TemplateRowStyle()
    {
        if (templateRowStyle == null)
        {
            templateRowStyle = new GUIStyle(EditorStyles.label);
            templateRowStyle.normal.textColor = new Color(0.55f, 0.55f, 0.55f, 1f);
        }

        return templateRowStyle;
    }

    string TypeLabel(RecognizeNode node)
    {
        if (node.isTemplate)
        {
            return string.IsNullOrEmpty(node.bindField) ? "结构" : "结构 · " + node.bindField;
        }

        if (node.isUnknown)
        {
            return "未知: " + node.guessedName;
        }

        // 显示节点上真实挂着的主组件名,与 Inspector 对得上。
        // 文本三类都是 NewTMPText,树里同名是预期的——组件确实相同,语义看属性区的类型下拉。
        var entry = catalog == null ? null : catalog.Find(node.typeId);
        if (entry == null || entry.components == null || entry.components.Length == 0)
        {
            return node.typeId;
        }

        try
        {
            return UiComponentResolver.Resolve(entry.components[0]).Name;
        }
        catch (System.ArgumentOutOfRangeException)
        {
            return node.typeId;
        }
    }

    static void DrawDashed(Rect rect, Color color)
    {
        Handles.color = color;
        DrawDashLine(new Vector3(rect.xMin, rect.yMin), new Vector3(rect.xMax, rect.yMin));
        DrawDashLine(new Vector3(rect.xMax, rect.yMin), new Vector3(rect.xMax, rect.yMax));
        DrawDashLine(new Vector3(rect.xMax, rect.yMax), new Vector3(rect.xMin, rect.yMax));
        DrawDashLine(new Vector3(rect.xMin, rect.yMax), new Vector3(rect.xMin, rect.yMin));
    }

    static void DrawDashLine(Vector3 from, Vector3 to)
    {
        var length = Vector3.Distance(from, to);
        var step = 8f;
        for (var distance = 0f; distance < length; distance += step)
        {
            var a = Vector3.Lerp(from, to, distance / length);
            var b = Vector3.Lerp(from, to, Mathf.Min(distance + step * 0.5f, length) / length);
            Handles.DrawLine(a, b);
        }
    }

    static Rect Fit(Rect area, int width, int height)
    {
        var scale = Mathf.Min((area.width - 8f) / width, (area.height - 8f) / height);
        var size = new Vector2(width * scale, height * scale);
        return new Rect(area.center - size * 0.5f, size);
    }

    static Vector3[] Corner(Rect rect)
    {
        return new[]
        {
            new Vector3(rect.xMin, rect.yMin), new Vector3(rect.xMax, rect.yMin),
            new Vector3(rect.xMax, rect.yMax), new Vector3(rect.xMin, rect.yMax),
            new Vector3(rect.xMin, rect.yMin),
        };
    }
}
