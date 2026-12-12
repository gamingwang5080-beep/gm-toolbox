#!/usr/bin/env bash
# GM工作箱 - 服务模块: Hermes Agent 官方源一键安装与管理 (NousResearch/hermes-agent)

GM_HERMES_OFFICIAL_INSTALL="https://raw.githubusercontent.com/NousResearch/hermes-agent/main/scripts/install.sh"

gm_hermes_refresh_path() {
    hash -r 2>/dev/null || true
    gm_has_cmd hermes && return 0
    local hermes_home="${HERMES_HOME:-$HOME/.hermes}"
    local install_dir="${HERMES_INSTALL_DIR:-$hermes_home/hermes-agent}"
    local d
    for d in "$HOME/.local/bin" "$install_dir/.hermes/bin" \
             "$install_dir/venv/bin" "$install_dir/.venv/bin" \
             /usr/local/bin /usr/bin; do
        if [ -x "$d/hermes" ]; then
            export PATH="$d:$PATH"
            return 0
        fi
    done
    return 1
}

gm_hermes_installed() {
    gm_hermes_refresh_path
}

gm_hermes_version() {
    gm_hermes_installed || return 0
    hermes --version 2>/dev/null | head -n 1 | grep -Eo '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n 1 || true
}

gm_hermes_status_line() {
    if ! gm_hermes_installed; then
        printf '%b未安装%b' "$C_GRAY" "$C_RESET"
        return 0
    fi
    local ver
    ver=$(gm_hermes_version)
    if hermes gateway status 2>/dev/null | grep -qiE 'running|active'; then
        printf '%bGateway 运行中%b (v%s)' "$C_GREEN" "$C_RESET" "${ver:-installed}"
    else
        printf '%b已安装 / Gateway 未运行%b (v%s)' "$C_YELLOW" "$C_RESET" "${ver:-installed}"
    fi
}

gm_hermes_install() {
    gm_info "安装来源（官方仓库）: $GM_HERMES_OFFICIAL_INSTALL"
    printf '  %by%b = 确认从 NousResearch 官方仓库下载安装\n' "$C_GREEN" "$C_RESET"
    printf '  %bv%b = 先下载并预览官方安装脚本后再决定\n' "$C_CYAN" "$C_RESET"
    printf '  %bn%b = 取消\n' "$C_GRAY" "$C_RESET"

    local act
    read -r -p "请选择 [Y/v/n]: " act || return 0
    act="${act:-y}"

    case "$act" in
        y|Y|v|V)
            local tmp
            tmp=$(mktemp /tmp/gm-hermes-install.XXXXXX.sh) || return 1
            gm_info "正在通过强制 HTTPS 下载官方安装脚本..."
            if ! gm_download "$GM_HERMES_OFFICIAL_INSTALL" "$tmp" 60; then
                rm -f "$tmp"
                gm_err "下载失败，请检查网络连接。"
                return 1
            fi
            if [[ "$act" == "v" || "$act" == "V" ]]; then
                if gm_has_cmd less; then less "$tmp"; else head -n 100 "$tmp"; fi
                if ! gm_confirm "预览完毕，确认执行 Hermes 官方安装脚本？" "N"; then
                    rm -f "$tmp"
                    return 0
                fi
            fi
            bash "$tmp"
            local rc=$?
            rm -f "$tmp"
            if [ "$rc" -eq 0 ]; then
                gm_hermes_refresh_path || true
                if gm_hermes_installed; then
                    gm_info "正在安装并启动 Hermes Gateway 服务..."
                    hermes gateway install 2>/dev/null || true
                    hermes gateway start 2>/dev/null || true
                fi
                gm_ok "Hermes Agent 安装完成！"
            fi
            return "$rc"
            ;;
        *)
            gm_info "已取消。"
            return 0
            ;;
    esac
}

gm_hermes_edit_config() {
    local cfg="${HERMES_HOME:-$HOME/.hermes}/config.yaml"
    if [ ! -f "$cfg" ]; then
        gm_warn "未找到配置文件: $cfg（请先运行初始化向导 hermes setup）。"
        return 1
    fi
    gm_backup_file "$cfg" >/dev/null
    local editor="${EDITOR:-nano}"
    gm_has_cmd "$editor" || editor="vi"
    "$editor" "$cfg"
    gm_ok "配置编辑结束（原文件已自动备份至 $GM_BACKUP_DIR）。"
}

gm_hermes_uninstall() {
    if ! gm_hermes_installed; then
        gm_info "未检测到已安装的 Hermes Agent。"
        return 0
    fi
    if ! gm_confirm "确定停止并卸载 Hermes Agent？" "N"; then
        return 0
    fi
    hermes gateway stop 2>/dev/null || true
    hermes gateway uninstall 2>/dev/null || true
    if hermes uninstall 2>/dev/null; then
        gm_ok "已通过官方命令卸载 Hermes Agent。"
    else
        rm -f "$HOME/.local/bin/hermes" 2>/dev/null || true
        if gm_confirm "是否同时清理 $HOME/.hermes 目录（含配置与虚拟环境）？" "N"; then
            rm -rf "$HOME/.hermes"
        fi
        gm_ok "Hermes Agent 清理完成。"
    fi
}

gm_svc_hermes_menu() {
    while true; do
        gm_header "GM工作箱 - Hermes Agent 一键安装与管理"
        printf ' %b当前状态:%b %b\n' "$C_CYAN" "$C_RESET" "$(gm_hermes_status_line)"
        printf ' %b官方仓库:%b https://github.com/NousResearch/hermes-agent\n' "$C_GRAY" "$C_RESET"
        gm_hr
        printf '  %b1.%b 一键安装 Hermes Agent（官方源）\n' "$C_GREEN" "$C_RESET"
        printf '  %b2.%b 启动 Gateway 后台服务\n' "$C_GREEN" "$C_RESET"
        printf '  %b3.%b 停止 Gateway 后台服务\n' "$C_YELLOW" "$C_RESET"
        printf '  %b4.%b 查看 Gateway 运行状态\n' "$C_CYAN" "$C_RESET"
        printf '  %b5.%b 运行初始化配置向导 (hermes setup)\n' "$C_CYAN" "$C_RESET"
        printf '  %b6.%b 编辑配置文件 (~/.hermes/config.yaml)\n' "$C_CYAN" "$C_RESET"
        printf '  %b7.%b 进入终端交互对话 UI (hermes)\n' "$C_GREEN" "$C_RESET"
        printf '  %b8.%b 更新 Hermes Agent\n' "$C_YELLOW" "$C_RESET"
        printf '  %b9.%b 卸载 Hermes Agent\n' "$C_RED" "$C_RESET"
        gm_hr
        printf '  %b0.%b 返回系统工具\n' "$C_GRAY" "$C_RESET"
        gm_hr

        local c
        read -r -p "请输入选项 [0-9]: " c || return 0
        case "$c" in
            1) gm_hermes_install; gm_pause ;;
            2) gm_hermes_installed && hermes gateway start || gm_warn "请先安装 Hermes。"; gm_pause ;;
            3) gm_hermes_installed && hermes gateway stop || gm_warn "请先安装 Hermes。"; gm_pause ;;
            4) gm_hermes_installed && hermes gateway status || gm_warn "请先安装 Hermes。"; gm_pause ;;
            5) gm_hermes_installed && hermes setup || gm_warn "请先安装 Hermes。"; gm_pause ;;
            6) gm_hermes_edit_config; gm_pause ;;
            7) gm_hermes_installed && hermes || { gm_warn "请先安装 Hermes。"; gm_pause; } ;;
            8) gm_hermes_installed && hermes update || gm_warn "请先安装 Hermes。"; gm_pause ;;
            9) gm_hermes_uninstall; gm_pause ;;
            0) return 0 ;;
            *) gm_warn "无效选项"; sleep 1 ;;
        esac
    done
}
