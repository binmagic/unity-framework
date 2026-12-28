#!/usr/bin/env bash
# [POS]: 配置驱动多平台打包的外部编排入口（Docs/platform_build_config_design.md §5）
#
# 用法：
#   Tools/build_platform.sh <targetKey> [--validate-only] [--app-id <id>] [--version <x.y.z>]
#                           [--output-dir <dir>] [--config-path <asset>] [--dry-run] [--skip-switch] [--no-clean]
#   Tools/build_platform.sh --all-ready [--validate-only] [--dry-run]
#
# 说明：
# - targetKey 见 BuildTargets.asset（7 档位）：android_official / ios_official / taptap_app /
#   wechat_minigame / douyin_minigame / taptap_minigame / minigame_4399
# - 因 wx / taptap / minihost SDK 互斥，每档位必须起独立 Unity 进程；本脚本按档位的 packageSet
#   调用 switch_package_set.sh 后再跑 Unity -batchmode -executeMethod PlatformBuildRunner.BuildFromCommandLine
# - --all-ready 只跑当前 ready=true 的档位（当前仅 taptap_minigame）
# - --dry-run 只打印将执行的命令，不切包、不启动 Unity
# - 每次 Unity 执行前后做 git status 差集，自动还原白名单内的构建副作用并告警白名单外的新增脏文件
# - 真实上传不在此脚本内执行；出包后按 build-manifest.json 调对应上传脚本

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
SWITCH_SCRIPT="${ROOT_DIR}/Packages/minigame/switch_package_set.sh"
UNITY_BIN="${UNITY_EDITOR_PATH:-}"

TARGET=""
ALL_READY=0
VALIDATE_ONLY=0
APP_ID=""
VERSION=""
OUTPUT_DIR=""
CONFIG_PATH=""
DRY_RUN=0
SKIP_SWITCH=0
CLEAN=1

usage() { sed -n '2,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --all-ready)    ALL_READY=1; shift ;;
        --validate-only) VALIDATE_ONLY=1; shift ;;
        --app-id)       APP_ID="$2"; shift 2 ;;
        --version)      VERSION="$2"; shift 2 ;;
        --output-dir)   OUTPUT_DIR="$2"; shift 2 ;;
        --config-path)  CONFIG_PATH="$2"; shift 2 ;;
        --dry-run)      DRY_RUN=1; shift ;;
        --skip-switch)  SKIP_SWITCH=1; shift ;;
        --no-clean)     CLEAN=0; shift ;;
        -h|--help)      usage; exit 0 ;;
        -*)             echo "[build_platform] 未知参数: $1" >&2; usage; exit 1 ;;
        *)
            if [[ -n "$TARGET" ]]; then echo "[build_platform] 重复 targetKey: $1" >&2; exit 1; fi
            TARGET="$1"; shift ;;
    esac
done

if [[ "$ALL_READY" -eq 0 && -z "$TARGET" ]]; then
    echo "[build_platform] 需要指定 targetKey 或 --all-ready" >&2
    usage
    exit 1
fi

# 档位 -> Package 集合（与 BuildTargetCatalog 默认值一致；新增档位时同步更新）
package_set_for() {
    case "$1" in
        taptap_minigame)  echo "taptap" ;;
        wechat_minigame)  echo "wechat" ;;
        douyin_minigame)  echo "douyin" ;;
        minigame_4399)    echo "4399" ;;
        android_official|ios_official|taptap_app) echo "base" ;;
        *) return 1 ;;
    esac
}

# 构建副作用白名单（与 Docs/platform_build_config_design.md §7 一致）
is_side_effect() {
    local f="$1"
    case "$f" in
        "ProjectSettings/ProjectSettings.asset"|\
        "ProjectSettings/UnityConnectSettings.asset"|\
        "Assets/TapTapMiniGame/Editor/MiniGameConfig.asset") return 0 ;;
        "Assets/Main/Fonts/"*" SDF.asset") return 0 ;;
        "Assets/Plugins/Sirenix/Assemblies/"*.dll.meta) return 0 ;;
        *) return 1 ;;
    esac
}

git_status() {
    git -C "$ROOT_DIR" -c core.quotePath=false status --porcelain
}

# 还原构建前后新增的脏文件中属于白名单的部分；白名单外只告警，不动用户文件
restore_side_effects() {
    local before_file="$1"
    local after_file unexpected=() restored=0
    after_file="$(mktemp)"
    git_status > "$after_file"
    local line path state
    while IFS= read -r line; do
        if grep -Fxq -- "$line" "$before_file"; then continue; fi
        state="${line:0:2}"
        path="${line:3}"
        if is_side_effect "$path"; then
            if [[ "$state" == "??" ]]; then
                rm -f "${ROOT_DIR}/${path}"
            elif git -C "$ROOT_DIR" ls-files --error-unmatch -- "$path" >/dev/null 2>&1; then
                git -C "$ROOT_DIR" checkout -- "$path"
            else
                rm -f "${ROOT_DIR}/${path}"
            fi
            restored=$((restored + 1))
        else
            unexpected+=("${state} ${path}")
        fi
    done < <(comm -13 <(sort "$before_file") <(sort "$after_file"))
    rm -f "$after_file"
    if [[ "$restored" -gt 0 ]]; then
        echo "[build_platform] 已还原 ${restored} 个构建副作用文件（白名单）"
    fi
    if [[ "${#unexpected[@]}" -gt 0 ]]; then
        echo "[build_platform] 警告：以下新增脏文件不在副作用白名单内，请人工核对：" >&2
        printf '  %s\n' "${unexpected[@]}" >&2
    fi
}

find_unity() {
    if [[ -n "$UNITY_BIN" && -x "$UNITY_BIN" ]]; then echo "$UNITY_BIN"; return 0; fi
    local ver
    ver="$(sed -n 's/^m_EditorVersion: //p' "${ROOT_DIR}/ProjectSettings/ProjectVersion.txt" | head -1)"
    local candidate="/Applications/Unity/Hub/Editor/${ver}/Unity.app/Contents/MacOS/Unity"
    if [[ -x "$candidate" ]]; then echo "$candidate"; return 0; fi
    echo "[build_platform] 找不到 Unity，请设置 UNITY_EDITOR_PATH（期望 ${candidate}）" >&2
    return 1
}

run_one() {
    local key="$1"
    local set_name
    if ! set_name="$(package_set_for "$key")"; then
        echo "[build_platform] 未知 targetKey: ${key}（可选：android_official / ios_official / taptap_app / wechat_minigame / douyin_minigame / taptap_minigame / minigame_4399）" >&2
        return 1
    fi

    local unity
    if [[ "$DRY_RUN" -eq 0 ]]; then
        unity="$(find_unity)" || return 1
    else
        unity="<UNITY>"
    fi

    echo "[build_platform] === ${key} (packageSet=${set_name}) ==="

    if [[ "$SKIP_SWITCH" -eq 0 ]]; then
        local target_manifest="${ROOT_DIR}/Packages/minigame/manifest.${set_name}.json"
        local current_manifest="${ROOT_DIR}/Packages/manifest.json"
        if [[ -f "$target_manifest" && -f "$current_manifest" ]] &&
           diff -q <(tr -d '[:space:]' < "$target_manifest") <(tr -d '[:space:]' < "$current_manifest") >/dev/null 2>&1; then
            echo "[build_platform] 当前已是 ${set_name} 集合，跳过切换"
        else
            local switch_args=("$set_name")
            [[ "$CLEAN" -eq 1 ]] && switch_args+=("--clean")
            if [[ "$DRY_RUN" -eq 1 ]]; then
                echo "[dry-run] ${SWITCH_SCRIPT} ${switch_args[*]}"
            else
                bash "$SWITCH_SCRIPT" "${switch_args[@]}"
            fi
        fi
    fi

    local cmd=("$unity" -batchmode -quit -projectPath "$ROOT_DIR"
        -executeMethod PlatformBuildRunner.BuildFromCommandLine
        -buildTargetKey "$key")
    [[ "$VALIDATE_ONLY" -eq 1 ]] && cmd+=("-validateOnly")
    [[ -n "$APP_ID" ]] && cmd+=("-appId" "$APP_ID")
    [[ -n "$VERSION" ]] && cmd+=("-buildVersion" "$VERSION")
    [[ -n "$OUTPUT_DIR" ]] && cmd+=("-outputDir" "$OUTPUT_DIR")
    [[ -n "$CONFIG_PATH" ]] && cmd+=("-configPath" "$CONFIG_PATH")

    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "[dry-run] ${cmd[*]}"
        return 0
    fi

    local log_dir
    log_dir="$(cd "${ROOT_DIR}/.." && pwd)"
    local log="${log_dir}/${key}-build.log"
    local status_before
    status_before="$(mktemp)"
    git_status > "$status_before"
    echo "[build_platform] Unity 日志: ${log}"
    local rc=0
    "${cmd[@]}" -logFile "$log" || rc=$?
    restore_side_effects "$status_before"
    rm -f "$status_before"
    if [[ "$rc" -ne 0 ]]; then
        echo "[build_platform] ${key} 构建失败 rc=${rc}，日志尾部：" >&2
        tail -40 "$log" >&2 || true
        return "$rc"
    fi
    echo "[build_platform] ${key} 完成"
    grep -E "\[PlatformBuildRunner\]|Build Finished|error CS" "$log" | tail -20 || true
}

if [[ "$ALL_READY" -eq 1 ]]; then
    # 当前唯一 ready=true 的档位；随配置就绪度扩充
    for key in taptap_minigame; do
        run_one "$key"
    done
else
    run_one "$TARGET"
fi
