#!/usr/bin/env bash
# [POS]: 一键切到某个档位：Package 集合 + 活动构建目标 + 该档位的宏 / bundleId / productName /
#        bundleVersion / 原生与桌面 PlayerSettings / 平台专属配置 + 平台钩子
#
# 用法：
#   Tools/switch_platform.sh [<targetKey>] [--clean] [--open] [--dry-run] [--force] [--skip-set]
#
# 说明：
# - 不传 targetKey 时切到默认档位（Windows 官方独立客户端，与 BuildTargetCatalog.DefaultKey 一致）
# - 档位名 / packageSet / buildTargetName 全部从 BuildTargets.asset 读（Tools/build_targets_query.py），
#   脚本侧不保留任何档位枚举
# - 切换走的是与编辑器菜单/面板完全相同的 PlatformSwitcher.SwitchTo（批处理入口 SwitchFromCommandLine），
#   因此「脚本切换」与「菜单切换」效果一致：切完工程就停在该档位状态（含平台钩子脚本），不是只换活动构建目标
# - **Package 集合默认会切，与菜单同口径**（菜单侧走 PackageSetValidator.SwitchTo，脚本侧走
#   Packages/minigame/switch_package_set.sh，两者语义相同：manifest.<set>.json 覆盖 manifest.json + 删 packages-lock.json）：
#     · 平台包已按宏隔离（embedded + defineConstraints）时，切集合只决定包由 manifest 还是 embedded 目录提供，
#       不会让工程重新编译失败；仍按 packageSet 切，保证「切完就是该平台」的状态可复现
#     · 平台包未隔离时，切集合是必须的（否则活动目标离开 WebGL 会报
#       TapTouchInputOverride.cs(83,9): error CS0103: The name 'Tap' does not exist in the current context）
#   --skip-set 保留工程当前 manifest 不切（仅当工程已停在该集合时用）
#   平台包不入库，新环境先跑 Tools/ci_bootstrap.sh 落地
# - 步骤：① 校验 Unity 已关闭 ② 切 Package 集合（Packages/minigame/switch_package_set.sh）
#         ③ Unity 批处理跑 PlatformSwitcher.SwitchFromCommandLine 应用档位设置（持久生效）+ 跑平台钩子
#         ④ 用 -buildTarget 打开 Unity（--open）或打印命令
# - 切换会持久改 ProjectSettings（宏 / bundleId / productName / bundleVersion / 原生与桌面设置）；
#   第一次切换前的状态记在 Library/PlatformSwitch/baseline.json，可用 Build/环境配置/1. 还原 ProjectSettings 基线 撤销
# - --open         切完后直接用 Unity 打开工程并带上 -buildTarget（推荐：避免工程停在旧目标上）
# - --clean        切集合时删除 Library/（换插件时建议，耗时较长）
# - --dry-run      只打印将执行的动作，不改文件、不启动 Unity
# - --force        Unity 正在运行也继续（不推荐：manifest.json 可能被写回 / Library 被抢）
#
# 跨平台：宿主差异（找 python / 找 Unity / 判断 Unity 是否在跑）由 Tools/_common.sh 统一处理，
#         Windows(Git Bash) / macOS / Linux 都能跑。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
QUERY_SCRIPT="${SCRIPT_DIR}/build_targets_query.py"
PKG_QUERY_SCRIPT="${SCRIPT_DIR}/platform_packages_query.py"
SWITCH_SCRIPT="${ROOT_DIR}/Packages/minigame/switch_package_set.sh"

# shellcheck source=Tools/_common.sh
source "${SCRIPT_DIR}/_common.sh"

TARGET=""
CLEAN=0
OPEN=0
DRY_RUN=0
FORCE=0
SKIP_SET=0

usage() { sed -n '2,37p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --clean)        CLEAN=1; shift ;;
        --open)         OPEN=1; shift ;;
        --dry-run)      DRY_RUN=1; shift ;;
        --force)        FORCE=1; shift ;;
        --skip-set)     SKIP_SET=1; shift ;;
        --switch-set|--force-switch)
            # 旧参数名：切集合已是默认行为，保留别名避免老脚本/CI 突然失败
            echo "[switch_platform] 提示：$1 已废弃（切 Package 集合是默认行为），如需保留当前 manifest 请用 --skip-set" >&2
            shift ;;
        -h|--help)      usage; exit 0 ;;
        -*)             echo "[switch_platform] 未知参数: $1" >&2; usage; exit 1 ;;
        *)
            if [[ -n "$TARGET" ]]; then echo "[switch_platform] 重复 targetKey: $1" >&2; exit 1; fi
            TARGET="$1"; shift ;;
    esac
done

query() { run_python "$QUERY_SCRIPT" --root "$ROOT_DIR" "$@"; }
pkg_query() { run_python "$PKG_QUERY_SCRIPT" --root "$ROOT_DIR" "$@"; }

# 查询器已统一按 LF 输出（见各 py 顶部），这里不能再接管道过滤 —— 管道会吞掉退出码，
# 而 light-check / key-for-set 的语义全靠退出码表达。
# unity_running / find_unity / unity_cli_target 由 Tools/_common.sh 提供（跨 Windows / macOS / Linux）

if [[ -z "$TARGET" ]]; then
    # 默认档位从 BuildTargetCatalog.DefaultKey 读，不在脚本里硬编码档位名
    TARGET="$(query default-key)" || {
        echo "[switch_platform] 读不到默认档位（BuildTargetCatalog.DefaultKey）" >&2
        exit 1
    }
    echo "[switch_platform] 未指定 targetKey，使用默认档位: ${TARGET}"
fi

SET_NAME="$(query switch-set "$TARGET")" || exit 1
BUILD_TARGET="$(query build-target "$TARGET")" || exit 1
DISPLAY_NAME="$(query field "$TARGET" displayName 2>/dev/null || echo "$TARGET")"

if ! CLI_TARGET="$(unity_cli_target "$BUILD_TARGET")"; then
    echo "[switch_platform] 档位 ${TARGET} 的 buildTargetName=${BUILD_TARGET} 没有对应的 Unity -buildTarget 取值" >&2
    exit 1
fi

# ===== Package 集合：默认**切**，与编辑器菜单完全同口径 =====
# 菜单（PlatformSwitcher.SwitchTo）会用 PackageSetValidator.SwitchTo 把 manifest.<set>.json 覆盖成
# Packages/manifest.json 并删 packages-lock.json；脚本走 Packages/minigame/switch_package_set.sh，语义相同。
# 平台包已按宏隔离（embedded + defineConstraints）时，切集合只决定包由 manifest 还是 embedded 目录提供，
# 不会让工程重新编译失败 —— 但仍然切，保证「切完就是该平台」的状态可复现、与菜单效果一致。
NEED_SWITCH=1
SWITCH_REASON="按档位 packageSet 切集合（与菜单同口径）"
if [[ "$SKIP_SET" -eq 1 ]]; then
    NEED_SWITCH=0
    SWITCH_REASON="--skip-set（保留工程当前 manifest）"
fi

# 配对校验：切到的集合若含**未按宏隔离**的小游戏平台 SDK，活动目标只能是 WebGL
# （否则 TapTouchInputOverride.cs 报 CS0103: The name 'Tap' does not exist in the current context）
if [[ "$NEED_SWITCH" -eq 1 ]]; then
    PKG_KEY="$(pkg_query key-for-set "$SET_NAME" 2>/dev/null || true)"
    if [[ -n "$PKG_KEY" ]] && ! pkg_query light-check "$PKG_KEY" >/dev/null 2>&1; then
        case "$SET_NAME" in
            taptap|wechat)
                if [[ "$BUILD_TARGET" != "WebGL" ]]; then
                    echo "[switch_platform] 集合 ${SET_NAME} 的平台包 ${PKG_KEY} 未按宏隔离，只能配 WebGL 活动目标（档位要求 ${BUILD_TARGET}）。" >&2
                    echo "[switch_platform] 根治：bash Tools/vendor_platform_package.sh ${PKG_KEY} 落地并隔离平台包，之后活动目标可自由切换。" >&2
                    exit 1
                fi ;;
        esac
    fi
fi

echo "[switch_platform] 档位      : ${TARGET}（${DISPLAY_NAME}）"
echo "[switch_platform] 活动目标   : ${BUILD_TARGET}（Unity -buildTarget ${CLI_TARGET}）"
if [[ "$NEED_SWITCH" -eq 0 ]]; then
    echo "[switch_platform] Package 集合: 保持不变（${SWITCH_REASON}）"
else
    echo "[switch_platform] Package 集合: ${SET_NAME}（${SWITCH_REASON}）"
fi

if [[ "$DRY_RUN" -eq 1 ]]; then
    if [[ "$NEED_SWITCH" -eq 1 ]]; then
        switch_args=("$SET_NAME")
        [[ "$CLEAN" -eq 1 ]] && switch_args+=("--clean")
        echo "[dry-run] bash ${SWITCH_SCRIPT} ${switch_args[*]}"
    fi
    echo "[dry-run] <Unity> -batchmode -quit -projectPath ${ROOT_DIR} -executeMethod PlatformSwitcher.SwitchFromCommandLine -buildTargetKey ${TARGET}"
    echo "[dry-run] <Unity> -projectPath ${ROOT_DIR} -buildTarget ${CLI_TARGET}"
    exit 0
fi

if unity_running; then
    if [[ "$FORCE" -eq 1 ]]; then
        echo "[switch_platform] 警告：检测到 Unity 正在运行，按 --force 继续（manifest.json 可能被写回）" >&2
    else
        echo "[switch_platform] 检测到 Unity 正在运行：请先关闭 Unity 再切换。" >&2
        echo "[switch_platform] 原因：跑批处理应用档位设置会与编辑器抢 Library（切活动构建目标还会触发重编译）。" >&2
        echo "[switch_platform] 若确定要继续，请加 --force。" >&2
        exit 1
    fi
fi

if [[ "$NEED_SWITCH" -eq 1 ]]; then
    switch_args=("$SET_NAME")
    [[ "$CLEAN" -eq 1 ]] && switch_args+=("--clean")
    bash "$SWITCH_SCRIPT" "${switch_args[@]}"
else
    echo "[switch_platform] --skip-set：跳过集合切换（保留工程当前 Packages/manifest.json）"
fi

UNITY_BIN_PATH="$(find_unity)" || {
    echo "[switch_platform] 找不到 Unity，无法应用档位设置。" >&2
    echo "[switch_platform] 请手动执行：<Unity> -batchmode -quit -projectPath \"${ROOT_DIR}\" -executeMethod PlatformSwitcher.SwitchFromCommandLine -buildTargetKey ${TARGET}" >&2
    exit 1
}

# 切活动构建目标 + 持久应用该档位的宏 / bundleId / productName / bundleVersion + 原生与桌面设置 + 落地平台专属配置。
# 走的是与编辑器菜单/面板完全相同的 PlatformSwitcher.SwitchTo（批处理入口），
# 因此「脚本切换」与「菜单切换」效果一致；菜单里没有的「持久生效」这里同样具备。
APPLY_LOG="$(cd "${ROOT_DIR}/.." && pwd)/${TARGET}-switch.log"
echo "[switch_platform] 应用档位设置（Unity 批处理）… 日志: ${APPLY_LOG}"
APPLY_RC=0
"$UNITY_BIN_PATH" -batchmode -quit -projectPath "$ROOT_DIR" \
    -executeMethod PlatformSwitcher.SwitchFromCommandLine \
    -buildTargetKey "$TARGET" \
    -logFile "$APPLY_LOG" || APPLY_RC=$?
if [[ "$APPLY_RC" -ne 0 ]]; then
    echo "[switch_platform] 应用档位设置失败（exit=${APPLY_RC}），日志见 ${APPLY_LOG}" >&2
    grep -E "\[PlatformSwitcher\]" "$APPLY_LOG" 2>/dev/null | tail -40 >&2 || true
    exit "$APPLY_RC"
fi
grep -E "\[PlatformSwitcher\]" "$APPLY_LOG" 2>/dev/null | tail -20 || true

if [[ "$OPEN" -eq 1 ]]; then
    echo "[switch_platform] 启动 Unity（-buildTarget ${CLI_TARGET}）…"
    "$UNITY_BIN_PATH" -projectPath "$ROOT_DIR" -buildTarget "$CLI_TARGET" &
    echo "[switch_platform] 已启动。等待包解析与脚本编译完成后再操作。"
else
    echo ""
    echo "[switch_platform] 档位设置已应用。请用下面的命令打开 Unity（务必带 -buildTarget，否则工程会停在旧目标上）："
    echo "  \"${UNITY_BIN_PATH}\" -projectPath \"${ROOT_DIR}\" -buildTarget ${CLI_TARGET}"
    echo ""
    echo "[switch_platform] 也可以直接加 --open 让本脚本启动：Tools/switch_platform.sh ${TARGET} --open"
fi

echo "[switch_platform] 已记录当前档位到 Library/PlatformSwitch/current.json（编辑器面板 Build/切换平台/9. 平台档位面板… 会显示它）。"
if [[ "$NEED_SWITCH" -eq 0 ]]; then
    echo "[switch_platform] Package 集合未改动（--skip-set）。"
else
    echo "[switch_platform] 已切到 ${SET_NAME} 集合（与菜单同口径）；未隔离的小游戏集合(taptap/wechat) 仍需配 WebGL 目标。"
fi
echo "[switch_platform] 切换已持久改 ProjectSettings；如需撤销用菜单 Build/环境配置/1. 还原 ProjectSettings 基线。"
