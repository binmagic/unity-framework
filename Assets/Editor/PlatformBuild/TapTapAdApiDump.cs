/**
 * [INPUT]: 依赖反射（AppDomain 程序集扫描，不 using 任何插件类型，任意 Package 集合可编译）、UnityEditor 菜单
 * [OUTPUT]: 对外提供 TapTapAdApiDump.Dump()：把 TapTapMiniGame.Tap 的广告方法与广告相关类型的
 *          字段/属性/事件/方法全貌打进 Unity 日志，供 TapTapAdService 填 typed 实现（S1.5 编译验证前置）
 * [POS]: Assets/Editor/PlatformBuild 的 TapTap 广告 API 勘察工具。广告封装在 dll（无源码），
 *      用反射 dump 代替猜签名；批处理：-executeMethod TapTapAdApiDump.Dump
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md；只读勘察，不改任何资产
 */

using System;
using System.Linq;
using System.Reflection;
using System.Text;
using UnityEditor;
using UnityEngine;

public static class TapTapAdApiDump
{
    [MenuItem("Build/渠道工具/TapTap/4. Dump Ad API (S1.5)", false, 2130)]
    public static void Dump()
    {
        var sb = new StringBuilder();
        sb.AppendLine("========== TapTap Ad API Dump ==========");

        // 1) 列出所有 taptap/minihost 相关程序集（Tap 可能分布在源码 asmdef 与预编译 dll 两处）
        var asms = AppDomain.CurrentDomain.GetAssemblies()
            .Where(a => a.FullName.IndexOf("taptap", StringComparison.OrdinalIgnoreCase) >= 0
                     || a.FullName.IndexOf("minihost", StringComparison.OrdinalIgnoreCase) >= 0
                     || a.FullName.IndexOf("Tap", StringComparison.Ordinal) >= 0)
            .ToArray();
        foreach (var a in asms) sb.AppendLine("[Assembly] " + a.FullName);

        // 2) 全程序集搜索广告创建方法，打印声明类型与完整签名
        sb.AppendLine("---- Create*Ad methods (all assemblies) ----");
        foreach (var asm in asms)
        {
            Type[] types;
            try { types = asm.GetTypes(); }
            catch (ReflectionTypeLoadException ex) { types = ex.Types.Where(t => t != null).ToArray(); }
            foreach (var t in types.Where(t => t != null))
            {
                MethodInfo[] methods;
                try { methods = t.GetMethods(BindingFlags.Public | BindingFlags.Static | BindingFlags.Instance | BindingFlags.DeclaredOnly); }
                catch { continue; }
                foreach (var m in methods.Where(m => m.Name.IndexOf("RewardedVideo", StringComparison.Ordinal) >= 0
                                                  || m.Name.IndexOf("BannerAd", StringComparison.Ordinal) >= 0
                                                  || m.Name.IndexOf("InterstitialAd", StringComparison.Ordinal) >= 0
                                                  || m.Name.IndexOf("CustomAd", StringComparison.Ordinal) >= 0))
                {
                    sb.AppendLine("[" + asm.GetName().Name + "] " + t.FullName + " :: " + MethodSig(m));
                }
            }
        }

        // 3) 广告相关类型全貌（字段/属性/事件/方法），跨所有相关程序集
        foreach (var asm in asms)
        {
            Type[] types;
            try { types = asm.GetTypes(); }
            catch (ReflectionTypeLoadException ex) { types = ex.Types.Where(t => t != null).ToArray(); }
            foreach (var t in types.Where(t => t != null && IsAdType(t.Name)).OrderBy(t => t.Name))
            {
                sb.AppendLine("---- [" + asm.GetName().Name + "] " + t.FullName + (t.IsEnum ? " (enum)" : "") + " ----");
                if (t.IsEnum)
                {
                    foreach (var n in Enum.GetNames(t)) sb.AppendLine("  " + n + " = " + Convert.ToInt32(Enum.Parse(t, n)));
                    continue;
                }
                foreach (var f in t.GetFields(BindingFlags.Public | BindingFlags.Instance | BindingFlags.Static))
                    sb.AppendLine("  field " + TypeName(f.FieldType) + " " + f.Name);
                foreach (var p in t.GetProperties(BindingFlags.Public | BindingFlags.Instance | BindingFlags.Static))
                    sb.AppendLine("  prop " + TypeName(p.PropertyType) + " " + p.Name);
                foreach (var e in t.GetEvents(BindingFlags.Public | BindingFlags.Instance | BindingFlags.Static))
                    sb.AppendLine("  event " + TypeName(e.EventHandlerType) + " " + e.Name);
                foreach (var m in t.GetMethods(BindingFlags.Public | BindingFlags.Instance | BindingFlags.Static | BindingFlags.DeclaredOnly))
                    sb.AppendLine("  method " + MethodSig(m));
                // 嵌套类型（如 TapCreateBannerAdParam.Style）
                foreach (var nt in t.GetNestedTypes(BindingFlags.Public))
                {
                    sb.AppendLine("  nested " + nt.Name);
                    foreach (var f in nt.GetFields(BindingFlags.Public | BindingFlags.Instance | BindingFlags.Static))
                        sb.AppendLine("    field " + TypeName(f.FieldType) + " " + f.Name);
                }
            }
        }

        sb.AppendLine("========== Dump End ==========");
        Debug.Log(sb.ToString());
    }

    private static bool IsAdType(string name)
    {
        return name.IndexOf("Rewarded", StringComparison.Ordinal) >= 0
            || name.IndexOf("Banner", StringComparison.Ordinal) >= 0
            || name.IndexOf("Interstitial", StringComparison.Ordinal) >= 0
            || name.IndexOf("ADOn", StringComparison.Ordinal) >= 0
            || (name.StartsWith("Tap") && name.EndsWith("Ad"))
            || name.IndexOf("AdParam", StringComparison.Ordinal) >= 0
            || name.IndexOf("AdStyle", StringComparison.Ordinal) >= 0
            || name == "GeneralCallbackResult" || name == "RequestFailCallbackErr"
            || name == "SystemInfo" || name == "TapBaseAd"
            || name == "Style" || name == "TapAdBaseStyle"
            || name == "TapTextResponse" || name == "TapADErrorResponse"
            || name == "TapADLoadResponse" || name == "TapADResizeResponse";
    }

    private static string MethodSig(MethodInfo m)
    {
        var ps = string.Join(", ", m.GetParameters().Select(p => TypeName(p.ParameterType) + " " + p.Name));
        return (m.IsStatic ? "static " : "") + TypeName(m.ReturnType) + " " + m.Name + "(" + ps + ")";
    }

    private static string TypeName(Type t)
    {
        if (t.IsGenericType)
        {
            var args = string.Join(",", t.GetGenericArguments().Select(TypeName));
            var name = t.Name;
            int idx = name.IndexOf('`');
            if (idx >= 0) name = name.Substring(0, idx);
            return name + "<" + args + ">";
        }
        return t.Name;
    }
}