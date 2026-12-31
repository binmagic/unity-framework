#!/usr/bin/env python3
# [POS]: Tools/build_platform.sh 的配置源查询器 —— 从 BuildTargets.asset + BuildTargetConfig.cs 读档位字段
#
# 背景：build_platform.sh 曾有三处 shell 硬编码，新增/改档位时必须同步改脚本，容易与配置源 drift：
#   1. 档位 -> Package 集合映射（package_set_for）
#   2. 枚举序号 -> 档位名映射（ready_keys 里的 names 字典）
#   3. 符号体检产物目录写死 ../TapTapBuild
# 本脚本把「档位名 / 序号 / packageSet / outputDir / ready」统一收敛到配置源，脚本侧只做转发。
#
# 用法：
#   python3 Tools/build_targets_query.py keys                      # 全部档位（枚举名，每行一个）
#   python3 Tools/build_targets_query.py default-key               # 默认档位（读 BuildTargetCatalog.DefaultKey）
#   python3 Tools/build_targets_query.py ready-keys               # ready=true 的档位
#   python3 Tools/build_targets_query.py package-set <key>        # 该档位配置里的 packageSet（原值）
#   python3 Tools/build_targets_query.py switch-set <key>         # 实际要切换到的集合（原值；无对应 manifest 时回退 base）
#   python3 Tools/build_targets_query.py output-dir <key>          # 绝对化后的 outputDir（空则 exit 3）
#   python3 Tools/build_targets_query.py build-target <key>       # 该档位的 buildTargetName（WebGL / Android / StandaloneWindows64 …）
#   python3 Tools/build_targets_query.py field <key> <name>        # 任意字段原始值
#
# 选项：
#   --asset <path>  BuildTargets.asset 路径（默认 Assets/Editor/PlatformBuild/BuildTargets.asset）
#   --enum <path>   BuildTargetConfig.cs 路径（默认同目录 BuildTargetConfig.cs）
#   --root <path>   工程根（默认本脚本上一级），用于把相对 outputDir 绝对化
#
# 退出码：0 成功 / 1 资产或枚举读不到 / 2 未知档位或未知命令 / 3 字段存在但为空

import argparse
import os
import re
import sys

# Windows 上 Python 以文本模式写 stdout 会输出 CRLF，shell 侧用 $() / read 消费时
# 会把 \r 留在变量里（曾导致 build_platform.sh 的集合识别恒为空）。
# 统一改成 LF 输出，从根上避免调用方再做管道过滤（管道会吞掉退出码）。
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(newline="\n")
    except Exception:  # noqa: BLE001 - 老版本或已被替换的流，忽略即可
        pass

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
DEFAULT_ROOT = os.path.dirname(SCRIPT_DIR)
DEFAULT_ASSET = os.path.join(DEFAULT_ROOT, "Assets/Editor/PlatformBuild/BuildTargets.asset")
DEFAULT_ENUM = os.path.join(DEFAULT_ROOT, "Assets/Editor/PlatformBuild/BuildTargetConfig.cs")
DEFAULT_CATALOG = os.path.join(DEFAULT_ROOT, "Assets/Editor/PlatformBuild/BuildTargetCatalog.cs")
MANIFEST_DIR = os.path.join(DEFAULT_ROOT, "Packages/minigame")

# 只认这些字段名：Unity YAML 的长字符串会折行，续行里可能出现 "P0: xxx" 这类
# 带 ASCII 冒号的文本，按通用 "key: value" 正则会把它误判成字段。
KNOWN_FIELDS = {
    "targetKey", "runtimeKind", "clientForm", "distributionChannel", "displayName",
    "ready", "blockers", "buildTargetName", "packageSet", "defineSymbols",
    "appId", "developerId", "appVersion", "bundleId", "productName",
    "orientation", "outputDir", "uploadScript", "postSwitchScript",
    "taptapAssetLoadType", "taptapCdn", "taptapMemorySize", "taptapCompressDataPackage",
    "taptapBuildDescription", "taptapDevelopBuild", "taptapScriptDebugging",
    "androidKeystoreName", "androidKeyaliasName", "iosTeamId",
    # 4399 小游戏段（字段名对齐官方 dh-mini-sdk-for-4399-2.0.1.d.ts 的 Options）
    "m4399SdkVersion", "m4399SdkFile", "m4399GameAppId", "m4399AppId", "m4399PackageName",
    "m4399Channel", "m4399MainChannel", "m4399SecondChannel", "m4399HeartbeatEnable",
    "m4399ReqLogin", "m4399ReqPay", "m4399ReqLog", "m4399ReqErrorLog",
}


def fail(msg, code=1):
    sys.stderr.write("[build_targets_query] %s\n" % msg)
    raise SystemExit(code)


def norm_key(s):
    """归一化档位名用于匹配：taptap_minigame / TapTapMiniGame / tap-tap-minigame 视为同一个。"""
    return re.sub(r"[^a-z0-9]", "", (s or "").lower())


def unescape(value):
    """Unity YAML 里的 \\uXXXX 转义还原（只处理简单标量场景，失败则原样返回）。"""
    if "\\u" not in value:
        return value
    try:
        return re.sub(r"\\u([0-9a-fA-F]{4})", lambda m: chr(int(m.group(1), 16)), value)
    except Exception:
        return value


def load_enum_names(path):
    """从 BuildTargetConfig.cs 读 enum BuildTargetKey 的 {序号: 枚举名}。"""
    if not os.path.isfile(path):
        fail("找不到枚举定义: %s" % path, 1)
    text = open(path, encoding="utf-8").read()
    m = re.search(r"enum\s+BuildTargetKey\s*\{(.*?)\}", text, re.S)
    if not m:
        fail("在 %s 里找不到 enum BuildTargetKey" % path, 1)
    names = {}
    for nm, val in re.findall(r"([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(\d+)", m.group(1)):
        names[int(val)] = nm
    if not names:
        fail("enum BuildTargetKey 解析不出任何成员: %s" % path, 1)
    return names


def load_default_key(path, enum_names):
    """从 BuildTargetCatalog.cs 读 DefaultKey（脚本侧不硬编码默认档位，避免与 C# 漂移）。"""
    if not os.path.isfile(path):
        fail("找不到默认档位定义: %s" % path, 1)
    text = open(path, encoding="utf-8").read()
    m = re.search(r"DefaultKey\s*=\s*BuildTargetKey\.([A-Za-z_][A-Za-z0-9_]*)", text)
    if not m:
        fail("在 %s 里找不到 DefaultKey = BuildTargetKey.<档位>" % path, 1)
    name = m.group(1)
    if name not in enum_names.values():
        fail("DefaultKey=%s 在 enum BuildTargetKey 中没有对应成员" % name, 1)
    return name


def load_targets(asset_path, enum_names):
    """从 BuildTargets.asset 读档位列表，保持资产里的顺序。"""
    if not os.path.isfile(asset_path):
        fail("找不到配置资产: %s" % asset_path, 1)
    text = open(asset_path, encoding="utf-8").read()

    targets = []
    for block in re.split(r"\n\s*-\s+targetKey:", text)[1:]:
        fields = {}
        head = block.split("\n", 1)
        hm = re.match(r"\s*(\d+)", head[0])
        if not hm:
            continue
        fields["targetKey"] = hm.group(1)
        for line in (head[1] if len(head) > 1 else "").split("\n"):
            fm = re.match(r"\s+([A-Za-z_][A-Za-z0-9_]*):\s*(.*?)\s*$", line)
            if not fm or fm.group(1) not in KNOWN_FIELDS:
                continue  # 折行续行 / 非白名单字段一律跳过
            raw = fm.group(2)
            if len(raw) >= 2 and raw[0] == '"' and raw[-1] == '"':
                raw = raw[1:-1]
            fields[fm.group(1)] = unescape(raw)

        name = enum_names.get(int(fields["targetKey"]))
        if not name:
            fail("资产里的 targetKey=%s 在 enum BuildTargetKey 中没有对应成员" % fields["targetKey"], 1)
        fields["_name"] = name
        targets.append(fields)

    if not targets:
        fail("配置资产里没有任何档位: %s" % asset_path, 1)
    return targets


# 与 PlatformBuildRunner.ParseKey 的简写保持一致（只对用户输入的 key 生效，不改配置源里的枚举名）
KEY_ALIASES = {
    "h5": "webglh5",
    "web": "webglh5",
    "webgl": "webglh5",
}


def resolve(targets, key):
    want = norm_key(key)
    want = KEY_ALIASES.get(want, want)
    for t in targets:
        if norm_key(t["_name"]) == want:
            return t
    known = ", ".join(t["_name"] for t in targets)
    fail("未知档位: %s（可选: %s）" % (key, known), 2)


def available_sets():
    """Packages/minigame 下实际存在的集合（以 manifest.<set>.json 为准）。"""
    if not os.path.isdir(MANIFEST_DIR):
        return []
    sets = []
    for fn in sorted(os.listdir(MANIFEST_DIR)):
        m = re.match(r"^manifest\.(.+)\.json$", fn)
        if m:
            sets.append(m.group(1))
    return sets


def main():
    ap = argparse.ArgumentParser(prog="build_targets_query.py")
    ap.add_argument("command",
                    choices=["keys", "default-key", "ready-keys", "sets", "package-set", "switch-set",
                             "output-dir", "build-target", "field"])
    ap.add_argument("args", nargs="*")
    ap.add_argument("--asset", default=DEFAULT_ASSET)
    ap.add_argument("--enum", dest="enum_path", default=DEFAULT_ENUM)
    ap.add_argument("--catalog", dest="catalog_path", default=DEFAULT_CATALOG)
    ap.add_argument("--root", default=DEFAULT_ROOT)
    ns = ap.parse_args()

    enum_names = load_enum_names(ns.enum_path)
    targets = load_targets(ns.asset, enum_names)

    cmd = ns.command
    if cmd == "keys":
        for t in targets:
            print(t["_name"])
        return 0

    if cmd == "default-key":
        name = load_default_key(ns.catalog_path, enum_names)
        # 默认档位必须在配置里真实存在，否则切换会直接失败
        resolve(targets, name)
        print(name)
        return 0

    if cmd == "sets":
        sets = available_sets()
        if not sets:
            fail("Packages/minigame 下找不到任何 manifest.<set>.json", 1)
        for s in sets:
            print(s)
        return 0

    if cmd == "ready-keys":
        ready = [t["_name"] for t in targets if t.get("ready", "0") == "1"]
        if not ready:
            fail("配置里没有 ready=true 的档位", 2)
        for n in ready:
            print(n)
        return 0

    if cmd == "package-set":
        if len(ns.args) != 1:
            fail("package-set 需要一个档位名", 2)
        t = resolve(targets, ns.args[0])
        value = t.get("packageSet", "")
        if not value:
            fail("档位 %s 的 packageSet 为空" % t["_name"], 3)
        print(value)
        return 0

    if cmd == "switch-set":
        # 实际要切换到的集合：配置里的 packageSet 若没有对应 manifest（例如尚未落地的
        # taptap_app 原生集合），回退 base —— 与 PlatformBuildRunner.ValidateConfig 的
        # checkSet 口径保持一致；回退会告警，避免静默用错集合。
        if len(ns.args) != 1:
            fail("switch-set 需要一个档位名", 2)
        t = resolve(targets, ns.args[0])
        value = t.get("packageSet", "")
        if not value:
            fail("档位 %s 的 packageSet 为空" % t["_name"], 3)
        if value in available_sets():
            print(value)
            return 0
        sys.stderr.write(
            "[build_targets_query] 档位 %s 的 packageSet=%s 没有对应 manifest.%s.json，"
            "回退到 base 集合（该档位通常尚未就绪）\n" % (t["_name"], value, value))
        print("base")
        return 0

    if cmd == "output-dir":
        if len(ns.args) != 1:
            fail("output-dir 需要一个档位名", 2)
        t = resolve(targets, ns.args[0])
        value = t.get("outputDir", "")
        if not value:
            fail("档位 %s 的 outputDir 为空（未配置产物目录）" % t["_name"], 3)
        print(os.path.normpath(os.path.join(ns.root, value)))
        return 0

    if cmd == "build-target":
        # 构建目标名：编排脚本据此判断哪些后处理只适用于 WebGL/小游戏
        # （例如 R1 wasm 符号体检不能扫 Windows 原生产物）
        if len(ns.args) != 1:
            fail("build-target 需要一个档位名", 2)
        t = resolve(targets, ns.args[0])
        value = t.get("buildTargetName", "")
        if not value:
            fail("档位 %s 的 buildTargetName 为空" % t["_name"], 3)
        print(value)
        return 0

    if cmd == "field":
        if len(ns.args) != 2:
            fail("field 需要 <档位名> <字段名>", 2)
        t = resolve(targets, ns.args[0])
        if ns.args[1] not in KNOWN_FIELDS:
            fail("未知字段: %s" % ns.args[1], 2)
        print(t.get(ns.args[1], ""))
        return 0

    fail("未知命令: %s" % cmd, 2)


if __name__ == "__main__":
    sys.exit(main())
