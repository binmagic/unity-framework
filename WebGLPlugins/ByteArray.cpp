/*
 * Production-compatible SFS ByteArray.
 *
 * Behavior is reconstructed from the Windows x64 production binary
 * (research/x64-sfs-bytearray-decompile.txt,
 *  research/x64-sfs-bytearray-decompile2.txt,
 *  research/x64-sfs-pattern-scan.txt,
 *  research/x86-sfs-missing-methods-current.txt).
 * Deliberate production quirks (zero-filled out-of-range reads, position
 * advancement on failure, empty destructor, misspelled error strings,
 * hand-rolled IEEE754 bit parsing) are preserved.
 */

#include <math.h>
#include <stdexcept>
#include <string.h>

#include "ByteArray.h"
#include "compat_internal.h"

namespace {

void ThrowVectorSubscript()
{
    throw std::out_of_range("vector<T> subscript");
}

} /* namespace */

ByteArray::ByteArray()
    : buffer(new std::vector<unsigned char>()), position(0), compressed(false)
{
    buffer->reserve(128);
}

ByteArray::ByteArray(void *data, int length)
    : buffer(new std::vector<unsigned char>()), position(0), compressed(false)
{
    if (data != 0 && length > 0) {
        const unsigned char *begin = static_cast<const unsigned char *>(data);
        buffer->assign(begin, begin + length);
    }
}

/* Production destructor is an empty body; ownership is released by Clear()
 * (and by Fetch()/CopyAndFreeStackTopBuf across the C ABI). */
ByteArray::~ByteArray()
{
}

bool ByteArray::IsLittleEndian()
{
    return true;
}

std::vector<unsigned char>* ByteArray::Bytes()
{
    return buffer;
}

std::vector<unsigned char>* ByteArray::Fetch()
{
    std::vector<unsigned char>* result = buffer;
    buffer = 0;
    return result;
}

void ByteArray::Clear()
{
    if (buffer != 0) {
        delete buffer;
        buffer = 0;
    }
}

long ByteArray::Length()
{
    return buffer != 0 ? static_cast<long>(buffer->size()) : 0;
}

long ByteArray::Position()
{
    return position;
}

void ByteArray::Position(long value)
{
    position = value;
}

long ByteArray::BytesAvailable()
{
    long size = static_cast<long>(buffer->size());
    long val = size - position;
    if (val < 0)
        val = 0;
    if (static_cast<unsigned long>(position) > static_cast<unsigned long>(size))
        val = 0;
    return val;
}

void ByteArray::CheckCompressedWrite()
{
}

void ByteArray::CheckCompressedRead()
{
}

void ByteArray::ReverseOrder(std::vector<unsigned char>& data)
{
    size_t left = 0;
    size_t right = data.size();
    while (left < right) {
        --right;
        if (left >= right)
            break;
        unsigned char tmp = data[left];
        data[left] = data[right];
        data[right] = tmp;
        ++left;
    }
}

void ByteArray::WriteByte(SFSDataType tp)
{
    WriteByte(static_cast<unsigned char>(tp));
}

void ByteArray::WriteByte(unsigned char b)
{
    buffer->push_back(b);
}

void ByteArray::WriteBytes(unsigned char *data, int size)
{
    if (data != 0 && size > 0)
        buffer->insert(buffer->end(), data, data + size);
}

void ByteArray::WriteBytes(std::vector<unsigned char> *data)
{
    if (data != 0)
        buffer->insert(buffer->end(), data->begin(), data->end());
}

void ByteArray::WriteBytes(std::vector<unsigned char> *data, long ofs, long count)
{
    if (data != 0)
        buffer->insert(buffer->end(), data->begin() + ofs, data->begin() + ofs + count);
}

void ByteArray::WriteBool(bool b)
{
    WriteByte(static_cast<unsigned char>(b ? 1 : 0));
}

void ByteArray::WriteInt(int i)
{
    WriteByte(static_cast<unsigned char>((static_cast<unsigned int>(i) >> 24) & 0xff));
    WriteByte(static_cast<unsigned char>((static_cast<unsigned int>(i) >> 16) & 0xff));
    WriteByte(static_cast<unsigned char>((static_cast<unsigned int>(i) >> 8) & 0xff));
    WriteByte(static_cast<unsigned char>(static_cast<unsigned int>(i) & 0xff));
}

void ByteArray::WriteUShort(unsigned short us)
{
    WriteByte(static_cast<unsigned char>((us >> 8) & 0xff));
    WriteByte(static_cast<unsigned char>(us & 0xff));
}

void ByteArray::WriteShort(short s)
{
    WriteUShort(static_cast<unsigned short>(s));
}

void ByteArray::WriteLong(long long l)
{
    unsigned long long ul = static_cast<unsigned long long>(l);
    for (int shift = 56; shift >= 0; shift -= 8)
        WriteByte(static_cast<unsigned char>((ul >> shift) & 0xff));
}

void ByteArray::WriteFloat(float f)
{
    unsigned int bits = 0;
    memcpy(&bits, &f, sizeof(bits));
    WriteInt(static_cast<int>(bits));
}

void ByteArray::WriteDouble(double d)
{
    unsigned long long bits = 0;
    memcpy(&bits, &d, sizeof(bits));
    WriteLong(static_cast<long long>(bits));
}

void ByteArray::WriteUTF(const char *str)
{
    WriteUTF(str, -1);
}

void ByteArray::WriteUTF(const char *str, int len)
{
    if (len < 0) {
        size_t size = strlen(str);
        len = 0x7fff;
        if (static_cast<int>(size) < 0x8000)
            len = static_cast<int>(size);
    }
    unsigned short ulen = static_cast<unsigned short>(len);
    WriteByte(static_cast<unsigned char>(ulen >> 8));
    WriteByte(static_cast<unsigned char>(ulen & 0xff));
    if (len > 0 && str != 0) {
        const unsigned char *begin = reinterpret_cast<const unsigned char *>(str);
        buffer->insert(buffer->end(), begin, begin + len);
    }
}

void ByteArray::WriteText(const char *str)
{
    int len = static_cast<int>(strlen(str));
    WriteInt(len);
    if (len > 0) {
        const unsigned char *begin = reinterpret_cast<const unsigned char *>(str);
        buffer->insert(buffer->end(), begin, begin + len);
    }
}

unsigned char ByteArray::ReadOneByte(long pos)
{
    if (pos < 0 || static_cast<unsigned long>(pos) >= buffer->size()) {
        xlua_compat_log_error("ByteArray::ReadBytes - pos error! (%d/%d)",
                              static_cast<int>(pos), static_cast<int>(buffer->size()));
        return 0;
    }
    return (*buffer)[static_cast<size_t>(pos)];
}

void ByteArray::ReadByte(unsigned char& value)
{
    long old = position;
    position = old + 1;
    if (old < 0 || static_cast<unsigned long>(old) >= buffer->size())
        ThrowVectorSubscript();
    value = (*buffer)[static_cast<size_t>(old)];
}

void ByteArray::ReadBytes(long count, unsigned char *data)
{
    long start = position;
    for (long i = 0; i < count; ++i) {
        long pos = start + i;
        if (pos < 0 || static_cast<unsigned long>(pos) >= buffer->size()) {
            xlua_compat_log_error("ByteArray::ReadBytes - pos error! (%d/%d)",
                                  static_cast<int>(pos), static_cast<int>(buffer->size()));
            data[i] = 0;
        } else {
            data[i] = (*buffer)[static_cast<size_t>(pos)];
        }
    }
    position = start + count;
}

void ByteArray::ReadBool(bool& value)
{
    unsigned char b = 0;
    ReadByte(b);
    value = (b == 1);
}

void ByteArray::ReadUShort(unsigned short& value)
{
    long old = position;
    unsigned char b0 = ReadOneByte(old);
    unsigned char b1 = ReadOneByte(old + 1);
    position = old + 2;
    value = static_cast<unsigned short>((static_cast<unsigned int>(b0) << 8) | b1);
}

void ByteArray::ReadShort(short& value)
{
    unsigned short us = 0;
    ReadUShort(us);
    value = static_cast<short>(us);
}

void ByteArray::ReadInt(int& value)
{
    long old = position;
    unsigned int v = 0;
    for (int i = 0; i < 4; ++i)
        v = (v << 8) | static_cast<unsigned int>(ReadOneByte(old + i));
    position = old + 4;
    value = static_cast<int>(v);
}

void ByteArray::ReadLong(long long& value)
{
    long old = position;
    unsigned long long v = 0;
    for (int i = 0; i < 8; ++i)
        v = (v << 8) | static_cast<unsigned long long>(ReadOneByte(old + i));
    position = old + 8;
    value = static_cast<long long>(v);
}

void ByteArray::ReadFloat(float& value)
{
    long old = position;
    unsigned char b[4];
    for (int i = 0; i < 4; ++i)
        b[i] = ReadOneByte(old + i);
    position = old + 4;

    unsigned int bits = (static_cast<unsigned int>(b[0]) << 24) |
                        (static_cast<unsigned int>(b[1]) << 16) |
                        (static_cast<unsigned int>(b[2]) << 8) |
                        static_cast<unsigned int>(b[3]);
    int sign = ((b[0] >> 7) ^ 1) * 2 - 1;
    float frac = 0.0f;
    for (int i = 0; i < 23; ++i) {
        double w = ldexp(1.0, -1 - i);
        int bit = static_cast<int>((bits >> (22 - i)) & 1u);
        frac = frac + static_cast<float>(w) * static_cast<float>(bit);
    }
    int exponent = static_cast<int>(((bits >> 15) & 0xffu) - 0x7fu);
    double scale = ldexp(1.0, exponent);
    value = static_cast<float>(scale) * static_cast<float>(sign) *
            static_cast<float>(static_cast<double>(frac) + 1.0);
}

void ByteArray::ReadDouble(double& value)
{
    long old = position;
    unsigned char b[8];
    for (int i = 0; i < 8; ++i)
        b[i] = ReadOneByte(old + i);
    position = old + 8;

    unsigned long long bits = 0;
    for (int i = 0; i < 8; ++i)
        bits = (bits << 8) | static_cast<unsigned long long>(b[i]);
    int sign = (static_cast<signed char>(b[0]) < 0) ? -1 : 1;
    double frac = 0.0;
    for (int i = 0; i < 52; ++i) {
        double w = ldexp(1.0, -1 - i);
        int bit = static_cast<int>((bits >> (51 - i)) & 1ull);
        frac = frac + w * static_cast<double>(bit);
    }
    int exponent = static_cast<int>(((bits >> 52) & 0x7ffull) - 0x3ffull);
    value = ldexp(1.0, exponent) * static_cast<double>(sign) * (frac + 1.0);
}

int ByteArray::ReadUTF(char *str, int len)
{
    long old = position;
    unsigned int hi = static_cast<unsigned int>(ReadOneByte(old)) << 8;
    unsigned int lo = static_cast<unsigned int>(ReadOneByte(old + 1));
    position = old + 2;
    unsigned int size = hi | lo;
    if (size > 0x7ffe)
        xlua_compat_log_error("ByteArray::ReadUTF - size error0 (%d)!", static_cast<int>(size));
    if (len < static_cast<int>(size))
        size = static_cast<unsigned int>(len);
    unsigned int copySize = size & 0xffffu;
    if (static_cast<short>(size) != 0) {
        for (unsigned int i = 0; i < copySize; ++i) {
            long pos = position + static_cast<long>(i);
            if (pos < 0 || static_cast<unsigned long>(pos) >= buffer->size())
                ThrowVectorSubscript();
            str[i] = static_cast<char>((*buffer)[static_cast<size_t>(pos)]);
        }
    }
    position += static_cast<long>(copySize);
    return static_cast<int>(copySize);
}

int ByteArray::FastReadUTF(const char **buf)
{
    long old = position;
    unsigned int hi = static_cast<unsigned int>(ReadOneByte(old)) << 8;
    unsigned int lo = static_cast<unsigned int>(ReadOneByte(old + 1));
    position = old + 2;
    unsigned int size = hi | lo;
    if (size > 0x7ffe)
        xlua_compat_log_error("ByteArray::FastReadUTF - size error(%d)!", static_cast<int>(size));
    *buf = reinterpret_cast<const char *>(buffer->data()) + position;
    position += static_cast<long>(size);
    return static_cast<int>(size);
}

int ByteArray::FastReadByteArray(char **buf)
{
    long old = position;
    unsigned int v = 0;
    for (int i = 0; i < 4; ++i)
        v = (v << 8) | static_cast<unsigned int>(ReadOneByte(old + i));
    position = old + 4;
    int size = static_cast<int>(v);
    if (size < 0)
        xlua_compat_log_error("ByteArray::FastReadUTF - size error(%d)!", size);
    *buf = reinterpret_cast<char *>(buffer->data()) + position;
    position += size;
    return size;
}

void ByteArray::ReadUTF(std::string& value)
{
    long old = position;
    unsigned int hi = static_cast<unsigned int>(ReadOneByte(old)) << 8;
    unsigned int lo = static_cast<unsigned int>(ReadOneByte(old + 1));
    position = old + 2;
    unsigned int size = hi | lo;
    if (size >= 0x7fff)
        xlua_compat_log_error("ByteArray::ReadUTF - size error(%d)!", static_cast<int>(size));

    char *s = new char[size + 1];
    if (static_cast<short>(size) != 0) {
        for (unsigned int i = 0; i < size; ++i) {
            long pos = position + static_cast<long>(i);
            if (pos < 0 || static_cast<unsigned long>(pos) >= buffer->size()) {
                delete[] s;
                ThrowVectorSubscript();
            }
            s[i] = static_cast<char>((*buffer)[static_cast<size_t>(pos)]);
        }
    }
    s[size] = '\0';
    value.assign(s, strlen(s));
    delete[] s;
    position += static_cast<long>(size);
}

void ByteArray::ReadText(std::string& value)
{
    long old = position;
    unsigned int v = 0;
    for (int i = 0; i < 4; ++i)
        v = (v << 8) | static_cast<unsigned int>(ReadOneByte(old + i));
    position = old + 4;
    int size = static_cast<int>(v);
    int allocSize = -2;
    if (size > -3)
        allocSize = size;
    char *s = new char[allocSize + 1];
    if (size > 0) {
        for (int i = 0; i < size; ++i) {
            long pos = position + i;
            if (pos < 0 || static_cast<unsigned long>(pos) >= buffer->size()) {
                delete[] s;
                ThrowVectorSubscript();
            }
            s[i] = static_cast<char>((*buffer)[static_cast<size_t>(pos)]);
        }
    }
    s[size] = '\0';
    value.assign(s, strlen(s));
    delete[] s;
    position += size;
}
