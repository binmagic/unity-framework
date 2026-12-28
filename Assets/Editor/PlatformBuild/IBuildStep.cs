/**
 * [INPUT]: 依赖 BuildTargetConfig / BuildContext（同目录）
 * [OUTPUT]: 对外提供 IBuildStep 接口：各平台构建/转换/注入步骤的统一契约
 * [POS]: 配置驱动打包的可插拔步骤契约，由 PlatformBuildRunner 按 targetKey 分派；返回空列表表示成功
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
using System.Collections.Generic;

public interface IBuildStep
{
    string Name { get; }
    List<string> Execute(BuildTargetConfig config, BuildContext context);
}
#endif
