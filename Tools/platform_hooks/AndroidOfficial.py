#!/usr/bin/env python3
# [POS]: 切到 AndroidOfficial 档位后的平台钩子 —— 复核该档位的前置条件并打印产物信息
#
# 由 PlatformHookRunner 在 PlatformSwitcher.SwitchTo 末尾自动执行
# （菜单 Build/切换平台/*、面板、Tools/switch_platform.sh 走的是同一份 SwitchTo）。
#
# 钩子约定：
# - 只做该平台特有的收尾，不改活动构建目标与宏（那些由 PlatformSwitcher 负责）
# - 退出码 0 = 成功；非 0 只告警不回滚（切换本身已完成，回滚会留下半切换状态）
# - 上下文通过环境变量传入，不要解析命令行参数：
#     PLATFORM_HOOK_KEY / PLATFORM_HOOK_BUILD_TARGET / PLATFORM_HOOK_PACKAGE_SET
#     PLATFORM_HOOK_PROJECT_ROOT / PLATFORM_HOOK_OUTPUT_DIR / PLATFORM_HOOK_APP_ID
#     PLATFORM_HOOK_UNITY_BATCH（1 = 批处理，0 = 编辑器内）
# - 必须跨平台：Windows(Git Bash) / macOS / Linux 都能跑（只用 Python 标准库，不调平台专有命令）
#
# 本钩子只做只读复核 + 提示（不写任何文件、不碰 ProjectSettings）：
# - 复核 buildTargetName == Android、packageSet == base（base 不含平台 SDK）
# - 复核 ProjectSettings.asset 里 Android 的 applicationIdentifier 非空且不是 com.DefaultCompany.* 占位包名
# - 提示 Android Build Support 模块 / 发布 keystore / 签名密码环境变量是否就绪
#   （这些只有构建机才能确认，钩子不代为检查磁盘上的 Unity 安装目录）
# - 提示运行时风险：PlatformAndroid 依赖原生类 com.sdkmanager.SdkListener（仓库未包含）

import os
import re
import sys

# Windows 上 Python 以文本模式写 stdout 会输出 CRLF，统一成 LF（与 Tools 下其它脚本同口径）
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(newline="\n")
    except Exception:  # noqa: BLE001
        pass

TAG = "[hook:AndroidOfficial]"

# 小游戏平台符号：出现在 Android 组就意味着 Android 包会连带编译平台 SDK
MINIGAME_SYMBOLS = ("TAPTAP_MINIGAME", "WECHAT_MINIGAME", "DOUYIN_MINIGAME",
                    "MINIGAME_4399", "TAPTAP_APP", "MINIGAME")

PACKAGE_NAME_RE = re.compile(r"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$")


def read_project_settings(project_root):
    """读 ProjectSettings.asset 文本；读不到返回 (None, 原因)"""
    path = os.path.join(project_root, "ProjectSettings", "ProjectSettings.asset")
    if not os.path.isfile(path):
        return None, "找不到 %s" % path
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read(), None
    except Exception as e:  # noqa: BLE001
        return None, "读不到 %s: %s" % (path, e)


def parse_defines(text):
    """解析 scriptingDefineSymbols 段 -> {组名: [符号]}。

    实际格式（Unity 2022）：
        scriptingDefineSymbols:
          Android: A;B
          Standalone: A;B
          WebGL: A;B
          additionalCompilerArguments: {}
    组名是 BuildTargetGroup 的可读名（不是数字）。段内每一行的缩进都比
    `scriptingDefineSymbols:` 更深；缩进回到同级或更浅即段结束。
    """
    lines = text.splitlines()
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
        if indent <= section_indent:
            break
        stripped = line.strip()
        if ":" not in stripped:
            continue
        name, _, value = stripped.partition(":")
        groups[name.strip()] = [s.strip() for s in value.split(";") if s.strip()]
    return groups


def parse_scalar(text, key):
    """取 `  <key>: <value>` 顶层标量（值为空时返回空串）"""
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.startswith(key + ":"):
            return stripped[len(key) + 1:].strip()
    return ""


def parse_android_identifier(text):
    """取 applicationIdentifier 段下的 Android 包名（Unity 2022 格式为 `    Android: <id>`）。

    只认 `applicationIdentifier:` 段内、缩进更深的 Android 行；读不到返回 ""。
    """
    lines = text.splitlines()
    in_section = False
    section_indent = 0
    for line in lines:
        if not line.strip():
            continue
        indent = len(line) - len(line.lstrip())
        if not in_section:
            if line.strip().startswith("applicationIdentifier:"):
                in_section = True
                section_indent = indent
            continue
        if indent <= section_indent:
            break
        stripped = line.strip()
        if stripped.startswith("Android:"):
            return stripped[len("Android:"):].strip()
    return ""


def main():
    root = os.environ.get("PLATFORM_HOOK_PROJECT_ROOT") or os.getcwd()
    build_target = os.environ.get("PLATFORM_HOOK_BUILD_TARGET", "")
    package_set = os.environ.get("PLATFORM_HOOK_PACKAGE_SET", "")
    output_dir = os.environ.get("PLATFORM_HOOK_OUTPUT_DIR", "")

    warnings = []

    # 1) 目标与集合复核：钩子在切目标之后跑，这里只确认配置没写错
    if build_target != "Android":
        warnings.append("buildTargetName=%s 不是 Android，Android 官方包档位配置可能有误" % build_target)
    if package_set != "base":
        warnings.append("packageSet=%s 不是 base；Android 官方包不应带第三方平台 SDK" % package_set)

    # 2) ProjectSettings 复核：宏泄漏 / 包名 / keystore 开关
    text, err = read_project_settings(root)
    if text is None:
        warnings.append(err)
    else:
        groups = parse_defines(text)
        android = groups.get("Android", [])
        leaked = [s for s in MINIGAME_SYMBOLS if s in android]
        if leaked:
            warnings.append("Android 组宏里出现了小游戏符号: %s（Android 包会连带编译平台 SDK）"
                            % ", ".join(leaked))

        identifier = parse_android_identifier(text)
        if not identifier:
            warnings.append("ProjectSettings 里 Android 的 applicationIdentifier 为空（"
                            "请在 BuildTargets.asset 的 android_official 档位填 bundleId 并重新切平台）")
        elif identifier.startswith("com.DefaultCompany."):
            warnings.append("Android 包名仍是 Unity 默认占位包名: %s（上架会被拒，请填正式包名）" % identifier)
        elif not PACKAGE_NAME_RE.match(identifier):
            warnings.append("Android 包名不合法: %s（至少两段，每段以字母开头，只含字母/数字/下划线）" % identifier)

        use_custom = parse_scalar(text, "androidUseCustomKeystore")
        if use_custom != "1":
            warnings.append("androidUseCustomKeystore=%s（未打开自定义 keystore：构建时会用调试签名；"
                            "发布包必须在档位配置 androidKeystoreName + androidKeyaliasName）"
                            % (use_custom or "0"))

    # 3) 构建机前置条件提醒（磁盘/环境变量只有构建时才能确认，钩子不代为探测）
    if not os.environ.get("UNITY_ANDROID_KEYSTORE_PASS") or not os.environ.get("UNITY_ANDROID_KEYALIAS_PASS"):
        warnings.append("环境变量 UNITY_ANDROID_KEYSTORE_PASS / UNITY_ANDROID_KEYALIAS_PASS 未同时设置："
                        "构建发布 APK 前必须设置（密码刻意不进配置资产）；"
                        "仅测试不发布可显式加 --allow-debug-signing（编辑器：菜单 Build/环境配置/4. 调试签名 或档位面板勾选），"
                        "用 Unity 调试 keystore 出包，产物仅测试、不可上架")
    print("%s 提示: 需要 Unity 安装 Android Build Support 模块（含 Android SDK / NDK / OpenJDK）；"
          "未安装时 AndroidBuildStep 会在构建前直接拒绝" % TAG)

    # 4) 产物目录提醒（不创建：出包前不该有目录，出包后由构建器写）
    if output_dir:
        abs_out = output_dir if os.path.isabs(output_dir) else os.path.normpath(os.path.join(root, output_dir))
        if os.path.isdir(abs_out):
            print("%s 上一版产物仍在: %s" % (TAG, abs_out))
        else:
            print("%s 产物目录（出包后生成）: %s" % (TAG, abs_out))

    # 5) 运行时风险（不在本钩子处理：见 BuildPakcage.md Android 章节）
    print("%s 注意: 运行时 SDKManager 仍走 PlatformAndroid（依赖原生类 com.sdkmanager.SdkListener，"
          "仓库未包含），登录/支付/广告不可用；需补受控降级或自有账号体系" % TAG)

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
