/*
 * XLua WebGL translation unit: lua-protobuf (pb.c) + libmpack (lmpack.c).
 *
 * pb.c provides luaopen_pb, loadPbSchemeBinary (XLUA_PRODUCTION_COMPAT) and
 * the pb.* Lua API. lmpack.c provides luaopen_mpack (msgpack). Both define
 * static helpers that collide with the Lua core (typeerror, posrelat, ...),
 * hence a separate translation unit.
 */

extern "C" {

#define XLUA_PRODUCTION_COMPAT 1

#include "../../../WebGLPlugins/pb.c"
#include "../../../WebGLPlugins/lmpack.c"

} /* extern "C" */
