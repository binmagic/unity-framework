/*
 * XLua WebGL native translation unit #1: Lua 5.3.4 core + XLua extensions.
 *
 * Unity compiles every .c/.cpp under Assets/Plugins/WebGL with emscripten as
 * C++ (one translation unit per file, no extra -I flags). All Lua core and
 * extension sources live in the repo-root WebGLPlugins/ directory and are
 * pulled in here.
 *
 * Why several .cpp files instead of one:
 *   - pb.c / lpeg / zlib define static helpers and typedefs that collide with
 *     Lua core (e.g. `typeerror`, `Instruction`) or with each other
 *     (`fixedtables`, unguarded zlib headers), so each group needs its own
 *     translation unit.
 *   - C++ sources (compat_async.cpp, lua-sfs, rapidjson.cpp) pull in C++
 *     standard library headers (templates cannot live inside extern "C"), so
 *     they are compiled in xlua_webgl_cxx.cpp without the extern "C" wrapper.
 *
 * Lua is 5.3.4 (WebGLPlugins/lua.h). XLUA_PRODUCTION_COMPAT enables the
 * production ABI shims (compat_*.c) and loadPbSchemeBinary() in pb.c.
 *
 * Contents: Lua 5.3.4 core, i64lib, perflib, xlua, compat_*.c (cutils / md5 /
 * base64 / AES / split / pbnode / logging / zlib / xluaL_loadfile), md5, AES.
 */

extern "C" {

#define XLUA_PRODUCTION_COMPAT 1

/* ---- Lua 5.3.4 core ---------------------------------------------- */
#include "../../../WebGLPlugins/lapi.c"
#include "../../../WebGLPlugins/lauxlib.c"
#include "../../../WebGLPlugins/lbaselib.c"
#include "../../../WebGLPlugins/lbitlib.c"
#include "../../../WebGLPlugins/lcode.c"
#include "../../../WebGLPlugins/lcorolib.c"
#include "../../../WebGLPlugins/lctype.c"
#include "../../../WebGLPlugins/ldblib.c"
#include "../../../WebGLPlugins/ldebug.c"
#include "../../../WebGLPlugins/ldo.c"
#include "../../../WebGLPlugins/ldump.c"
#include "../../../WebGLPlugins/lfunc.c"
#include "../../../WebGLPlugins/lgc.c"
#include "../../../WebGLPlugins/linit.c"
#include "../../../WebGLPlugins/liolib.c"
#include "../../../WebGLPlugins/llex.c"
#include "../../../WebGLPlugins/lmathlib.c"
#include "../../../WebGLPlugins/lmem.c"
#include "../../../WebGLPlugins/loadlib.c"
#include "../../../WebGLPlugins/lobject.c"
#include "../../../WebGLPlugins/lopcodes.c"
#include "../../../WebGLPlugins/loslib.c"
#include "../../../WebGLPlugins/lparser.c"
#include "../../../WebGLPlugins/lstate.c"
#include "../../../WebGLPlugins/lstring.c"
#include "../../../WebGLPlugins/lstrlib.c"
#include "../../../WebGLPlugins/ltable.c"
#include "../../../WebGLPlugins/ltablib.c"
#include "../../../WebGLPlugins/ltm.c"
#include "../../../WebGLPlugins/lundump.c"
#include "../../../WebGLPlugins/lutf8lib.c"
#include "../../../WebGLPlugins/lvm.c"
#include "../../../WebGLPlugins/lzio.c"

/* ---- XLua core extensions ----------------------------------------- */
#include "../../../WebGLPlugins/i64lib.c"
#include "../../../WebGLPlugins/perflib.c"
#include "../../../WebGLPlugins/xlua.c"

/* ---- production ABI shims (cutils / md5 / base64 / AES / split / pbnode) */
#include "../../../WebGLPlugins/compat_missing.c"
#include "../../../WebGLPlugins/compat_memory.c"
#include "../../../WebGLPlugins/compat_crypto.c"
#include "../../../WebGLPlugins/compat_cutils.c"
#include "../../../WebGLPlugins/compat_split.c"
#include "../../../WebGLPlugins/compat_pbnode.c"

/* ---- md5 / AES ----------------------------------------------------- */
#include "../../../WebGLPlugins/md5.c"
#include "../../../WebGLPlugins/aes.c"

} /* extern "C" */
