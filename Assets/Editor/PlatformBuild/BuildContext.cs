/**
 * [INPUT]: 依赖 BuildTargetConfig（同目录）与 System
 * [OUTPUT]: 对外提供 BuildContext：单次构建的运行期上下文（输出目录/覆盖参数/日志/manifest 路径）与 BuildManifest 序列化模型
 * [POS]: 配置驱动打包中 Runner 与 IBuildStep 之间的数据载体；命令行覆盖只改内存副本，不写回配置资产
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
using System;
using System.Collections.Generic;

public sealed class BuildContext
{
    public BuildTargetConfig Config;
    public string OutputDir;
    public string AppId;
    public string AppVersion;
    public string ManifestPath;
    public string StartedAtUtc;
    public List<string> Messages = new List<string>();

    public static BuildContext Create(BuildTargetConfig config, string appId, string version, string outputDir)
    {
        BuildContext ctx = new BuildContext();
        ctx.Config = config;
        ctx.AppId = string.IsNullOrEmpty(appId) ? config.appId : appId;
        ctx.AppVersion = string.IsNullOrEmpty(version) ? config.appVersion : version;
        ctx.OutputDir = string.IsNullOrEmpty(outputDir) ? config.outputDir : outputDir;
        ctx.StartedAtUtc = DateTime.UtcNow.ToString("o");
        return ctx;
    }
}

[Serializable]
public sealed class BuildManifest
{
    public string targetKey;
    public string displayName;
    public string packageSet;
    public string appId;
    public string developerId;
    public string appVersion;
    public string outputDir;
    public string startedAtUtc;
    public string finishedAtUtc;
    public string uploadScript;
    public string stepName;
    public string result;
    /// <summary>构建目标名（WebGL / Android / iOS / StandaloneWindows64 …），用于区分产物形态</summary>
    public string buildTargetName;
    /// <summary>产物形态（MiniGame / APK / IPA / Executable）</summary>
    public string clientForm;
    public string[] artifacts;
    public string[] messages;
}
#endif
