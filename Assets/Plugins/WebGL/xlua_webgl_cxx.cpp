/*
 * XLua WebGL translation unit: C++ modules.
 *
 * Included WITHOUT extern "C": these files pull in C++ standard library
 * headers (templates cannot live inside a C-linkage block). Each of them
 * already wraps its Lua includes in its own extern "C" and exports its entry
 * points with C linkage:
 *   - compat_async.cpp          AsyncInit / AsyncUninit / AsyncUpdate, rg_async
 *   - ByteArray.cpp             SFS2X byte buffer
 *   - DefaultSFSDataSerializer.cpp
 *   - LuaSFSDataSerializer.cpp  BinToStackTable / StackTopToBin /
 *                               GetStackTopBufLen / CopyAndFreeStackTopBuf
 *   - rapidjson.cpp             luaopen_rapidjson
 */
#define XLUA_PRODUCTION_COMPAT 1

#include "../../../WebGLPlugins/compat_async.cpp"
#include "../../../WebGLPlugins/ByteArray.cpp"
#include "../../../WebGLPlugins/DefaultSFSDataSerializer.cpp"
#include "../../../WebGLPlugins/LuaSFSDataSerializer.cpp"
#include "../../../WebGLPlugins/rapidjson.cpp"
