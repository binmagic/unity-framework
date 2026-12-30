#define LUA_LIB 1
#include "lua.h"
#include "lauxlib.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "compat_internal.h"
#include "md5.h"
#include "zlib.h"

static void cutils_md5_hex(const unsigned char *msg, size_t n, char out[33])
{
    static const char hex[] = "0123456789abcdef";
    unsigned char d[16]; int i;
    md5(msg, n, d);
    for (i = 0; i < 16; ++i) {
        out[i * 2] = hex[d[i] >> 4]; out[i * 2 + 1] = hex[d[i] & 15];
    }
    out[32] = 0;
}

static int bin2hex(lua_State *L)
{
    static const char hex[] = "0123456789abcdef";
    size_t n, i; const unsigned char *s =
        (const unsigned char *)luaL_checklstring(L, 1, &n);
    char *out;
    if (!n) { lua_pushliteral(L, ""); return 1; }
    out = (char *)malloc(n * 2);
    if (!out) { lua_pushliteral(L, ""); return 1; }
    for (i = 0; i < n; ++i) {
        out[i * 2] = hex[s[i] >> 4]; out[i * 2 + 1] = hex[s[i] & 15];
    }
    lua_pushlstring(L, out, n * 2); free(out); return 1;
}

static unsigned int hex_nibble(unsigned char c)
{
    return ((unsigned int)(c >> 6) * 9u + (unsigned int)c);
}

static int hex2bin(lua_State *L)
{
    size_t n, out_n, i; const unsigned char *s =
        (const unsigned char *)luaL_checklstring(L, 1, &n);
    unsigned char *out;
    out_n = n / 2;
    if (!out_n) { lua_pushliteral(L, ""); return 1; }
    out = (unsigned char *)malloc(out_n);
    if (!out) { lua_pushliteral(L, ""); return 1; }
    for (i = 0; i < out_n; ++i) {
        out[i] = (unsigned char)((hex_nibble(s[i * 2]) << 4) |
                                 (hex_nibble(s[i * 2 + 1]) & 15));
    }
    lua_pushlstring(L, (const char *)out, out_n); free(out); return 1;
}

static int compress_lua(lua_State *L)
{
    size_t n; const Bytef *s = (const Bytef *)luaL_checklstring(L, 1, &n);
    uLongf cap = compressBound((uLong)n) + 128;
    Bytef *out = (Bytef *)malloc((size_t)cap);
    if (!out || compress(out, &cap, s, (uLong)n) != Z_OK) {
        free(out); lua_pushliteral(L, ""); return 1;
    }
    lua_pushlstring(L, (const char *)out, (size_t)cap); free(out); return 1;
}

static int uncompress_lua(lua_State *L)
{
    size_t n; const Bytef *s = (const Bytef *)luaL_checklstring(L, 1, &n);
    int factor;
    for (factor = 3; factor < 15; ++factor) {
        uLongf cap = (uLongf)n * (uLongf)factor + 256u;
        Bytef *out = (Bytef *)malloc((size_t)cap);
        if (!out) continue;
        if (uncompress(out, &cap, s, (uLong)n) == Z_OK) {
            lua_pushlstring(L, (const char *)out, (size_t)cap); free(out); return 1;
        }
        free(out);
    }
    lua_pushliteral(L, ""); return 1;
}

static int distance2d(lua_State *L)
{
    lua_Number x1 = lua_tonumberx(L, 1, NULL), y1 = lua_tonumberx(L, 2, NULL);
    lua_Number x2 = lua_tonumberx(L, 3, NULL), y2 = lua_tonumberx(L, 4, NULL);
    lua_pushnumber(L, sqrt((x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1)));
    return 1;
}

static int distance3d(lua_State *L)
{
    lua_Number x1 = lua_tonumberx(L, 1, NULL), y1 = lua_tonumberx(L, 2, NULL);
    lua_Number z1 = lua_tonumberx(L, 3, NULL), x2 = lua_tonumberx(L, 4, NULL);
    lua_Number y2 = lua_tonumberx(L, 5, NULL), z2 = lua_tonumberx(L, 6, NULL);
    lua_pushnumber(L, sqrt((x2 - x1) * (x2 - x1) +
                           (y2 - y1) * (y2 - y1) +
                           (z2 - z1) * (z2 - z1)));
    return 1;
}

static int createtable(lua_State *L)
{
    int narr = (int)lua_tonumberx(L, 1, NULL);
    int nrec = (int)lua_tonumberx(L, 2, NULL);
    lua_createtable(L, narr, nrec); return 1;
}

static int calc_chat_sign(lua_State *L)
{
    size_t an, un; const char *appid, *uid; lua_Integer ts;
    char combined[256], first[33], second[64], tsbuf[32];
    if (lua_gettop(L) < 3) { lua_pushliteral(L, ""); return 1; }
    appid = luaL_checklstring(L, 1, &an); uid = luaL_checklstring(L, 2, &un);
    ts = luaL_checkinteger(L, 3);
    if (an >= 128 || un >= 128) { lua_pushliteral(L, ""); return 1; }
    memcpy(combined, appid, an); memcpy(combined + an, uid, un);
    cutils_md5_hex((const unsigned char *)combined, an + un, first);
    snprintf(tsbuf, sizeof(tsbuf), "%lld", (long long)ts);
    snprintf(second, sizeof(second), "%s%s", first, tsbuf);
    cutils_md5_hex((const unsigned char *)second, strlen(second), first);
    lua_pushlstring(L, first, 32); return 1;
}

static const luaL_Reg methods[] = {
    {"Bin2Hex", bin2hex}, {"CalcChatSign", calc_chat_sign},
    {"Compress", compress_lua}, {"Distance2D", distance2d},
    {"Distance3D", distance3d}, {"Hex2Bin", hex2bin},
    {"Uncompress", uncompress_lua}, {"lua_createtable", createtable},
    {NULL, NULL}
};

void xlua_compat_open_cutils(lua_State *L)
{
    lua_createtable(L, 0, 0); luaL_setfuncs(L, methods, 0);
    xlua_compat_register_sfs_cutils(L);
    lua_pushliteral(L, "cutils"); lua_setfield(L, -2, "_NAME");
    lua_pushliteral(L, "1"); lua_setfield(L, -2, "_VERSION");
    lua_setglobal(L, "cutils");
}
