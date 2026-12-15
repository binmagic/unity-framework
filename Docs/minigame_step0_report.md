# Minigame Step 0 环境诊断报告

> 生成时间：2026-12-15 20:48:38
> 工程：`/Users/bianxueming/Unity/unity-framework`

## 1. 结论摘要

| 项目 | 结果 |
|---|---|
| Unity 版本 | 2022.3.62f3c1 |
| 当前构建目标 | StandaloneOSX |
| WebGL 模板 | `APPLICATION:Default` |
| WebGL 内存 | `16` MB |
| WebGL 压缩格式 | `1` |
| WebGL define | `DOTWEEN;DOTWEEN_UITOOLKIT;DOTWEEN_DEAUDIO;DOTWEEN_DEUNITYEXTENDED;DOTWEEN_TK2D;DOTWEEN_TEXTMESHPRO;DOTWEEN_EPO;DOTWEEN_PRO;ODIN_INSPECTOR;ODIN_INSPECTOR_3;ODIN_INSPECTOR_3_1;ODIN_INSPECTOR_3_2;ODIN_INSPECTOR_3_3` |
| 构建场景数 | 1 |
| 微信 SDK | 已安装 |
| 抖音 TTSDK/BGDT | 未安装 |
| TapTap 插件 | 未安装 |

## 2. 平台 SDK 与包集合

| 包名 | 版本 | 来源 |
|---|---|---|
| `com.qq.weixin.minigame` | `0.1.1` | `Git` |

## 3. 包集合冲突检查

- **PASS**：微信 SDK 与 TapTap 插件同时存在
  - TapTap 官方明确不能与 wx SDK 共存；构建必须做 Package 集合隔离。
- **PASS**：微信 SDK 与 minihost 同时存在
  - TapTap 官方明确不能与 minihost 共存；构建必须卸载。
- **PASS**：抖音 TTSDK/BGDT 与微信 SDK 同时存在
  - 三端 WebGL 后处理器不应同时启用；需要按目标切换 Package 集合。

## 4. 构建场景

- `Assets/launcher.unity` enabled=True

## 5. WebGL 阻塞点扫描

扫描范围：`Assets/` 下 `.cs` 与 `.lua` 文件；命中只代表“需要 audit”，不代表一定阻断。

| 模式 | 命中文件数 | 命中次数 | 说明 | 示例文件 |
|---|---:|---:|---|---|
| `new Thread` | 7 | 9 | 后台线程；WebGL 不支持 System.Threading | `Assets/Main/Scripts/Common/Log/PostEventLog.cs`<br>`Assets/Main/Scripts/Common/Other/QueuedThread.cs`<br>`Assets/Main/Scripts/3rdParty/SmartFox2X/Sfs2X/Bitswarm/BitSwarmClient.cs`<br>`Assets/Main/Scripts/3rdParty/SmartFox2X/Sfs2X/Core/ThreadManager.cs`<br>`Assets/Main/Scripts/3rdParty/NiceVibrations/Common/Scripts/Haptics/MMNVAltThread.cs` |
| `System.Threading` | 24 | 52 | 托管线程命名空间；WebGL 不可用 | `Assets/Main/Scripts/Manager/NetworkManager.cs`<br>`Assets/Main/Scripts/Network/FutureManager.cs`<br>`Assets/Main/Scripts/XLuaGen/XLuaGenAutoRegister.cs`<br>`Assets/AVProVideo/Runtime/Scripts/Components/MediaPlayer_ExtractFrame.cs`<br>`Assets/Main/Scripts/3rdParty/SQLite4Unity3d/SQLite.cs` |
| `ThreadPool` | 0 | 0 | 线程池；WebGL 不可用 | - |
| `System.IO.File` | 3 | 6 | 同步文件 IO；WebGL 不可依赖 | `Assets/Main/LuaScripts/Global/App.lua`<br>`Assets/AVProVideo/Runtime/Scripts/Components/MediaPlayer.cs`<br>`Assets/AVProVideo/Runtime/Scripts/Components/MediaPlayer_Subtitles.cs` |
| `File.Exists` | 25 | 51 | 同步文件 IO；WebGL 不可依赖 | `Assets/Main/Scripts/Application/ZipDataTable.cs`<br>`Assets/Main/Scripts/Framework/ResourceManager.cs`<br>`Assets/Main/Scripts/Manager/DatabaseManager.cs`<br>`Assets/Main/Scripts/Manager/DynamicResourceManager.cs`<br>`Assets/Main/Scripts/Manager/UploadImageManager.cs` |
| `File.ReadAll` | 11 | 14 | 同步文件 IO；WebGL 不可依赖 | `Assets/Main/Scripts/Application/ZipDataTable.cs`<br>`Assets/Main/Scripts/Manager/UploadImageManager.cs`<br>`Assets/Main/Scripts/XLua/XLuaManager.cs`<br>`Assets/AVProVideo/Runtime/Scripts/Components/MediaPlayer_Subtitles.cs`<br>`Assets/Main/Scripts/Common/Utils/CommonUtils.cs` |
| `File.WriteAll` | 7 | 8 | 同步文件 IO；WebGL 不可依赖 | `Assets/Main/Scripts/Manager/DatabaseManager.cs`<br>`Assets/AVProVideo/Runtime/Scripts/Components/MediaPlayer.cs`<br>`Assets/Main/Scripts/Common/Utils/CommonUtils.cs`<br>`Assets/Main/Scripts/Common/Utils/FileUtils.cs`<br>`Assets/Main/Scripts/3rdParty/MobileInput/UnityMobileInput/MobileInput.cs` |
| `File.Copy` | 5 | 11 | 同步文件 IO；WebGL 不可依赖 | `Assets/Main/Scripts/Framework/ResourceManager.cs`<br>`Assets/Main/Scripts/Common/Utils/FileUtils.cs`<br>`Assets/Main/Scripts/3rdParty/MobileInput/UnityMobileInput/MobileInput.cs`<br>`Assets/Main/Scripts/3rdParty/XAssetPro/VEngine/Classes/Manifests/ManifestSave.cs`<br>`Assets/Main/Scripts/3rdParty/XAssetPro/VEngine/Classes/Loadables/Manifests/DownloadManifestFile.cs` |
| `File.Delete` | 12 | 19 | 同步文件 IO；WebGL 不可依赖 | `Assets/Main/LuaScripts/Global/App.lua`<br>`Assets/Main/Scripts/Manager/DynamicResourceManager.cs`<br>`Assets/Main/Scripts/Application/LoadingState/DownloadManifestState.cs`<br>`Assets/Main/Scripts/Common/Log/LogFileWriter.cs`<br>`Assets/Main/Scripts/Common/Utils/FileUtils.cs` |
| `System.IO.Directory` | 1 | 1 | 同步目录 IO；WebGL 不可依赖 | `Assets/Main/LuaScripts/Global/App.lua` |
| `Directory.Exists` | 10 | 20 | 同步目录 IO；WebGL 不可依赖 | `Assets/Main/Scripts/Application/ZipDataTable.cs`<br>`Assets/Main/Scripts/Framework/ResourceManager.cs`<br>`Assets/Main/Scripts/Manager/DynamicResourceManager.cs`<br>`Assets/Main/Scripts/Manager/UploadImageManager.cs`<br>`Assets/Main/Scripts/Common/Utils/CommonUtils.cs` |
| `Directory.CreateDirectory` | 8 | 15 | 同步目录 IO；WebGL 不可依赖 | `Assets/Main/Scripts/Application/ZipDataTable.cs`<br>`Assets/Main/Scripts/Framework/ResourceManager.cs`<br>`Assets/Main/Scripts/Manager/DynamicResourceManager.cs`<br>`Assets/Main/Scripts/Manager/UploadImageManager.cs`<br>`Assets/Main/Scripts/Application/LoadingState/DownloadManifestState.cs` |
| `Directory.Delete` | 6 | 8 | 同步目录 IO；WebGL 不可依赖 | `Assets/Main/Scripts/Application/ZipDataTable.cs`<br>`Assets/Main/Scripts/Manager/DynamicResourceManager.cs`<br>`Assets/Main/Scripts/Common/Utils/CommonUtils.cs`<br>`Assets/Main/Scripts/Common/Utils/FileUtils.cs`<br>`Assets/Main/Scripts/3rdParty/GameFramework/Utility/Utility.Path.cs` |
| `System.Net` | 11 | 17 | 原生网络栈；WebGL 不可用 | `Assets/Main/Scripts/Manager/NetProxy.cs`<br>`Assets/Main/Scripts/Network/UnityPing.cs`<br>`Assets/Main/Scripts/UI/AutoChangeFont.cs`<br>`Assets/Main/Scripts/Common/Log/PostEventLog.cs`<br>`Assets/Main/Scripts/3rdParty/MobileInput/UnityMobileInput/MobileInput.cs` |
| `AVProVideo` | 54 | 289 | 原生视频插件；WebGL 不可用 | `Assets/AVProVideo/Extensions/Timeline/MediaPlayerControlAsset.cs`<br>`Assets/AVProVideo/Extensions/Timeline/MediaPlayerControlBehaviour.cs`<br>`Assets/AVProVideo/Extensions/Timeline/MediaPlayerControlMixerBehaviour.cs`<br>`Assets/AVProVideo/Extensions/Timeline/MediaPlayerControlTrack.cs`<br>`Assets/AVProVideo/Extensions/VisualEffectGraph/ApplyToVfxGraph.cs` |
| `SQLite` | 2 | 259 | 原生 SQLite；WebGL 不可用 | `Assets/Main/Scripts/Manager/DatabaseManager.cs`<br>`Assets/Main/Scripts/3rdParty/SQLite4Unity3d/SQLite.cs` |
| `NiceVibrations` | 16 | 19 | 原生振动插件；WebGL 不可用 | `Assets/Main/Scripts/Common/Utils/Vibrator.cs`<br>`Assets/Main/Scripts/3rdParty/NiceVibrations/Common/Scripts/Haptics/MMNVAHAP.cs`<br>`Assets/Main/Scripts/3rdParty/NiceVibrations/Common/Scripts/Haptics/MMNVAltThread.cs`<br>`Assets/Main/Scripts/3rdParty/NiceVibrations/Common/Scripts/Haptics/MMNVAndroid.cs`<br>`Assets/Main/Scripts/3rdParty/NiceVibrations/Common/Scripts/Haptics/MMNVAndroidWaveFormAsset.cs` |
| `EmulatorDetect` | 2 | 4 | 模拟器检测；WebGL 不可用 | `Assets/Main/Scripts/Network/LoginMessage.cs`<br>`Assets/Main/Scripts/3rdParty/EmulatorDetect/RevenyDetecter.cs` |

## 6. 原生插件清单

- `Assets/Plugins/Android/libs/arm64-v8a/libsqlite3.so`
- `Assets/Plugins/Android/libs/arm64-v8a/libxlua.so`
- `Assets/Plugins/Android/libs/armeabi-v7a/libsqlite3.so`
- `Assets/Plugins/Android/libs/armeabi-v7a/libxlua.so`
- `Assets/Plugins/Android/libs/x86/libsqlite3.so`
- `Assets/Plugins/Android/libs/x86/libxlua.so`
- `Assets/Plugins/Demigiant/DemiLib/Core/DemiLib.dll`
- `Assets/Plugins/Demigiant/DemiLib/Core/Editor/DemiEditor.dll`
- `Assets/Plugins/Demigiant/DOTween/DOTween.dll`
- `Assets/Plugins/Demigiant/DOTween/Editor/DOTweenEditor.dll`
- `Assets/Plugins/Demigiant/DOTweenPro/DOTweenPro.dll`
- `Assets/Plugins/Demigiant/DOTweenPro/Editor/DOTweenProEditor.dll`
- `Assets/Plugins/iOS/libxlua.a`
- `Assets/Plugins/Sirenix/Assemblies/NoEditor/Sirenix.Serialization.dll`
- `Assets/Plugins/Sirenix/Assemblies/NoEditor/Sirenix.Utilities.dll`
- `Assets/Plugins/Sirenix/Assemblies/NoEmitAndNoEditor/Sirenix.Serialization.dll`
- `Assets/Plugins/Sirenix/Assemblies/NoEmitAndNoEditor/Sirenix.Utilities.dll`
- `Assets/Plugins/Sirenix/Assemblies/Sirenix.OdinInspector.Attributes.dll`
- `Assets/Plugins/Sirenix/Assemblies/Sirenix.OdinInspector.Editor.dll`
- `Assets/Plugins/Sirenix/Assemblies/Sirenix.Reflection.Editor.dll`
- `Assets/Plugins/Sirenix/Assemblies/Sirenix.Serialization.Config.dll`
- `Assets/Plugins/Sirenix/Assemblies/Sirenix.Serialization.dll`
- `Assets/Plugins/Sirenix/Assemblies/Sirenix.Utilities.dll`
- `Assets/Plugins/Sirenix/Assemblies/Sirenix.Utilities.Editor.dll`
- `Assets/Plugins/WebGL/WeChatJsLib.jslib`
- `Assets/Plugins/WSA/ARM/xlua.dll`
- `Assets/Plugins/WSA/ARM64/xlua.dll`
- `Assets/Plugins/WSA/x64/xlua.dll`
- `Assets/Plugins/WSA/x86/xlua.dll`
- `Assets/Plugins/x86/libxlua.so`
- `Assets/Plugins/x86/xlua.dll`
- `Assets/Plugins/x86_64/libxlua.so`
- `Assets/Plugins/x86_64/sqlite3.dll`
- `Assets/Plugins/x86_64/xlua.dll`

## 7. Step 0 待人工验证

- [ ] 微信：切换 `manifest.wechat` 包集合，导出 `minigame/`，微信开发者工具真机预览。
- [ ] 抖音：安装 BGDT + TTSDK 6.6.3+，取消旧格式，生成新格式目录，35.0.0+ 客户端验证。
- [ ] TapTap：卸载 wx/minihost，安装 TapTap 插件，导出 `game.zip`，Dev Test Tools 验证。
- [ ] 三端各调一次平台登录，记录 code 长度（禁止记录 code 内容）。
- [ ] 记录三端实际产物结构、包体大小、SDK 初始化 API。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
