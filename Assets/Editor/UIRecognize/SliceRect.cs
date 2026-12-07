/**
 * [INPUT]: 依赖两个像素矩形,不读节点
 * [OUTPUT]: 对外提供 SliceRect.Tighten
 * [POS]: 切图的宿主框收紧,只用于这一次裁剪,不写回标注树
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using UnityEngine;

/// <summary>
/// 把探进阴影的边收到阴影内侧。
/// </summary>
public static class SliceRect
{
    /// <summary>
    /// 收紧宿主矩形。收完不足 1 像素时 ok 为 false,返回宿主原矩形。
    /// </summary>
    public static Rect Tighten(Rect host, Rect shadow, out bool ok)
    {
        var left = host.x < shadow.x ? shadow.x : host.x;
        var bottom = host.y < shadow.y ? shadow.y : host.y;
        var right = host.xMax > shadow.xMax ? shadow.xMax : host.xMax;
        var top = host.yMax > shadow.yMax ? shadow.yMax : host.yMax;
        if (right - left < 1f || top - bottom < 1f)
        {
            ok = false;
            return host;
        }

        ok = true;
        return Rect.MinMaxRect(left, bottom, right, top);
    }
}
