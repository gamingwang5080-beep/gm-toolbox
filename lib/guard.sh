#!/usr/bin/env bash
# GM工作箱 - 关键配置自动备份与防失联守卫

gm_ensure_backup_dir() {
    mkdir -p "$GM_BACKUP_DIR"
    chmod 700 "$GM_BACKUP_DIR"
}

# 备份单个配置文件，通过 stdout 返回备份文件路径
gm_backup_file() {
    local src="$1"
    [ -e "$src" ] || return 0
    gm_ensure_backup_dir
    local safe_name ts dest
    safe_name=$(printf '%s' "$src" | sed 's#^/##; s#/#__#g')
    ts=$(date '+%Y%m%d-%H%M%S')
    dest="${GM_BACKUP_DIR}/${safe_name}.${ts}.bak"
    cp -a -- "$src" "$dest"
    printf '%s\n' "$dest"
}

gm_restore_file() {
    local backup="$1"
    local dest="$2"
    if [ -n "$backup" ] && [ -f "$backup" ]; then
        cp -a -- "$backup" "$dest"
        gm_warn "已从备份恢复配置: $dest <- $backup"
        return 0
    fi
    return 1
}

# SSH 配置修改前强制语法检查，防止配置错误导致失联
gm_sshd_test_and_reload() {
    local backup="${1:-}"
    local ssh_svc
    ssh_svc=$(gm_ssh_service_name)

    if ! gm_has_cmd sshd; then
        gm_err "未找到 sshd 命令，无法校验 SSH 配置。"
        return 1
    fi

    if ! sshd -t; then
        gm_err "sshd -t 配置语法校验失败！拒绝重载 SSH 服务。"
        if [ -n "$backup" ]; then
            gm_restore_file "$backup" /etc/ssh/sshd_config
        fi
        return 1
    fi

    if gm_svc_action reload "$ssh_svc" 2>/dev/null || gm_svc_action restart "$ssh_svc"; then
        gm_ok "SSH 配置语法校验通过并已生效（服务: $ssh_svc）。"
        gm_warn "请勿关闭当前 SSH 窗口！建议新开一个终端确认登录正常后再退出。"
        return 0
    else
        gm_err "SSH 服务重载失败！"
        if [ -n "$backup" ]; then
            gm_restore_file "$backup" /etc/ssh/sshd_config
            gm_svc_action restart "$ssh_svc" 2>/dev/null || true
        fi
        return 1
    fi
}

gm_list_backups() {
    gm_header "GM工作箱 - 配置自动备份记录"
    if [ ! -d "$GM_BACKUP_DIR" ] || [ -z "$(ls -A "$GM_BACKUP_DIR" 2>/dev/null)" ]; then
        gm_info "暂无备份记录（目录: $GM_BACKUP_DIR）。"
        return 0
    fi
    ls -lh --time-style=long-iso "$GM_BACKUP_DIR" | tail -n 30
}
