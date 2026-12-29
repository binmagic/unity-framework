#!/usr/bin/env python3
# [POS]: 平台包注册表（Assets/Editor/PlatformBuild/PlatformPackages.json）的 shell 侧查询器
#
# 背景：平台包按宏隔离（方案 A）之后，「要不要切 Package 集合」不再只看档位的 packageSet，
#       而要看：① 目标需要的平台包是否已 embedded 且打好 defineConstraints 补丁；
#               ② 当前 Packages/manifest.json 里是否还留着「未隔离」的平台 SDK。
#       这两点只有注册表知道。三个编排脚本（build_platform / switch_platform / vendor_platform_package）
#       共用本查询器，避免各写一份内联解析而与注册表漂移。
#
# 用法：
#   python3 Tools/platform_packages_query.py keys                      # 全部平台包 key（每行一个）
#   python3 Tools/platform_packages_query.py field <key> <field>       # 单个字段（数组用 ; 连接）
#   python3 Tools/platform_packages_query.py key-for-set <packageSet>  # 该集合关联的平台包 key（无则 exit 3）
#   python3 Tools/platform_packages_query.py light-check <key>         # 轻量校验：embedded + 全部 asmdef 已带符号
#   python3 Tools/platform_packages_query.py manifest-unisolated       # 当前 manifest 里未隔离的平台 SDK（每行一个）
#
# 选项：
#   --root <path>      工程根（默认本脚本上一级）
#   --registry <path>  注册表路径（默认 <root>/Assets/Editor/PlatformBuild/PlatformPackages.json）
#   --manifest <path>  manifest 路径（默认 <root>/Packages/manifest.json）
#
# 退出码：0 成功 / 1 读不到注册表或参数错误 / 2 未知 key / 3 无对应条目（key-for-set）
#         light-check：0 = 通过，1 = 有问题（问题逐行打到 stdout）
#
# 注意：light-check 只做「不启 Unity 也能查」的部分（落地目录 + asmdef 文本），
#       托管 dll 的 defineConstraints 只有 Unity 的 PluginImporter 读得到，
#       权威校验在 PlatformPackageIsolation.Verify（构建前硬门禁）。

import argparse
import json
import os
import re
import sys

# Windows 上 Python 以文本模式写 stdout 会输出 CRLF，shell 侧消费时会留下 \r。
# 统一改成 LF 输出（与 build_targets_query.py 同口径）。
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(newline="\n")
    except Exception:  # noqa: BLE001
        pass

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
DEFAULT_ROOT = os.path.dirname(SCRIPT_DIR)
DEFAULT_REGISTRY = os.path.join(DEFAULT_ROOT, "Assets/Editor/PlatformBuild/PlatformPackages.json")
DEFAULT_MANIFEST = os.path.join(DEFAULT_ROOT, "Packages/manifest.json")

# 平台 SDK 包名清单 = 注册表里的 upmName ∪ 下面这份「尚未纳入隔离机制」的清单。
# 不在注册表里的平台 SDK 一律视为「未隔离」：它仍会因活动构建目标离开 WebGL 而编译失败。
EXTRA_PLATFORM_SDKS = ["com.qq.weixin.minigame"]

# 与 PackageSetValidator.MinihostFragment 同口径：TapTap 文档要求卸载 minihost
MINIHOST_FRAGMENT = "minihost"


def fail(msg, code=1):
    sys.stderr.write("[platform_packages_query] %s\n" % msg)
    raise SystemExit(code)


def load_registry(path):
    if not os.path.isfile(path):
        fail("缺少注册表: %s" % path, 1)
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except Exception as e:  # noqa: BLE001 - 解析失败一律按读不到处理
        fail("注册表解析失败 %s: %s" % (path, e), 1)
    packages = [p for p in data.get("packages", []) if p.get("key")]
    if not packages:
        fail("注册表里没有任何平台包: %s" % path, 1)
    return packages


def find(packages, key):
    for p in packages:
        if p.get("key", "").lower() == (key or "").lower():
            return p
    known = ", ".join(p.get("key", "") for p in packages)
    fail("未知平台包 key: %s（可选: %s）" % (key, known), 2)


def is_embedded(root, entry):
    rel = entry.get("embeddedPath", "")
    return bool(rel) and os.path.isdir(os.path.join(root, rel))


def iter_asmdefs(package_root):
    for dirpath, dirnames, filenames in os.walk(package_root):
        # Unity 本来就不导入隐藏目录（.Babel / .codex / .github），与 C# IsIgnoredPath 同口径
        dirnames[:] = [d for d in dirnames if not d.startswith(".")]
        for fn in filenames:
            if fn.endswith(".asmdef"):
                yield os.path.join(dirpath, fn)


def light_check(root, entry):
    """不启 Unity 的轻量校验：落地目录存在 + 每个 asmdef 的 defineConstraints 含符号。"""
    problems = []
    rel = entry.get("embeddedPath", "")
    symbol = entry.get("symbol", "")
    if not rel or not symbol:
        return ["注册表条目不完整（embeddedPath / symbol 必填）: key=%s" % entry.get("key")]

    package_root = os.path.join(root, rel)
    if not os.path.isdir(package_root):
        return ["平台包 %s 未以 embedded 形式落地（缺 %s）；请运行 Tools/vendor_platform_package.sh %s"
                % (entry.get("upmName", ""), rel, entry.get("key", ""))]

    checked = 0
    pattern = re.compile(r'"defineConstraints"\s*:\s*\[[^\]]*"%s"' % re.escape(symbol))
    for path in iter_asmdefs(package_root):
        checked += 1
        try:
            with open(path, encoding="utf-8") as f:
                text = f.read()
        except Exception as e:  # noqa: BLE001
            problems.append("asmdef 读不到 %s: %s" % (path, e))
            continue
        if not pattern.search(text):
            problems.append("asmdef 缺 defineConstraints=%s: %s"
                            % (symbol, os.path.relpath(path, root).replace("\\", "/")))

    if checked == 0:
        problems.append("在 %s 下没找到任何 asmdef，落地可能不完整" % rel)
    return problems


def manifest_dependencies(path):
    if not os.path.isfile(path):
        return {}
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except Exception:  # noqa: BLE001 - manifest 读不到时按「无依赖」处理，由 C# 侧兜底
        return {}
    deps = data.get("dependencies", {})
    return deps if isinstance(deps, dict) else {}


def manifest_unisolated(root, packages, manifest_path):
    """当前 manifest 里「未按宏隔离」的平台 SDK（含 minihost）。空输出 = 没有。"""
    deps = manifest_dependencies(manifest_path)
    if not deps:
        return []

    registered = {}
    for p in packages:
        name = p.get("upmName", "")
        if name:
            registered[name] = p

    names = list(registered.keys()) + [n for n in EXTRA_PLATFORM_SDKS if n not in registered]
    result = []
    for name in names:
        if name not in deps:
            continue
        entry = registered.get(name)
        if entry is not None and is_embedded(root, entry):
            continue  # 已隔离：常驻工程但由符号开关，不受活动目标影响
        result.append(name)

    if any(MINIHOST_FRAGMENT in name.lower() for name in deps):
        result.append("minihost（TapTap 文档要求卸载）")

    return result


def main():
    ap = argparse.ArgumentParser(prog="platform_packages_query.py")
    ap.add_argument("command",
                    choices=["keys", "field", "key-for-set", "light-check", "manifest-unisolated"])
    ap.add_argument("args", nargs="*")
    ap.add_argument("--root", default=DEFAULT_ROOT)
    ap.add_argument("--registry", default=None)
    ap.add_argument("--manifest", default=None)
    ns = ap.parse_args()

    root = os.path.abspath(ns.root)
    registry_path = ns.registry or os.path.join(root, "Assets/Editor/PlatformBuild/PlatformPackages.json")
    manifest_path = ns.manifest or os.path.join(root, "Packages/manifest.json")
    packages = load_registry(registry_path)

    cmd = ns.command
    if cmd == "keys":
        for p in packages:
            print(p["key"])
        return 0

    if cmd == "field":
        if len(ns.args) != 2:
            fail("field 需要 <key> <field>", 1)
        entry = find(packages, ns.args[0])
        value = entry.get(ns.args[1], "")
        if isinstance(value, list):
            value = ";".join(str(v) for v in value)
        print(value)
        return 0

    if cmd == "key-for-set":
        if len(ns.args) != 1:
            fail("key-for-set 需要一个 packageSet", 1)
        want = (ns.args[0] or "").lower()
        for p in packages:
            for s in p.get("packageSets", []) or []:
                if str(s).lower() == want:
                    print(p["key"])
                    return 0
        return 3  # 该集合没有关联平台包（base / 4399 / douyin 之类）

    if cmd == "light-check":
        if len(ns.args) != 1:
            fail("light-check 需要 <key>", 1)
        problems = light_check(root, find(packages, ns.args[0]))
        for p in problems:
            print(p)
        return 1 if problems else 0

    if cmd == "manifest-unisolated":
        for name in manifest_unisolated(root, packages, manifest_path):
            print(name)
        return 0

    fail("未知命令: %s" % cmd, 1)


if __name__ == "__main__":
    sys.exit(main())
