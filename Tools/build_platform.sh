#!/usr/bin/env bash
# [POS]: 配置驱动多平台打包的外部编排入口（Docs/platform_build_config_design.md §5）
#
# 用法：
#   Tools/build_platform.sh <targetKey> [--validate-only] [--app-id <id>] [--version <x.y.z>]
#                           [--output-dir <dir>] [--config-path <asset>] [--dry-run]
#                           [--skip-switch | --force-switch] [--no-clean]
#   Tools/build_platform.sh --all-ready [--validate-only] [--dry-run]
#   Tools/build_platform.sh <targetKey> --archive-only [--output-dir <dir>] [--keep-archives <n>]
#
# 说明：
# - targetKey 见 BuildTargets.asset（当前 8 档位，含 WindowsOfficial）；可传枚举名（TapTapMiniGame）或下划线写法
#   （taptap_minigame），未知档位会列出配置里现有的全部档位
# - 平台包按宏隔离（方案 A）之后，Package 集合默认「能不切就不切」：
#   平台包以 embedded 形式常驻 Packages/<upmName>，包内 asmdef / 托管 dll 带 defineConstraints=<symbol>，
#   符号只在对应目标组存在时才编译。判据来自注册表 Assets/Editor/PlatformBuild/PlatformPackages.json
#   （Tools/platform_packages_query.py）：
#     · 当前 manifest 里没有「未隔离」的平台 SDK，且档位需要的平台包已落地并打好补丁 → 不切集合，直接出包
#     · 否则（包还靠 manifest 提供，或 manifest 里残留未隔离 SDK）→ 退回老的「按 packageSet 切集合」兜底路径
#   --force-switch 强制走切集合路径；--skip-switch 完全不切（沿用工程当前 manifest）
# - 每档位仍起独立 Unity 进程：-buildTarget 必须显式传，批处理会沿用工程上次保存的活动目标，
#   沿用旧目标会打出错误平台的包
# - --all-ready 从 BuildTargets.asset 读 ready=true 的档位（不再硬编码）
# - 档位名 / 序号 / packageSet / outputDir 全部由 Tools/build_targets_query.py 从配置源读，
#   脚本侧不再保留任何档位枚举；新增或改档位只改 BuildTargets.asset（+ 必要时 BuildTargetConfig.cs 枚举）
# - --dry-run 只打印将执行的命令，不切包、不启动 Unity
# - --archive-only 只把上一版产物挪进 <outputDir>-archive/，不切集合、不构建、不做符号体检
# - 每次 Unity 执行前后做 git status 差集，自动还原白名单内的构建副作用并告警白名单外的新增脏文件
# - 构建失败时自动把 Package 集合切回切换前的状态（--no-rollback 可关闭）
# - 构建成功后跑 R1 符号体检（Tools/wasm_symbol_check.py）；默认只告警，--strict-symbol-check 才阻断
#   （出包本身有价值：可归档、可验证流水线）；上传侧的硬门禁在 Tools/taptap_upload.sh
# - R1 符号体检只对 WebGL 构建目标执行；Windows（StandaloneWindows64）等原生产物不含 wasm，脚本会自动跳过
# - Windows 档位需在 Windows 构建机上用 Git Bash 执行（Unity 走 Windows Hub 路径，产物在 <outputDir>）
# - 真实上传不在此脚本内执行；出包后按 build-manifest.json 调对应上传脚本

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
SWITCH_SCRIPT="${ROOT_DIR}/Packages/minigame/switch_package_set.sh"
QUERY_SCRIPT="${SCRIPT_DIR}/build_targets_query.py"
PKG_QUERY_SCRIPT="${SCRIPT_DIR}/platform_packages_query.py"

# shellcheck source=Tools/_common.sh
source "${SCRIPT_DIR}/_common.sh"

TARGET=""
ALL_READY=0
VALIDATE_ONLY=0
APP_ID=""
VERSION=""
OUTPUT_DIR=""
CONFIG_PATH=""
DRY_RUN=0
SKIP_SWITCH=0
FORCE_SWITCH=0
CLEAN=1
NO_ROLLBACK=0
KEEP_ARCHIVES=""
ARCHIVE_ONLY=0
SYMBOL_CHECK=1
SYMBOL_CHECK_STRICT=0

usage() { sed -n '2,35p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --all-ready)    ALL_READY=1; shift ;;
        --validate-only) VALIDATE_ONLY=1; shift ;;
        --archive-only) ARCHIVE_ONLY=1; shift ;;
        --app-id)       APP_ID="$2"; shift 2 ;;
        --version)      VERSION="$2"; shift 2 ;;
        --output-dir)   OUTPUT_DIR="$2"; shift 2 ;;
        --config-path)  CONFIG_PATH="$2"; shift 2 ;;
        --dry-run)      DRY_RUN=1; shift ;;
        --skip-switch)  SKIP_SWITCH=1; shift ;;
        --force-switch) FORCE_SWITCH=1; shift ;;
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

if [[ "$SKIP_SWITCH" -eq 1 && "$FORCE_SWITCH" -eq 1 ]]; then
    echo "[build_platform] --skip-switch 与 --force-switch 互斥" >&2
    exit 1
fi

# 配置源查询器：档位名 / packageSet / outputDir / ready 全部从 BuildTargets.asset 读，
# 脚本侧不再保留任何档位枚举（消除新增档位时的 drift）
query() {
    local args=("--root" "$ROOT_DIR")
    [[ -n "$CONFIG_PATH" ]] && args+=("--asset" "$CONFIG_PATH")
    run_python "$QUERY_SCRIPT" "${args[@]}" "$@"
}

# 平台包注册表查询器：平台包是否已按宏隔离、manifest 里是否残留未隔离 SDK
pkg_query() { run_python "$PKG_QUERY_SCRIPT" --root "$ROOT_DIR" "$@"; }

# 档位 -> 实际要切换的 Package 集合（配置里 packageSet 无对应 manifest 时回退 base 并告警）
package_set_for() { query switch-set "$1"; }

# unity_cli_target / find_unity 由 Tools/_common.sh 提供（跨 Windows / macOS / Linux）。
# 必须显式传 -buildTarget：Unity 批处理会沿用工程上次保存的活动目标，沿用旧目标会打出错误平台的包。

# 当前 Packages/manifest.json 属于哪个集合（按内容比对，识别不到返回空）
detect_current_set() {
    local cur="${ROOT_DIR}/Packages/manifest.json"
    [[ -f "$cur" ]] || return 0
    local s
    while IFS= read -r s; do
        [[ -n "$s" ]] || continue
        local cand="${ROOT_DIR}/Packages/minigame/manifest.${s}.json"
        [[ -f "$cand" ]] || continue
        if diff -q <(tr -d '[:space:]' < "$cand") <(tr -d '[:space:]' < "$cur") >/dev/null 2>&1; then
            echo "$s"; return 0
        fi
    done < <(query sets 2>/dev/null || true)
    return 0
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

# find_unity 由 Tools/_common.sh 提供（跨 Windows / macOS / Linux）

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

# 从 BuildTargets.asset 读 ready=true 的档位（枚举名，交给 Runner 按枚举名解析）
ready_keys() { query ready-keys; }

# 仅归档：不切集合、不构建、不做符号体检，只把上一版产物挪进 <outputDir>-archive/
# （验证归档链路 / 手工归档用）
archive_only() {
    local key="$1"
    # 档位必须存在（未知档位由查询器报错）
    query package-set "$key" >/dev/null || return 1

    local unity
    if [[ "$DRY_RUN" -eq 0 ]]; then
        unity="$(find_unity)" || return 1
    else
        unity="<UNITY>"
    fi

    local cmd=("$unity" -batchmode -quit -projectPath "$ROOT_DIR"
        -executeMethod PlatformBuildRunner.ArchiveOnlyFromCommandLine
        -buildTargetKey "$key")
    local cli_target
    # _common.sh 的 unity_cli_target 对未知值返回 1；set -e 下必须显式容错
    cli_target="$(unity_cli_target "$(query build-target "$key" 2>/dev/null || true)" || true)"
    [[ -n "$cli_target" ]] && cmd+=("-buildTarget" "$cli_target")
    [[ -n "$APP_ID" ]] && cmd+=("-appId" "$APP_ID")
    [[ -n "$VERSION" ]] && cmd+=("-buildVersion" "$VERSION")
    [[ -n "$OUTPUT_DIR" ]] && cmd+=("-outputDir" "$OUTPUT_DIR")
    [[ -n "$CONFIG_PATH" ]] && cmd+=("-configPath" "$CONFIG_PATH")
    [[ -n "$KEEP_ARCHIVES" ]] && cmd+=("-keepArchives" "$KEEP_ARCHIVES")

    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "[dry-run] ${cmd[*]}"
        return 0
    fi

    local log_dir log rc=0 status_before
    log_dir="$(cd "${ROOT_DIR}/.." && pwd)"
    log="${log_dir}/${key}-archive.log"
    echo "[build_platform] === ${key} 仅归档 ==="
    echo "[build_platform] Unity 日志: ${log}"
    # Unity 启动即可能写 ProjectSettings / 插件资产，必须与构建路径一样做副作用还原
    status_before="$(mktemp)"
    git_status > "$status_before"
    "${cmd[@]}" -logFile "$log" || rc=$?
    restore_side_effects "$status_before"
    rm -f "$status_before"
    grep -E "\[PlatformBuildRunner\]|\[归档\]" "$log" | tail -10 || true
    return "$rc"
}

run_one() {
    local key="$1"
    if [[ "$ARCHIVE_ONLY" -eq 1 ]]; then
        archive_only "$key"
        return $?
    fi

    local set_name
    # 未知档位由查询器报错并列出配置里现有的全部档位（不再硬编码清单）
    if ! set_name="$(package_set_for "$key")"; then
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
    if [[ "$SKIP_SWITCH" -eq 1 ]]; then
        local current_set
        current_set="$(detect_current_set)"
        echo "[build_platform] --skip-switch：沿用工程当前 manifest（集合 ${current_set:-未识别}）"
    else
        # 平台包按宏隔离后，Package 集合「能不切就不切」：
        #   ① 当前 manifest 里没有未隔离的平台 SDK；
        #   ② 档位需要的平台包已 embedded 且全部 asmdef 带 defineConstraints。
        # 两条都满足时包常驻工程、由符号开关，直接出包即可，不必再切集合（省掉一次重解析 / Library 重建）。
        # 任一条不满足就退回老的「按 packageSet 切集合」兜底路径。
        local need_switch=1 reason=""
        if [[ "$FORCE_SWITCH" -eq 1 ]]; then
            reason="--force-switch"
        elif ! pkg_query keys >/dev/null 2>&1; then
            reason="读不到平台包注册表（${PKG_QUERY_SCRIPT} 报错），按保守口径切集合"
        else
            local unisolated pkg_key
            unisolated="$(pkg_query manifest-unisolated 2>/dev/null || true)"
            pkg_key="$(pkg_query key-for-set "$set_name" 2>/dev/null || true)"
            if [[ -n "$unisolated" ]]; then
                reason="当前 manifest 仍有未按宏隔离的平台 SDK: $(echo "$unisolated" | tr '\n' ' ')"
            elif [[ -n "$pkg_key" ]] && ! pkg_query light-check "$pkg_key" >/dev/null 2>&1; then
                reason="档位需要的平台包 ${pkg_key} 尚未按宏隔离（缺 embedded 落地或 defineConstraints 补丁）"
            else
                need_switch=0
            fi
        fi

        if [[ "$need_switch" -eq 0 ]]; then
            echo "[build_platform] 平台包已按宏隔离（常驻 Packages/、由符号开关），无需切换 Package 集合"
        else
            echo "[build_platform] 需要切到 ${set_name} 集合：${reason}"
            echo "[build_platform] 提示：执行 Tools/vendor_platform_package.sh <key> 落地并隔离平台包后，可免切集合直接出包"
            original_set="$(detect_current_set)"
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
    fi

    local cmd=("$unity" -batchmode -quit -projectPath "$ROOT_DIR"
        -executeMethod PlatformBuildRunner.BuildFromCommandLine
        -buildTargetKey "$key")
    local cli_target
    # _common.sh 的 unity_cli_target 对未知值返回 1；set -e 下必须显式容错
    cli_target="$(unity_cli_target "$(query build-target "$key" 2>/dev/null || true)" || true)"
    if [[ -n "$cli_target" ]]; then
        cmd+=("-buildTarget" "$cli_target")
    else
        echo "[build_platform] 警告：档位 ${key} 的 buildTargetName 无法映射到 Unity -buildTarget，" \
             "批处理将沿用工程上次保存的活动目标，可能打出错误平台的包" >&2
    fi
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
    # validateOnly 没有产出新包，体检只会扫到上一版残留产物并覆盖其 symbol-report.json，
    # 结论与本次构建无关，必须跳过。
    # 非 WebGL 目标（如 Windows 的 StandaloneWindows64）产物里没有 wasm，体检无意义且会误报，必须跳过。
    local do_symbol_check="$SYMBOL_CHECK"
    if [[ "$do_symbol_check" -eq 1 && "$VALIDATE_ONLY" -eq 0 ]]; then
        local build_target=""
        build_target="$(query build-target "$key" 2>/dev/null || true)"
        if [[ "$build_target" != "WebGL" ]]; then
            echo "[build_platform] ${key} 构建目标为 ${build_target:-未知}（非 WebGL），跳过 R1 wasm 符号体检"
            do_symbol_check=0
        fi
    fi

    if [[ "$do_symbol_check" -eq 1 && "$VALIDATE_ONLY" -eq 0 ]]; then
        # 体检目录必须与 Runner 实际产物目录一致：命令行覆盖优先，否则读配置里的 outputDir
        # （不再写死 ../TapTapBuild —— 多档位连跑时旧写法会检错目录）
        local out_dir=""
        if [[ -n "$OUTPUT_DIR" ]]; then
            # 相对路径按进程 CWD 解析，与 Unity 侧 Path.GetFullPath 口径一致
            out_dir="$(run_python -c 'import os,sys;print(os.path.normpath(os.path.abspath(sys.argv[1])))' "$OUTPUT_DIR")"
        elif out_dir="$(query output-dir "$key" 2>/dev/null)"; then
            :
        else
            echo "[build_platform] 档位 ${key} 未配置 outputDir，跳过 R1 符号体检（请用 --output-dir 指定）" >&2
            out_dir=""
        fi

        if [[ -n "$out_dir" ]]; then
            echo "[build_platform] R1 符号体检: ${out_dir}"
            if run_python "${SCRIPT_DIR}/wasm_symbol_check.py" "$out_dir" \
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
