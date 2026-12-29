/**
 * [INPUT]: 依赖 UnityEditor(AssetDatabase/PrefabUtility/MenuItem)、UnityEngine.UI(DefaultControls 与原生控件)、
 *          工程内的 UnityEngine.UI.Button_LongPress
 * [OUTPUT]: 对外提供 M5FixtureBuilder（生成 Assets/Main/Prefabs/UI/Demo/DemoAgentFixture.prefab）
 * [POS]: M5 动词验收的靶子（计划 T5.0）。夹具只含原生 UGUI 控件，**不绑定业务 Lua 组件**，
 *        observe 走 UGUI 补扫路径；Lua 侧 View 只负责把各控件的回调写进 Echo 文本，
 *        用来证明「桥写入后事件真的派发了」，而不是只看值变没变。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 覆盖：输入框（带 characterLimit）、密码框、Toggle、Slider、Dropdown、ScrollRect 长列表
 *      （20 个同名兄弟 Item）、置灰按钮、长按按钮、回显文本。
 * 布局按 Demo 的设计分辨率 750x1624 竖屏，子节点统一「顶对齐 + 自上而下」，避免互相遮挡。
 *
 * 菜单：Tools/Game Agent/Fixture/Build DemoAgentFixture
 * batchmode：-executeMethod M5FixtureBuilder.RunBatch（不要加 -quit，本方法自己按结果退出）
 */

using System.Collections.Generic;
using System.IO;
using UnityEditor;
using UnityEngine;
using UnityEngine.UI;

/// <summary>生成 M5 验收用的夹具窗口预制体。</summary>
public static class M5FixtureBuilder
{
    public const string PrefabPath = "Assets/Main/Prefabs/UI/Demo/DemoAgentFixture.prefab";

    /// <summary>行容器节点名（验收执行器按这个名字找它做缩放）。</summary>
    public const string ContentNodeName = "FixtureContent";

    private const float RowWidth = 700f;
    private const float RowGap = 20f;

    private const int ItemCount = 20;
    private const float ItemHeight = 80f;

    [MenuItem("Tools/Game Agent/Fixture/Build DemoAgentFixture")]
    public static void BuildMenu()
    {
        bool ok = Build();
        GameAgentLog.Info(ok ? "夹具预制体已生成: " + PrefabPath : "夹具预制体生成失败");
    }

    /// <summary>batchmode 入口。</summary>
    public static void RunBatch()
    {
        bool ok = Build();
        EditorApplication.Exit(ok ? 0 : 1);
    }

    public static bool Build()
    {
        // 全部 sprite 留空：Image 无 sprite 时仍会画纯色矩形并参与射线，不会变成不可点。
        DefaultControls.Resources resources = new DefaultControls.Resources();

        GameObject root = new GameObject("DemoAgentFixture", typeof(RectTransform));
        try
        {
            root.layer = 5;
            RectTransform rootRect = root.GetComponent<RectTransform>();
            rootRect.sizeDelta = new Vector2(750f, 1624f);

            Image background = root.AddComponent<Image>();
            background.color = new Color(0.12f, 0.12f, 0.15f, 1f);

            // 框架会把窗口根节点 StretchFullRectTransform 铺满屏幕（UIBaseView.OnCreate），
            // 所以行不能直接挂在根上按「设计高度 1624」往下排——那样下半部分必然掉到屏幕外。
            // 所有行放进一个顶对齐的容器里，验收执行器按实际屏幕缩放这个容器。
            GameObject content = new GameObject(ContentNodeName, typeof(RectTransform));
            content.layer = 5;
            content.transform.SetParent(root.transform, false);

            RectTransform contentRect = content.GetComponent<RectTransform>();
            contentRect.anchorMin = new Vector2(0.5f, 1f);
            contentRect.anchorMax = new Vector2(0.5f, 1f);
            contentRect.pivot = new Vector2(0.5f, 1f);
            contentRect.anchoredPosition = Vector2.zero;
            contentRect.sizeDelta = new Vector2(750f, 1624f);

            float cursor = 20f;

            // ---- 标题 ----
            GameObject title = Place(DefaultControls.CreateText(resources), content.transform, "Title", ref cursor, 60f);
            Text titleText = title.GetComponent<Text>();
            titleText.text = "Agent Fixture";
            titleText.fontSize = 36;
            titleText.color = Color.white;

            // ---- 输入框（characterLimit = 8，用于超长截断用例）----
            GameObject input = Place(DefaultControls.CreateInputField(resources), content.transform, "Input", ref cursor, 80f);
            InputField inputField = input.GetComponent<InputField>();
            inputField.characterLimit = 8;
            SetPlaceholder(inputField, "Input (limit 8)");

            // ---- 密码框（写入一律 POLICY_DENIED）----
            GameObject password = Place(DefaultControls.CreateInputField(resources), content.transform, "PasswordInput", ref cursor, 80f);
            InputField passwordField = password.GetComponent<InputField>();
            passwordField.contentType = InputField.ContentType.Password;
            SetPlaceholder(passwordField, "Password");

            // ---- Toggle ----
            GameObject toggle = Place(DefaultControls.CreateToggle(resources), content.transform, "Toggle", ref cursor, 60f);
            Toggle toggleComponent = toggle.GetComponent<Toggle>();
            toggleComponent.isOn = false;
            SetChildText(toggleComponent.transform, "Label", "Toggle");

            // ---- Slider ----
            GameObject slider = Place(DefaultControls.CreateSlider(resources), content.transform, "Slider", ref cursor, 60f);
            Slider sliderComponent = slider.GetComponent<Slider>();
            sliderComponent.minValue = 0f;
            sliderComponent.maxValue = 100f;
            sliderComponent.value = 25f;
            sliderComponent.wholeNumbers = false;

            // ---- Dropdown ----
            GameObject dropdown = Place(DefaultControls.CreateDropdown(resources), content.transform, "Dropdown", ref cursor, 80f);
            Dropdown dropdownComponent = dropdown.GetComponent<Dropdown>();
            dropdownComponent.ClearOptions();
            dropdownComponent.AddOptions(new List<string> { "Alpha", "Beta", "Gamma" });
            dropdownComponent.value = 0;

            // ---- ScrollRect 长列表（20 个同名兄弟 Item）----
            GameObject scroll = Place(DefaultControls.CreateScrollView(resources), content.transform, "Scroll", ref cursor, 400f);
            BuildScrollContent(scroll);

            // ---- 置灰按钮 ----
            GameObject disabled = Place(DefaultControls.CreateButton(resources), content.transform, "DisabledBtn", ref cursor, 80f);
            Button disabledButton = disabled.GetComponent<Button>();
            disabledButton.interactable = false;
            SetFirstChildText(disabled.transform, "Disabled");

            // ---- 长按按钮（工程原生 Button_LongPress，不是 Button）----
            GameObject longPress = Place(DefaultControls.CreateButton(resources), content.transform, "LongPressBtn", ref cursor, 80f);
            Button plainButton = longPress.GetComponent<Button>();
            if (plainButton != null)
            {
                Object.DestroyImmediate(plainButton);
            }

            longPress.AddComponent<Button_LongPress>();
            SetFirstChildText(longPress.transform, "LongPress");

            // ---- 回显（Lua View 把各控件回调写到这里）----
            GameObject echo = Place(DefaultControls.CreateText(resources), content.transform, "Echo", ref cursor, 160f);
            Text echoText = echo.GetComponent<Text>();
            echoText.text = "echo:";
            echoText.fontSize = 24;
            echoText.color = Color.white;

            string directory = Path.GetDirectoryName(PrefabPath);
            if (!string.IsNullOrEmpty(directory) && !Directory.Exists(directory))
            {
                Directory.CreateDirectory(directory);
                AssetDatabase.Refresh();
            }

            GameObject prefab = PrefabUtility.SaveAsPrefabAsset(root, PrefabPath);
            if (prefab == null)
            {
                GameAgentLog.Error("夹具预制体保存失败: " + PrefabPath);
                return false;
            }

            AssetDatabase.SaveAssets();
            return true;
        }
        finally
        {
            Object.DestroyImmediate(root);
        }
    }

    // ------------------------------------------------------------------
    // 辅助
    // ------------------------------------------------------------------

    /// <summary>把控件挂到根下并按「顶对齐、自上而下」摆位；cursor 随高度递增。</summary>
    private static GameObject Place(GameObject go, Transform parent, string name, ref float cursor, float height)
    {
        go.name = name;
        go.layer = 5;
        go.transform.SetParent(parent, false);

        RectTransform rect = go.GetComponent<RectTransform>();
        rect.anchorMin = new Vector2(0.5f, 1f);
        rect.anchorMax = new Vector2(0.5f, 1f);
        rect.pivot = new Vector2(0.5f, 1f);
        rect.sizeDelta = new Vector2(RowWidth, height);
        rect.anchoredPosition = new Vector2(0f, -cursor);

        cursor += height + RowGap;
        return go;
    }

    private static void SetPlaceholder(InputField field, string text)
    {
        Text placeholder = field.placeholder as Text;
        if (placeholder != null)
        {
            placeholder.text = text;
        }
    }

    /// <summary>改某个子节点上的 Text（找不到就静默跳过，夹具不该因文案而失败）。</summary>
    private static void SetChildText(Transform parent, string childName, string text)
    {
        Transform child = parent.Find(childName);
        if (child == null)
        {
            return;
        }

        Text label = child.GetComponent<Text>();
        if (label != null)
        {
            label.text = text;
        }
    }

    /// <summary>改直接子节点里的第一个 Text（DefaultControls 的按钮文案节点叫 "Text (Legacy)"，按名找不可靠）。</summary>
    private static void SetFirstChildText(Transform parent, string text)
    {
        for (int i = 0; i < parent.childCount; i++)
        {
            Text label = parent.GetChild(i).GetComponent<Text>();
            if (label != null)
            {
                label.text = text;
                return;
            }
        }
    }

    private static void BuildScrollContent(GameObject scroll)
    {
        ScrollRect scrollRect = scroll.GetComponent<ScrollRect>();
        scrollRect.horizontal = false;
        scrollRect.vertical = true;
        // 惯性会让松手后继续滚，验收要可复核：关掉惯性并用 Clamped。
        scrollRect.inertia = false;
        scrollRect.movementType = ScrollRect.MovementType.Clamped;

        RectTransform content = scrollRect.content;
        content.anchorMin = new Vector2(0f, 1f);
        content.anchorMax = new Vector2(1f, 1f);
        content.pivot = new Vector2(0.5f, 1f);
        content.sizeDelta = new Vector2(0f, ItemCount * ItemHeight);
        content.anchoredPosition = Vector2.zero;

        for (int i = 0; i < ItemCount; i++)
        {
            // 故意全部叫 Item：覆盖 nodeId 的同名兄弟消歧（[2] / [3] ...）。
            GameObject item = new GameObject("Item", typeof(RectTransform), typeof(Image));
            item.layer = 5;
            item.transform.SetParent(content, false);

            RectTransform itemRect = item.GetComponent<RectTransform>();
            itemRect.anchorMin = new Vector2(0f, 1f);
            itemRect.anchorMax = new Vector2(1f, 1f);
            itemRect.pivot = new Vector2(0f, 1f);
            itemRect.sizeDelta = new Vector2(0f, ItemHeight);
            itemRect.anchoredPosition = new Vector2(0f, -i * ItemHeight);

            Image itemImage = item.GetComponent<Image>();
            itemImage.color = i % 2 == 0
                ? new Color(0.85f, 0.85f, 0.9f, 1f)
                : new Color(0.75f, 0.75f, 0.82f, 1f);

            GameObject label = new GameObject("Label", typeof(RectTransform), typeof(Text));
            label.layer = 5;
            label.transform.SetParent(item.transform, false);

            RectTransform labelRect = label.GetComponent<RectTransform>();
            labelRect.anchorMin = Vector2.zero;
            labelRect.anchorMax = Vector2.one;
            labelRect.sizeDelta = Vector2.zero;
            labelRect.anchoredPosition = Vector2.zero;

            Text labelText = label.GetComponent<Text>();
            labelText.text = "Item " + i;
            labelText.fontSize = 28;
            labelText.alignment = TextAnchor.MiddleCenter;
            labelText.color = new Color(0.1f, 0.1f, 0.1f, 1f);
        }
    }
}
