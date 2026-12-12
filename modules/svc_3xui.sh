#!/usr/bin/env bash
# GM工作箱 - 服务模块: 3x-ui 官方源一键安装与管理 (MHSanaei/3x-ui)

GM_3XUI_OFFICIAL_INSTALL="https://raw.githubusercontent.com/MHSanaei/3x-ui/master/install.sh"

gm_3xui_installed() {
    gm_has_cmd x-ui || [ -x /usr/local/x-ui/x-ui ]
}

gm_3xui_status_line() {
    if ! gm_3xui_installed; then
        printf '%b未安装%b' "$C_GRAY" "$C_RESET"
        return 0
    fi
    if gm_svc_action is-active x-ui; then
        printf '%b运行中%b' "$C_GREEN" "$C_RESET"
    else
        printf '%b已停止%b' "$C_YELLOW" "$C_RESET"
    fi
}

gm_3xui_install_official() {
    gm_require_root || return 1
    gm_info "安装来源（官方仓库）: $GM_3XUI_OFFICIAL_INSTALL"
    printf '  %by%b = 确认从官方仓库下载并安装/升级\n' "$C_GREEN" "$C_RESET"
    printf '  %bv%b = 先下载并预览官方安装脚本后再决定\n' "$C_CYAN" "$C_RESET"
    printf '  %bn%b = 取消\n' "$C_GRAY" "$C_RESET"

    local act
    read -r -p "请选择 [Y/v/n]: " act || return 0
    act="${act:-y}"

    case "$act" in
        y|Y|v|V)
            local tmp
            tmp=$(mktemp /tmp/gm-3xui-install.XXXXXX.sh) || return 1
            gm_info "正在通过强制 HTTPS 下载官方安装脚本..."
            if ! gm_download "$GM_3XUI_OFFICIAL_INSTALL" "$tmp" 60; then
                rm -f "$tmp"
                gm_err "下载失败，请检查与 GitHub 的网络连接。"
                return 1
            fi
            if [[ "$act" == "v" || "$act" == "V" ]]; then
                if gm_has_cmd less; then less "$tmp"; else head -n 100 "$tmp"; fi
                if ! gm_confirm "预览完毕，确认执行 3x-ui 官方安装脚本？" "N"; then
                    rm -f "$tmp"
                    return 0
                fi
            fi
            bash "$tmp"
            local rc=$?
            rm -f "$tmp"
            if [ "$rc" -eq 0 ]; then
                gm_ok "3x-ui 官方脚本执行完成！建议进一步使用选项 [5] 绑定 127.0.0.1 配合 Nginx 反代提高隐蔽性。"
            fi
            return "$rc"
            ;;
        *)
            gm_info "已取消。"
            return 0
            ;;
    esac
}

gm_3xui_bind_localhost() {
    gm_require_root || return 1
    if ! gm_3xui_installed; then
        gm_err "请先安装 3x-ui。"
        return 1
    fi
    gm_info "此操作将把 3x-ui 面板监听地址设为 127.0.0.1（仅本机可访问），防止公网直接扫描到面板端口。"
    gm_warn "启用后请通过 Nginx 反向代理或 SSH 隧道访问面板。"
    if ! gm_confirm "确认将 3x-ui 监听地址锁定到 127.0.0.1？" "Y"; then
        return 0
    fi
    if /usr/local/x-ui/x-ui setting -listen 127.0.0.1; then
        gm_svc_action restart x-ui || true
        gm_ok "3x-ui 已锁定监听 127.0.0.1 并完成重启。"
        /usr/local/x-ui/x-ui setting -show 2>/dev/null || true
    else
        gm_err "设置失败，请打开官方菜单 (选项 2) 手动调整。"
        return 1
    fi
}

gm_3xui_uninstall() {
    gm_require_root || return 1
    if ! gm_3xui_installed; then
        gm_info "3x-ui 尚未安装。"
        return 0
    fi
    gm_warn "即将卸载 3x-ui 服务与程序文件（/etc/x-ui 数据库可按提示决定）。"
    if ! gm_confirm "确定卸载 3x-ui？" "N"; then
        return 0
    fi
    gm_svc_action stop x-ui 2>/dev/null || true
    gm_svc_action disable x-ui 2>/dev/null || true
    rm -f /etc/systemd/system/x-ui.service /usr/bin/x-ui /usr/local/bin/x-ui
    rm -rf /usr/local/x-ui
    [ "$GM_INIT_SYS" = "systemd" ] && systemctl daemon-reload 2>/dev/null || true
    if gm_confirm "是否同时删除配置与数据库目录 /etc/x-ui？" "N"; then
        rm -rf /etc/x-ui
    fi
    gm_ok "3x-ui 卸载完成。"
}

gm_svc_3xui_menu() {
    while true; do
        gm_header "GM工作箱 - 3x-ui 一键安装与管理 (官方源)"
        printf ' %b当前状态:%b %b\n' "$C_CYAN" "$C_RESET" "$(gm_3xui_status_line)"
        printf ' %b官方仓库:%b https://github.com/MHSanaei/3x-ui\n' "$C_GRAY" "$C_RESET"
        gm_hr
        printf '  %b1.%b 一键安装 / 升级 3x-ui（官方源）\n' "$C_GREEN" "$C_RESET"
        printf '  %b2.%b 进入 3x-ui 原生管理菜单 (x-ui)\n' "$C_CYAN" "$C_RESET"
        printf '  %b3.%b 启动 / 重启 3x-ui\n' "$C_CYAN" "$C_RESET"
        printf '  %b4.%b 停止 3x-ui\n' "$C_YELLOW" "$C_RESET"
        printf '  %b5.%b 安全加固：锁定面板仅监听 127.0.0.1\n' "$C_GREEN" "$C_RESET"
        printf '  %b6.%b 查看面板当前配置与服务状态\n' "$C_CYAN" "$C_RESET"
        printf '  %b7.%b 卸载 3x-ui\n' "$C_RED" "$C_RESET"
        gm_hr
        printf '  %b0.%b 返回系统工具\n' "$C_GRAY" "$C_RESET"
        gm_hr

        local c
        read -r -p "请输入选项 [0-7]: " c || return 0
        case "$c" in
            1) gm_3xui_install_official; gm_pause ;;
            2)
                if gm_3xui_installed; then
                    x-ui
                else
                    gm_warn "请先安装 3x-ui。"
                    gm_pause
                fi
                ;;
            3) gm_require_root && gm_svc_action restart x-ui && gm_ok "3x-ui 已启动/重启"; gm_pause ;;
            4) gm_require_root && gm_svc_action stop x-ui && gm_ok "3x-ui 已停止"; gm_pause ;;
            5) gm_3xui_bind_localhost; gm_pause ;;
            6)
                if gm_3xui_installed; then
                    /usr/local/x-ui/x-ui setting -show 2>/dev/null || true
                    gm_hr
                    gm_svc_action status x-ui || true
                else
                    gm_warn "3x-ui 未安装。"
                fi
                gm_pause
                ;;
            7) gm_3xui_uninstall; gm_pause ;;
            0) return 0 ;;
            *) gm_warn "无效选项"; sleep 1 ;;
        esac
    done
}
