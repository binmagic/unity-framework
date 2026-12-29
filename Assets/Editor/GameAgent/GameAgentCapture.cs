/**
 * [INPUT]: 依赖 UnityEngine(ScreenCapture/Texture2D/Color32/Rect/Mathf/Screen)、
 *          GameAgentObserve(快照/归一化 rect/相机)、GameAgentProtocol(GameAgentFault)、
 *          GameAgentJson、GameAgentLog、System(Convert/Stopwatch)
 * [OUTPUT]: 对外提供 GameAgentCapture（screenshot 分发、泵内抓帧、node 裁剪、annotate 画框、
 *          maxWidth 降采样、JPEG 编码 + base64、延迟回执队列、Reset）
 * [POS]: game-mcp 桥的截图能力实现（技术实现 §0.16 / T9.1、契约 methods.screenshot）。
 *        screenshot 是只读方法但天然异步：请求进 Pending，由主线程泵推进，响应经 deferredSend 发出。
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 实现路线由 M9CaptureSpike 实测决定（Logs/game-agent/m9-capture-spike.json）：
 *   ✓ 泵内直接 ScreenCapture.CaptureScreenshotAsTexture —— 拿到含 UI 的真实画面
 *   ✗ UI 相机 + RenderTexture 重绘 —— 只有 1 种颜色，抓不到 UI
 *   ✗ ScreenCapture.CaptureScreenshot(path) 异步写盘 —— 文件始终不出现
 * 设计文档 §0.16 假设的「URP 时序」问题在本工程不成立（m_CustomRenderPipeline = 0，实际 Built-in RP）；
 * 「Overlay Canvas 抓不到 UI」的前提也不成立——预制体的 m_RenderMode: 0 会被 UIOrderInLayerSetUp
 * 在运行时改成 ScreenSpaceCamera。但 RT 重绘这条路实测确实走不通，故不采用。
 *
 * 抓帧放在泵里而不是请求处理里：截图要占主线程（编码 JPEG + base64），
 * 放进请求队列会挤掉同帧其它请求的预算；独立队列由 Tick 推进，与 act / wait 一致。
 *
 * 尺寸约束：契约 transport.limits.screenshotMaxMessageBytes = 16MB，
 * base64 会把体积放大到 4/3，所以 JPEG 字节数上限取 12MB（12 * 4/3 = 16MB）。
 * 超限时先降质量重编，仍超限才回 GAME_ERROR——宁可降质也不要让连接被 close 1009。
 */

using System;
using System.Collections.Generic;
using UnityEngine;

/// <summary>screenshot 的桥侧实现。</summary>
public static class GameAgentCapture
{
    /// <summary>JPEG 编码质量（0-100）。默认 80：界面截图在 80 下已足够辨识文字。</summary>
    public const int DefaultJpegQuality = 80;

    /// <summary>降质重编的最低质量；低于此值文字会糊到无法核对布局。</summary>
    public const int MinJpegQuality = 40;

    /// <summary>
    /// base64 前的 JPEG 字节上限。契约给截图的整消息上限是 16MB，
    /// base64 把体积放大到 4/3，故原始字节取 12MB 刚好不超。
    /// </summary>
    public const int MaxJpegBytes = 12 * 1024 * 1024;

    /// <summary>缺省 maxWidth（不降采样）。</summary>
    public const int DefaultMaxWidth = 0;

    /// <summary>maxWidth 的下限：再小就没有核对布局的意义了。</summary>
    public const int MinMaxWidth = 64;

    /// <summary>maxWidth 的上限：超过屏幕宽度没有意义。</summary>
    public const int MaxMaxWidth = 7680;

    /// <summary>annotate 画框的线宽（像素，按原图分辨率）。</summary>
    private const int BoxThickness = 2;

    /// <summary>annotate 画框的颜色（半透明橙，界面背景多为深色/白色都能看清）。</summary>
    private static readonly Color32 BoxColor = new Color32(255, 128, 0, 255);

    /// <summary>annotate 标签背景色。</summary>
    private static readonly Color32 LabelColor = new Color32(255, 128, 0, 255);

    /// <summary>annotate 标签文字色。</summary>
    private static readonly Color32 LabelTextColor = new Color32(0, 0, 0, 255);

    /// <summary>抓帧前至少等几帧泵：让上一条动作的界面变化先渲染出来。</summary>
    private const int PreFrames = 1;

    private static readonly List<PendingCapture> Pending = new List<PendingCapture>();

    private sealed class PendingCapture
    {
        public GameAgentJson Id;
        public Action<string> Send;
        public IGameAgentContext Context;
        public string Node;
        public bool Annotate;
        public int MaxWidth;
        public int FramesWaited;
        public long StartTicks;
    }

    /// <summary>是否还有等待抓帧的请求。</summary>
    public static bool HasPending
    {
        get { return Pending.Count > 0; }
    }

    /// <summary>清空抓帧队列（退出播放态 / 域重载 / 停桥）。</summary>
    public static void Reset()
    {
        Pending.Clear();
    }

    // ------------------------------------------------------------------
    // 分发
    // ------------------------------------------------------------------

    /// <summary>
    /// 执行 screenshot。response 为 null 表示响应已延后，由 <see cref="Tick"/> 推进后经 deferredSend 发出。
    /// </summary>
    public static void TryScreenshot(
        GameAgentRequest request,
        IGameAgentContext context,
        Action<string> deferredSend,
        out string response)
    {
        response = null;

        string node = request.GetString("node");
        if (node != null && node.Length == 0)
        {
            node = null;
        }

        bool annotate;
        if (!request.TryGetBool("annotate", out annotate))
        {
            annotate = false;
        }

        int maxWidth = DefaultMaxWidth;
        int rawMaxWidth;
        if (request.TryGetInt("maxWidth", out rawMaxWidth))
        {
            if (rawMaxWidth < MinMaxWidth || rawMaxWidth > MaxMaxWidth)
            {
                response = Fail(request, GameAgentFault.Create("INVALID_ARGS",
                    "maxWidth 超出范围: " + rawMaxWidth,
                    "maxWidth 取 " + MinMaxWidth + "–" + MaxMaxWidth + "；不给则不降采样"));
                return;
            }

            maxWidth = rawMaxWidth;
        }

        // node 存在性在这里就验：不要等抓完帧才发现节点不存在，白占一次主线程。
        // rect 留到 Tick 里再取——节点可能在等帧期间移动或销毁。
        if (!string.IsNullOrEmpty(node))
        {
            GameAgentJson snapshot;
            GameAgentFault fault;
            bool cached;
            if (!GameAgentObserve.TrySnapshot("node", null, node, false, context, true,
                    out snapshot, out fault, out cached))
            {
                response = Fail(request, fault);
                return;
            }

            GameAgentJson controls = snapshot["controls"];
            GameAgentJson control = controls != null && controls.IsArray && controls.Count > 0
                ? controls[0]
                : null;
            if (control == null || !control.IsObject)
            {
                response = Fail(request, GameAgentFault.Create("NODE_NOT_FOUND",
                    "当前界面不存在此控件: " + node, "重新 game_observe，用 filter 找"));
                return;
            }
        }

        // Editor 暂停时仍可截图（只读方法，且抓的是当前已渲染的画面），故不做 GAME_PAUSED 门禁。
        Pending.Add(new PendingCapture
        {
            Id = request.Id,
            Send = deferredSend,
            Context = context,
            Node = node,
            Annotate = annotate,
            MaxWidth = maxWidth,
            FramesWaited = 0,
            StartTicks = System.Diagnostics.Stopwatch.GetTimestamp()
        });
    }

    /// <summary>主线程泵每帧调用。</summary>
    public static void Tick()
    {
        if (Pending.Count == 0)
        {
            return;
        }

        for (int i = Pending.Count - 1; i >= 0; i--)
        {
            PendingCapture pending = Pending[i];
            pending.FramesWaited++;

            if (pending.FramesWaited < PreFrames)
            {
                continue;
            }

            Pending.RemoveAt(i);
            Respond(pending, Execute(pending));
        }
    }

    // ------------------------------------------------------------------
    // 抓帧
    // ------------------------------------------------------------------

    private static string Execute(PendingCapture pending)
    {
        Texture2D full = null;

        try
        {
            full = ScreenCapture.CaptureScreenshotAsTexture();
            if (full == null)
            {
                return BuildError(pending, GameAgentFault.Create("GAME_ERROR",
                    "ScreenCapture.CaptureScreenshotAsTexture 返回 null",
                    "确认 Editor 的 Game 视图在渲染；截图能力依赖 Game 视图有实际画面"));
            }

            int fullWidth = full.width;
            int fullHeight = full.height;
            if (fullWidth <= 0 || fullHeight <= 0)
            {
                return BuildError(pending, GameAgentFault.Create("GAME_ERROR",
                    "抓到的画面尺寸非法: " + fullWidth + "x" + fullHeight,
                    "Game 视图可能最小化或未初始化"));
            }

            // ---- node 裁剪 ----
            // rect 是归一化、左上原点；贴图像素是左下原点，y 要翻一次。
            GameAgentJson rectJson = null;
            int cropX = 0;
            int cropY = 0;
            int cropW = fullWidth;
            int cropH = fullHeight;

            if (!string.IsNullOrEmpty(pending.Node))
            {
                float[] norm;
                string rectError;
                if (!TryResolveNodeRect(pending, fullWidth, fullHeight, out norm, out rectError))
                {
                    return BuildError(pending, GameAgentFault.Create("NODE_NOT_FOUND",
                        rectError, "重新 game_observe，用 filter 找"));
                }

                cropX = Mathf.Clamp(Mathf.RoundToInt(norm[0] * fullWidth), 0, fullWidth - 1);
                int top = Mathf.Clamp(Mathf.RoundToInt(norm[1] * fullHeight), 0, fullHeight - 1);
                cropW = Mathf.Clamp(Mathf.RoundToInt(norm[2] * fullWidth), 1, fullWidth - cropX);
                cropH = Mathf.Clamp(Mathf.RoundToInt(norm[3] * fullHeight), 1, fullHeight - top);

                // 左上原点 → 左下原点
                cropY = fullHeight - top - cropH;

                rectJson = GameAgentJson.NewArray();
                rectJson.Add(GameAgentJson.From(norm[0]));
                rectJson.Add(GameAgentJson.From(norm[1]));
                rectJson.Add(GameAgentJson.From(norm[2]));
                rectJson.Add(GameAgentJson.From(norm[3]));
            }

            // ---- 取出像素（裁剪或全幅）----
            // Texture2D 没有带区域的 GetPixels32 重载（只有无参和 miplevel 两个），
            // 裁剪走 GetPixels(x, y, w, h) 再转 Color32，保证后续画框/降采样统一用 Color32。
            Color32[] pixels;
            int width;
            int height;
            if (cropW == fullWidth && cropH == fullHeight)
            {
                pixels = full.GetPixels32();
                width = fullWidth;
                height = fullHeight;
            }
            else
            {
                Color[] region = full.GetPixels(cropX, cropY, cropW, cropH);
                pixels = region == null ? null : ToColor32(region);
                width = cropW;
                height = cropH;
            }

            if (pixels == null || pixels.Length == 0)
            {
                return BuildError(pending, GameAgentFault.Create("GAME_ERROR",
                    "从画面取像素失败（区域 " + cropX + "," + cropY + " " + width + "x" + height + "）",
                    "控件可能刚好贴在屏幕边缘；重新 game_observe 确认 rect"));
            }

            // ---- annotate ----
            // 画在裁剪后的像素上：node 模式下框相对裁剪区域，需要减去裁剪偏移。
            if (pending.Annotate)
            {
                Annotate(pixels, width, height, cropX, cropY, fullWidth, fullHeight, pending);
            }

            // ---- 降采样 ----
            if (pending.MaxWidth > 0 && width > pending.MaxWidth)
            {
                int targetWidth = pending.MaxWidth;
                int targetHeight = Mathf.Max(1, Mathf.RoundToInt((float)height * targetWidth / width));
                Color32[] downsampled = Downsample(pixels, width, height, targetWidth, targetHeight);
                if (downsampled != null)
                {
                    pixels = downsampled;
                    width = targetWidth;
                    height = targetHeight;
                }
            }

            // ---- 编码 ----
            // Texture2D 必须是可读可写才能 EncodeToJPG；这里新建一张再写入像素，
            // 不改抓到的贴图（它是 Unity 内部对象，改 isReadable 会影响后续帧）。
            Texture2D output = new Texture2D(width, height, TextureFormat.RGBA32, false);
            try
            {
                output.SetPixels32(pixels);
                output.Apply(false, false);

                byte[] jpeg = null;
                int quality = DefaultJpegQuality;
                while (true)
                {
                    jpeg = output.EncodeToJPG(quality);
                    if (jpeg != null && jpeg.Length <= MaxJpegBytes)
                    {
                        break;
                    }

                    if (jpeg == null)
                    {
                        return BuildError(pending, GameAgentFault.Create("GAME_ERROR",
                            "JPEG 编码返回 null", "这是 Unity ImageConversion 的异常，附截图参数排查"));
                    }

                    if (quality <= MinJpegQuality)
                    {
                        return BuildError(pending, GameAgentFault.Create("GAME_ERROR",
                            "截图体积 " + (jpeg.Length / 1024) + "KB 在质量降到 " + MinJpegQuality +
                            " 后仍超过上限 " + (MaxJpegBytes / 1024) + "KB",
                            "用 maxWidth 降采样，或只截某个 node"));
                    }

                    quality = Mathf.Max(MinJpegQuality, quality - 20);
                    GameAgentLog.Info("截图体积 " + (jpeg.Length / 1024) + "KB 超限，质量降到 " + quality + " 重编");
                }

                string base64 = Convert.ToBase64String(jpeg);

                GameAgentJson result = GameAgentJson.NewObject();
                result.Set("mime", "image/jpeg");
                result.Set("base64", base64);
                if (rectJson != null)
                {
                    result.Set("rect", rectJson);
                }

                result.Set("width", width);
                result.Set("height", height);
                result.Set("bytes", jpeg.Length);
                result.Set("quality", quality);
                result.Set("atSeq", GameAgentObserve.CurrentSeq);
                result.Set("elapsedMs", ElapsedMs(pending.StartTicks));

                return GameAgentProtocol.BuildResultResponse(pending.Id, result);
            }
            finally
            {
                UnityEngine.Object.DestroyImmediate(output);
            }
        }
        catch (Exception e)
        {
            return BuildError(pending, GameAgentFault.Create("GAME_ERROR",
                "截图失败: " + e.GetType().Name + ": " + e.Message,
                "附 node / annotate / maxWidth 参数排查"));
        }
        finally
        {
            if (full != null)
            {
                UnityEngine.Object.DestroyImmediate(full);
            }
        }
    }

    /// <summary>取 node 的归一化 rect（左上原点）。节点已销毁或拿不到几何时返回 false。</summary>
    private static bool TryResolveNodeRect(
        PendingCapture pending,
        int fullWidth,
        int fullHeight,
        out float[] norm,
        out string error)
    {
        norm = null;
        error = null;

        GameAgentJson snapshot;
        GameAgentFault fault;
        bool cached;
        if (!GameAgentObserve.TrySnapshot("node", null, pending.Node, false, pending.Context, true,
                out snapshot, out fault, out cached))
        {
            error = fault == null
                ? "取节点快照失败: " + pending.Node
                : fault.Code + ": " + fault.Message;
            return false;
        }

        GameAgentJson controls = snapshot["controls"];
        GameAgentJson control = controls != null && controls.IsArray && controls.Count > 0 ? controls[0] : null;
        if (control == null || !control.IsObject)
        {
            error = "当前界面不存在此控件: " + pending.Node;
            return false;
        }

        GameAgentJson rect = control["rect"];
        if (rect == null || !rect.IsArray || rect.Count != 4)
        {
            error = "控件拿不到几何（rect 为空）: " + pending.Node;
            return false;
        }

        norm = new[]
        {
            (float)rect[0].AsDouble(0d),
            (float)rect[1].AsDouble(0d),
            (float)rect[2].AsDouble(0d),
            (float)rect[3].AsDouble(0d)
        };

        if (norm[2] <= 0f || norm[3] <= 0f)
        {
            error = "控件面积为 0，无法裁剪: " + pending.Node;
            return false;
        }

        return true;
    }

    // ------------------------------------------------------------------
    // annotate
    // ------------------------------------------------------------------

    /// <summary>
    /// 给控件画框。node 模式下只画该节点（相对裁剪区域）；否则画 screen 视图里所有控件。
    /// 坐标换算：快照 rect 是全屏归一化 + 左上原点；pixels 是裁剪后、左下原点。
    /// </summary>
    private static void Annotate(
        Color32[] pixels,
        int width,
        int height,
        int cropX,
        int cropY,
        int fullWidth,
        int fullHeight,
        PendingCapture pending)
    {
        List<GameAgentJson> targets = new List<GameAgentJson>();

        if (!string.IsNullOrEmpty(pending.Node))
        {
            GameAgentJson snapshot;
            GameAgentFault fault;
            bool cached;
            if (GameAgentObserve.TrySnapshot("node", null, pending.Node, false, pending.Context, true,
                    out snapshot, out fault, out cached))
            {
                GameAgentJson controls = snapshot["controls"];
                if (controls != null && controls.IsArray)
                {
                    for (int i = 0; i < controls.Count; i++)
                    {
                        targets.Add(controls[i]);
                    }
                }
            }
        }
        else
        {
            GameAgentJson snapshot;
            GameAgentFault fault;
            bool cached;
            if (GameAgentObserve.TrySnapshot("screen", null, null, false, pending.Context, true,
                    out snapshot, out fault, out cached))
            {
                GameAgentJson controls = snapshot["controls"];
                if (controls != null && controls.IsArray)
                {
                    for (int i = 0; i < controls.Count; i++)
                    {
                        targets.Add(controls[i]);
                    }
                }
            }
        }

        int drawn = 0;
        for (int i = 0; i < targets.Count; i++)
        {
            GameAgentJson control = targets[i];
            if (control == null || !control.IsObject)
            {
                continue;
            }

            GameAgentJson rect = control["rect"];
            if (rect == null || !rect.IsArray || rect.Count != 4)
            {
                continue;
            }

            // 全屏归一化 → 全屏像素（左上原点）
            float left = (float)rect[0].AsDouble(0d) * fullWidth;
            float top = (float)rect[1].AsDouble(0d) * fullHeight;
            float w = (float)rect[2].AsDouble(0d) * fullWidth;
            float h = (float)rect[3].AsDouble(0d) * fullHeight;

            // 换到裁剪区域（左上原点）
            int x0 = Mathf.RoundToInt(left) - cropX;
            int y0 = Mathf.RoundToInt(top) - (fullHeight - cropY - height);
            int x1 = x0 + Mathf.RoundToInt(w);
            int y1 = y0 + Mathf.RoundToInt(h);

            // 完全落在裁剪区域外就跳过
            if (x1 <= 0 || y1 <= 0 || x0 >= width || y0 >= height)
            {
                continue;
            }

            x0 = Mathf.Clamp(x0, 0, width - 1);
            y0 = Mathf.Clamp(y0, 0, height - 1);
            x1 = Mathf.Clamp(x1, 0, width);
            y1 = Mathf.Clamp(y1, 0, height);

            if (x1 <= x0 || y1 <= y0)
            {
                continue;
            }

            // 贴图 y 轴向上：左上原点的 y0..y1 要翻成左下原点
            int bottomY = height - y1;
            int topY = height - y0;

            DrawRectOutline(pixels, width, height, x0, bottomY, x1, topY, BoxThickness, BoxColor);

            string id = control["id"] != null ? control["id"].AsString(null) : null;
            if (!string.IsNullOrEmpty(id))
            {
                DrawLabel(pixels, width, height, x0, topY, id);
            }

            drawn++;
        }

        GameAgentLog.VerboseLog("annotate 画了 " + drawn + " 个框");
    }

    private static void DrawRectOutline(
        Color32[] pixels,
        int width,
        int height,
        int x0,
        int y0,
        int x1,
        int y1,
        int thickness,
        Color32 color)
    {
        for (int t = 0; t < thickness; t++)
        {
            // 下边
            FillRow(pixels, width, height, x0, x1, y0 + t, color);
            // 上边
            FillRow(pixels, width, height, x0, x1, y1 - 1 - t, color);
            // 左边
            FillColumn(pixels, width, height, x0 + t, y0, y1, color);
            // 右边
            FillColumn(pixels, width, height, x1 - 1 - t, y0, y1, color);
        }
    }

    private static void FillRow(Color32[] pixels, int width, int height, int x0, int x1, int y, Color32 color)
    {
        if (y < 0 || y >= height)
        {
            return;
        }

        int from = Mathf.Max(0, x0);
        int to = Mathf.Min(width, x1);
        int rowStart = y * width;
        for (int x = from; x < to; x++)
        {
            pixels[rowStart + x] = color;
        }
    }

    private static void FillColumn(Color32[] pixels, int width, int height, int x, int y0, int y1, Color32 color)
    {
        if (x < 0 || x >= width)
        {
            return;
        }

        int from = Mathf.Max(0, y0);
        int to = Mathf.Min(height, y1);
        for (int y = from; y < to; y++)
        {
            pixels[y * width + x] = color;
        }
    }

    /// <summary>
    /// 画一个极简标签：不用 Unity 的 GUI（那会画到屏幕上而不是贴图上），
    /// 用 5x7 点阵字形直接写像素。nodeId 只需要能认出是哪一串，不追求可读性。
    /// </summary>
    private static void DrawLabel(Color32[] pixels, int width, int height, int x, int y, string text)
    {
        const int GlyphWidth = 6;
        const int GlyphHeight = 8;

        int labelWidth = text.Length * GlyphWidth + 4;
        int labelHeight = GlyphHeight + 4;

        // 标签画在框的上方；上方空间不够就画到框内顶部
        int labelTop = y + labelHeight <= height ? y : Mathf.Max(0, y - labelHeight);
        int labelLeft = Mathf.Clamp(x, 0, Mathf.Max(0, width - labelWidth));

        for (int row = 0; row < labelHeight; row++)
        {
            int py = labelTop + row;
            if (py < 0 || py >= height)
            {
                continue;
            }

            int rowStart = py * width;
            for (int col = 0; col < labelWidth; col++)
            {
                int px = labelLeft + col;
                if (px < 0 || px >= width)
                {
                    continue;
                }

                pixels[rowStart + px] = LabelColor;
            }
        }

        // 只画 ASCII 可打印字符的点阵；非 ASCII 一律画成方块，避免画错。
        int cursorX = labelLeft + 2;
        for (int i = 0; i < text.Length; i++)
        {
            char c = text[i];
            bool[] glyph = TinyGlyph.Of(c);
            for (int gy = 0; gy < GlyphHeight; gy++)
            {
                int py = labelTop + 2 + gy;
                if (py < 0 || py >= height)
                {
                    continue;
                }

                int rowStart = py * width;
                for (int gx = 0; gx < GlyphWidth - 1; gx++)
                {
                    if (!glyph[gy * GlyphWidth + gx])
                    {
                        continue;
                    }

                    int px = cursorX + gx;
                    if (px < 0 || px >= width)
                    {
                        continue;
                    }

                    pixels[rowStart + px] = LabelTextColor;
                }
            }

            cursorX += GlyphWidth;
        }
    }

    /// <summary>5x7 点阵字形（只覆盖 nodeId 会用到的字符）。</summary>
    private static class TinyGlyph
    {
        private const int Width = 6;
        private const int Height = 8;

        /// <summary>未知字符统一画成实心方块，比画空白更容易发现「这里有东西」。</summary>
        private static readonly bool[] Block = BuildBlock();

        public static bool[] Of(char c)
        {
            bool[] glyph;
            if (Glyphs.TryGetValue(c, out glyph))
            {
                return glyph;
            }

            char upper = char.ToUpperInvariant(c);
            if (Glyphs.TryGetValue(upper, out glyph))
            {
                return glyph;
            }

            return Block;
        }

        private static bool[] BuildBlock()
        {
            bool[] g = new bool[Width * Height];
            for (int y = 1; y < Height - 1; y++)
            {
                for (int x = 0; x < Width - 1; x++)
                {
                    g[y * Width + x] = true;
                }
            }

            return g;
        }

        /// <summary>把 '#' / '.' 字符画转成 bool 数组，写起来直观。</summary>
        private static bool[] Parse(params string[] rows)
        {
            bool[] g = new bool[Width * Height];
            for (int y = 0; y < Height && y < rows.Length; y++)
            {
                string row = rows[y];
                for (int x = 0; x < Width && x < row.Length; x++)
                {
                    g[y * Width + x] = row[x] == '#';
                }
            }

            return g;
        }

        private static readonly Dictionary<char, bool[]> Glyphs = BuildGlyphs();

        private static Dictionary<char, bool[]> BuildGlyphs()
        {
            Dictionary<char, bool[]> map = new Dictionary<char, bool[]>();

            map['0'] = Parse(".....", ".###.", "#..##", "#.#.#", "##..#", ".###.", ".....", ".....");
            map['1'] = Parse(".....", "..#..", ".##..", "..#..", "..#..", ".###.", ".....", ".....");
            map['2'] = Parse(".....", ".###.", "#...#", "...#.", "..#..", ".###.", ".....", ".....");
            map['3'] = Parse(".....", ".###.", "#...#", "..##.", "#...#", ".###.", ".....", ".....");
            map['4'] = Parse(".....", "...#.", "..##.", ".#.#.", "#####", "...#.", ".....", ".....");
            map['5'] = Parse(".....", "#####", "####.", "#...#", ".###.", ".....", ".....", ".....");
            map['6'] = Parse(".....", "..##.", ".#...", "####.", "#...#", ".###.", ".....", ".....");
            map['7'] = Parse(".....", "#####", "...#.", "..#..", ".#...", ".#...", ".....", ".....");
            map['8'] = Parse(".....", ".###.", "#...#", ".###.", "#...#", ".###.", ".....", ".....");
            map['9'] = Parse(".....", ".###.", "#...#", ".####", "...#.", ".##..", ".....", ".....");

            map['A'] = Parse(".....", ".###.", "#...#", "#####", "#...#", "#...#", ".....", ".....");
            map['B'] = Parse(".....", "####.", "#...#", "####.", "#...#", "####.", ".....", ".....");
            map['C'] = Parse(".....", ".###.", "#...#", "#....", "#...#", ".###.", ".....", ".....");
            map['D'] = Parse(".....", "####.", "#...#", "#...#", "#...#", "####.", ".....", ".....");
            map['E'] = Parse(".....", "#####", "#....", "####.", "#....", "#####", ".....", ".....");
            map['F'] = Parse(".....", "#####", "#....", "####.", "#....", "#....", ".....", ".....");
            map['G'] = Parse(".....", ".###.", "#....", "#.###", "#...#", ".###.", ".....", ".....");
            map['H'] = Parse(".....", "#...#", "#...#", "#####", "#...#", "#...#", ".....", ".....");
            map['I'] = Parse(".....", ".###.", "..#..", "..#..", "..#..", ".###.", ".....", ".....");
            map['J'] = Parse(".....", "..###", "...#.", "...#.", "#..#.", ".##..", ".....", ".....");
            map['K'] = Parse(".....", "#...#", "#..#.", "###..", "#..#.", "#...#", ".....", ".....");
            map['L'] = Parse(".....", "#....", "#....", "#....", "#....", "#####", ".....", ".....");
            map['M'] = Parse(".....", "#...#", "##.##", "#.#.#", "#...#", "#...#", ".....", ".....");
            map['N'] = Parse(".....", "#...#", "##..#", "#.#.#", "#..##", "#...#", ".....", ".....");
            map['O'] = Parse(".....", ".###.", "#...#", "#...#", "#...#", ".###.", ".....", ".....");
            map['P'] = Parse(".....", "####.", "#...#", "####.", "#....", "#....", ".....", ".....");
            map['Q'] = Parse(".....", ".###.", "#...#", "#.#.#", "#..#.", ".##.#", ".....", ".....");
            map['R'] = Parse(".....", "####.", "#...#", "####.", "#..#.", "#...#", ".....", ".....");
            map['S'] = Parse(".....", ".####", "#....", ".###.", "....#", "####.", ".....", ".....");
            map['T'] = Parse(".....", "#####", "..#..", "..#..", "..#..", "..#..", ".....", ".....");
            map['U'] = Parse(".....", "#...#", "#...#", "#...#", "#...#", ".###.", ".....", ".....");
            map['V'] = Parse(".....", "#...#", "#...#", "#...#", ".#.#.", "..#..", ".....", ".....");
            map['W'] = Parse(".....", "#...#", "#...#", "#.#.#", "##.##", "#...#", ".....", ".....");
            map['X'] = Parse(".....", "#...#", ".#.#.", "..#..", ".#.#.", "#...#", ".....", ".....");
            map['Y'] = Parse(".....", "#...#", ".#.#.", "..#..", "..#..", "..#..", ".....", ".....");
            map['Z'] = Parse(".....", "#####", "...#.", "..#..", ".#...", "#####", ".....", ".....");

            map['/'] = Parse(".....", "....#", "...#.", "..#..", ".#...", "#....", ".....", ".....");
            map['#'] = Parse(".....", ".#.#.", "#####", ".#.#.", "#####", ".#.#.", ".....", ".....");
            map['@'] = Parse(".....", ".###.", "#...#", "#.###", "#.#..", ".###.", ".....", ".....");
            map['['] = Parse(".....", ".###.", ".#...", ".#...", ".#...", ".###.", ".....", ".....");
            map[']'] = Parse(".....", ".###.", "...#.", "...#.", "...#.", ".###.", ".....", ".....");
            map['.'] = Parse(".....", ".....", ".....", ".....", ".....", ".##..", ".....", ".....");
            map['_'] = Parse(".....", ".....", ".....", ".....", ".....", "#####", ".....", ".....");
            map['-'] = Parse(".....", ".....", ".....", ".###.", ".....", ".....", ".....", ".....");
            map[' '] = Parse(".....", ".....", ".....", ".....", ".....", ".....", ".....", ".....");

            return map;
        }
    }

    // ------------------------------------------------------------------
    // 降采样
    // ------------------------------------------------------------------

    /// <summary>Color[] → Color32[]（GetPixels 返回 Color，裁剪路径需要统一成 Color32）。</summary>
    private static Color32[] ToColor32(Color[] source)
    {
        if (source == null)
        {
            return null;
        }

        Color32[] result = new Color32[source.Length];
        for (int i = 0; i < source.Length; i++)
        {
            result[i] = source[i];
        }

        return result;
    }

    /// <summary>
    /// 面积平均降采样（box filter）。不用 Graphics.Blit：那是异步 GPU 路径，
    /// 拿不到结果像素，还得再 ReadPixels 一次。这里直接算，结果确定且同步。
    /// </summary>
    private static Color32[] Downsample(Color32[] source, int srcW, int srcH, int dstW, int dstH)
    {
        if (dstW <= 0 || dstH <= 0 || srcW <= 0 || srcH <= 0)
        {
            return null;
        }

        Color32[] result = new Color32[dstW * dstH];
        float scaleX = (float)srcW / dstW;
        float scaleY = (float)srcH / dstH;

        for (int dy = 0; dy < dstH; dy++)
        {
            int sy0 = Mathf.FloorToInt(dy * scaleY);
            int sy1 = Mathf.Min(srcH, Mathf.CeilToInt((dy + 1) * scaleY));
            if (sy1 <= sy0)
            {
                sy1 = Mathf.Min(srcH, sy0 + 1);
            }

            for (int dx = 0; dx < dstW; dx++)
            {
                int sx0 = Mathf.FloorToInt(dx * scaleX);
                int sx1 = Mathf.Min(srcW, Mathf.CeilToInt((dx + 1) * scaleX));
                if (sx1 <= sx0)
                {
                    sx1 = Mathf.Min(srcW, sx0 + 1);
                }

                int r = 0;
                int g = 0;
                int b = 0;
                int a = 0;
                int count = 0;

                for (int sy = sy0; sy < sy1; sy++)
                {
                    int rowStart = sy * srcW;
                    for (int sx = sx0; sx < sx1; sx++)
                    {
                        Color32 p = source[rowStart + sx];
                        r += p.r;
                        g += p.g;
                        b += p.b;
                        a += p.a;
                        count++;
                    }
                }

                if (count == 0)
                {
                    continue;
                }

                result[dy * dstW + dx] = new Color32(
                    (byte)(r / count),
                    (byte)(g / count),
                    (byte)(b / count),
                    (byte)(a / count));
            }
        }

        return result;
    }

    // ------------------------------------------------------------------
    // 响应
    // ------------------------------------------------------------------

    private static void Respond(PendingCapture pending, string response)
    {
        if (pending.Send == null || response == null)
        {
            return;
        }

        pending.Send(response);
    }

    private static string BuildError(PendingCapture pending, GameAgentFault fault)
    {
        return GameAgentProtocol.BuildErrorResponse(pending.Id, fault);
    }

    private static string Fail(GameAgentRequest request, GameAgentFault fault)
    {
        return GameAgentProtocol.BuildErrorResponse(request.Id, fault);
    }

    private static double ElapsedMs(long from)
    {
        return (System.Diagnostics.Stopwatch.GetTimestamp() - from) * 1000.0 /
               System.Diagnostics.Stopwatch.Frequency;
    }
}
