/*
 * Production-compatible Lua <-> SFS binary serializer.
 *
 * Reconstructed from the Windows x64 production binary decompilation
 * (research/x64-sfs-lua-serializer-decompile.txt,
 *  research/x64-sfs-wrappers-decompile.txt,
 *  research/x64-sfs-pattern-scan.txt) with x86 DWARF cross-checks
 * (research/_LuaObjectToBinary.txt, research/_BinaryToLuaObject.txt,
 *  research/_DecodeSFSObject.txt).
 *
 * Production bugs and stack quirks are intentionally preserved:
 *   - Object2Binary leaks the dataHolder value when it is not a table
 *   - LuaObjectToBinary type 17 leaves Data on the stack on bad dataHolder,
 *     producing "invalid key to 'next'" in the caller's lua_next loop
 *   - array encode errors break leaving the failing element on the stack
 *   - LuaTable2MsgBinary uses an uninitialized 65536-byte stack buffer
 */

#define LUA_LIB 1

extern "C" {
#include "lua.h"
#include "lauxlib.h"
}

#include <stddef.h>
#include <string.h>
#include <exception>
#include <string>
#include <vector>

#include "compat_internal.h"
#include "ByteArray.h"
#include "DefaultSFSDataSerializer.h"

namespace {

struct LuaStackTable {
    lua_State* L;
    int index_;

    LuaStackTable(lua_State* L_, int index)
        : L(L_), index_(lua_absindex(L_, index)) {}

    int GetInt(const char *key)
    {
        int top = lua_gettop(L);
        int value = 0;
        lua_pushstring(L, key);
        lua_rawget(L, index_);
        if (lua_isinteger(L, -1))
            value = static_cast<int>(lua_tointeger(L, -1));
        lua_settop(L, top);
        return value;
    }

    long long GetLong(const char *key)
    {
        int top = lua_gettop(L);
        long long value = 0;
        lua_pushstring(L, key);
        lua_rawget(L, index_);
        if (lua_isinteger(L, -1))
            value = static_cast<long long>(lua_tointeger(L, -1));
        lua_settop(L, top);
        return value;
    }

    bool GetBool(const char *key)
    {
        int top = lua_gettop(L);
        bool value = false;
        lua_pushstring(L, key);
        lua_rawget(L, index_);
        if (lua_type(L, -1) == LUA_TBOOLEAN)
            value = lua_toboolean(L, -1) != 0;
        lua_settop(L, top);
        return value;
    }

    double GetDouble(const char *key)
    {
        int top = lua_gettop(L);
        double value = 0.0;
        lua_pushstring(L, key);
        lua_rawget(L, index_);
        if (lua_isnumber(L, -1))
            value = static_cast<double>(lua_tonumber(L, -1));
        lua_settop(L, top);
        return value;
    }

    void GetCString(const char *key, char *buffer, int max_size)
    {
        int top = lua_gettop(L);
        const char *src = "";
        lua_pushstring(L, key);
        lua_rawget(L, index_);
        if (lua_isstring(L, -1)) {
            const char *tmp = lua_tolstring(L, -1, NULL);
            if (tmp != NULL)
                src = tmp;
        }
        strncpy(buffer, src, static_cast<size_t>(max_size - 1));
        buffer[max_size - 1] = '\0';
        lua_settop(L, top);
    }

    std::string GetString(const char *key)
    {
        int top = lua_gettop(L);
        std::string value;
        lua_pushstring(L, key);
        lua_rawget(L, index_);
        if (lua_isstring(L, -1)) {
            size_t len = 0;
            const char *src = lua_tolstring(L, -1, &len);
            if (src != NULL)
                value.assign(src, len);
        }
        lua_settop(L, top);
        return value;
    }
};

/* Counts entries via lua_next without converting keys, so numeric keys are
 * still converted by lua_tolstring in the encoding loop and reproduce the
 * production "invalid key to 'next'" error. */
int CountTableEntries(lua_State* L, int index)
{
    int idx = lua_absindex(L, index);
    int top = lua_gettop(L);
    int count = 0;
    lua_pushnil(L);
    while (lua_next(L, idx) != 0) {
        ++count;
        lua_settop(L, -2); /* pop value, keep key */
    }
    lua_settop(L, top);
    return count;
}

void Object2Binary(ByteArray* ba, lua_State* L, int stack);
void LuaObjectToBinary(ByteArray* ba, lua_State* L, int stack);

void Object2Binary(ByteArray* ba, lua_State* L, int stack)
{
    int initialTop = lua_gettop(L);
    int tableIndex = lua_absindex(L, stack);
    DefaultSFSDataSerializer::Instance();

    lua_pushstring(L, "dataHolder");
    lua_rawget(L, tableIndex);
    if (lua_type(L, -1) != LUA_TTABLE) {
        xlua_compat_log_error("Object2Binary - dataHolder not table!");
        return; /* production stack leak: rawget result stays on the stack */
    }

    int holderIndex = lua_absindex(L, -1);
    int count = CountTableEntries(L, holderIndex);
    ba->WriteByte(SFSDATATYPE_SFS_OBJECT);
    ba->WriteShort(static_cast<short>(count));

    int topBeforeLoop = lua_gettop(L);
    lua_pushnil(L);
    while (lua_next(L, holderIndex) != 0) {
        if (!lua_isstring(L, -2) || lua_type(L, -1) != LUA_TTABLE) {
            xlua_compat_log_error("LuaSFSObjectToByteArray - data error!");
        } else {
            const char *key = lua_tolstring(L, -2, NULL);
            ba->WriteUTF(key);
            LuaObjectToBinary(ba, L, lua_gettop(L));
        }
        lua_settop(L, -2); /* pop value, keep key */
    }

    if (lua_gettop(L) != topBeforeLoop)
        xlua_compat_log_error("LuaSFSObjectToByteArray - stack error! (%d/%d)",
                              topBeforeLoop, lua_gettop(L));
    lua_settop(L, -2); /* pop dataHolder table */
    if (lua_gettop(L) != initialTop)
        xlua_compat_log_error("Object2Binary - stack error! (%d/%d)",
                              initialTop, lua_gettop(L));
}

void FillBoolArray(lua_State* L, int dataIndex, std::vector<bool>& values)
{
    int count = dataIndex != 0 ? static_cast<int>(lua_rawlen(L, dataIndex)) : 0;
    for (int i = 1; i <= count; ++i) {
        lua_pushnumber(L, static_cast<lua_Number>(i));
        lua_rawget(L, -2);
        if (lua_type(L, -1) != LUA_TBOOLEAN) {
            xlua_compat_log_error("TableToVectorBool - data error! (%d)", lua_type(L, -1));
            break;
        }
        values.push_back(lua_toboolean(L, -1) != 0);
        lua_settop(L, -2);
    }
}

template <typename T>
void FillIntegerArray(lua_State* L, int dataIndex, std::vector<T>& values, const char *errorFmt)
{
    int count = dataIndex != 0 ? static_cast<int>(lua_rawlen(L, dataIndex)) : 0;
    for (int i = 1; i <= count; ++i) {
        lua_pushnumber(L, static_cast<lua_Number>(i));
        lua_rawget(L, -2);
        if (!lua_isinteger(L, -1)) {
            xlua_compat_log_error(errorFmt, lua_type(L, -1));
            break; /* leave failing element on stack, matching production */
        }
        values.push_back(static_cast<T>(lua_tointeger(L, -1)));
        lua_settop(L, -2);
    }
}

template <typename T>
void FillNumberArray(lua_State* L, int dataIndex, std::vector<T>& values, const char *errorFmt)
{
    int count = dataIndex != 0 ? static_cast<int>(lua_rawlen(L, dataIndex)) : 0;
    for (int i = 1; i <= count; ++i) {
        lua_pushnumber(L, static_cast<lua_Number>(i));
        lua_rawget(L, -2);
        if (!lua_isnumber(L, -1)) {
            xlua_compat_log_error(errorFmt, lua_type(L, -1));
            break;
        }
        values.push_back(static_cast<T>(lua_tonumber(L, -1)));
        lua_settop(L, -2);
    }
}

void LuaObjectToBinary(ByteArray* ba, lua_State* L, int stack)
{
    DefaultSFSDataSerializer* serializer = DefaultSFSDataSerializer::Instance();
    int tableIndex = lua_absindex(L, stack);
    LuaStackTable lt(L, tableIndex);
    int type = lt.GetInt("Type");

    switch (type) {
    case SFSDATATYPE_NULL:
        serializer->BinEncode_NULL(ba);
        break;
    case SFSDATATYPE_BOOL:
        serializer->BinEncode_BOOL(ba, lt.GetBool("Data"));
        break;
    case SFSDATATYPE_BYTE:
        serializer->BinEncode_BYTE(ba, static_cast<unsigned char>(lt.GetInt("Data")));
        break;
    case SFSDATATYPE_SHORT:
        serializer->BinEncode_SHORT(ba, static_cast<short>(lt.GetInt("Data")));
        break;
    case SFSDATATYPE_INT:
        serializer->BinEncode_INT(ba, lt.GetInt("Data"));
        break;
    case SFSDATATYPE_LONG:
        serializer->BinEncode_LONG(ba, lt.GetLong("Data"));
        break;
    case SFSDATATYPE_FLOAT:
        serializer->BinEncode_FLOAT(ba, static_cast<float>(lt.GetDouble("Data")));
        break;
    case SFSDATATYPE_DOUBLE:
        serializer->BinEncode_DOUBLE(ba, lt.GetDouble("Data"));
        break;
    case SFSDATATYPE_UTF_STRING: {
        char buf[32767];
        lt.GetCString("Data", buf, static_cast<int>(sizeof(buf)));
        buf[sizeof(buf) - 1] = '\0';
        serializer->BinEncode_UTF_STRING(ba, buf);
        break;
    }
    case SFSDATATYPE_BOOL_ARRAY: {
        lua_pushstring(L, "Data");
        lua_rawget(L, tableIndex);
        int dataIndex = lua_type(L, -1) == LUA_TTABLE ? lua_absindex(L, -1) : 0;
        std::vector<bool> values;
        FillBoolArray(L, dataIndex, values);
        ba->WriteByte(SFSDATATYPE_BOOL_ARRAY);
        ba->WriteShort(static_cast<short>(values.size()));
        for (size_t i = 0; i < values.size(); ++i)
            ba->WriteBool(values[i]);
        lua_settop(L, -2);
        break;
    }
    case SFSDATATYPE_BYTE_ARRAY: {
        lua_pushstring(L, "Data");
        lua_rawget(L, tableIndex);
        int dataIndex = lua_type(L, -1) == LUA_TTABLE ? lua_absindex(L, -1) : 0;
        std::vector<unsigned char> values;
        FillIntegerArray<unsigned char>(L, dataIndex, values,
                                        "TableToVectorByte - data error! (%d)");
        ba->WriteByte(SFSDATATYPE_BYTE_ARRAY);
        ba->WriteInt(static_cast<int>(values.size()));
        if (!values.empty())
            ba->WriteBytes(&values[0], static_cast<int>(values.size()));
        lua_settop(L, -2);
        break;
    }
    case SFSDATATYPE_SHORT_ARRAY: {
        lua_pushstring(L, "Data");
        lua_rawget(L, tableIndex);
        int dataIndex = lua_type(L, -1) == LUA_TTABLE ? lua_absindex(L, -1) : 0;
        std::vector<short> values;
        FillIntegerArray<short>(L, dataIndex, values, "TableToVectorShort - data error! (%d)");
        ba->WriteByte(SFSDATATYPE_SHORT_ARRAY);
        ba->WriteShort(static_cast<short>(values.size()));
        for (size_t i = 0; i < values.size(); ++i)
            ba->WriteShort(values[i]);
        lua_settop(L, -2);
        break;
    }
    case SFSDATATYPE_INT_ARRAY: {
        lua_pushstring(L, "Data");
        lua_rawget(L, tableIndex);
        int dataIndex = lua_type(L, -1) == LUA_TTABLE ? lua_absindex(L, -1) : 0;
        std::vector<int> values;
        FillIntegerArray<int>(L, dataIndex, values, "TableToVectorInt - data error! (%d)");
        ba->WriteByte(SFSDATATYPE_INT_ARRAY);
        ba->WriteShort(static_cast<short>(values.size()));
        for (size_t i = 0; i < values.size(); ++i)
            ba->WriteInt(values[i]);
        lua_settop(L, -2);
        break;
    }
    case SFSDATATYPE_LONG_ARRAY: {
        lua_pushstring(L, "Data");
        lua_rawget(L, tableIndex);
        int dataIndex = lua_type(L, -1) == LUA_TTABLE ? lua_absindex(L, -1) : 0;
        std::vector<long long> values;
        FillIntegerArray<long long>(L, dataIndex, values, "TableToVectorLong - data error! (%d)");
        ba->WriteByte(SFSDATATYPE_LONG_ARRAY);
        ba->WriteShort(static_cast<short>(values.size()));
        for (size_t i = 0; i < values.size(); ++i)
            ba->WriteLong(values[i]);
        lua_settop(L, -2);
        break;
    }
    case SFSDATATYPE_FLOAT_ARRAY: {
        lua_pushstring(L, "Data");
        lua_rawget(L, tableIndex);
        int dataIndex = lua_type(L, -1) == LUA_TTABLE ? lua_absindex(L, -1) : 0;
        std::vector<float> values;
        FillNumberArray<float>(L, dataIndex, values, "TableToVectorFloat - data error! (%d)");
        ba->WriteByte(SFSDATATYPE_FLOAT_ARRAY);
        ba->WriteShort(static_cast<short>(values.size()));
        for (size_t i = 0; i < values.size(); ++i)
            ba->WriteFloat(values[i]);
        lua_settop(L, -2);
        break;
    }
    case SFSDATATYPE_DOUBLE_ARRAY: {
        lua_pushstring(L, "Data");
        lua_rawget(L, tableIndex);
        int dataIndex = lua_type(L, -1) == LUA_TTABLE ? lua_absindex(L, -1) : 0;
        std::vector<double> values;
        FillNumberArray<double>(L, dataIndex, values, "TableToVectorDouble - data error! (%d)");
        ba->WriteByte(SFSDATATYPE_DOUBLE_ARRAY);
        ba->WriteShort(static_cast<short>(values.size()));
        for (size_t i = 0; i < values.size(); ++i)
            ba->WriteDouble(values[i]);
        lua_settop(L, -2);
        break;
    }
    case SFSDATATYPE_UTF_STRING_ARRAY: {
        lua_pushstring(L, "Data");
        lua_rawget(L, tableIndex);
        int dataIndex = lua_type(L, -1) == LUA_TTABLE ? lua_absindex(L, -1) : 0;
        int count = dataIndex != 0 ? static_cast<int>(lua_rawlen(L, dataIndex)) : 0;
        ba->WriteByte(SFSDATATYPE_UTF_STRING_ARRAY);
        ba->WriteShort(static_cast<short>(count));
        for (int i = 1; i <= count; ++i) {
            lua_pushnumber(L, static_cast<lua_Number>(i));
            lua_rawget(L, -2);
            size_t len = 0;
            const char *s = "";
            if (lua_isstring(L, -1)) {
                const char *tmp = lua_tolstring(L, -1, &len);
                if (tmp != NULL)
                    s = tmp;
            } else {
                xlua_compat_log_error("TableToVectorString - data error! (%d)", lua_type(L, -1));
            }
            ba->WriteUTF(s, static_cast<int>(len));
            lua_settop(L, -2);
        }
        lua_settop(L, -2);
        break;
    }
    case SFSDATATYPE_SFS_ARRAY: {
        lua_pushstring(L, "Data");
        lua_rawget(L, tableIndex);
        int dataIndex = lua_type(L, -1) == LUA_TTABLE ? lua_absindex(L, -1) : 0;
        int expectedTop = lua_gettop(L);

        lua_pushstring(L, "dataHolder");
        lua_rawget(L, dataIndex);
        int holderIndex = lua_absindex(L, -1);
        bool holderIsTable = lua_type(L, -1) == LUA_TTABLE;

        if (holderIsTable) {
            int count = CountTableEntries(L, holderIndex);
            ba->WriteByte(SFSDATATYPE_SFS_ARRAY);
            ba->WriteShort(static_cast<short>(count));
            for (int i = 1; i <= count; ++i) {
                lua_pushnumber(L, static_cast<lua_Number>(i));
                lua_rawget(L, -2);
                if (lua_type(L, -1) != LUA_TTABLE) {
                    xlua_compat_log_error("LuaArray2Binary - data error!");
                    break;
                }
                LuaObjectToBinary(ba, L, lua_gettop(L));
                lua_settop(L, -2);
            }
            lua_settop(L, -2); /* pop dataHolder */
            if (lua_gettop(L) != expectedTop) {
                xlua_compat_log_error("LuaArray2Binary - stack error! (%d/%d)",
                                      expectedTop, lua_gettop(L));
                lua_settop(L, -2);
                return;
            }
        } else {
            xlua_compat_log_error("LuaArray2Binary - dataHolder not table!");
        }
        lua_settop(L, -2); /* pop Data; on bad holder this leaves Data leaked */
        break;
    }
    case SFSDATATYPE_SFS_OBJECT: {
        lua_pushstring(L, "Data");
        lua_rawget(L, tableIndex);
        int dataIndex = lua_type(L, -1) == LUA_TTABLE ? lua_gettop(L) : 0;
        Object2Binary(ba, L, dataIndex);
        lua_settop(L, -2);
        break;
    }
    case SFSDATATYPE_CLASS:
    default:
        ba->WriteByte(SFSDATATYPE_UTF_STRING);
        ba->WriteUTF("Not support!");
        xlua_compat_log_error("LuaObjectToBinary - data not support!");
        break;
    case SFSDATATYPE_TEXT: {
        std::string value = lt.GetString("Data");
        serializer->BinEncode_TEXT(ba, value.c_str());
        break;
    }
    }
    return;
}

int GetTypedArraySize(ByteArray* ba, short& size)
{
    ba->ReadShort(size);
    if (size < 0) {
        size = 0;
        xlua_compat_log_error("GetTypedArraySize - size error!!");
    }
    return static_cast<int>(size);
}

int DecodeSFSObject(ByteArray* ba, lua_State* L);
int BinaryToLuaObject(ByteArray* ba, lua_State* L);

int BinaryToLuaObject(ByteArray* ba, lua_State* L)
{
    int top = lua_gettop(L);
    unsigned char header = 0;
    ba->ReadByte(header);

    switch (header) {
    case SFSDATATYPE_NULL:
        lua_pushnil(L);
        break;
    case SFSDATATYPE_BOOL: {
        bool value = false;
        ba->ReadBool(value);
        lua_pushboolean(L, value ? 1 : 0);
        break;
    }
    case SFSDATATYPE_BYTE: {
        unsigned char value = 0;
        ba->ReadByte(value);
        lua_pushinteger(L, static_cast<lua_Integer>(value));
        break;
    }
    case SFSDATATYPE_SHORT: {
        short value = 0;
        ba->ReadShort(value);
        lua_pushinteger(L, static_cast<lua_Integer>(value));
        break;
    }
    case SFSDATATYPE_INT: {
        int value = 0;
        ba->ReadInt(value);
        lua_pushinteger(L, static_cast<lua_Integer>(value));
        break;
    }
    case SFSDATATYPE_LONG: {
        long long value = 0;
        ba->ReadLong(value);
        lua_pushinteger(L, static_cast<lua_Integer>(value));
        break;
    }
    case SFSDATATYPE_FLOAT: {
        float value = 0.0f;
        ba->ReadFloat(value);
        lua_pushnumber(L, static_cast<lua_Number>(value));
        break;
    }
    case SFSDATATYPE_DOUBLE: {
        double value = 0.0;
        ba->ReadDouble(value);
        lua_pushnumber(L, static_cast<lua_Number>(value));
        break;
    }
    case SFSDATATYPE_UTF_STRING: {
        const char *buf = NULL;
        int len = ba->FastReadUTF(&buf);
        lua_pushlstring(L, buf, static_cast<size_t>(len));
        break;
    }
    case SFSDATATYPE_BYTE_ARRAY: {
        char *buf = NULL;
        int len = ba->FastReadByteArray(&buf);
        lua_pushlstring(L, buf, static_cast<size_t>(len));
        break;
    }
    case SFSDATATYPE_BOOL_ARRAY: {
        short size = 0;
        int n = GetTypedArraySize(ba, size);
        lua_createtable(L, 0, 0);
        int tableIndex = lua_gettop(L);
        for (int i = 1; i <= n; ++i) {
            bool value = false;
            ba->ReadBool(value);
            lua_pushinteger(L, i);
            lua_pushboolean(L, value ? 1 : 0);
            lua_settable(L, tableIndex);
        }
        break;
    }
    case SFSDATATYPE_SHORT_ARRAY: {
        short size = 0;
        int n = GetTypedArraySize(ba, size);
        lua_createtable(L, 0, 0);
        int tableIndex = lua_gettop(L);
        for (int i = 1; i <= n; ++i) {
            short value = 0;
            ba->ReadShort(value);
            lua_pushinteger(L, i);
            lua_pushinteger(L, static_cast<lua_Integer>(value));
            lua_settable(L, tableIndex);
        }
        break;
    }
    case SFSDATATYPE_INT_ARRAY: {
        short size = 0;
        int n = GetTypedArraySize(ba, size);
        lua_createtable(L, 0, 0);
        int tableIndex = lua_gettop(L);
        for (int i = 1; i <= n; ++i) {
            int value = 0;
            ba->ReadInt(value);
            lua_pushinteger(L, i);
            lua_pushinteger(L, static_cast<lua_Integer>(value));
            lua_settable(L, tableIndex);
        }
        break;
    }
    case SFSDATATYPE_LONG_ARRAY: {
        short size = 0;
        int n = GetTypedArraySize(ba, size);
        lua_createtable(L, 0, 0);
        int tableIndex = lua_gettop(L);
        for (int i = 1; i <= n; ++i) {
            long long value = 0;
            ba->ReadLong(value);
            lua_pushinteger(L, i);
            lua_pushinteger(L, static_cast<lua_Integer>(value));
            lua_settable(L, tableIndex);
        }
        break;
    }
    case SFSDATATYPE_FLOAT_ARRAY: {
        short size = 0;
        int n = GetTypedArraySize(ba, size);
        lua_createtable(L, 0, 0);
        int tableIndex = lua_gettop(L);
        for (int i = 1; i <= n; ++i) {
            float value = 0.0f;
            ba->ReadFloat(value);
            lua_pushinteger(L, i);
            lua_pushnumber(L, static_cast<lua_Number>(value));
            lua_settable(L, tableIndex);
        }
        break;
    }
    case SFSDATATYPE_DOUBLE_ARRAY: {
        short size = 0;
        int n = GetTypedArraySize(ba, size);
        lua_createtable(L, 0, 0);
        int tableIndex = lua_gettop(L);
        for (int i = 1; i <= n; ++i) {
            double value = 0.0;
            ba->ReadDouble(value);
            lua_pushinteger(L, i);
            lua_pushnumber(L, static_cast<lua_Number>(value));
            lua_settable(L, tableIndex);
        }
        break;
    }
    case SFSDATATYPE_UTF_STRING_ARRAY: {
        short size = 0;
        int n = GetTypedArraySize(ba, size);
        lua_createtable(L, 0, 0);
        for (int i = 1; i <= n; ++i) {
            const char *buf = NULL;
            int len = ba->FastReadUTF(&buf);
            lua_pushinteger(L, i);
            lua_pushlstring(L, buf, static_cast<size_t>(len));
            lua_settable(L, -3);
        }
        break;
    }
    case SFSDATATYPE_SFS_ARRAY: {
        ba->Position(ba->Position() - 1);
        unsigned char arrayHeader = 0;
        ba->ReadByte(arrayHeader);
        if (arrayHeader != SFSDATATYPE_SFS_ARRAY) {
            xlua_compat_log_error("DecodeSFSArray - header error!");
            return -1;
        }
        short size = 0;
        ba->ReadShort(size);
        if (size < 0) {
            xlua_compat_log_error("DecodeSFSArray - size error!");
            return -1;
        }
        lua_createtable(L, static_cast<int>(size) + 1, 0);
        int tableTop = lua_gettop(L);
        for (int i = 1; i <= static_cast<int>(size); ++i) {
            lua_pushinteger(L, i);
            BinaryToLuaObject(ba, L);
            if (lua_type(L, -3) != LUA_TTABLE) {
                xlua_compat_log_error("DecodeSFSArray - some error occured!");
                break;
            }
            lua_rawset(L, -3);
        }
        if (lua_gettop(L) != tableTop) {
            xlua_compat_log_error("DecodeSFSArray - stack error!");
            lua_settop(L, tableTop);
        }
        if (lua_type(L, -1) != LUA_TTABLE) {
            xlua_compat_log_error("DecodeSFSArray - stack not a table! (%d)", lua_type(L, -1));
            return -1;
        }
        break;
    }
    case SFSDATATYPE_SFS_OBJECT:
    case SFSDATATYPE_CLASS:
        ba->Position(ba->Position() - 1);
        if (DecodeSFSObject(ba, L) < 0)
            return -1;
        break;
    case SFSDATATYPE_TEXT: {
        std::string value;
        ba->ReadText(value);
        lua_pushstring(L, value.c_str());
        break;
    }
    default:
        xlua_compat_log_error("BinaryToLuaObject - data not support!");
        lua_pushinteger(L, 0);
        break;
    }

    if (lua_gettop(L) != top + 1)
        xlua_compat_log_error("BinaryToLuaObject - stack error! (%d/%d)",
                              top + 1, lua_gettop(L));
    return 0;
}

int DecodeSFSObject(ByteArray* ba, lua_State* L)
{
    unsigned char header = 0;
    ba->ReadByte(header);
    if (header != SFSDATATYPE_SFS_OBJECT) {
        xlua_compat_log_error("DecodeSFSObject - header error!");
        return -1;
    }
    short size = 0;
    ba->ReadShort(size);
    if (size < 0) {
        xlua_compat_log_error("DecodeSFSObject - size error!");
        return -1;
    }

    lua_createtable(L, 0, static_cast<int>(size) + 1);
    int tableTop = lua_gettop(L);
    for (int i = 0; i < static_cast<int>(size); ++i) {
        const char *key = NULL;
        int len = ba->FastReadUTF(&key);
        lua_pushlstring(L, key, static_cast<size_t>(len));
        if (BinaryToLuaObject(ba, L) < 0) {
            xlua_compat_log_error("DecodeSFSObject - type error!");
            return -1;
        }
        if (lua_type(L, -3) != LUA_TTABLE) {
            xlua_compat_log_error("DecodeSFSObject - some error occured!");
            break;
        }
        lua_rawset(L, -3);
    }

    if (lua_gettop(L) != tableTop) {
        xlua_compat_log_error("DecodeSFSObject - stack error!");
        lua_settop(L, tableTop);
    }
    if (lua_type(L, -1) != LUA_TTABLE) {
        xlua_compat_log_error("DecodeSFSObject - stack not a table! (%d)", lua_type(L, -1));
        return -1;
    }
    return 0;
}

int StackTopToBin_Internal(lua_State* L, ByteArray* ba)
{
    DefaultSFSDataSerializer::Instance();
    lua_gettop(L);
    if (lua_type(L, -1) != LUA_TTABLE)
        return 0;
    const char *str = lua_tolstring(L, -2, NULL);
    if (str == NULL || *str == '\0')
        return 0;

    ba->WriteByte(SFSDATATYPE_SFS_OBJECT);
    ba->WriteShort(3);

    ba->WriteUTF("c");
    ba->WriteByte(SFSDATATYPE_BYTE);
    ba->WriteByte(1);

    ba->WriteUTF("a");
    ba->WriteByte(SFSDATATYPE_SHORT);
    ba->WriteShort(0x0d);

    ba->WriteUTF("p");
    ba->WriteByte(SFSDATATYPE_SFS_OBJECT);
    ba->WriteShort(3);

    ba->WriteUTF("c");
    ba->WriteByte(SFSDATATYPE_UTF_STRING);
    ba->WriteUTF(str);

    ba->WriteUTF("r");
    ba->WriteByte(SFSDATATYPE_INT);
    ba->WriteInt(-1);

    ba->WriteUTF("p");
    Object2Binary(ba, L, lua_gettop(L));

    std::vector<unsigned char>* buf = ba->Bytes();
    return buf != NULL ? static_cast<int>(buf->size()) : 0;
}

int lua_table2binary(lua_State* L)
{
    int top = lua_gettop(L);
    if (lua_type(L, 1) != LUA_TTABLE)
        return 1;
    int tableIndex = lua_absindex(L, -1);
    ByteArray ba;
    Object2Binary(&ba, L, tableIndex);
    if (lua_gettop(L) == top) {
        std::vector<unsigned char>* buf = ba.Bytes();
        if (buf != NULL && !buf->empty())
            lua_pushlstring(L, reinterpret_cast<const char *>(buf->data()), buf->size());
        else
            lua_pushlstring(L, "", 0);
    } else {
        lua_pushstring(L, "");
    }
    ba.Clear();
    return 1;
}

int lua_table2msgbinary(lua_State* L)
{
    char buffer[65536]; /* intentionally uninitialized, matching production */
    ByteArray ba;
    int retLen = StackTopToBin_Internal(L, &ba);
    std::vector<unsigned char>* buf = ba.Bytes();
    size_t size = buf != NULL ? buf->size() : 0;

    if (size < 0x10001) {
        if (size > 0)
            memcpy(buffer, buf->data(), size);
    }

    lua_pushlstring(L, buffer, static_cast<size_t>(retLen));
    ba.Clear();
    return 1;
}

int lua_binary2luatable(lua_State* L)
{
    if (lua_isstring(L, -1) == 0) {
        lua_createtable(L, 0, 0);
        return 1;
    }
    size_t len = 0;
    const char *buf = lua_tolstring(L, -1, &len);
    ByteArray ba(const_cast<char *>(buf), static_cast<int>(len));
    try {
        int ret = DecodeSFSObject(&ba, L);
        if (ret == -1) {
            xlua_compat_log_error("Binary2LuaTable - error!");
            lua_createtable(L, 0, 0);
        }
    } catch (const std::exception&) {
        xlua_compat_log_error("Binary2LuaTable - exception!");
        lua_createtable(L, 0, 0);
    }
    lua_gettop(L);
    ba.Clear();
    return 1;
}

} /* namespace */

extern "C" {

int BinToStackTable(lua_State* L, char *buffer, int length)
{
    ByteArray ba(buffer, length);
    try {
        int ret = DecodeSFSObject(&ba, L);
        if (ret == -1) {
            xlua_compat_log_error("BinToStackTable - error!");
            lua_createtable(L, 0, 0);
        }
    } catch (const std::exception&) {
        xlua_compat_log_error("BinToStackTable - exception!");
        lua_createtable(L, 0, 0);
    }
    lua_gettop(L);
    ba.Clear();
    return 1;
}

int StackTopToBin(lua_State* L, char *buffer, int length)
{
    ByteArray ba;
    int retLen = StackTopToBin_Internal(L, &ba);
    std::vector<unsigned char>* buf = ba.Bytes();
    size_t size = buf != NULL ? buf->size() : 0;
    if (static_cast<int>(size) <= length) {
        if (size > 0)
            memcpy(buffer, buf->data(), size);
    }
    ba.Clear();
    return retLen;
}

void* GetStackTopBufLen(lua_State* L, size_t *size)
{
    ByteArray ba;
    *size = static_cast<size_t>(StackTopToBin_Internal(L, &ba));
    std::vector<unsigned char>* result = ba.Fetch();
    return result;
}

int CopyAndFreeStackTopBuf(lua_State* L, void *ba_bytes, char *buffer, int length)
{
    (void)L;
    std::vector<unsigned char>* v = static_cast<std::vector<unsigned char>*>(ba_bytes);
    size_t size = v->size();
    if (static_cast<int>(size) <= length) {
        if (size > 0)
            memcpy(buffer, v->data(), size);
    }
    int ret = static_cast<int>(size);
    delete v;
    return ret;
}

void xlua_compat_register_sfs_cutils(lua_State* L)
{
    lua_pushcfunction(L, lua_table2binary);
    lua_setfield(L, -2, "LuaTable2Binary");
    lua_pushcfunction(L, lua_table2msgbinary);
    lua_setfield(L, -2, "LuaTable2MsgBinary");
    lua_pushcfunction(L, lua_binary2luatable);
    lua_setfield(L, -2, "Binary2LuaTable");
}

} /* extern "C" */
