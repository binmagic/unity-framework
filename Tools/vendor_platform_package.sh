#!/usr/bin/env bash
# [POS]: 把平台包以 embedded 形式落地到 Packages/<upmName>，并调 Unity 批处理给它打 defineConstraints 隔离补丁
#
# 用法：
#   Tools/vendor_platform_package.sh <key> [--from-cache] [--clean] [--dry-run] [--force] [--skip-verify]
#
# 为什么要落地成 embedded：
#   Library/PackageCache 下的包是不可变副本，改了会在重解析时被还原，defineConstraints 也就不会生效。
#   Unity 官方口径：Packages/ 下同名 embedded 包优先于 manifest 里列出的同名依赖，无需从 manifest 删除该依赖。
#
# 落地后包「常驻工程、是否生效由宏决定」：
#   包内每个 asmdef 与托管 dll 都带 defineConstraints=<symbol>；当前活动目标的宏里没有该符号时，
#   Unity 既不编译也不引用这些程序集/插件 —— 编辑器停在任意目标都不会报 CS0103。
#
# 落地包不入库（.gitignore 忽略 Packages/<upmName>）：
#   补丁必须跟着包走，所以包本身要落地；但包体量大（39MB + node_modules 25MB）且含第三方二进制，
#   入库会污染仓库历史。改为「每人本地跑一次、CI 在构建前加一步」：
#     本地：bash Tools/vendor_platform_package.sh taptap
#     CI  ：bash Tools/ci_bootstrap.sh          # 一次落地注册表里的全部平台包并校验
#
# 选项：
#   --from-cache   从 Library/PackageCache 现有副本拷贝（离线可用，版本以缓存为准）
#   --clean        落地前删除已存在的 Packages/<upmName>
#   --dry-run      只打印将执行的动作
#   --force        Unity 正在运行也继续（不推荐）
#   --skip-verify  只打补丁，不跑 Verify
#
# 跨平台：宿主差异（找 python / 找 Unity / 判断 Unity 是否在跑）统一由 Tools/_common.sh 处理，
#         Windows(Git Bash) / macOS / Linux 都能跑。
#
# 注意：必须先关闭 Unity —— 开着 Unity 改 Packages/ 会被 Package Manager 写回 / Library 被锁。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REGISTRY="${ROOT_DIR}/Assets/Editor/PlatformBuild/PlatformPackages.json"
PKG_QUERY_SCRIPT="${SCRIPT_DIR}/platform_packages_query.py"

# shellcheck source=Tools/_common.sh
source "${SCRIPT_DIR}/_common.sh"

KEY=""
FROM_CACHE=0
CLEAN=0
DRY_RUN=0
FORCE=0
SKIP_VERIFY=0

usage() { sed -n '2,32p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --from-cache)  FROM_CACHE=1; shift ;;
        --clean)       CLEAN=1; shift ;;
        --dry-run)     DRY_RUN=1; shift ;;
        --force)       FORCE=1; shift ;;
        --skip-verify) SKIP_VERIFY=1; shift ;;
        -h|--help)     usage; exit 0 ;;
        -*)            echo "[vendor] 未知参数: $1" >&2; usage; exit 1 ;;
        *)
            if [[ -n "$KEY" ]]; then echo "[vendor] 重复 key: $1" >&2; exit 1; fi
            KEY="$1"; shift ;;
    esac
done

if [[ -z "$KEY" ]]; then
    echo "[vendor] 需要指定平台包 key（见 ${REGISTRY}）" >&2
    usage
    exit 1
fi

if [[ ! -f "$REGISTRY" ]]; then
    echo "[vendor] 缺少注册表 ${REGISTRY}" >&2
    exit 1
fi

# 从注册表读字段（走共享查询器，不手写包名/符号/版本，避免与注册表漂移）
# 查询器统一按 LF 输出，这里不接管道（管道会吞掉退出码，「注册表里没有这个 key」要靠退出码判定）
read_field() { run_python "$PKG_QUERY_SCRIPT" --root "$ROOT_DIR" field "$KEY" "$1"; }

UPM_NAME="$(read_field upmName)" || { echo "[vendor] 注册表里没有 key=${KEY}" >&2; exit 1; }
SOURCE="$(read_field source)" || true
SYMBOL="$(read_field symbol)" || true
VERSION="$(read_field version)" || true
EMBEDDED_REL="$(read_field embeddedPath)" || true

if [[ -z "$UPM_NAME" || -z "$SYMBOL" || -z "$EMBEDDED_REL" ]]; then
    echo "[vendor] 注册表条目不完整（upmName/symbol/embeddedPath 必填）: key=${KEY}" >&2
    exit 1
fi

DEST="${ROOT_DIR}/${EMBEDDED_REL}"

# unity_running / find_unity 由 Tools/_common.sh 提供（跨 Windows / macOS / Linux）

echo "[vendor] 平台包    : ${KEY}（${UPM_NAME} ${VERSION}）"
echo "[vendor] 隔离符号  : ${SYMBOL}"
echo "[vendor] 落地目录  : ${DEST}"

if [[ "$DRY_RUN" -eq 1 ]]; then
    if [[ "$FROM_CACHE" -eq 1 ]]; then
        echo "[dry-run] 从 Library/PackageCache/${UPM_NAME}@* 拷贝到 ${DEST}"
    else
        echo "[dry-run] git clone --depth 1 ${SOURCE} -> ${DEST}"
    fi
    echo "[dry-run] <python> ${SCRIPT_DIR}/platform_package_prepatch.py ${KEY} --root ${ROOT_DIR}   # 离线预补丁"
    echo "[dry-run] <Unity> -batchmode -quit -projectPath ${ROOT_DIR} -executeMethod PlatformPackageIsolation.ApplyFromCommandLine -platformPackageKey ${KEY}"
    [[ "$SKIP_VERIFY" -eq 0 ]] && echo "[dry-run] <Unity> -batchmode -quit -projectPath ${ROOT_DIR} -executeMethod PlatformPackageIsolation.VerifyFromCommandLine -platformPackageKey ${KEY}"
    exit 0
fi

if unity_running; then
    if [[ "$FORCE" -eq 1 ]]; then
        echo "[vendor] 警告：检测到 Unity 正在运行，按 --force 继续（Packages/ 可能被写回）" >&2
    else
        echo "[vendor] 检测到 Unity 正在运行：请先关闭 Unity（否则 Packages/ 会被 Package Manager 写回、Library 被锁）。" >&2
        echo "[vendor] 若确定要继续，请加 --force。" >&2
        exit 1
    fi
fi

# 1) 落地 embedded 包
if [[ -d "$DEST" ]]; then
    if [[ "$CLEAN" -eq 1 ]]; then
        echo "[vendor] 删除已存在的 ${DEST}"
        rm -rf "$DEST"
    else
        echo "[vendor] ${DEST} 已存在，跳过落地（如需重装请加 --clean）"
    fi
fi

if [[ ! -d "$DEST" ]]; then
    if [[ "$FROM_CACHE" -eq 1 ]]; then
        CACHE_SRC="$(ls -d "${ROOT_DIR}/Library/PackageCache/${UPM_NAME}@"* 2>/dev/null | head -1 || true)"
        if [[ -z "$CACHE_SRC" ]]; then
            echo "[vendor] Library/PackageCache 里没有 ${UPM_NAME}@*；先让 Unity 解析一次该包，或去掉 --from-cache 走 git 拉取" >&2
            exit 1
        fi
        echo "[vendor] 从缓存拷贝: ${CACHE_SRC}"
        mkdir -p "$(dirname "$DEST")"
        cp -R "$CACHE_SRC" "$DEST"
    else
        if [[ -z "$SOURCE" ]]; then
            echo "[vendor] 注册表未配置 source，无法 git 拉取；请用 --from-cache" >&2
            exit 1
        fi
        # 注册表里的 source 形如 <url>#<ref>；git clone 不认 URL 片段，必须拆成 url + ref
        GIT_URL="${SOURCE%%#*}"
        GIT_REF=""
        [[ "$SOURCE" == *"#"* ]] && GIT_REF="${SOURCE##*#}"
        echo "[vendor] git clone ${GIT_URL}${GIT_REF:+ @ ${GIT_REF}}"
        mkdir -p "$(dirname "$DEST")"
        if [[ "$GIT_REF" =~ ^[0-9a-fA-F]{40}$ ]]; then
            # commit SHA：--branch 不认 SHA。先浅克隆默认分支，再按 SHA 浅 fetch + checkout；
            # 有些服务端不允许按 SHA fetch，失败就退回完整克隆（体积大但一定能拿到该 commit）
            git clone --depth 1 "$GIT_URL" "$DEST"
            if git -C "$DEST" fetch --depth 1 origin "$GIT_REF"; then
                git -C "$DEST" checkout --detach FETCH_HEAD
            else
                echo "[vendor] 按 SHA 浅 fetch 失败，改用完整克隆后 checkout ${GIT_REF}" >&2
                rm -rf "$DEST"
                git clone "$GIT_URL" "$DEST"
                git -C "$DEST" checkout --detach "$GIT_REF"
            fi
            echo "[vendor] 已锁定 commit: $(git -C "$DEST" rev-parse HEAD)"
        elif [[ -n "$GIT_REF" ]]; then
            git clone --depth 1 --branch "$GIT_REF" "$GIT_URL" "$DEST"
        else
            git clone --depth 1 "$GIT_URL" "$DEST"
        fi
        # 落地的是 embedded 包，.git 只会让 Unity 多扫一层、也会被误提交
        rm -rf "${DEST}/.git"
    fi
fi

# 2) 恢复 Editor/.Babel/node_modules（不入库；TapTap 导出时 RunBabel 需要）
BABEL_DIR="${DEST}/Editor/.Babel"
if [[ -d "$BABEL_DIR" && ! -d "${BABEL_DIR}/node_modules" ]]; then
    if command -v npm >/dev/null 2>&1; then
        echo "[vendor] 恢复 ${BABEL_DIR}/node_modules（npm ci）…"
        (cd "$BABEL_DIR" && npm ci --no-audit --no-fund) || {
            echo "[vendor] npm ci 失败；TapTap 导出的 babel 压缩步骤会失败，请手动在 ${BABEL_DIR} 下执行 npm ci" >&2
        }
    else
        echo "[vendor] 未找到 npm，${BABEL_DIR}/node_modules 缺失；TapTap 导出的 babel 压缩步骤会失败" >&2
    fi
fi

# 3) 离线预补丁（必须在 Unity 启动之前）
#    首次落地时包还没约束，Unity 一启动就会编译 taptap.runtime 并报 CS0103，
#    而 Assembly-CSharp-Editor 自动引用它 -> ApplyFromCommandLine 自己都编译不出来。
#    所以先在 Unity 之外把 defineConstraints 写进 asmdef 与托管 dll 的 .meta。
PREPATCH_SCRIPT="${SCRIPT_DIR}/platform_package_prepatch.py"
echo "[vendor] 离线预补丁（defineConstraints=${SYMBOL}）…"
if ! run_python "$PREPATCH_SCRIPT" "$KEY" --root "$ROOT_DIR"; then
    echo "[vendor] 离线预补丁失败；包已落地到 ${DEST}，但未隔离，Unity 启动会编译失败。" >&2
    exit 1
fi

# 4) 打隔离补丁 + 校验（Unity 批处理；Apply 是唯一权威实现，会覆盖预补丁的结果）
UNITY_BIN="$(find_unity vendor)" || {
    echo "[vendor] 包已落地并完成离线预补丁，但找不到 Unity 无法跑权威 Apply/Verify。" >&2
    echo "[vendor] 请手动执行：<Unity> -batchmode -quit -projectPath \"${ROOT_DIR}\" -executeMethod PlatformPackageIsolation.ApplyFromCommandLine -platformPackageKey ${KEY}" >&2
    exit 1
}

LOG_DIR="${ROOT_DIR}/Library/PlatformPackageVendor"
mkdir -p "$LOG_DIR"

echo "[vendor] 打隔离补丁（defineConstraints=${SYMBOL}）…"
APPLY_CODE=0
"$UNITY_BIN" -batchmode -quit -projectPath "$ROOT_DIR" \
    -executeMethod PlatformPackageIsolation.ApplyFromCommandLine \
    -platformPackageKey "$KEY" \
    -logFile "${LOG_DIR}/${KEY}-apply.log" || APPLY_CODE=$?
if [[ "$APPLY_CODE" -ne 0 ]]; then
    echo "[vendor] Apply 失败（exit=${APPLY_CODE}），日志见 ${LOG_DIR}/${KEY}-apply.log" >&2
    exit "$APPLY_CODE"
fi

if [[ "$SKIP_VERIFY" -eq 0 ]]; then
    echo "[vendor] 校验隔离完整性…"
    VERIFY_CODE=0
    "$UNITY_BIN" -batchmode -quit -projectPath "$ROOT_DIR" \
        -executeMethod PlatformPackageIsolation.VerifyFromCommandLine \
        -platformPackageKey "$KEY" \
        -logFile "${LOG_DIR}/${KEY}-verify.log" || VERIFY_CODE=$?
    if [[ "$VERIFY_CODE" -ne 0 ]]; then
        echo "[vendor] Verify 失败（exit=${VERIFY_CODE}），日志见 ${LOG_DIR}/${KEY}-verify.log" >&2
        exit "$VERIFY_CODE"
    fi
fi

echo "[vendor] 完成。${UPM_NAME} 已常驻工程，仅在当前活动目标组含 ${SYMBOL} 时参与编译。"
echo "[vendor] 下一步：直接切换活动构建目标即可（Tools/switch_platform.sh <targetKey> --open），无需再切 Package 集合。"
