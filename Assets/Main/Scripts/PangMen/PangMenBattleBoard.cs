// [[
// [INPUT]: 依赖 UnityEngine/UGUI 的 RawImage 与 RectTransform，Lua 传入地图格串、实体串与视口参数
// [OUTPUT]: 把 PangMen 对局地图绘制成单张 Texture2D 并挂到 RawImage，提供 SetGrid/SetEntities/SetSelected/SetView/PickCell
// [POS]: P3 战斗界面渲染桥；只做像素绘制与屏幕坐标换算，不包含玩法规则
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
// ]]
using System.Globalization;
using UnityEngine;
using UnityEngine.UI;

public class PangMenBattleBoard : MonoBehaviour
{
    public int cellSize = 10;

    private RawImage _image;
    private Texture2D _texture;
    private Color32[] _pixels;
    private int _rows;
    private int _cols;
    private string _cells = "";
    private string _entities = "";
    private int _selectedX = -1;
    private int _selectedY = -1;

    private static readonly Color32 FloorColor = new Color32(58, 58, 66, 255);
    private static readonly Color32 WallColor = new Color32(24, 24, 28, 255);
    private static readonly Color32 InteriorColor = new Color32(72, 82, 100, 255);
    private static readonly Color32 CoreColor = new Color32(180, 140, 60, 255);
    private static readonly Color32 EntranceColor = new Color32(120, 80, 40, 255);
    private static readonly Color32 BuildingColor = new Color32(80, 200, 120, 255);
    private static readonly Color32 DoorColor = new Color32(230, 150, 60, 255);
    private static readonly Color32 PlayerColor = new Color32(90, 180, 255, 255);
    private static readonly Color32 LocalPlayerColor = new Color32(245, 250, 255, 255);
    private static readonly Color32 MonsterColor = new Color32(235, 80, 80, 255);
    private static readonly Color32 SelectColor = new Color32(255, 240, 180, 255);

    private void Awake()
    {
        _image = GetComponent<RawImage>();
        if (_image != null)
        {
            _image.raycastTarget = true;
        }
    }

    private void OnDestroy()
    {
        if (_texture != null)
        {
            Destroy(_texture);
            _texture = null;
        }
        _pixels = null;
        _image = null;
    }

    public void SetGrid(string cells, int rows, int cols)
    {
        if (rows <= 0 || cols <= 0 || string.IsNullOrEmpty(cells) || cells.Length != rows * cols)
        {
            return;
        }

        bool resize = _texture == null || _rows != rows || _cols != cols;
        _cells = cells;
        _rows = rows;
        _cols = cols;

        if (resize)
        {
            if (_texture != null)
            {
                Destroy(_texture);
            }
            _texture = new Texture2D(cols * cellSize, rows * cellSize, TextureFormat.RGBA32, false);
            _texture.name = "PangMenBattleBoard";
            _texture.filterMode = FilterMode.Point;
            _texture.wrapMode = TextureWrapMode.Clamp;
            _pixels = new Color32[cols * cellSize * rows * cellSize];
            if (_image != null)
            {
                _image.texture = _texture;
                _image.color = Color.white;
            }
        }

        Rebuild();
    }

    public void SetEntities(string entities)
    {
        entities = entities ?? "";
        if (_entities == entities)
        {
            return;
        }
        _entities = entities;
        Rebuild();
    }

    public void SetSelected(int x, int y)
    {
        if (_selectedX == x && _selectedY == y)
        {
            return;
        }
        _selectedX = x;
        _selectedY = y;
        Rebuild();
    }

    public void SetView(float centerX, float centerY, float tilesX)
    {
        if (_image == null || _cols <= 0 || _rows <= 0)
        {
            return;
        }

        RectTransform rt = _image.rectTransform;
        float aspect = 1f;
        if (rt.rect.width > 0.01f)
        {
            aspect = rt.rect.height / rt.rect.width;
        }

        float viewW = Mathf.Clamp(tilesX, 4f, 24f);
        float viewH = viewW * aspect;
        float uw = viewW / _cols;
        float uh = viewH / _rows;
        // 等比缩放窗口：保证一格在屏幕上横竖等宽（否则竖屏下地图会被拉长变形）
        float overflow = Mathf.Max(uw, uh);
        if (overflow > 1f)
        {
            uw /= overflow;
            uh /= overflow;
        }
        uw = Mathf.Clamp(uw, 1f / _cols, 1f);
        uh = Mathf.Clamp(uh, 1f / _rows, 1f);
        float ux = uw >= 0.999f ? 0f : Mathf.Clamp((centerX - (uw * _cols) * 0.5f) / _cols, 0f, 1f - uw);
        float uy = uh >= 0.999f ? 0f : Mathf.Clamp(1f - (centerY + (uh * _rows) * 0.5f) / _rows, 0f, 1f - uh);
        _image.uvRect = new Rect(ux, uy, uw, uh);
    }

    public Vector2Int PickCell(Vector2 screenPos, Camera cam)
    {
        if (_image == null || _cols <= 0 || _rows <= 0)
        {
            return new Vector2Int(-1, -1);
        }

        RectTransform rt = _image.rectTransform;
        Vector2 local;
        if (!RectTransformUtility.ScreenPointToLocalPointInRectangle(rt, screenPos, cam, out local))
        {
            return new Vector2Int(-1, -1);
        }

        Rect rect = rt.rect;
        float u = Mathf.InverseLerp(rect.xMin, rect.xMax, local.x);
        float v = Mathf.InverseLerp(rect.yMin, rect.yMax, local.y);
        if (u < 0f || u > 1f || v < 0f || v > 1f)
        {
            return new Vector2Int(-1, -1);
        }

        Rect uv = _image.uvRect;
        float uvX = uv.x + u * uv.width;
        float uvY = uv.y + v * uv.height;
        int x = Mathf.FloorToInt(uvX * _cols);
        int y = Mathf.FloorToInt((1f - uvY) * _rows);
        if (x < 0)
        {
            x = 0;
        }
        else if (x >= _cols)
        {
            x = _cols - 1;
        }
        if (y < 0)
        {
            y = 0;
        }
        else if (y >= _rows)
        {
            y = _rows - 1;
        }
        return new Vector2Int(x, y);
    }

    private void Rebuild()
    {
        if (_texture == null || _pixels == null)
        {
            return;
        }

        for (int i = 0; i < _pixels.Length; i++)
        {
            _pixels[i] = FloorColor;
        }

        for (int y = 0; y < _rows; y++)
        {
            for (int x = 0; x < _cols; x++)
            {
                char c = _cells[y * _cols + x];
                FillCell(x, y, ColorFor(c));
            }
        }

        DrawEntities();

        if (_selectedX >= 0 && _selectedX < _cols && _selectedY >= 0 && _selectedY < _rows)
        {
            DrawSelection(_selectedX, _selectedY);
        }

        _texture.SetPixels32(_pixels);
        _texture.Apply(false);
    }

    private static Color32 ColorFor(char c)
    {
        switch (c)
        {
            case '1': return WallColor;
            case '2': return InteriorColor;
            case '4': return CoreColor;
            case '5': return EntranceColor;
            default: return FloorColor;
        }
    }

    private void DrawEntities()
    {
        if (string.IsNullOrEmpty(_entities))
        {
            return;
        }

        string[] items = _entities.Split(';');
        for (int i = 0; i < items.Length; i++)
        {
            string item = items[i];
            if (string.IsNullOrEmpty(item))
            {
                continue;
            }

            string[] parts = item.Split(',');
            if (parts.Length < 3 || parts[2].Length == 0)
            {
                continue;
            }

            float x;
            float y;
            if (!float.TryParse(parts[0], NumberStyles.Float, CultureInfo.InvariantCulture, out x) ||
                !float.TryParse(parts[1], NumberStyles.Float, CultureInfo.InvariantCulture, out y))
            {
                continue;
            }

            char kind = parts[2][0];
            Color32 color;
            int size;
            switch (kind)
            {
                case 'b':
                    color = BuildingColor;
                    size = Mathf.Max(2, cellSize - 2);
                    break;
                case 'd':
                    color = DoorColor;
                    size = Mathf.Max(2, cellSize - 2);
                    break;
                case 'p':
                    color = PlayerColor;
                    size = Mathf.Max(2, cellSize - 4);
                    break;
                case 'P':
                    color = LocalPlayerColor;
                    size = Mathf.Max(2, cellSize - 2);
                    break;
                case 'm':
                    color = MonsterColor;
                    size = Mathf.Max(2, cellSize - 4);
                    break;
                default:
                    continue;
            }

            float px = x * cellSize + cellSize * 0.5f;
            float py = (_rows - 1f - y) * cellSize + cellSize * 0.5f;
            FillRect(Mathf.RoundToInt(px - size * 0.5f), Mathf.RoundToInt(py - size * 0.5f), size, size, color);
        }
    }

    private void DrawSelection(int x, int y)
    {
        int px = x * cellSize;
        int py = (_rows - 1 - y) * cellSize;
        FillRect(px, py, cellSize, 2, SelectColor);
        FillRect(px, py + cellSize - 2, cellSize, 2, SelectColor);
        FillRect(px, py, 2, cellSize, SelectColor);
        FillRect(px + cellSize - 2, py, 2, cellSize, SelectColor);
    }

    private void FillCell(int x, int y, Color32 color)
    {
        int px = x * cellSize;
        int py = (_rows - 1 - y) * cellSize;
        FillRect(px, py, cellSize, cellSize, color);
    }

    private void FillRect(int px, int py, int w, int h, Color32 color)
    {
        if (_texture == null || _pixels == null)
        {
            return;
        }

        int width = _texture.width;
        int height = _texture.height;
        int x0 = Mathf.Max(0, px);
        int y0 = Mathf.Max(0, py);
        int x1 = Mathf.Min(width, px + w);
        int y1 = Mathf.Min(height, py + h);
        for (int y = y0; y < y1; y++)
        {
            int row = y * width;
            for (int x = x0; x < x1; x++)
            {
                _pixels[row + x] = color;
            }
        }
    }
}
