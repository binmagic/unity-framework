#!/usr/bin/env bash
# 小游戏 Package 集合切换脚本
#
# 用法（必须在 Unity 关闭时执行）:
#   ./Packages/minigame/switch_package_set.sh <base|wechat|douyin|taptap|4399> [--clean]
#
# --clean  切换后额外删除 Library/（强制重解析包，换插件时建议加）
#
# 作用: 把 Packages/minigame/manifest.<set>.json 复制为 Packages/manifest.json，
#       删除 Packages/packages-lock.json；校验目标集合不含冲突插件。
#
# 配对规则: 含小游戏平台 SDK 的集合（wechat / taptap）只能配 WebGL 活动构建目标；
#           Windows / Android / iOS 等原生日标必须用 base 集合。
#           原因：com.taptap.minigame 的 TapTouchInputOverride.cs 在 UNITY_EDITOR 下无条件编译，
#           而定义 Tap 的 Tap.cs 只在 UNITY_WEBGL 等宏下存在，活动目标离开 WebGL 就报
#           CS0103: The name 'Tap' does not exist in the current context。
#           根治方式（方案 A）：bash Tools/vendor_platform_package.sh taptap
#           把平台包以 embedded 形式落到 Packages/ 并加 defineConstraints=TAPTAP_MINIGAME，
#           之后包常驻工程、由符号开关，本脚本不再是出包前的必经步骤。
# 一键切换（集合 + 活动目标）请用 Tools/switch_platform.sh <targetKey>。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
MANIFEST_DIR="${REPO_ROOT}/Packages/minigame"
TARGET_MANIFEST="${REPO_ROOT}/Packages/manifest.json"

VALID_SETS=(base wechat douyin taptap 4399)

usage() {
    echo "用法: $0 <base|wechat|douyin|taptap|4399> [--clean]"
    echo ""
    echo "  base    纯公共依赖（未转换 WebGL 基线）"
    echo "  wechat  base + com.qq.weixin.minigame"
    echo "  douyin  base（TTSDK/BGDT 走 .unitypackage 导入 Assets，不走 UPM）"
    echo "  taptap  base + com.taptap.minigame（与 wx SDK / minihost 互斥）"
    echo "  4399    base（无 Unity 包，DHMiniSDK 为单文件 JS 注入 game.js）"
    echo ""
    echo "  选项: --clean  切换后删除 Library/（换插件时建议）"
}

if [ $# -lt 1 ] || [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
    usage
    exit 0
fi

SET="$1"
CLEAN=0
for arg in "${@:2}"; do
    case "$arg" in
        --clean) CLEAN=1 ;;
        *) echo "未知参数: $arg"; usage; exit 1 ;;
    esac
done

# 校验目标集合合法
VALID=0
for s in "${VALID_SETS[@]}"; do
    [ "$s" = "$SET" ] && VALID=1
done
if [ "$VALID" -ne 1 ]; then
    echo "[switch] 非法集合: $SET"
    usage
    exit 1
fi

SRC="${MANIFEST_DIR}/manifest.${SET}.json"
if [ ! -f "$SRC" ]; then
    echo "[switch] 缺少 ${SRC}"
    exit 1
fi

# Unity 是否在运行（Windows 用 tasklist，macOS/Linux 用 pgrep）
# 注意：Git Bash 下 pgrep 看不到 Windows 进程名 Unity.exe，只靠 pgrep 会在 Windows 上漏检，
#       导致 Unity 开着就改 manifest.json（被写回 / Library 被锁）。
unity_running() {
    if command -v tasklist >/dev/null 2>&1; then
        if tasklist 2>/dev/null | grep -q "Unity\.exe"; then return 0; fi
    fi
    if pgrep -f "Unity.app/Contents/MacOS/Unity" >/dev/null 2>&1; then return 0; fi
    if pgrep -x Unity >/dev/null 2>&1; then return 0; fi
    return 1
}

# 必须关闭 Unity（有 Unity 进程时改 manifest 会被写回 / 锁住 Library）
if unity_running; then
    echo "[switch] 检测到 Unity 正在运行，请先关闭 Unity 再切换 Package 集合。"
    exit 1
fi

# 冲突校验：目标 manifest 自身不允许同时包含 wx 与 taptap
if grep -q '"com.qq.weixin.minigame"' "$SRC" && grep -q '"com.taptap.minigame"' "$SRC"; then
    echo "[switch] ${SRC} 同时包含 com.qq.weixin.minigame 与 com.taptap.minigame（官方不兼容），拒绝切换。"
    exit 1
fi

echo "[switch] 目标集合: ${SET}"
echo "[switch] 源文件  : ${SRC}"

if [ -f "$TARGET_MANIFEST" ] && diff -q <(tr -d '[:space:]' < "$SRC") <(tr -d '[:space:]' < "$TARGET_MANIFEST") >/dev/null 2>&1; then
    echo "[switch] Packages/manifest.json 已经是 ${SET} 集合，无需改动。"
else
    cp "$SRC" "$TARGET_MANIFEST"
    echo "[switch] 已写入 Packages/manifest.json"

    if [ -f "${REPO_ROOT}/Packages/packages-lock.json" ]; then
        rm -f "${REPO_ROOT}/Packages/packages-lock.json"
        echo "[switch] 已删除 Packages/packages-lock.json（下次打开 Unity 会重新解析）"
    fi
fi

if [ "$CLEAN" -eq 1 ]; then
    if [ -d "${REPO_ROOT}/Library" ]; then
        rm -rf "${REPO_ROOT}/Library"
        echo "[switch] 已删除 Library/（首次重开 Unity 会重新导入，耗时较长）"
    fi
fi

echo "[switch] 完成。下一步: 打开 Unity 等待包解析，再执行对应平台的构建菜单。"
echo "[switch] 提示: 切换后建议在 Unity 中执行 Build/Package Set/Validate Current Set 复核。"
