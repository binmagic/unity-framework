# MiniGameStep0/
> L2 | 父级: ../../CLAUDE.md

Step 0 基线诊断模块。只服务三平台小游戏 spike：记录 Unity/包集合/WebGL 配置，扫描 WebGL 阻塞点，准备 launcher 构建场景，构建未转换的 WebGL 基线包。不包含平台 Runtime、登录、Bridge 等运行时实现。

## 成员清单

- **Step0Diagnostics.cs**: 静态编辑器工具，菜单 `MiniGame/Step 0/*` 与批处理入口 `RunAll`；生成 `Docs/minigame_step0_report.md` 和 `Docs/minigame_step0_build.md`。只读扫描 `Assets/`，唯一写入是 `EditorBuildSettings.scenes` 与 Docs 报告。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
