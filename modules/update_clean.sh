#!/usr/bin/env bash
# GM工作箱 - 模块 2 & 3: 系统更新与系统清理（100% 原生包管理器）

gm_mod_sys_update() {
    gm_header "GM工作箱 - 系统更新"
    gm_require_root || return 1

    gm_info "检测到系统: $GM_OS_NAME (包管理器: $GM_PKG_MGR)"
    if ! gm_confirm "确认刷新软件源并更新所有可升级软件包？" "Y"; then
        gm_info "已取消系统更新。"
        return 0
    fi

    if gm_pkg_upgrade_all; then
        gm_ok "系统软件包更新完成！"
        if [ -f /var/run/reboot-required ]; then
            gm_warn "检测到内核或核心库已更新（/var/run/reboot-required 存在），建议择机重启服务器。"
        fi
    else
        gm_err "系统更新过程中发生错误，请检查上方输出。"
        return 1
    fi
}

gm_mod_sys_clean() {
    gm_header "GM工作箱 - 系统清理"
    gm_require_root || return 1

    local before_kb after_kb freed_mb
    before_kb=$(df -k / | awk 'NR==2{print $4}')
    gm_info "清理前根分区可用空间: $(df -h / | awk 'NR==2{print $4}')"
    gm_hr

    if ! gm_confirm "将清理包管理器缓存、无用依赖、超期系统日志(>7天/100M)及过期临时文件，确认执行？" "Y"; then
        gm_info "已取消清理。"
        return 0
    fi

    gm_info "1/3 正在清理软件包缓存与孤立依赖..."
    gm_pkg_clean || true

    gm_info "2/3 正在清理过大的系统日志..."
    if gm_has_cmd journalctl; then
        journalctl --vacuum-time=7d --vacuum-size=100M 2>/dev/null || true
    fi
    find /var/log -type f -name '*.gz' -mtime +14 -delete 2>/dev/null || true
    find /var/log -type f -name '*.old' -mtime +14 -delete 2>/dev/null || true

    gm_info "3/3 正在清理 /tmp 中超过 7 天的临时文件..."
    find /tmp -mindepth 1 -maxdepth 2 -mtime +7 -not -name '.*' -delete 2>/dev/null || true

    after_kb=$(df -k / | awk 'NR==2{print $4}')
    freed_mb=$(awk -v a="$after_kb" -v b="$before_kb" 'BEGIN { d=(a-b)/1024; if(d<0) d=0; printf "%.1f", d }')
    gm_hr
    gm_ok "系统清理完成！释放空间约 ${freed_mb} MiB，当前可用: $(df -h / | awk 'NR==2{print $4}')"
}
