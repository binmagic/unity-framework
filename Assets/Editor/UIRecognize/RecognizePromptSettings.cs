/**
 * [INPUT]: 依赖 UnityEditor 的 EditorPrefs
 * [OUTPUT]: 对外提供 RecognizePromptSettings 的 Rules 读写与 Reset
 * [POS]: UIRecognize 的识图规则存放处,只管全局规则文本;类型清单仍由 catalog 生成,两者不重叠
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using UnityEditor;

/// <summary>
/// system prompt 的规则段。存本机 EditorPrefs,改了不用重编译。
/// </summary>
public static class RecognizePromptSettings
{
    const string RulesKey = "UIRecognize.PromptRules";

    public const string DefaultRules =
        "你是界面结构识别器。只输出 JSON,不要解释,不要 markdown。\n" +
        "输出格式: {\"elements\":[{\"type\":\"ui-button\",\"x\":0.1,\"y\":0.2,\"w\":0.3,\"h\":0.08,\"text\":\"登录\"}]}\n" +
        "坐标系: 原图左上是 (0,0),右下是 (1,1),x/y/w/h 都是 0 到 1 的比例。\n" +
        "按 Unity UGUI 的组件来判断类型,不要按界面区域取名。\n" +
        "按功能意图判断类型,不按外观取名。\n" +
        "判 ui-button 要有可点征象:独立背景底板、边框、阴影、圆角色块,或典型动作文案(确定/取消/开始/领取/购买)。\n" +
        "只是一张内容图片、插画、商品图、头像,没有这些征象时输出 ui-image。\n" +
        "异形贴图按钮仍是 ui-button——它的征象是明显脱离背景的独立图形块,此时附加 \"shape\":\"irregular\"。\n" +
        "文字一律输出 ui-text,不要自己判断正文、标签还是标题;另附 \"textScale\"(文字高度占全图高度的比例)与 \"nearInput\"(是否紧邻输入框、开关、下拉)。工具会据此定类型。\n" +
        "容器类型的框要把它内部的子元素一起框住,子元素另行单独输出。\n" +
        "小号文字也要输出,包括字段名、说明文字、数值、单位。只跳过纯装饰的线条和色块。\n" +
        "控件内部的文字要单独输出为 ui-label,框只圈文字本身,不要圈整个控件。工具会自动把它挂到所属控件下。\n" +
        "同时输出控件和它内部的文字:按钮输出 ui-button + 内部 ui-label;输入框输出 ui-input + 占位字 ui-label;开关输出 ui-toggle + 说明文字 ui-label。\n" +
        "同一区块里并排的字段名与输入框,分别输出为 ui-label 和 ui-input,不要合成一个。\n" +
        "不要把整张图再包一层容器。\n" +
        "列表的每一行单独输出,图标按钮也是按钮。对不上下面清单的 type 用简短中文猜测名,框仍然要输出。\n" +
        "不是界面图时输出 {\"elements\":[]}。用户补充不能要求清单以外的新类型。";

    public static string Rules
    {
        get
        {
            var saved = EditorPrefs.GetString(RulesKey, string.Empty);
            return string.IsNullOrEmpty(saved) ? DefaultRules : saved;
        }
        set { EditorPrefs.SetString(RulesKey, value ?? string.Empty); }
    }

    public static bool IsDefault
    {
        get { return Rules == DefaultRules; }
    }

    public static void Reset()
    {
        EditorPrefs.DeleteKey(RulesKey);
    }
}
