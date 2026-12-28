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
# - --all-ready 从 BuildTargets.asset 读 ready=true 的档位（不再硬编码）
# - --dry-run 只打印将执行的命令，不切包、不启动 Unity
# - 每次 Unity 执行前后做 git status 差集，自动还原白名单内的构建副作用并告警白名单外的新增脏文件
# - 构建失败时自动把 Package 集合切回切换前的状态（--no-rollback 可关闭）
# - 构建成功后跑 R1 符号体检（Tools/wasm_symbol_check.py）；默认只告警，--strict-symbol-check 才阻断
#   （出包本身有价值：可归档、可验证流水线）；上传侧的硬门禁在 Tools/taptap_upload.sh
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
NO_ROLLBACK=0
KEEP_ARCHIVES=""
SYMBOL_CHECK=1
SYMBOL_CHECK_STRICT=0

usage() { sed -n '2,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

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
        --no-rollback)  NO_ROLLBACK=1; shift ;;
        --keep-archives) KEEP_ARCHIVES="$2"; shift 2 ;;
        --no-symbol-check) SYMBOL_CHECK=0; shift ;;
        --strict-symbol-check) SYMBOL_CHECK_STRICT=1; shift ;;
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
        "Assets/XLuaGen/link.xml") return 0 ;;
        *) return 1 ;;
    esac
}

git_status() {
    git -C "$ROOT_DIR" -c core.quotePath=false status --porcelain
}

# porcelain 行 -> 路径（重命名条目取 " -> " 之后的新路径）
porcelain_path() {
    local line="$1" rest
    rest="${line:3}"
    case "$rest" in
        *" -> "*) echo "${rest##* -> }" ;;
        *) echo "$rest" ;;
    esac
}

# 还原构建新增的脏文件：只处理「构建前不存在于脏列表」且在白名单内的路径。
# 整行比较会把「构建前已脏、构建后状态码变化」的用户改动误判为副作用并 checkout 掉，
# 因此必须按路径比对，并对构建前已脏的路径一律不动。
restore_side_effects() {
    local before_file="$1"
    local restored=0
    local -a unexpected=()

    # 构建前已脏的路径集合（这些路径一律不碰，避免丢弃用户改动）
    local before_paths
    before_paths="$(mktemp)"
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        porcelain_path "$line" >> "$before_paths"
    done < "$before_file"
    sort -u "$before_paths" -o "$before_paths"

    local line path state
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        path="$(porcelain_path "$line")"
        state="${line:0:2}"
        # 构建前就脏的路径：不动（可能是用户自己的改动被构建覆盖）
        if grep -Fxq -- "$path" "$before_paths"; then
            unexpected+=("${state} ${path}  [构建前已脏，未还原，请人工核对]")
            continue
        fi
        if is_side_effect "$path"; then
            if [[ "$state" == "??" ]]; then
                rm -rf "${ROOT_DIR:?}/${path}"
            elif git -C "$ROOT_DIR" ls-files --error-unmatch -- "$path" >/dev/null 2>&1; then
                git -C "$ROOT_DIR" checkout -- "$path"
            else
                rm -rf "${ROOT_DIR:?}/${path}"
            fi
            restored=$((restored + 1))
        else
            unexpected+=("${state} ${path}")
        fi
    done < <(git_status)

    rm -f "$before_paths"
    if [[ "$restored" -gt 0 ]]; then
        echo "[build_platform] 已还原 ${restored} 个构建副作用文件（白名单）"
    fi
    if [[ "${#unexpected[@]}" -gt 0 ]]; then
        echo "[build_platform] 警告：以下脏文件未自动还原，请人工核对：" >&2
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

# 当前 Packages/manifest.json 属于哪个集合（按内容比对，识别不到返回空）
detect_current_set() {
    local cur="${ROOT_DIR}/Packages/manifest.json"
    [[ -f "$cur" ]] || return 0
    local s
    for s in base wechat douyin taptap 4399; do
        local cand="${ROOT_DIR}/Packages/minigame/manifest.${s}.json"
        [[ -f "$cand" ]] || continue
        if diff -q <(tr -d '[:space:]' < "$cand") <(tr -d '[:space:]' < "$cur") >/dev/null 2>&1; then
            echo "$s"; return 0
        fi
    done
    return 0
}

# 切换失败或构建失败时切回原集合（不带 --clean，避免再删一次 Library）
rollback_set() {
    local original="$1"
    [[ -n "$original" ]] || return 0
    local cur
    cur="$(detect_current_set)"
    if [[ "$cur" == "$original" ]]; then
        echo "[build_platform] 集合已是 ${original}，无需回滚"
        return 0
    fi
    echo "[build_platform] 回滚 Package 集合: ${cur:-未知} -> ${original}" >&2
    bash "$SWITCH_SCRIPT" "$original" || {
        echo "[build_platform] 回滚失败，请手工执行: bash ${SWITCH_SCRIPT} ${original}" >&2
        return 1
    }
}

# 从 BuildTargets.asset 读 ready=true 的档位（避免 --all-ready 硬编码）
ready_keys() {
    local asset="${CONFIG_PATH:-${ROOT_DIR}/Assets/Editor/PlatformBuild/BuildTargets.asset}"
    [[ -f "$asset" ]] || { echo "[build_platform] 找不到配置资产 ${asset}" >&2; return 1; }
    python3 - "$asset" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
# targetKey 枚举序号 -> 档位名（与 BuildTargetConfig.BuildTargetKey 一致）
names = {1: "android_official", 2: "ios_official", 3: "taptap_app",
         4: "wechat_minigame", 5: "douyin_minigame", 6: "taptap_minigame", 7: "minigame_4399"}
for block in re.split(r"\n\s*-\s+targetKey:", text)[1:]:
    head = block.split("\n", 1)
    m = re.match(r"\s*(\d+)", head[0])
    if not m:
        continue
    key = names.get(int(m.group(1)))
    if not key:
        continue
    rm = re.search(r"^\s*ready:\s*(\d+)", block, re.M)
    if rm and rm.group(1) == "1":
        print(key)
PY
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

    local original_set="" switched=0
    if [[ "$SKIP_SWITCH" -eq 0 ]]; then
        original_set="$(detect_current_set)"
        local target_manifest="${ROOT_DIR}/Packages/minigame/manifest.${set_name}.json"
        if [[ -n "$original_set" && "$original_set" == "$set_name" ]]; then
            echo "[build_platform] 当前已是 ${set_name} 集合，跳过切换"
        else
            local switch_args=("$set_name")
            [[ "$CLEAN" -eq 1 ]] && switch_args+=("--clean")
            if [[ "$DRY_RUN" -eq 1 ]]; then
                echo "[dry-run] ${SWITCH_SCRIPT} ${switch_args[*]}"
            else
                if ! bash "$SWITCH_SCRIPT" "${switch_args[@]}"; then
                    echo "[build_platform] 切换到 ${set_name} 失败" >&2
                    rollback_set "$original_set" || true
                    return 1
                fi
                switched=1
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
    [[ -n "$KEEP_ARCHIVES" ]] && cmd+=("-keepArchives" "$KEEP_ARCHIVES")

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
        # 构建失败后工作区停在目标集合上，切回原集合避免留下半切换状态
        if [[ "$switched" -eq 1 && "$NO_ROLLBACK" -eq 0 ]]; then
            rollback_set "$original_set" || true
        fi
        return "$rc"
    fi
    echo "[build_platform] ${key} 完成"
    grep -E "\[PlatformBuildRunner\]|Build Finished|error CS" "$log" | tail -20 || true

    # R1 符号体检：链接期被插件豁免的缺失符号在这里暴露（§7 第 10 条）
    # 默认只告警不阻断构建（出包本身有价值：可归档、可验证流水线）；
    # 真正的硬门禁在上传侧 —— Tools/taptap_upload.sh 会现场重扫并拒绝上传缺失符号的包。
    if [[ "$SYMBOL_CHECK" -eq 1 ]]; then
        local out_dir="${OUTPUT_DIR:-${ROOT_DIR}/../TapTapBuild}"
        echo "[build_platform] R1 符号体检: ${out_dir}"
        if python3 "${SCRIPT_DIR}/wasm_symbol_check.py" "$out_dir" \
             --json "${out_dir}/symbol-report.json"; then
            echo "[build_platform] R1 符号体检通过"
        else
            local sym_rc=$?
            echo "[build_platform] R1 符号体检未通过 rc=${sym_rc}（详见 ${out_dir}/symbol-report.json）" >&2
            echo "[build_platform] 提示：包能打出但运行时调用缺失扩展即崩；补齐源码前不要上传" >&2
            echo "[build_platform] 提示：Tools/taptap_upload.sh 会重扫并拒绝上传该包（除非显式 --skip-symbol-check）" >&2
            [[ "$SYMBOL_CHECK_STRICT" -eq 1 ]] && return "$sym_rc"
        fi
    fi
}

if [[ "$ALL_READY" -eq 1 ]]; then
    # 就绪档位从 BuildTargets.asset 读，不再硬编码；配置变更后无需改脚本
    mapfile_ready="$(ready_keys)" || { echo "[build_platform] 读取就绪档位失败" >&2; exit 1; }
    if [[ -z "$mapfile_ready" ]]; then
        echo "[build_platform] 配置里没有 ready=true 的档位" >&2
        exit 1
    fi
    echo "[build_platform] 就绪档位: $(echo "$mapfile_ready" | tr '\n' ' ')"
    while IFS= read -r key; do
        [[ -n "$key" ]] || continue
        run_one "$key"
    done <<< "$mapfile_ready"
else
    run_one "$TARGET"
fi
