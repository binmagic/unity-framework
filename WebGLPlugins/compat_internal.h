/*
 * Shared internal declarations for the production-compatible xLua shims.
 *
 * Nothing declared here is exported from the DLL. The public ABI is fixed by
 * xlua-win64.def.
 */

#ifndef XLUA_COMPAT_INTERNAL_H
#define XLUA_COMPAT_INTERNAL_H

#include <stddef.h>
#include "lua.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct xlua_compat_buffer {
    unsigned char *data;
    size_t size;
} xlua_compat_buffer;

/* Logger formatting helpers. Each dispatches to the registered Unity logger:
 * error uses level 1 and info uses level 0. NULL callback is a no-op. */
void xlua_compat_log_error(const char *format, ...);
void xlua_compat_log_info(const char *format, ...);

void xlua_compat_open_cutils(lua_State *L);
void xlua_compat_open_md5(lua_State *L);
void xlua_compat_open_base64(lua_State *L);
void xlua_compat_open_aes(lua_State *L);
void xlua_compat_open_split(lua_State *L);
void xlua_compat_open_async(lua_State *L);

/* Registers the SFS helper methods on the cutils table at the top of the
 * stack. These are Lua table fields, not DLL exports. */
void xlua_compat_register_sfs_cutils(lua_State *L);

#ifdef __cplusplus
}
#endif

#endif /* XLUA_COMPAT_INTERNAL_H */
