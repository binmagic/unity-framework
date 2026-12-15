# Minigame Step 0 WebGL 基线构建报告

> 生成时间：2026-12-15 21:52:46

| 项目 | 结果 |
|---|---|
| 包集合 | base（无平台 SDK） |
| 结果 | `Failed` |
| 总大小 | 36207567 bytes (34.53 MB) |
| 耗时 | 00:01:40.4892573 |
| 输出目录 | `Temp/MiniGameStep0/webgl` |
| 场景 | `Assets/launcher.unity` |

## 错误

```text
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: BinToStackTable (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: CopyAndFreeStackTopBuf (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: GetStackTopBufLen (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: InitProfileDelegate (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: RegisterUnityLogger (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: StackTopToBin (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: WriteBufferToFile (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: ZLibCompress (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: ZLibCompressBound (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: ZLibUnCompress (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: loadPbSchemeBinary (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: luaopen_lpeg (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: luaopen_mpack (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: luaopen_native (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: luaopen_pb (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: luaopen_pbnode (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: luaopen_rapidjson (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: luaopen_split (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: pbn_decode (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: pbn_global_clear (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: pbn_loadPbSchemeBinary (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: pbn_ud_parse (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: undefined symbol: xluaL_loadfile (referenced by top-level compiled C/C++ code)
Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js: Aborting compilation due to previous errors
Building Library/Bee/artifacts/WebGL/build/debug_WebGL_wasm/build.js failed with output:
error: undefined symbol: BinToStackTable (referenced by top-level compiled C/C++ code)
warning: Link with `-s LLD_REPORT_UNDEFINED` to get more information on undefined symbols
warning: To disable errors for undefined symbols use `-s ERROR_ON_UNDEFINED_SYMBOLS=0`
warning: _BinToStackTable may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: CopyAndFreeStackTopBuf (referenced by top-level compiled C/C++ code)
warning: _CopyAndFreeStackTopBuf may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: GetStackTopBufLen (referenced by top-level compiled C/C++ code)
warning: _GetStackTopBufLen may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: InitProfileDelegate (referenced by top-level compiled C/C++ code)
warning: _InitProfileDelegate may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: RegisterUnityLogger (referenced by top-level compiled C/C++ code)
warning: _RegisterUnityLogger may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: StackTopToBin (referenced by top-level compiled C/C++ code)
warning: _StackTopToBin may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: WriteBufferToFile (referenced by top-level compiled C/C++ code)
warning: _WriteBufferToFile may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: ZLibCompress (referenced by top-level compiled C/C++ code)
warning: _ZLibCompress may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: ZLibCompressBound (referenced by top-level compiled C/C++ code)
warning: _ZLibCompressBound may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: ZLibUnCompress (referenced by top-level compiled C/C++ code)
warning: _ZLibUnCompress may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: loadPbSchemeBinary (referenced by top-level compiled C/C++ code)
warning: _loadPbSchemeBinary may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: luaopen_lpeg (referenced by top-level compiled C/C++ code)
warning: _luaopen_lpeg may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: luaopen_mpack (referenced by top-level compiled C/C++ code)
warning: _luaopen_mpack may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: luaopen_native (referenced by top-level compiled C/C++ code)
warning: _luaopen_native may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: luaopen_pb (referenced by top-level compiled C/C++ code)
warning: _luaopen_pb may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: luaopen_pbnode (referenced by top-level compiled C/C++ code)
warning: _luaopen_pbnode may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: luaopen_rapidjson (referenced by top-level compiled C/C++ code)
warning: _luaopen_rapidjson may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: luaopen_split (referenced by top-level compiled C/C++ code)
warning: _luaopen_split may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: pbn_decode (referenced by top-level compiled C/C++ code)
warning: _pbn_decode may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: pbn_global_clear (referenced by top-level compiled C/C++ code)
warning: _pbn_global_clear may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: pbn_loadPbSchemeBinary (referenced by top-level compiled C/C++ code)
warning: _pbn_loadPbSchemeBinary may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: pbn_ud_parse (referenced by top-level compiled C/C++ code)
warning: _pbn_ud_parse may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
error: undefined symbol: xluaL_loadfile (referenced by top-level compiled C/C++ code)
warning: _xluaL_loadfile may need to be added to EXPORTED_FUNCTIONS if it arrives from a system library
Error: Aborting compilation due to previous errors
emcc: error: '/Applications/Unity/Hub/Editor/2022.3.62f3c1/PlaybackEngines/WebGLSupport/BuildTools/Emscripten/node/node /Applications/Unity/Hub/Editor/2022.3.62f3c1/PlaybackEngines/WebGLSupport/BuildTools/Emscripten/emscripten/src/compiler.js /var/folders/vn/jv29wj5n4v756p09fwgk3j0c0000gn/T/tmpmgjlvd1q.json' failed (returned 1)
57D62F9ACFD96D09F51B4F14 (void);
```
