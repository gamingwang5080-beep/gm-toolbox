#!/usr/bin/env bash
# GM工作箱 - 模块 4: BBR 管理（原生内核 BBR + 可选官方 XanMod BBRv3，零野脚本）

GM_BBR_CONF="/etc/sysctl.d/99-gm-bbr.conf"

gm_bbr_detect_psabi_level() {
    # 纯本地解析 /proc/cpuinfo flags 判断 x86-64 psABI 等级，无需外部脚本
    local flags
    flags=$(awk -F': ' '/^flags[ \t]*:/ {print $2; exit}' /proc/cpuinfo 2>/dev/null || true)
    has_flag() { [[ " $flags " == *" $1 "* ]]; }

    local level=1
    if has_flag cx16 && has_flag lahf_lm && has_flag popcnt && has_flag sse4_1 && has_flag sse4_2 && has_flag ssse3; then
        level=2
    fi
    if [ "$level" -eq 2 ] && has_flag avx && has_flag avx2 && has_flag bmi1 && has_flag bmi2 && has_flag f16c && has_flag fma && has_flag movbe && has_flag xsave; then
        level=3
    fi
    if [ "$level" -eq 3 ] && has_flag avx512f && has_flag avx512bw && has_flag avx512cd && has_flag avx512dq && has_flag avx512vl; then
        level=4
    fi
    echo "$level"
}

gm_bbr_enable_native() {
    local qdisc="${1:-fq}"
    gm_require_root || return 1

    # 检查内核是否支持 BBR
    modprobe tcp_bbr 2>/dev/null || true
    local avail
    avail=$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || true)
    if [[ " $avail " != *" bbr "* ]]; then
        gm_err "当前内核 ($(uname -r)) 不支持原生 BBR（可用算法: ${avail:-未知}）。"
        gm_info "请升级系统内核（>= 4.9）后再尝试开启。"
        return 1
    fi

    if [ "$qdisc" = "cake" ]; then
        modprobe sch_cake 2>/dev/null || true
        if ! tc qdisc help 2>&1 | grep -qi cake && ! grep -q '^sch_cake ' /proc/modules 2>/dev/null; then
            gm_warn "当前内核可能未启用 sch_cake 模块，将回退使用 fq。"
            qdisc="fq"
        fi
    fi

    mkdir -p /etc/sysctl.d
    [ -f "$GM_BBR_CONF" ] && gm_backup_file "$GM_BBR_CONF" >/dev/null

    cat > "$GM_BBR_CONF" <<EOF
# Managed by GM工作箱
net.core.default_qdisc = ${qdisc}
net.ipv4.tcp_congestion_control = bbr
EOF

    if sysctl -p "$GM_BBR_CONF" >/dev/null 2>&1; then
        gm_ok "已开启原生 BBR（队列算法: ${qdisc}）！"
        printf '当前算法: %s / %s\n' \
            "$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)" \
            "$(sysctl -n net.core.default_qdisc 2>/dev/null)"
    else
        gm_err "sysctl 应用失败，请检查内核参数支持情况。"
        return 1
    fi
}

gm_bbr_disable() {
    gm_require_root || return 1
    if [ -f "$GM_BBR_CONF" ]; then
        gm_backup_file "$GM_BBR_CONF" >/dev/null
        rm -f "$GM_BBR_CONF"
    fi
    sysctl -w net.ipv4.tcp_congestion_control=cubic >/dev/null 2>&1 || true
    sysctl -w net.core.default_qdisc=fq_codel >/dev/null 2>&1 || true
    sysctl --system >/dev/null 2>&1 || true
    gm_ok "已移除 GM BBR 配置并恢复默认算法（当前: $(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)）。"
}

gm_bbr_install_xanmod() {
    gm_require_root || return 1
    if [ "$GM_ARCH" != "amd64" ]; then
        gm_err "官方 XanMod 内核仓库仅支持 x86_64 架构（当前: $GM_ARCH_RAW）。"
        gm_info "ARM64 机器建议直接使用系统最新官方内核自带的原生 BBR（选项 1），无需第三方野脚本。"
        return 1
    fi
    if [ "$GM_OS_ID" != "debian" ] && [ "$GM_OS_ID" != "ubuntu" ]; then
        gm_err "官方 XanMod APT 仓库仅支持 Debian / Ubuntu（当前: $GM_OS_ID）。"
        return 1
    fi

    local abi_level pkg_name
    abi_level=$(gm_bbr_detect_psabi_level)
    pkg_name="linux-xanmod-x64v${abi_level}"

    gm_info "检测到本机 CPU 支持等级: x86-64-v${abi_level}"
    gm_info "将从 XanMod 官方仓库 (deb.xanmod.org + GPG 验签) 安装: ${pkg_name}"
    gm_warn "更换内核存在极小概率引导异常风险，请确保已备份重要数据。"
    if ! gm_confirm "确认安装官方 XanMod 内核以启用 BBRv3？" "N"; then
        gm_info "已取消安装。"
        return 0
    fi

    gm_pkg_install gnupg ca-certificates curl || return 1

    local key_tmp
    key_tmp=$(mktemp)
    if ! gm_download "https://dl.xanmod.org/archive.key" "$key_tmp" 30; then
        rm -f "$key_tmp"
        gm_err "下载 XanMod 官方 GPG 公钥失败。"
        return 1
    fi
    mkdir -p /etc/apt/keyrings
    gpg --dearmor --yes -o /etc/apt/keyrings/xanmod-archive-keyring.gpg "$key_tmp"
    rm -f "$key_tmp"

    printf 'deb [signed-by=/etc/apt/keyrings/xanmod-archive-keyring.gpg] https://deb.xanmod.org releases main\n' \
        > /etc/apt/sources.list.d/xanmod-release.list

    if DEBIAN_FRONTEND=noninteractive apt-get update -y && DEBIAN_FRONTEND=noninteractive apt-get install -y "$pkg_name"; then
        gm_bbr_enable_native fq || true
        gm_ok "官方 XanMod 内核 (${pkg_name}) 安装成功！重启服务器后即可生效 BBRv3。"
        if gm_confirm "是否现在重启服务器？" "N"; then
            reboot
        fi
    else
        gm_err "XanMod 内核安装失败，请检查上方 apt 输出。"
        return 1
    fi
}

gm_bbr_uninstall_xanmod() {
    gm_require_root || return 1
    if [ "$GM_PKG_MGR" != "apt" ]; then
        gm_err "仅支持 Debian/Ubuntu 卸载 XanMod 内核。"
        return 1
    fi
    if ! dpkg -l 'linux-*xanmod*' 2>/dev/null | grep -q '^ii'; then
        gm_info "未检测到已安装的 XanMod 内核。"
        return 0
    fi
    if ! gm_confirm "确认卸载 XanMod 内核并清理官方源配置？" "N"; then
        return 0
    fi
    DEBIAN_FRONTEND=noninteractive apt-get purge -y 'linux-*xanmod*'
    DEBIAN_FRONTEND=noninteractive apt-get autoremove -y
    rm -f /etc/apt/sources.list.d/xanmod-release.list /etc/apt/keyrings/xanmod-archive-keyring.gpg
    gm_has_cmd update-grub && update-grub || true
    gm_ok "XanMod 内核已卸载，重启后将切回发行版官方内核。"
}

gm_mod_bbr_menu() {
    while true; do
        local kernel cc qdisc avail bbr_mod_info
        kernel=$(uname -r)
        cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "N/A")
        qdisc=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo "N/A")
        avail=$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || echo "N/A")
        bbr_mod_info=$(modinfo tcp_bbr 2>/dev/null | awk '/^version:/{print $2; exit}')

        gm_header "GM工作箱 - BBR 管理"
        printf ' %b当前内核:%b   %s\n' "$C_CYAN" "$C_RESET" "$kernel"
        printf ' %b当前算法:%b   %s / %s\n' "$C_CYAN" "$C_RESET" "$cc" "$qdisc"
        printf ' %b可用算法:%b   %s\n' "$C_CYAN" "$C_RESET" "$avail"
        [ -n "$bbr_mod_info" ] && printf ' %bBBR 模块版:%b %s\n' "$C_CYAN" "$C_RESET" "$bbr_mod_info"
        gm_hr
        printf '  %b1.%b 开启原生 BBR + fq（推荐，零外部脚本）\n' "$C_GREEN" "$C_RESET"
        printf '  %b2.%b 开启原生 BBR + cake\n' "$C_CYAN" "$C_RESET"
        printf '  %b3.%b 关闭 / 还原 BBR 配置\n' "$C_YELLOW" "$C_RESET"
        gm_hr
        printf '  %b4.%b 安装官方 XanMod 内核启用 BBRv3（仅 Debian/Ubuntu x86_64）\n' "$C_CYAN" "$C_RESET"
        printf '  %b5.%b 卸载 XanMod 内核\n' "$C_RED" "$C_RESET"
        gm_hr
        printf '  %b0.%b 返回主菜单\n' "$C_GRAY" "$C_RESET"
        gm_hr

        local c
        read -r -p "请输入选项 [0-5]: " c || return 0
        case "$c" in
            1) gm_bbr_enable_native fq; gm_pause ;;
            2) gm_bbr_enable_native cake; gm_pause ;;
            3) gm_bbr_disable; gm_pause ;;
            4) gm_bbr_install_xanmod; gm_pause ;;
            5) gm_bbr_uninstall_xanmod; gm_pause ;;
            0) return 0 ;;
            *) gm_warn "无效选项"; sleep 1 ;;
        esac
    done
}
