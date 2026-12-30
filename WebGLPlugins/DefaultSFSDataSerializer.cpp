/*
 * Production-compatible SFS DefaultSFSDataSerializer.
 *
 * Structural reference: research/sfs-protocol-src/cleverfox/src/Protocol/
 * Serialization/DefaultSFSDataSerializer.cpp; exact wire order and singleton
 * semantics follow the production binary decompilation.
 */

#include "DefaultSFSDataSerializer.h"

const char *DefaultSFSDataSerializer::CLASS_MARKER_KEY = "$C";
const char *DefaultSFSDataSerializer::CLASS_FIELDS_KEY = "$F";
const char *DefaultSFSDataSerializer::FIELD_NAME_KEY = "N";
const char *DefaultSFSDataSerializer::FIELD_VALUE_KEY = "V";

DefaultSFSDataSerializer* DefaultSFSDataSerializer::Instance()
{
    static DefaultSFSDataSerializer* instance = 0;
    if (instance == 0)
        instance = new DefaultSFSDataSerializer();
    return instance;
}

DefaultSFSDataSerializer::DefaultSFSDataSerializer()
{
}

DefaultSFSDataSerializer::~DefaultSFSDataSerializer()
{
}

void DefaultSFSDataSerializer::EncodeSFSObjectKey(ByteArray *ba, const char *key)
{
    ba->WriteUTF(key);
}

ByteArray* DefaultSFSDataSerializer::AddData(ByteArray *buffer, ByteArray *newData)
{
    buffer->WriteBytes(newData->Bytes());
    return buffer;
}

void DefaultSFSDataSerializer::BinEncode_NULL(ByteArray *ba)
{
    ba->WriteByte(SFSDATATYPE_NULL);
}

void DefaultSFSDataSerializer::BinEncode_BOOL(ByteArray *ba, bool value)
{
    ba->WriteByte(SFSDATATYPE_BOOL);
    ba->WriteBool(value);
}

void DefaultSFSDataSerializer::BinEncode_BYTE(ByteArray *ba, unsigned char value)
{
    ba->WriteByte(SFSDATATYPE_BYTE);
    ba->WriteByte(value);
}

void DefaultSFSDataSerializer::BinEncode_SHORT(ByteArray *ba, short value)
{
    ba->WriteByte(SFSDATATYPE_SHORT);
    ba->WriteShort(value);
}

void DefaultSFSDataSerializer::BinEncode_INT(ByteArray *ba, int value)
{
    ba->WriteByte(SFSDATATYPE_INT);
    ba->WriteInt(value);
}

void DefaultSFSDataSerializer::BinEncode_LONG(ByteArray *ba, long long value)
{
    ba->WriteByte(SFSDATATYPE_LONG);
    ba->WriteLong(value);
}

void DefaultSFSDataSerializer::BinEncode_FLOAT(ByteArray *ba, float value)
{
    ba->WriteByte(SFSDATATYPE_FLOAT);
    ba->WriteFloat(value);
}

void DefaultSFSDataSerializer::BinEncode_DOUBLE(ByteArray *ba, double value)
{
    ba->WriteByte(SFSDATATYPE_DOUBLE);
    ba->WriteDouble(value);
}

void DefaultSFSDataSerializer::BinEncode_UTF_STRING(ByteArray *ba, const char *value)
{
    ba->WriteByte(SFSDATATYPE_UTF_STRING);
    ba->WriteUTF(value);
}

void DefaultSFSDataSerializer::BinEncode_TEXT(ByteArray *ba, const char *value)
{
    ba->WriteByte(SFSDATATYPE_TEXT);
    ba->WriteText(value);
}

void DefaultSFSDataSerializer::BinEncode_BOOL_ARRAY(ByteArray *ba, std::vector<bool>& values)
{
    ba->WriteByte(SFSDATATYPE_BOOL_ARRAY);
    ba->WriteShort(static_cast<short>(values.size()));
    for (size_t i = 0; i < values.size(); ++i)
        ba->WriteBool(values[i]);
}

void DefaultSFSDataSerializer::BinEncode_BYTE_ARRAY(ByteArray *ba, std::vector<unsigned char>& values)
{
    ba->WriteByte(SFSDATATYPE_BYTE_ARRAY);
    ba->WriteInt(static_cast<int>(values.size()));
    if (!values.empty())
        ba->WriteBytes(&values[0], static_cast<int>(values.size()));
}

void DefaultSFSDataSerializer::BinEncode_BYTE_ARRAY(ByteArray *ba, ByteArray *values)
{
    ba->WriteByte(SFSDATATYPE_BYTE_ARRAY);
    ba->WriteInt(static_cast<int>(values->Length()));
    ba->WriteBytes(values->Bytes());
}

void DefaultSFSDataSerializer::BinEncode_SHORT_ARRAY(ByteArray *ba, std::vector<short>& values)
{
    ba->WriteByte(SFSDATATYPE_SHORT_ARRAY);
    ba->WriteShort(static_cast<short>(values.size()));
    for (size_t i = 0; i < values.size(); ++i)
        ba->WriteShort(values[i]);
}

void DefaultSFSDataSerializer::BinEncode_INT_ARRAY(ByteArray *ba, std::vector<int>& values)
{
    ba->WriteByte(SFSDATATYPE_INT_ARRAY);
    ba->WriteShort(static_cast<short>(values.size()));
    for (size_t i = 0; i < values.size(); ++i)
        ba->WriteInt(values[i]);
}

void DefaultSFSDataSerializer::BinEncode_LONG_ARRAY(ByteArray *ba, std::vector<long long>& values)
{
    ba->WriteByte(SFSDATATYPE_LONG_ARRAY);
    ba->WriteShort(static_cast<short>(values.size()));
    for (size_t i = 0; i < values.size(); ++i)
        ba->WriteLong(values[i]);
}

void DefaultSFSDataSerializer::BinEncode_FLOAT_ARRAY(ByteArray *ba, std::vector<float>& values)
{
    ba->WriteByte(SFSDATATYPE_FLOAT_ARRAY);
    ba->WriteShort(static_cast<short>(values.size()));
    for (size_t i = 0; i < values.size(); ++i)
        ba->WriteFloat(values[i]);
}

void DefaultSFSDataSerializer::BinEncode_DOUBLE_ARRAY(ByteArray *ba, std::vector<double>& values)
{
    ba->WriteByte(SFSDATATYPE_DOUBLE_ARRAY);
    ba->WriteShort(static_cast<short>(values.size()));
    for (size_t i = 0; i < values.size(); ++i)
        ba->WriteDouble(values[i]);
}

void DefaultSFSDataSerializer::BinEncode_UTF_STRING_ARRAY(ByteArray *ba, std::vector<std::string>& values)
{
    ba->WriteByte(SFSDATATYPE_UTF_STRING_ARRAY);
    ba->WriteShort(static_cast<short>(values.size()));
    for (size_t i = 0; i < values.size(); ++i)
        ba->WriteUTF(values[i].c_str());
}
