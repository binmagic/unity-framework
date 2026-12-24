# Minigame Package Sets

Step 0 用于验证四平台插件冲突的 Package 集合基线。

- `manifest.base.json`：公共依赖，不含任何小游戏平台 SDK。用于未转换 WebGL 基线构建。
- `manifest.wechat.json`：base + `com.qq.weixin.minigame`。
- `manifest.4399.json`：与 base 相同（4399 无 Unity 包依赖，DHMiniSDK 以单文件 JS 注入 `game.js`）。
- 抖音/TapTap 的 manifest 等 TTSDK/BGDT 与 TapTap 插件版本确认后再补，避免写入无效依赖。

## 使用方式（Step 0 spike）

1. 备份 `Packages/manifest.json`。
2. 将目标 manifest 复制为 `Packages/manifest.json`。
3. 删除 `Library` 与 `Packages/packages-lock.json`，重新打开 Unity。
4. 只启用目标平台插件，执行对应构建/转换。
5. 验证完成后恢复原 manifest。

> 不要同时启用 `com.qq.weixin.minigame` 与 TapTap 插件；官方明确不兼容。
