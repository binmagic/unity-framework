/*
 * Production-compatible ABI shims for the xLua DLL.
 *
 * This file contains the symbols present in the production xlua DLL but
 * absent from the upstream build. Keep it independent of optional game
 * modules so the export contract can be validated independently.
 */

#define LUA_LIB 1

#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stddef.h>
#include <stdarg.h>

#include "compat_internal.h"

#include "zlib.h"
#include "md5.h"


#if defined(_WIN32)
# define XLUA_COMPAT_EXPORT __declspec(dllexport)
#elif defined(__GNUC__) && defined(__unix__)
# define XLUA_COMPAT_EXPORT __attribute__((visibility("default")))
#else
# define XLUA_COMPAT_EXPORT
#endif

#ifdef __cplusplus
extern "C" {
#endif


typedef void (*xlua_profile_begin)(const char *);
typedef void (*xlua_profile_end)(void);
typedef void (*xlua_unity_logger)(int, const char *);

static xlua_profile_begin g_xlua_profile_begin;
static xlua_profile_end g_xlua_profile_end;
static xlua_unity_logger g_xlua_unity_logger;

static void xlua_compat_log_dispatch(int level, const char *format, va_list args)
{
    char message[2048];

    message[0] = '\0';
    if (format != NULL)
        vsnprintf(message, sizeof(message), format, args);
    message[sizeof(message) - 1] = '\0';
    if (g_xlua_unity_logger != NULL) {
        char prefixed[2100];
        snprintf(prefixed, sizeof(prefixed), "[CLOG]%s", message);
        g_xlua_unity_logger(level, prefixed);
    }
}

void xlua_compat_log_error(const char *format, ...)
{
    va_list args;

    va_start(args, format);
    xlua_compat_log_dispatch(1, format, args);
    va_end(args);
}

void xlua_compat_log_info(const char *format, ...)
{
    va_list args;

    va_start(args, format);
    xlua_compat_log_dispatch(0, format, args);
    va_end(args);
}

XLUA_COMPAT_EXPORT void InitProfileDelegate(xlua_profile_begin begin,
                                             xlua_profile_end end)
{
    g_xlua_profile_begin = begin;
    g_xlua_profile_end = end;
}

XLUA_COMPAT_EXPORT void RegisterUnityLogger(xlua_unity_logger logger)
{
    g_xlua_unity_logger = logger;
}

XLUA_COMPAT_EXPORT int WriteBufferToFile(const char *filename,
                                          const void *buffer, int size)
{
    FILE *fp;
    size_t written;

    if (filename == NULL || size < 0)
        return 0;
    fp = fopen(filename, "wb+");
    if (fp == NULL)
        return 0;
    written = fwrite(buffer, 1, (size_t)size, fp);
    fclose(fp);
    return (int)written;
}

XLUA_COMPAT_EXPORT void GetMD5(const unsigned char *message, size_t len,
                               unsigned char output[16])
{
    md5(message, len, output);
}

XLUA_COMPAT_EXPORT int xluaL_loadfile(lua_State *L, const char *filePath,
                                     const char *name)
{
    FILE *fp;
    long file_len;
    char *buffer;
    size_t read_len;
    int result;

    if (L == NULL || filePath == NULL)
        return -1;

    fp = fopen(filePath, "rb");
    if (fp == NULL)
        return -1;
    if (fseek(fp, 0, SEEK_END) != 0) {
        fclose(fp);
        return -1;
    }
    file_len = ftell(fp);
    if (file_len < 0) {
        fclose(fp);
        return -1;
    }
    if (fseek(fp, 0, SEEK_SET) != 0) {
        fclose(fp);
        return -1;
    }

    buffer = (char *)malloc((size_t)file_len + 1);
    if (buffer == NULL) {
        fclose(fp);
        return -1;
    }
    read_len = fread(buffer, 1, (size_t)file_len, fp);
    fclose(fp);
    buffer[read_len] = '\0';
    result = luaL_loadbufferx(L, buffer, read_len, name, NULL);
    free(buffer);
    return result;
}

XLUA_COMPAT_EXPORT int ZLibCompressBound(unsigned long len)
{
    return (int)compressBound((uLong)len);
}

XLUA_COMPAT_EXPORT int ZLibCompress(const unsigned char *src,
                                    unsigned long src_len,
                                    unsigned char *dest,
                                    unsigned long dest_len,
                                    unsigned long level)
{
    uLongf out_len = (uLongf)dest_len;
    int ret = compress2((Bytef *)dest, &out_len,
                        (const Bytef *)src, (uLong)src_len, (int)level);
    return ret == Z_OK ? (int)out_len : -1;
}

XLUA_COMPAT_EXPORT int ZLibUnCompress(const unsigned char *src,
                                      unsigned long src_len,
                                      unsigned char *dest,
                                      unsigned long dest_len)
{
    uLongf out_len = (uLongf)dest_len;
    int ret = uncompress((Bytef *)dest, &out_len,
                         (const Bytef *)src, (uLong)src_len);
    return ret == Z_OK ? (int)out_len : -1;
}

XLUA_COMPAT_EXPORT int luaopen_native(lua_State *L)
{
    xlua_compat_open_cutils(L);
    xlua_compat_open_md5(L);
    xlua_compat_open_base64(L);
    xlua_compat_open_aes(L);

    xlua_compat_open_async(L);
    return 0;
}

XLUA_COMPAT_EXPORT int luaopen_split(lua_State *L)
{
    xlua_compat_open_split(L);
    return 0;
}

#ifdef __cplusplus
}
#endif