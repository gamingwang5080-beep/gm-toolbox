#!/usr/bin/env bash
# GM工作箱 - 服务模块: Nginx 官方源一键安装与管理

gm_nginx_installed() {
    gm_has_cmd nginx
}

gm_nginx_status_line() {
    if ! gm_nginx_installed; then
        printf '%b未安装%b' "$C_GRAY" "$C_RESET"
        return 0
    fi
    local ver
    ver=$(nginx -v 2>&1 | awk -F/ '{print $2}')
    if gm_svc_action is-active nginx; then
        printf '%b运行中%b (v%s)' "$C_GREEN" "$C_RESET" "${ver:-unknown}"
    else
        printf '%b已停止%b (v%s)' "$C_YELLOW" "$C_RESET" "${ver:-unknown}"
    fi
}

gm_nginx_install_official_repo() {
    # Debian / Ubuntu 使用 nginx.org 官方签名稳定源
    gm_pkg_install curl gnupg2 ca-certificates lsb-release || return 1

    local key_tmp os_codename
    key_tmp=$(mktemp)
    if ! gm_download "https://nginx.org/keys/nginx_signing.key" "$key_tmp" 30; then
        rm -f "$key_tmp"
        gm_err "下载 nginx.org 官方签名密钥失败。"
        return 1
    fi
    mkdir -p /usr/share/keyrings
    gpg --dearmor --yes -o /usr/share/keyrings/nginx-archive-keyring.gpg "$key_tmp"
    rm -f "$key_tmp"

    os_codename="${GM_OS_CODENAME:-$(lsb_release -cs 2>/dev/null || true)}"
    if [ -z "$os_codename" ]; then
        gm_err "无法识别发行版代号，请改用发行版官方仓库安装。"
        return 1
    fi

    printf 'deb [signed-by=/usr/share/keyrings/nginx-archive-keyring.gpg] https://nginx.org/packages/%s %s nginx\n' \
        "$GM_OS_ID" "$os_codename" > /etc/apt/sources.list.d/nginx.list

    cat > /etc/apt/preferences.d/99nginx <<'EOF'
Package: *
Pin: origin nginx.org
Pin: release o=nginx
Pin-Priority: 900
EOF

    DEBIAN_FRONTEND=noninteractive apt-get update -y && DEBIAN_FRONTEND=noninteractive apt-get install -y nginx
}

gm_nginx_install() {
    gm_require_root || return 1
    if gm_nginx_installed; then
        gm_info "Nginx 已安装: $(nginx -v 2>&1)"
        return 0
    fi

    printf '请选择安装来源:\n'
    printf '  1. 系统发行版官方仓库（推荐，最稳健，兼容全系统）\n'
    if [ "$GM_OS_ID" = "debian" ] || [ "$GM_OS_ID" = "ubuntu" ]; then
        printf '  2. nginx.org 官方签名稳定源（最新版本，仅 Debian/Ubuntu）\n'
    fi
    local mode
    read -r -p "请选择 [1]: " mode || return 0
    mode="${mode:-1}"

    case "$mode" in
        1)
            gm_pkg_install nginx || return 1
            ;;
        2)
            if [ "$GM_OS_ID" != "debian" ] && [ "$GM_OS_ID" != "ubuntu" ]; then
                gm_warn "非 Debian/Ubuntu 系统，自动改用发行版官方仓库。"
                gm_pkg_install nginx || return 1
            else
                gm_nginx_install_official_repo || return 1
            fi
            ;;
        *)
            gm_warn "已取消安装。"
            return 0
            ;;
    esac

    gm_svc_action enable nginx 2>/dev/null || true
    gm_svc_action start nginx 2>/dev/null || true
    gm_ok "Nginx 安装并启动完成！版本: $(nginx -v 2>&1)"
}

gm_nginx_add_proxy() {
    gm_require_root || return 1
    if ! gm_nginx_installed; then
        gm_err "请先安装 Nginx。"
        return 1
    fi

    local domain port conf_dir conf_file
    read -r -p "请输入站点域名 (例如 panel.example.com): " domain || return 0
    if ! gm_valid_hostname "$domain"; then
        gm_err "域名格式不合法: $domain"
        return 1
    fi

    read -r -p "请输入后端本机监听端口 (例如 8080): " port || return 0
    if ! gm_valid_port "$port"; then
        gm_err "端口号不合法: $port"
        return 1
    fi

    conf_dir="/etc/nginx/conf.d"
    mkdir -p "$conf_dir"
    conf_file="${conf_dir}/${domain}.conf"
    if [ -f "$conf_file" ]; then
        gm_warn "配置已存在: $conf_file"
        gm_confirm "是否备份并覆盖？" "N" || return 0
        gm_backup_file "$conf_file" >/dev/null
    fi

    cat > "$conf_file" <<EOF
# Managed by GM工作箱
server {
    listen 80;
    listen [::]:80;
    server_name ${domain};

    location / {
        proxy_pass http://127.0.0.1:${port};
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_read_timeout 300s;
    }
}
EOF

    if nginx -t; then
        gm_svc_action reload nginx || gm_svc_action restart nginx
        gm_ok "反向代理站点已生效: http://${domain} -> 127.0.0.1:${port}"
        gm_info "如需开启 HTTPS，请使用本菜单的 [申请 SSL 证书] 功能。"
    else
        gm_err "nginx -t 校验失败，正在移除无效配置..."
        rm -f "$conf_file"
        return 1
    fi
}

gm_nginx_ssl_certbot() {
    gm_require_root || return 1
    if ! gm_nginx_installed; then
        gm_err "请先安装 Nginx。"
        return 1
    fi

    local domain email
    read -r -p "请输入要申请 HTTPS 证书的域名（需已解析到本机）: " domain || return 0
    if ! gm_valid_hostname "$domain"; then
        gm_err "域名格式不合法。"
        return 1
    fi
    read -r -p "请输入用于 Let's Encrypt 通知的邮箱: " email || return 0
    [ -z "$email" ] && { gm_err "邮箱不能为空。"; return 1; }

    if ! gm_has_cmd certbot; then
        gm_info "正在从官方包源安装 certbot 与 nginx 插件..."
        case "$GM_PKG_MGR" in
            apt) gm_pkg_install certbot python3-certbot-nginx || return 1 ;;
            dnf|yum) gm_pkg_install certbot python3-certbot-nginx || return 1 ;;
            apk) gm_pkg_install certbot certbot-nginx || return 1 ;;
            *) gm_err "请手动安装 certbot 后重试。"; return 1 ;;
        esac
    fi

    certbot --nginx -d "$domain" --non-interactive --agree-tos -m "$email" --redirect
}

gm_nginx_uninstall() {
    gm_require_root || return 1
    if ! gm_nginx_installed; then
        gm_info "Nginx 尚未安装。"
        return 0
    fi
    if ! gm_confirm "确定卸载 Nginx 软件包？（/etc/nginx 配置将保留备份）" "N"; then
        return 0
    fi
    gm_svc_action stop nginx 2>/dev/null || true
    gm_svc_action disable nginx 2>/dev/null || true
    [ -d /etc/nginx ] && gm_backup_file /etc/nginx >/dev/null 2>&1 || true
    gm_pkg_remove nginx || return 1
    rm -f /etc/apt/sources.list.d/nginx.list /etc/apt/preferences.d/99nginx 2>/dev/null || true
    gm_ok "Nginx 已卸载。"
}

gm_svc_nginx_menu() {
    while true; do
        gm_header "GM工作箱 - Nginx 一键安装与管理"
        printf ' %b当前状态:%b %b\n' "$C_CYAN" "$C_RESET" "$(gm_nginx_status_line)"
        gm_hr
        printf '  %b1.%b 一键安装 Nginx（官方源）\n' "$C_GREEN" "$C_RESET"
        printf '  %b2.%b 启动 Nginx\n' "$C_CYAN" "$C_RESET"
        printf '  %b3.%b 停止 Nginx\n' "$C_YELLOW" "$C_RESET"
        printf '  %b4.%b 平滑重载配置（先执行 nginx -t）\n' "$C_CYAN" "$C_RESET"
        printf '  %b5.%b 检查配置语法与运行状态\n' "$C_CYAN" "$C_RESET"
        printf '  %b6.%b 快速添加反向代理站点\n' "$C_GREEN" "$C_RESET"
        printf '  %b7.%b 申请 Let'\''s Encrypt HTTPS 证书 (Certbot)\n' "$C_GREEN" "$C_RESET"
        printf '  %b8.%b 查看已配置站点与最近错误日志\n' "$C_CYAN" "$C_RESET"
        printf '  %b9.%b 卸载 Nginx\n' "$C_RED" "$C_RESET"
        gm_hr
        printf '  %b0.%b 返回系统工具\n' "$C_GRAY" "$C_RESET"
        gm_hr

        local c
        read -r -p "请输入选项 [0-9]: " c || return 0
        case "$c" in
            1) gm_nginx_install; gm_pause ;;
            2) gm_require_root && gm_svc_action start nginx && gm_ok "Nginx 已启动"; gm_pause ;;
            3) gm_require_root && gm_svc_action stop nginx && gm_ok "Nginx 已停止"; gm_pause ;;
            4)
                if gm_require_root && gm_nginx_installed; then
                    nginx -t && gm_svc_action reload nginx && gm_ok "Nginx 配置重载成功"
                fi
                gm_pause
                ;;
            5)
                if gm_nginx_installed; then
                    nginx -t || true
                    gm_hr
                    gm_svc_action status nginx || true
                else
                    gm_warn "Nginx 未安装。"
                fi
                gm_pause
                ;;
            6) gm_nginx_add_proxy; gm_pause ;;
            7) gm_nginx_ssl_certbot; gm_pause ;;
            8)
                printf '%b[站点配置文件 /etc/nginx/conf.d]%b\n' "$C_CYAN" "$C_RESET"
                ls -la /etc/nginx/conf.d 2>/dev/null || echo "无"
                gm_hr
                printf '%b[最近 25 行错误日志]%b\n' "$C_CYAN" "$C_RESET"
                tail -n 25 /var/log/nginx/error.log 2>/dev/null || echo "暂无日志文件"
                gm_pause
                ;;
            9) gm_nginx_uninstall; gm_pause ;;
            0) return 0 ;;
            *) gm_warn "无效选项"; sleep 1 ;;
        esac
    done
}
