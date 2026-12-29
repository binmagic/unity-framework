#!/usr/bin/env python3
# [POS]: 切到 WindowsOfficial 档位后的平台钩子 —— 复核该档位的前置条件并打印产物信息
#
# 由 PlatformHookRunner 在 PlatformSwitcher.SwitchTo 末尾自动执行
# （菜单 Build/Platform/切换到/*、面板、Tools/switch_platform.sh 走的是同一份 SwitchTo）。
#
# 钩子约定：
# - 只做该平台特有的收尾，不改活动构建目标与宏（那些由 PlatformSwitcher 负责）
# - 退出码 0 = 成功；非 0 只告警不回滚（切换本身已完成，回滚会留下半切换状态）
# - 上下文通过环境变量传入，不要解析命令行参数：
#     PLATFORM_HOOK_KEY / PLATFORM_HOOK_BUILD_TARGET / PLATFORM_HOOK_PACKAGE_SET
#     PLATFORM_HOOK_PROJECT_ROOT / PLATFORM_HOOK_OUTPUT_DIR / PLATFORM_HOOK_APP_ID
#     PLATFORM_HOOK_UNITY_BATCH（1 = 批处理，0 = 编辑器内）
# - 必须跨平台：Windows(Git Bash) / macOS / Linux 都能跑（只用 Python 标准库，不调平台专有命令）

import os
import sys

# Windows 上 Python 以文本模式写 stdout 会输出 CRLF，统一成 LF（与 Tools 下其它脚本同口径）
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(newline="\n")
    except Exception:  # noqa: BLE001
        pass

TAG = "[hook:WindowsOfficial]"

# 小游戏平台符号：出现在 Standalone 组就意味着 Windows 包会连带编译平台 SDK
MINIGAME_SYMBOLS = ("TAPTAP_MINIGAME", "WECHAT_MINIGAME", "DOUYIN_MINIGAME",
                    "MINIGAME_4399", "TAPTAP_APP", "MINIGAME")


def read_defines(project_root):
    """解析 ProjectSettings.asset 的 scriptingDefineSymbols 段 -> {组名: [符号]}。

    实际格式（Unity 2022）：
        scriptingDefineSymbols:
          Android: A;B
          Standalone: A;B
          WebGL: A;B
          additionalCompilerArguments: {}
    组名是 BuildTargetGroup 的可读名（不是数字）。段内每一行的缩进都比
    `scriptingDefineSymbols:` 更深；缩进回到同级或更浅即段结束 —— 只按「顶格」判断会把
    `additionalCompilerArguments` 之类同缩进的兄弟键一起吞进来，并让后面的同名键覆盖前面的组。
    读不到返回 (None, 原因)。
    """
    path = os.path.join(project_root, "ProjectSettings", "ProjectSettings.asset")
    if not os.path.isfile(path):
        return None, "找不到 %s" % path
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            lines = f.read().splitlines()
    except Exception as e:  # noqa: BLE001
        return None, "读不到 %s: %s" % (path, e)

    groups = {}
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
        # 缩进回到同级或更浅 = 段结束（兄弟键，如 additionalCompilerArguments）
        if indent <= section_indent:
            break
        stripped = line.strip()
        if ":" not in stripped:
            continue
        name, _, value = stripped.partition(":")
        symbols = [s.strip() for s in value.split(";") if s.strip()]
        groups[name.strip()] = symbols
    return groups, None


def main():
    root = os.environ.get("PLATFORM_HOOK_PROJECT_ROOT") or os.getcwd()
    build_target = os.environ.get("PLATFORM_HOOK_BUILD_TARGET", "")
    package_set = os.environ.get("PLATFORM_HOOK_PACKAGE_SET", "")
    output_dir = os.environ.get("PLATFORM_HOOK_OUTPUT_DIR", "")

    warnings = []

    # 1) 活动目标复核：钩子在切目标之后跑，这里只是确认配置没写错
    if build_target and not build_target.startswith("Standalone"):
        warnings.append("buildTargetName=%s 不是 Standalone 系列，Windows 档位配置可能有误" % build_target)

    # 2) 宏泄漏检查：base 集合的 Standalone 组不该带任何小游戏平台符号
    groups, err = read_defines(root)
    if groups is None:
        warnings.append(err)
    else:
        standalone = groups.get("Standalone", [])
        leaked = [s for s in MINIGAME_SYMBOLS if s in standalone]
        if leaked:
            warnings.append("Standalone 组宏里出现了小游戏符号: %s（Windows 包会连带编译平台 SDK）"
                            % ", ".join(leaked))

    # 3) 产物目录提醒（不创建：出包前不该有目录，出包后由构建器写）
    if output_dir:
        abs_out = output_dir if os.path.isabs(output_dir) else os.path.normpath(os.path.join(root, output_dir))
        if os.path.isdir(abs_out):
            print("%s 上一版产物仍在: %s" % (TAG, abs_out))
        else:
            print("%s 产物目录（出包后生成）: %s" % (TAG, abs_out))

    for w in warnings:
        print("%s 警告: %s" % (TAG, w))

    if warnings:
        # 警告不阻断：这些是复核项，切换已完成
        print("%s 复核发现 %d 个问题（切换本身已完成，未回滚）" % (TAG, len(warnings)))
        return 0

    print("%s 复核通过（target=%s, packageSet=%s）" % (TAG, build_target, package_set))
    return 0


if __name__ == "__main__":
    sys.exit(main())
