# WebGLPlugins

XLua WebGL 原生 Lua 源码，供 `Assets/Plugins/WebGL/xlua_webgl*.cpp` 在 WebGL 构建时 include。

## 版本

- Lua 核心：**5.3.4**（见 `lua.h`：`LUA_VERSION_NUM 503` / `LUA_VERSION_RELEASE "4"`）
- `luaconf.h`：`LUA_IDSIZE 120`（与 CMake 构建配置一致）
- zlib：**1.3.1**（ANSI 风格，C++ 可直接编译；1.2.11 的 K&R 定义无法在 C++ 下编译）
- lua-protobuf、lpeg、libmpack（lua-mpack）、rapidjson、lua-sfs、lua-md5、tiny-AES-c、lua-compat：来自 `C:\Users\a\Documents\LastZ\xlua_build_work\compat\build_xlua_with_libs-git`（`build/` 与 `vendor/`）

## 目录内容

| 组 | 文件 | 说明 |
|---|---|---|
| Lua 核心 | `l*.c` / `l*.h`、`lua.h`、`luaconf.h`、`lauxlib.h`、`lualib.h`、`lua.hpp`、`lprefix.h` | 5.3.4 核心（含 WebGL 补丁：`ldebug.c`、`lgc.c`、`loslib.c`、`lparser.c`） |
| XLua 核心扩展 | `i64lib.c/h`、`perflib.c`、`xlua.c` | 64 位整数、性能统计、xlua 辅助 |
| 生产 ABI 兼容层 | `compat_missing.c`、`compat_memory.c`、`compat_crypto.c`、`compat_cutils.c`、`compat_split.c`、`compat_pbnode.c`、`compat_async.cpp`、`compat_internal.h` | cutils（Bin2Hex/Hex2Bin/MD5/BASE64/AES/Compress/Uncompress）、split、native、pbnode、日志/Profile/WriteBufferToFile/xluaL_loadfile、Async |
| SFS2X 序列化 | `ByteArray.cpp/h`、`DefaultSFSDataSerializer.cpp/h`、`LuaSFSDataSerializer.cpp`、`SFSDataType.h` | `BinToStackTable` / `StackTopToBin` / `GetStackTopBufLen` / `CopyAndFreeStackTopBuf` |
| lua-protobuf | `pb.c`、`pb.h` | `luaopen_pb`、`loadPbSchemeBinary`（需定义 `XLUA_PRODUCTION_COMPAT`） |
| lpeg | `lpcap/lpcode/lpprint/lptree/lpvm.c` + 头文件 | `luaopen_lpeg` |
| lua-mpack | `lmpack.c`、`mpack-src/src/*` | `luaopen_mpack`（msgpack） |
| rapidjson | `rapidjson.cpp`、`rapidjson/**` | `luaopen_rapidjson`（C++，不能放进 `extern "C"`） |
| zlib 1.3.1 | `adler32/compress/crc32/deflate/infback/inffast/inflate/inftrees/trees/uncompr/zutil.c` + 头文件 | 供 cutils / ZLib* / SFS 压缩使用 |
| md5 / AES | `md5.c/h`、`aes.c/h` | 供 compat_crypto / GetMD5 使用 |

## 编译方式（重要）

Unity 会把 `Assets/Plugins/WebGL/` 下每个 `.c/.cpp` 都用 emscripten **按 C++ 编译**，每个文件一个翻译单元，且**不传 `-I`**。因此：

1. **所有源码平铺在 `WebGLPlugins/` 根目录**（`#include "xxx.h"` 按包含者所在目录解析，无需 `-I`）。
2. **所有 Lua 头文件一律用引号包含**（`"lua.h"` 而非 `<lua.h>`），否则无 `-I` 时找不到。
3. **拆成多个翻译单元**（`Assets/Plugins/WebGL/xlua_webgl*.cpp`），因为：
   - `pb.c` 的 static 函数（`typeerror`/`posrelat`/`io_read`）与 Lua 核心冲突；
   - lpeg 的 `Instruction` 与 `lopcodes.h` 冲突；
   - zlib 私有头（`inflate.h`/`inftrees.h`/...）无 include guard，`inflate.c`/`infback.c`/`inffast.c` 必须各自独立 TU；
   - C++ 源（`compat_async.cpp`、lua-sfs、`rapidjson.cpp`）引入标准库模板，不能放在 `extern "C"` 内。

| 翻译单元 | 内容 |
|---|---|
| `xlua_webgl.cpp` | Lua 核心 + i64lib/perflib/xlua + compat_*.c + md5/aes |
| `xlua_webgl_pb.cpp` | `pb.c` + `lmpack.c` |
| `xlua_webgl_lpeg.cpp` | lpeg 5 个 `.c` |
| `xlua_webgl_zlib.cpp` | zlib 除 inflate/infback/inffast 外的 8 个 `.c` |
| `xlua_webgl_inflate.cpp` / `_infback.cpp` / `_inffast.cpp` | 各 1 个 zlib `.c` |
| `xlua_webgl_cxx.cpp` | compat_async.cpp + lua-sfs 3 个 `.cpp` + rapidjson.cpp（无 `extern "C"` 包裹） |

4. 每个 TU 顶部 `#define XLUA_PRODUCTION_COMPAT 1`（`pb.c` 的 `loadPbSchemeBinary` 依赖它）。
5. 新增 `.cpp` 需配套 `.meta`（PluginImporter，仅 WebGL/Facebook 启用，与 `xlua_webgl.cpp.meta` 同模板）。

## 与 `LastZ` 兼容库工程的关系

- 母工程：`C:\Users\a\Documents\LastZ\xlua_build_work\compat\build_xlua_with_libs-git`
  - `build/CMakeLists.txt` 在 `EMSCRIPTEN` 下：`LUA_VERSION=5.3.4`、`vendor/zlib-webgl`、`lua-mpack`、`compat_pbnode.c`、`perflib.c`，并排除 `LUA_SOCKET`。
  - WebGL 静态库验收产物：`C:\Users\a\Documents\LastZ\xlua_build_work\compat\out-webgl-lua534\`
    - `libxlua_webgl_lua534.a`（779,442 B，618 个已定义符号）
    - `test/smoke.c|js|wasm`（运行时冒烟，10 项全过）
    - `test/pinvoke_ref_test.c|js|wasm`（139 个 C# P/Invoke 符号强制引用，`REF_CHECK total=139 nonzero=139`）
    - `tu_test/`（按 Unity 多 TU 方式重编译/链接的等价验证）
- 验收口径：`python Tools/wasm_symbol_check.py <wasm>` 返回 `exit=0`（`missing=0`）。

## 已知约束

- **WebGL 单线程**：`compat_async.cpp` 在 `__EMSCRIPTEN__` 下退化为单线程实现（`RunInThread` 内联执行、`RunInNextFrame` 入主线程队列，由 `AsyncUpdate` 驱动）；`std::thread` 在无 `webGLThreadsSupport` 时会 abort。
- **异常捕获必须开启**：lua-sfs 用 `catch (const std::exception&)`，构建时不要加 `-s DISABLE_EXCEPTION_CATCHING=1`（Emscripten 默认允许 `-fexceptions` 下 catch）。
- **pbnode 为兼容桩**：`compat_pbnode.c` 只提供符号与最小实现（scheme 缓存 + 返回安全默认值）；生产库（Win64/Android）本身也不导出这些符号，C# 调用点已在 WebGL 禁用。真实 protobuf 路径是 `pb`（lua-protobuf）。
- **luaopen_socket_core / luaopen_ffi 不参与 WebGL**：`LuaDLL.cs` 在 `UNITY_WEBGL` 下已条件编译排除，构建不包含 `luasocket`/`ffi`。
- **`lua.c` / `luac.c` 仅作参考**：WebGL 构建不 include 它们（无独立解释器入口）。
- 本目录不在 `Assets/` 下，Unity 不当作资源导入，仅作为 C++ 编译输入。
