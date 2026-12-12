#!/usr/bin/env bash
# GM工作箱 - 模块 5: 测试脚本合集（本地零外链诊断 + 精选开源测评透明执行）

gm_bench_local_ports() {
    gm_header "本地诊断 - 监听端口与进程"
    if gm_has_cmd ss; then
        ss -tulnp
    elif gm_has_cmd netstat; then
        netstat -tulnp
    else
        gm_err "未找到 ss 或 netstat 工具。"
    fi
}

gm_bench_local_disk() {
    gm_header "本地诊断 - 磁盘顺序读写快速测速"
    local tmpfile
    tmpfile=$(mktemp /tmp/gm-disk-bench.XXXXXX) || return 1
    gm_info "正在写入 512 MiB 测试文件（conv=fdatasync）..."
    dd if=/dev/zero of="$tmpfile" bs=1M count=512 conv=fdatasync 2>&1 | tail -n 3
    gm_info "正在读取测试文件..."
    dd if="$tmpfile" of=/dev/null bs=1M count=512 2>&1 | tail -n 3
    rm -f "$tmpfile"
    gm_ok "测速完成并已清理临时文件。"
}

gm_bench_local_cpu() {
    gm_header "本地诊断 - CPU AES/SHA256 基准"
    if ! gm_has_cmd openssl; then
        gm_err "未安装 openssl。"
        return 1
    fi
    gm_info "正在测试单线程 SHA256 与 AES-256-GCM 吞吐（约 6 秒）..."
    openssl speed -seconds 3 -evp sha256 aes-256-gcm 2>&1 | tail -n 10
}

gm_bench_local_net() {
    gm_header "本地诊断 - 常用节点连通性与延迟测试"
    local targets=("1.1.1.1" "8.8.8.8" "github.com" "223.5.5.5")
    local t
    for t in "${targets[@]}"; do
        printf '%b>>> Ping %s (3次)%b\n' "$C_CYAN" "$t" "$C_RESET"
        ping -c 3 -W 2 "$t" 2>/dev/null | tail -n 2 || printf '  无法到达 %s\n' "$t"
    done
    gm_hr
    local custom_host
    read -r -p "如需执行 mtr 路由追踪，请输入目标 IP/域名（直接回车跳过）: " custom_host || true
    if [ -n "${custom_host:-}" ]; then
        if ! gm_valid_hostname "$custom_host" && ! gm_valid_ipv4 "$custom_host"; then
            gm_err "目标地址格式不合法。"
            return 1
        fi
        if ! gm_has_cmd mtr; then
            gm_info "正在从系统官方源安装 mtr..."
            gm_pkg_install mtr-tiny 2>/dev/null || gm_pkg_install mtr || return 1
        fi
        mtr -r -c 5 -w "$custom_host"
    fi
}

# 外部开源测评脚本透明执行器：强制 HTTPS + 展示完整源地址 + 支持先预览源码
gm_run_external_bench() {
    local title="$1"
    local url="$2"
    shift 2

    gm_header "开源测评 - ${title}"
    printf ' %b脚本来源:%b %s\n' "$C_YELLOW" "$C_RESET" "$url"
    printf ' %b安全说明:%b 该脚本为第三方社区开源项目，GM工作箱将通过强制 HTTPS 下载到临时文件。\n' "$C_GRAY" "$C_RESET"
    gm_hr
    printf '  %by%b = 确认下载并执行\n' "$C_GREEN" "$C_RESET"
    printf '  %bv%b = 先下载并预览源码，再决定是否执行\n' "$C_CYAN" "$C_RESET"
    printf '  %bn%b = 取消\n' "$C_GRAY" "$C_RESET"
    gm_hr

    local act
    read -r -p "请选择 [y/v/N]: " act || return 0
    act="${act:-n}"

    case "$act" in
        y|Y|v|V)
            local tmp
            tmp=$(mktemp /tmp/gm-bench-script.XXXXXX.sh) || return 1
            gm_info "正在下载脚本..."
            if ! gm_download "$url" "$tmp" 60; then
                rm -f "$tmp"
                gm_err "下载失败，请检查网络连接。"
                return 1
            fi
            if [[ "$act" == "v" || "$act" == "V" ]]; then
                if gm_has_cmd less; then
                    less "$tmp"
                else
                    head -n 80 "$tmp"
                fi
                if ! gm_confirm "源码预览完毕，确认执行此脚本吗？" "N"; then
                    rm -f "$tmp"
                    gm_info "已取消执行并删除临时文件。"
                    return 0
                fi
            fi
            bash "$tmp" "$@"
            local rc=$?
            rm -f "$tmp"
            return "$rc"
            ;;
        *)
            gm_info "已取消。"
            return 0
            ;;
    esac
}

gm_mod_bench_menu() {
    while true; do
        gm_header "GM工作箱 - 测试脚本合集"
        printf ' %b[本机零外链安全诊断]%b\n' "$C_GREEN" "$C_RESET"
        printf '  %b1.%b 监听端口与连接排查 (ss)\n' "$C_CYAN" "$C_RESET"
        printf '  %b2.%b 磁盘顺序读写快速测速 (dd)\n' "$C_CYAN" "$C_RESET"
        printf '  %b3.%b CPU 加密吞吐基准 (openssl)\n' "$C_CYAN" "$C_RESET"
        printf '  %b4.%b 常用节点延迟与 mtr 路由追踪\n' "$C_CYAN" "$C_RESET"
        gm_hr
        printf ' %b[精选社区开源测评 - 执行前明示源码地址/支持预览]%b\n' "$C_YELLOW" "$C_RESET"
        printf '  %b5.%b IP 质量体检 (IP.Check.Place)\n' "$C_CYAN" "$C_RESET"
        printf '  %b6.%b 网络质量体检 (Net.Check.Place)\n' "$C_CYAN" "$C_RESET"
        printf '  %b7.%b 流媒体解锁检测 (check.unlock.media)\n' "$C_CYAN" "$C_RESET"
        printf '  %b8.%b NextTrace 官方路由追踪 (nxtrace.org)\n' "$C_CYAN" "$C_RESET"
        printf '  %b9.%b YABS 综合性能测试 (yabs.sh)\n' "$C_CYAN" "$C_RESET"
        printf ' %b10.%b 融合怪综合测评 (spiritLHLS/ecs)\n' "$C_CYAN" "$C_RESET"
        printf ' %b11.%b NodeQuality 综合体检 (run.NodeQuality.com)\n' "$C_CYAN" "$C_RESET"
        gm_hr
        printf '  %b0.%b 返回主菜单\n' "$C_GRAY" "$C_RESET"
        gm_hr

        local c
        read -r -p "请输入选项 [0-11]: " c || return 0
        case "$c" in
            1) gm_bench_local_ports; gm_pause ;;
            2) gm_bench_local_disk; gm_pause ;;
            3) gm_bench_local_cpu; gm_pause ;;
            4) gm_bench_local_net; gm_pause ;;
            5) gm_run_external_bench "IP 质量体检" "https://IP.Check.Place"; gm_pause ;;
            6) gm_run_external_bench "网络质量体检" "https://Net.Check.Place"; gm_pause ;;
            7) gm_run_external_bench "流媒体解锁检测" "https://check.unlock.media"; gm_pause ;;
            8) gm_run_external_bench "NextTrace 官方安装/测试" "https://nxtrace.org/nt"; gm_pause ;;
            9) gm_run_external_bench "YABS 性能测试" "https://yabs.sh" -i -5; gm_pause ;;
            10) gm_run_external_bench "融合怪综合测评 (ECS)" "https://raw.githubusercontent.com/spiritLHLS/ecs/main/ecs.sh"; gm_pause ;;
            11) gm_run_external_bench "NodeQuality 综合体检" "https://run.NodeQuality.com"; gm_pause ;;
            0) return 0 ;;
            *) gm_warn "无效选项"; sleep 1 ;;
        esac
    done
}
