#!/usr/bin/env bash
# [POS]: CI / 新机器的一次性引导 —— 把注册表里的全部平台包以 embedded 形式落地并打隔离补丁
#
# 用法：
#   Tools/ci_bootstrap.sh [--from-cache] [--clean] [--dry-run] [--check-only] [--force]
#
# 背景：平台包按宏隔离（方案 A）要求包以 embedded 形式常驻 Packages/<upmName>，
#       这样才能给包内 asmdef / 托管 dll 打 defineConstraints 补丁（Library/PackageCache 是不可变副本）。
#       但包体量大（taptap 39MB + node_modules 25MB）且含第三方二进制，**不入库**（见 .gitignore）。
#       因此每个环境都要先跑一次本脚本：
#         · 本地开发：bash Tools/ci_bootstrap.sh          （或单独 Tools/vendor_platform_package.sh <key>）
#         · CI 构建  ：在「检出代码」之后、「Unity 出包」之前加这一步
#
# 幂等：已落地且轻量校验通过的包会被跳过，不会重复跑 Unity 批处理（CI 缓存命中时很快）。
#
# 选项：
#   --from-cache  从 Library/PackageCache 拷贝（离线 / 本地已有缓存时更快；CI 首次一般没有缓存，会自动走 git）
#   --clean       重装：先删掉已落地的包
#   --check-only  只校验不落地：全部平台包都已隔离则 exit 0，否则 exit 1（CI 可用它做门禁）
#   --dry-run     只打印将执行的动作
#   --force       Unity 正在运行也继续（不推荐）
#
# 退出码：0 全部就绪 / 1 有包未就绪或落地失败 / 2 参数或环境错误
#
# 跨平台：宿主差异（找 python / 找 Unity / 判断 Unity 是否在跑）由 Tools/_common.sh 统一处理，
#         Windows(Git Bash) / macOS / Linux 都能跑。CI 上请显式设置 UNITY_EDITOR_PATH。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
PKG_QUERY_SCRIPT="${SCRIPT_DIR}/platform_packages_query.py"
VENDOR_SCRIPT="${SCRIPT_DIR}/vendor_platform_package.sh"

# shellcheck source=Tools/_common.sh
source "${SCRIPT_DIR}/_common.sh"

FROM_CACHE=0
CLEAN=0
DRY_RUN=0
CHECK_ONLY=0
FORCE=0

usage() { sed -n '2,27p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --from-cache)  FROM_CACHE=1; shift ;;
        --clean)       CLEAN=1; shift ;;
        --dry-run)     DRY_RUN=1; shift ;;
        --check-only)  CHECK_ONLY=1; shift ;;
        --force)       FORCE=1; shift ;;
        -h|--help)     usage; exit 0 ;;
        *)             echo "[bootstrap] 未知参数: $1" >&2; usage; exit 2 ;;
    esac
done

pkg_query() { run_python "$PKG_QUERY_SCRIPT" --root "$ROOT_DIR" "$@"; }

# 注册表读不到就直接失败：没有注册表就不知道该落地哪些包，静默跳过等于让 CI 出未隔离的包
if ! KEYS="$(pkg_query keys)"; then
    echo "[bootstrap] 读不到平台包注册表（${PKG_QUERY_SCRIPT}）" >&2
    exit 2
fi
if [[ -z "$KEYS" ]]; then
    echo "[bootstrap] 注册表里没有任何平台包，无需引导" >&2
    exit 0
fi

echo "[bootstrap] 工程根    : ${ROOT_DIR}"
echo "[bootstrap] 宿主系统  : $(host_os)"
echo "[bootstrap] 平台包    : $(echo "$KEYS" | tr '\n' ' ')"
[[ "$CHECK_ONLY" -eq 1 ]] && echo "[bootstrap] 模式      : 仅校验（不落地）"

FAILED=()
SKIPPED=()
LANDED=()

while IFS= read -r key; do
    [[ -n "$key" ]] || continue

    # 轻量校验：落地目录存在 + 全部 asmdef 带 defineConstraints（不启 Unity 也能查）
    if pkg_query light-check "$key" >/dev/null 2>&1; then
        if [[ "$CLEAN" -eq 0 ]]; then
            echo "[bootstrap] ${key}: 已落地并隔离，跳过"
            SKIPPED+=("$key")
            continue
        fi
        echo "[bootstrap] ${key}: 已隔离，但按 --clean 重装"
    elif [[ "$CHECK_ONLY" -eq 1 ]]; then
        echo "[bootstrap] ${key}: 未就绪" >&2
        pkg_query light-check "$key" 2>&1 | sed 's/^/    /' >&2 || true
        FAILED+=("$key")
        continue
    fi

    if [[ "$DRY_RUN" -eq 1 ]]; then
        args=("$key")
        [[ "$FROM_CACHE" -eq 1 ]] && args+=("--from-cache")
        [[ "$CLEAN" -eq 1 ]] && args+=("--clean")
        [[ "$FORCE" -eq 1 ]] && args+=("--force")
        echo "[dry-run] bash ${VENDOR_SCRIPT} ${args[*]}"
        LANDED+=("$key")
        continue
    fi

    args=("$key")
    [[ "$FROM_CACHE" -eq 1 ]] && args+=("--from-cache")
    [[ "$CLEAN" -eq 1 ]] && args+=("--clean")
    [[ "$FORCE" -eq 1 ]] && args+=("--force")

    echo "[bootstrap] ${key}: 落地并打隔离补丁…"
    if bash "$VENDOR_SCRIPT" "${args[@]}"; then
        LANDED+=("$key")
    else
        echo "[bootstrap] ${key}: 落地失败" >&2
        FAILED+=("$key")
    fi
done <<< "$KEYS"

echo ""
echo "[bootstrap] 已落地: ${LANDED[*]:-无}    已跳过: ${SKIPPED[*]:-无}    失败: ${FAILED[*]:-无}"

if [[ "${#FAILED[@]}" -gt 0 ]]; then
    echo "[bootstrap] 有 ${#FAILED[@]} 个平台包未就绪：${FAILED[*]}" >&2
    echo "[bootstrap] 注意：包未隔离时，Unity 停在非 WebGL 目标会报 CS0103（Tap 不存在），" >&2
    echo "[bootstrap]       编排脚本会自动退回「切 Package 集合」的兜底路径，但不再是免重启方案。" >&2
    exit 1
fi

echo "[bootstrap] 完成。平台包已常驻 Packages/，是否参与编译由各目标组的宏决定。"
