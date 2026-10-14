using System;
using System.Globalization;

// 表 → 编辑器 / 真机共用规则。必须与 Lua StgLevelFromPve.lua 保持一致。
// 改间隔或中线/半宽时，Lua 与本文件一起改。
public static class StgTableConvertRules
{
    public const float MapCenterX = 36f;
    public const float MapHalfW = 10f;
    public const float SpawnInterval = 3f;
    public const float FirstEventTime = 1f;
    public const float DurationPadding = 5f;
    public const float DefaultScrollSpeed = 300f;
    public const float DefaultSpeedZ = 2f;
    public const float DefaultSpeedX = 20f;
    public const float SpeedZToBaseSpeed = 150f; // LastZ speed_z → STG basicScroll.baseSpeed
    public const float PreviewSpawnTopY = 6f; // StgPreviewRuntime.ScreenTopY
    public const int HpStatId = 50006;
    public const int DefaultHp = 100;
    public const float DefaultSpeed = 200f;

    public const int BornSingleMonster = 1;
    public const int BornBirthArea = 2;
    public const int BornBirthPoint = 3;
    public const int BornBirthRound = 6;
    public const int BornBucket = 100;
    public const int BornArcheryTarget = 101;
    public const int BornTargetBuffGate = 102;
    public const int BornUpgradeableGate = 103;
    public const int BornRollerGate = 104;
    public const int BornBucketPercent = 105;
    public const int BornUpgradeableGate2 = 106;
    public const int BornUpgradeableDuetGate = 112;

    public const string EventSpawnWave = "spawn_enemy_wave";
    public const string EventSpawnTrap = "spawn_trap";
    public const string EventSkipped = "skipped_born";

    public const string TrapDestructible = "destructible";
    public const string TrapDigitalGate = "digital_gate";
    public const string GateStep = "gate_step";
    public const string GateCounter = "gate_counter";
    public const string GateDuet = "gate_duet";

    public enum BornKind
    {
        Monster,
        Gate,
        Bucket,
        Pickup,
        TriggerLine,
        Unknown,
    }

    public static BornKind KindOf(int bornType)
    {
        switch (bornType)
        {
            case BornSingleMonster:
            case BornArcheryTarget:
                return BornKind.Monster;
            case BornBirthArea:
            case BornBirthPoint:
            case BornBirthRound:
                return BornKind.TriggerLine;
            case BornBucket:
            case BornBucketPercent:
                return BornKind.Bucket;
            case BornTargetBuffGate:
            case BornUpgradeableGate:
            case BornRollerGate:
            case BornUpgradeableGate2:
            case BornUpgradeableDuetGate:
                return BornKind.Gate;
            default:
                return BornKind.Unknown;
        }
    }

    // 与 StgLevelFromPve 一致：type 1 和 type 3 都当单点刷怪，否则主线大量 type=3 会空关
    public static bool TreatAsMonster(int bornType, BornKind kind)
    {
        return kind == BornKind.Monster
            || bornType == BornBirthPoint
            || bornType == BornSingleMonster;
    }

    // type 2/6 不占 3 秒间隔，时间轴灰色占位
    public static bool IsSkippedTriggerLine(int bornType)
    {
        return bornType == BornBirthArea || bornType == BornBirthRound;
    }

    public static float ClampOffsetX(float worldX)
    {
        float x = (worldX - MapCenterX) / MapHalfW;
        if (x < -1f) return -1f;
        if (x > 1f) return 1f;
        return x;
    }

    public static float OffsetXToWorldX(float offsetX)
    {
        float clamped = offsetX;
        if (clamped < -1f) clamped = -1f;
        if (clamped > 1f) clamped = 1f;
        return MapCenterX + clamped * MapHalfW;
    }

    public static string GateTypeOf(int bornType)
    {
        if (bornType == BornUpgradeableGate2) return GateCounter;
        if (bornType == BornUpgradeableDuetGate) return GateDuet;
        return GateStep;
    }

    public static string FormatCoord(float x, float y)
    {
        return FormatNum(x) + "," + FormatNum(y);
    }

    public static float SpeedZToScroll(float speedZ)
    {
        if (speedZ <= 0f) speedZ = DefaultSpeedZ;
        return speedZ * SpeedZToBaseSpeed;
    }

    public static float ScrollToSpeedZ(float baseSpeed)
    {
        if (baseSpeed <= 0f) return DefaultSpeedZ;
        float z = baseSpeed / SpeedZToBaseSpeed;
        if (Math.Abs(z - Math.Round(z)) < 0.05f)
            return (float)Math.Round(z);
        return z;
    }

    public static string FormatNum(float v)
    {
        if (Math.Abs(v - Math.Round(v)) < 0.0001f)
            return ((int)Math.Round(v)).ToString(CultureInfo.InvariantCulture);
        return v.ToString("0.###", CultureInfo.InvariantCulture);
    }

    public static void ParseCoord(string raw, out float x, out float y)
    {
        x = 0f;
        y = 0f;
        if (string.IsNullOrEmpty(raw)) return;
        int comma = raw.IndexOf(',');
        if (comma < 0)
        {
            float.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out x);
            return;
        }
        float.TryParse(raw.Substring(0, comma), NumberStyles.Float, CultureInfo.InvariantCulture, out x);
        float.TryParse(raw.Substring(comma + 1), NumberStyles.Float, CultureInfo.InvariantCulture, out y);
    }

    public static int PeekFirstWeightId(string weights)
    {
        if (string.IsNullOrEmpty(weights)) return 0;
        int bar = weights.IndexOf('|');
        string idPart = bar >= 0 ? weights.Substring(0, bar) : weights;
        int comma = idPart.IndexOf(',');
        if (comma >= 0) idPart = idPart.Substring(0, comma);
        int.TryParse(idPart.Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out int id);
        return id;
    }

    public static int PeekFirstParaNumber(string para)
    {
        if (string.IsNullOrEmpty(para)) return 0;
        int cut = para.IndexOfAny(new[] { '|', ';' });
        string head = cut >= 0 ? para.Substring(0, cut) : para;
        int.TryParse(head.Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out int n);
        return n;
    }
}
