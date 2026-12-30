#ifndef XLUA_LUA_SFS_DEFAULT_SFS_DATA_SERIALIZER_H
#define XLUA_LUA_SFS_DEFAULT_SFS_DATA_SERIALIZER_H

#include <string>
#include <vector>

#include "ByteArray.h"

class DefaultSFSDataSerializer {
public:
    static DefaultSFSDataSerializer* Instance();
    DefaultSFSDataSerializer();
    virtual ~DefaultSFSDataSerializer();

    static const char *CLASS_MARKER_KEY;
    static const char *CLASS_FIELDS_KEY;
    static const char *FIELD_NAME_KEY;
    static const char *FIELD_VALUE_KEY;

    void EncodeSFSObjectKey(ByteArray *ba, const char *key);
    ByteArray* AddData(ByteArray *buffer, ByteArray *newData);

    void BinEncode_NULL(ByteArray *ba);
    void BinEncode_BOOL(ByteArray *ba, bool value);
    void BinEncode_BYTE(ByteArray *ba, unsigned char value);
    void BinEncode_SHORT(ByteArray *ba, short value);
    void BinEncode_INT(ByteArray *ba, int value);
    void BinEncode_LONG(ByteArray *ba, long long value);
    void BinEncode_FLOAT(ByteArray *ba, float value);
    void BinEncode_DOUBLE(ByteArray *ba, double value);
    void BinEncode_UTF_STRING(ByteArray *ba, const char *value);
    void BinEncode_TEXT(ByteArray *ba, const char *value);

    void BinEncode_BOOL_ARRAY(ByteArray *ba, std::vector<bool>& values);
    void BinEncode_BYTE_ARRAY(ByteArray *ba, std::vector<unsigned char>& values);
    void BinEncode_BYTE_ARRAY(ByteArray *ba, ByteArray *values);
    void BinEncode_SHORT_ARRAY(ByteArray *ba, std::vector<short>& values);
    void BinEncode_INT_ARRAY(ByteArray *ba, std::vector<int>& values);
    void BinEncode_LONG_ARRAY(ByteArray *ba, std::vector<long long>& values);
    void BinEncode_FLOAT_ARRAY(ByteArray *ba, std::vector<float>& values);
    void BinEncode_DOUBLE_ARRAY(ByteArray *ba, std::vector<double>& values);
    void BinEncode_UTF_STRING_ARRAY(ByteArray *ba, std::vector<std::string>& values);
};

#endif /* XLUA_LUA_SFS_DEFAULT_SFS_DATA_SERIALIZER_H */
