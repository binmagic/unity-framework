/**
 * [INPUT]: 依赖 BuildTargetConfig / BuildContext / IBuildStep / TapTapMiniGameBuilder / TapTapBuildInfo
 * [OUTPUT]: 对外提供 TapTapMiniGameStep：配置驱动打包中 taptap_minigame 档位的执行步骤
 * [POS]: 把已验证的 TapTapMiniGameBuilder.Validate/ApplyBuildInfo/Build 适配为 IBuildStep，不改写插件导出内部逻辑
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
#pragma warning disable 0618 // 兼容旧 TapTapBuildInfo 内存 Profile
using System.Collections.Generic;
using UnityEngine;

public sealed class TapTapMiniGameStep : IBuildStep
{
    public string Name { get { return "TapTapMiniGameStep"; } }

    public List<string> Execute(BuildTargetConfig config, BuildContext context)
    {
        if (config.targetKey != BuildTargetKey.TapTapMiniGame)
        {
            return new List<string> { "TapTapMiniGameStep 只接受 taptap_minigame 档位（当前 " + config.targetKey + "）" };
        }

        // 内存 Profile：appId / version / dst 用构建上下文中的覆盖值，避免改动 TapTapBuildInfo.asset
        TapTapBuildInfo info = config.ToTapTapBuildInfo();
        info.appId = context.AppId ?? info.appId;
        info.appVersion = context.AppVersion ?? info.appVersion;
        info.dst = context.OutputDir ?? info.dst;

        List<string> problems = TapTapMiniGameBuilder.Validate(info);
        if (problems.Count > 0) return problems;

        problems = TapTapMiniGameBuilder.ApplyBuildInfo(info);
        if (problems.Count > 0) return problems;

        string dst = TapTapMiniGameBuilder.ResolveDst(info.dst);
        List<string> messages;
        if (!TapTapMiniGameBuilder.Build(dst, info, out messages)) return messages;

        if (messages != null && messages.Count > 0) context.Messages.AddRange(messages);
        context.Messages.Add("TapTap 产物目录: " + dst + " AppID=" + info.appId + " version=" + info.appVersion);
        return new List<string>();
    }
}
#endif
