/**
 * [INPUT]: 依赖 GenerationManifest、UiPrefabPlan、UiPrefabBuilder、LuaScriptEmitter、RegistryPatcher、RecognizeUiPaths
 * [OUTPUT]: 对外提供 WritePrefabStep、WriteLuaFilesStep、PatchRegistryStep
 * [POS]: UIRecognize 落盘事务的三步实现,分别写 prefab、三个 Lua、两张注册表,并把副作用记进清单
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.IO;
using System.Text;

/// <summary>
/// 按计划写 prefab,并把路径记入清单以便回滚。
/// </summary>
public sealed class WritePrefabStep : IGenerationStep
{
    readonly UiPrefabPlan plan;

    public WritePrefabStep(UiPrefabPlan plan)
    {
        this.plan = plan;
    }

    public string Name { get { return "prefab"; } }

    public void Execute(GenerationManifest manifest)
    {
        var path = UiPrefabBuilder.Build(plan);
        manifest.RecordAsset(path);
    }
}

/// <summary>
/// 写 Config/View/Ctrl。编码 UTF-8 无 BOM,换行 LF。
/// </summary>
public sealed class WriteLuaFilesStep : IGenerationStep
{
    readonly UiPrefabPlan plan;
    static readonly Encoding Utf8 = new UTF8Encoding(false);

    public WriteLuaFilesStep(UiPrefabPlan plan)
    {
        this.plan = plan;
    }

    public string Name { get { return "lua"; } }

    public void Execute(GenerationManifest manifest)
    {
        if (!Directory.Exists(plan.LuaDirPath))
        {
            Directory.CreateDirectory(plan.LuaDirPath);
        }

        Write(plan.LuaDirPath + "/Config.lua", LuaScriptEmitter.EmitConfig(plan.WindowName), manifest);
        Write(plan.LuaDirPath + "/" + plan.WindowName + "View.lua",
            LuaScriptEmitter.EmitView(plan.WindowName, plan.Bindings), manifest);
        Write(plan.LuaDirPath + "/" + plan.WindowName + "Ctrl.lua",
            LuaScriptEmitter.EmitCtrl(plan.WindowName), manifest);
        manifest.RecordAsset(plan.LuaDirPath);
    }

    static void Write(string path, string text, GenerationManifest manifest)
    {
        File.WriteAllText(path, text, Utf8);
        manifest.RecordAsset(path);
    }
}

/// <summary>
/// 往两张注册表的锚点之间各插一行。路径由调用方传入,测试可指向样本文件。
/// </summary>
public sealed class PatchRegistryStep : IGenerationStep
{
    readonly string windowName;
    readonly string windowNamesPath;
    readonly string uiConfigPath;

    public PatchRegistryStep(string windowName, string windowNamesPath, string uiConfigPath)
    {
        this.windowName = windowName;
        this.windowNamesPath = windowNamesPath;
        this.uiConfigPath = uiConfigPath;
    }

    public string Name { get { return "registry"; } }

    public void Execute(GenerationManifest manifest)
    {
        manifest.RecordPatch(RegistryPatcher.PatchWindowNames(windowNamesPath, windowName));
        manifest.RecordPatch(RegistryPatcher.PatchUiConfig(uiConfigPath, windowName));
    }
}
