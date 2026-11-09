# STG Levels 配表目录

`Assets/Resources/STG/Levels/` 是 **STG 关卡编辑器**（`Window/STG/关卡编辑器`）读写的 xlsx 源。

- 编辑器：`StgLuaDatatableReader` / `StgXlsxDatatable` 读这里的 `*.xlsx`
- 真机：`LocalController` 读 `Assets/Main/DataTable/Lua/LuaDatatable/*.lua`（同名表）。改 xlsx 后要导表才会进游戏
- 不要用 `aps_pve_level.xlsx` 当探险关：那是 RPG 地图触发器表，没有 `farm_monster`

转换规则与 Lua 必须一致：`Assets/Editor/STG/Data/StgTableConvertRules.cs` ↔ `Assets/Main/LuaScripts/Game/STG/DataCenter/StgLevelFromPve.lua`

---

## 统一 xlsx 版式

所有表都是 zip XML（`.xlsx`），只认 `sheet1`。

| Excel 行 | 内容 |
|---|---|
| 1 | 表名，与文件名（不含扩展名）一致 |
| 2 | 空行 |
| 3 | 列名 |
| 4 | 类型行：`列名#类型`，如 `id#id`、`farm_monster#string`、`property#{}` |
| 5 起 | 数据。A 列是数字主键 `id` |

约定：

- 列表字段用 `|` 分隔，不用 JSON（`lw_monster.property` 除外）
- 空单元格就是空
- 读列名时会切掉 `#` 及后面的类型
- Excel 打开表会生成 `~$*.xlsx` 锁文件；编辑器按共享读 + 写临时文件再替换，仍请先关 Excel
- 保存已有表时只更新/追加第 5 行起的数据，不改第 1–4 行表结构

---

## 文件一览

| 文件 | 行数（约） | 编辑器 | 真机 TableName | 职责 |
|---|---|---|---|---|
| `aps_pve_level_old.xlsx` | 4449 关 | 读写 | `PVELevelOld` | 探险关卡主表 |
| `lw_monster_born.xlsx` | 21556 | 读写 | `LW_Monster_Born` | 出生点（怪 / 桶 / 门） |
| `stg_level_backgroup.xlsx` | 层行 | 读写 | `STGLevelBackground` | 背景层（视差 + 散布） |
| `lw_monster.xlsx` | 23004 | 只读 | `LW_Monster` | 怪物表，结构对齐 LastZ（一个 id 一行，无 baseId） |
| `lw_trigger_item.xlsx` | 1043 | 不直接读写 | 触发道具 | 门/机关 `buff_item` 指向的效果 |
| `aps_pve_level.xlsx` | 152 | 不用 | RPG 地图 | 没有 `farm_monster`，禁止当 STG 关卡表 |
| `1001.json` | — | 调试 | 不读 | 仅编辑器/调试，正式进关不读 |

`stg_level_override.xlsx` 已废弃：时长、秒数、背景都写回 `aps_pve_level_old` / `stg_level_backgroup`。

---

## 表关系

```
aps_pve_level_old.id                    关卡主键（如 1001）
  │
  ├─ farm_monster        "|" → lw_monster_born.id
  │                         ├─ type            出生种类（见下）
  │                         ├─ coord           "x,y" 世界坐标（中线 x=36）
  │                         ├─ monster         "metaId|weight" → lw_monster.id
  │                         ├─ buff_item       "itemId|weight" → lw_trigger_item.id
  │                         ├─ para / para2    门/桶参数
  │                         └─ （时间轴顺序 = farm_monster 顺序；秒数在关卡 event_times）
  │
  ├─ background_id       "|" → stg_level_backgroup.id     一层一个 id，顺序即层顺序
  ├─ battle_monster      "|" → Boss 配置 id（本表保存 Boss 页）
  ├─ duration            关卡时长（秒）
  ├─ event_times         "|" → 与 farm_monster 对齐的刷出秒数
  ├─ speed_z / speed_x   滚屏。预览底速 = speed_z × 150
  └─ play_type           1000 = 主线（编辑器选关只列这个）
```

1001 示例：`background_id = 6|7|8` 表示背景表 id 为 6、7、8 的三层。

克隆关卡时 `background_id` 原样复制（多关可共用同一层行）。新建空白关该字段为空。

---

## `aps_pve_level_old` — 关卡主表

76 列。STG 实际用到的：

| 列 | 类型 | 读写 | 含义 |
|---|---|---|---|
| `id` | id | 只读 | 关卡 id |
| `play_type` | number | 新建时写 1000 | 主线筛选 |
| `name` / `desc` | number | 只读 | 本地化数字 id |
| `farm_monster` | string | 读写 | `bornId\|bornId\|...` |
| `speed_z` / `speed_x` | number | 读写 | 纵向 / 横向滚屏 |
| `duration` | number | 读写 | 时长秒 |
| `event_times` | string | 读写 | 与 farm 对齐的秒数列表 |
| `background_id` | **string** | 读写 | `layerTableId\|layerTableId\|...` |
| `battle_monster` | string | Boss 页保存 | Boss id 列表 |
| `background_json` | string | 保存时清空 | 旧 JSON，仅作打开时回退 |

保存入口：导入导出页「保存」写 farm / duration / event_times / background；小怪 / Boss / 机关各页「保存本表」。

---

## `lw_monster_born` — 出生点

| 列 | 类型 | 含义 |
|---|---|---|
| `id` | id | 出生点主键 |
| `coord` | string | `x,y`。x 相对 36±10 映射到 STG `offsetX` ∈ [-1,1] |
| `type` | number | 种类，见下 |
| `para` | string | 桶血量 / 门参数 |
| `monster` | string | `metaId\|weight`，可多段 `,` 分隔 |
| `buff_item` | string | 门效果 `itemId\|weight` |
| `para2` | string | 双门右侧参数 |

`type`（`StgTableConvertRules` / `Const.MonsterBornType`）：

| type | 种类 | STG 处理 |
|---|---|---|
| 1 单怪 / 3 出生点 | 怪 | 当一波刷怪（主线大量 type=3，不能跳过） |
| 100 / 105 | 桶 | 可破坏机关 |
| 102 / 103 / 104 / 106 / 112 | 门 | 数字门 |
| 2 / 6 | 触发线 | 时间轴灰色占位，不刷 |

权重按累计阈值 0–10000 理解，与 LastZ 一致。

---

## `stg_level_backgroup` — 背景层

一层一行。**没有 `background_id` 列**；关卡用 `aps_pve_level_old.background_id` 引用本表 `id`。

| 列 | 类型 | 含义 |
|---|---|---|
| `id` | id | 层主键，被关卡 `background_id` 引用 |
| `layerId` | string | 逻辑 id（编辑器新建时 guid） |
| `layerName` | string | 显示名 |
| `layerType` | string | `parallax` / `player`（player 只做排序占位） |
| `orderInLayer` | number | 渲染顺序 |
| `speedCoefficient` | number | 相对 `speed_z` 的视差系数 |
| `useTileLoop` | 0/1 | 循环铺贴 |
| `tileSpritePaths` | string | 贴图路径，`\|` 拼接 |
| `enableScatterSpawn` | 0/1 | 随机散布 |
| `scatterInterval` | string | `min\|max` 秒 |
| `scatterMaxActive` | number | 同屏上限 |
| `scatterOverlapCheckRadius` | number | 重叠半径，0 关闭 |
| `scatterSpawnYOffset` | number | 相对屏顶再往上偏 |
| `scatterRules` | string | 多规则 `;` 分隔；一条内部 `name\|path\|weight\|sizeMin\|sizeMax\|allowOffscreen` |

保存行为：

- 已有 `tableId` 且表里存在 → 原地更新该行
- 新建层（`tableId=0`）→ 追加新 id，写回关卡 `background_id`
- 「选择视差层」拷的是表里已有行的 id（多关共用）；不要改 `tableId`

---

## `lw_monster`

结构与 LastZ `lw_monster` 一致（34 列，一个怪物 id 一行，不再有 barrel_monster/barrel_monster_base 的 baseId 拆分）。
- 血量：`property[50006] × (1 + property[75050])`（LastZ MonsterObj）
- 移速：`move_speed × lw_monster_born.para2`（para2 空按 1，LastZ CommonAIMonster），STG 像素速度再 ×40
- `monster_type` 见 Const.MonsterType；`monster_ai` 0 默认 / 1 顶雷 / 2 电锯 / 3 推车 / 4 生化
- `param`：盾牌僵尸护盾值、顶雷僵尸死亡子弹 id
- 前 19752 行与 LastZ 原表逐行一致；其余 3252 行是 space 独有关卡用的怪，由旧 barrel_monster + barrel_monster_base 合并而来
- 迁移脚本：`Tools/stg_monster_migration/migrate.js`

## 读写代码入口

| 方向 | 入口 |
|---|---|
| 打开配表关 | `StgLevelTableIO.LoadFromTables` |
| 主保存 | `SaveToTables` → farm + coord + 表现（duration / event_times / 背景） |
| 小怪页 | `SaveWaveTable` → `lw_monster_born.monster` |
| 机关页 | `SaveTrapTable` → `para` / `para2` / `buff_item` |
| Boss 页 | `SaveBossTable` → `battle_monster` |
| 真机组装 | `StgLevelFromPve.Build(levelId)` |
