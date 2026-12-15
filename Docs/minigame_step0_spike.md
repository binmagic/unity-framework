# Minigame Step 0：基线冻结与三端 Spike

> 对应技术设计：[minigame_technical_design.md](./minigame_technical_design.md) Step 0
> 对应总计划：[minigame_plan.md](./minigame_plan.md)
> 状态：进行中
> 日期：2026-12-15
> 分支：`feature/minigame-step0`

---

## 0. 目的

Step 0 不写运行时功能，只回答四个问题：

1. 当前 Unity 2022.3.62f3c1 工程能否稳定构建未转换的 WebGL 基线包？
2. 微信 / 抖音 / TapTap 三套工具链能否各自独立装进工程并打出最小包？
3. TapTap 与 wx/minihost 的插件冲突如何隔离？
4. 抖音 TTSDK 新包体格式在当前工程上是否可用？

**Step 0 的产物不是功能，是三份事实：环境报告、构建报告、三端产物记录。**

---

## 1. 当前环境基线

以下为 2026-12-15 初始盘点，实际结果以 `Docs/minigame_step0_report.md` 为准。

| 项目 | 当前值 | 结论 |
|---|---|---|
| Unity | 2022.3.62f3c1 | 已安装 |
| WebGL Support | 已安装 | 可构建 WebGL |
| 微信 SDK | `com.qq.weixin.minigame` 已安装 | 可做微信转换 |
| 抖音 TTSDK/BGDT | 未安装 | 待人工安装 |
| TapTap 插件 | 未安装 | 待人工安装 |
| WebGL 模板 | `APPLICATION:Default` | 未切微信官方模板 |
| 构建场景 | 已加入 `Assets/launcher.unity` | 可构建；基线构建仍被代码阻塞 |
| MiniGameConfig | 工程内未找到 | 微信转换配置未落地 |
| 当前分支 | `feature/minigame-step0` | 从 `minigame` 切出 |

> 首次基线构建结果见 [minigame_step0_findings.md](./minigame_step0_findings.md)：微信包原始 WebGL 构建卡在 `WebGLInput`，移除微信包后的 base 构建卡在 `XLuaGen` 过期包装与 `UnityPing` 的 `System.Net`。

---

## 2. 自动化工具

### 2.1 菜单

Unity 菜单：

- `MiniGame/Step 0/Generate Environment Report`
- `MiniGame/Step 0/Prepare Launcher Build Scene`
- `MiniGame/Step 0/Build WebGL Baseline`
- `MiniGame/Step 0/Run All`

### 2.2 批处理

```bash
/Applications/Unity/Hub/Editor/2022.3.62f3c1/Unity.app/Contents/MacOS/Unity \
  -batchmode -quit \
  -projectPath /Users/bianxueming/Unity/unity-framework \
  -executeMethod MiniGame.Step0.Step0Diagnostics.RunAll \
  -logFile /tmp/minigame-step0.log
```

### 2.3 输出

- `Docs/minigame_step0_report.md`：环境、包集合、冲突检查、阻塞点扫描、原生插件清单。
- `Docs/minigame_step0_build.md`：未转换 WebGL 基线构建结果、大小、错误。
- `Temp/MiniGameStep0/webgl/`：基线产物（不提交）。

---

## 3. 微信 Spike Checklist

### 3.1 包集合

- [ ] 只保留 `com.qq.weixin.minigame`。
- [ ] 卸载/隔离 TapTap、抖音、minihost 插件。
- [ ] 确认 `Packages/manifest.json` 无冲突包。

### 3.2 构建设置

- [ ] BuildTarget = WebGL。
- [ ] define 加入 `WECHAT_MINIGAME;MINIGAME;MOCK_BACKEND`。
- [ ] WebGL 模板切到 WX SDK 自带 `WXTemplate2022`（当前为 Default）。
- [ ] 只勾选 Loading 场景（`Assets/launcher.unity`）。
- [ ] 首次转换前在 MP 后台开通“能力地图 → 生产提效包 → 快适配”。

### 3.3 转换

- [ ] 菜单 `微信小游戏 → 转换小游戏`。
- [ ] 填 AppID（勿用测试 AppID）。
- [ ] 首包加载方式先用“小游戏包内”（总上限 20MB）。
- [ ] 导出路径：`Temp/MiniGameStep0/wechat`。
- [ ] 记录产物：`minigame/`、`webgl/`、首包资源、总大小。

### 3.4 运行

- [ ] 微信开发者工具稳定版（非小游戏版）导入 `minigame/`。
- [ ] 真机预览扫码（不要用真机调试）。
- [ ] 记录 `WX.InitSDK` 回调结果。
- [ ] 记录 `WX.Login` 是否返回 code；只记录 code 长度，不记录内容。
- [ ] 记录启动耗时、包体大小、报错。

### 3.5 验收

- [ ] 最小场景能启动。
- [ ] `WX.InitSDK` 成功。
- [ ] `WX.Login` 返回 code。
- [ ] 无未处理异常。

---

## 4. 抖音 Spike Checklist

### 4.1 包集合

- [ ] 只保留抖音工具链（BGDT + TTSDK 6.6.3+）。
- [ ] 卸载/隔离微信、TapTap、minihost 插件。
- [ ] 创建抖音小游戏时选择“Unity 引擎”。

### 4.2 构建设置

- [ ] BuildTarget = WebGL。
- [ ] define 加入 `DOUYIN_MINIGAME;MINIGAME;MOCK_BACKEND`。
- [ ] 只勾选 Loading 场景（`Assets/launcher.unity`）。
- [ ] 抖音开发者工具 4.4.3+。
- [ ] IDE 调试基础库 3.77.0.0+。
- [ ] 调试客户端 35.0.0+。

### 4.3 构建

- [ ] `ByteGame → TTSDKTools → Build Tool`。
- [ ] **取消勾选“采用旧格式打包”**。
- [ ] 开启压缩。
- [ ] 生成新格式目录（`game.json`、`project.config.json` 与产物同目录）。
- [ ] 记录产物结构、wasm/data 大小、总大小。
- [ ] 确认不是旧 zip。

### 4.4 运行

- [ ] 抖音开发者工具导入新格式目录。
- [ ] 真机/模拟器运行。
- [ ] 记录 TTSDK 初始化结果。
- [ ] 记录 `tt.login` 是否返回 code；只记录 code 长度。
- [ ] 记录低版本抖音（<35.0.0）兜底页行为。

### 4.5 验收

- [ ] 新格式目录能启动。
- [ ] TTSDK 初始化成功。
- [ ] 登录返回 code。
- [ ] 低版本兜底符合预期。

---

## 5. TapTap Spike Checklist

### 5.1 包集合

- [ ] 卸载 `com.qq.weixin.minigame`。
- [ ] 卸载 minihost。
- [ ] 安装 TapTap 小游戏插件：
      `https://github.com/taptap/minigame-sdk-unity.git`
- [ ] 确认菜单出现 `TapTap 小游戏`。
- [ ] 记录插件版本（2.0.6/2.0.5 不支持；2.0.7+ 支持 Git URL）。

### 5.2 构建设置

- [ ] BuildTarget = WebGL。
- [ ] define 加入 `TAPTAP_MINIGAME;MINIGAME;MOCK_BACKEND`。
- [ ] 只勾选 Loading 场景（`Assets/launcher.unity`）。

### 5.3 构建

- [ ] `TapTap 小游戏 → 构建`。
- [ ] 生成 `game.zip` 与 `game_wasm_split.zip`。
- [ ] 记录 ZIP 根目录、`game.js`、`game.json`、资源路径。
- [ ] 记录压缩后包体大小、`wasm.br` 大小。

### 5.4 运行

- [ ] `TapTap 小游戏 → Tools → Dev Test Tools` 启动本地服务器/二维码。
- [ ] Tap 客户端扫码运行。
- [ ] 记录 `Tap.Login` 是否返回 code；只记录 code 长度。
- [ ] 记录 `Tap.CheckSession` 行为。
- [ ] 记录 Dev Test Tools 网络/下载测试结果。

### 5.5 验收

- [ ] `game.zip` 能启动。
- [ ] TapTap SDK 初始化成功。
- [ ] 登录返回 code。
- [ ] 产物不含 wx SDK/minihost。

---

## 6. 三端产物记录模板

每端填一张：

| 字段 | 微信 | 抖音 | TapTap |
|---|---|---|---|
| 产物路径 | | | |
| 产物形态 | 小游戏工程 | 新格式目录 | game.zip / game_wasm_split.zip |
| 总大小 | | | |
| wasm 大小 | | | |
| 首包/分包 | | | |
| SDK 初始化 API | | | |
| 登录 API | | | |
| 登录 code 长度 | | | |
| 启动耗时 | | | |
| 阻塞/报错 | | | |

---

## 7. Step 0 退出门槛

- [ ] `Docs/minigame_step0_report.md` 生成，冲突检查无 FAIL。
- [ ] `Docs/minigame_step0_build.md` 生成，WebGL 基线构建成功。
- [ ] 微信最小包可启动、可登录探测。
- [ ] 抖音新格式最小包可启动、可登录探测。
- [ ] TapTap `game.zip` 可启动、可登录探测。
- [ ] 记录三端产物结构与大小。
- [ ] 确认三端 Package 集合隔离方案可执行。

---

## 8. 已知风险

| 风险 | 影响 | 处理 |
|---|---|---|
| 当前构建场景为空 | WebGL 无法构建 | 已提供 `PrepareLauncherScene` |
| WebGL 模板为 Default | 微信转换未用官方模板 | Step 0 微信侧手动切换 |
| 微信 SDK 已装、TapTap 未装 | 无法同时验证 | 分 Package 集合/分 workspace |
| 工程有线程/文件 IO | WebGL 运行时报错 | Step 0 只扫描，Step 8 处理 |
| 抖音 TTSDK 版本未知 | 新格式可能不兼容 | 安装 6.6.3+ 后实测 |
| TapTap 插件版本未知 | 可能不支持 Unity 2022.3 | 记录插件版本，必要时换团结引擎 |
| 自定义 XLua C 扩展源码缺失 | WebGL 链接报 undefined symbol | 从母工程/原 xLua 构建工程补入 `WebGLPlugins/` |

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
