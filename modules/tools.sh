#!/usr/bin/env bash
# GM工作箱 - 模块 6: 系统工具（含 Nginx / 3x-ui / Hermes + 精选安全运维工具）

# ---------------- 基础配置 ----------------

gm_tool_timezone() {
    gm_header "系统工具 - 设置系统时区"
    gm_require_root || return 1
    printf '当前时间: %s (%s)\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$(date +%Z)"
    gm_hr
    printf '  1. Asia/Shanghai (中国标准时间)\n'
    printf '  2. Asia/Tokyo\n'
    printf '  3. Asia/Singapore\n'
    printf '  4. UTC\n'
    printf '  5. 自定义输入\n'
    printf '  0. 返回\n'
    local c tz=""
    read -r -p "请选择 [0-5]: " c || return 0
    case "$c" in
        1) tz="Asia/Shanghai" ;;
        2) tz="Asia/Tokyo" ;;
        3) tz="Asia/Singapore" ;;
        4) tz="UTC" ;;
        5) read -r -p "请输入时区名称 (例如 America/Los_Angeles): " tz || return 0 ;;
        0) return 0 ;;
        *) gm_warn "无效选择"; return 1 ;;
    esac

    if [ ! -f "/usr/share/zoneinfo/$tz" ]; then
        gm_err "时区不存在: $tz"
        return 1
    fi
    if gm_has_cmd timedatectl; then
        timedatectl set-timezone "$tz"
    else
        ln -sf "/usr/share/zoneinfo/$tz" /etc/localtime
        echo "$tz" > /etc/timezone 2>/dev/null || true
    fi
    gm_ok "时区已设置为 $tz，当前时间: $(date '+%Y-%m-%d %H:%M:%S %Z')"
}

gm_tool_hostname() {
    gm_header "系统工具 - 修改主机名"
    gm_require_root || return 1
    printf '当前主机名: %s\n' "$(uname -n)"
    local new_host
    read -r -p "请输入新主机名（直接回车取消）: " new_host || return 0
    [ -z "$new_host" ] && return 0
    if ! gm_valid_hostname "$new_host"; then
        gm_err "主机名格式不合法（仅允许字母、数字、连字符和点）。"
        return 1
    fi
    if gm_has_cmd hostnamectl; then
        hostnamectl set-hostname "$new_host"
    else
        hostname "$new_host"
        echo "$new_host" > /etc/hostname
    fi
    gm_backup_file /etc/hosts >/dev/null
    if grep -q '^127\.0\.1\.1' /etc/hosts; then
        sed -i "s/^127\.0\.1\.1.*/127.0.1.1\t${new_host}/" /etc/hosts
    else
        printf '127.0.1.1\t%s\n' "$new_host" >> /etc/hosts
    fi
    gm_ok "主机名已修改为: $new_host"
}

gm_tool_swap() {
    gm_header "系统工具 - 虚拟内存 (Swap) 管理"
    gm_require_root || return 1
    free -h
    gm_hr
    local size_mb
    read -r -p "请输入要设置的 Swap 大小（单位 MB，输入 0 为关闭 Swap，回车取消）: " size_mb || return 0
    [ -z "$size_mb" ] && return 0
    if ! [[ "$size_mb" =~ ^[0-9]+$ ]]; then
        gm_err "请输入非负整数。"
        return 1
    fi

    gm_backup_file /etc/fstab >/dev/null
    if swapon --show=NAME --noheadings 2>/dev/null | grep -qx '/swapfile'; then
        swapoff /swapfile || true
    fi
    rm -f /swapfile
    sed -i '\|/swapfile|d' /etc/fstab

    if [ "$size_mb" -eq 0 ]; then
        gm_ok "已关闭并移除 /swapfile。"
        return 0
    fi

    gm_info "正在创建 ${size_mb}MB Swap 文件..."
    if gm_has_cmd fallocate && fallocate -l "${size_mb}M" /swapfile 2>/dev/null; then
        :
    else
        dd if=/dev/zero of=/swapfile bs=1M count="$size_mb" status=progress
    fi
    chmod 600 /swapfile
    mkswap /swapfile >/dev/null
    swapon /swapfile
    echo '/swapfile none swap sw 0 0' >> /etc/fstab
    gm_ok "Swap (${size_mb}MB) 创建并启用成功！"
    free -h
}

gm_tool_dns() {
    gm_header "系统工具 - 优化系统 DNS"
    gm_require_root || return 1
    printf '当前 /etc/resolv.conf:\n'
    cat /etc/resolv.conf 2>/dev/null || true
    gm_hr
    printf '  1. Cloudflare + Google (1.1.1.1 / 8.8.8.8，推荐海外 VPS)\n'
    printf '  2. 阿里 DNS + 腾讯 DNSPod (223.5.5.5 / 119.29.29.29，推荐国内 VPS)\n'
    printf '  3. 自定义两个 IPv4 DNS\n'
    printf '  0. 返回\n'
    local c dns1="" dns2=""
    read -r -p "请选择 [0-3]: " c || return 0
    case "$c" in
        1) dns1="1.1.1.1"; dns2="8.8.8.8" ;;
        2) dns1="223.5.5.5"; dns2="119.29.29.29" ;;
        3)
            read -r -p "主 DNS (IPv4): " dns1 || return 0
            read -r -p "备 DNS (IPv4): " dns2 || return 0
            gm_valid_ipv4 "$dns1" && gm_valid_ipv4 "$dns2" || { gm_err "DNS IP 格式不合法。"; return 1; }
            ;;
        0) return 0 ;;
        *) return 1 ;;
    esac

    if gm_svc_action is-active systemd-resolved 2>/dev/null; then
        mkdir -p /etc/systemd/resolved.conf.d
        cat > /etc/systemd/resolved.conf.d/99-gm-dns.conf <<EOF
[Resolve]
DNS=${dns1} ${dns2}
FallbackDNS=1.0.0.1 8.8.4.4
EOF
        gm_svc_action restart systemd-resolved
        gm_ok "已通过 systemd-resolved 配置 DNS: ${dns1}, ${dns2}"
    else
        gm_backup_file /etc/resolv.conf >/dev/null
        cat > /etc/resolv.conf <<EOF
# Managed by GM工作箱
nameserver ${dns1}
nameserver ${dns2}
EOF
        gm_ok "已更新 /etc/resolv.conf: ${dns1}, ${dns2}"
    fi
}

gm_tool_ip_priority() {
    gm_header "系统工具 - 切换 IPv4 / IPv6 优先"
    gm_require_root || return 1
    printf '  1. 设置 IPv4 优先（修改 /etc/gai.conf）\n'
    printf '  2. 恢复系统默认（通常 IPv6 优先）\n'
    printf '  0. 返回\n'
    local c
    read -r -p "请选择 [0-2]: " c || return 0
    case "$c" in
        1)
            [ -f /etc/gai.conf ] && gm_backup_file /etc/gai.conf >/dev/null
            sed -i '/^precedence ::ffff:0:0\/96/d' /etc/gai.conf 2>/dev/null || true
            echo 'precedence ::ffff:0:0/96  100' >> /etc/gai.conf
            gm_ok "已设置为 IPv4 优先。"
            ;;
        2)
            [ -f /etc/gai.conf ] && gm_backup_file /etc/gai.conf >/dev/null
            sed -i '/^precedence ::ffff:0:0\/96/d' /etc/gai.conf 2>/dev/null || true
            gm_ok "已恢复默认地址优先级。"
            ;;
        0) return 0 ;;
    esac
}

gm_tool_apt_mirror() {
    gm_header "系统工具 - 切换软件源（仅正规官方/高校/云大厂镜像）"
    gm_require_root || return 1
    if [ "$GM_OS_ID" != "debian" ] && [ "$GM_OS_ID" != "ubuntu" ]; then
        gm_warn "自动换源目前针对 Debian / Ubuntu 提供，其他发行版建议保持默认官方源。"
        return 0
    fi
    printf '当前系统: %s (代号: %s)\n' "$GM_OS_NAME" "${GM_OS_CODENAME:-未知}"
    gm_hr
    printf '  1. 官方原版源（海外 VPS 推荐）\n'
    printf '  2. 清华大学 TUNA 开源镜像站 (mirrors.tuna.tsinghua.edu.cn)\n'
    printf '  3. 阿里云官方镜像站 (mirrors.aliyun.com)\n'
    printf '  0. 返回\n'
    local c mirror=""
    read -r -p "请选择 [0-3]: " c || return 0
    case "$c" in
        1)
            [ "$GM_OS_ID" = "debian" ] && mirror="deb.debian.org" || mirror="archive.ubuntu.com"
            ;;
        2) mirror="mirrors.tuna.tsinghua.edu.cn" ;;
        3) mirror="mirrors.aliyun.com" ;;
        0) return 0 ;;
        *) return 1 ;;
    esac

    local codename="${GM_OS_CODENAME}"
    [ -z "$codename" ] && { gm_err "无法获取系统代号。"; return 1; }

    # 兼容 Debian 12+/Ubuntu 24.04 DEB822 格式与传统 sources.list
    if [ -f "/etc/apt/sources.list.d/${GM_OS_ID}.sources" ]; then
        gm_backup_file "/etc/apt/sources.list.d/${GM_OS_ID}.sources" >/dev/null
        sed -i -E "s#https?://[^/]+/${GM_OS_ID}#https://${mirror}/${GM_OS_ID}#g" "/etc/apt/sources.list.d/${GM_OS_ID}.sources"
        sed -i -E "s#https?://(deb\.debian\.org|security\.debian\.org|archive\.ubuntu\.com|security\.ubuntu\.com|mirrors\.[^/]+)/#https://${mirror}/#g" "/etc/apt/sources.list.d/${GM_OS_ID}.sources"
    elif [ -f /etc/apt/sources.list ]; then
        gm_backup_file /etc/apt/sources.list >/dev/null
        if [ "$GM_OS_ID" = "debian" ]; then
            cat > /etc/apt/sources.list <<EOF
deb https://${mirror}/debian ${codename} main contrib non-free non-free-firmware
deb https://${mirror}/debian ${codename}-updates main contrib non-free non-free-firmware
deb https://${mirror}/debian-security ${codename}-security main contrib non-free non-free-firmware
EOF
        else
            cat > /etc/apt/sources.list <<EOF
deb https://${mirror}/ubuntu ${codename} main restricted universe multiverse
deb https://${mirror}/ubuntu ${codename}-updates main restricted universe multiverse
deb https://${mirror}/ubuntu ${codename}-backports main restricted universe multiverse
deb https://${mirror}/ubuntu ${codename}-security main restricted universe multiverse
EOF
        fi
    fi

    if gm_pkg_update; then
        gm_ok "软件源已切换为 https://${mirror} 并验证可用！"
    else
        gm_err "apt update 失败，可在备份目录 $GM_BACKUP_DIR 恢复原配置。"
        return 1
    fi
}

# ---------------- SSH 与安全防护 ----------------

gm_tool_change_passwd() {
    gm_header "系统工具 - 修改用户密码"
    gm_require_root || return 1
    local user
    read -r -p "请输入要修改密码的用户名 [默认: root]: " user || return 0
    user="${user:-root}"
    if ! id "$user" >/dev/null 2>&1; then
        gm_err "用户不存在: $user"
        return 1
    fi
    passwd "$user"
}

gm_tool_ssh_port() {
    gm_header "系统工具 - 修改 SSH 端口（带防失联校验）"
    gm_require_root || return 1
    local cur_port
    cur_port=$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}')
    printf '当前生效 SSH 端口: %s\n' "${cur_port:-22}"

    local new_port
    read -r -p "请输入新的 SSH 端口 (建议 10000~60000，直接回车取消): " new_port || return 0
    [ -z "$new_port" ] && return 0
    if ! gm_valid_port "$new_port"; then
        gm_err "端口号不合法: $new_port"
        return 1
    fi

    # 若启用了 UFW，先放行新端口防止锁死
    if gm_has_cmd ufw && ufw status 2>/dev/null | grep -qi 'Status: active'; then
        gm_info "检测到 UFW 防火墙处于开启状态，自动预先放行 ${new_port}/tcp..."
        ufw allow "${new_port}/tcp" >/dev/null
    fi

    local bak
    bak=$(gm_backup_file /etc/ssh/sshd_config)
    mkdir -p /etc/ssh/sshd_config.d
    cat > /etc/ssh/sshd_config.d/99-gm-port.conf <<EOF
# Managed by GM工作箱
Port ${new_port}
EOF
    # 确保主配置含 Include 或直接更新主配置 Port
    if ! grep -Eq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' /etc/ssh/sshd_config; then
        sed -i '/^[#[:space:]]*Port[[:space:]]/d' /etc/ssh/sshd_config
        printf '\nPort %s\n' "$new_port" >> /etc/ssh/sshd_config
    fi

    if gm_sshd_test_and_reload "$bak"; then
        gm_ok "SSH 端口已修改为 ${new_port}。云厂商安全组如有限制请同步放行 TCP ${new_port}！"
    else
        rm -f /etc/ssh/sshd_config.d/99-gm-port.conf
    fi
}

gm_tool_ssh_key() {
    gm_header "系统工具 - SSH 密钥管理与安全加固"
    gm_require_root || return 1
    local ssh_dir="${HOME}/.ssh"
    local auth_file="${ssh_dir}/authorized_keys"
    mkdir -p "$ssh_dir"
    chmod 700 "$ssh_dir"
    touch "$auth_file"
    chmod 600 "$auth_file"

    printf '当前已配置公钥数量: %s\n' "$(grep -cvE '^[[:space:]]*(#|$)' "$auth_file" 2>/dev/null || echo 0)"
    gm_hr
    printf '  1. 粘贴导入 SSH 公钥\n'
    printf '  2. 从 GitHub 用户名导入公钥 (https://github.com/<user>.keys)\n'
    printf '  3. 查看当前 authorized_keys\n'
    printf '  4. 禁用 SSH 密码登录（仅允许密钥登录，防暴破）\n'
    printf '  5. 恢复允许 SSH 密码登录\n'
    printf '  0. 返回\n'
    local c
    read -r -p "请选择 [0-5]: " c || return 0
    case "$c" in
        1)
            local pubkey
            read -r -p "请粘贴完整公钥 (以 ssh-ed25519 / ssh-rsa 等开头): " pubkey || return 0
            if [[ ! "$pubkey" =~ ^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256|sk-ssh-ed25519@openssh\.com)[[:space:]]+ ]]; then
                gm_err "公钥格式无效！"
                return 1
            fi
            gm_backup_file "$auth_file" >/dev/null
            if ! grep -Fxq "$pubkey" "$auth_file"; then
                printf '%s\n' "$pubkey" >> "$auth_file"
                gm_ok "公钥导入成功！"
            else
                gm_info "该公钥已存在，无需重复添加。"
            fi
            ;;
        2)
            local gh_user tmp_keys added=0
            read -r -p "请输入你的 GitHub 用户名: " gh_user || return 0
            if [[ ! "$gh_user" =~ ^[a-zA-Z0-9-]{1,39}$ ]]; then
                gm_err "GitHub 用户名格式不合法。"
                return 1
            fi
            tmp_keys=$(mktemp)
            if ! gm_download "https://github.com/${gh_user}.keys" "$tmp_keys" 15; then
                rm -f "$tmp_keys"
                gm_err "获取 GitHub 公钥失败。"
                return 1
            fi
            gm_backup_file "$auth_file" >/dev/null
            while IFS= read -r line; do
                if [[ "$line" =~ ^(ssh-|ecdsa-|sk-) ]] && ! grep -Fxq "$line" "$auth_file"; then
                    printf '%s\n' "$line" >> "$auth_file"
                    added=$((added + 1))
                fi
            done < "$tmp_keys"
            rm -f "$tmp_keys"
            gm_ok "已从 GitHub (${gh_user}) 新增导入 ${added} 条公钥。"
            ;;
        3)
            cat "$auth_file"
            ;;
        4)
            local key_cnt
            key_cnt=$(grep -cvE '^[[:space:]]*(#|$)' "$auth_file" 2>/dev/null || echo 0)
            if [ "$key_cnt" -eq 0 ]; then
                gm_err "检测到 authorized_keys 为空！为防止锁死服务器，拒绝禁用密码登录。请先导入公钥。"
                return 1
            fi
            local bak
            bak=$(gm_backup_file /etc/ssh/sshd_config)
            mkdir -p /etc/ssh/sshd_config.d
            cat > /etc/ssh/sshd_config.d/99-gm-auth.conf <<'EOF'
# Managed by GM工作箱
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
ChallengeResponseAuthentication no
EOF
            gm_sshd_test_and_reload "$bak"
            ;;
        5)
            local bak
            bak=$(gm_backup_file /etc/ssh/sshd_config)
            rm -f /etc/ssh/sshd_config.d/99-gm-auth.conf
            sed -i -E 's/^[#[:space:]]*PasswordAuthentication[[:space:]]+.*/PasswordAuthentication yes/' /etc/ssh/sshd_config
            gm_sshd_test_and_reload "$bak"
            ;;
        0) return 0 ;;
    esac
}

gm_tool_fail2ban() {
    gm_header "系统工具 - Fail2ban SSH 防暴破管理"
    gm_require_root || return 1
    printf '  1. 安装并启用 Fail2ban（默认保护 SSH）\n'
    printf '  2. 查看 SSH 封禁状态 (fail2ban-client status sshd)\n'
    printf '  3. 解封指定 IP\n'
    printf '  4. 停止并卸载 Fail2ban\n'
    printf '  0. 返回\n'
    local c
    read -r -p "请选择 [0-4]: " c || return 0
    case "$c" in
        1)
            gm_pkg_install fail2ban || return 1
            local ssh_port
            ssh_port=$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}')
            mkdir -p /etc/fail2ban/jail.d
            cat > /etc/fail2ban/jail.d/gm-sshd.local <<EOF
[sshd]
enabled = true
port = ${ssh_port:-22}
backend = systemd
maxretry = 5
findtime = 600
bantime = 3600
EOF
            gm_svc_action enable fail2ban 2>/dev/null || true
            gm_svc_action restart fail2ban
            gm_ok "Fail2ban 已启用（保护端口: ${ssh_port:-22}，10分钟失败5次封禁1小时）。"
            ;;
        2)
            gm_has_cmd fail2ban-client && fail2ban-client status sshd || gm_warn "Fail2ban 未运行或 sshd jail 未启用。"
            ;;
        3)
            local ip
            read -r -p "请输入要解封的 IP: " ip || return 0
            gm_valid_ipv4 "$ip" || { gm_err "IPv4 格式不合法。"; return 1; }
            fail2ban-client set sshd unbanip "$ip"
            ;;
        4)
            gm_svc_action stop fail2ban 2>/dev/null || true
            gm_pkg_remove fail2ban
            rm -f /etc/fail2ban/jail.d/gm-sshd.local
            gm_ok "Fail2ban 已卸载。"
            ;;
        0) return 0 ;;
    esac
}

gm_tool_firewall() {
    gm_header "系统工具 - 防火墙管理（最小权限白名单模式）"
    gm_require_root || return 1

    if ! gm_has_cmd ufw; then
        gm_info "未检测到 UFW，可使用系统官方源安装轻量易用的 UFW 防火墙。"
        if gm_confirm "是否从官方仓库安装 UFW？" "Y"; then
            gm_pkg_install ufw || return 1
        else
            return 0
        fi
    fi

    ufw status numbered 2>/dev/null || true
    gm_hr
    printf '  1. 开启防火墙（默认拒绝入站，自动放行当前 SSH 端口 + 80/443）\n'
    printf '  2. 放行指定端口 (TCP/UDP)\n'
    printf '  3. 删除/关闭指定端口规则\n'
    printf '  4. 封禁指定来源 IP\n'
    printf '  5. 关闭防火墙 (ufw disable)\n'
    printf '  0. 返回\n'
    local c
    read -r -p "请选择 [0-5]: " c || return 0
    case "$c" in
        1)
            local ssh_port
            ssh_port=$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}')
            ssh_port="${ssh_port:-22}"
            ufw default deny incoming
            ufw default allow outgoing
            ufw allow "${ssh_port}/tcp" comment "SSH"
            if gm_confirm "是否同时放行 Web 常用端口 80/tcp 与 443/tcp+udp？" "Y"; then
                ufw allow 80/tcp comment "HTTP"
                ufw allow 443/tcp comment "HTTPS"
                ufw allow 443/udp comment "HTTP3/QUIC"
            fi
            ufw --force enable
            gm_ok "UFW 已开启（已确保放行 SSH 端口 ${ssh_port}/tcp）。"
            ufw status numbered
            ;;
        2)
            local p proto
            read -r -p "请输入要放行的端口号: " p || return 0
            gm_valid_port "$p" || { gm_err "端口不合法。"; return 1; }
            read -r -p "协议 [tcp/udp/both，默认 tcp]: " proto || return 0
            proto="${proto:-tcp}"
            case "$proto" in
                tcp|udp) ufw allow "${p}/${proto}" ;;
                both) ufw allow "$p" ;;
                *) gm_err "无效协议"; return 1 ;;
            esac
            gm_ok "已放行端口 ${p} (${proto})。"
            ;;
        3)
            local p proto
            read -r -p "请输入要关闭的端口号: " p || return 0
            gm_valid_port "$p" || { gm_err "端口不合法。"; return 1; }
            read -r -p "协议 [tcp/udp/both，默认 tcp]: " proto || return 0
            proto="${proto:-tcp}"
            case "$proto" in
                tcp|udp) ufw delete allow "${p}/${proto}" ;;
                both) ufw delete allow "$p" ;;
                *) gm_err "无效协议"; return 1 ;;
            esac
            gm_ok "已移除端口 ${p} (${proto}) 放行规则。"
            ;;
        4)
            local ip
            read -r -p "请输入要封禁的 IPv4 地址: " ip || return 0
            gm_valid_ipv4 "$ip" || { gm_err "IPv4 格式不合法。"; return 1; }
            ufw insert 1 deny from "$ip" to any
            gm_ok "已封禁来源 IP: $ip"
            ;;
        5)
            gm_confirm "确认关闭 UFW 防火墙？" "N" && ufw disable && gm_warn "UFW 已关闭。"
            ;;
        0) return 0 ;;
    esac
}

gm_tool_users_pwgen() {
    gm_header "系统工具 - 用户管理与强密码生成"
    printf '  1. 生成随机强密码（32位 / 16位）\n'
    printf '  2. 查看系统可登录普通用户\n'
    printf '  3. 新建普通用户并赋予 sudo 权限\n'
    printf '  4. 删除普通用户\n'
    printf '  0. 返回\n'
    local c
    read -r -p "请选择 [0-4]: " c || return 0
    case "$c" in
        1)
            printf '16位随机强密码: %s\n' "$(tr -dc 'A-Za-z0-9@#%_+=' </dev/urandom | head -c 16)"
            printf '32位随机强密码: %s\n' "$(tr -dc 'A-Za-z0-9@#%_+=' </dev/urandom | head -c 32)"
            printf 'Hex 32位密钥:   %s\n' "$(openssl rand -hex 16 2>/dev/null || tr -dc 'a-f0-9' </dev/urandom | head -c 32)"
            ;;
        2)
            awk -F: '$3 >= 1000 && $1 != "nobody" {printf "  %-16s UID=%-6s Home=%-22s Shell=%s\n", $1, $3, $6, $7}' /etc/passwd
            ;;
        3)
            gm_require_root || return 1
            local u
            read -r -p "请输入新用户名 (小写字母/数字/_/-): " u || return 0
            gm_valid_username "$u" || { gm_err "用户名格式不合法。"; return 1; }
            useradd -m -s /bin/bash "$u" && passwd "$u"
            if gm_confirm "是否授予 sudo 权限？" "Y"; then
                if getent group sudo >/dev/null 2>&1; then
                    usermod -aG sudo "$u"
                elif getent group wheel >/dev/null 2>&1; then
                    usermod -aG wheel "$u"
                fi
            fi
            gm_ok "用户 $u 创建完成。"
            ;;
        4)
            gm_require_root || return 1
            local u
            read -r -p "请输入要删除的用户名: " u || return 0
            gm_valid_username "$u" || { gm_err "用户名格式不合法。"; return 1; }
            [ "$u" = "root" ] && { gm_err "禁止删除 root 用户。"; return 1; }
            gm_confirm "确定删除用户 $u 及其家目录？" "N" && userdel -r "$u" && gm_ok "用户 $u 已删除。"
            ;;
        0) return 0 ;;
    esac
}

# ---------------- 系统运维与调优 ----------------

gm_tool_cron() {
    gm_header "系统工具 - 定时任务 (Crontab) 管理"
    if ! gm_has_cmd crontab; then
        gm_err "系统未安装 cron/crontab。"
        return 1
    fi
    printf '%b[当前定时任务]%b\n' "$C_CYAN" "$C_RESET"
    crontab -l 2>/dev/null || echo "（当前无定时任务）"
    gm_hr
    printf '  1. 编辑定时任务 (crontab -e)\n'
    printf '  2. 备份当前 crontab 到 %s\n' "$GM_BACKUP_DIR"
    printf '  0. 返回\n'
    local c
    read -r -p "请选择 [0-2]: " c || return 0
    case "$c" in
        1) crontab -e ;;
        2)
            gm_ensure_backup_dir
            local dest="${GM_BACKUP_DIR}/crontab.$(date '+%Y%m%d-%H%M%S').bak"
            crontab -l > "$dest" 2>/dev/null && gm_ok "已备份至 $dest" || gm_warn "当前无任务可备份。"
            ;;
        0) return 0 ;;
    esac
}

gm_tool_hosts() {
    gm_header "系统工具 - 本机 Hosts 管理"
    gm_require_root || return 1
    cat /etc/hosts
    gm_hr
    printf '  1. 添加一条 IP -> 域名 解析记录\n'
    printf '  2. 使用编辑器编辑 /etc/hosts\n'
    printf '  0. 返回\n'
    local c
    read -r -p "请选择 [0-2]: " c || return 0
    case "$c" in
        1)
            local ip dom
            read -r -p "IPv4 地址: " ip || return 0
            read -r -p "域名: " dom || return 0
            gm_valid_ipv4 "$ip" && gm_valid_hostname "$dom" || { gm_err "输入格式不合法。"; return 1; }
            gm_backup_file /etc/hosts >/dev/null
            printf '%s\t%s\n' "$ip" "$dom" >> /etc/hosts
            gm_ok "已写入: $ip -> $dom"
            ;;
        2)
            gm_backup_file /etc/hosts >/dev/null
            local ed="${EDITOR:-nano}"
            gm_has_cmd "$ed" || ed="vi"
            "$ed" /etc/hosts
            ;;
        0) return 0 ;;
    esac
}

gm_tool_kernel_net_tune() {
    gm_header "系统工具 - Linux 内核网络参数优化（本地可控模板）"
    gm_require_root || return 1
    local dst="/etc/sysctl.d/99-gm-network.conf"
    local tpl="$GM_ROOT/templates/sysctl-gm-net.conf"
    if [ -f "$dst" ]; then
        printf '当前状态: %b已应用 GM 内核网络调优 (%s)%b\n' "$C_GREEN" "$dst" "$C_RESET"
    else
        printf '当前状态: %b系统默认参数%b\n' "$C_GRAY" "$C_RESET"
    fi
    gm_hr
    printf '  1. 预览并应用本地网络调优模板\n'
    printf '  2. 一键还原为系统默认内核参数\n'
    printf '  0. 返回\n'
    local c
    read -r -p "请选择 [0-2]: " c || return 0
    case "$c" in
        1)
            cat "$tpl"
            gm_hr
            if gm_confirm "确认写入 $dst 并立即生效？" "Y"; then
                mkdir -p /etc/sysctl.d
                [ -f "$dst" ] && gm_backup_file "$dst" >/dev/null
                cp "$tpl" "$dst"
                modprobe tcp_bbr 2>/dev/null || true
                sysctl -p "$dst"
                gm_ok "内核网络参数调优已生效！"
            fi
            ;;
        2)
            if [ -f "$dst" ]; then
                gm_backup_file "$dst" >/dev/null
                rm -f "$dst"
                sysctl --system >/dev/null 2>&1 || true
                gm_ok "已移除调优配置并重新加载系统默认参数。"
            else
                gm_info "当前未应用 GM 调优模板。"
            fi
            ;;
        0) return 0 ;;
    esac
}

gm_tool_logs_hw() {
    gm_header "系统工具 - 日志、磁盘与网卡状态"
    printf '  1. 查看最近 40 条系统错误日志 (journalctl -p err)\n'
    printf '  2. 查看最近 SSH 登录日志\n'
    printf '  3. 查看磁盘分区与挂载情况 (lsblk + df -h)\n'
    printf '  4. 查看网卡与 IP 信息 (ip -br addr)\n'
    printf '  0. 返回\n'
    local c
    read -r -p "请选择 [0-4]: " c || return 0
    case "$c" in
        1)
            if gm_has_cmd journalctl; then
                journalctl -p err -n 40 --no-pager
            else
                tail -n 40 /var/log/syslog /var/log/messages 2>/dev/null || true
            fi
            ;;
        2)
            if gm_has_cmd journalctl; then
                journalctl -u "$(gm_ssh_service_name)" -n 40 --no-pager
            else
                tail -n 40 /var/log/auth.log /var/log/secure 2>/dev/null || true
            fi
            ;;
        3)
            lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINT 2>/dev/null || true
            gm_hr
            df -hT
            ;;
        4)
            ip -br addr 2>/dev/null || ifconfig 2>/dev/null || true
            ;;
        0) return 0 ;;
    esac
}

gm_tool_new_vps_wizard() {
    gm_header "系统工具 - 新机安全初始化向导（安全版一条龙）"
    gm_require_root || return 1
    cat <<EOF
本向导将按安全最佳实践依次引导完成新机配置（每步可跳过，绝不执行“开放所有端口”）：
  1. 更新系统软件包 + 安装基础常用工具 (curl/wget/vim/nano/htop/git/unzip/tmux)
  2. 设置时区为 Asia/Shanghai
  3. 开启原生 BBR + fq 加速
  4. 应用稳健内核网络参数模板
  5. 可选配置 1G Swap
  6. 可选启用 Fail2ban 保护 SSH
EOF
    gm_hr
    if ! gm_confirm "确认开始执行新机安全初始化？" "Y"; then
        return 0
    fi

    gm_info "[1/6] 更新软件包并安装常用基础工具..."
    gm_pkg_upgrade_all || true
    gm_pkg_install curl wget nano vim git unzip tmux htop 2>/dev/null || true

    gm_info "[2/6] 设置时区为 Asia/Shanghai..."
    if [ -f /usr/share/zoneinfo/Asia/Shanghai ]; then
        if gm_has_cmd timedatectl; then
            timedatectl set-timezone Asia/Shanghai || true
        else
            ln -sf /usr/share/zoneinfo/Asia/Shanghai /etc/localtime
        fi
    fi

    gm_info "[3/6] 开启原生 BBR + fq..."
    gm_bbr_enable_native fq || true

    gm_info "[4/6] 应用稳健内核网络参数..."
    if [ -f "$GM_ROOT/templates/sysctl-gm-net.conf" ]; then
        mkdir -p /etc/sysctl.d
        cp "$GM_ROOT/templates/sysctl-gm-net.conf" /etc/sysctl.d/99-gm-network.conf
        sysctl -p /etc/sysctl.d/99-gm-network.conf >/dev/null 2>&1 || true
    fi

    if gm_confirm "[5/6] 是否创建 1024MB Swap 虚拟内存？（当前若无 Swap 建议开启）" "N"; then
        if ! swapon --show=NAME --noheadings 2>/dev/null | grep -qx '/swapfile'; then
            fallocate -l 1024M /swapfile 2>/dev/null || dd if=/dev/zero of=/swapfile bs=1M count=1024
            chmod 600 /swapfile && mkswap /swapfile >/dev/null && swapon /swapfile
            grep -q '/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
        fi
    fi

    if gm_confirm "[6/6] 是否安装并开启 Fail2ban 防 SSH 暴破？" "Y"; then
        gm_pkg_install fail2ban || true
        local sp
        sp=$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}')
        mkdir -p /etc/fail2ban/jail.d
        cat > /etc/fail2ban/jail.d/gm-sshd.local <<EOF
[sshd]
enabled = true
port = ${sp:-22}
backend = systemd
maxretry = 5
findtime = 600
bantime = 3600
EOF
        gm_svc_action enable fail2ban 2>/dev/null || true
        gm_svc_action restart fail2ban 2>/dev/null || true
    fi

    gm_ok "新机安全初始化完成！建议继续配置 SSH 密钥登录与防火墙白名单。"
}

gm_mod_tools_menu() {
    while true; do
        gm_header "GM工作箱 - 系统工具"
        printf ' %b[常用服务一键安装与管理 ★]%b\n' "$C_YELLOW" "$C_RESET"
        printf '  %b1.%b Nginx 一键安装与管理            %b2.%b 3x-ui 一键安装与管理\n' "$C_GREEN" "$C_RESET" "$C_GREEN" "$C_RESET"
        printf '  %b3.%b Hermes Agent 一键安装与管理\n' "$C_GREEN" "$C_RESET"
        gm_hr
        printf ' %b[基础系统配置]%b\n' "$C_CYAN" "$C_RESET"
        printf '  %b4.%b 设置系统时区                    %b5.%b 修改主机名\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        printf '  %b6.%b 虚拟内存 (Swap) 管理            %b7.%b 优化系统 DNS\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        printf '  %b8.%b 切换 IPv4/IPv6 优先             %b9.%b 切换正规软件源 (官方/清华/阿里)\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        gm_hr
        printf ' %b[SSH 与安全防护]%b\n' "$C_CYAN" "$C_RESET"
        printf ' %b10.%b 修改用户密码                   %b11.%b 修改 SSH 端口 (防失联校验)\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        printf ' %b12.%b SSH 密钥登录与安全加固         %b13.%b Fail2ban SSH 防暴破\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        printf ' %b14.%b 防火墙管理 (最小权限白名单)    %b15.%b 用户管理与强密码生成\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        gm_hr
        printf ' %b[系统运维与调优]%b\n' "$C_CYAN" "$C_RESET"
        printf ' %b16.%b 查看端口占用状态               %b17.%b 定时任务 (Crontab) 管理\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        printf ' %b18.%b 本机 Hosts 管理                %b19.%b 内核网络参数优化 (可还原)\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        printf ' %b20.%b 日志 / 磁盘 / 网卡查看         %b21.%b 新机安全初始化向导 ★\n' "$C_CYAN" "$C_RESET" "$C_YELLOW" "$C_RESET"
        printf ' %b22.%b 查看配置自动备份记录           %b99.%b 重启服务器\n' "$C_CYAN" "$C_RESET" "$C_RED" "$C_RESET"
        gm_hr
        printf '  %b0.%b 返回主菜单\n' "$C_GRAY" "$C_RESET"
        gm_hr

        local c
        read -r -p "请输入选项 [0-22/99]: " c || return 0
        case "$c" in
            1) gm_svc_nginx_menu ;;
            2) gm_svc_3xui_menu ;;
            3) gm_svc_hermes_menu ;;
            4) gm_tool_timezone; gm_pause ;;
            5) gm_tool_hostname; gm_pause ;;
            6) gm_tool_swap; gm_pause ;;
            7) gm_tool_dns; gm_pause ;;
            8) gm_tool_ip_priority; gm_pause ;;
            9) gm_tool_apt_mirror; gm_pause ;;
            10) gm_tool_change_passwd; gm_pause ;;
            11) gm_tool_ssh_port; gm_pause ;;
            12) gm_tool_ssh_key; gm_pause ;;
            13) gm_tool_fail2ban; gm_pause ;;
            14) gm_tool_firewall; gm_pause ;;
            15) gm_tool_users_pwgen; gm_pause ;;
            16) gm_bench_local_ports; gm_pause ;;
            17) gm_tool_cron; gm_pause ;;
            18) gm_tool_hosts; gm_pause ;;
            19) gm_tool_kernel_net_tune; gm_pause ;;
            20) gm_tool_logs_hw; gm_pause ;;
            21) gm_tool_new_vps_wizard; gm_pause ;;
            22) gm_list_backups; gm_pause ;;
            99)
                if gm_require_root && gm_confirm "确定立即重启服务器吗？" "N"; then
                    reboot
                fi
                ;;
            0) return 0 ;;
            *) gm_warn "无效选项"; sleep 1 ;;
        esac
    done
}
