#ifndef XLUA_LUA_SFS_SFS_DATA_TYPE_H
#define XLUA_LUA_SFS_SFS_DATA_TYPE_H

/* Wire values are part of the SmartFoxServer 2X binary protocol.
 * Production xLua uses the global namespace (no Sfs2X::Entities::Data). */
enum SFSDataType {
    SFSDATATYPE_NULL             = 0,
    SFSDATATYPE_BOOL             = 1,
    SFSDATATYPE_BYTE             = 2,
    SFSDATATYPE_SHORT            = 3,
    SFSDATATYPE_INT              = 4,
    SFSDATATYPE_LONG             = 5,
    SFSDATATYPE_FLOAT            = 6,
    SFSDATATYPE_DOUBLE           = 7,
    SFSDATATYPE_UTF_STRING       = 8,
    SFSDATATYPE_BOOL_ARRAY       = 9,
    SFSDATATYPE_BYTE_ARRAY       = 10,
    SFSDATATYPE_SHORT_ARRAY      = 11,
    SFSDATATYPE_INT_ARRAY        = 12,
    SFSDATATYPE_LONG_ARRAY       = 13,
    SFSDATATYPE_FLOAT_ARRAY      = 14,
    SFSDATATYPE_DOUBLE_ARRAY     = 15,
    SFSDATATYPE_UTF_STRING_ARRAY = 16,
    SFSDATATYPE_SFS_ARRAY        = 17,
    SFSDATATYPE_SFS_OBJECT       = 18,
    SFSDATATYPE_CLASS            = 19,
    SFSDATATYPE_TEXT             = 20
};

#endif
