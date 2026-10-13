/**
 * [INPUT]: 依赖工程内既有的 UI 注册表路径约定
 * [OUTPUT]: 对外提供 RecognizeUiPaths 的 prefab、Lua 目录与两张注册表路径
 * [POS]: UIRecognize 的路径常量隔离点,第 1-5 步的纯函数不引用本类,只有落盘步骤才用它碰真表
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */

/// <summary>
/// 生成物与注册表的磁盘位置。真表路径集中在这里,避免测试误写。
/// </summary>
public static class RecognizeUiPaths
{
    public const string PrefabDir = "Assets/Main/Prefabs/UI/Generated";
    public const string LuaRoot = "Assets/Main/LuaScripts/UI/Generated";
    public const string WindowNames = "Assets/Main/LuaScripts/UI/Config/UIWindowNames.lua";
    public const string UiConfig = "Assets/Main/LuaScripts/UI/Config/UIConfig.lua";

    public static string PrefabPath(string windowName)
    {
        return PrefabDir + "/" + windowName + ".prefab";
    }

    public static string LuaDir(string windowName)
    {
        return LuaRoot + "/" + windowName;
    }
}
