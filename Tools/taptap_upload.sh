#!/usr/bin/env bash
# [POS]: TapTap 小游戏上传 + 自测入口（T2.5，2026-12-25 按官方 docs/create/mini-app-maker.md 与 taptap-cli 内置 skill 落）
#
# 链路：upload-mini-app-package（产物 artifact，不可自测）
#       → package-management +create-mini-app-version（产物转开发版本 package，读回 package_id）
#       → 读回成功后生成自测二维码 PNG
#
# 用法：
#   Tools/taptap_upload.sh --app-id <id> --dev-id <id> --version 1.2.3 [--dry-run]
#   Tools/taptap_upload.sh --app-id <id> --dev-id <id> --version 1.2.3 --yes
#   Tools/taptap_upload.sh --preflight                  # 只做本地预检，不联网
#
# 说明：
# - 依据 taptap-cli 内置 skill：--dry-run 与 --yes 两阶段用同一个 --idempotency-key；重试也只复用该 key。
# - 分包（enable_split）CLI 固定关闭、不可用 CLI 上传；需要分包请去开发者后台（见 Docs/taptap_export_report.md R1）。
# - 上传路径必须位于当前工作目录内：脚本会 cd 到包体目录的父目录，再传相对路径。
# - 真实写操作必须显式加 --yes（防误传），脚本不做交互提示。
# - 默认强制与 build-manifest.json 对账（appId / version / zip sha256）；确认要绕过时显式加 --skip-manifest-check。
# - 默认强制 R1 符号门禁：包能打出（插件用 -s ERROR_ON_UNDEFINED_SYMBOLS=0 绕过链接）不代表能跑，
#   缺失的 XLua C 扩展会变成 wasm import 项，运行时一调用就崩。门禁优先现场重扫产物目录，
#   扫不了（无未压缩 .wasm / 缺体检脚本）才回退读 symbol-report.json，并校验报告不比 manifest 旧。
#   确认要传「已知会崩」的包时显式加 --skip-symbol-check。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

# ---------------- 默认值 ----------------
PKG_DIR="${ROOT_DIR}/../TapTapBuild"
ZIP_NAME="game.zip"
APP_ID=""
DEV_ID=""
VERSION=""
QR_OUT=""
PREFLIGHT_ONLY=0
DRY_RUN=0
CONFIRM=0
FORCE_QR=0
SKIP_MANIFEST_CHECK=0
MANIFEST_PATH=""
SKIP_SYMBOL_CHECK=0
SYMBOL_REPORT_PATH=""
SYMBOL_CHECKER="${SCRIPT_DIR}/wasm_symbol_check.py"

usage() {
    sed -n '2,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    cat <<'EOF'

选项：
  --app-id <id>      TapTap 小游戏 AppID（真实上传必填）
  --dev-id <id>      厂商 / 开发者 ID（真实上传必填）
  --version <x.y.z>  开发版本号，三段数字，每段 ≤ 999 无前导零
  --pkg-dir <dir>    导出目录，默认 ../TapTapBuild（相对仓库根）
  --zip <name>       包体文件名，默认 game.zip（注意：真实上传用 game.zip，非 split 包）
  --qr <relpath>     自测二维码输出（相对包体目录父目录），默认 <pkgDirName>/self-test-<version>.png
  --preflight        只做本地预检（zip 入口结构 + manifest 对账 + R1 符号门禁），不调 CLI
  --dry-run          走 CLI 的 --dry-run 两阶段预演，不产生远端写入
  --force-qr         覆盖已存在的二维码文件
  --manifest <path>  build-manifest.json 路径，默认 <pkg-dir>/build-manifest.json
  --skip-manifest-check  跳过与 build-manifest.json 的 appId/版本/sha256 对账（不推荐）
  --symbol-report <path>  符号报告路径，默认 <pkg-dir>/symbol-report.json（仅现场重扫不可用时读取）
  --skip-symbol-check    跳过 R1 符号门禁（会打印告警；只有明确要传「已知会崩」的包才用）
  --yes              确认执行真实写入（上传 + 建开发版本）
  -h, --help         显示帮助
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --app-id)     APP_ID="$2"; shift 2 ;;
        --dev-id)     DEV_ID="$2"; shift 2 ;;
        --version)    VERSION="$2"; shift 2 ;;
        --pkg-dir)    PKG_DIR="$2"; shift 2 ;;
        --zip)        ZIP_NAME="$2"; shift 2 ;;
        --qr)         QR_OUT="$2"; shift 2 ;;
        --preflight)  PREFLIGHT_ONLY=1; shift ;;
        --dry-run)    DRY_RUN=1; shift ;;
        --force-qr)   FORCE_QR=1; shift ;;
        --manifest)   MANIFEST_PATH="$2"; shift 2 ;;
        --skip-manifest-check) SKIP_MANIFEST_CHECK=1; shift ;;
        --symbol-report) SYMBOL_REPORT_PATH="$2"; shift 2 ;;
        --skip-symbol-check) SKIP_SYMBOL_CHECK=1; shift ;;
        --yes)        CONFIRM=1; shift ;;
        -h|--help)    usage; exit 0 ;;
        *) echo "未知参数: $1" >&2; usage; exit 2 ;;
    esac
done

# 包体路径归一（允许相对仓库根）
if [[ "${PKG_DIR}" != /* ]]; then
    PKG_DIR="${ROOT_DIR}/${PKG_DIR}"
fi
PKG_DIR="$(cd "${PKG_DIR}" 2>/dev/null && pwd)" || { echo "[ERR] 包体目录不存在" >&2; exit 2; }
PKG_PARENT="$(dirname "${PKG_DIR}")"
PKG_BASE="$(basename "${PKG_DIR}")"
ZIP_PATH="${PKG_DIR}/${ZIP_NAME}"

echo "[1/4] 本地预检: ${ZIP_PATH}"
[[ -f "${ZIP_PATH}" ]] || { echo "[ERR] 找不到 ${ZIP_PATH}，先跑 Unity 构建器 Build/渠道工具/TapTap/2. 构建并导出（生成 game.zip）" >&2; exit 2; }
if [[ "${ZIP_NAME}" == *split* ]]; then
    echo "[WARN] ${ZIP_NAME} 是分包全量包；官方上传用 game.zip（剔符号文件），除非平台明确要求 split" >&2
fi

# 入口结构：game.json / game.js 必须在 zip 根级（官方面包规则）
ROOT_LIST="$(unzip -Z1 "${ZIP_PATH}")"
echo "${ROOT_LIST}" | grep -qx "game.json" || { echo "[ERR] zip 根级缺 game.json" >&2; exit 2; }
echo "${ROOT_LIST}" | grep -qx "game.js"   || { echo "[ERR] zip 根级缺 game.js" >&2; exit 2; }
if echo "${ROOT_LIST}" | grep -q "^[^/]*/game\.json$"; then
    echo "[WARN] 检测到单层包装目录（<dir>/game.json），CLI 会告警" >&2
fi
ZIP_SIZE="$(du -h "${ZIP_PATH}" | awk '{print $1}')"
echo "      OK: 根级 game.json + game.js，大小 ${ZIP_SIZE}，条目 $(echo "${ROOT_LIST}" | wc -l | tr -d ' ')"

# ---------------- manifest 对账：防止传旧包 / 错版本 / 错渠道 ----------------
if [[ -z "${MANIFEST_PATH}" ]]; then
    MANIFEST_PATH="${PKG_DIR}/build-manifest.json"
fi
if [[ "${SKIP_MANIFEST_CHECK}" == "1" ]]; then
    echo "[WARN] 已跳过 build-manifest.json 对账（--skip-manifest-check），无法保证不是旧包" >&2
elif [[ ! -f "${MANIFEST_PATH}" ]]; then
    echo "[ERR] 找不到 ${MANIFEST_PATH}，无法确认包体来源；请重新出包或显式加 --skip-manifest-check" >&2
    exit 2
else
    echo "[1b/4] 与 build-manifest.json 对账: ${MANIFEST_PATH}"
ZIP_SHA="$(shasum -a 256 "${ZIP_PATH}" | awk '{print $1}')"
ZIP_BYTES="$(wc -c < "${ZIP_PATH}" | tr -d ' ')"
MANIFEST_CHECK="$(python3 - "${MANIFEST_PATH}" "${ZIP_NAME}" "${ZIP_SHA}" "${ZIP_BYTES}" "${APP_ID}" "${VERSION}" <<'PY'
import json, sys
mpath, zip_name, zip_sha, zip_bytes, cli_app_id, cli_ver = sys.argv[1:7]
errs, notes = [], []
try:
    m = json.load(open(mpath, encoding="utf-8"))
except Exception as e:
    print("ERR\t读取 manifest 失败: %s" % e); raise SystemExit(0)

# 1. zip 的 sha256 与字节数必须命中 manifest 记录的同名产物
arts = m.get("artifacts") or []
hit = None
for a in arts:
    parts = str(a).split("|")
    if len(parts) >= 3 and parts[0] == zip_name:
        hit = parts
        break
if hit is None:
    errs.append("manifest 未记录产物 %s（记录的是: %s）" % (zip_name, ", ".join(str(a).split("|")[0] for a in arts) or "无"))
else:
    notes.append("%s sha256=%s… size=%s" % (zip_name, zip_sha[:16], zip_bytes))
    if hit[2] != zip_sha:
        errs.append("%s sha256 不一致：磁盘 %s…，manifest %s…（包体被改动或不是本次构建产物）"
                    % (zip_name, zip_sha[:16], hit[2][:16]))
    if hit[1].isdigit() and int(hit[1]) != int(zip_bytes):
        errs.append("%s 字节数不一致：磁盘 %s，manifest %s" % (zip_name, zip_bytes, hit[1]))

# 2. manifest 结果必须是 SUCCESS
if m.get("result") != "SUCCESS":
    errs.append("manifest result=%s（不是 SUCCESS，禁止上传）" % m.get("result"))

# 3. appId / 版本：命令行显式传了就必须与 manifest 一致
m_app = str(m.get("appId") or "")
m_ver = str(m.get("appVersion") or "")
notes.append("manifest appId=%s appVersion=%s targetKey=%s" % (m_app or "(空)", m_ver or "(空)", m.get("targetKey")))
if cli_app_id and m_app and cli_app_id != m_app:
    errs.append("--app-id %s 与 manifest appId %s 不一致（会传到错误渠道）" % (cli_app_id, m_app))
if cli_ver and m_ver and cli_ver != m_ver:
    errs.append("--version %s 与 manifest appVersion %s 不一致（会建错版本）" % (cli_ver, m_ver))

for n in notes: print("NOTE\t" + n)
for e in errs: print("ERR\t" + e)
print("OK" if not errs else "FAIL")
PY
)"
    while IFS=$'\t' read -r kind msg; do
        case "$kind" in
            NOTE) echo "      $msg" ;;
            ERR)  echo "[ERR] $msg" >&2 ;;
        esac
    done <<< "${MANIFEST_CHECK}"
    if ! grep -qx "OK" <<< "${MANIFEST_CHECK}"; then
        echo "[ERR] manifest 对账未通过，已中止上传" >&2
        exit 2
    fi
    echo "      对账通过"
fi

# ---------------- R1 符号门禁：包能打出 ≠ 能跑 ----------------
# 插件用 -s ERROR_ON_UNDEFINED_SYMBOLS=0 绕过链接，缺失的自定义 XLua C 扩展不会在链接期报错，
# 但会变成 wasm 的 import 项 —— 运行时一调用对应 luaopen_* / pbn_* 就崩（网络层 GameEntry 直接调 pbn_decode）。
# 门禁优先现场重扫产物目录（权威）；扫不了（无未压缩 .wasm / 缺体检脚本）才回退读 symbol-report.json，
# 并校验报告不是上一次构建的残留（不早于 manifest、扫描的文件必须在当前包目录内）。
if [[ -z "${SYMBOL_REPORT_PATH}" ]]; then
    SYMBOL_REPORT_PATH="${PKG_DIR}/symbol-report.json"
fi

symbol_gate_fail() {
    echo "[ERR] R1 符号门禁未通过，已中止上传" >&2
    echo "[ERR] 该包缺失自定义 XLua C 扩展（插件用 -s ERROR_ON_UNDEFINED_SYMBOLS=0 绕过链接），运行时调用即崩" >&2
    echo "[ERR] 补齐源码见 WebGLPlugins/README.md；确认要传「已知会崩」的包时显式加 --skip-symbol-check" >&2
    exit 2
}

if [[ "${SKIP_SYMBOL_CHECK}" == "1" ]]; then
    echo "[WARN] 已跳过 R1 符号门禁（--skip-symbol-check）：无法保证包在运行时不会因缺失扩展崩溃" >&2
else
    echo "[1c/4] R1 符号门禁"
    LIVE_TMP="$(mktemp)"
    LIVE_RC=99
    HAS_WASM=0
    if [[ -n "$(find "${PKG_DIR}" -type f -name '*.wasm' -print -quit 2>/dev/null)" ]]; then
        HAS_WASM=1
    fi
    if [[ -f "${SYMBOL_CHECKER}" ]]; then
        LIVE_RC=0
        python3 "${SYMBOL_CHECKER}" "${PKG_DIR}" --quiet --json "${LIVE_TMP}" >/dev/null 2>&1 || LIVE_RC=$?
    fi

    if [[ "${LIVE_RC}" == "0" ]]; then
        echo "      现场重扫通过：未发现缺失的 XLua C 扩展（${PKG_DIR}）"
    elif [[ "${LIVE_RC}" == "1" ]]; then
        echo "[ERR] 现场重扫发现缺失符号（运行时调用即崩）：" >&2
        python3 - "${LIVE_TMP}" <<'PY' >&2
import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception as e:
    print("      (读取现场报告失败: %s)" % e); raise SystemExit(0)
for s in d.get("missing") or []:
    print("      - %s" % s)
PY
        rm -f "${LIVE_TMP}"
        symbol_gate_fail
    elif [[ "${HAS_WASM}" == "1" ]]; then
        # 目录里有 wasm 却扫不出结果 = 体检脚本缺失或解析失败：不能拿旧报告兜底，直接拒绝
        echo "[ERR] 产物目录里有 .wasm 但现场重扫失败（rc=${LIVE_RC}），无法判定符号是否完整" >&2
        echo "[ERR] 请手工执行: python3 ${SYMBOL_CHECKER} ${PKG_DIR}" >&2
        rm -f "${LIVE_TMP}"
        symbol_gate_fail
    else
        echo "      产物目录没有未压缩 .wasm（rc=${LIVE_RC}），回退读取符号报告: ${SYMBOL_REPORT_PATH}"
        REPORT_CHECK="$(python3 - "${SYMBOL_REPORT_PATH}" "${PKG_DIR}" "${MANIFEST_PATH}" <<'PY'
import json, os, sys, time
rpath, pkg_dir, mpath = sys.argv[1:4]
errs, notes = [], []
if not os.path.isfile(rpath):
    print("ERR\t找不到符号报告 %s（现场重扫不可用时必须提供报告，可显式加 --symbol-report）" % rpath)
    print("FAIL"); raise SystemExit(0)
try:
    r = json.load(open(rpath, encoding="utf-8"))
except Exception as e:
    print("ERR\t读取符号报告失败: %s" % e); print("FAIL"); raise SystemExit(0)

missing = r.get("missing") or []
summary = r.get("summary") or {}
files = r.get("files") or []
notes.append("报告 target=%s files_scanned=%s r1_resolved=%s"
             % (r.get("target") or "(空)", summary.get("files_scanned"), summary.get("r1_resolved")))

if missing:
    errs.append("符号报告记录 %d 个缺失符号: %s" % (len(missing), ", ".join(str(s) for s in missing)))
if summary.get("r1_resolved") is False and not missing:
    errs.append("summary.r1_resolved=false")
if not files:
    errs.append("符号报告没有扫描任何 wasm 文件")
else:
    pkg_real = os.path.realpath(pkg_dir)
    outside = [f.get("path") for f in files
               if not os.path.realpath(str(f.get("path") or "")).startswith(pkg_real + os.sep)]
    if outside:
        errs.append("符号报告扫描的文件不在当前包目录内（可能是别的产物）: %s"
                    % ", ".join(str(x) for x in outside))

# 报告不能比 manifest 旧：否则是上一次构建的残留，对当前包无参考价值
if mpath and os.path.isfile(mpath):
    r_mt, m_mt = os.path.getmtime(rpath), os.path.getmtime(mpath)
    if r_mt + 1 < m_mt:
        errs.append("符号报告比 build-manifest.json 旧（报告 %s < manifest %s），"
                    "可能是上一次构建的残留；请重跑 Tools/wasm_symbol_check.py %s"
                    % (time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(r_mt)),
                       time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(m_mt)), pkg_dir))

for n in notes: print("NOTE\t" + n)
for e in errs: print("ERR\t" + e)
print("OK" if not errs else "FAIL")
PY
)"
        while IFS=$'\t' read -r kind msg; do
            case "$kind" in
                NOTE) echo "      $msg" ;;
                ERR)  echo "[ERR] $msg" >&2 ;;
            esac
        done <<< "${REPORT_CHECK}"
        if ! grep -qx "OK" <<< "${REPORT_CHECK}"; then
            rm -f "${LIVE_TMP}"
            symbol_gate_fail
        fi
        echo "      符号报告检查通过"
    fi
    rm -f "${LIVE_TMP}"
fi

if [[ "${PREFLIGHT_ONLY}" == "1" ]]; then
    echo "[DONE] preflight only"
    exit 0
fi

# ---------------- 前置：CLI 与登录态 ----------------
command -v taptap-cli >/dev/null 2>&1 || { echo "[ERR] 未安装 taptap-cli（npm i -g @taptap/cli）" >&2; exit 2; }
if [[ "${DRY_RUN}" != "1" ]]; then
    AUTH_JSON="$(taptap-cli auth status --json 2>/dev/null || true)"
    echo "${AUTH_JSON}" | python3 -c "import sys,json; d=json.load(sys.stdin).get('data',{}); sys.exit(0 if d.get('hasAccessToken') else 1)" \
        || { echo "[ERR] 未登录 TapTap：先 taptap-cli auth login（或用户完成设备码授权）" >&2; exit 2; }
fi

if [[ -z "${VERSION}" ]]; then
    echo "[ERR] 缺少 --version <x.y.z>" >&2; exit 2
fi
if ! [[ "${VERSION}" =~ ^(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})$ ]]; then
    echo "[ERR] 版本号必须是三段数字 x.y.z（每段 ≤999、无前导零）: ${VERSION}" >&2; exit 2
fi
if [[ -z "${APP_ID}" || -z "${DEV_ID}" ]]; then
    if [[ "${DRY_RUN}" == "1" ]]; then
        APP_ID="${APP_ID:-1}"; DEV_ID="${DEV_ID:-1}"   # dry-run 离线预演：CLI 仍强制要求这两个参数，占位即可
    else
        echo "[ERR] 真实上传需要 --app-id 与 --dev-id" >&2; exit 2
    fi
fi
if [[ "${DRY_RUN}" != "1" && "${CONFIRM}" != "1" ]]; then
    echo "[ERR] 真实写操作需加 --yes；先跑 --dry-run 预览" >&2; exit 2
fi

# 二维码输出路径（CLI 要求是当前工作目录内的相对路径）
if [[ -z "${QR_OUT}" ]]; then
    QR_OUT="${PKG_BASE}/self-test-${VERSION}.png"
fi
if [[ "${QR_OUT}" == /* || "${QR_OUT}" == ..* ]]; then
    echo "[ERR] --qr 必须是相对包体目录父目录的路径: ${QR_OUT}" >&2; exit 2
fi

cd "${PKG_PARENT}"   # 之后所有路径都相对这里

# ---------------- 阶段 1：上传产物（artifact） ----------------
echo "[2/4] 上传产物 (artifact): ${PKG_BASE}/${ZIP_NAME}"
UPLOAD_ARGS=(upload-mini-app-package "${PKG_BASE}/${ZIP_NAME}" --json)
[[ -n "${APP_ID}" ]] && UPLOAD_ARGS+=(--app-id "${APP_ID}")
[[ -n "${DEV_ID}" ]] && UPLOAD_ARGS+=(--dev-id "${DEV_ID}")
if [[ "${DRY_RUN}" == "1" ]]; then
    UPLOAD_ARGS+=(--dry-run)
else
    UPLOAD_ARGS+=(--yes)
fi
UPLOAD_JSON="$(taptap-cli "${UPLOAD_ARGS[@]}" 2>&1 | tee /tmp/taptap_upload_last.json)"
echo "      upload 输出已存 /tmp/taptap_upload_last.json"

if [[ "${DRY_RUN}" == "1" ]]; then
    echo "[3/4] dry-run: 上传预演完成，不创建版本"
    echo "[DONE] dry-run"
    exit 0
fi

# 从返回 JSON 递归找 artifactId / taskId（字段层级随 CLI 版本可能变化，不写死路径）
read -r ARTIFACT_ID TASK_ID < <(python3 - <<'PY'
import json, re, sys
raw = open("/tmp/taptap_upload_last.json", encoding="utf-8").read()
try:
    doc = json.loads(raw)
except Exception:
    # 可能混了日志行：截取第一个 '{' 到最后一个 '}'
    s = raw[raw.find("{"): raw.rfind("}") + 1]
    doc = json.loads(s)

found = {}
def walk(node):
    if isinstance(node, dict):
        for k, v in node.items():
            lk = k.lower()
            if isinstance(v, (str, int)) and str(v) != "":
                if "artifact" in lk and ("id" in lk):
                    found.setdefault("artifact", str(v))
                if ("task" in lk and "id" in lk) or lk in ("task_id", "taskid"):
                    found.setdefault("task", str(v))
            walk(v)
    elif isinstance(node, list):
        for x in node:
            walk(x)
walk(doc)
print(found.get("artifact", ""), found.get("task", ""))
PY
)
if [[ -z "${ARTIFACT_ID}" || -z "${TASK_ID}" ]]; then
    echo "[ERR] 上传结果里没解析到 artifactId/taskId，请查看 /tmp/taptap_upload_last.json" >&2
    exit 2
fi
echo "      artifactId=${ARTIFACT_ID} taskId=${TASK_ID}"

# ---------------- 阶段 2：建开发版本 + 自测码 ----------------
IDEM_KEY="taptap-miniapp-${VERSION}-${ARTIFACT_ID}"
echo "[3/4] 创建开发版本: version=${VERSION} (idempotency-key=${IDEM_KEY})"
CREATE_ARGS=(package-management +create-mini-app-version
    --app-id "${APP_ID}" --dev-id "${DEV_ID}"
    --artifact-id "${ARTIFACT_ID}" --task-id "${TASK_ID}"
    --version-name "${VERSION}" --idempotency-key "${IDEM_KEY}"
    --qr-output "${QR_OUT}" --json --yes)
if [[ "${FORCE_QR}" == "1" ]]; then
    CREATE_ARGS+=(--force-qr)
fi
CREATE_JSON="$(taptap-cli "${CREATE_ARGS[@]}" 2>&1 | tee /tmp/taptap_create_version_last.json)"
echo "      输出已存 /tmp/taptap_create_version_last.json"
echo "      二维码: ${PKG_PARENT}/${QR_OUT}"

echo "[4/4] 结果"
python3 - <<'PY'
import json
raw = open("/tmp/taptap_create_version_last.json", encoding="utf-8").read()
try:
    d = json.loads(raw)
except Exception:
    print(raw[-1200:]); raise SystemExit(0)
data = d.get("data", d)
status = data.get("status", "")
print("      status =", status or "(未提供)")
if status == "applied":
    print("      packageId =", data.get("packageId") or data.get("package_id") or "(见原始输出)")
    print("      下一步：把二维码 PNG 发给用户扫码自测；要设为资料页主包走 taptap-cli app select-package（不属于本脚本）")
elif status == "submitted_readback_pending":
    print("      提交已受理但包体库暂未读回：先 list-mini-app-packages 复查，不要重复提交同一产物")
    print("      submittedPackageId =", data.get("submittedPackageId"))
else:
    print("      原始输出：", json.dumps(d, ensure_ascii=False)[:800])
PY
