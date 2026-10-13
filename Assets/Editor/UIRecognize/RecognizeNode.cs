/**
 * [INPUT]: 无 Unity 场景依赖,只保存一次标注里的一个节点
 * [OUTPUT]: 对外提供 RecognizeNode,坐标写入经 TrySetRect
 * [POS]: UIRecognize 标注树的节点,坐标始终相对原图;改父级不改 x/y/w/h;图上拖框与属性区 Slider 共用 TrySetRect
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */

/// <summary>
/// 标注树上的一个节点。根的 id 固定为 root,没有识别框。
/// </summary>
public sealed class RecognizeNode
{
    public string id;
    public string parentId = string.Empty;
    public string name = string.Empty;
    public string typeId = string.Empty;
    public string guessedName = string.Empty;
    public bool isUnknown;
    public float x;
    public float y;
    public float w;
    public float h;
    public string text = string.Empty;
    public bool expanded = true;
    public int siblingIndex;

    /// <summary>
    /// 由 catalog 的 childTemplates 自动生成的结构节点(Button 的 Text、Slider 的 Fill 等)。
    /// 不画框、不参与命中、不能拖拽或删除;改类型时整批重建。
    /// </summary>
    public bool isTemplate;

    /// <summary>
    /// 模型识别出的控件内部文字,已被并入宿主控件。它顶替模板里的同名 Text 节点,
    /// 因此带真实位置与文案,且仍可编辑。
    /// </summary>
    public bool isInnerLabel;

    /// <summary>背景是异形贴图。只作记录,类型仍按功能判定。</summary>
    public bool isIrregular;

    /// <summary>
    /// 对应父节点主组件的序列化字段,如 fillRect、content。生成 prefab 时据此赋值。
    /// </summary>
    public string bindField = string.Empty;

    public bool TrySetRect(float nextX, float nextY, float nextW, float nextH)
    {
        if (nextW < 0.01f || nextH < 0.01f)
        {
            return false;
        }

        if (nextX >= 1f || nextY >= 1f || nextX + nextW <= 0f || nextY + nextH <= 0f)
        {
            return false;
        }

        x = nextX;
        y = nextY;
        w = nextW;
        h = nextH;
        return true;
    }
}
