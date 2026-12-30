#define LUA_LIB 1
#include "lua.h"
#include "lauxlib.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define FP_CAP 16384

static int split_ss(lua_State *L)
{
    const char *s, *sep, *p;
    size_t sep_len = 0;

    if (lua_gettop(L) == 0 || !lua_isstring(L, 1) || !lua_isstring(L, 2))
        return 0;
    s = luaL_checklstring(L, 1, NULL);
    sep = luaL_checklstring(L, 2, &sep_len);
    p = strstr(s, sep);
    if (p == NULL) {
        lua_pushstring(L, s);
        return 1;
    }
    lua_pushlstring(L, s, (size_t)(p - s));
    s = p + sep_len;
    p = strstr(s, sep);
    if (p != NULL) {
        lua_pushlstring(L, s, (size_t)(p - s));
        return 2;
    }
    lua_pushstring(L, s);
    return 2;
}

static int split_ii(lua_State *L)
{
    const char *s, *sep, *p, *end;
    size_t sep_len = 0, len;

    if (lua_gettop(L) == 0 || !lua_isstring(L, 1) || !lua_isstring(L, 2))
        return 0;
    s = luaL_checklstring(L, 1, NULL);
    sep = luaL_checklstring(L, 2, &sep_len);
    len = strlen(s);
    if (len == 0)
        return 0;
    end = s + len;
    p = strchr(s, *sep);
    if (p == NULL)
        p = end;
    lua_pushinteger(L, (lua_Integer)strtol(s, NULL, 10));
    if (p + sep_len < end) {
        lua_pushinteger(L, (lua_Integer)strtol(p + sep_len, NULL, 10));
        return 2;
    }
    return 1;
}

static int split_ff(lua_State *L)
{
    const char *s, *sep, *p, *end;
    size_t sep_len = 0, len;

    if (lua_gettop(L) == 0 || !lua_isstring(L, 1) || !lua_isstring(L, 2))
        return 0;
    s = luaL_checklstring(L, 1, NULL);
    sep = luaL_checklstring(L, 2, &sep_len);
    len = strlen(s);
    if (len == 0)
        return 0;
    end = s + len;
    p = strchr(s, *sep);
    if (p == NULL)
        p = end;
    lua_pushnumber(L, (lua_Number)strtod(s, NULL));
    if (p + sep_len < end) {
        lua_pushnumber(L, (lua_Number)strtod(p + sep_len, NULL));
        return 2;
    }
    return 1;
}

static int split_ss_array(lua_State *L)
{
    const char *s, *sep, *end, *p;
    size_t sep_len = 0;
    int index = 1;

    s = luaL_checklstring(L, 1, NULL);
    sep = luaL_checklstring(L, 2, &sep_len);
    lua_createtable(L, 2, 0);
    if (sep_len != 0) {
        end = s + strlen(s);
        p = strstr(s, sep);
        while (p != NULL) {
            lua_pushlstring(L, s, (size_t)(p - s));
            lua_rawseti(L, -2, index++);
            s = p + sep_len;
            p = strstr(s, sep);
        }
        lua_pushstring(L, s);
        lua_rawseti(L, -2, index);
    }
    return 1;
}

static int split_ii_array(lua_State *L)
{
    const char *s, *sep, *end, *p;
    size_t sep_len = 0, len;
    int index = 1;

    s = luaL_checklstring(L, 1, NULL);
    sep = luaL_checklstring(L, 2, &sep_len);
    lua_createtable(L, 2, 0);
    len = strlen(s);
    end = s + len;
    while (s < end) {
        p = strchr(s, *sep);
        if (p == NULL)
            p = end;
        lua_pushinteger(L, (lua_Integer)strtol(s, NULL, 10));
        lua_rawseti(L, -2, index++);
        s = p + sep_len;
    }
    return 1;
}

static int split_ff_array(lua_State *L)
{
    const char *s, *sep, *end, *p;
    size_t sep_len = 0, len;
    int index = 1;

    s = luaL_checklstring(L, 1, NULL);
    sep = luaL_checklstring(L, 2, &sep_len);
    lua_createtable(L, 2, 0);
    len = strlen(s);
    end = s + len;
    while (s < end) {
        p = strchr(s, *sep);
        if (p == NULL)
            p = end;
        lua_pushnumber(L, (lua_Number)strtod(s, NULL));
        lua_rawseti(L, -2, index++);
        s = p + sep_len;
    }
    return 1;
}

typedef enum split_map_kind {
    SPLIT_MAP_SS,
    SPLIT_MAP_IS,
    SPLIT_MAP_SI,
    SPLIT_MAP_SF,
    SPLIT_MAP_IF,
    SPLIT_MAP_II
} split_map_kind;

static void split_map_push_key(lua_State *L, split_map_kind kind,
                               const char *s, size_t len)
{
    if (kind == SPLIT_MAP_IS || kind == SPLIT_MAP_IF || kind == SPLIT_MAP_II)
        lua_pushinteger(L, (lua_Integer)strtol(s, NULL, 10));
    else
        lua_pushlstring(L, s, len);
}

static void split_map_push_value(lua_State *L, split_map_kind kind,
                                 const char *s, size_t len)
{
    if (kind == SPLIT_MAP_SI || kind == SPLIT_MAP_II)
        lua_pushinteger(L, (lua_Integer)strtol(s, NULL, 10));
    else if (kind == SPLIT_MAP_SF || kind == SPLIT_MAP_IF)
        lua_pushnumber(L, (lua_Number)strtod(s, NULL));
    else
        lua_pushlstring(L, s, len);
}

static int split_map(lua_State *L, split_map_kind kind)
{
    const char *s, *sep1, *sep2, *end, *p;
    size_t sep1_len = 0, sep2_len = 0, len;

    (void)sep2_len;
    s = luaL_checklstring(L, 1, NULL);
    sep1 = luaL_checklstring(L, 2, &sep1_len);
    sep2 = luaL_checklstring(L, 3, &sep2_len);
    lua_createtable(L, 0, 2);
    len = strlen(s);
    end = s + len;
    while (s < end) {
        size_t segment_len, i;
        p = strchr(s, *sep1);
        if (p == NULL)
            p = end;
        segment_len = (size_t)(p - s);
        for (i = 0; i < segment_len; ++i) {
            if (s[i] == *sep2) {
                size_t value_len = segment_len - i - 1;
                split_map_push_key(L, kind, s, i);
                split_map_push_value(L, kind, s + i + 1, value_len);
                lua_settable(L, -3);
            }
        }
        s = p + sep1_len;
    }
    return 1;
}

static int split_ss_map(lua_State *L) { return split_map(L, SPLIT_MAP_SS); }
static int split_is_map(lua_State *L) { return split_map(L, SPLIT_MAP_IS); }
static int split_si_map(lua_State *L) { return split_map(L, SPLIT_MAP_SI); }
static int split_sf_map(lua_State *L) { return split_map(L, SPLIT_MAP_SF); }
static int split_if_map(lua_State *L) { return split_map(L, SPLIT_MAP_IF); }
static int split_ii_map(lua_State *L) { return split_map(L, SPLIT_MAP_II); }

static int split_count(lua_State *L)
{
    const char *s, *sep, *p;
    size_t sep_len = 0;
    lua_Integer count = 1;

    if (lua_gettop(L) == 0 || !lua_isstring(L, 1) || !lua_isstring(L, 2))
        return 0;
    s = luaL_checklstring(L, 1, NULL);
    sep = luaL_checklstring(L, 2, &sep_len);
    p = strstr(s, sep);
    if (p != NULL) {
        do {
            ++count;
            p = strstr(p + sep_len, sep);
        } while (p != NULL);
    }
    lua_pushinteger(L, count);
    return 1;
}

static int split_index_array(lua_State *L)
{
    const char *s, *sep, *end, *p;
    size_t sep_len = 0, len;
    lua_Integer table_index = 1;

    s = luaL_checklstring(L, 1, NULL);
    sep = luaL_checklstring(L, 2, &sep_len);
    lua_createtable(L, 2, 0);
    len = strlen(s);
    end = s + len;
    while (s < end) {
        size_t segment_len, i;
        p = strchr(s, *sep);
        if (p == NULL)
            p = end;
        segment_len = (size_t)(p - s);
        for (i = 0; i < segment_len; ++i) {
            if (s[i] == '-') {
                long first = strtol(s, NULL, 10);
                long last = strtol(s + sep_len + i, NULL, 10);
                if (first <= last) {
                    long value;
                    for (value = first; value <= last; ++value) {
                        lua_pushinteger(L, (lua_Integer)table_index++);
                        lua_pushinteger(L, (lua_Integer)value);
                        lua_settable(L, -3);
                    }
                }
            }
        }
        s = p + sep_len;
    }
    return 1;
}

static int format_params(lua_State *L)
{
    size_t s_len = 0;
    const char *s = luaL_checklstring(L, 1, &s_len);
    lua_Integer n = luaL_checkinteger(L, 2);
    int limit;
    char current[FP_CAP];
    char work[FP_CAP];

    if (n < 0)
        limit = 0;
    else if (n > 20)
        limit = 20;
    else
        limit = (int)n;

    if (s_len >= FP_CAP) {
        lua_pushlstring(L, s, s_len);
        return 1;
    }

    memcpy(current, s, s_len);
    current[s_len] = '\0';

    for (int i = 0; i < limit; ++i) {
        char token[8];
        size_t token_len, arg_len = 0, current_len, occurrences = 0;
        const char *arg = lua_tolstring(L, i + 3, NULL);
        const char *p;

        snprintf(token, sizeof(token), "{%d}", i);
        token_len = strlen(token);
        if (arg == NULL)
            arg = "";
        arg_len = strlen(arg);
        current_len = strlen(current);

        p = strstr(current, token);
        while (p != NULL) {
            ++occurrences;
            p = strstr(p + token_len, token);
        }
        if (occurrences == 0)
            continue;

        {
            long long growth =
                (long long)occurrences * ((long long)arg_len - (long long)token_len);
            long long result_len = (long long)current_len + growth;
            if (result_len >= 0 && result_len + 1 < FP_CAP) {
                char *q = work;
                p = current;
                for (;;) {
                    const char *hit = strstr(p, token);
                    size_t prefix_len;
                    if (hit == NULL) {
                        strcpy(q, p);
                        break;
                    }
                    prefix_len = (size_t)(hit - p);
                    memcpy(q, p, prefix_len);
                    q += prefix_len;
                    memcpy(q, arg, arg_len);
                    q += arg_len;
                    p = hit + token_len;
                }
            } else {
                memcpy(work, current, FP_CAP - 1);
                work[FP_CAP - 1] = '\0';
            }
            strcpy(current, work);
        }
    }

    lua_pushlstring(L, current, strlen(current));
    return 1;
}

static const luaL_Reg split_methods[] = {
    {"split_ss", split_ss},
    {"split_ii", split_ii},
    {"split_ff", split_ff},
    {"split_ss_array", split_ss_array},
    {"split_ii_array", split_ii_array},
    {"split_ff_array", split_ff_array},
    {"split_ss_map", split_ss_map},
    {"split_is_map", split_is_map},
    {"split_si_map", split_si_map},
    {"split_sf_map", split_sf_map},
    {"split_if_map", split_if_map},
    {"split_ii_map", split_ii_map},
    {"split_count", split_count},
    {"split_index_array", split_index_array},
    {"format_params", format_params},
    {NULL, NULL}
};

void xlua_compat_open_split(lua_State *L)
{
    lua_getglobal(L, "string");
    luaL_setfuncs(L, split_methods, 0);
}
