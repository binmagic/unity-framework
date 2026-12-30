#!/usr/bin/env python3
# [POS]: 平台包隔离的「离线预补丁」。首次落地平台包时 Unity 批处理跑不了 Apply
#        （包还没约束 -> taptap.runtime 报 CS0103 -> Assembly-CSharp-Editor 编译失败 ->
#         ApplyFromCommandLine 根本不存在），所以必须先在 Unity 之外把约束写进 asmdef 与托管 dll 的 .meta。
#
# 用法：
#   python3 Tools/platform_package_prepatch.py <key> [--root <工程根>]
#
# 语义与 Assets/Editor/PlatformBuild/PlatformPackageIsolation.cs 的 Apply/ApplyAsmdef 保持一致：
#   - asmdef：JSON 文本改写 defineConstraints，幂等；已有其它约束时追加到数组尾部
#   - 托管 dll 的 .meta：写 defineConstraints: [SYMBOL]；原生 dll 跳过（Unity 不支持）
#   - 隐藏目录（.Babel / .codex / .github）跳过，Unity 本来就不导入
#
# 之后 Unity 里的 Apply 仍是权威实现（会再跑一遍并覆盖），本脚本只是让第一次能编译通过。

import argparse
import io
import json
import os
import re
import struct
import sys


def read_registry(root):
    path = os.path.join(root, "Assets", "Editor", "PlatformBuild", "PlatformPackages.json")
    if not os.path.isfile(path):
        sys.exit("[prepatch] 缺少注册表 %s" % path)
    with io.open(path, encoding="utf-8") as f:
        data = json.load(f)
    for entry in data.get("packages", []):
        if entry.get("key", "").lower() == key_lower:
            return entry
    return None


key_lower = ""


def is_ignored(package_root, absolute_file):
    rel = os.path.relpath(absolute_file, package_root).replace("\\", "/")
    return any(seg.startswith(".") for seg in rel.split("/"))


def is_managed_dll(path):
    """读 PE 头的 CLI 目录（data directory[14]）；非零即托管程序集。解析失败按原生处理。"""
    try:
        with open(path, "rb") as f:
            head = f.read(0x400)
            if len(head) < 0x40 or head[:2] != b"MZ":
                return False
            e_lfanew = struct.unpack_from("<I", head, 0x3C)[0]
            f.seek(e_lfanew)
            pe = f.read(24)
            if len(pe) < 24 or pe[:4] != b"PE\0\0":
                return False
            size_of_optional = struct.unpack_from("<H", pe, 20)[0]
            opt = f.read(size_of_optional)
            if len(opt) < 2:
                return False
            magic = struct.unpack_from("<H", opt, 0)[0]
            if magic == 0x10B:      # PE32
                dir_offset = 96
            elif magic == 0x20B:    # PE32+
                dir_offset = 112
            else:
                return False
            clr = dir_offset + 14 * 8
            if len(opt) < clr + 8:
                return False
            virtual_address = struct.unpack_from("<I", opt, clr)[0]
            return virtual_address != 0
    except Exception:
        return False


def patch_asmdef(path, symbol):
    with io.open(path, encoding="utf-8") as f:
        text = f.read()

    quoted = '"%s"' % symbol
    if quoted in text and re.search(r'"defineConstraints"\s*:\s*\[[^\]]*' + re.escape(quoted), text):
        return "skip"

    if re.search(r'"defineConstraints"\s*:\s*\[\s*\]', text):
        replaced = re.sub(
            r'"defineConstraints"\s*:\s*\[\s*\]',
            '"defineConstraints": [\n        "%s"\n    ]' % symbol,
            text, count=1)
    elif re.search(r'"defineConstraints"\s*:\s*\[[^\]]*\]', text):
        replaced = re.sub(
            r'("defineConstraints"\s*:\s*\[[^\]]*?)\]',
            r'\1,\n        "%s"\n    ]' % symbol,
            text, count=1)
    else:
        return "error: 缺少 defineConstraints 字段"

    # 改完必须仍是合法 JSON，否则 Unity 导入会直接失败
    try:
        json.loads(replaced)
    except ValueError as e:
        return "error: 改写后 JSON 非法 (%s)" % e

    with io.open(path, "w", encoding="utf-8", newline="") as f:
        f.write(replaced)
    return "patched"


def patch_meta(path, symbol):
    """写 defineConstraints。

    注意：YAML 列表项缩进必须与已有的同级项一致。原实现固定用「key 缩进 + 2」插入新项，
    而微信包部分 meta 的列表项本来就和 key 同级（缩进 2）→ 同一列表混入 4 和 2 两种缩进，
    Unity 的 YAML 解析器直接报 `Parser Failure at line 10: Expect ':' between key and value`，
    导致插件导入失败、编辑器每次刷新/切平台都刷屏报错。
    所以这里：有已有列表项时沿用首项缩进；无列表项时用 key 缩进 + 2。
    """
    with io.open(path, encoding="utf-8", newline="") as f:
        text = f.read()

    if re.search(r'^\s*-\s*%s\s*$' % re.escape(symbol), text, re.M):
        return "skip"

    lines = text.splitlines(keepends=True)
    eol = "\r\n" if "\r\n" in text else "\n"

    def find_key(pred):
        for idx, line in enumerate(lines):
            if pred(line.rstrip("\r\n")):
                return idx
        return -1

    def item_indent_of(key_idx, key_indent):
        """列表项统一用 key 缩进 + 2（Unity 自己写出的标准格式）。
        历史脏数据可能把列表项写成与 key 同级缩进，这里不沿用，改完会一并归一化。"""
        return key_indent + "  "

    empty_idx = find_key(lambda b: re.match(r'^([ \t]*)defineConstraints:\s*\[\]\s*$', b) is not None)
    if empty_idx >= 0:
        key_indent = re.match(r'^([ \t]*)', lines[empty_idx]).group(1)
        new_lines = "%sdefineConstraints:%s%s  - %s%s" % (key_indent, eol, key_indent, symbol, eol)
    else:
        listed_idx = find_key(lambda b: re.match(r'^([ \t]*)defineConstraints:\s*$', b) is not None)
        if listed_idx < 0:
            return "error: 缺少 defineConstraints 字段"
        key_indent = re.match(r'^([ \t]*)', lines[listed_idx]).group(1)
        item_indent = item_indent_of(listed_idx, key_indent)
        new_lines = "%sdefineConstraints:%s%s- %s%s" % (key_indent, eol, item_indent, symbol, eol)
        # 顺带把已有但缩进不一致的项对齐到同一缩进，避免历史脏数据继续报错
        j = listed_idx + 1
        while j < len(lines):
            m = re.match(r'^([ \t]*)-(.*)$', lines[j].rstrip("\r\n"))
            if not m:
                break
            lines[j] = "%s-%s%s" % (item_indent, m.group(2), eol)
            j += 1
        empty_idx = listed_idx

    lines[empty_idx:empty_idx + 1] = [new_lines]
    replaced = "".join(lines)

    with io.open(path, "w", encoding="utf-8", newline="") as f:
        f.write(replaced)
    return "patched"


def main():
    global key_lower
    parser = argparse.ArgumentParser()
    parser.add_argument("key")
    parser.add_argument("--root", default=".")
    args = parser.parse_args()

    key_lower = args.key.lower()
    root = os.path.abspath(args.root)
    entry = read_registry(root)
    if entry is None:
        sys.exit("[prepatch] 注册表里没有 key=%s" % args.key)

    symbol = entry.get("symbol", "")
    embedded = entry.get("embeddedPath", "")
    if not symbol or not embedded:
        sys.exit("[prepatch] 注册表条目不完整（symbol/embeddedPath 必填）: key=%s" % args.key)

    package_root = os.path.join(root, embedded.replace("/", os.sep))
    if not os.path.isdir(package_root):
        sys.exit("[prepatch] 平台包未落地: %s" % package_root)

    problems = []
    asmdef_stats = {"patched": 0, "skip": 0}
    dll_stats = {"patched": 0, "skip": 0, "native": 0}

    for dirpath, dirnames, filenames in os.walk(package_root):
        dirnames[:] = [d for d in dirnames if not d.startswith(".")]
        for name in filenames:
            full = os.path.join(dirpath, name)
            if name.endswith(".asmdef"):
                res = patch_asmdef(full, symbol)
                if res.startswith("error"):
                    problems.append("asmdef %s: %s" % (os.path.relpath(full, package_root), res))
                else:
                    asmdef_stats[res] += 1
            elif name.endswith(".dll"):
                if not is_managed_dll(full):
                    dll_stats["native"] += 1
                    continue
                meta = full + ".meta"
                if not os.path.isfile(meta):
                    problems.append("托管 dll 缺 .meta: %s" % os.path.relpath(full, package_root))
                    continue
                res = patch_meta(meta, symbol)
                if res.startswith("error"):
                    problems.append("meta %s: %s" % (os.path.relpath(meta, package_root), res))
                else:
                    dll_stats[res] += 1

    print("[prepatch] %s 符号 %s" % (entry.get("upmName", args.key), symbol))
    print("[prepatch] asmdef: 改写 %d / 已就绪 %d" % (asmdef_stats["patched"], asmdef_stats["skip"]))
    print("[prepatch] 托管 dll: 改写 %d / 已就绪 %d / 跳过原生 %d" %
          (dll_stats["patched"], dll_stats["skip"], dll_stats["native"]))

    if problems:
        print("[prepatch] 失败:")
        for p in problems:
            print("  - " + p)
        sys.exit(1)
    print("[prepatch] 完成（Unity 内的 Apply 仍会再跑一遍并覆盖）")


if __name__ == "__main__":
    main()
