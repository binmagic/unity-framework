/*
 * Production-compatible memory introspection helpers.
 *
 * The upstream build puts these APIs in memory_leak_checker.c, together with
 * xlua_report_object_relationship. The production-compatible build must not
 * compile or export the relationship reporter, so keep only the three public
 * helpers that belong to the production export surface.
 */

#define LUA_LIB 1

#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "ltable.h"
#include "lstate.h"
#include "lobject.h"
#include "lapi.h"
#include "lgc.h"

#if defined(_WIN32)
# define XLUA_COMPAT_EXPORT __declspec(dllexport)
#elif defined(__GNUC__) && (defined(__unix__) || defined(__APPLE__))
# define XLUA_COMPAT_EXPORT __attribute__((visibility("default")))
#else
# define XLUA_COMPAT_EXPORT
#endif

#define gnodelast(h) gnode(h, cast(size_t, sizenode(h)))

typedef void (*TableSizeReport)(const void *p, int size);

static int table_size(Table *h, int fast)
{
    if (fast) {
#if LUA_VERSION_NUM >= 504
        return (int)sizenode(h) + (int)h->alimit;
#else
        return (int)sizenode(h) + (int)h->sizearray;
#endif
    } else {
        Node *n;
        Node *limit = gnodelast(h);
        int i = (int)luaH_getn(h);
        for (n = gnode(h, 0); n < limit; n++) {
            if (!ttisnil(gval(n)))
                i++;
        }
        return i;
    }
}

XLUA_COMPAT_EXPORT void xlua_report_table_size(lua_State *L,
                                                TableSizeReport cb,
                                                int fast)
{
    GCObject *p = G(L)->allgc;
    while (p != NULL) {
#if LUA_VERSION_NUM >= 504
        if (p->tt == LUA_VTABLE) {
#else
        if (p->tt == LUA_TTABLE) {
#endif
            Table *h = gco2t(p);
            cb(h, table_size(h, fast));
        }
        p = p->next;
    }
}

XLUA_COMPAT_EXPORT void *xlua_registry_pointer(lua_State *L)
{
    return gcvalue(&G(L)->l_registry);
}

XLUA_COMPAT_EXPORT void *xlua_global_pointer(lua_State *L)
{
    Table *reg = hvalue(&G(L)->l_registry);
    const TValue *global;
    lua_lock(L);
    global = luaH_getint(reg, LUA_RIDX_GLOBALS);
    lua_unlock(L);
    return gcvalue(global);
}
