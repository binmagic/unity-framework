/**
 * [INPUT]: 依赖 UnityEditor 菜单与 System.IO,读写 LuaScripts/LuaTxt 及横竖屏路径常量
 * [OUTPUT]: 对外提供 XLuaMenu 编辑器菜单,把 Lua 源码导出为运行时可加载的 LuaTxt（LuaScripts2LuaTxt/DataTable2LuaTxt 编译字节码，CopyLuaScripts2LuaTxt/CopyDataTable2LuaTxt 拷贝源码，含横竖屏两套路径；RuntimeLuaVersionForTarget/LuacFileNameForRuntime 按活动构建目标选 luac534.exe(5.3.4) 或 luac.exe(5.4)）
 * [POS]: XLua/Editor 的构建工具,是 Lua 脚本进包的打包入口,与 XLuaManager 运行时加载的路径约定一一对应；导出接口对齐参考项目 LastZ 的 PublishTool.BuildAB
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using System.Collections.Generic;
using System.Diagnostics;
using UnityEngine;
using UnityEditor;
using System.IO;
using System.Linq;
using System.Text;
//using TriangleNet;
using Debug = UnityEngine.Debug;

public static class XLuaMenu
{
    public const string LuaScriptPath = "Main/LuaScripts/";
    public const string LuaScriptExportPath = "Main/LuaTxt/";
    public const string LuaDataTablePath = "Main/DataTable/Lua/";
    public const string LuaDataTableExportPath = "Main/DataTable/LuaTxt/";

    public const string LuaScriptPath_Land = "Landscape/Main/LuaScripts/";
    public const string LuaScriptExportPath_Land = "Landscape/Main/LuaTxt/";

    /// <summary>运行时 Lua 5.3.4（Android 三 ABI / Win64 / Win32 / WSA / WebGL 的 xlua 原生库已统一为该版本）</summary>
    public const string LuaRuntime534 = "5.3.4";
    /// <summary>运行时 Lua 5.4.6（iOS / macOS / Linux 原生库尚未替换，仍是旧版本）</summary>
    public const string LuaRuntime54 = "5.4";

    /// <summary>
    /// 按构建目标选运行时 Lua 版本：字节码头版本必须与目标平台 libxlua 的 Lua 版本一致，
    /// 否则运行时 luaL_loadbuffer 报 "version mismatch in precompiled chunk"。
    /// 目前只有 iOS / macOS / Linux（libxlua 仍为 5.4.6）走 luac 5.4；Android / Windows / WSA / WebGL 已统一 5.3.4。
    /// </summary>
    public static string RuntimeLuaVersionForTarget(BuildTarget target)
    {
        switch (target)
        {
            case BuildTarget.iOS:
            case BuildTarget.StandaloneOSX:
            case BuildTarget.StandaloneLinux64:
                return LuaRuntime54;
            default:
                return LuaRuntime534;
        }
    }

    /// <summary>按运行时 Lua 版本返回 Tools/LuaC 下的 luac 可执行文件名（5.4 = luac.exe，5.3.4 = luac534.exe）</summary>
    public static string LuacFileNameForRuntime(string luaVersion)
    {
#if UNITY_EDITOR_WIN
        return luaVersion == LuaRuntime54 ? "luac.exe" : "luac534.exe";
#else
        return luaVersion == LuaRuntime54 ? "luac" : "luac534";
#endif
    }

    /// <summary>
    /// 菜单入口（XASSET/构建本地LuaTxt）：按当前活动构建目标选 luac 版本导出脚本与数据表。
    /// type: 1=仅脚本，2=仅数据表，-1=全部。
    /// </summary>
    public static void Lua2Txt(int type = -1)
    {
        Debug.LogFormat("Lua2Txt begin!!!");
        try
        {
            if (type == 1 || type == -1)
            {
                LuaScripts2LuaTxt();
            }

            if (type == 2 || type == -1)
            {
                DataTable2LuaTxt();
            }
        }
        catch (Exception e)
        {
            Debug.LogFormat("Lua2Txt error!! {0}", e.Message);
            Console.WriteLine(e);
            throw;
        }
        finally
        {
            Debug.LogFormat("Lua2Txt end!!!");
        }
    }

    /// <summary>
    /// 导出 Lua 脚本为字节码（Assets/Main/LuaScripts → Assets/Main/LuaTxt，横屏目录存在时一并导出）。
    /// 对应参考项目 PublishTool.BuildAB 中 GameRes 清单的 XLuaMenu.LuaScripts2LuaTxt()。
    /// luac 版本按当前活动构建目标自动选择（Android/Win64/Win32/WSA/WebGL → 5.3.4，iOS/macOS/Linux → 5.4）。
    /// </summary>
    public static void LuaScripts2LuaTxt()
    {
        ExportLuaScripts(LuaScriptPath, LuaScriptExportPath, true, false);
        ExportLuaScripts(LuaScriptPath_Land, LuaScriptExportPath_Land, true, true);
    }

    /// <summary>
    /// 原样拷贝 Lua 源码为 .bytes（不编译）。
    /// xluaL_loadbuffer 可直接解析源码文本，与 luac 字节码头版本无关，因此任何目标都能安全走本方法；
    /// 目前 WebGL / 32 位 Windows 沿用该分支（与 CopyDataTable2LuaTxt 同属“拷贝源码”分支）。
    /// </summary>
    public static void CopyLuaScripts2LuaTxt()
    {
        ExportLuaScripts(LuaScriptPath, LuaScriptExportPath, false, false);
        ExportLuaScripts(LuaScriptPath_Land, LuaScriptExportPath_Land, false, true);
    }

    private static void ExportLuaScripts(string srcConst, string dstConst, bool compileBytecode, bool optional)
    {
        string luaPath = Path.Combine(Application.dataPath, srcConst);
        if (!Directory.Exists(luaPath))
        {
            if (optional)
            {
                Debug.LogFormat("skip（目录不存在）: {0}", luaPath);
                return;
            }

            throw new Exception("Lua 路径不存在！ " + luaPath);
        }

        string exportPath = Path.Combine(Application.dataPath, dstConst);
        try
        {
            AssetDatabase.StartAssetEditing();
            DoLuaAS(luaPath, exportPath, compileBytecode);
            Debug.LogFormat("Lua2Txt : {0} (compileBytecode={1})", exportPath, compileBytecode);
        }
        finally
        {
            AssetDatabase.StopAssetEditing();
            AssetDatabase.Refresh();
        }
    }

    /// <summary>
    /// 导出 Lua 数据表为字节码（Assets/Main/DataTable/Lua → Assets/Main/DataTable/LuaTxt）。
    /// 对应参考项目 PublishTool.BuildAB 中 DataTable 清单在 FINAL_RELEASE 下的 XLuaMenu.DataTable2LuaTxt()。
    /// </summary>
    public static void DataTable2LuaTxt()
    {
        string luaPath = Path.Combine(Application.dataPath, LuaDataTablePath);
        string exportPath = Path.Combine(Application.dataPath, LuaDataTableExportPath);
        try
        {
            AssetDatabase.StartAssetEditing();
            DoLuaAS(luaPath, exportPath, true);
            Debug.LogFormat("Lua2Txt : {0} (compileBytecode=True)", exportPath);
        }
        finally
        {
            AssetDatabase.StopAssetEditing();
            AssetDatabase.Refresh();
        }
    }

    public static void DoDataTable(string tablePath1, string exportPath1)
    {
        string luaPath, exportPath;

        luaPath = Path.Combine(Application.dataPath, tablePath1);
        exportPath = Path.Combine(Application.dataPath, exportPath1);

        var files = Directory.GetFiles(luaPath, "*.lua", SearchOption.AllDirectories);
        Directory.CreateDirectory(luaPath);

        // 1. 删除目标文件夹的所有的bytes目标文件
        // 2. 把lua生成txt文件
        // 3. 删除目标文件夹的多余的meta文件
        var txtfiles = Directory.GetFiles(exportPath, "*.bytes", SearchOption.AllDirectories);
        foreach (var file in txtfiles)
        {
            File.Delete(file);
        }

        UnityEditor.EditorUtility.DisplayProgressBar("", $"copy lua begin ... ", 0);

        for (int i = 0; i < files.Length; i++)
        {
            var srcfile = files[i];
            var destName = srcfile.Replace(luaPath, "")
                //.Replace("/", ".")
                //.Replace("\\", ".")
                .Replace(".lua", ".bytes");

            var destPath = exportPath + destName;
            var dir = Path.GetDirectoryName(destPath);
            if (!Directory.Exists(dir))
            {
                Directory.CreateDirectory(dir);
            }

#if UNITY_EDITOR
            if (i % 100 == 0)
            {
                UnityEditor.EditorUtility.DisplayProgressBar($"luac ... ({i}/{files.Length}) ", srcfile, i * 1f / files.Length);
            }
#endif

            File.Copy(srcfile, destPath);
        }

        UnityEditor.EditorUtility.DisplayProgressBar("", $"luac end ... ", 0);
        UnityEditor.EditorUtility.ClearProgressBar();

        // 删除多余的meta
        var files2 = Directory.GetFiles(exportPath, "*.meta", SearchOption.AllDirectories);
        foreach (var file in files2)
        {
            string luafile = file.Remove(file.IndexOf(".meta"));
            if (!File.Exists(luafile) && !Directory.Exists(luafile))
            {
                File.Delete(file);
            }
        }


        AssetDatabase.Refresh();
        return;
    }

    // 直接把原始目录的.lua 拷贝过去变成 目标目录的 .bytes（不编译；参考项目 PublishTool 在非 FINAL_RELEASE 下走这条路）
    public static void CopyDataTable2LuaTxt()
    {
        DoDataTable(LuaDataTablePath, LuaDataTableExportPath);
    }

    static void DoLuaAS(string luaPath, string exportPath, bool compileBytecode = true)
    {
        if (!Directory.Exists(luaPath))
        {
            throw new Exception("Lua 路径不存在！ " + luaPath);
        }
        EncodeLua2Bytes(luaPath, exportPath, compileBytecode);
    }

    static void ExportLuaTxt(string luaPath, string exportPath)
    {
        if (!Directory.Exists(luaPath))
        {
            Debug.LogError("Lua 路径不存在！");
            return;
        }

        if (Directory.Exists(exportPath))
        {
            Directory.Delete(exportPath, true);
            AssetDatabase.DeleteAsset(exportPath.Substring(exportPath.IndexOf("Assets") + "Assets".Length));
            AssetDatabase.Refresh();
        }

        var files = Directory.GetFiles(luaPath, "*.lua", SearchOption.AllDirectories);
        foreach (var i in files)
        {
            var destName = i.Replace(luaPath, "")
                .Replace("/", ".")
                .Replace("\\", ".")
                .Replace(".lua", ".txt");

            var destPath = exportPath + destName;
            CopyFile(i, destPath);
        }
        AssetDatabase.Refresh();
    }

    static void CopyFile(string fileFrom, string fileTo)
    {
        var dir = Path.GetDirectoryName(fileTo);
        if (!Directory.Exists(dir))
        {
            Directory.CreateDirectory(dir);
        }

        File.Copy(fileFrom, fileTo, true);
    }

    /// <summary>
    /// 把 oldFilePath 下的所有 .lua 导出为 newFilePath 下同结构的 .bytes。
    /// 实现对齐参考项目 LastZ 的 XLuaMenu.EncodeLua2Bytes：逐文件直接启动 luac（ProcessStartInfo，不经过 shell），
    /// 按 ExitCode 判定编译失败，全部跑完后统一抛出。
    /// 额外加固：参数加引号（工程路径含空格时不被拆词）、校验输出文件存在且非空、缺编译器直接报错。
    /// compileBytecode=false 时不编译，直接把源码文本拷贝为 .bytes。
    /// luac 版本按当前活动构建目标选择（见 RuntimeLuaVersionForTarget）：5.3.4 用 luac534.exe，5.4 用 luac.exe。
    /// </summary>
    static void EncodeLua2Bytes(string oldFilePath, string newFilePath, bool compileBytecode = true)
    {
        var files = Directory.GetFiles(oldFilePath, "*.lua", SearchOption.AllDirectories);
        // 相对路径基准：Application.dataPath 在 Windows 上是正斜杠，而 Directory.GetFiles 返回的是
        // GetFullPath 规范化后的反斜杠路径，直接用 Replace(oldFilePath, "") 会匹配不上，必须两边都规范化
        string basePath = Path.GetFullPath(oldFilePath)
            .TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        string luaCPath = null;
        if (compileBytecode)
        {
            // 工程根目录 = Assets 的上级；用 GetDirectoryName 而不是 Replace("Assets","")，
            // 避免工程路径本身含 "Assets" 字样时被误删
            string projectRoot = Path.GetDirectoryName(Application.dataPath);
            string luaVersion = RuntimeLuaVersionForTarget(EditorUserBuildSettings.activeBuildTarget);
            string luacFile = LuacFileNameForRuntime(luaVersion);
#if UNITY_EDITOR_WIN
            luaCPath = Path.Combine(projectRoot, "Tools/LuaC/" + luacFile);
#elif UNITY_EDITOR_OSX
            luaCPath = Path.Combine(projectRoot, "Tools/LuaC/" + luacFile);
#endif
            if (string.IsNullOrEmpty(luaCPath) || !File.Exists(luaCPath))
            {
                throw new Exception("找不到 Lua 编译器: " + luaCPath +
                                    "（目标 " + EditorUserBuildSettings.activeBuildTarget + " 需要 Lua " + luaVersion +
                                    " 版 luac；或改用 CopyLuaScripts2LuaTxt/CopyDataTable2LuaTxt 导出源码文本）");
            }
        }

        Directory.CreateDirectory(newFilePath);

        // 1. 删除目标文件夹的所有的 bytes 目标文件
        var txtfiles = Directory.GetFiles(newFilePath, "*.bytes", SearchOption.AllDirectories);
        foreach (var file in txtfiles)
        {
            File.Delete(file);
        }

        var compileErrors = new StringBuilder();
        UnityEditor.EditorUtility.DisplayProgressBar("", "luac begin ... ", 0);

        for (int i = 0; i < files.Length; i++)
        {
            var srcfile = files[i];
            var relName = srcfile.Substring(basePath.Length)
                .TrimStart('\\', '/')
                .Replace(".lua", ".bytes");
            var destPath = Path.Combine(newFilePath, relName);
            var dir = Path.GetDirectoryName(destPath);
            if (!Directory.Exists(dir))
            {
                Directory.CreateDirectory(dir);
            }

            if (i % 20 == 0)
            {
                UnityEditor.EditorUtility.DisplayProgressBar($"luac ... ({i}/{files.Length}) ", srcfile,
                    i * 1f / files.Length);
            }

            if (!compileBytecode)
            {
                File.Copy(srcfile, destPath, true);
                continue;
            }

            ProcessStartInfo info = new ProcessStartInfo();
            info.FileName = luaCPath;
            info.Arguments = $"-o \"{destPath}\" \"{srcfile}\"";
            info.UseShellExecute = false;
            info.CreateNoWindow = true;
            info.RedirectStandardError = true;
            using (Process process = Process.Start(info))
            {
                process.WaitForExit();
                var errOutput = process.StandardError.ReadToEnd();
                // 以退出码 + 产物文件为准（luac 语法/IO 错误时退出码非 0；stderr 仅用于拼错误信息）
                if (process.ExitCode != 0 || !File.Exists(destPath) ||
                    new FileInfo(destPath).Length == 0)
                {
                    var errMsg = $"lua compile error: {srcfile}\n stderr:{errOutput}";
                    compileErrors.AppendLine(errMsg);
                    Debug.LogError(errMsg);
                }
            }
        }

        UnityEditor.EditorUtility.ClearProgressBar();

        // 删除多余的meta
        var files2 = Directory.GetFiles(newFilePath, "*.meta", SearchOption.AllDirectories);
        foreach (var file in files2)
        {
            string luafile = file.Remove(file.IndexOf(".meta"));
            if (!File.Exists(luafile) && !Directory.Exists(luafile))
            {
                File.Delete(file);
            }
        }
        if (compileErrors.Length > 0)
        {
            throw new Exception(compileErrors.ToString());
        }

        AssetDatabase.Refresh();
    }

}
