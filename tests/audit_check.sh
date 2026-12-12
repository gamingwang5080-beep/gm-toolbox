#!/usr/bin/env bash
# GM工作箱 - 语法与安全红线自检脚本
# 用法: bash tests/audit_check.sh

set -euo pipefail

ROOT_DIR=$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
FAIL=0

pass() { printf '[PASS] %s\n' "$*"; }
fail() { printf '[FAIL] %s\n' "$*" >&2; FAIL=1; }

mapfile -t SCRIPTS < <(
    find "$ROOT_DIR" \
        -path "$ROOT_DIR/.git" -prune -o \
        -type f \( -name '*.sh' -o -path "$ROOT_DIR/bin/gm" \) -print | sort
)

echo "=== 1. Bash 语法检查 (${#SCRIPTS[@]} 个脚本) ==="
for f in "${SCRIPTS[@]}"; do
    if bash -n "$f"; then
        pass "bash -n: ${f#"$ROOT_DIR"/}"
    else
        fail "语法错误: ${f#"$ROOT_DIR"/}"
    fi
done

echo ""
echo "=== 2. 行尾格式检查 (禁止 Windows CRLF) ==="
for f in "${SCRIPTS[@]}" "$ROOT_DIR/templates/sysctl-gm-net.conf"; do
    if grep -q $'\r' "$f"; then
        fail "发现 CRLF 行尾: ${f#"$ROOT_DIR"/}"
    else
        pass "LF 行尾正常: ${f#"$ROOT_DIR"/}"
    fi
done

echo ""
echo "=== 3. 安全红线检查（零遥测 / 零跳过 TLS / 零野域名）==="
CODE_FILES=()
for f in "${SCRIPTS[@]}"; do
    [[ "$f" == *"/tests/audit_check.sh" ]] && continue
    CODE_FILES+=("$f")
done

check_forbidden() {
    local desc="$1"
    local regex="$2"
    local hits
    hits=$(grep -En -- "$regex" "${CODE_FILES[@]}" | grep -Ev '^[^:]+:[0-9]+:[[:space:]]*#' || true)
    if [ -n "$hits" ]; then
        printf '%s\n' "$hits"
        fail "触发安全红线 [${desc}]"
    else
        pass "通过红线检查: ${desc}"
    fi
}

check_forbidden "禁用 --no-check-certificate" "--no-check-certificate"
check_forbidden "禁用 curl -k 跳过证书校验" 'curl[[:space:]]+[^#]*[[:space:]]-[a-zA-Z]*k([[:space:]]|$)'
check_forbidden "禁用原版遗留/个人反代/野域名" '(kejilion|kjlion|jhb\.ovh|git\.io|hotdog\.eu\.org|linuxmirrors\.cn|send_stats)'
check_forbidden "禁用明文 http:// 远端下载" '(curl|wget)[[:space:]]+[^#]*http://'
check_forbidden "禁用 eval 动态执行" '(^|[[:space:];])eval[[:space:]]'

echo ""
if [ "$FAIL" -ne 0 ]; then
    echo "自检未通过，请修复上述问题后再推送！"
    exit 1
fi
echo "全部语法与安全自检通过！"
