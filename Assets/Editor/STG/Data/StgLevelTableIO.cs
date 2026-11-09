using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using UnityEngine;

// 配表 ↔ StgLevelEditorModel。Editor 只读写 Assets/Resources/STG/Levels/*.xlsx。
// 真机不走本类：StgLevelFromPve / LocalController 读 LuaDatatable/*.lua。
public static class StgLevelTableIO
{
    const string LevelTableFile = "aps_pve_level_old.xlsx";
    const string BornTableFile = "lw_monster_born.xlsx";
    const string MonsterTableFile = "lw_monster.xlsx";
    const string BackgroundTableFile = "stg_level_backgroup.xlsx";

    static readonly Dictionary<string, int> BackgroundColumns = new Dictionary<string, int>
    {
        { "id", 1 },
        { "layerId", 2 },
        { "layerName", 3 },
        { "layerType", 4 },
        { "orderInLayer", 5 },
        { "speedCoefficient", 6 },
        { "useTileLoop", 7 },
        { "tileSpritePaths", 8 },
        { "enableScatterSpawn", 9 },
        { "scatterInterval", 10 },
        { "scatterMaxActive", 11 },
        { "scatterOverlapCheckRadius", 12 },
        { "scatterSpawnYOffset", 13 },
        { "scatterRules", 14 },
    };

    public struct SaveResult
    {
        public bool Ok;
        public string Message;
        public int FarmMonsterWritten;
        public int BornRowsPatched;
        public bool DiscardedPreviewEdits;
    }

    public class BornRow
    {
        public int Id;
        public float X;
        public float Y;
        public int Type;
        public string Coord = "";
        public string Para = "";
        public string Monster = "";
        public string BuffItem = "";
        public string Para2 = "";
    }

    public static StgLuaDatatable LevelTable => StgLuaDatatableReader.Load(LevelTableFile);
    public static StgLuaDatatable BornTable => StgLuaDatatableReader.Load(BornTableFile);

    public static List<(int id, string name)> ListMainLevels()
    {
        var table = LevelTable;
        var list = new List<(int, string)>();
        foreach (int id in table.Ids)
        {
            if (table.GetInt(id, "play_type") != 1000) continue;
            list.Add((id, table.GetString(id, "name")));
        }
        list.Sort((a, b) => a.Item1.CompareTo(b.Item1));
        return list;
    }

    public static int SuggestNextLevelId()
    {
        int max = 1000;
        foreach (int id in LevelTable.Ids)
            if (id > max) max = id;
        return max + 1;
    }

    // 在 aps_pve_level_old.xlsx 追加一行主线关，并补至少一条 lw_monster_born，否则打开会因 farm_monster 为空失败。
    // cloneFromLevelId>0 时复制该关的列和出生点（born 用新 id）；否则只放一只默认怪。
    public static int CreateLevel(int newLevelId, int cloneFromLevelId)
    {
        if (newLevelId <= 0)
            throw new ArgumentOutOfRangeException(nameof(newLevelId), "关卡 id 必须为正整数");

        var levels = LevelTable;
        var borns = BornTable;
        if (levels.TryGetRow(newLevelId, out _))
            throw new InvalidDataException("aps_pve_level_old 已有关卡 id=" + newLevelId);

        int templateId = cloneFromLevelId > 0 ? cloneFromLevelId : FirstMainLevelId(levels);
        if (templateId <= 0 || !levels.TryGetRow(templateId, out var templateRow))
            throw new InvalidDataException("找不到可复制的模板关卡行，无法新增");

        var levelRow = CloneRow(templateRow, ColumnCount(levels));
        levelRow[0] = newLevelId;
        SetCol(levels, levelRow, "id", newLevelId);
        SetCol(levels, levelRow, "play_type", 1000);
        SetCol(levels, levelRow, "speed_z", (int)StgTableConvertRules.DefaultSpeedZ);
        SetCol(levels, levelRow, "speed_x", (int)StgTableConvertRules.DefaultSpeedX);

        int nextBornId = NextId(borns);
        var newBornRows = new List<object[]>();
        var farmIds = new List<int>();

        if (cloneFromLevelId > 0)
        {
            foreach (int oldBornId in ParseIdList(levels.GetString(cloneFromLevelId, "farm_monster")))
            {
                if (!borns.TryGetRow(oldBornId, out var oldBorn)) continue;
                var copy = CloneRow(oldBorn, ColumnCount(borns));
                copy[0] = nextBornId;
                SetCol(borns, copy, "id", nextBornId);
                newBornRows.Add(copy);
                farmIds.Add(nextBornId);
                nextBornId++;
            }
        }

        if (farmIds.Count == 0)
        {
            var bornRow = new object[ColumnCount(borns)];
            for (int i = 0; i < bornRow.Length; i++) bornRow[i] = "";
            bornRow[0] = nextBornId;
            SetCol(borns, bornRow, "id", nextBornId);
            SetCol(borns, bornRow, "coord", StgTableConvertRules.FormatCoord(StgTableConvertRules.MapCenterX, 60f));
            SetCol(borns, bornRow, "type", StgTableConvertRules.BornBirthPoint);
            SetCol(borns, bornRow, "para", "1|1|100");
            SetCol(borns, bornRow, "monster", "90000301|10000");
            newBornRows.Add(bornRow);
            farmIds.Add(nextBornId);
        }

        SetCol(levels, levelRow, "farm_monster", string.Join("|", farmIds));
        SetCol(levels, levelRow, "background_json", "");
        string bgIds = cloneFromLevelId > 0 ? levels.GetString(cloneFromLevelId, "background_id") : "";
        SetCol(levels, levelRow, "background_id", bgIds);

        string levelPath = StgLuaDatatableReader.ResolveTablePath(LevelTableFile);
        StgLuaDatatableReader.AppendRows(StgLuaDatatableReader.ResolveTablePath(BornTableFile), newBornRows);
        StgLuaDatatableReader.AppendRows(levelPath, new[] { levelRow });
        int bgIdCol = StgXlsxDatatable.EnsureColumn(levelPath, "background_id", "string");
        StgLuaDatatableReader.PatchRowField(levelPath, newLevelId, bgIdCol, bgIds ?? "");
        return newLevelId;
    }

    static int FirstMainLevelId(StgLuaDatatable levels)
    {
        int best = 0;
        foreach (int id in levels.Ids)
        {
            if (levels.GetInt(id, "play_type") != 1000) continue;
            if (best == 0 || id < best) best = id;
        }
        if (best > 0) return best;
        foreach (int id in levels.Ids) return id;
        return 0;
    }

    static int NextId(StgLuaDatatable table)
    {
        int max = 0;
        foreach (int id in table.Ids)
            if (id > max) max = id;
        return max + 1;
    }

    static int ColumnCount(StgLuaDatatable table)
    {
        int max = 0;
        foreach (var kv in table.Columns)
            if (kv.Value > max) max = kv.Value;
        return Math.Max(1, max);
    }

    static object[] CloneRow(object[] src, int columnCount)
    {
        var copy = new object[columnCount];
        for (int i = 0; i < columnCount; i++)
            copy[i] = src != null && i < src.Length && src[i] != null ? src[i] : "";
        return copy;
    }

    // 按列名把 table 里 id 这一行重新摆到 BackgroundColumns 定义的目标列序。
    // 用于"保留磁盘上其它行、只覆盖当前编辑的行"场景：table.Rows[id] 的下标顺序是磁盘表头的
    // 实际列顺序，不能假设它等于 BackgroundColumns（两者历史上已经出现过不一致，会导致整行错位）。
    static object[] RemapRowByColumnName(StgLuaDatatable table, int id)
    {
        var row = new object[BackgroundColumns.Count];
        for (int i = 0; i < row.Length; i++) row[i] = "";
        foreach (var kv in BackgroundColumns)
        {
            object v = table.Get(id, kv.Key);
            row[kv.Value - 1] = v ?? "";
        }
        return row;
    }

    static void SetCol(StgLuaDatatable table, object[] row, string column, object value)
    {
        if (!table.Columns.TryGetValue(column, out int col)) return;
        int i = col - 1;
        if (i >= 0 && i < row.Length) row[i] = value;
    }

    public static StgLevelEditorModel LoadFromTables(int levelId)
    {
        var levels = LevelTable;
        if (!levels.TryGetRow(levelId, out _))
            throw new InvalidDataException("aps_pve_level_old 没有关卡 id=" + levelId);

        var borns = BornTable;
        var model = new StgLevelEditorModel
        {
            version = "1.0",
            levelId = levelId.ToString(CultureInfo.InvariantCulture),
            levelName = levels.GetString(levelId, "name"),
            description = levels.GetString(levelId, "desc"),
            seed = 0,
        };
        model.speedZ = levels.GetInt(levelId, "speed_z", (int)StgTableConvertRules.DefaultSpeedZ);
        model.speedX = levels.GetInt(levelId, "speed_x", (int)StgTableConvertRules.DefaultSpeedX);
        if (model.speedZ <= 0) model.speedZ = StgTableConvertRules.DefaultSpeedZ;
        if (model.speedX <= 0) model.speedX = StgTableConvertRules.DefaultSpeedX;
        model.basicScroll.baseSpeed = StgTableConvertRules.SpeedZToScroll(model.speedZ);
        model.basicScroll.speedMultiplier = 1f;
        model.basicScroll.rampUpTime = 0f;
        model.basicScroll.rampUpTargetSpeed = model.basicScroll.baseSpeed;

        var farm = ParseIdList(levels.GetString(levelId, "farm_monster"));
        if (farm.Count == 0)
            throw new InvalidDataException("关卡 " + levelId + " 的 farm_monster 为空");

        float time = StgTableConvertRules.FirstEventTime;
        int spawned = 0;

        foreach (int bornId in farm)
        {
            var born = ReadBorn(borns, bornId);
            if (born == null)
            {
                Debug.LogWarning("#STG# 配表关打开：lw_monster_born 没有 id=" + bornId);
                model.timeline.events.Add(new StgTimelineEvent
                {
                    time = time,
                    type = StgTableConvertRules.EventSkipped,
                    bornId = bornId,
                    skipped = true,
                    text = "缺失 born 行 id=" + bornId,
                });
                continue;
            }

            float offsetX = StgTableConvertRules.ClampOffsetX(born.X);
            var kind = StgTableConvertRules.KindOf(born.Type);

            if (StgTableConvertRules.IsSkippedTriggerLine(born.Type))
            {
                model.timeline.events.Add(new StgTimelineEvent
                {
                    time = time,
                    type = StgTableConvertRules.EventSkipped,
                    bornId = bornId,
                    skipped = true,
                    offsetX = offsetX,
                    text = "未适配（触发线）bornId=" + bornId,
                });
                continue;
            }

            if (StgTableConvertRules.TreatAsMonster(born.Type, kind))
            {
                int metaId = StgTableConvertRules.PeekFirstWeightId(born.Monster);
                if (metaId == 0)
                {
                    Debug.LogWarning("#STG# 配表关打开：born 无 monster 池 bornId=" + bornId);
                    continue;
                }
                string templateId = "w_" + bornId;
                int hp = LookupMonsterHp(metaId);
                float speed = LookupMonsterSpeed(metaId, born.Para2);
                model.enemyWaveTemplates.Add(new StgWaveTemplate
                {
                    templateId = templateId,
                    templateName = templateId,
                    enemyType = metaId.ToString(CultureInfo.InvariantCulture),
                    count = 1,
                    bornId = bornId,
                    monsterWeights = born.Monster,
                    formationType = "single",
                    entryPathType = "from_top_straight",
                    entryPathSpeed = speed,
                    behaviorType = "straight_down",
                    hp = hp,
                    score = 100,
                });
                model.timeline.events.Add(new StgTimelineEvent
                {
                    time = time,
                    type = StgTableConvertRules.EventSpawnWave,
                    templateId = templateId,
                    offsetX = offsetX,
                    bornId = bornId,
                });
                spawned++;
                time += StgTableConvertRules.SpawnInterval;
                continue;
            }

            if (kind == StgTableConvertRules.BornKind.Bucket)
            {
                string trapId = "bucket_" + bornId;
                int hp = StgTableConvertRules.PeekFirstParaNumber(born.Para);
                if (hp <= 0)
                {
                    int metaId = StgTableConvertRules.PeekFirstWeightId(born.Monster);
                    hp = metaId > 0 ? LookupMonsterHp(metaId) : StgTableConvertRules.DefaultHp;
                }
                model.trapConfigs.Add(new StgTrapConfig
                {
                    trapId = trapId,
                    trapName = trapId,
                    type = StgTableConvertRules.TrapDestructible,
                    bornId = bornId,
                    bornType = born.Type,
                    positionX = offsetX,
                    positionY = StgTableConvertRules.PreviewSpawnTopY,
                    hp = hp,
                    destroyable = true,
                    paraTable = born.Para,
                    effectTableRef = born.BuffItem,
                });
                model.timeline.events.Add(new StgTimelineEvent
                {
                    time = time,
                    type = StgTableConvertRules.EventSpawnTrap,
                    trapId = trapId,
                    positionX = offsetX,
                    positionY = StgTableConvertRules.PreviewSpawnTopY,
                    offsetX = offsetX,
                    bornId = bornId,
                });
                spawned++;
                time += StgTableConvertRules.SpawnInterval;
                continue;
            }

            if (kind == StgTableConvertRules.BornKind.Gate)
            {
                string trapId = "gate_" + bornId;
                string gateType = StgTableConvertRules.GateTypeOf(born.Type);
                string effectId = StgTableConvertRules.PeekFirstWeightId(born.BuffItem).ToString(CultureInfo.InvariantCulture);
                if (effectId == "0") effectId = "";
                string paraTable = born.Para;
                if (string.IsNullOrEmpty(paraTable) && !string.IsNullOrEmpty(effectId))
                {
                    paraTable = gateType == StgTableConvertRules.GateStep
                        ? "0|" + effectId
                        : "-100|100|" + effectId;
                }
                model.trapConfigs.Add(new StgTrapConfig
                {
                    trapId = trapId,
                    trapName = trapId,
                    type = StgTableConvertRules.TrapDigitalGate,
                    bornId = bornId,
                    bornType = born.Type,
                    positionX = offsetX,
                    positionY = StgTableConvertRules.PreviewSpawnTopY,
                    hp = 9999,
                    destroyable = false,
                    gateType = gateType,
                    paraTable = paraTable,
                    paraTableRight = born.Para2,
                    effectTableRef = effectId,
                });
                model.timeline.events.Add(new StgTimelineEvent
                {
                    time = time,
                    type = StgTableConvertRules.EventSpawnTrap,
                    trapId = trapId,
                    positionX = offsetX,
                    positionY = StgTableConvertRules.PreviewSpawnTopY,
                    offsetX = offsetX,
                    bornId = bornId,
                });
                spawned++;
                time += StgTableConvertRules.SpawnInterval;
                continue;
            }

            model.timeline.events.Add(new StgTimelineEvent
            {
                time = time,
                type = StgTableConvertRules.EventSkipped,
                bornId = bornId,
                skipped = true,
                offsetX = offsetX,
                text = "未适配 born type=" + born.Type + " bornId=" + bornId,
            });
        }

        if (spawned == 0)
        {
            // 不阻断打开：farm_monster 引用的出生点可能整批缺失（配表没导全/id 对不上），
            // 时间轴上已经有逐个 EventSkipped 占位（文案带具体 bornId），在编辑器里能看到缺哪些。
            // 以前这里直接 throw，结果是关卡连打开都打不开，没法在编辑器里排查或继续编辑背景/时长等其它内容。
            Debug.LogWarning("#STG# 配表关打开：关卡 " + levelId + " 的 farm_monster 一个都没能适配出内容"
                + "（出生表缺行或类型未适配），已按空关卡打开，时间轴上的灰色占位标了具体缺失的 bornId。");
        }

        model.timeline.duration = time + StgTableConvertRules.DurationPadding;
        ApplyLevelPresentation(model, levelId, levels);
        return model;
    }

    public static SaveResult SaveToTables(StgLevelEditorModel model, int levelId)
    {
        if (model == null) throw new ArgumentNullException(nameof(model));
        string levelPath = StgLuaDatatableReader.ResolveTablePath(LevelTableFile);
        string bornPath = StgLuaDatatableReader.ResolveTablePath(BornTableFile);
        var borns = BornTable;
        var levels = LevelTable;
        if (!levels.Columns.TryGetValue("farm_monster", out int farmCol))
            return Fail("aps_pve_level_old 没有 farm_monster 列");

        int patched = 0;
        int missing = 0;
        var farmIds = new List<int>();
        foreach (var ev in model.timeline.events)
        {
            if (ev.bornId <= 0) continue;
            var born = ReadBorn(borns, ev.bornId);
            if (born == null)
            {
                // 关卡 farm_monster 里引用了出生表没有的 id（例如 510069）。
                // 不能整单失败，也不能把这个无效 id 再写回去。
                missing++;
                Debug.LogWarning("#STG# 保存跳过：lw_monster_born 没有 id=" + ev.bornId);
                continue;
            }
            farmIds.Add(ev.bornId);

            float offsetX = ev.offsetX;
            if (ev.type == StgTableConvertRules.EventSpawnTrap)
                offsetX = ev.positionX != 0f ? ev.positionX : ev.offsetX;
            float newX = StgTableConvertRules.OffsetXToWorldX(offsetX);
            string newCoord = StgTableConvertRules.FormatCoord(newX, born.Y);
            if (newCoord != born.Coord)
            {
                StgLuaDatatableReader.PatchRowField(bornPath, ev.bornId, borns.Columns["coord"], StgLuaDatatableReader.QuoteLuaString(newCoord));
                patched++;
                born.Coord = newCoord;
            }

            var wave = FindWave(model, ev.bornId);
            if (wave != null && !string.IsNullOrEmpty(wave.monsterWeights) && wave.monsterWeights != born.Monster)
            {
                StgLuaDatatableReader.PatchRowField(bornPath, ev.bornId, borns.Columns["monster"], StgLuaDatatableReader.QuoteLuaString(wave.monsterWeights));
                patched++;
                born.Monster = wave.monsterWeights;
            }
        }

        if (farmIds.Count == 0)
            return Fail("时间轴上没有能写回的出生点（lw_monster_born 里都找不到对应行），拒绝写回空 farm_monster。");

        string farmLiteral = string.Join("|", farmIds);
        StgLuaDatatableReader.PatchRowField(levelPath, levelId, farmCol, StgLuaDatatableReader.QuoteLuaString(farmLiteral));
        WriteLevelPresentation(model, levelId);
        StgLuaDatatableReader.ClearCache();

        return new SaveResult
        {
            Ok = true,
            Message = "已写回关卡 farm_monster（" + farmIds.Count + " 个 born）、" + patched + " 处出生点，以及 duration/秒数/背景层表。"
                + (missing > 0 ? " 跳过 " + missing + " 个出生表里不存在的 id（详见 Console）。" : "")
                + " 小怪/Boss/机关请在各自页签点「保存本表」。",
            FarmMonsterWritten = farmIds.Count,
            BornRowsPatched = patched,
            DiscardedPreviewEdits = false,
        };
    }

    public static SaveResult SaveWaveTable(StgLevelEditorModel model)
    {
        if (model == null) throw new ArgumentNullException(nameof(model));
        string bornPath = StgLuaDatatableReader.ResolveTablePath(BornTableFile);
        var borns = BornTable;
        if (!borns.Columns.ContainsKey("monster"))
            return Fail("lw_monster_born 没有 monster 列");

        int patched = 0;
        int skipped = 0;
        foreach (var wave in model.enemyWaveTemplates)
        {
            if (wave.bornId <= 0)
            {
                skipped++;
                continue;
            }
            var born = ReadBorn(borns, wave.bornId);
            if (born == null)
                return Fail("小怪表写回失败：lw_monster_born 没有 id=" + wave.bornId);
            if (string.IsNullOrEmpty(wave.monsterWeights) || wave.monsterWeights == born.Monster)
                continue;
            StgLuaDatatableReader.PatchRowField(bornPath, wave.bornId, borns.Columns["monster"], StgLuaDatatableReader.QuoteLuaString(wave.monsterWeights));
            patched++;
            born.Monster = wave.monsterWeights;
        }
        StgLuaDatatableReader.ClearCache();
        return new SaveResult
        {
            Ok = true,
            Message = "小怪表已写回 lw_monster_born.monster，" + patched + " 行。" + (skipped > 0 ? " 跳过 " + skipped + " 条没有 bornId 的模板。" : ""),
        };
    }

    public static SaveResult SaveTrapTable(StgLevelEditorModel model)
    {
        if (model == null) throw new ArgumentNullException(nameof(model));
        string bornPath = StgLuaDatatableReader.ResolveTablePath(BornTableFile);
        var borns = BornTable;
        if (!borns.Columns.ContainsKey("para"))
            return Fail("lw_monster_born 没有 para 列");

        int patched = 0;
        int skipped = 0;
        foreach (var trap in model.trapConfigs)
        {
            if (trap.bornId <= 0)
            {
                skipped++;
                continue;
            }
            var born = ReadBorn(borns, trap.bornId);
            if (born == null)
                return Fail("机关表写回失败：lw_monster_born 没有 id=" + trap.bornId);

            if (trap.type == StgTableConvertRules.TrapDigitalGate)
            {
                if ((trap.paraTable ?? "") != born.Para)
                {
                    StgLuaDatatableReader.PatchRowField(bornPath, trap.bornId, borns.Columns["para"], StgLuaDatatableReader.QuoteLuaString(trap.paraTable ?? ""));
                    patched++;
                }
                if (!string.IsNullOrEmpty(trap.paraTableRight) && trap.paraTableRight != born.Para2 && borns.Columns.ContainsKey("para2"))
                {
                    StgLuaDatatableReader.PatchRowField(bornPath, trap.bornId, borns.Columns["para2"], StgLuaDatatableReader.QuoteLuaString(trap.paraTableRight));
                    patched++;
                }
                if (!string.IsNullOrEmpty(trap.effectTableRef))
                {
                    string buff = trap.effectTableRef.Contains("|") ? trap.effectTableRef : trap.effectTableRef + "|10000";
                    if (buff != born.BuffItem && borns.Columns.ContainsKey("buff_item"))
                    {
                        StgLuaDatatableReader.PatchRowField(bornPath, trap.bornId, borns.Columns["buff_item"], StgLuaDatatableReader.QuoteLuaString(buff));
                        patched++;
                    }
                }
            }
            else if (!string.IsNullOrEmpty(trap.paraTable) && trap.paraTable != born.Para)
            {
                StgLuaDatatableReader.PatchRowField(bornPath, trap.bornId, borns.Columns["para"], StgLuaDatatableReader.QuoteLuaString(trap.paraTable));
                patched++;
            }
        }
        StgLuaDatatableReader.ClearCache();
        return new SaveResult
        {
            Ok = true,
            Message = "机关表已写回 lw_monster_born 的 para/para2/buff_item，" + patched + " 处。" + (skipped > 0 ? " 跳过 " + skipped + " 条没有 bornId 的机关。" : ""),
        };
    }

    public static SaveResult SaveBossTable(StgLevelEditorModel model, int levelId)
    {
        if (model == null) throw new ArgumentNullException(nameof(model));
        var levels = LevelTable;
        if (!levels.Columns.TryGetValue("battle_monster", out int col))
            return Fail("aps_pve_level_old 没有 battle_monster 列");
        if (!levels.TryGetRow(levelId, out _))
            return Fail("aps_pve_level_old 没有关卡 id=" + levelId);

        var ids = new List<string>();
        foreach (var boss in model.bossConfigs)
        {
            if (string.IsNullOrEmpty(boss.bossId)) continue;
            ids.Add(boss.bossId);
        }
        string literal = string.Join("|", ids);
        StgLuaDatatableReader.PatchRowField(StgLuaDatatableReader.ResolveTablePath(LevelTableFile), levelId, col, StgLuaDatatableReader.QuoteLuaString(literal));
        StgLuaDatatableReader.ClearCache();
        return new SaveResult
        {
            Ok = true,
            Message = "Boss 表已写回 aps_pve_level_old.battle_monster（" + ids.Count + " 个）。",
        };
    }

    static void ApplyLevelPresentation(StgLevelEditorModel model, int levelId, StgLuaDatatable levels)
    {
        float duration = levels.GetFloat(levelId, "duration");
        if (duration > 0) model.timeline.duration = duration;

        string timesRaw = levels.GetString(levelId, "event_times");
        if (!string.IsNullOrEmpty(timesRaw))
        {
            var times = new List<float>();
            foreach (var token in timesRaw.Split('|'))
            {
                if (float.TryParse(token.Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out float t))
                    times.Add(t);
            }
            int n = Math.Min(times.Count, model.timeline.events.Count);
            for (int i = 0; i < n; i++)
                model.timeline.events[i].time = times[i];
        }

        var backgroundIds = ParseIdList(levels.GetString(levelId, "background_id"));
        if (backgroundIds.Count > 0)
        {
            model.backgroundLayers = LoadBackgroundLayers(backgroundIds);
            return;
        }

        string bg = levels.GetString(levelId, "background_json");
        if (!string.IsNullOrEmpty(bg))
        {
            try
            {
                model.backgroundLayers = StgLevelJsonIO.BackgroundLayersFromJsonString(bg);
            }
            catch (Exception e)
            {
                Debug.LogWarning("#STG# background_json 解析失败 levelId=" + levelId + " " + e.Message);
            }
        }
    }

    static void WriteLevelPresentation(StgLevelEditorModel model, int levelId)
    {
        string path = StgLuaDatatableReader.ResolveTablePath(LevelTableFile);
        int durationCol = StgXlsxDatatable.EnsureColumn(path, "duration", "number");
        int timesCol = StgXlsxDatatable.EnsureColumn(path, "event_times", "string");
        int bgIdCol = StgXlsxDatatable.EnsureColumn(path, "background_id", "string");
        if (LevelTable.Columns.ContainsKey("speed_z"))
            StgLuaDatatableReader.PatchRowField(path, levelId, LevelTable.Columns["speed_z"], StgTableConvertRules.FormatNum(model.speedZ > 0 ? model.speedZ : StgTableConvertRules.DefaultSpeedZ));
        if (LevelTable.Columns.ContainsKey("speed_x"))
            StgLuaDatatableReader.PatchRowField(path, levelId, LevelTable.Columns["speed_x"], StgTableConvertRules.FormatNum(model.speedX > 0 ? model.speedX : StgTableConvertRules.DefaultSpeedX));

        var times = new List<string>();
        foreach (var ev in model.timeline.events)
        {
            if (ev.bornId <= 0) continue;
            times.Add(StgTableConvertRules.FormatNum(ev.time));
        }
        StgLuaDatatableReader.PatchRowField(path, levelId, durationCol, StgTableConvertRules.FormatNum(model.timeline.duration));
        StgLuaDatatableReader.PatchRowField(path, levelId, timesCol, string.Join("|", times));

        var backgroundIds = WriteBackgroundLayers(model.backgroundLayers);
        StgLuaDatatableReader.PatchRowField(path, levelId, bgIdCol, string.Join("|", backgroundIds));
        if (LevelTable.Columns.ContainsKey("background_json"))
            StgLuaDatatableReader.PatchRowField(path, levelId, LevelTable.Columns["background_json"], "");
        StgLuaDatatableReader.ClearCache();
    }

    public struct BackgroundLayerCatalogEntry
    {
        public int RowId;
        public StgBackgroundLayer Layer;
    }

    public static List<BackgroundLayerCatalogEntry> ListAllBackgroundLayers()
    {
        var list = new List<BackgroundLayerCatalogEntry>();
        string path = StgLuaDatatableReader.ResolveTablePath(BackgroundTableFile);
        StgLuaDatatable table;
        try
        {
            table = StgLuaDatatableReader.TryLoad(BackgroundTableFile);
        }
        catch (IOException e)
        {
            throw new IOException("读背景表失败：" + e.Message + "\n" + StgXlsxDatatable.DiagnoseLock(path), e);
        }
        if (table == null)
            throw new FileNotFoundException("找不到背景表 " + path);
        var ids = new List<int>(table.Ids);
        ids.Sort();
        foreach (int id in ids)
        {
            list.Add(new BackgroundLayerCatalogEntry
            {
                RowId = id,
                Layer = DecodeBackgroundLayer(table, id),
            });
        }
        return list;
    }

    static List<StgBackgroundLayer> LoadBackgroundLayers(List<int> ids)
    {
        var list = new List<StgBackgroundLayer>();
        if (ids == null || ids.Count == 0) return list;
        string path = StgLuaDatatableReader.ResolveTablePath(BackgroundTableFile);
        Debug.Log("#STG# LoadBackgroundLayers ids=" + string.Join("|", ids) + " " + StgXlsxDatatable.DiagnoseLock(path));
        StgLuaDatatable table;
        try
        {
            table = StgLuaDatatableReader.TryLoad(BackgroundTableFile);
        }
        catch (IOException e)
        {
            Debug.LogError("#STG# 背景表读取失败，关卡仍会打开但没有背景层。 " + e.Message);
            return list;
        }
        if (table == null) return list;
        foreach (int id in ids)
        {
            if (!table.Rows.ContainsKey(id))
            {
                Debug.LogWarning("#STG# stg_level_backgroup 没有 id=" + id);
                continue;
            }
            list.Add(DecodeBackgroundLayer(table, id));
        }
        return list;
    }

    static List<int> WriteBackgroundLayers(List<StgBackgroundLayer> layers)
    {
        var ids = new List<int>();
        string path = StgLuaDatatableReader.ResolveTablePath(BackgroundTableFile);
        int layerCount = layers != null ? layers.Count : 0;
        Debug.Log("#STG# WriteBackgroundLayers layers=" + layerCount + " " + StgXlsxDatatable.DiagnoseLock(path));
        var existing = StgLuaDatatableReader.TryLoad(BackgroundTableFile);
        var rows = new Dictionary<int, object[]>();
        int maxId = 0;
        if (existing != null)
        {
            foreach (int id in existing.Ids)
            {
                if (id > maxId) maxId = id;
                // existing.Rows[id] 的下标顺序是磁盘表头的实际列顺序，不保证等于 BackgroundColumns
                // 这个固定顺序（历史遗留表头、或 Excel 列被手动移动过都会导致两者不一致）。
                // 之前这里直接 CloneRow(existing.Rows[id], ...) 按位置裸复制，一旦顺序不一致，
                // 复制出来的"其它行"（没被本次 layers 覆盖的行）就会整体错位——
                // 这也是报告里"面板改成 unit，保存后 Excel 还是 parallax"的根因之一：
                // 该层被覆盖是对的，但同一张表里其它行的错位数据会在下次读取时污染显示。
                // 必须按列名重新取值、按 BackgroundColumns 的目标顺序重新摆放。
                rows[id] = RemapRowByColumnName(existing, id);
            }
        }

        if (layers != null)
        {
            foreach (var layer in layers)
            {
                // 没配任何 sprite（贴图带路径全空、散布规则 prefabPath 也全空）的层不落表：
                // 不占 Excel 行，也不进关卡的 background_id 列表。unit 层本来就没有贴图，豁免此判断。
                if (!LayerHasAnySprite(layer))
                {
                    if (layer.tableId > 0) rows.Remove(layer.tableId);
                    layer.tableId = 0;
                    continue;
                }

                int id = layer.tableId;
                if (id <= 0 || !rows.ContainsKey(id))
                    id = ++maxId;
                layer.tableId = id;
                rows[id] = EncodeBackgroundLayer(id, layer);
                ids.Add(id);
            }
        }

        StgLuaDatatableReader.WriteTable(path, BackgroundColumns, rows);
        return ids;
    }

    // unit 层只做排序占位，不要求配贴图；其余层类型必须至少有一张循环贴图，
    // 或至少一条散布规则配了 prefabPath，否则视为"还没配置 sprite"，不写入 Excel。
    static bool LayerHasAnySprite(StgBackgroundLayer l)
    {
        if (l.layerType == "unit" || l.layerType == "player") return true;

        if (l.tileSpritePaths != null)
        {
            foreach (var p in l.tileSpritePaths)
                if (LooksLikeSpritePath(p)) return true;
        }
        if (l.scatterRules != null)
        {
            foreach (var r in l.scatterRules)
                if (LooksLikeSpritePath(r.prefabPath)) return true;
        }
        return false;
    }

    static readonly string[] SpriteExtensions = { ".png", ".jpg", ".jpeg", ".tga", ".psd", ".tif", ".tiff" };

    // 贴图路径（tileSpritePaths / scatterRules.prefabPath）合法性粗校验：必须像一个工程内资源路径
    // （含 '/'，常见图片扩展名结尾）。拦住历史错位数据残留的脏值（比如误写成 "1" 这种数字），
    // 不让它混进 Excel，也不让它混进内存模型去触发真机 LoadSprite 失败。
    static bool LooksLikeSpritePath(string path)
    {
        if (string.IsNullOrEmpty(path)) return false;
        if (path.IndexOf('/') < 0) return false;
        foreach (var ext in SpriteExtensions)
        {
            if (path.EndsWith(ext, StringComparison.OrdinalIgnoreCase)) return true;
        }
        return false;
    }

    static bool IsKnownLayerType(string layerType)
    {
        return layerType == "parallax" || layerType == "unit" || layerType == "player";
    }

    static object[] EncodeBackgroundLayer(int id, StgBackgroundLayer l)
    {
        var paths = new List<string>();
        if (l.tileSpritePaths != null)
        {
            foreach (var p in l.tileSpritePaths)
            {
                if (!string.IsNullOrEmpty(p)) paths.Add(SanitizeCell(p));
            }
        }
        var rules = new List<string>();
        if (l.scatterRules != null)
        {
            foreach (var r in l.scatterRules)
            {
                rules.Add(string.Join("|", new[]
                {
                    SanitizeCell(r.ruleName),
                    SanitizeCell(r.prefabPath),
                    StgTableConvertRules.FormatNum(r.weight),
                    StgTableConvertRules.FormatNum(r.sizeRangeMin),
                    StgTableConvertRules.FormatNum(r.sizeRangeMax),
                    r.allowPartialOffscreen ? "1" : "0",
                }));
            }
        }
        // useTileLoop/enableScatterSpawn 两个开关只在真有内容时才落表：
        // 面板上把开关打开了，但贴图列表/散布规则是空的（刚开开关还没拖贴图、或者贴图都被清空了），
        // 这种"开关开了但没内容"的中间状态不应该写进 Excel——写 1 配一个空列表，真机/预览读到后
        // 会去跑一遍铺带/散布逻辑却什么都生成不出来，等于一个没意义的空壳配置。
        bool useTileLoop = l.useTileLoop && paths.Count > 0;
        bool enableScatterSpawn = l.enableScatterSpawn && rules.Count > 0;

        return new object[]
        {
            id,
            l.layerId ?? "",
            l.layerName ?? "",
            IsKnownLayerType(l.layerType) ? (l.layerType == "player" ? "unit" : l.layerType) : "parallax",
            l.orderInLayer,
            l.speedCoefficient,
            useTileLoop ? 1 : 0,
            useTileLoop ? string.Join("|", paths) : "",
            enableScatterSpawn ? 1 : 0,
            StgTableConvertRules.FormatNum(l.scatterIntervalMin) + "|" + StgTableConvertRules.FormatNum(l.scatterIntervalMax),
            l.scatterMaxActive,
            l.scatterOverlapCheckRadius,
            l.scatterSpawnYOffset,
            enableScatterSpawn ? string.Join(";", rules) : "",
        };
    }

    static StgBackgroundLayer DecodeBackgroundLayer(StgLuaDatatable table, int id)
    {
        var layer = new StgBackgroundLayer
        {
            tableId = id,
            layerId = table.GetString(id, "layerId"),
            layerName = table.GetString(id, "layerName"),
            layerType = table.GetString(id, "layerType"),
            orderInLayer = table.GetInt(id, "orderInLayer"),
            speedCoefficient = table.GetFloat(id, "speedCoefficient", 1f),
            useTileLoop = table.GetInt(id, "useTileLoop") != 0,
            enableScatterSpawn = table.GetInt(id, "enableScatterSpawn") != 0,
            scatterMaxActive = table.GetInt(id, "scatterMaxActive", 6),
            scatterOverlapCheckRadius = table.GetFloat(id, "scatterOverlapCheckRadius", 150f),
            scatterSpawnYOffset = table.GetFloat(id, "scatterSpawnYOffset", 100f),
        };
        if (string.IsNullOrEmpty(layer.layerType) || !IsKnownLayerType(layer.layerType))
            layer.layerType = layer.layerType == "player" ? "unit" : "parallax";
        foreach (var path in table.GetString(id, "tileSpritePaths").Split('|'))
        {
            if (LooksLikeSpritePath(path)) layer.tileSpritePaths.Add(path);
            else if (!string.IsNullOrEmpty(path))
                Debug.LogWarning("#STG# 背景表层 id=" + id + " 的 tileSpritePaths 里有脏值被忽略：\"" + path + "\"（不是合法贴图路径，大概是历史数据错位残留，去编辑器里重新拖一下贴图）");
        }
        string interval = table.GetString(id, "scatterInterval");
        if (!string.IsNullOrEmpty(interval))
        {
            var parts = interval.Split('|');
            if (parts.Length >= 1) float.TryParse(parts[0], NumberStyles.Float, CultureInfo.InvariantCulture, out layer.scatterIntervalMin);
            if (parts.Length >= 2) float.TryParse(parts[1], NumberStyles.Float, CultureInfo.InvariantCulture, out layer.scatterIntervalMax);
        }
        string rulesRaw = table.GetString(id, "scatterRules");
        if (!string.IsNullOrEmpty(rulesRaw))
        {
            foreach (var token in rulesRaw.Split(';'))
            {
                if (string.IsNullOrEmpty(token)) continue;
                var f = token.Split('|');
                var rule = new StgSpawnRule();
                if (f.Length > 0) rule.ruleName = f[0];
                if (f.Length > 1) rule.prefabPath = f[1];
                if (f.Length > 2) float.TryParse(f[2], NumberStyles.Float, CultureInfo.InvariantCulture, out rule.weight);
                if (f.Length > 3) float.TryParse(f[3], NumberStyles.Float, CultureInfo.InvariantCulture, out rule.sizeRangeMin);
                if (f.Length > 4) float.TryParse(f[4], NumberStyles.Float, CultureInfo.InvariantCulture, out rule.sizeRangeMax);
                if (f.Length > 5) rule.allowPartialOffscreen = f[5] != "0";
                layer.scatterRules.Add(rule);
            }
        }
        return layer;
    }

    static string SanitizeCell(string raw)
    {
        if (string.IsNullOrEmpty(raw)) return "";
        return raw.Replace("|", "/").Replace(";", ",");
    }

    static SaveResult Fail(string message)
    {
        return new SaveResult { Ok = false, Message = message };
    }

    static StgWaveTemplate FindWave(StgLevelEditorModel model, int bornId)
    {
        foreach (var w in model.enemyWaveTemplates)
            if (w.bornId == bornId) return w;
        return null;
    }

    static StgTrapConfig FindTrap(StgLevelEditorModel model, int bornId)
    {
        foreach (var t in model.trapConfigs)
            if (t.bornId == bornId) return t;
        return null;
    }

    static BornRow ReadBorn(StgLuaDatatable borns, int bornId)
    {
        if (!borns.TryGetRow(bornId, out _)) return null;
        string coord = borns.GetString(bornId, "coord");
        StgTableConvertRules.ParseCoord(coord, out float x, out float y);
        return new BornRow
        {
            Id = bornId,
            Coord = coord,
            X = x,
            Y = y,
            Type = borns.GetInt(bornId, "type"),
            Para = borns.GetString(bornId, "para"),
            Monster = borns.GetString(bornId, "monster"),
            BuffItem = borns.GetString(bornId, "buff_item"),
            Para2 = borns.GetString(bornId, "para2"),
        };
    }

    static List<int> ParseIdList(string raw)
    {
        var list = new List<int>();
        if (string.IsNullOrEmpty(raw)) return list;
        foreach (var token in raw.Split('|'))
        {
            if (int.TryParse(token.Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out int id) && id > 0)
                list.Add(id);
        }
        return list;
    }

    // 与 Lua StgLevelFromPve.GetMonsterHp 一致：property[50006] * (1 + property[75050])
    static int LookupMonsterHp(int metaId)
    {
        try
        {
            var monsters = StgLuaDatatableReader.Load(MonsterTableFile);
            string prop = monsters.GetString(metaId, "property");
            float hp = StgLuaDatatableReader.ParsePropertyStat(prop, 50006)
                       * (1f + StgLuaDatatableReader.ParsePropertyStat(prop, 75050));
            if (hp > 0) return Mathf.Max(1, Mathf.RoundToInt(hp));
        }
        catch (Exception e)
        {
            Debug.LogWarning("#STG# 读 lw_monster hp 失败 id=" + metaId + " " + e.Message);
        }
        return StgTableConvertRules.DefaultHp;
    }

    // 与 Lua StgLevelFromPve.GetMonsterSpeed 一致：move_speed * born.para2（空按 1）
    static float LookupMonsterSpeed(int metaId, string bornPara2)
    {
        try
        {
            var monsters = StgLuaDatatableReader.Load(MonsterTableFile);
            float speed = monsters.GetFloat(metaId, "move_speed");
            if (!float.TryParse(bornPara2, NumberStyles.Float, CultureInfo.InvariantCulture, out float scale))
                scale = 1f;
            speed *= scale;
            if (speed > 0) return Mathf.Max(80f, speed * 40f);
        }
        catch (Exception e)
        {
            Debug.LogWarning("#STG# 读 lw_monster speed 失败 id=" + metaId + " " + e.Message);
        }
        return StgTableConvertRules.DefaultSpeed;
    }
}
