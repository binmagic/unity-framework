/**
 * [INPUT]: 依赖 System.Text,依赖 UiBindingPlan
 * [OUTPUT]: 对外提供 LuaScriptEmitter 的 Config/View/Ctrl 三个文本
 * [POS]: UIRecognize 的 Lua 骨架生成器,只产字符串不写磁盘,换行固定 LF 以对齐现有窗口文件
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.Collections.Generic;
using System.Text;

/// <summary>
/// 生成与 LianLianMain 三件套同结构的 Lua。文本组件一律用 UINewTMPText,不用已弃用的 UITextMeshProUGUIEx。
/// </summary>
public static class LuaScriptEmitter
{
    public const string LineEnding = "\n";
    public const string Indent = "    ";

    public static string EmitConfig(string windowName)
    {
        var lua = new StringBuilder();
        lua.Append("local ").Append(windowName).Append(" = {").Append(LineEnding);
        Line(lua, 1, "Name = UIWindowNames." + windowName + ",");
        Line(lua, 1, "Layer = UILayer.Normal,");
        Line(lua, 1, "View = require \"UI.Generated." + windowName + "." + windowName + "View\",");
        Line(lua, 1, "Ctrl = require \"UI.Generated." + windowName + "." + windowName + "Ctrl\",");
        Line(lua, 1, "PrefabPath = \"Assets/Main/Prefabs/UI/Generated/" + windowName + ".prefab\",");
        Line(lua, 1, "Priority = 4,");
        Line(lua, 1, "isBlur = false,");
        Line(lua, 1, "hideCamera = false,");
        lua.Append("}").Append(LineEnding).Append(LineEnding);
        lua.Append("return {").Append(LineEnding);
        Line(lua, 1, windowName + " = " + windowName + ",");
        lua.Append("}").Append(LineEnding);
        return lua.ToString();
    }

    public static string EmitCtrl(string windowName)
    {
        var lua = new StringBuilder();
        lua.Append("--[[").Append(LineEnding);
        lua.Append("-- ").Append(windowName).Append(" 控制器（由识图生成工具生成，业务逻辑请在此编写）").Append(LineEnding);
        lua.Append("--]]").Append(LineEnding).Append(LineEnding);
        lua.Append("local ").Append(windowName).Append("Ctrl = BaseClass(\"").Append(windowName).Append("Ctrl\", UIBaseCtrl)");
        lua.Append(LineEnding).Append(LineEnding);
        lua.Append("return ").Append(windowName).Append("Ctrl").Append(LineEnding);
        return lua.ToString();
    }

    public static string EmitView(string windowName, IReadOnlyList<UiBindingPlan> bindings)
    {
        var lua = new StringBuilder();
        lua.Append("--[[").Append(LineEnding);
        lua.Append("-- ").Append(windowName).Append(" 视图（由识图生成工具生成，可自由修改）").Append(LineEnding);
        lua.Append("--]]").Append(LineEnding).Append(LineEnding);
        lua.Append("local ").Append(windowName).Append("View = BaseClass(\"").Append(windowName).Append("View\", UIBaseView)");
        lua.Append(LineEnding);
        lua.Append("local base = UIBaseView").Append(LineEnding).Append(LineEnding);
        Function(lua, windowName, "OnCreate",
            "base.OnCreate(self)",
            "self:ComponentDefine()",
            "self:DataDefine()");
        EmitComponentDefine(lua, windowName, bindings);
        Function(lua, windowName, "DataDefine");
        Function(lua, windowName, "DataDestroy");
        Function(lua, windowName, "OnEnable",
            "base.OnEnable(self)",
            "self:RefreshView()");
        EmitRefresh(lua, windowName, bindings);
        EmitClicks(lua, windowName, bindings);
        Function(lua, windowName, "OnAddListener", "base.OnAddListener(self)");
        Function(lua, windowName, "OnRemoveListener", "base.OnRemoveListener(self)");
        Function(lua, windowName, "OnDisable", "base.OnDisable(self)");
        Function(lua, windowName, "OnDestroy",
            "self:DataDestroy()",
            "base.OnDestroy(self)");
        lua.Append("return ").Append(windowName).Append("View").Append(LineEnding);
        return lua.ToString();
    }

    static void EmitComponentDefine(StringBuilder lua, string windowName, IReadOnlyList<UiBindingPlan> bindings)
    {
        lua.Append("function ").Append(windowName).Append("View:ComponentDefine()").Append(LineEnding);
        if (bindings != null)
        {
            foreach (var binding in bindings)
            {
                Line(lua, 1, "self." + binding.FieldName + " = self:AddComponent(" + binding.LuaComponent + ", \"" + binding.NodePath + "\")");
            }

            var hasClick = false;
            foreach (var binding in bindings)
            {
                if (!binding.EmitOnClick)
                {
                    continue;
                }

                if (!hasClick)
                {
                    lua.Append(LineEnding);
                    hasClick = true;
                }

                Line(lua, 1, "self." + binding.FieldName + ":SetOnClick(BindCallback(self, self.On" + Pascal(binding.FieldName) + "Click))");
            }
        }

        lua.Append("end").Append(LineEnding).Append(LineEnding);
    }

    static void EmitRefresh(StringBuilder lua, string windowName, IReadOnlyList<UiBindingPlan> bindings)
    {
        lua.Append("function ").Append(windowName).Append("View:RefreshView()").Append(LineEnding);
        if (bindings != null)
        {
            foreach (var binding in bindings)
            {
                if (string.IsNullOrEmpty(binding.Text))
                {
                    continue;
                }

                Line(lua, 1, "if self." + binding.FieldName + " then");
                Line(lua, 2, "self." + binding.FieldName + ":SetText(\"" + Escape(binding.Text) + "\")");
                Line(lua, 1, "end");
            }
        }

        lua.Append("end").Append(LineEnding).Append(LineEnding);
    }

    static void EmitClicks(StringBuilder lua, string windowName, IReadOnlyList<UiBindingPlan> bindings)
    {
        if (bindings == null)
        {
            return;
        }

        foreach (var binding in bindings)
        {
            if (!binding.EmitOnClick)
            {
                continue;
            }

            Function(lua, windowName, "On" + Pascal(binding.FieldName) + "Click");
        }
    }

    static void Function(StringBuilder lua, string windowName, string name, params string[] body)
    {
        lua.Append("function ").Append(windowName).Append("View:").Append(name).Append("()").Append(LineEnding);
        foreach (var line in body)
        {
            Line(lua, 1, line);
        }

        lua.Append("end").Append(LineEnding).Append(LineEnding);
    }

    static void Line(StringBuilder lua, int indent, string text)
    {
        for (var i = 0; i < indent; i++)
        {
            lua.Append(Indent);
        }

        lua.Append(text).Append(LineEnding);
    }

    static string Pascal(string fieldName)
    {
        if (string.IsNullOrEmpty(fieldName))
        {
            return "Node";
        }

        return char.ToUpperInvariant(fieldName[0]) + fieldName.Substring(1);
    }

    static string Escape(string text)
    {
        return (text ?? string.Empty).Replace("\\", "\\\\").Replace("\"", "\\\"");
    }
}
