#define LUA_LIB 1
#include "lua.h"
#include "lauxlib.h"
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "aes.h"
#include "md5.h"

static const char b64alpha[] =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

static unsigned char *b64_encode_alloc(const unsigned char *in, size_t n,
                                       size_t *out_n)
{
    size_t i = 0, j = 0, len = ((n + 2) / 3) * 4;
    unsigned char *out = (unsigned char *)malloc(len + 1);
    if (out_n) *out_n = len;
    if (!out) return NULL;
    while (i + 3 <= n) {
        unsigned int v = ((unsigned int)in[i] << 16) |
                         ((unsigned int)in[i + 1] << 8) | in[i + 2];
        out[j++] = (unsigned char)b64alpha[(v >> 18) & 63];
        out[j++] = (unsigned char)b64alpha[(v >> 12) & 63];
        out[j++] = (unsigned char)b64alpha[(v >> 6) & 63];
        out[j++] = (unsigned char)b64alpha[v & 63];
        i += 3;
    }
    if (n - i == 1) {
        unsigned int v = (unsigned int)in[i] << 16;
        out[j++] = (unsigned char)b64alpha[(v >> 18) & 63];
        out[j++] = (unsigned char)b64alpha[(v >> 12) & 63];
        out[j++] = '='; out[j++] = '=';
    } else if (n - i == 2) {
        unsigned int v = ((unsigned int)in[i] << 16) |
                         ((unsigned int)in[i + 1] << 8);
        out[j++] = (unsigned char)b64alpha[(v >> 18) & 63];
        out[j++] = (unsigned char)b64alpha[(v >> 12) & 63];
        out[j++] = (unsigned char)b64alpha[(v >> 6) & 63];
        out[j++] = '=';
    }
    out[j] = 0;
    if (out_n) *out_n = j;
    return out;
}

/* Matches the production decoder: invalid bytes are skipped and a buffer
 * ending without '=' returns only completed triples. */
static unsigned char *b64_decode_alloc(const unsigned char *in, size_t n,
                                       size_t *out_n)
{
    unsigned char dec[256], valid[256], *out;
    unsigned int bits = 0;
    size_t i = 0, j = 0;
    int count = 0, k;
    if (out_n) *out_n = 0;
    out = (unsigned char *)malloc((n >> 2) * 3 + 1);
    if (!out) return NULL;
    memset(dec, 0, sizeof(dec)); memset(valid, 0, sizeof(valid));
    for (k = 0; k < 64; ++k) {
        unsigned char c = (unsigned char)b64alpha[k];
        valid[c] = 1; dec[c] = (unsigned char)k;
    }
    while (i < n && in[i] != '=') {
        unsigned char c = in[i++];
        if (valid[c]) {
            bits += dec[c]; ++count;
            if (count == 4) {
                out[j++] = (unsigned char)(bits >> 16);
                out[j++] = (unsigned char)(bits >> 8);
                out[j++] = (unsigned char)bits;
                bits = 0; count = 0;
            } else bits *= 64;
        }
    }
    if (i >= n && (i == 0 || in[i - 1] != '=')) {
        if (out_n) *out_n = j;
        return out;
    }
    if (count == 3) {
        out[j++] = (unsigned char)(bits >> 16);
        out[j++] = (unsigned char)(bits >> 8);
    } else if (count == 2) {
        out[j++] = (unsigned char)(bits >> 10);
    } else if (count == 1) {
        free(out); return NULL;
    }
    if (out_n) *out_n = j;
    return out;
}

static void md5_hex(const unsigned char *msg, size_t n, char out[33])
{
    static const char hex[] = "0123456789abcdef";
    unsigned char d[16];
    int i;
    md5(msg, n, d);
    for (i = 0; i < 16; ++i) {
        out[i * 2] = hex[d[i] >> 4];
        out[i * 2 + 1] = hex[d[i] & 15];
    }
    out[32] = 0;
}

static int md5_sum_str(lua_State *L)
{
    size_t n; const unsigned char *s = (const unsigned char *)luaL_checklstring(L, 1, &n);
    char out[33]; md5_hex(s, n, out); lua_pushlstring(L, out, 32); return 1;
}

static int md5_sum_binary(lua_State *L)
{
    size_t n; const unsigned char *s = (const unsigned char *)luaL_checklstring(L, 1, &n);
    unsigned char out[16]; md5(s, n, out); lua_pushlstring(L, (const char *)out, 16); return 1;
}

static int md5_noop(lua_State *L) { (void)L; return 0; }

static int b64_encode(lua_State *L)
{
    size_t n, m; const unsigned char *s = (const unsigned char *)luaL_checklstring(L, 1, &n);
    unsigned char *out = b64_encode_alloc(s, n, &m);
    if (!out) { lua_pushliteral(L, ""); return 1; }
    lua_pushlstring(L, (const char *)out, m); free(out); return 1;
}

static int b64_decode(lua_State *L)
{
    size_t n, m; const unsigned char *s = (const unsigned char *)luaL_checklstring(L, 1, &n);
    unsigned char *out = b64_decode_alloc(s, n, &m);
    if (!out) { lua_pushliteral(L, ""); return 1; }
    lua_pushlstring(L, (const char *)out, m); free(out); return 1;
}

static size_t aes_aligned(size_t n) { return n + 16 - (n & 15); }

static void aes_key(const char *key, size_t n, uint8_t out[16])
{
    size_t copy = n < 16 ? n : 16;
    memset(out, '0', 16);
    if (copy) memcpy(out, key, copy);
}

static int aes_encrypt(lua_State *L)
{
    size_t n, kn, aligned, encoded_len;
    const unsigned char *msg = (const unsigned char *)luaL_checklstring(L, 1, &n);
    const char *key = luaL_checklstring(L, 2, &kn);
    int use_b64 = lua_gettop(L) > 2 ? lua_toboolean(L, 3) : 0;
    uint8_t k[16]; unsigned char *buf; struct AES_ctx ctx;
    aligned = aes_aligned(n);
    buf = (unsigned char *)malloc(aligned);
    if (!buf) { lua_pushliteral(L, ""); return 1; }
    memset(buf, 0, aligned);
    if (n) memcpy(buf, msg, n);
    aes_key(key, kn, k); AES_init_ctx(&ctx, k); AES_ECB_encrypt(&ctx, buf);
    if (use_b64) {
        unsigned char *enc = b64_encode_alloc(buf, aligned, &encoded_len);
        if (enc) { lua_pushlstring(L, (const char *)enc, encoded_len); free(enc); }
        else lua_pushliteral(L, "");
    } else lua_pushlstring(L, (const char *)buf, aligned);
    free(buf); return 1;
}

static int aes_decrypt(lua_State *L)
{
    size_t n, kn, decoded_len = 0;
    const unsigned char *input = (const unsigned char *)luaL_checklstring(L, 1, &n);
    const char *key = luaL_checklstring(L, 2, &kn);
    int use_b64 = lua_gettop(L) > 2 ? lua_toboolean(L, 3) : 0;
    unsigned char *decoded = NULL, *buf;
    uint8_t k[16]; struct AES_ctx ctx; size_t aligned;
    if (use_b64) {
        decoded = b64_decode_alloc(input, n, &decoded_len);
        if (!decoded) { lua_pushliteral(L, ""); return 1; }
        input = decoded; n = decoded_len;
    }
    aligned = aes_aligned(n);
    buf = (unsigned char *)malloc(aligned);
    if (!buf) { free(decoded); lua_pushliteral(L, ""); return 1; }
    memset(buf, 0, aligned);
    if (n) memcpy(buf, input, n);
    aes_key(key, kn, k); AES_init_ctx(&ctx, k); AES_ECB_decrypt(&ctx, buf);
    lua_pushstring(L, (const char *)buf);
    free(buf); free(decoded); return 1;
}

static const luaL_Reg md5_methods[] = {
    {"sum_str", md5_sum_str}, {"sum_binary", md5_sum_binary},
    {"init", md5_noop}, {"update", md5_noop}, {"finish", md5_noop}, {NULL, NULL}
};
static const luaL_Reg b64_methods[] = {{"encode", b64_encode}, {"decode", b64_decode}, {NULL, NULL}};
static const luaL_Reg aes_methods[] = {{"Encrypt", aes_encrypt}, {"Decrypt", aes_decrypt}, {NULL, NULL}};

void xlua_compat_open_md5(lua_State *L)
{
    lua_createtable(L, 0, 0); luaL_setfuncs(L, md5_methods, 0); lua_setglobal(L, "MD5");
}
void xlua_compat_open_base64(lua_State *L)
{
    lua_createtable(L, 0, 3);
    luaL_setfuncs(L, b64_methods, 0);
    lua_pushliteral(L, "base64");
    lua_setfield(L, -2, "_NAME");
    lua_setglobal(L, "BASE64");
}
void xlua_compat_open_aes(lua_State *L)
{
    lua_createtable(L, 0, 0); luaL_setfuncs(L, aes_methods, 0); lua_setglobal(L, "AES");
}
