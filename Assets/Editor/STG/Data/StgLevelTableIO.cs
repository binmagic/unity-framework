using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using UnityEngine;

// 配表 ↔ StgLevelEditorModel。与 StgLevelJsonIO 并列。
// Load 规则抄 StgLevelFromPve.lua；Save 只写现有列。
public static class StgLevelTableIO
{
    const string LevelTableFile = "aps_pve_level_old.lua";
    const string BornTableFile = "lw_monster_born.lua";
    const string MonsterTableFile = "barrel_monster.lua";
    const string MonsterBaseTableFile = "barrel_monster_base.lua";
    const string OverrideTableFile = "stg_level_override.lua";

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
                float speed = LookupMonsterSpeed(metaId);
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
            throw new InvalidDataException("关卡 " + levelId + " 适配后没有任何可刷内容");

        model.timeline.duration = time + StgTableConvertRules.DurationPadding;
        ApplyOverride(model, levelId);
        return model;
    }

    public static SaveResult SaveToTables(StgLevelEditorModel model, int levelId)
    {
        if (model == null) throw new ArgumentNullException(nameof(model));
        var farmIds = new List<int>();
        foreach (var ev in model.timeline.events)
        {
            if (ev.bornId <= 0) continue;
            farmIds.Add(ev.bornId);
        }
        if (farmIds.Count == 0)
            return Fail("时间轴上没有 bornId，拒绝写回空 farm_monster。");

        string levelPath = Path.Combine(StgLuaDatatableReader.DatatableDir, LevelTableFile);
        string bornPath = Path.Combine(StgLuaDatatableReader.DatatableDir, BornTableFile);
        var borns = BornTable;
        var levels = LevelTable;
        if (!levels.Columns.TryGetValue("farm_monster", out int farmCol))
            return Fail("aps_pve_level_old 没有 farm_monster 列");

        string bornText = File.ReadAllText(bornPath, Encoding.UTF8);
        int patched = 0;

        foreach (var ev in model.timeline.events)
        {
            if (ev.bornId <= 0) continue;
            var born = ReadBorn(borns, ev.bornId);
            if (born == null)
                return Fail("写回失败：lw_monster_born 没有 id=" + ev.bornId);

            float offsetX = ev.offsetX;
            if (ev.type == StgTableConvertRules.EventSpawnTrap)
                offsetX = ev.positionX != 0f ? ev.positionX : ev.offsetX;
            float newX = StgTableConvertRules.OffsetXToWorldX(offsetX);
            string newCoord = StgTableConvertRules.FormatCoord(newX, born.Y);
            if (newCoord != born.Coord)
            {
                bornText = PatchBorn(bornText, ev.bornId, borns, "coord", newCoord, ref patched);
                born.Coord = newCoord;
            }

            var wave = FindWave(model, ev.bornId);
            if (wave != null && !string.IsNullOrEmpty(wave.monsterWeights) && wave.monsterWeights != born.Monster)
            {
                bornText = PatchBorn(bornText, ev.bornId, borns, "monster", wave.monsterWeights, ref patched);
                born.Monster = wave.monsterWeights;
            }

            var trap = FindTrap(model, ev.bornId);
            if (trap != null)
            {
                if (trap.type == StgTableConvertRules.TrapDigitalGate)
                {
                    if ((trap.paraTable ?? "") != born.Para)
                    {
                        bornText = PatchBorn(bornText, ev.bornId, borns, "para", trap.paraTable ?? "", ref patched);
                        born.Para = trap.paraTable ?? "";
                    }
                    if (!string.IsNullOrEmpty(trap.paraTableRight) && trap.paraTableRight != born.Para2 && borns.Columns.ContainsKey("para2"))
                        bornText = PatchBorn(bornText, ev.bornId, borns, "para2", trap.paraTableRight, ref patched);
                    if (!string.IsNullOrEmpty(trap.effectTableRef))
                    {
                        string buff = trap.effectTableRef.Contains("|")
                            ? trap.effectTableRef
                            : trap.effectTableRef + "|10000";
                        if (buff != born.BuffItem)
                            bornText = PatchBorn(bornText, ev.bornId, borns, "buff_item", buff, ref patched);
                    }
                }
                else if (trap.type == StgTableConvertRules.TrapDestructible)
                {
                    if (!string.IsNullOrEmpty(trap.paraTable) && trap.paraTable != born.Para)
                        bornText = PatchBorn(bornText, ev.bornId, borns, "para", trap.paraTable, ref patched);
                }
            }
        }

        File.WriteAllText(bornPath, bornText, new UTF8Encoding(false));

        string farmLiteral = string.Join("|", farmIds);
        string levelText = File.ReadAllText(levelPath, Encoding.UTF8);
        string patchedLevel = StgLuaDatatableReader.PatchRowFieldInText(levelText, levelId, farmCol, StgLuaDatatableReader.QuoteLuaString(farmLiteral));
        if (patchedLevel == null)
            return Fail("写回 farm_monster 失败：找不到关卡行 " + levelId);
        File.WriteAllText(levelPath, patchedLevel, new UTF8Encoding(false));
        WriteOverride(model, levelId);
        StgLuaDatatableReader.ClearCache();

        return new SaveResult
        {
            Ok = true,
            Message = "已写回 farm_monster（" + farmIds.Count + " 个 born）、" + patched + " 处 born 字段，以及覆盖表 duration/秒数/滚屏/背景。",
            FarmMonsterWritten = farmIds.Count,
            BornRowsPatched = patched,
            DiscardedPreviewEdits = false,
        };
    }

    static void ApplyOverride(StgLevelEditorModel model, int levelId)
    {
        string path = Path.Combine(StgLuaDatatableReader.DatatableDir, OverrideTableFile);
        if (!File.Exists(path)) return;
        var table = StgLuaDatatableReader.TryLoad(OverrideTableFile);
        if (table == null || !table.TryGetRow(levelId, out _)) return;

        float duration = table.GetFloat(levelId, "duration");
        if (duration > 0) model.timeline.duration = duration;

        int speedZ = table.GetInt(levelId, "speed_z");
        int speedX = table.GetInt(levelId, "speed_x");
        if (speedZ > 0) model.speedZ = speedZ;
        if (speedX > 0) model.speedX = speedX;
        model.basicScroll.baseSpeed = StgTableConvertRules.SpeedZToScroll(model.speedZ);
        model.basicScroll.speedMultiplier = 1f;
        model.basicScroll.rampUpTime = 0f;
        model.basicScroll.rampUpTargetSpeed = model.basicScroll.baseSpeed;

        string timesRaw = table.GetString(levelId, "event_times");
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

        string bg = table.GetString(levelId, "background_json");
        if (!string.IsNullOrEmpty(bg))
        {
            try
            {
                model.backgroundLayers = StgLevelJsonIO.BackgroundLayersFromJsonString(bg);
            }
            catch (Exception e)
            {
                Debug.LogWarning("#STG# 覆盖表 background_json 解析失败 levelId=" + levelId + " " + e.Message);
            }
        }
    }

    static void WriteOverride(StgLevelEditorModel model, int levelId)
    {
        string path = Path.Combine(StgLuaDatatableReader.DatatableDir, OverrideTableFile);
        var columns = new Dictionary<string, int>
        {
            { "id", 1 },
            { "duration", 2 },
            { "speed_z", 3 },
            { "speed_x", 4 },
            { "event_times", 5 },
            { "background_json", 6 },
        };
        var rows = new Dictionary<int, object[]>();
        if (File.Exists(path))
        {
            var existing = StgLuaDatatableReader.TryLoad(OverrideTableFile);
            if (existing != null)
            {
                foreach (int id in existing.Ids)
                {
                    rows[id] = new object[]
                    {
                        id,
                        existing.GetFloat(id, "duration"),
                        existing.GetInt(id, "speed_z"),
                        existing.GetInt(id, "speed_x"),
                        existing.GetString(id, "event_times"),
                        existing.GetString(id, "background_json"),
                    };
                }
            }
        }

        var times = new List<string>();
        foreach (var ev in model.timeline.events)
        {
            if (ev.bornId <= 0) continue;
            times.Add(StgTableConvertRules.FormatNum(ev.time));
        }
        float speedZ = model.speedZ > 0 ? model.speedZ : StgTableConvertRules.ScrollToSpeedZ(model.basicScroll.baseSpeed);
        rows[levelId] = new object[]
        {
            levelId,
            model.timeline.duration,
            speedZ,
            model.speedX > 0 ? model.speedX : StgTableConvertRules.DefaultSpeedX,
            string.Join("|", times),
            StgLevelJsonIO.BackgroundLayersToJsonString(model.backgroundLayers),
        };
        StgLuaDatatableReader.WriteTable(path, columns, rows);
    }

    static string PatchBorn(string text, int bornId, StgLuaDatatable borns, string column, string rawValue, ref int patched)
    {
        if (!borns.Columns.TryGetValue(column, out int col))
            throw new InvalidDataException("lw_monster_born 没有列 " + column);
        string next = StgLuaDatatableReader.PatchRowFieldInText(text, bornId, col, StgLuaDatatableReader.QuoteLuaString(rawValue));
        if (next == null)
            throw new InvalidDataException("写回失败：找不到 born 行 " + bornId + " 列 " + column);
        patched++;
        return next;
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

    static int LookupMonsterHp(int metaId)
    {
        try
        {
            var monsters = StgLuaDatatableReader.Load(MonsterTableFile);
            string prop = monsters.GetString(metaId, "property");
            int hp = StgLuaDatatableReader.ParseHpFromPropertyLiteral(prop);
            if (hp > 0) return hp;
        }
        catch (Exception e)
        {
            Debug.LogWarning("#STG# 读 barrel_monster hp 失败 id=" + metaId + " " + e.Message);
        }
        return StgTableConvertRules.DefaultHp;
    }

    static float LookupMonsterSpeed(int metaId)
    {
        try
        {
            var monsters = StgLuaDatatableReader.Load(MonsterTableFile);
            int baseId = monsters.GetInt(metaId, "baseId", metaId);
            var bases = StgLuaDatatableReader.Load(MonsterBaseTableFile);
            int speed = bases.GetInt(baseId, "move_speed");
            if (speed > 0) return Mathf.Max(80f, speed * 40f);
        }
        catch (Exception e)
        {
            Debug.LogWarning("#STG# 读 barrel_monster_base speed 失败 id=" + metaId + " " + e.Message);
        }
        return StgTableConvertRules.DefaultSpeed;
    }
}
