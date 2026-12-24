using System;
using System.Collections.Generic;
using UnityEditor;
using UnityEditor.UIElements;
using UnityEngine;
using UnityEngine.UIElements;
// 项目全局命名空间下有自定义 uGUI 类 Assets/Main/Scripts/Common/UIExtension/ScrollView.cs，
// 与 UnityEngine.UIElements.ScrollView 同名，别名不能叫 ScrollView（同样会跟全局命名空间里的类撞名），改叫 UiScrollView
using UiScrollView = UnityEngine.UIElements.ScrollView;

// ② 背景生成配置面板：basicScroll（全局滚动） + backgroundLayers（统一的层列表）
//
// 层模型说明：不再区分"岛屿/云朵"这类具体内容，统一成 StgBackgroundLayer——
// layerType 决定层的性质（parallax 纯视差层 / unit 单位层，目前只做排序占位），
// enableScatterSpawn 是任意层都可以叠加的可选行为（随机散布生成，原"岛屿/云朵生成"背后的算法）。
//
// 主从结构：左侧 ListView 选层，右侧详情编辑区，写法对齐 WaveTemplatePanel.cs 的模板列表模式。
//
// ListView 绑定约定（本项目 UIElements 首次落地，供后续面板参照）：
// ListView 会虚拟化复用行元素，makeItem 只在创建行时调用一次，bindItem 在滚动/刷新时反复调用。
// 若把 RegisterValueChangedCallback 放进 bindItem，行被复用时旧回调不会自动移除，会在同一个输入框上
// 越叠越多、且闭包捕获的是"注册那一刻"的数据项，导致编辑一行实际写脏另一行。
// 正确做法：回调只在 makeItem 里注册一次，回调体内通过 el.userData 读取"当前绑定"的数据项；
// bindItem 只做 SetValueWithoutNotify + 更新 el.userData，不重复注册回调。
public class BackgroundConfigPanel : IStgPanel
{
    public string TabTitle => "② 背景生成配置";
    public VisualElement Root { get; }

    static readonly string[] LayerTypes = { "parallax", "unit" };

    readonly StgLevelEditorContext m_Context;
    readonly UiScrollView m_Scroll;

    public BackgroundConfigPanel(StgLevelEditorContext context)
    {
        m_Context = context;
        Root = new VisualElement();
        m_Scroll = new UiScrollView();
        Root.Add(m_Scroll);
        BuildUI();
    }

    void BuildUI()
    {
        m_Scroll.Clear();
        var m = m_Context.Model;
        if (m_Context.IsTableSource)
            m_Scroll.Add(StgUiUtil.HintLabel("配表关：滚屏写 speed_z / speed_x。关卡表 background_id 用 | 引用 stg_level_backgroup.xlsx 的 id。"));

        m_Scroll.Add(BuildBasicScrollSection(m.basicScroll));
        m_Scroll.Add(BuildBackgroundLayersSection(m.backgroundLayers));
    }

    VisualElement BuildBasicScrollSection(StgBasicScroll s)
    {
        var box = NewSectionBox("滚屏速度（LastZ speed_z / speed_x）");
        if (m_Context.IsTableSource)
        {
            var speedZ = new FloatField("speed_z（纵向）") { value = m_Context.Model.speedZ };
            speedZ.RegisterValueChangedCallback(evt =>
            {
                m_Context.Model.speedZ = evt.newValue;
                s.baseSpeed = StgTableConvertRules.SpeedZToScroll(evt.newValue);
                s.speedMultiplier = 1f;
                s.rampUpTime = 0f;
                s.rampUpTargetSpeed = s.baseSpeed;
                m_Context.MarkDirty();
            });
            box.Add(speedZ);
            var speedX = new FloatField("speed_x（横向）") { value = m_Context.Model.speedX };
            speedX.RegisterValueChangedCallback(evt =>
            {
                m_Context.Model.speedX = evt.newValue;
                m_Context.MarkDirty();
            });
            box.Add(speedX);
            box.Add(StgUiUtil.HintLabel("预览底速 = speed_z × 150。speed_x 写入覆盖表，第一期预览主要吃 speed_z。"));
            return box;
        }

        var baseSpeed = new FloatField("基础速度 baseSpeed") { value = s.baseSpeed };
        baseSpeed.RegisterValueChangedCallback(evt => { s.baseSpeed = evt.newValue; m_Context.MarkDirty(); });
        box.Add(baseSpeed);

        var speedMultiplier = new FloatField("速度倍率 speedMultiplier") { value = s.speedMultiplier };
        speedMultiplier.RegisterValueChangedCallback(evt => { s.speedMultiplier = evt.newValue; m_Context.MarkDirty(); });
        box.Add(speedMultiplier);

        var rampUpTime = new FloatField("加速耗时 rampUpTime") { value = s.rampUpTime };
        rampUpTime.RegisterValueChangedCallback(evt => { s.rampUpTime = evt.newValue; m_Context.MarkDirty(); });
        box.Add(rampUpTime);

        var rampUpTargetSpeed = new FloatField("加速目标速度 rampUpTargetSpeed") { value = s.rampUpTargetSpeed };
        rampUpTargetSpeed.RegisterValueChangedCallback(evt => { s.rampUpTargetSpeed = evt.newValue; m_Context.MarkDirty(); });
        box.Add(rampUpTargetSpeed);

        return box;
    }

    // ---------- 背景层：统一主从列表 ----------

    VisualElement BuildBackgroundLayersSection(List<StgBackgroundLayer> layers)
    {
        var box = NewSectionBox("背景层 (backgroundLayers)");

        var split = new VisualElement();
        split.style.flexDirection = FlexDirection.Row;
        split.style.flexGrow = 1;
        split.style.minHeight = 320;

        var detailHost = new VisualElement();
        detailHost.style.flexGrow = 1;
        detailHost.style.paddingLeft = 10;

        var listView = new ListView(layers, 20, StgUiUtil.MakeMasterRow, (el, i) => StgUiUtil.BindMasterRow(el, LayerRowTitle(layers[i]), layers[i]))
        {
            selectionType = SelectionType.Single,
        };
        listView.style.width = 220;
        listView.showAddRemoveFooter = true;
        listView.itemsAdded += indices =>
        {
            foreach (var idx in indices)
            {
                layers[idx] = new StgBackgroundLayer { layerId = $"layer_{System.Guid.NewGuid().ToString("N").Substring(0, 8)}", layerName = "新层" };
            }
            listView.Rebuild();
            m_Context.MarkDirty();
        };
        listView.itemsRemoved += _ =>
        {
            m_Context.MarkDirty();
            detailHost.Clear();
        };
        listView.selectionChanged += items =>
        {
            detailHost.Clear();
            foreach (var obj in items)
            {
                if (obj is StgBackgroundLayer layer)
                {
                    detailHost.Add(BuildLayerDetail(layer, listView));
                }
                break;
            }
        };

        var toolbar = new VisualElement();
        toolbar.style.flexDirection = FlexDirection.Row;
        var addParallaxButton = new Button(() =>
        {
            layers.Add(new StgBackgroundLayer
            {
                layerId = $"layer_{System.Guid.NewGuid().ToString("N").Substring(0, 8)}",
                layerName = "新视差层",
                layerType = "parallax",
            });
            listView.Rebuild();
            m_Context.MarkDirty();
        })
        { text = "新建视差层" };
        var pickLayerButton = new Button(() =>
        {
            var picked = StgBackgroundLayerPickerWindow.Pick();
            if (picked == null) return;
            layers.Add(picked);
            listView.Rebuild();
            listView.selectedIndex = layers.Count - 1;
            m_Context.MarkDirty();
        })
        { text = "选择视差层" };
        var applyDesertPresetButton = new Button(() =>
        {
            if (layers.Count > 0 && !EditorUtility.DisplayDialog(
                "应用荒漠空战预设",
                "这会替换当前关卡的全部背景层配置。当前配置已保存的内容不会自动保留，确定继续吗？",
                "替换",
                "取消"))
            {
                return;
            }

            layers.Clear();
            layers.AddRange(CreateDesertAirRaidPreset());
            listView.Rebuild();
            detailHost.Clear();
            m_Context.MarkDirty();
        })
        { text = "应用荒漠空战预设" };
        toolbar.Add(addParallaxButton);
        toolbar.Add(pickLayerButton);
        toolbar.Add(applyDesertPresetButton);
        toolbar.Add(new Button(() =>
        {
            if (layers.Count > 0 && !EditorUtility.DisplayDialog("应用太空数字门预设",
                "替换背景层为深空星云和独立视差星点？波次、数字门、Boss 配置会保留。", "替换", "取消")) return;
            layers.Clear();
            layers.AddRange(CreateSpacePreset());
            listView.Rebuild();
            detailHost.Clear();
            m_Context.MarkDirty();
        }) { text = "应用太空数字门预设" });
        toolbar.Add(new Button(() =>
        {
            if (layers.Count > 0 && !EditorUtility.DisplayDialog("应用海域突袭预设",
                "替换当前关卡的背景层为海面、岛礁军舰、薄云三层？", "替换", "取消")) return;
            layers.Clear();
            layers.AddRange(CreateSeaRaidPreset());
            listView.Rebuild();
            detailHost.Clear();
            m_Context.MarkDirty();
        }) { text = "应用海域突袭预设" });
        box.Add(toolbar);

        split.Add(listView);
        split.Add(detailHost);
        box.Add(split);

        return box;
    }

    static bool IsUnitLayer(string layerType)
    {
        return layerType == "unit" || layerType == "player";
    }

    // 与 Resources/STG/Levels/1001.json 保持同一套主题数据。
    // 这里仅负责生成编辑器模型，运行时仍只消费导出的 backgroundLayers。
    // 使用去掉地平线、上下接缝处理过的竖卷轴素材；地面和薄云独立滚动。
    static List<StgBackgroundLayer> CreateDesertAirRaidPreset()
    {
        return new List<StgBackgroundLayer>
        {
            new StgBackgroundLayer
            {
                layerId = "desert_ground",
                layerName = "荒漠地面·竖向无缝",
                layerType = "parallax",
                orderInLayer = 0,
                speedCoefficient = 0.65f,
                useTileLoop = true,
                tileSpritePaths = new List<string> { "Assets/Main/Sprites/STG/DesertScroll/desert_ground_loop.png" }
            },
            new StgBackgroundLayer
            {
                layerId = "cloud_overlay",
                layerName = "高空薄云·边缘视差",
                layerType = "parallax",
                orderInLayer = 1,
                speedCoefficient = 0.9f,
                useTileLoop = true,
                tileSpritePaths = new List<string> { "Assets/Main/Sprites/STG/DesertScroll/cloud_overlay_loop.png" }
            }
        };
    }

    static List<StgBackgroundLayer> CreateSpacePreset()
    {
        const string root = "Assets/Main/Sprites/STG/SpaceRaid/";
        return new List<StgBackgroundLayer>
        {
            new StgBackgroundLayer
            {
                layerId = "space_nebula", layerName = "深空·远景星云", orderInLayer = 0,
                speedCoefficient = 0.12f, useTileLoop = true,
                tileSpritePaths = new List<string> { root + "nebula_loop.png" }
            },
            new StgBackgroundLayer
            {
                layerId = "space_stars", layerName = "近景·独立视差星点", orderInLayer = 1,
                speedCoefficient = 0.55f, useTileLoop = true,
                tileSpritePaths = new List<string> { root + "stars_loop.png" }
            }
        };
    }

    static List<StgBackgroundLayer> CreateSeaRaidPreset()
    {
        const string root = "Assets/Main/Sprites/STG/SeaRaid/";
        return new List<StgBackgroundLayer>
        {
            new StgBackgroundLayer
            {
                layerId = "ocean", layerName = "深蓝海面·俯视卷轴", orderInLayer = 0,
                speedCoefficient = 0.48f, useTileLoop = true,
                tileSpritePaths = new List<string> { root + "ocean_loop.png" }
            },
            new StgBackgroundLayer
            {
                layerId = "shore", layerName = "两侧岛礁与军舰·交替段", orderInLayer = 1,
                speedCoefficient = 0.48f, useTileLoop = true,
                tileSpritePaths = new List<string> { root + "shore_01.png", root + "shore_02.png" }
            },
            new StgBackgroundLayer
            {
                layerId = "cloud_overlay", layerName = "高空薄云·边缘视差", orderInLayer = 2,
                speedCoefficient = 0.8f, useTileLoop = true,
                tileSpritePaths = new List<string> { root + "haze_loop.png" }
            }
        };
    }

    static string LayerRowTitle(StgBackgroundLayer layer)
    {
        string typeLabel = layer.layerType == "unit" || layer.layerType == "player" ? "单位" : "视差";
        string scatterMark = layer.enableScatterSpawn ? "+散布" : "";
        return $"{layer.layerName} [{typeLabel}{scatterMark}]";
    }

    VisualElement BuildLayerDetail(StgBackgroundLayer layer, ListView ownerListView)
    {
        var box = new VisualElement();
        // 历史脏数据兜底：layerType 不是 PopupField 选项里的合法值（旧版错位数据、或手改表格）时，
        // SafeIndexOf 只会让下拉框"显示"第一个选项，不会改写这个字段本身——如果用户没有手动重新选过一次，
        // 脏值会被原样保存、原样读回，死循环下去。这里打开面板时就直接纠正，保证字段和下拉框显示一致。
        if (layer.layerType == "player")
            layer.layerType = "unit";
        else if (Array.IndexOf(LayerTypes, layer.layerType) < 0)
            layer.layerType = "parallax";

        var layerId = new TextField("层ID") { value = layer.layerId };
        layerId.RegisterValueChangedCallback(evt => { layer.layerId = evt.newValue; m_Context.MarkDirty(); });
        box.Add(layerId);

        var layerName = new TextField("层名称") { value = layer.layerName };
        layerName.RegisterValueChangedCallback(evt => { layer.layerName = evt.newValue; m_Context.MarkDirty(); ownerListView.Rebuild(); });
        box.Add(layerName);

        var layerType = new PopupField<string>("层类型 layerType", new List<string>(LayerTypes), StgUiUtil.SafeIndexOf(LayerTypes, layer.layerType));
        box.Add(layerType);

        var orderInLayer = new IntegerField("渲染层级顺序 orderInLayer") { value = layer.orderInLayer };
        orderInLayer.RegisterValueChangedCallback(evt => { layer.orderInLayer = evt.newValue; m_Context.MarkDirty(); });
        box.Add(orderInLayer);

        var unitHint = StgUiUtil.HintLabel("单位层：玩家、怪物、物品、门、子弹都挂在这一层，碰撞和逻辑只在这里做。其它视差层只做展示，不参与碰撞。orderInLayer 决定它和其他层的前后。");
        box.Add(unitHint);
        unitHint.style.display = IsUnitLayer(layer.layerType) ? DisplayStyle.Flex : DisplayStyle.None;

        var parallaxFields = new VisualElement();
        box.Add(parallaxFields);
        BuildParallaxFields(parallaxFields, layer);

        layerType.RegisterValueChangedCallback(evt =>
        {
            layer.layerType = evt.newValue;
            m_Context.MarkDirty();
            unitHint.style.display = IsUnitLayer(layer.layerType) ? DisplayStyle.Flex : DisplayStyle.None;
            ownerListView.Rebuild();
        });

        box.Add(StgUiUtil.SectionLabel("随机散布 (可选行为，任意层类型都可启用)"));
        var enableScatter = new Toggle("启用随机散布 enableScatterSpawn") { value = layer.enableScatterSpawn };
        box.Add(enableScatter);

        var scatterFields = new VisualElement();
        box.Add(scatterFields);
        scatterFields.style.display = layer.enableScatterSpawn ? DisplayStyle.Flex : DisplayStyle.None;
        BuildScatterFields(scatterFields, layer, ownerListView);

        enableScatter.RegisterValueChangedCallback(evt =>
        {
            layer.enableScatterSpawn = evt.newValue;
            m_Context.MarkDirty();
            scatterFields.style.display = layer.enableScatterSpawn ? DisplayStyle.Flex : DisplayStyle.None;
            ownerListView.Rebuild();
        });

        return box;
    }

    void BuildParallaxFields(VisualElement host, StgBackgroundLayer layer)
    {
        host.Clear();
        host.Add(StgUiUtil.SectionLabel("视差滚动"));

        var speedCoeff = new FloatField("速度系数 speedCoefficient") { value = layer.speedCoefficient };
        speedCoeff.RegisterValueChangedCallback(evt => { layer.speedCoefficient = evt.newValue; m_Context.MarkDirty(); });
        host.Add(speedCoeff);

        var useTileLoop = new Toggle("循环铺贴 useTileLoop") { value = layer.useTileLoop };
        host.Add(useTileLoop);

        var tileWorldHeight = new FloatField("高度兜底 tileWorldHeight（<=0 按贴图原生高度）") { value = layer.tileWorldHeight };
        tileWorldHeight.tooltip = "贴图暂时未加载或导入异常时使用；通常保持 0 即可。保存后会写入运行时 JSON。";
        tileWorldHeight.RegisterValueChangedCallback(evt =>
        {
            layer.tileWorldHeight = Mathf.Max(0f, evt.newValue);
            m_Context.MarkDirty();
        });
        host.Add(tileWorldHeight);

        var tileFields = new VisualElement();
        host.Add(tileFields);
        tileFields.style.display = layer.useTileLoop ? DisplayStyle.Flex : DisplayStyle.None;
        BuildTileStripFields(tileFields, layer);

        useTileLoop.RegisterValueChangedCallback(evt =>
        {
            layer.useTileLoop = evt.newValue;
            m_Context.MarkDirty();
            tileFields.style.display = layer.useTileLoop ? DisplayStyle.Flex : DisplayStyle.None;
        });
    }

    // 循环贴图带：多张图按列表顺序首尾相接，滚完最后一张接回第一张（顺序循环）
    void BuildTileStripFields(VisualElement host, StgBackgroundLayer layer)
    {
        host.Clear();

        host.Add(StgUiUtil.HintLabel("列表顺序即拼接顺序：多张图首尾相接滚过去，滚完最后一张接回第一张。只放一张时就是单图循环。"));
        host.Add(StgUiUtil.HintLabel("贴图不做缩放，按原生高度无缝接带；仅横向拉伸铺满画幅宽度。"));

        var label = new Label("贴图路径列表 tileSpritePaths（可将 Sprite 拖入格子，或点击圆点从 Project 面板选择）");
        label.style.marginTop = 6;
        host.Add(label);

        var paths = layer.tileSpritePaths;
        var listView = new ListView(paths, 22, MakeTilePathRow, (el, i) => BindTilePathRow(el, paths, i));
        listView.style.height = 120;
        listView.showAddRemoveFooter = true;
        listView.reorderable = true; // 允许拖拽调整顺序，顺序直接决定循环拼接顺序
        listView.itemsAdded += _ =>
        {
            int lastIndex = paths.Count - 1;
            paths[lastIndex] = "";
            listView.Rebuild();
            m_Context.MarkDirty();
        };
        listView.itemsRemoved += _ => { m_Context.MarkDirty(); };
        listView.itemIndexChanged += (_, __) => { m_Context.MarkDirty(); };
        host.Add(listView);
    }

    // List<string> 的行绑定：string 是值类型语义（不可变），回调里不能像引用类型那样改对象字段，
    // 必须通过索引写回列表本身，所以这里用 row.userData 存"当前行索引 + 列表引用"的组合
    class TilePathRowContext
    {
        public List<string> List;
        public int Index;
    }

    VisualElement MakeTilePathRow()
    {
        var row = new VisualElement();
        row.style.flexDirection = FlexDirection.Row;

        var orderLabel = new Label { name = "orderLabel" };
        orderLabel.style.width = 30;
        orderLabel.style.unityTextAlign = TextAnchor.MiddleLeft;
        var spriteField = new ObjectField { name = "sprite", objectType = typeof(Sprite), allowSceneObjects = false };
        spriteField.style.flexGrow = 1;

        row.Add(orderLabel);
        row.Add(spriteField);

        spriteField.RegisterValueChangedCallback(evt =>
        {
            if (row.userData is TilePathRowContext ctx && ctx.Index >= 0 && ctx.Index < ctx.List.Count)
            {
                ctx.List[ctx.Index] = evt.newValue != null ? AssetDatabase.GetAssetPath(evt.newValue) : "";
                m_Context.MarkDirty();
            }
        });

        return row;
    }

    void BindTilePathRow(VisualElement row, List<string> paths, int index)
    {
        row.userData = new TilePathRowContext { List = paths, Index = index };
        row.Q<Label>("orderLabel").text = $"{index + 1}.";
        row.Q<ObjectField>("sprite").SetValueWithoutNotify(AssetDatabase.LoadAssetAtPath<Sprite>(paths[index]));
    }

    void BuildScatterFields(VisualElement host, StgBackgroundLayer layer, ListView ownerListView)
    {
        host.Clear();

        var intervalRow = new VisualElement();
        intervalRow.style.flexDirection = FlexDirection.Row;
        var intervalMin = new FloatField("生成间隔最小") { value = layer.scatterIntervalMin };
        intervalMin.style.flexGrow = 1;
        intervalMin.tooltip = "两次生成之间的随机等待秒数下限。每次倒计时走完才撒一个，数值越大装饰物越稀。";
        intervalMin.RegisterValueChangedCallback(evt => { layer.scatterIntervalMin = evt.newValue; m_Context.MarkDirty(); });
        var intervalMax = new FloatField("最大") { value = layer.scatterIntervalMax };
        intervalMax.style.flexGrow = 1;
        intervalMax.tooltip = "两次生成之间的随机等待秒数上限。";
        intervalMax.RegisterValueChangedCallback(evt => { layer.scatterIntervalMax = evt.newValue; m_Context.MarkDirty(); });
        intervalRow.Add(intervalMin);
        intervalRow.Add(intervalMax);
        host.Add(intervalRow);

        var maxActive = new IntegerField("同屏上限 scatterMaxActive") { value = layer.scatterMaxActive };
        maxActive.tooltip = "同时存在于画面中的装饰物数量上限。到顶后暂停生成，滚出屏底回收后才会再撒。";
        maxActive.RegisterValueChangedCallback(evt => { layer.scatterMaxActive = evt.newValue; m_Context.MarkDirty(); });
        host.Add(maxActive);

        var overlapRadius = new FloatField("重叠检测半径") { value = layer.scatterOverlapCheckRadius };
        overlapRadius.tooltip = "与已有装饰物的最小间距。新生成点落在该半径内则放弃本轮。填 0 关闭检测。";
        overlapRadius.RegisterValueChangedCallback(evt => { layer.scatterOverlapCheckRadius = evt.newValue; m_Context.MarkDirty(); });
        host.Add(overlapRadius);

        var spawnYOffset = new FloatField("生成Y偏移") { value = layer.scatterSpawnYOffset };
        spawnYOffset.tooltip = "生成点相对屏顶再往上偏多少，让装饰物从画面外滚进来，而不是突然出现在顶边。";
        spawnYOffset.RegisterValueChangedCallback(evt => { layer.scatterSpawnYOffset = evt.newValue; m_Context.MarkDirty(); });
        host.Add(spawnYOffset);

        host.Add(BuildRulesList(layer.scatterRules, ownerListView));
    }

    VisualElement BuildRulesList(List<StgSpawnRule> rules, ListView ownerListView)
    {
        var container = new VisualElement();
        var label = new Label("生成规则 (scatterRules)");
        label.style.marginTop = 6;
        label.tooltip = "每次到点从下列规则里按权重抽一条，决定这次撒什么。多条规则用来混撒不同装饰物。鼠标悬停各列可看说明。";
        container.Add(label);

        var hintContainer = new VisualElement { name = "weightHints" };

        var listView = new ListView(rules, 22, MakeRuleRow, (el, i) => BindRuleRow(el, rules[i]));
        listView.style.height = 150;
        listView.showAddRemoveFooter = true;
        listView.itemsAdded += _ =>
        {
            int lastIndex = rules.Count - 1;
            rules[lastIndex] = new StgSpawnRule { ruleName = "新规则", weight = 1f };
            listView.Rebuild();
            RefreshWeightHints(hintContainer, rules);
            m_Context.MarkDirty();
        };
        listView.itemsRemoved += _ =>
        {
            RefreshWeightHints(hintContainer, rules);
            m_Context.MarkDirty();
        };
        container.Add(listView);
        container.Add(hintContainer);
        RefreshWeightHints(hintContainer, rules);

        // 权重字段变化时刷新提示：在行内注册的回调里也要触发一次，通过 container 传递
        listView.userData = hintContainer;

        return container;
    }

    VisualElement MakeRuleRow()
    {
        var row = new VisualElement();
        row.style.flexDirection = FlexDirection.Row;

        var ruleName = new TextField { name = "ruleName" };
        ruleName.style.width = 90;
        ruleName.tooltip = "规则名字，只给人看，不影响生成。下方概率提示也用它。";
        var prefabPath = new ObjectField { name = "prefabPath", objectType = typeof(Sprite), allowSceneObjects = false };
        prefabPath.style.width = 150;
        prefabPath.tooltip = "装饰物贴图。可从 Project 拖入 Sprite，或点圆点选择。空则跳过本次生成。";
        var weight = new FloatField { name = "weight" };
        weight.style.width = 60;
        weight.tooltip = "抽中这条规则的相对权重。实际概率 = 本条 / 全部权重之和。≤0 抽不到；全为 0 时退化用第一条。";
        var sizeMin = new FloatField { name = "sizeMin" };
        sizeMin.style.width = 50;
        sizeMin.tooltip = "随机缩放倍率下限，作用在贴图原生尺寸上。运行时还会夹到至少 0.2。";
        var sizeMax = new FloatField { name = "sizeMax" };
        sizeMax.style.width = 50;
        sizeMax.tooltip = "随机缩放倍率上限。与最小值组成区间，每次生成抽一个倍率。";
        var allowOffscreen = new Toggle { name = "allowOffscreen" };
        allowOffscreen.tooltip = "是否允许横向部分出屏。勾选：X 在整屏宽内随机，图可能贴边被裁。不勾：按图宽收缩范围，保证整张都在屏内。";

        row.Add(ruleName);
        row.Add(prefabPath);
        row.Add(weight);
        row.Add(sizeMin);
        row.Add(sizeMax);
        row.Add(allowOffscreen);

        ruleName.RegisterValueChangedCallback(evt =>
        {
            if (row.userData is StgSpawnRule rule) { rule.ruleName = evt.newValue; m_Context.MarkDirty(); }
        });
        prefabPath.RegisterValueChangedCallback(evt =>
        {
            if (row.userData is StgSpawnRule rule)
            {
                rule.prefabPath = evt.newValue != null ? AssetDatabase.GetAssetPath(evt.newValue) : "";
                m_Context.MarkDirty();
            }
        });
        weight.RegisterValueChangedCallback(evt =>
        {
            if (row.userData is StgSpawnRule rule)
            {
                rule.weight = evt.newValue;
                m_Context.MarkDirty();
                RefreshWeightHintsFromRow(row);
            }
        });
        sizeMin.RegisterValueChangedCallback(evt =>
        {
            if (row.userData is StgSpawnRule rule) { rule.sizeRangeMin = evt.newValue; m_Context.MarkDirty(); }
        });
        sizeMax.RegisterValueChangedCallback(evt =>
        {
            if (row.userData is StgSpawnRule rule) { rule.sizeRangeMax = evt.newValue; m_Context.MarkDirty(); }
        });
        allowOffscreen.RegisterValueChangedCallback(evt =>
        {
            if (row.userData is StgSpawnRule rule) { rule.allowPartialOffscreen = evt.newValue; m_Context.MarkDirty(); }
        });

        return row;
    }

    void BindRuleRow(VisualElement row, StgSpawnRule rule)
    {
        row.userData = rule;

        row.Q<TextField>("ruleName").SetValueWithoutNotify(rule.ruleName);
        row.Q<ObjectField>("prefabPath").SetValueWithoutNotify(AssetDatabase.LoadAssetAtPath<Sprite>(rule.prefabPath));
        row.Q<FloatField>("weight").SetValueWithoutNotify(rule.weight);
        row.Q<FloatField>("sizeMin").SetValueWithoutNotify(rule.sizeRangeMin);
        row.Q<FloatField>("sizeMax").SetValueWithoutNotify(rule.sizeRangeMax);
        row.Q<Toggle>("allowOffscreen").SetValueWithoutNotify(rule.allowPartialOffscreen);
    }

    // 权重字段回调里没有直接持有 rules 列表和 hintContainer 的引用，通过向上查找最近的 ListView.userData 拿到
    void RefreshWeightHintsFromRow(VisualElement row)
    {
        var ancestor = row.parent;
        while (ancestor != null && !(ancestor is ListView))
        {
            ancestor = ancestor.parent;
        }
        if (ancestor is ListView listView && listView.itemsSource is List<StgSpawnRule> rules && listView.userData is VisualElement hintContainer)
        {
            RefreshWeightHints(hintContainer, rules);
        }
    }

    void RefreshWeightHints(VisualElement hintContainer, List<StgSpawnRule> rules)
    {
        hintContainer.Clear();

        float total = 0f;
        foreach (var r in rules) total += Mathf.Max(0f, r.weight);
        if (total <= 0f) return;

        foreach (var r in rules)
        {
            float normalized = Mathf.Max(0f, r.weight) / total;
            var label = new Label($"{(string.IsNullOrEmpty(r.ruleName) ? "(未命名)" : r.ruleName)}: 归一化概率 {normalized:P1}");
            label.style.color = new Color(0.6f, 0.6f, 0.6f);
            label.style.fontSize = 11;
            hintContainer.Add(label);
        }
    }

    VisualElement NewSectionBox(string title)
    {
        var box = new VisualElement();
        box.style.marginBottom = 10;
        box.style.paddingLeft = 8;
        box.style.paddingRight = 8;
        box.style.paddingTop = 6;
        box.style.paddingBottom = 6;
        box.style.borderLeftWidth = 1;
        box.style.borderLeftColor = new Color(0.3f, 0.3f, 0.3f);

        var label = new Label(title);
        label.style.unityFontStyleAndWeight = FontStyle.Bold;
        label.style.marginBottom = 4;
        box.Add(label);

        return box;
    }

    public void Rebuild()
    {
        BuildUI();
    }
}
