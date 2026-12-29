/**
 * [INPUT]: 依赖 GameAgentProtocol(GameAgentFault)、GameAgentJson、GameAgentLog、
 *          UnityEngine.UI(InputField/Toggle/Slider/Dropdown)、TMPro(TMP_InputField/TMP_Dropdown)
 * [OUTPUT]: 对外提供 GameAgentFieldAct（input / set 两个动词的写入 + 回读）与 GameAgentFieldOutcome
 * [POS]: game-mcp 桥的字段类动作实现（技术实现 §5.2 / §5.3）。
 *        这两个动词不走射线注入：直接写原生组件的值并让组件自己派发 onValueChanged / onEndEdit，
 *        因此回执 bypassUi 恒为 true——它与玩家点击走的是同一段组件代码，但不是同一段输入通路。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 三条硬规矩：
 *   1. 写入后必须回读，回读值与期望不一致回 GAME_ERROR（附实际值）。不回读的「成功」等于谎报。
 *   2. 值没变也要派发一次回调（Unity 的 Toggle/Dropdown/InputField 在值未变时会静默早退），
 *      并在回执里标 noop: true —— Agent 需要知道「我确实写进去了，只是值本来就一样」。
 *   3. 密码框一律 POLICY_DENIED，不做任何写入尝试。
 */

using System;
using TMPro;
using UnityEngine;
using UnityEngine.UI;

/// <summary>input / set 的执行结果。</summary>
public sealed class GameAgentFieldOutcome
{
    /// <summary>值本来就没变（回调是桥补发的）。</summary>
    public bool Noop;

    /// <summary>写入后回读到的实际值。</summary>
    public GameAgentJson ValueAfter;

    /// <summary>需要告诉 Agent 的补充说明（如超长截断）。</summary>
    public string Hint;

    /// <summary>是否绕过输入通路（字段类动作恒为 true）。</summary>
    public bool BypassUi = true;
}

/// <summary>input / set 的桥侧实现。</summary>
public static class GameAgentFieldAct
{
    // ------------------------------------------------------------------
    // input
    // ------------------------------------------------------------------

    /// <summary>
    /// 往输入框写文本。text 为 null 表示只清空（需 clear=true）。
    /// </summary>
    public static bool TryInput(
        GameObject target,
        GameAgentJson textNode,
        bool submit,
        bool clear,
        out GameAgentFieldOutcome outcome,
        out GameAgentFault fault)
    {
        outcome = new GameAgentFieldOutcome();
        fault = null;

        if (target == null)
        {
            fault = GameAgentFault.Create("NODE_NOT_FOUND", "目标对象已销毁", "重新 game_observe，用 filter 找");
            return false;
        }

        InputField field = target.GetComponent<InputField>();
        TMP_InputField tmpField = field == null ? target.GetComponent<TMP_InputField>() : null;

        if (field == null && tmpField == null)
        {
            fault = GameAgentFault.Create("INVALID_ARGS",
                "该节点不是输入框（既没有 InputField 也没有 TMP_InputField）",
                "用 game_observe 找 kind=input 的控件");
            return false;
        }

        // 密码框：一律拒绝，连写入尝试都不做。
        if (field != null)
        {
            if (field.contentType == InputField.ContentType.Password)
            {
                fault = PasswordDenied(target);
                return false;
            }
        }
        else if (tmpField.contentType == TMP_InputField.ContentType.Password)
        {
            fault = PasswordDenied(target);
            return false;
        }

        // 可用性：组件自己说了不算数就拒绝（observe 的 state 可能滞后一帧）。
        bool interactable = field != null ? field.interactable : tmpField.interactable;
        bool readOnly = field != null ? field.readOnly : tmpField.readOnly;
        if (!interactable || readOnly)
        {
            fault = GameAgentFault.Create("NODE_DISABLED",
                "输入框不可编辑（interactable=" + interactable + ", readOnly=" + readOnly + "）",
                "看 hints 与 window 视图确认原因");
            return false;
        }

        bool hasText = textNode != null && textNode.IsString;
        if (!hasText && !clear)
        {
            fault = GameAgentFault.Create("INVALID_ARGS",
                "input 缺少 text",
                "text 传已合成字符串（旧输入栈下 IME 不可控，中文必须先合成好）；只清空请传 clear: true");
            return false;
        }

        string desired = hasText ? textNode.AsString(string.Empty) : string.Empty;

        int limit = field != null ? field.characterLimit : tmpField.characterLimit;
        string expected = Normalize(desired, limit, field != null ? field.lineType == InputField.LineType.SingleLine
                                                                 : tmpField.lineType == TMP_InputField.LineType.SingleLine);

        try
        {
            if (field != null)
            {
                field.ActivateInputField();
            }
            else
            {
                tmpField.ActivateInputField();
            }
        }
        catch (Exception e)
        {
            // 激活失败不影响写入，只记日志。
            GameAgentLog.VerboseLog("激活输入框失败（忽略）: " + e.Message);
        }

        string before = field != null ? field.text : tmpField.text;

        if (field != null)
        {
            field.text = desired;
        }
        else
        {
            tmpField.text = desired;
        }

        string actual = field != null ? field.text : tmpField.text;

        // Unity 的 SetText 在值未变时直接 return，不派发 onValueChanged。
        // 桥补发一次，让监听者仍然看到「这次写入发生过」，并在回执标 noop。
        if (string.Equals(before, desired, StringComparison.Ordinal))
        {
            outcome.Noop = true;
            if (field != null)
            {
                field.onValueChanged.Invoke(actual);
            }
            else
            {
                tmpField.onValueChanged.Invoke(actual);
            }
        }

        if (!string.Equals(actual, expected, StringComparison.Ordinal))
        {
            fault = GameAgentFault.Create("GAME_ERROR",
                "写入后回读不一致：期望 \"" + expected + "\"，实际 \"" + actual + "\"",
                "输入框可能被 onValidateInput / characterValidation 改写了内容");
            return false;
        }

        if (hasText && expected.Length < desired.Length)
        {
            outcome.Hint = "超出 characterLimit=" + limit + "，已截断为 " + expected.Length + " 字符";
        }

        if (submit)
        {
            if (field != null)
            {
                field.onEndEdit.Invoke(actual);
            }
            else
            {
                tmpField.onEndEdit.Invoke(actual);
            }
        }

        outcome.ValueAfter = GameAgentJson.From(actual);
        return true;
    }

    /// <summary>按 Unity 自己的规则算期望值：去 \0、单行去换行与制表、按 characterLimit 截断。</summary>
    private static string Normalize(string value, int characterLimit, bool singleLine)
    {
        if (value == null)
        {
            return string.Empty;
        }

        string result = value.Replace("\0", string.Empty);
        if (singleLine)
        {
            result = result.Replace("\n", string.Empty).Replace("\t", string.Empty);
        }

        if (characterLimit > 0 && result.Length > characterLimit)
        {
            result = result.Substring(0, characterLimit);
        }

        return result;
    }

    private static GameAgentFault PasswordDenied(GameObject target)
    {
        return GameAgentFault.Create("POLICY_DENIED",
            "目标是密码框，拒绝写入: " + target.name,
            "密码一律不代填；报告用户，由用户自己输入");
    }

    // ------------------------------------------------------------------
    // set
    // ------------------------------------------------------------------

    /// <summary>
    /// 赋值类动作。kind 取 toggle | slider | select。
    /// </summary>
    public static bool TrySet(
        GameObject target,
        GameAgentJson kindNode,
        GameAgentJson valueNode,
        GameAgentJson indexNode,
        out GameAgentFieldOutcome outcome,
        out GameAgentFault fault)
    {
        outcome = new GameAgentFieldOutcome();
        fault = null;

        if (target == null)
        {
            fault = GameAgentFault.Create("NODE_NOT_FOUND", "目标对象已销毁", "重新 game_observe，用 filter 找");
            return false;
        }

        string kind = kindNode != null && kindNode.IsString ? kindNode.AsString(null) : null;
        if (string.IsNullOrEmpty(kind))
        {
            fault = GameAgentFault.Create("INVALID_ARGS", "set 缺少 kind",
                "kind 取 toggle | slider | select");
            return false;
        }

        switch (kind)
        {
            case "toggle":
                return TrySetToggle(target, valueNode, out outcome, out fault);
            case "slider":
                return TrySetSlider(target, valueNode, out outcome, out fault);
            case "select":
                return TrySetSelect(target, valueNode, indexNode, out outcome, out fault);
            default:
                fault = GameAgentFault.Create("INVALID_ARGS", "未知 set kind: " + kind,
                    "kind 取 toggle | slider | select");
                return false;
        }
    }

    private static bool TrySetToggle(
        GameObject target,
        GameAgentJson valueNode,
        out GameAgentFieldOutcome outcome,
        out GameAgentFault fault)
    {
        outcome = new GameAgentFieldOutcome();
        fault = null;

        Toggle toggle = target.GetComponent<Toggle>();
        if (toggle == null)
        {
            fault = GameAgentFault.Create("INVALID_ARGS",
                "该节点没有 Toggle 组件，无法执行 set(toggle)",
                "用 game_observe 找 kind=toggle 的控件");
            return false;
        }

        if (valueNode == null || !valueNode.IsBoolean)
        {
            fault = GameAgentFault.Create("INVALID_ARGS",
                "set(toggle) 的 value 必须是布尔值",
                "传 true / false");
            return false;
        }

        if (!toggle.interactable || !toggle.enabled)
        {
            fault = GameAgentFault.Create("NODE_DISABLED", "开关不可用",
                "看 hints 与 window 视图确认原因");
            return false;
        }

        bool desired = valueNode.AsBool(false);
        bool before = toggle.isOn;

        toggle.isOn = desired;

        if (before == desired)
        {
            // Toggle.isOn 在值未变时不派发回调，桥补发一次并标 noop。
            outcome.Noop = true;
            toggle.onValueChanged.Invoke(desired);
        }

        bool actual = toggle.isOn;
        if (actual != desired)
        {
            fault = GameAgentFault.Create("GAME_ERROR",
                "写入后回读不一致：期望 " + desired + "，实际 " + actual,
                "开关可能被 ToggleGroup 或业务回调改回去了");
            return false;
        }

        outcome.ValueAfter = GameAgentJson.From(actual);
        return true;
    }

    private static bool TrySetSlider(
        GameObject target,
        GameAgentJson valueNode,
        out GameAgentFieldOutcome outcome,
        out GameAgentFault fault)
    {
        outcome = new GameAgentFieldOutcome();
        fault = null;

        Slider slider = target.GetComponent<Slider>();
        if (slider == null)
        {
            fault = GameAgentFault.Create("INVALID_ARGS",
                "该节点没有 Slider 组件，无法执行 set(slider)",
                "用 game_observe 找 kind=slider 的控件");
            return false;
        }

        if (valueNode == null || !valueNode.IsNumber)
        {
            fault = GameAgentFault.Create("INVALID_ARGS",
                "set(slider) 的 value 必须是数字",
                "范围 " + slider.minValue + " .. " + slider.maxValue);
            return false;
        }

        if (!slider.interactable || !slider.enabled)
        {
            fault = GameAgentFault.Create("NODE_DISABLED", "滑条不可用",
                "看 hints 与 window 视图确认原因");
            return false;
        }

        float desired = (float)valueNode.AsDouble(0d);
        if (desired < slider.minValue || desired > slider.maxValue)
        {
            fault = GameAgentFault.Create("INVALID_ARGS",
                "value 越界: " + desired + "（范围 " + slider.minValue + " .. " + slider.maxValue + "）",
                "滑条不做静默钳制，越界直接拒绝");
            return false;
        }

        float before = slider.value;
        slider.value = desired;

        if (Mathf.Approximately(before, desired))
        {
            outcome.Noop = true;
            slider.onValueChanged.Invoke(slider.value);
        }

        float actual = slider.value;
        if (slider.wholeNumbers)
        {
            desired = Mathf.Round(desired);
        }

        if (Mathf.Abs(actual - desired) > 0.0001f)
        {
            fault = GameAgentFault.Create("GAME_ERROR",
                "写入后回读不一致：期望 " + desired + "，实际 " + actual,
                "滑条可能被业务回调改回去了");
            return false;
        }

        outcome.ValueAfter = GameAgentJson.From((double)actual);
        return true;
    }

    private static bool TrySetSelect(
        GameObject target,
        GameAgentJson valueNode,
        GameAgentJson indexNode,
        out GameAgentFieldOutcome outcome,
        out GameAgentFault fault)
    {
        outcome = new GameAgentFieldOutcome();
        fault = null;

        Dropdown dropdown = target.GetComponent<Dropdown>();
        TMP_Dropdown tmpDropdown = dropdown == null ? target.GetComponent<TMP_Dropdown>() : null;

        if (dropdown == null && tmpDropdown == null)
        {
            fault = GameAgentFault.Create("INVALID_ARGS",
                "该节点没有 Dropdown / TMP_Dropdown 组件，无法执行 set(select)",
                "用 game_observe 找 kind=select 的控件");
            return false;
        }

        bool interactable = dropdown != null ? dropdown.interactable : tmpDropdown.interactable;
        if (!interactable)
        {
            fault = GameAgentFault.Create("NODE_DISABLED", "下拉框不可用",
                "看 hints 与 window 视图确认原因");
            return false;
        }

        int optionCount = dropdown != null ? dropdown.options.Count : tmpDropdown.options.Count;
        if (optionCount == 0)
        {
            fault = GameAgentFault.Create("INVALID_ARGS", "下拉框没有选项", "先确认业务是否填充了选项");
            return false;
        }

        int desired;
        if (indexNode != null && indexNode.IsNumber)
        {
            desired = indexNode.AsInt(-1);
            if (desired < 0 || desired >= optionCount)
            {
                fault = GameAgentFault.Create("INVALID_ARGS",
                    "index 越界: " + desired + "（共 " + optionCount + " 项）",
                    "index 从 0 起");
                return false;
            }
        }
        else if (valueNode != null && valueNode.IsString)
        {
            string wanted = valueNode.AsString(string.Empty);
            desired = -1;
            for (int i = 0; i < optionCount; i++)
            {
                string text = dropdown != null ? dropdown.options[i].text : tmpDropdown.options[i].text;
                if (string.Equals(text, wanted, StringComparison.Ordinal))
                {
                    desired = i;
                    break;
                }
            }

            if (desired < 0)
            {
                fault = GameAgentFault.Create("INVALID_ARGS",
                    "下拉框里没有文本为 \"" + wanted + "\" 的选项",
                    "用 game_observe 看当前选项，或改传 index");
                return false;
            }
        }
        else
        {
            fault = GameAgentFault.Create("INVALID_ARGS",
                "set(select) 需要 index（数字）或 value（选项文本）",
                "二选一");
            return false;
        }

        int before = dropdown != null ? dropdown.value : tmpDropdown.value;

        if (dropdown != null)
        {
            dropdown.value = desired;
        }
        else
        {
            tmpDropdown.value = desired;
        }

        if (before == desired)
        {
            // Dropdown.Set 在值未变时早退，桥补发一次回调并标 noop。
            outcome.Noop = true;
            if (dropdown != null)
            {
                dropdown.onValueChanged.Invoke(desired);
            }
            else
            {
                tmpDropdown.onValueChanged.Invoke(desired);
            }
        }

        int actual = dropdown != null ? dropdown.value : tmpDropdown.value;
        if (actual != desired)
        {
            fault = GameAgentFault.Create("GAME_ERROR",
                "写入后回读不一致：期望 index " + desired + "，实际 " + actual,
                "下拉框可能被业务回调改回去了");
            return false;
        }

        string actualText = dropdown != null ? dropdown.options[actual].text : tmpDropdown.options[actual].text;
        outcome.ValueAfter = GameAgentJson.From((long)actual);
        outcome.Hint = "已选中 \"" + actualText + "\"（index " + actual + "）；" +
                       "下拉框走直接赋值而非展开后点选项，故 bypassUi=true";
        return true;
    }
}
