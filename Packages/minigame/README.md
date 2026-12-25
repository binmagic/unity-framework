# Minigame Package Sets

四平台（微信 / 抖音 / TapTap / 4399）构建隔离用的 Package 集合基线。

| 集合 | 文件 | 内容 | 说明 |
|---|---|---|---|
| `base` | `manifest.base.json` | 公共依赖 | 未转换 WebGL 基线 |
| `wechat` | `manifest.wechat.json` | base + `com.qq.weixin.minigame` | 微信小游戏 |
| `douyin` | `manifest.douyin.json` | base | BGDT/TTSDK 通过 `.unitypackage` 导入 `Assets/`，不走 UPM，所以集合与 base 相同 |
| `taptap` | `manifest.taptap.json` | base + `com.taptap.minigame`（`#2.0.22`） | 与 wx SDK / minihost 互斥 |
| `4399` | `manifest.4399.json` | base | 无 Unity 包，DHMiniSDK 以单文件 JS 注入 `game.js` |

硬约束：

- `com.qq.weixin.minigame` 与 `com.taptap.minigame` **不能共存**（TapTap 官方要求卸载 wx SDK / minihost SDK）。
- 一次构建只装一个平台的插件集合；4399 只能用 base 形态。

## 切换方式 A：命令行（换插件时推荐，需关闭 Unity）

```bash
./Packages/minigame/switch_package_set.sh taptap          # 切到 TapTap 集合
./Packages/minigame/switch_package_set.sh 4399 --clean    # 切到 4399 集合并删 Library 强制重解析
```

脚本行为：校验目标合法性 → 检查 Unity 未运行 → 复制 `manifest.<set>.json` 为 `Packages/manifest.json` → 删 `Packages/packages-lock.json` →（`--clean`）删 `Library/`。

## 切换方式 B：编辑器菜单

`Build > Package Set > Switch To > <Base / WeChat / Douyin / TapTap / 4399>`

只改 `Packages/manifest.json` 并删 `packages-lock.json`，**需要重启 Unity** 让包重新解析；换插件时仍建议手动删 `Library/`。
配套 `Build > Package Set > Validate Current Set` 会一次性列出当前集合对五个目标是否可用。

## 编辑器侧校验

`Assets/Editor/PlatformBuild/PackageSetValidator.cs`：

- `ValidateFor("wechat" | "douyin" | "taptap" | "4399" | "base")` 返回问题列表（空=通过）。
- `DetectCurrent()` 从当前 `manifest.json` 推断集合（base 与 4399 同形，归为 base）。
- 已接入 `MiniGame4399Builder.BuildWebGL`：不是 4399/base 集合时直接失败。

## 注意

- **spine 已锁提交**：`com.esotericsoftware.spine.*` 从 `#4.3` 固定为 `#ce7b5d96fddccf09add094894fed235fb3e8ab97`。原因：脚本会删 `packages-lock.json`，`#分支` 依赖每次都会漂移；2026-12-25 实测漂到 4.3.128 后 `SkeletonAnimation.UsedExternalDeltaTime` 被条件编译包住，`Spine_Unity_SkeletonAnimationWrap.cs:414` 报 CS1061。升级 spine 需重新生成 XLua wrap 后再解绑。

- 切集合后首次打开 Unity 会重新解析包（已删 lock），耗时较长。
- 抖音的 TTSDK/BGDT 实际装在 `Assets/` 下（版本 6.6.3+），不体现在 manifest；切走抖音集合时要手动卸载其导入目录。
- **TapTap 配置入库策略（D3）**：`Assets/TapTapMiniGame/Editor/MiniGameConfig.asset` 入库（配置版本化，AppID 不算 secret）；插件首次 `TapTapUtil.Init()` 自动拷贝的 `Assets/TapTapMiniGame/Runtime/minigame-default/images/`（含 `background.png`）在 `.gitignore` 中忽略。
