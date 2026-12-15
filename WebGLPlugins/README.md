# WebGLPlugins

XLua WebGL 原生 Lua 源码，供 `Assets/Plugins/WebGL/xlua_webgl.cpp` 在 WebGL 构建时 include。

来源：

- XLua 上游仓库 `https://github.com/Tencent/xLua` 的 `WebGLPlugins/`。
- Lua 核心版本：5.3.4（见 `lua.h`）。
- 包含 `i64lib.c`、`perflib.c`、`xlua.c`。

注意：

- 本目录只包含 XLua 上游的 Lua 核心与 i64/perf/xlua 扩展。
- 项目自定义扩展（cutils、protobuf/pbnode、rapidjson、lpeg、mpack、split、native 等）**不在这里**，需要从母工程/原 xLua 构建工程补齐；否则 WebGL 链接会报 `undefined symbol`。
- 该目录不在 `Assets/` 下，Unity 不会当作资源导入；只作为 C++ 编译输入。
