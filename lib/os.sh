#!/usr/bin/env bash
# GM工作箱 - 发行版识别、官方包管理器与服务管理抽象层

GM_OS_ID="unknown"
GM_OS_NAME="Unknown Linux"
GM_OS_VERSION=""
GM_OS_CODENAME=""
GM_PKG_MGR="unknown"
GM_INIT_SYS="unknown"
GM_ARCH_RAW=""
GM_ARCH=""

gm_detect_os() {
    GM_ARCH_RAW=$(uname -m 2>/dev/null || echo "unknown")
    case "$GM_ARCH_RAW" in
        x86_64|amd64) GM_ARCH="amd64" ;;
        aarch64|arm64) GM_ARCH="arm64" ;;
        armv7l|armv7) GM_ARCH="armv7" ;;
        *) GM_ARCH="$GM_ARCH_RAW" ;;
    esac

    if [ -r /etc/os-release ]; then
        # 安全解析 os-release（不直接 source 避免执行意外内容）
        GM_OS_ID=$(awk -F= '/^ID=/{gsub(/"/, "", $2); print tolower($2); exit}' /etc/os-release)
        GM_OS_NAME=$(awk -F= '/^PRETTY_NAME=/{gsub(/"/, "", $2); print $2; exit}' /etc/os-release)
        GM_OS_VERSION=$(awk -F= '/^VERSION_ID=/{gsub(/"/, "", $2); print $2; exit}' /etc/os-release)
        GM_OS_CODENAME=$(awk -F= '/^VERSION_CODENAME=/{gsub(/"/, "", $2); print $2; exit}' /etc/os-release)
    fi

    if gm_has_cmd apt-get; then
        GM_PKG_MGR="apt"
    elif gm_has_cmd dnf; then
        GM_PKG_MGR="dnf"
    elif gm_has_cmd yum; then
        GM_PKG_MGR="yum"
    elif gm_has_cmd apk; then
        GM_PKG_MGR="apk"
    elif gm_has_cmd pacman; then
        GM_PKG_MGR="pacman"
    fi

    if [ -d /run/systemd/system ] && gm_has_cmd systemctl; then
        GM_INIT_SYS="systemd"
    elif gm_has_cmd rc-service; then
        GM_INIT_SYS="openrc"
    elif gm_has_cmd service; then
        GM_INIT_SYS="sysv"
    fi
}

gm_pkg_update() {
    case "$GM_PKG_MGR" in
        apt) DEBIAN_FRONTEND=noninteractive apt-get update -y ;;
        dnf) dnf makecache -y ;;
        yum) yum makecache -y ;;
        apk) apk update ;;
        pacman) pacman -Sy --noconfirm ;;
        *) gm_err "不支持的包管理器: $GM_PKG_MGR"; return 1 ;;
    esac
}

gm_pkg_install() {
    [ "$#" -gt 0 ] || return 0
    case "$GM_PKG_MGR" in
        apt)
            DEBIAN_FRONTEND=noninteractive apt-get update -y -qq
            DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"
            ;;
        dnf) dnf install -y "$@" ;;
        yum) yum install -y "$@" ;;
        apk) apk add --no-cache "$@" ;;
        pacman) pacman -S --noconfirm --needed "$@" ;;
        *) gm_err "不支持的包管理器: $GM_PKG_MGR"; return 1 ;;
    esac
}

gm_pkg_remove() {
    [ "$#" -gt 0 ] || return 0
    case "$GM_PKG_MGR" in
        apt) DEBIAN_FRONTEND=noninteractive apt-get purge -y "$@" ;;
        dnf) dnf remove -y "$@" ;;
        yum) yum remove -y "$@" ;;
        apk) apk del "$@" ;;
        pacman) pacman -Rns --noconfirm "$@" ;;
        *) gm_err "不支持的包管理器: $GM_PKG_MGR"; return 1 ;;
    esac
}

gm_pkg_upgrade_all() {
    case "$GM_PKG_MGR" in
        apt)
            DEBIAN_FRONTEND=noninteractive apt-get update -y
            DEBIAN_FRONTEND=noninteractive apt-get upgrade -y
            ;;
        dnf) dnf upgrade -y ;;
        yum) yum update -y ;;
        apk) apk update && apk upgrade ;;
        pacman) pacman -Syu --noconfirm ;;
        *) gm_err "不支持的包管理器: $GM_PKG_MGR"; return 1 ;;
    esac
}

gm_pkg_clean() {
    case "$GM_PKG_MGR" in
        apt)
            DEBIAN_FRONTEND=noninteractive apt-get autoremove -y
            apt-get autoclean -y
            apt-get clean -y
            ;;
        dnf)
            dnf autoremove -y
            dnf clean all
            ;;
        yum)
            yum autoremove -y 2>/dev/null || true
            yum clean all
            ;;
        apk)
            rm -rf /var/cache/apk/*
            ;;
        pacman)
            pacman -Sc --noconfirm
            ;;
        *) gm_warn "未识别的包管理器，跳过软件缓存清理。" ;;
    esac
}

gm_svc_action() {
    local action="$1"
    local svc="$2"
    case "$GM_INIT_SYS" in
        systemd)
            case "$action" in
                enable)  systemctl enable "$svc" ;;
                disable) systemctl disable "$svc" ;;
                start)   systemctl start "$svc" ;;
                stop)    systemctl stop "$svc" ;;
                restart) systemctl restart "$svc" ;;
                reload)  systemctl reload "$svc" ;;
                status)  systemctl --no-pager status "$svc" ;;
                is-active) systemctl is-active --quiet "$svc" ;;
                *) return 1 ;;
            esac
            ;;
        openrc)
            case "$action" in
                enable)  rc-update add "$svc" default ;;
                disable) rc-update del "$svc" default ;;
                start|stop|restart|reload|status) rc-service "$svc" "$action" ;;
                is-active) rc-service "$svc" status >/dev/null 2>&1 ;;
                *) return 1 ;;
            esac
            ;;
        sysv)
            case "$action" in
                start|stop|restart|reload|status) service "$svc" "$action" ;;
                is-active) service "$svc" status >/dev/null 2>&1 ;;
                *) return 1 ;;
            esac
            ;;
        *)
            gm_err "未检测到支持的 init 服务管理器。"
            return 1
            ;;
    esac
}

gm_ssh_service_name() {
    if [ "$GM_INIT_SYS" = "systemd" ]; then
        if systemctl list-unit-files 2>/dev/null | grep -q '^ssh\.service'; then
            echo "ssh"
            return 0
        fi
    fi
    echo "sshd"
}
