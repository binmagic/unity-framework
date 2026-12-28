#!/usr/bin/env python3
"""[POS]: R1 符号体检（Docs/platform_build_config_design.md §7 第 10 条）

背景：TapTap 插件用 `-s ERROR_ON_UNDEFINED_SYMBOLS=0` 绕过链接，缺失的自定义 XLua C 扩展
（cutils / pbnode / protobuf / rapidjson / lpeg / mpack / split / native）不会在链接期报错，
但会变成 wasm 的 import 项 —— 运行时一调用对应 luaopen_* 就崩。其余三端无此豁免，链接直接失败。

本脚本纯 Python 解析 wasm 二进制的 import 段（不需要 emcc / wasm-objdump / llvm-nm），
列出所有 import 符号并判定哪些是「本该静态链接却缺失」的符号。

判定规则：
- `luaopen_*`：XLua 自定义 C 扩展的注册入口，缺失即 R1 未修复（硬错误）
- 其它 `env` 导入按 emscripten 运行时 / 平台 SDK 白名单归类，只做统计

用法：
  Tools/wasm_symbol_check.py <wasm 或产物目录> [--json <out>] [--quiet]
  Tools/wasm_symbol_check.py ../TapTapBuild --json ../TapTapBuild/symbol-report.json

退出码：0 = 未发现缺失扩展；1 = 发现 luaopen_* 缺失；2 = 参数/解析错误
"""

import argparse
import json
import os
import sys

# 已知缺失的自定义 XLua C 扩展（WebGLPlugins/README.md 记录）
KNOWN_MISSING_EXTENSIONS = [
    "cutils", "pbnode", "protobuf", "rapidjson", "lpeg", "mpack", "split", "native",
]

# 项目自定义的 XLua 辅助符号前缀：WebGLPlugins/xlua.c（上游 xLua）里没有这些，
# 一旦出现在 import 段就说明母工程的自定义实现没被链接进来
CUSTOM_XLUA_PREFIXES = ("xluaL_",)

# protobuf / pbnode 扩展的内部符号：luaopen_pb / luaopen_pbnode 缺失时，
# 它们引用的 pbn_* / loadPbSchemeBinary 也一并变成 import（同一批缺失源码）
CUSTOM_PROTOBUF_SYMBOLS = ("loadPbSchemeBinary",)
CUSTOM_PROTOBUF_PREFIXES = ("pbn_",)

# emscripten / WASI 运行时符号前缀或全名，出现在 import 段属正常
RUNTIME_PREFIXES = (
    "emscripten_", "__syscall", "__cxa", "__resume", "__stack", "__memory", "__table",
    "__indirect", "__assert", "__errno", "__environ", "__ist", "__was", "__wasi",
    "invoke_", "llvm_", "_ZN", "_Z", "setTempRet0", "getTempRet0",
    # WebGL / 图形与 Unity WebGL 运行时桥接
    "gl", "JS_", "AVPPlayer",
)
RUNTIME_EXACT = {
    "abort", "exit", "environ", "malloc", "free", "realloc", "calloc",
    "memcpy", "memset", "memmove", "strlen", "strcmp", "strcpy", "strncpy", "strcat",
    "sprintf", "snprintf", "printf", "fprintf", "fopen", "fclose", "fread", "fwrite",
    "fseek", "ftell", "fflush", "fgets", "fputs", "puts", "putchar", "getchar",
    "open", "close", "read", "write", "lseek", "stat", "fstat", "unlink", "mkdir",
    "rmdir", "rename", "getcwd", "chdir", "access", "usleep", "nanosleep",
    "rand", "srand", "atoi", "atof", "strtol", "strtod", "strtoul", "qsort",
    "bsearch", "abs", "labs", "toupper", "tolower", "isalpha", "isdigit", "isspace",
    "strchr", "strstr", "strrchr", "strdup", "strndup", "strerror", "perror",
    "remove", "system", "signal", "raise", "strftime", "getaddrinfo", "getnameinfo",
    "clock", "time", "getenv", "setenv", "unsetenv", "fd_write", "fd_read",
    "fd_close", "fd_seek", "fd_fdstat_get", "proc_exit", "random_get",
}


def uleb(data, i):
    """读一个 unsigned LEB128，返回 (值, 新偏移)"""
    result = 0
    shift = 0
    while True:
        if i >= len(data):
            raise ValueError("LEB128 越界")
        b = data[i]
        i += 1
        result |= (b & 0x7F) << shift
        shift += 7
        if not (b & 0x80):
            return result, i


def parse_imports(path):
    """解析 wasm 的 import 段，返回 {模块名: [符号名...]}"""
    with open(path, "rb") as f:
        data = f.read()
    if data[:4] != b"\x00asm":
        raise ValueError("不是 wasm 文件（magic 不符）: %s" % path)

    pos = 8
    while pos < len(data):
        section_id = data[pos]
        pos += 1
        size, pos = uleb(data, pos)
        if section_id == 2:  # import section
            count, i = uleb(data, pos)
            modules = {}
            for _ in range(count):
                mlen, i = uleb(data, i)
                module = data[i:i + mlen].decode("utf-8", "replace")
                i += mlen
                nlen, i = uleb(data, i)
                name = data[i:i + nlen].decode("utf-8", "replace")
                i += nlen
                kind = data[i]
                i += 1
                if kind == 0:  # func
                    _, i = uleb(data, i)
                elif kind == 1:  # table
                    i += 1  # reftype
                    limit = data[i]
                    i += 1
                    _, i = uleb(data, i)
                    if limit == 1:
                        _, i = uleb(data, i)
                elif kind == 2:  # mem
                    limit = data[i]
                    i += 1
                    _, i = uleb(data, i)
                    if limit == 1:
                        _, i = uleb(data, i)
                elif kind == 3:  # global
                    i += 2  # valtype + mutability
                else:
                    raise ValueError("未知 import kind=%d" % kind)
                modules.setdefault(module, []).append(name)
            return modules
        pos += size
    return {}


def classify(symbol):
    """返回 (类别, 说明)。类别：missing_extension / runtime / platform_sdk / other"""
    if symbol.startswith("luaopen_"):
        ext = symbol[len("luaopen_"):]
        if ext in KNOWN_MISSING_EXTENSIONS:
            return "missing_extension", "XLua 自定义扩展 %s 的注册入口未静态链接（R1）" % ext
        return "missing_extension", "未知的 luaopen_%s，同样属于未链接的 C 扩展" % ext
    if symbol.startswith(CUSTOM_XLUA_PREFIXES):
        return "missing_extension", "项目自定义 XLua 辅助符号，WebGLPlugins/xlua.c 中不存在，母工程实现未链接"
    if symbol in CUSTOM_PROTOBUF_SYMBOLS or symbol.startswith(CUSTOM_PROTOBUF_PREFIXES):
        return "missing_extension", "protobuf/pbnode 扩展内部符号，随 luaopen_pb/luaopen_pbnode 一并缺失"
    if symbol in RUNTIME_EXACT or symbol.startswith(RUNTIME_PREFIXES):
        return "runtime", "emscripten / WASI / WebGL 运行时"
    if symbol.startswith(("TJ", "Tap_")):
        return "platform_sdk", "TapTap 小游戏 SDK JS 桥接"
    if symbol.startswith(("wx", "tt", "gamebox")):
        return "platform_sdk", "小游戏平台 API 桥接"
    if symbol.startswith("ws_"):
        return "platform_sdk", "WebSocket jslib 桥接（WeChatJsLib.jslib）"
    return "other", "未归类"


def find_wasm_files(target):
    if os.path.isfile(target):
        return [target]
    found = []
    for root, _dirs, files in os.walk(target):
        for name in files:
            if name.endswith(".wasm"):
                found.append(os.path.join(root, name))
    return sorted(found)


def main():
    ap = argparse.ArgumentParser(description="wasm import 段符号体检（R1）")
    ap.add_argument("target", help="wasm 文件或产物目录")
    ap.add_argument("--json", dest="json_out", help="把报告写成 JSON")
    ap.add_argument("--quiet", action="store_true", help="只输出结论")
    args = ap.parse_args()

    wasm_files = find_wasm_files(args.target)
    if not wasm_files:
        print("[symbol-check] 在 %s 下找不到未压缩的 .wasm 文件" % args.target, file=sys.stderr)
        print("[symbol-check] 提示：产物里的 wasm 多为 .wasm.br，需先解压；"
              "Unity WebGL 原始构建目录（webgl/Build/*.wasm）通常保留未压缩版本", file=sys.stderr)
        return 2

    report = {"target": os.path.abspath(args.target), "files": [], "missing": [], "summary": {}}
    total_missing = []

    for path in wasm_files:
        try:
            modules = parse_imports(path)
        except Exception as e:  # noqa: BLE001
            print("[symbol-check] 解析失败 %s: %s" % (path, e), file=sys.stderr)
            return 2

        buckets = {"missing_extension": [], "runtime": [], "platform_sdk": [], "other": []}
        for module, symbols in modules.items():
            for sym in symbols:
                if module != "env" and not sym.startswith("luaopen_"):
                    # 非 env 模块（如 wasi_snapshot_preview1）整体按运行时处理
                    buckets["runtime"].append("%s::%s" % (module, sym))
                    continue
                kind, _note = classify(sym)
                buckets[kind].append(sym)

        missing = sorted(set(buckets["missing_extension"]))
        total_missing.extend(missing)
        file_entry = {
            "path": os.path.abspath(path),
            "imports_total": sum(len(v) for v in modules.values()),
            "counts": {k: len(set(v)) for k, v in buckets.items()},
            "missing_extensions": missing,
        }
        report["files"].append(file_entry)

        if not args.quiet:
            print("== %s" % path)
            print("   import 总数 %d（去重后 runtime=%d platform_sdk=%d other=%d missing=%d）" % (
                file_entry["imports_total"],
                file_entry["counts"]["runtime"],
                file_entry["counts"]["platform_sdk"],
                file_entry["counts"]["other"],
                file_entry["counts"]["missing_extension"],
            ))

    unique_missing = sorted(set(total_missing))
    report["missing"] = unique_missing
    report["summary"] = {
        "files_scanned": len(wasm_files),
        "missing_extension_count": len(unique_missing),
        "r1_resolved": len(unique_missing) == 0,
    }

    if not args.quiet:
        print()
    if unique_missing:
        print("[symbol-check] R1 未解决：以下 XLua C 扩展/辅助符号未静态链接，运行时调用即崩")
        for sym in unique_missing:
            if sym.startswith("luaopen_"):
                ext = sym[len("luaopen_"):]
                print("   - %s（扩展 %s，源码需按 WebGLPlugins/README.md 从母工程补齐）" % (sym, ext))
            elif sym.startswith(CUSTOM_XLUA_PREFIXES):
                print("   - %s（项目自定义 XLua 辅助符号，WebGLPlugins/xlua.c 无此实现）" % sym)
            else:
                print("   - %s（protobuf/pbnode 扩展内部符号，随 luaopen_pb 一并缺失）" % sym)
    else:
        print("[symbol-check] 未发现缺失的 luaopen_* 扩展，R1 已解决")

    if args.json_out:
        with open(args.json_out, "w", encoding="utf-8") as f:
            json.dump(report, f, ensure_ascii=False, indent=2)
        print("[symbol-check] 报告已写入 %s" % args.json_out)

    return 1 if unique_missing else 0


if __name__ == "__main__":
    sys.exit(main())
