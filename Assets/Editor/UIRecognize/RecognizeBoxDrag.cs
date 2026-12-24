/**
 * [INPUT]: dest 绘制矩形、选中节点、鼠标事件
 * [OUTPUT]: 对外提供边线命中、移动/缩放手势、悬停光标,以及属性区像素 Rect 字段
 * [POS]: UIRecognize 左栏绿框的拖拽会话,不是 EditorWindow;窗口持有实例,busy 时不进手势;选中只留线框,无把手;属性区 Pos X/Y Width/Height 也在这里画
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using UnityEditor;
using UnityEngine;

/// <summary>
/// 选中绿框的边线缩放与框内平移。几何写入走 RecognizeNode.TrySetRect。
/// </summary>
public sealed class RecognizeBoxDrag
{
    public enum Handle
    {
        None,
        Move,
        N,
        S,
        E,
        W,
        NE,
        NW,
        SE,
        SW
    }

    public const string RectFieldPrefix = "uirecognize-rect";
    public const float HitPad = 8f;
    const float MinSize = 0.01f;
    static readonly int Hint = "uirecognize-box-drag".GetHashCode();

    int controlId;
    Handle handle;
    string nodeId = string.Empty;
    float originX;
    float originY;
    float originW;
    float originH;
    Vector2 originImage;
    bool dirty;

    public static Rect ToScreen(Rect dest, RecognizeNode node)
    {
        return new Rect(
            dest.x + node.x * dest.width,
            dest.y + node.y * dest.height,
            node.w * dest.width,
            node.h * dest.height);
    }

    public static Vector2 ToImage(Rect dest, Vector2 mouse)
    {
        return new Vector2(
            dest.width <= 0f ? 0f : (mouse.x - dest.x) / dest.width,
            dest.height <= 0f ? 0f : (mouse.y - dest.y) / dest.height);
    }

    public static Handle HitHandle(Rect screenBox, Vector2 mouse)
    {
        var best = Handle.None;
        var bestDist = HitPad;
        // 先上下后左右,等距时左右覆盖上下。
        TryEdge(Handle.N, Mathf.Abs(mouse.y - screenBox.yMin), mouse.x, screenBox.xMin, screenBox.xMax, ref best, ref bestDist);
        TryEdge(Handle.S, Mathf.Abs(mouse.y - screenBox.yMax), mouse.x, screenBox.xMin, screenBox.xMax, ref best, ref bestDist);
        TryEdge(Handle.W, Mathf.Abs(mouse.x - screenBox.xMin), mouse.y, screenBox.yMin, screenBox.yMax, ref best, ref bestDist);
        TryEdge(Handle.E, Mathf.Abs(mouse.x - screenBox.xMax), mouse.y, screenBox.yMin, screenBox.yMax, ref best, ref bestDist);
        if (best != Handle.None)
        {
            return best;
        }

        return screenBox.Contains(mouse) ? Handle.Move : Handle.None;
    }

    public static void Propose(
        Handle handle,
        float ox,
        float oy,
        float ow,
        float oh,
        Vector2 startImage,
        Vector2 imageMouse,
        out float x,
        out float y,
        out float w,
        out float h)
    {
        x = ox;
        y = oy;
        w = ow;
        h = oh;
        if (handle == Handle.Move)
        {
            x = Mathf.Clamp(ox + (imageMouse.x - startImage.x), 0f, 1f - ow);
            y = Mathf.Clamp(oy + (imageMouse.y - startImage.y), 0f, 1f - oh);
            return;
        }

        var imgX = Mathf.Clamp01(imageMouse.x);
        var imgY = Mathf.Clamp01(imageMouse.y);
        var right = ox + ow;
        var bottom = oy + oh;
        if (handle == Handle.E || handle == Handle.NE || handle == Handle.SE)
        {
            w = Mathf.Clamp(imgX - ox, MinSize, 1f - ox);
        }

        if (handle == Handle.W || handle == Handle.NW || handle == Handle.SW)
        {
            x = Mathf.Clamp(imgX, 0f, right - MinSize);
            w = right - x;
        }

        if (handle == Handle.S || handle == Handle.SE || handle == Handle.SW)
        {
            h = Mathf.Clamp(imgY - oy, MinSize, 1f - oy);
        }

        if (handle == Handle.N || handle == Handle.NE || handle == Handle.NW)
        {
            y = Mathf.Clamp(imgY, 0f, bottom - MinSize);
            h = bottom - y;
        }
    }

    public static bool DrawPixelRect(RecognizeNode node, int imageWidth, int imageHeight)
    {
        var iw = imageWidth > 0 ? imageWidth : 1;
        var ih = imageHeight > 0 ? imageHeight : 1;
        var x = node.x * iw;
        var y = node.y * ih;
        var w = node.w * iw;
        var h = node.h * ih;
        var labelWidth = EditorGUIUtility.labelWidth;
        EditorGUIUtility.labelWidth = 48f;
        EditorGUI.BeginChangeCheck();
        EditorGUILayout.BeginHorizontal();
        GUI.SetNextControlName(RectFieldPrefix + "x");
        x = EditorGUILayout.FloatField("Pos X", x);
        GUI.SetNextControlName(RectFieldPrefix + "w");
        w = EditorGUILayout.FloatField("Width", w);
        EditorGUILayout.EndHorizontal();
        EditorGUILayout.BeginHorizontal();
        GUI.SetNextControlName(RectFieldPrefix + "y");
        y = EditorGUILayout.FloatField("Pos Y", y);
        GUI.SetNextControlName(RectFieldPrefix + "h");
        h = EditorGUILayout.FloatField("Height", h);
        EditorGUILayout.EndHorizontal();
        EditorGUIUtility.labelWidth = labelWidth;
        if (!EditorGUI.EndChangeCheck() || imageWidth <= 0 || imageHeight <= 0)
        {
            return false;
        }

        return node.TrySetRect(x / iw, y / ih, w / iw, h / ih);
    }

    public void DrawHandles(Rect screenBox)
    {
        EditorGUIUtility.AddCursorRect(screenBox, MouseCursor.MoveArrow);
        EditorGUIUtility.AddCursorRect(EdgeBand(screenBox, Handle.N), MouseCursor.ResizeVertical);
        EditorGUIUtility.AddCursorRect(EdgeBand(screenBox, Handle.S), MouseCursor.ResizeVertical);
        EditorGUIUtility.AddCursorRect(EdgeBand(screenBox, Handle.W), MouseCursor.ResizeHorizontal);
        EditorGUIUtility.AddCursorRect(EdgeBand(screenBox, Handle.E), MouseCursor.ResizeHorizontal);
    }

    public void Abort()
    {
        if (controlId != 0 && GUIUtility.hotControl == controlId)
        {
            GUIUtility.hotControl = 0;
        }

        handle = Handle.None;
        nodeId = string.Empty;
        dirty = false;
    }

    public bool HandleEvent(Rect dest, RecognizeTree tree, ref string selectedId, bool busy, out bool changed)
    {
        changed = false;
        controlId = GUIUtility.GetControlID(Hint, FocusType.Passive, dest);
        if (busy)
        {
            Abort();
            return false;
        }

        var current = Event.current;
        if (GUIUtility.hotControl == controlId)
        {
            EditorGUIUtility.AddCursorRect(dest, CursorFor(handle));
            var type = current.rawType;
            if (type == EventType.MouseDrag)
            {
                var node = tree.Find(nodeId);
                if (node == null)
                {
                    Abort();
                    return true;
                }

                float x;
                float y;
                float w;
                float h;
                Propose(handle, originX, originY, originW, originH, originImage, ToImage(dest, current.mousePosition),
                    out x, out y, out w, out h);
                if (!SameRect(node, x, y, w, h) && node.TrySetRect(x, y, w, h))
                {
                    dirty = true;
                    changed = true;
                }

                current.Use();
                return true;
            }

            if (type == EventType.MouseUp)
            {
                GUIUtility.hotControl = 0;
                handle = Handle.None;
                nodeId = string.Empty;
                if (dirty)
                {
                    changed = true;
                    dirty = false;
                }

                current.Use();
                return true;
            }

            return false;
        }

        if (current.type != EventType.MouseDown || current.button != 0 || !dest.Contains(current.mousePosition))
        {
            return false;
        }

        var image = ToImage(dest, current.mousePosition);
        var selected = tree.Find(selectedId);
        RecognizeNode target = null;
        var start = Handle.None;
        if (Editable(selected))
        {
            var hit = HitHandle(ToScreen(dest, selected), current.mousePosition);
            if (hit != Handle.None && hit != Handle.Move)
            {
                target = selected;
                start = hit;
            }
        }

        if (target == null)
        {
            var hit = tree.Hit(image.x, image.y);
            if (hit == null)
            {
                var cleared = selectedId != string.Empty;
                selectedId = string.Empty;
                current.Use();
                return cleared;
            }

            selectedId = hit.id;
            target = hit;
            start = HitHandle(ToScreen(dest, hit), current.mousePosition);
            if (start == Handle.None)
            {
                start = Handle.Move;
            }
        }

        handle = start;
        nodeId = target.id;
        originX = target.x;
        originY = target.y;
        originW = target.w;
        originH = target.h;
        originImage = image;
        dirty = false;
        GUIUtility.hotControl = controlId;
        GUI.FocusControl(null);
        current.Use();
        return true;
    }

    static void TryEdge(Handle handle, float dist, float along, float min, float max, ref Handle best, ref float bestDist)
    {
        if (along < min - HitPad || along > max + HitPad || dist > HitPad)
        {
            return;
        }

        if (dist <= bestDist)
        {
            best = handle;
            bestDist = dist;
        }
    }

    static Rect EdgeBand(Rect screenBox, Handle handle)
    {
        if (handle == Handle.N)
        {
            return new Rect(screenBox.xMin - HitPad, screenBox.yMin - HitPad, screenBox.width + HitPad * 2f, HitPad * 2f);
        }

        if (handle == Handle.S)
        {
            return new Rect(screenBox.xMin - HitPad, screenBox.yMax - HitPad, screenBox.width + HitPad * 2f, HitPad * 2f);
        }

        if (handle == Handle.W)
        {
            return new Rect(screenBox.xMin - HitPad, screenBox.yMin - HitPad, HitPad * 2f, screenBox.height + HitPad * 2f);
        }

        return new Rect(screenBox.xMax - HitPad, screenBox.yMin - HitPad, HitPad * 2f, screenBox.height + HitPad * 2f);
    }

    static bool Editable(RecognizeNode node)
    {
        return node != null && node.id != RecognizeTree.RootId && !node.isTemplate;
    }

    static bool SameRect(RecognizeNode node, float x, float y, float w, float h)
    {
        return Mathf.Approximately(node.x, x)
            && Mathf.Approximately(node.y, y)
            && Mathf.Approximately(node.w, w)
            && Mathf.Approximately(node.h, h);
    }

    static MouseCursor CursorFor(Handle handle)
    {
        if (handle == Handle.N || handle == Handle.S)
        {
            return MouseCursor.ResizeVertical;
        }

        if (handle == Handle.E || handle == Handle.W)
        {
            return MouseCursor.ResizeHorizontal;
        }

        return MouseCursor.MoveArrow;
    }
}
