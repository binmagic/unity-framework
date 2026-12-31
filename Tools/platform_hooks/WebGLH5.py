#!/usr/bin/env python3
# [POS]: 切到 WebGLH5（自有服务器纯 H5）档位后的平台钩子 —— 复核宏隔离与产物目录
#
# 由 PlatformHookRunner 在 PlatformSwitcher.SwitchTo 末尾自动执行
# （菜单 Build/切换平台/*、面板、Tools/switch_platform.sh 走的是同一份 SwitchTo）。
#
# 钩子约定：只读复核，不改活动构建目标与宏；退出码 0 = 成功，警告不回滚。

import os
import sys

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(newline="\n")
    except Exception:  # noqa: BLE001
        pass

TAG = "[hook:WebGLH5]"

MINIGAME_SYMBOLS = ("TAPTAP_MINIGAME", "WECHAT_MINIGAME", "DOUYIN_MINIGAME",
                    "MINIGAME_4399", "TAPTAP_APP", "MINIGAME")


def read_webgl_defines(project_root):
    path = os.path.join(project_root, "ProjectSettings", "ProjectSettings.asset")
    if not os.path.isfile(path):
        return None, "找不到 %s" % path
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            lines = f.read().splitlines()
    except Exception as e:  # noqa: BLE001
        return None, "读不到 %s: %s" % (path, e)

    in_section = False
    section_indent = 0
    for line in lines:
        if not line.strip():
            continue
        indent = len(line) - len(line.lstrip())
        if not in_section:
            if line.strip().startswith("scriptingDefineSymbols:"):
                in_section = True
                section_indent = indent
            continue
        if indent <= section_indent:
            break
        name, sep, value = line.strip().partition(":")
        if sep and name.strip() == "WebGL":
            return [s.strip() for s in value.split(";") if s.strip()], None
    return [], None


def main():
    root = os.environ.get("PLATFORM_HOOK_PROJECT_ROOT") or os.getcwd()
    build_target = os.environ.get("PLATFORM_HOOK_BUILD_TARGET", "")
    package_set = os.environ.get("PLATFORM_HOOK_PACKAGE_SET", "")
    output_dir = os.environ.get("PLATFORM_HOOK_OUTPUT_DIR", "")

    warnings = []
    if build_target and build_target != "WebGL":
        warnings.append("buildTargetName=%s 不是 WebGL，webgl_h5 档位配置可能有误" % build_target)
    if package_set and package_set != "base":
        warnings.append("packageSet=%s 不是 base（纯 H5 包不得带小游戏 SDK 集合）" % package_set)

    defines, err = read_webgl_defines(root)
    if err:
        warnings.append(err)
    else:
        if "WEBGL_H5" not in defines:
            warnings.append("WebGL 组缺少 WEBGL_H5 宏（PlatformWebGLH5 不会被编译，构建器会拒绝出包）")
        leaked = [s for s in MINIGAME_SYMBOLS if s in defines]
        if leaked:
            warnings.append("WebGL 组残留小游戏宏: %s（纯 H5 包会混入小游戏平台实现/jslib）"
                            % ", ".join(leaked))

    if output_dir:
        abs_out = output_dir if os.path.isabs(output_dir) else os.path.normpath(os.path.join(root, output_dir))
        if os.path.isdir(abs_out):
            print("%s 上一版产物仍在（下次构建会先归档）: %s" % (TAG, abs_out))
        else:
            print("%s 产物目录（出包后生成，直接部署此目录）: %s" % (TAG, abs_out))

    for w in warnings:
        print("%s 警告: %s" % (TAG, w))
    if warnings:
        print("%s 复核发现 %d 个问题（切换本身已完成，未回滚）" % (TAG, len(warnings)))
    else:
        print("%s 复核通过（target=%s, packageSet=%s, WEBGL_H5 已就位且无小游戏宏）"
              % (TAG, build_target, package_set))
    return 0


if __name__ == "__main__":
    sys.exit(main())
