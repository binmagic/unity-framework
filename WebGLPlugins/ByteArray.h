#ifndef XLUA_LUA_SFS_BYTE_ARRAY_H
#define XLUA_LUA_SFS_BYTE_ARRAY_H

#include <string>
#include <vector>
#include "SFSDataType.h"

class ByteArray {
public:
    ByteArray();
    ByteArray(void *data, int length);
    ~ByteArray();

    bool IsLittleEndian();
    std::vector<unsigned char>* Bytes();
    std::vector<unsigned char>* Fetch();
    void Clear();

    long Length();
    long Position();
    void Position(long value);
    long BytesAvailable();

    void CheckCompressedWrite();
    void CheckCompressedRead();
    void ReverseOrder(std::vector<unsigned char>& data);

    void WriteByte(SFSDataType tp);
    void WriteByte(unsigned char b);
    void WriteBytes(unsigned char *data, int size);
    void WriteBytes(std::vector<unsigned char> *data);
    void WriteBytes(std::vector<unsigned char> *data, long ofs, long count);
    void WriteBool(bool b);
    void WriteInt(int i);
    void WriteUShort(unsigned short us);
    void WriteShort(short s);
    void WriteLong(long long l);
    void WriteFloat(float f);
    void WriteDouble(double d);
    void WriteUTF(const char *str);
    void WriteUTF(const char *str, int len);
    void WriteText(const char *str);

    void ReadByte(unsigned char& value);
    void ReadBytes(long count, unsigned char *data);
    void ReadBool(bool& value);
    void ReadInt(int& value);
    void ReadUShort(unsigned short& value);
    void ReadShort(short& value);
    void ReadLong(long long& value);
    void ReadFloat(float& value);
    void ReadDouble(double& value);
    int ReadUTF(char *str, int len);
    int FastReadUTF(const char **buf);
    int FastReadByteArray(char **buf);
    void ReadUTF(std::string& value);
    void ReadText(std::string& value);

private:
    unsigned char ReadOneByte(long pos);

    std::vector<unsigned char>* buffer;
    long position;
    bool compressed;
};

#endif /* XLUA_LUA_SFS_BYTE_ARRAY_H */
