/*
 * XLua WebGL translation unit: LPeg (lpeg 1.0.x).
 *
 * Provides luaopen_lpeg. Kept separate from the Lua core because lpeg's
 * `Instruction` typedef collides with lopcodes.h's `Instruction`.
 */

extern "C" {

#define XLUA_PRODUCTION_COMPAT 1

#include "../../../WebGLPlugins/lpcap.c"
#include "../../../WebGLPlugins/lpcode.c"
#include "../../../WebGLPlugins/lpprint.c"
#include "../../../WebGLPlugins/lptree.c"
#include "../../../WebGLPlugins/lpvm.c"

} /* extern "C" */
