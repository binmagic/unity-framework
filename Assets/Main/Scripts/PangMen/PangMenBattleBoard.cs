// [[
// [INPUT]: PangMenBattleArt（由编辑器生成的战斗美术索引）与 Lua 传入的地图格串、实体串、视口参数
// [OUTPUT]: 用 RawImage 分层绘制幻境底图/洞壁洞内/建筑/蒲团/门/怪物/角色/雾与选中框，提供 SetGrid/SetEntities/SetSelected/SetView/PickCell
// [POS]: P3 战斗界面渲染桥；只做精灵层叠与屏幕坐标换算，不包含玩法规则
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
// ]]
using System.Collections.Generic;
using System.Globalization;
using UnityEngine;
using UnityEngine.UI;

public class PangMenBattleBoard : MonoBehaviour
{
    // 叠加地形贴图每格的像素数（与 H5 48px 的静态层视觉比例对应）。
    public int cellSize = 24;
    public PangMenBattleArt art;

    private const float AlphaCut = 0.001f;

    private RawImage _image;
    private RawImage _tiles;
    private Texture2D _overlayTexture;
    private RawImage _fogImage;
    private RawImage _selectionImage;
    private Texture2D _selectionTexture;

    private RectTransform _root;
    private RectTransform _doorLayer;
    private RectTransform _buildingLayer;
    private RectTransform _monsterLayer;
    private RectTransform _playerLayer;
    private RectTransform _fogLayer;
    private RectTransform _selectionLayer;
    private bool _layersReady;

    private int _rows;
    private int _cols;
    private string _cells = "";
    private string _entities = "";
    private int _selectedX = -1;
    private int _selectedY = -1;
    private float _time;

    private readonly Dictionary<string, EntityView> _views = new Dictionary<string, EntityView>();
    private readonly HashSet<string> _usedKeys = new HashSet<string>();
    private readonly List<string> _removeKeys = new List<string>();
    private readonly Dictionary<string, string[]> _rowOrderCache = new Dictionary<string, string[]>();
    private readonly Dictionary<string, PangMenBattleArt.Entry> _entryLookup = new Dictionary<string, PangMenBattleArt.Entry>();
    private PangMenBattleArt _lookupArt;

    private class EntityState
    {
        public float x;
        public float y;
        public float anim;
        public string kind = "";
        public string uid = "";
        public string art = "";
        public string dir = "S";
        public string extra = "";
    }

    private class EntityView
    {
        public RawImage image;
        public readonly EntityState state = new EntityState();
    }

    private static readonly Color32 BaseTint = new Color32(8, 10, 12, 89);
    private static readonly Color32 WallColor = new Color32(11, 13, 15, 255);
    private static readonly Color32 WallTopColor = new Color32(22, 25, 28, 255);
    private static readonly Color32 WallEdgeColor = new Color32(4, 5, 6, 255);
    private static readonly Color32 RoomColor = new Color32(26, 30, 34, 235);
    private static readonly Color32 RoomEdgeColor = new Color32(34, 38, 42, 235);

    private void Awake()
    {
        _image = GetComponent<RawImage>();
        if (_image != null)
        {
            _image.raycastTarget = true;
        }
        EnsureLayers();
    }

    private void OnDestroy()
    {
        if (_overlayTexture != null)
        {
            Destroy(_overlayTexture);
            _overlayTexture = null;
        }
        if (_selectionTexture != null)
        {
            Destroy(_selectionTexture);
            _selectionTexture = null;
        }
        _views.Clear();
        _entryLookup.Clear();
        _image = null;
    }

    private void Update()
    {
        _time += Time.deltaTime;
        if (_cols > 0 && _image != null)
        {
            ApplyVisuals();
        }
    }

    public void SetGrid(string cells, int rows, int cols)
    {
        if (rows <= 0 || cols <= 0 || string.IsNullOrEmpty(cells) || cells.Length != rows * cols)
        {
            return;
        }

        if (_image == null)
        {
            _image = GetComponent<RawImage>();
        }
        EnsureLayers();

        _cells = cells;
        _rows = rows;
        _cols = cols;
        _selectedX = -1;
        _selectedY = -1;
        _entities = "";
        ClearEntities();

        BuildOverlay();

        if (_image != null)
        {
            var background = art != null ? art.background : null;
            if (background != null)
            {
                _image.texture = background;
                _image.color = Color.white;
            }
            else
            {
                _image.texture = Texture2D.whiteTexture;
                _image.color = new Color(0.08f, 0.09f, 0.10f, 1f);
            }
            _image.uvRect = new Rect(0f, 0f, 1f, 1f);
        }
        if (_tiles != null)
        {
            _tiles.texture = _overlayTexture;
            _tiles.color = Color.white;
            _tiles.uvRect = _image != null ? _image.uvRect : new Rect(0f, 0f, 1f, 1f);
        }

        ApplyVisuals();
    }

    public void SetEntities(string entities)
    {
        entities = entities ?? "";
        if (_entities == entities)
        {
            return;
        }
        _entities = entities;
        ParseEntities(entities);
        ApplyVisuals();
    }

    public void SetSelected(int x, int y)
    {
        if (_selectedX == x && _selectedY == y)
        {
            return;
        }
        _selectedX = x;
        _selectedY = y;
        ApplyVisuals();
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
        ApplyVisuals();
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

    private void EnsureLayers()
    {
        if (_layersReady)
        {
            return;
        }
        if (_image == null)
        {
            return;
        }
        _layersReady = true;
        _root = _image.rectTransform;

        if (GetComponent<RectMask2D>() == null)
        {
            gameObject.AddComponent<RectMask2D>();
        }

        _tiles = CreateImage("Tiles", _root);
        _tiles.uvRect = new Rect(0f, 0f, 1f, 1f);

        _doorLayer = CreateLayer("Doors", _root);
        _buildingLayer = CreateLayer("Buildings", _root);
        _monsterLayer = CreateLayer("Monsters", _root);
        _playerLayer = CreateLayer("Players", _root);
        _fogLayer = CreateLayer("Fog", _root);
        _selectionLayer = CreateLayer("Selection", _root);

        _fogImage = CreateImage("FogImage", _fogLayer);
        _fogImage.enabled = false;

        _selectionTexture = CreateSelectionTexture();
        _selectionImage = CreateImage("SelectionImage", _selectionLayer);
        _selectionImage.texture = _selectionTexture;
        _selectionImage.color = Color.white;
        _selectionImage.enabled = false;
    }

    private RectTransform CreateLayer(string name, Transform parent)
    {
        var go = new GameObject(name, typeof(RectTransform));
        go.transform.SetParent(parent, false);
        var rt = (RectTransform)go.transform;
        rt.anchorMin = Vector2.zero;
        rt.anchorMax = Vector2.one;
        rt.offsetMin = Vector2.zero;
        rt.offsetMax = Vector2.zero;
        rt.pivot = new Vector2(0.5f, 0.5f);
        return rt;
    }

    private RawImage CreateImage(string name, Transform parent)
    {
        var go = new GameObject(name, typeof(RectTransform), typeof(RawImage));
        go.transform.SetParent(parent, false);
        var rt = (RectTransform)go.transform;
        rt.anchorMin = Vector2.zero;
        rt.anchorMax = Vector2.one;
        rt.offsetMin = Vector2.zero;
        rt.offsetMax = Vector2.zero;
        rt.pivot = new Vector2(0.5f, 0.5f);
        var image = go.GetComponent<RawImage>();
        image.raycastTarget = false;
        image.color = Color.white;
        return image;
    }

    private static Texture2D CreateSelectionTexture()
    {
        const int size = 64;
        const int border = 4;
        var texture = new Texture2D(size, size, TextureFormat.RGBA32, false);
        texture.name = "PangMenBattleSelection";
        texture.filterMode = FilterMode.Bilinear;
        texture.wrapMode = TextureWrapMode.Clamp;
        var pixels = new Color32[size * size];
        var color = new Color32(255, 240, 180, 215);
        for (var y = 0; y < size; y++)
        {
            for (var x = 0; x < size; x++)
            {
                var edge = x < border || x >= size - border || y < border || y >= size - border;
                pixels[y * size + x] = edge ? color : new Color32(0, 0, 0, 0);
            }
        }
        texture.SetPixels32(pixels);
        texture.Apply(false);
        return texture;
    }

    private void BuildOverlay()
    {
        if (_overlayTexture != null)
        {
            Destroy(_overlayTexture);
            _overlayTexture = null;
        }

        var tile = Mathf.Clamp(cellSize, 4, 48);
        var width = _cols * tile;
        var height = _rows * tile;
        var texture = new Texture2D(width, height, TextureFormat.RGBA32, false);
        texture.name = "PangMenBattleTiles";
        texture.filterMode = FilterMode.Bilinear;
        texture.wrapMode = TextureWrapMode.Clamp;
        var pixels = new Color32[width * height];
        for (var i = 0; i < pixels.Length; i++)
        {
            pixels[i] = BaseTint;
        }

        var top = Mathf.Max(1, Mathf.RoundToInt(tile * 4f / 48f));
        for (var y = 0; y < _rows; y++)
        {
            for (var x = 0; x < _cols; x++)
            {
                var c = _cells[y * _cols + x];
                var px = x * tile;
                var py = (_rows - 1 - y) * tile;
                if (c == '1')
                {
                    FillRect(pixels, width, height, px, py, tile, tile, WallColor);
                    FillRect(pixels, width, height, px, py + tile - top, tile, top, WallTopColor);
                    FillRect(pixels, width, height, px, py, tile, 1, WallEdgeColor);
                    FillRect(pixels, width, height, px, py + tile - 1, tile, 1, WallEdgeColor);
                    FillRect(pixels, width, height, px, py, 1, tile, WallEdgeColor);
                    FillRect(pixels, width, height, px + tile - 1, py, 1, tile, WallEdgeColor);
                }
                else if (c == '2' || c == '4' || c == '5')
                {
                    FillRect(pixels, width, height, px, py, tile, tile, RoomColor);
                    FillRect(pixels, width, height, px, py, tile, 1, RoomEdgeColor);
                    FillRect(pixels, width, height, px, py + tile - 1, tile, 1, RoomEdgeColor);
                    FillRect(pixels, width, height, px, py, 1, tile, RoomEdgeColor);
                    FillRect(pixels, width, height, px + tile - 1, py, 1, tile, RoomEdgeColor);
                }
            }
        }

        texture.SetPixels32(pixels);
        texture.Apply(false);
        _overlayTexture = texture;
    }

    private static void FillRect(Color32[] pixels, int width, int height, int px, int py, int w, int h, Color32 color)
    {
        var x0 = Mathf.Max(0, px);
        var y0 = Mathf.Max(0, py);
        var x1 = Mathf.Min(width, px + w);
        var y1 = Mathf.Min(height, py + h);
        for (var y = y0; y < y1; y++)
        {
            var row = y * width;
            for (var x = x0; x < x1; x++)
            {
                pixels[row + x] = color;
            }
        }
    }

    private void ClearEntities()
    {
        foreach (var view in _views.Values)
        {
            if (view.image != null)
            {
                Destroy(view.image.gameObject);
            }
        }
        _views.Clear();
        _usedKeys.Clear();
        _removeKeys.Clear();
    }

    private void ParseEntities(string entities)
    {
        _usedKeys.Clear();
        if (!string.IsNullOrEmpty(entities))
        {
            var items = entities.Split(';');
            for (var i = 0; i < items.Length; i++)
            {
                var item = items[i];
                if (string.IsNullOrEmpty(item))
                {
                    continue;
                }
                var parts = item.Split(',');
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

                var kind = parts[2];
                var uid = parts.Length > 3 ? parts[3] : "";
                var artKey = parts.Length > 4 ? parts[4] : "";
                var dir = parts.Length > 5 ? parts[5] : "";
                var anim = 0f;
                if (parts.Length > 6)
                {
                    float.TryParse(parts[6], NumberStyles.Float, CultureInfo.InvariantCulture, out anim);
                }
                var extra = parts.Length > 7 ? parts[7] : "";

                var key = string.IsNullOrEmpty(uid)
                    ? kind + "|" + artKey + "|" + x.ToString("0.00", CultureInfo.InvariantCulture) + "|" +
                      y.ToString("0.00", CultureInfo.InvariantCulture)
                    : kind + "|" + uid;
                if (_usedKeys.Contains(key))
                {
                    continue;
                }
                _usedKeys.Add(key);

                EntityView view;
                if (!_views.TryGetValue(key, out view))
                {
                    view = CreateView(kind);
                    if (view == null)
                    {
                        continue;
                    }
                    _views[key] = view;
                }

                view.state.x = x;
                view.state.y = y;
                view.state.anim = anim;
                view.state.kind = kind;
                view.state.uid = uid;
                view.state.art = artKey;
                view.state.dir = dir;
                view.state.extra = extra;
            }
        }

        _removeKeys.Clear();
        foreach (var pair in _views)
        {
            if (!_usedKeys.Contains(pair.Key))
            {
                _removeKeys.Add(pair.Key);
            }
        }
        for (var i = 0; i < _removeKeys.Count; i++)
        {
            EntityView view;
            if (_views.TryGetValue(_removeKeys[i], out view) && view.image != null)
            {
                Destroy(view.image.gameObject);
            }
            _views.Remove(_removeKeys[i]);
        }
    }

    private EntityView CreateView(string kind)
    {
        EnsureLayers();
        var layer = LayerFor(kind);
        if (layer == null)
        {
            return null;
        }
        var go = new GameObject("E_" + kind, typeof(RectTransform), typeof(RawImage));
        go.transform.SetParent(layer, false);
        var image = go.GetComponent<RawImage>();
        image.raycastTarget = false;
        image.color = Color.white;
        image.uvRect = new Rect(0f, 0f, 1f, 1f);
        return new EntityView { image = image };
    }

    private RectTransform LayerFor(string kind)
    {
        switch (kind[0])
        {
            case 'd': return _doorLayer;
            case 'b':
            case 'c': return _buildingLayer;
            case 'm': return _monsterLayer;
            case 'P':
            case 'p': return _playerLayer;
            default: return null;
        }
    }

    private void ApplyVisuals()
    {
        if (_image == null || _cols <= 0 || _rows <= 0)
        {
            return;
        }

        var rect = _image.rectTransform.rect;
        var uv = _image.uvRect;
        if (uv.width <= 0f || uv.height <= 0f)
        {
            return;
        }
        var cellPx = Mathf.Min(rect.width / (uv.width * _cols), rect.height / (uv.height * _rows));
        if (cellPx <= 0f)
        {
            return;
        }

        if (_tiles != null)
        {
            _tiles.uvRect = uv;
        }
        ApplyFog(uv, cellPx);

        foreach (var view in _views.Values)
        {
            ApplyEntity(view, uv, cellPx);
        }
        ApplySelection(uv, cellPx);
    }

    private void ApplyFog(Rect uv, float cellPx)
    {
        if (_fogImage == null)
        {
            return;
        }
        if (art == null || art.fog == null)
        {
            _fogImage.enabled = false;
            return;
        }

        _fogImage.enabled = true;
        _fogImage.texture = art.fog;
        _fogImage.uvRect = new Rect(0f, 0f, 1f, 1f);
        _fogImage.color = new Color(1f, 1f, 1f, 0.07f);

        // H5 drawFog：地图中央 70% × 80%，随时间轻微横向漂移。
        var drift = Mathf.Sin(_time * 0.2f) * (20f / 48f) / _cols;
        var topLeft = BoardPoint(0.15f + drift, 0.9f, uv);
        var rt = _fogImage.rectTransform;
        rt.anchorMin = topLeft;
        rt.anchorMax = topLeft;
        rt.pivot = new Vector2(0f, 1f);
        rt.anchoredPosition = Vector2.zero;
        rt.sizeDelta = new Vector2(_cols * 0.7f * cellPx, _rows * 0.8f * cellPx);
    }

    private void ApplyEntity(EntityView view, Rect uv, float cellPx)
    {
        if (view.image == null)
        {
            return;
        }
        var state = view.state;
        var rt = view.image.rectTransform;
        var anchor = EntityAnchor(state, uv);
        rt.anchorMin = anchor;
        rt.anchorMax = anchor;
        rt.localScale = Vector3.one;

        var entry = ResolveEntry(state);
        if (entry == null || entry.texture == null)
        {
            ApplyFallback(view, cellPx);
            return;
        }

        switch (state.kind[0])
        {
            case 'b':
            case 'c':
            case 'd':
                ApplyStatic(view, entry, state, cellPx);
                break;
            case 'm':
                ApplyMonster(view, entry, state, cellPx);
                break;
            case 'P':
            case 'p':
                ApplyPlayer(view, entry, state, cellPx);
                break;
            default:
                ApplyFallback(view, cellPx);
                break;
        }
    }

    private PangMenBattleArt.Entry ResolveEntry(EntityState state)
    {
        EnsureLookup();
        if (art == null)
        {
            return null;
        }

        var key = state.art;
        if (string.IsNullOrEmpty(key))
        {
            key = state.kind[0] == 'P' || state.kind[0] == 'p' ? art.defaultPlayer : art.defaultSprite;
        }
        PangMenBattleArt.Entry entry;
        if (!_entryLookup.TryGetValue(key, out entry))
        {
            entry = null;
        }
        if (entry == null && (state.kind[0] == 'P' || state.kind[0] == 'p'))
        {
            _entryLookup.TryGetValue(art.defaultPlayer, out entry);
        }
        if (entry == null)
        {
            _entryLookup.TryGetValue(art.defaultSprite, out entry);
        }
        return entry;
    }

    private void EnsureLookup()
    {
        if (_lookupArt == art && _entryLookup.Count > 0)
        {
            return;
        }
        _lookupArt = art;
        _entryLookup.Clear();
        if (art == null || art.entries == null)
        {
            return;
        }
        foreach (var entry in art.entries)
        {
            if (entry != null && !string.IsNullOrEmpty(entry.key))
            {
                _entryLookup[entry.key] = entry;
            }
        }
    }

    private Vector2 EntityAnchor(EntityState state, Rect uv)
    {
        var kind = state.kind[0];
        var cellCentered = kind == 'b' || kind == 'c' || kind == 'd';
        var mx = cellCentered ? state.x + 0.5f : state.x;
        var my = cellCentered ? state.y + 0.5f : state.y;
        return BoardPoint(mx / _cols, 1f - my / _rows, uv);
    }

    private static Vector2 BoardPoint(float mapX, float mapY, Rect uv)
    {
        return new Vector2((mapX - uv.xMin) / uv.width, (mapY - uv.yMin) / uv.height);
    }

    private void ApplyStatic(EntityView view, PangMenBattleArt.Entry entry, EntityState state, float cellPx)
    {
        var rt = view.image.rectTransform;
        if (state.kind[0] == 'd' && state.extra == "0")
        {
            // H5：门被毁后不画门贴图，改画 0.75 格暗红方块。
            view.image.texture = Texture2D.whiteTexture;
            view.image.uvRect = new Rect(0f, 0f, 1f, 1f);
            view.image.color = new Color(60f / 255f, 20f / 255f, 20f / 255f, 0.6f);
            rt.pivot = new Vector2(0.5f, 0.5f);
            rt.anchoredPosition = Vector2.zero;
            rt.sizeDelta = new Vector2(cellPx * 0.75f, cellPx * 0.75f);
            return;
        }

        var crop = entry.uv;
        if (crop.width <= AlphaCut || crop.height <= AlphaCut)
        {
            crop = new Rect(0f, 0f, 1f, 1f);
        }
        var tex = entry.texture;
        var aspect = (crop.width * tex.width) / Mathf.Max(0.0001f, crop.height * tex.height);
        var maxTiles = state.kind[0] == 'd' ? 1.15f : 0.95f;
        float w;
        float h;
        if (aspect >= 1f)
        {
            w = maxTiles * cellPx;
            h = w / aspect;
        }
        else
        {
            h = maxTiles * cellPx;
            w = h * aspect;
        }

        view.image.texture = tex;
        view.image.uvRect = crop;
        view.image.color = Color.white;
        rt.pivot = new Vector2(0.5f, 0.5f);
        rt.anchoredPosition = Vector2.zero;
        rt.sizeDelta = new Vector2(w, h);
    }

    private void ApplyPlayer(EntityView view, PangMenBattleArt.Entry entry, EntityState state, float cellPx)
    {
        var moving = state.anim > 0.0001f;
        var row = moving ? RowFor(entry, state.dir) : entry.standbyRow;
        if (row < 0 || row >= entry.rows)
        {
            row = 0;
        }
        var t = moving ? state.anim : _time;
        var col = Mathf.FloorToInt(t * entry.fps);
        col = ((col % entry.cols) + entry.cols) % entry.cols;

        var rt = view.image.rectTransform;
        var height = cellPx * Mathf.Max(0.1f, entry.height);
        var bottom = -cellPx * (0.4f + entry.offsetY);
        var tex = entry.texture;

        Rect frame;
        if (entry.plan && TryPlanFrame(entry, row, col, out frame))
        {
            // 与 H5 planSheet 一致：全表统一缩放、水平居中、脚底对齐，再按 atlas 格等比铺到屏幕。
            var scale = height / Mathf.Max(1f, entry.planCell);
            var w = frame.width * tex.width * entry.planScale * scale;
            var h = frame.height * tex.height * entry.planScale * scale;
            bottom -= entry.planPad * scale;
            rt.pivot = new Vector2(0.5f, 0f);
            rt.anchoredPosition = new Vector2(0f, bottom);
            rt.sizeDelta = new Vector2(w, h);
            view.image.uvRect = frame;
        }
        else
        {
            rt.pivot = new Vector2(0.5f, 0f);
            rt.anchoredPosition = new Vector2(0f, bottom);
            rt.sizeDelta = new Vector2(height, height);
            view.image.uvRect = RawFrame(entry, row, col);
        }
        view.image.texture = tex;
        view.image.color = Color.white;
    }

    private void ApplyMonster(EntityView view, PangMenBattleArt.Entry entry, EntityState state, float cellPx)
    {
        var row = RowFor(entry, state.dir);
        if (row < 0 || row >= entry.rows)
        {
            row = 0;
        }
        var t = Mathf.Max(0f, state.anim);
        var col = Mathf.FloorToInt(t * entry.fps);
        col = ((col % entry.cols) + entry.cols) % entry.cols;

        var h = cellPx * 1.9f;
        var rt = view.image.rectTransform;
        rt.pivot = new Vector2(0.5f, 0f);
        rt.anchoredPosition = new Vector2(0f, -h * 0.28f);
        rt.sizeDelta = new Vector2(h, h);
        view.image.texture = entry.texture;
        view.image.uvRect = RawFrame(entry, row, col);
        view.image.color = Color.white;
    }

    private static Rect RawFrame(PangMenBattleArt.Entry entry, int row, int col)
    {
        var w = 1f / entry.cols;
        var h = 1f / entry.rows;
        return new Rect(col * w, 1f - (row + 1) * h, w, h);
    }

    private bool TryPlanFrame(PangMenBattleArt.Entry entry, int row, int col, out Rect frame)
    {
        frame = Rect.zero;
        if (entry.frameUv == null || entry.frameUv.Length < entry.cols * entry.rows)
        {
            return false;
        }
        var index = row * entry.cols + col;
        if (index >= 0 && index < entry.frameUv.Length && entry.frameUv[index].width > AlphaCut)
        {
            frame = entry.frameUv[index];
            return true;
        }
        for (var c = 0; c < entry.cols; c++)
        {
            var candidate = entry.frameUv[row * entry.cols + c];
            if (candidate.width > AlphaCut)
            {
                frame = candidate;
                return true;
            }
        }
        for (var i = 0; i < entry.frameUv.Length; i++)
        {
            if (entry.frameUv[i].width > AlphaCut)
            {
                frame = entry.frameUv[i];
                return true;
            }
        }
        return false;
    }

    private int RowFor(PangMenBattleArt.Entry entry, string dir)
    {
        if (entry.rows <= 1 || string.IsNullOrEmpty(entry.rowDirs))
        {
            return 0;
        }
        string[] rows;
        if (!_rowOrderCache.TryGetValue(entry.rowDirs, out rows))
        {
            rows = entry.rowDirs.Split(',');
            _rowOrderCache[entry.rowDirs] = rows;
        }

        var normalized = string.IsNullOrEmpty(dir) ? "S" : dir.Trim().ToUpperInvariant();
        for (var i = 0; i < rows.Length; i++)
        {
            if (string.Equals(rows[i].Trim(), normalized, System.StringComparison.OrdinalIgnoreCase))
            {
                return i;
            }
        }

        var v = DirVector(normalized);
        var horizontalFirst = Mathf.Abs(v.x) >= Mathf.Abs(v.y);
        var bestIndex = 0;
        var bestScore = float.NegativeInfinity;
        for (var i = 0; i < rows.Length; i++)
        {
            var r = DirVector(rows[i].Trim().ToUpperInvariant());
            var dot = Vector2.Dot(v, r) / Mathf.Max(0.0001f, r.magnitude);
            var bonus = (horizontalFirst ? (r.x != 0f ? 1f : 0f) : (r.y != 0f ? 1f : 0f)) * 0.000001f;
            if (dot + bonus > bestScore)
            {
                bestScore = dot + bonus;
                bestIndex = i;
            }
        }
        return bestIndex;
    }

    private static Vector2 DirVector(string dir)
    {
        switch (dir)
        {
            case "S": return new Vector2(0f, 1f);
            case "SW": return new Vector2(-1f, 1f);
            case "W": return new Vector2(-1f, 0f);
            case "NW": return new Vector2(-1f, -1f);
            case "N": return new Vector2(0f, -1f);
            case "NE": return new Vector2(1f, -1f);
            case "E": return new Vector2(1f, 0f);
            case "SE": return new Vector2(1f, 1f);
            default: return new Vector2(0f, 1f);
        }
    }

    private void ApplyFallback(EntityView view, float cellPx)
    {
        var state = view.state;
        var rt = view.image.rectTransform;
        view.image.texture = Texture2D.whiteTexture;
        view.image.uvRect = new Rect(0f, 0f, 1f, 1f);
        Color color;
        switch (state.kind[0])
        {
            case 'b': color = new Color32(80, 200, 120, 255); break;
            case 'c': color = new Color32(180, 140, 60, 255); break;
            case 'd': color = new Color32(230, 150, 60, 255); break;
            case 'm': color = new Color32(235, 80, 80, 255); break;
            case 'P': color = new Color32(245, 250, 255, 255); break;
            case 'p': color = new Color32(90, 180, 255, 255); break;
            default: color = new Color32(90, 180, 255, 255); break;
        }
        view.image.color = color;
        rt.pivot = new Vector2(0.5f, 0.5f);
        rt.anchoredPosition = Vector2.zero;
        var size = state.kind[0] == 'm' || state.kind[0] == 'P' || state.kind[0] == 'p'
            ? cellPx * 0.55f
            : cellPx * 0.8f;
        rt.sizeDelta = new Vector2(size, size);
    }

    private void ApplySelection(Rect uv, float cellPx)
    {
        if (_selectionImage == null)
        {
            return;
        }
        if (_selectedX < 0 || _selectedX >= _cols || _selectedY < 0 || _selectedY >= _rows)
        {
            _selectionImage.enabled = false;
            return;
        }
        _selectionImage.enabled = true;
        var anchor = BoardPoint((_selectedX + 0.5f) / _cols, 1f - (_selectedY + 0.5f) / _rows, uv);
        var rt = _selectionImage.rectTransform;
        rt.anchorMin = anchor;
        rt.anchorMax = anchor;
        rt.pivot = new Vector2(0.5f, 0.5f);
        rt.anchoredPosition = Vector2.zero;
        rt.sizeDelta = new Vector2(cellPx * 0.92f, cellPx * 0.92f);
        _selectionImage.color = Color.white;
    }
}
