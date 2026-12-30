/*
 * XLua WebGL translation unit: zlib 1.3.1 (part 1).
 *
 * zlib 1.3.1 is ANSI C (zlib 1.2.11 uses K&R definitions that cannot compile
 * as C++), and its private headers (inflate.h / inftrees.h / ...) have no
 * include guards, so inflate.c / infback.c / inffast.c each need their own
 * translation unit. This file holds the rest.
 */

extern "C" {

#include "../../../WebGLPlugins/adler32.c"
#include "../../../WebGLPlugins/compress.c"
#include "../../../WebGLPlugins/crc32.c"
#include "../../../WebGLPlugins/deflate.c"
#include "../../../WebGLPlugins/trees.c"
#include "../../../WebGLPlugins/uncompr.c"
#include "../../../WebGLPlugins/zutil.c"
#include "../../../WebGLPlugins/inftrees.c"

} /* extern "C" */
