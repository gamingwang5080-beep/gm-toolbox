#!/usr/bin/env bash
# GM工作箱 - 公共核心库 (零遥测 / 零外部中转 / 强制 HTTPS)

GM_APP_NAME="GM工作箱"
GM_VERSION="1.0.0"
GM_INSTALL_DIR="${GM_INSTALL_DIR:-/opt/gm-toolbox}"
GM_BIN_LINK="/usr/local/bin/gm"
GM_BACKUP_DIR="/var/backups/gm-toolbox"
GM_LOG_FILE="/var/log/gm-toolbox.log"

# 默认个人 GitHub 仓库（上传后可更新为你的实际 用户名/仓库名）
GM_DEFAULT_REPO="${GM_REPO:-gamingwang5080-beep/gm-toolbox}"
GM_DEFAULT_BRANCH="${GM_BRANCH:-main}"

# 终端颜色（自动适配非 TTY 与 NO_COLOR）
if [ -t 1 ] && [ "${TERM:-dumb}" != "dumb" ] && [ -z "${NO_COLOR:-}" ]; then
    C_RED='\033[31m'
    C_GREEN='\033[32m'
    C_YELLOW='\033[33m'
    C_BLUE='\033[34m'
    C_CYAN='\033[96m'
    C_GRAY='\033[90m'
    C_BOLD='\033[1m'
    C_RESET='\033[0m'
else
    C_RED='' C_GREEN='' C_YELLOW='' C_BLUE='' C_CYAN='' C_GRAY='' C_BOLD='' C_RESET=''
fi

gm_log() {
    local level="$1"
    shift
    local msg="$*"
    local ts
    ts=$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo "unknown")
    if [ -w "$(dirname "$GM_LOG_FILE")" ] 2>/dev/null; then
        printf '[%s] [%s] %s\n' "$ts" "$level" "$msg" >> "$GM_LOG_FILE" 2>/dev/null || true
    fi
}

gm_info() {
    printf '%b[信息]%b %s\n' "$C_CYAN" "$C_RESET" "$*"
    gm_log "INFO" "$*"
}

gm_ok() {
    printf '%b[成功]%b %s\n' "$C_GREEN" "$C_RESET" "$*"
    gm_log "OK" "$*"
}

gm_warn() {
    printf '%b[警告]%b %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2
    gm_log "WARN" "$*"
}

gm_err() {
    printf '%b[错误]%b %s\n' "$C_RED" "$C_RESET" "$*" >&2
    gm_log "ERROR" "$*"
}

gm_hr() {
    printf '%b-------------------------------------------------%b\n' "$C_GRAY" "$C_RESET"
}

gm_header() {
    local title="$1"
    clear 2>/dev/null || true
    printf '%b%b=================================================%b\n' "$C_CYAN" "$C_BOLD" "$C_RESET"
    printf '  %b%b%s%b\n' "$C_CYAN" "$C_BOLD" "$title" "$C_RESET"
    printf '%b%b=================================================%b\n' "$C_CYAN" "$C_BOLD" "$C_RESET"
}

gm_pause() {
    printf '\n'
    read -r -p "按回车键继续..." _ || true
}

gm_confirm() {
    local prompt="${1:-确认继续吗？}"
    local default_ans="${2:-N}"
    local hint="[y/N]"
    [ "$default_ans" = "Y" ] && hint="[Y/n]"
    local ans
    read -r -p "${prompt} ${hint}: " ans || return 1
    ans="${ans:-$default_ans}"
    case "$ans" in
        [Yy]|[Yy][Ee][Ss]) return 0 ;;
        *) return 1 ;;
    esac
}

gm_has_cmd() {
    command -v "$1" >/dev/null 2>&1
}

gm_require_root() {
    if [ "${EUID:-$(id -u)}" -ne 0 ]; then
        gm_err "此操作需要 root 权限，请使用 sudo gm 或切换 root 用户运行。"
        return 1
    fi
    return 0
}

# 安全 HTTPS 下载：强制 TLS 1.2+ 与证书校验，禁止 -k / --no-check-certificate
gm_download() {
    local url="$1"
    local dest="$2"
    local max_time="${3:-60}"

    case "$url" in
        https://*) ;;
        *)
            gm_err "安全策略拒绝非 HTTPS 链接: $url"
            return 1
            ;;
    esac

    if gm_has_cmd curl; then
        curl -fsSL --proto '=https' --tlsv1.2 --connect-timeout 10 --max-time "$max_time" -o "$dest" "$url"
    elif gm_has_cmd wget; then
        wget --https-only --secure-protocol=TLSv1_2 --timeout=15 -qO "$dest" "$url"
    else
        gm_err "系统未安装 curl 或 wget，无法执行下载。"
        return 1
    fi
}

gm_fetch_text() {
    local url="$1"
    local max_time="${2:-10}"
    case "$url" in
        https://*) ;;
        *) return 1 ;;
    esac
    if gm_has_cmd curl; then
        curl -fsSL --proto '=https' --tlsv1.2 --connect-timeout 5 --max-time "$max_time" "$url" 2>/dev/null
    elif gm_has_cmd wget; then
        wget --https-only --secure-protocol=TLSv1_2 --timeout="$max_time" -qO- "$url" 2>/dev/null
    else
        return 1
    fi
}

gm_verify_sha256() {
    local file="$1"
    local expected="$2"
    local actual=""
    if gm_has_cmd sha256sum; then
        actual=$(sha256sum "$file" | awk '{print $1}')
    elif gm_has_cmd shasum; then
        actual=$(shasum -a 256 "$file" | awk '{print $1}')
    else
        gm_err "缺少 sha256sum/shasum 工具，无法校验文件完整性。"
        return 1
    fi
    if [ "${actual,,}" != "${expected,,}" ]; then
        gm_err "SHA256 校验失败！预期: $expected，实际: $actual"
        return 1
    fi
    return 0
}

# 基础输入校验，防止命令或配置注入
gm_valid_port() {
    local port="$1"
    [[ "$port" =~ ^[0-9]+$ ]] && [ "$port" -ge 1 ] && [ "$port" -le 65535 ]
}

gm_valid_hostname() {
    local name="$1"
    [[ "$name" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*$ ]]
}

gm_valid_ipv4() {
    local ip="$1"
    [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    local IFS='.'
    local -a octets
    read -r -a octets <<< "$ip"
    local o
    for o in "${octets[@]}"; do
        [ "$o" -ge 0 ] && [ "$o" -le 255 ] || return 1
    done
    return 0
}

gm_valid_username() {
    local user="$1"
    [[ "$user" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]
}
