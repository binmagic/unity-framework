#!/usr/bin/env bash
# [POS]: Tools/ 下各编排脚本共用的跨平台公共库（被 source，不单独执行）
#
# 解决三个脚本各写一份「找 python / 找 Unity / 判断 Unity 是否在跑」导致的漂移，
# 并把 Windows(Git Bash) / macOS / Linux 三种宿主的行为统一到一处。
#
# 用法（在脚本里，紧跟 set -euo pipefail 之后）：
#   SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
#   ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
#   # shellcheck source=Tools/_common.sh
#   source "${SCRIPT_DIR}/_common.sh"
#
# 提供的变量 / 函数：
#   ROOT_DIR                工程根（调用方已定义则沿用，否则由本文件推导）
#   host_os                 windows / macos / linux / unknown
#   resolve_python          解析出可用的 Python 解释器，填充 PYTHON_CMD 数组
#   run_python <args...>    用解析出的解释器执行（等价于 python3 <args...>，但跨平台）
#   strip_cr                去掉管道里的 CR（Windows 上 Python 文本模式输出 CRLF）
#   unity_running           Unity 是否正在运行（Windows 用 tasklist，类 Unix 用 pgrep）
#   find_unity [tag]        定位 Unity 可执行文件；优先 $UNITY_EDITOR_PATH
#   unity_cli_target <name> buildTargetName -> Unity 命令行 -buildTarget 取值
#
# 约定：本文件不改调用方的 set 选项；所有函数在 set -u 下安全。

if [[ -n "${WB_COMMON_SH_LOADED:-}" ]]; then
    return 0
fi
WB_COMMON_SH_LOADED=1

# 工程根：调用方已定义就沿用，否则按本文件位置推导（Tools/ 的上一级）
if [[ -z "${ROOT_DIR:-}" ]]; then
    ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi

# ===== 宿主系统 =====

host_os() {
    local s
    s="$(uname -s 2>/dev/null || echo unknown)"
    case "$s" in
        MINGW*|MSYS*|CYGWIN*|Windows_NT) echo "windows" ;;
        Darwin)                           echo "macos" ;;
        Linux)                            echo "linux" ;;
        *)                                echo "unknown" ;;
    esac
}

# ===== Python =====

# PYTHON_CMD 是数组：`py -3` 这种带参数的解释器不能塞进一个字符串里再靠空格拆分。
PYTHON_CMD=()

resolve_python() {
    if [[ "${#PYTHON_CMD[@]}" -gt 0 ]]; then
        return 0
    fi

    local candidate
    for candidate in python3 python; do
        if command -v "$candidate" >/dev/null 2>&1; then
            # Windows 上 `python` 可能是 Microsoft Store 的占位程序（执行即弹商店），必须验版本
            if "$candidate" -c 'import sys; sys.exit(0 if sys.version_info[0] >= 3 else 1)' >/dev/null 2>&1; then
                PYTHON_CMD=("$candidate")
                return 0
            fi
        fi
    done

    # Windows 的 py 启动器
    if command -v py >/dev/null 2>&1; then
        if py -3 -c 'import sys; sys.exit(0 if sys.version_info[0] >= 3 else 1)' >/dev/null 2>&1; then
            PYTHON_CMD=(py -3)
            return 0
        fi
    fi

    echo "[common] 找不到可用的 Python 3（试过 python3 / python / py -3）。" >&2
    echo "[common] 请安装 Python 3，或设置 PYTHON_BIN 指向解释器。" >&2
    return 1
}

# 允许用 PYTHON_BIN 显式覆盖（CI 上常见：解释器不在 PATH 里）
if [[ -n "${PYTHON_BIN:-}" ]]; then
    # shellcheck disable=SC2206 # 有意按空格拆分，支持 "py -3" 这类带参数的写法
    PYTHON_CMD=(${PYTHON_BIN})
fi

run_python() {
    if [[ "${#PYTHON_CMD[@]}" -eq 0 ]]; then
        resolve_python || return 1
    fi
    "${PYTHON_CMD[@]}" "$@"
}

# 去掉行尾 CR：Windows 上 Python 以文本模式写 stdout 会输出 CRLF，
# 用 read / $() 消费时 \r 会留在变量里，导致拼出来的路径永远对不上。
strip_cr() { tr -d '\r'; }

# ===== Unity =====

# Unity 是否正在运行（开着 Unity 改 Packages/ 会被 Package Manager 写回、Library 被锁）
unity_running() {
    case "$(host_os)" in
        windows)
            if command -v tasklist >/dev/null 2>&1; then
                tasklist 2>/dev/null | grep -qi "Unity\.exe" && return 0
            fi
            # Git Bash 下 tasklist 不可用时退回 pgrep（MSYS 的 pgrep 能看到 Windows 进程名）
            if command -v pgrep >/dev/null 2>&1; then
                pgrep -i "Unity\.exe" >/dev/null 2>&1 && return 0
            fi
            ;;
        macos)
            command -v pgrep >/dev/null 2>&1 && \
                pgrep -f "Unity.app/Contents/MacOS/Unity" >/dev/null 2>&1 && return 0
            ;;
        linux)
            command -v pgrep >/dev/null 2>&1 && pgrep -x Unity >/dev/null 2>&1 && return 0
            ;;
    esac
    return 1
}

# 定位 Unity 可执行文件；优先 $UNITY_EDITOR_PATH（CI 必须显式设它）
# 用法：find_unity [tag]   tag 只用于报错前缀，默认 common
find_unity() {
    local tag="${1:-common}"

    if [[ -n "${UNITY_EDITOR_PATH:-}" && -x "${UNITY_EDITOR_PATH}" ]]; then
        echo "${UNITY_EDITOR_PATH}"
        return 0
    fi

    local ver=""
    local version_file="${ROOT_DIR}/ProjectSettings/ProjectVersion.txt"
    if [[ -f "$version_file" ]]; then
        ver="$(sed -n 's/^m_EditorVersion: //p' "$version_file" | head -1 | tr -d '\r')"
    fi
    if [[ -z "$ver" ]]; then
        echo "[${tag}] 读不到 ProjectSettings/ProjectVersion.txt 里的 m_EditorVersion" >&2
    fi

    local candidates=(
        # Windows（Git Bash 下 /c/... 与 C:/... 都可测可执行）
        "/c/Program Files/Unity/Hub/Editor/${ver}/Editor/Unity.exe"
        "C:/Program Files/Unity/Hub/Editor/${ver}/Editor/Unity.exe"
        # macOS
        "/Applications/Unity/Hub/Editor/${ver}/Unity.app/Contents/MacOS/Unity"
        # Linux（Hub 默认装到 ~/Unity/Hub；系统包常见 /opt/unity）
        "${HOME}/Unity/Hub/Editor/${ver}/Editor/Unity"
        "/opt/unity/Editor/${ver}/Editor/Unity"
        "/opt/Unity/Hub/Editor/${ver}/Editor/Unity"
        "/usr/share/unity3d/Editor/Unity"
    )

    local candidate
    for candidate in "${candidates[@]}"; do
        if [[ -x "$candidate" ]]; then
            echo "$candidate"
            return 0
        fi
    done

    echo "[${tag}] 找不到 Unity（版本 ${ver:-未知}），请设置 UNITY_EDITOR_PATH；已尝试：" >&2
    printf '  %s\n' "${candidates[@]}" >&2
    return 1
}

# buildTargetName（配置里的 Unity 目标名）→ Unity 命令行 -buildTarget 取值；无法映射时返回 1
unity_cli_target() {
    case "$1" in
        WebGL)                             echo "WebGL" ;;
        StandaloneWindows64)               echo "Win64" ;;
        StandaloneWindows|StandaloneWindows32) echo "Win32" ;;
        StandaloneOSX)                     echo "OSXUniversal" ;;
        StandaloneLinux64)                 echo "Linux64" ;;
        Android|Android+iOS)               echo "Android" ;;
        iOS)                               echo "iOS" ;;
        *)                                 return 1 ;;
    esac
}
