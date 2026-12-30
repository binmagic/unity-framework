/**
 * [INPUT]: 依赖 BuildTargetConfig / BuildContext / IBuildStep / MiniGame4399Builder / MiniGame4399BuildInfo
 * [OUTPUT]: 对外提供 MiniGame4399Step：配置驱动打包中 minigame_4399 档位的执行步骤（WebGL 段）
 * [POS]: 把 MiniGame4399Builder.BuildWebGL 适配为 IBuildStep；4399 的注入/校验段依赖外部转换工具产出的
 *        game.js，单进程 IBuildStep 装不下整条链，故本 Step 只覆盖 WebGL 段并在返回消息里显式标注断点
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
using System.Collections.Generic;
using System.IO;

public sealed class MiniGame4399Step : IBuildStep
{
    public string Name { get { return "MiniGame4399Step"; } }

    public List<string> Execute(BuildTargetConfig config, BuildContext context)
    {
        if (config.targetKey != BuildTargetKey.MiniGame4399)
        {
            return new List<string> { "MiniGame4399Step 只接受 minigame_4399 档位（当前 " + config.targetKey + "）" };
        }

        // outputDir 必须显式配置：归档与产物校验都依赖它，且空值会让相对路径解析回落到工程根
        if (string.IsNullOrEmpty(context.OutputDir))
        {
            return new List<string>
            {
                "minigame_4399.outputDir 为空：WebGL 产物目录未配置（归档守卫会拒绝空目录，请显式填写）"
            };
        }

        string outputDir = Path.GetFullPath(context.OutputDir);

        // 4399 段配置先过一遍：SDK 文件 / gameAppId / appId / requests 四项缺一不可。
        // 这里只做配置层校验，真正的产物校验在注入后由 MiniGame4399Builder.Validate 负责。
        MiniGame4399BuildInfo info = config.ToMiniGame4399BuildInfo();
        info.appVersion = context.AppVersion ?? info.appVersion;
        List<string> configProblems = info.Validate();
        if (configProblems.Count > 0)
        {
            // 4399 当前口径是「只做架构，不拿 SDK 文件」，所以配置必然不完整：
            // 这不算构建失败，但要明确告诉调用方链路停在哪一步，而不是伪装成成功。
            List<string> notReady = new List<string>
            {
                "4399 档位配置未就绪，WebGL 段不执行（按当前口径 4399 只做架构，不拿 SDK 文件 / 不联调）："
            };
            foreach (string p in configProblems) notReady.Add("  - " + p);
            notReady.Add("补齐后重跑；参数来源见 Docs/minigame_progress.md §1.3 与 4399 开放平台后台");
            return notReady;
        }

        string error = MiniGame4399Builder.BuildWebGL(outputDir);
        if (!string.IsNullOrEmpty(error)) return new List<string> { error };

        context.Messages.Add("4399 WebGL 产物目录: " + outputDir);
        // 链路断点显式化：注入/校验需要外部 4399 转换工具先产出含 game.js 的工程，
        // 官方 @4399ywkf/aigame 工具链当前只交付 Godot 模板（README 未提及 Unity），不能替代。
        context.Messages.Add(
            "[断点] 后续「注入 DHMiniSDK 到 game.js」与「产物校验」需先用 4399 转换工具把 WebGL 产物转换为含 game.js 的小游戏工程，" +
            "再执行菜单 Build/渠道工具/4399/2（注入）与 Build/渠道工具/4399/3（校验）。本 Step 不覆盖这两段。");
        return new List<string>();
    }
}
#endif
