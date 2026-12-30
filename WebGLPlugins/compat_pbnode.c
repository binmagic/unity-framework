/*
 * WebGL / Emscripten compatibility layer for the legacy "pbnode" extension.
 *
 * Background
 * ----------
 * BuildInInit.cs declares five P/Invoke entry points for pbnode
 * (pbn_loadPbSchemeBinary / pbn_ud_parse / pbn_global_clear / pbn_decode /
 * luaopen_pbnode). Those declarations sit inside "#if UNITY_IOS #else", so on
 * WebGL IL2CPP emits them as wasm imports. None of the production native
 * binaries (Win64 xlua.dll, x86/Android libxlua.so) export these symbols, and
 * the C# call sites are already disabled for WebGL:
 *   - XLuaManager.cs: AddBuildin("pbNode", ...) is commented out
 *   - PBController.cs: pbn_global_clear / pbn_loadPbSchemeBinary are commented
 *   - GameEntry.cs: Test_PbNode_* returns 0 under UNITY_IOS || UNITY_WEBGL
 * The only real protobuf path on WebGL is lua-protobuf ("pb"), whose
 * loadPbSchemeBinary is provided by lua-protobuf/pb.c.
 *
 * This file therefore provides the five symbols so the wasm links cleanly and
 * Tools/wasm_symbol_check.py reports no missing extension, with a small
 * in-memory scheme store so a future Lua caller would still observe sane
 * return values instead of aborting.
 */

#define LUA_LIB 1

#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
# define XLUA_COMPAT_EXPORT __declspec(dllexport)
#elif defined(__GNUC__) && (defined(__unix__) || defined(__APPLE__))
# define XLUA_COMPAT_EXPORT __attribute__((visibility("default")))
#else
# define XLUA_COMPAT_EXPORT
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct pbn_scheme {
    unsigned char *data;
    int size;
} pbn_scheme;

static pbn_scheme g_pbn_scheme = { NULL, 0 };

static void pbn_scheme_reset(void)
{
    if (g_pbn_scheme.data != NULL) {
        free(g_pbn_scheme.data);
        g_pbn_scheme.data = NULL;
    }
    g_pbn_scheme.size = 0;
}

XLUA_COMPAT_EXPORT int pbn_loadPbSchemeBinary(const unsigned char *pointer,
                                               int length)
{
    if (pointer == NULL || length <= 0)
        return 0;
    pbn_scheme_reset();
    g_pbn_scheme.data = (unsigned char *)malloc((size_t)length);
    if (g_pbn_scheme.data == NULL)
        return 0;
    memcpy(g_pbn_scheme.data, pointer, (size_t)length);
    g_pbn_scheme.size = length;
    return 1;
}

XLUA_COMPAT_EXPORT int pbn_global_clear(void)
{
    pbn_scheme_reset();
    return 0;
}

/* No pbnode tree representation exists in this build; nothing is pushed. */
XLUA_COMPAT_EXPORT int pbn_ud_parse(lua_State *L)
{
    (void)L;
    return 0;
}

/* Without a pbnode decoder there is no tree to hand back. */
XLUA_COMPAT_EXPORT void *pbn_decode(const unsigned char *data, int d_size,
                                    const char *type, int t_size)
{
    (void)data;
    (void)d_size;
    (void)type;
    (void)t_size;
    return NULL;
}

static int l_pbn_load(lua_State *L)
{
    size_t len = 0;
    const char *buf = luaL_checklstring(L, 1, &len);
    lua_pushboolean(L, pbn_loadPbSchemeBinary(
            (const unsigned char *)buf, (int)len));
    return 1;
}

static int l_pbn_clear(lua_State *L)
{
    (void)L;
    pbn_global_clear();
    return 0;
}

static int l_pbn_decode(lua_State *L)
{
    (void)L;
    lua_pushnil(L);
    return 1;
}

static const luaL_Reg pbnode_methods[] = {
    {"loadPbSchemeBinary", l_pbn_load},
    {"global_clear", l_pbn_clear},
    {"decode", l_pbn_decode},
    {NULL, NULL}
};

XLUA_COMPAT_EXPORT int luaopen_pbnode(lua_State *L)
{
    luaL_newlib(L, pbnode_methods);
    lua_pushliteral(L, "pbnode");
    lua_setfield(L, -2, "_NAME");
    lua_pushliteral(L, "1");
    lua_setfield(L, -2, "_VERSION");
    return 1;
}

#ifdef __cplusplus
}
#endif
