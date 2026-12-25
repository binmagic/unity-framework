/**
 * [INPUT]: 依赖 UnityEngine.JsonUtility 的序列化约束（字段名与 JSON 键一一对应）
 * [OUTPUT]: 对外提供 M0 探针报告的数据模型：SpikeReport / SpikeResult / SpikeWindowDump / SpikeComponentDump
 * [POS]: game-mcp 实施计划 M0 探针的结果载体，供 GameAgentSpikeRunner 写入 Temp/game-agent/spike-report.json
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;

/// <summary>
/// M0 探针总报告。字段名即 JSON 键名，不要随意改名。
/// </summary>
[Serializable]
public class SpikeReport
{
    public string schema = "game-agent-spike/1";
    public string unityVersion;
    public string runtimeVersion;
    public string startedAtUtc;
    public string finishedAtUtc;
    public string verdict;
    public string error;

    public SpikeResult s1_websocket;
    public SpikeResult s2_luaCall;
    public SpikeResult s3_luaRequire;
    public SpikeResult s4_nodePath;
}

/// <summary>
/// 单条探针结果。
/// </summary>
[Serializable]
public class SpikeResult
{
    public string name;
    public bool pass;
    public double elapsedMs;
    public string detail;
    public string[] notes;
    public string error;
    public string rawJson;
}

/// <summary>
/// S4 的窗口快照（由 Lua 侧 DumpWindow 产出，经 rapidjson 编码）。
/// </summary>
[Serializable]
public class SpikeWindowDump
{
    public string windowName;
    public bool found;
    public bool ready;
    public string state;
    public string stateName;
    public string windowNameField;
    public string layer;
    public string rootName;
    public int componentCount;
    public int notDescendant;
    public int findMismatch;
    public int duplicateSiblingNames;
    public SpikeComponentDump[] components;
}

/// <summary>
/// S4 的单个组件条目。
/// </summary>
[Serializable]
public class SpikeComponentDump
{
    public string instanceId;
    public string cls;
    public string name;
    public string path;
    public bool descendant;
    public bool findMatches;
    public bool activeSelf;
    public int sameNameSiblings;
    public string compareMethod;
}
