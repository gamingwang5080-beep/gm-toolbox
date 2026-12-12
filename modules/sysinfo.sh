#!/usr/bin/env bash
# GM工作箱 - 模块 1: 系统信息查询（纯本地采集 + 可选公网 IP 展示，零埋点）

gm_format_bytes() {
    local bytes="${1:-0}"
    awk -v b="$bytes" 'BEGIN {
        if (b >= 1099511627776) printf "%.2f TiB", b/1099511627776;
        else if (b >= 1073741824) printf "%.2f GiB", b/1073741824;
        else if (b >= 1048576) printf "%.2f MiB", b/1048576;
        else if (b >= 1024) printf "%.2f KiB", b/1024;
        else printf "%d B", b;
    }'
}

gm_get_cpu_usage() {
    local u1 n1 s1 i1 w1 q1 sq1 st1
    local u2 n2 s2 i2 w2 q2 sq2 st2
    read -r _ u1 n1 s1 i1 w1 q1 sq1 st1 _ < /proc/stat
    sleep 0.5
    read -r _ u2 n2 s2 i2 w2 q2 sq2 st2 _ < /proc/stat
    local idle1=$((i1 + w1))
    local idle2=$((i2 + w2))
    local total1=$((u1 + n1 + s1 + i1 + w1 + q1 + sq1 + st1))
    local total2=$((u2 + n2 + s2 + i2 + w2 + q2 + sq2 + st2))
    local diff_total=$((total2 - total1))
    local diff_idle=$((idle2 - idle1))
    if [ "$diff_total" -gt 0 ]; then
        awk -v dt="$diff_total" -v di="$diff_idle" 'BEGIN { printf "%.1f%%", (dt - di) * 100 / dt }'
    else
        echo "0.0%"
    fi
}

gm_mod_sysinfo() {
    gm_header "GM工作箱 - 系统信息查询"
    printf '%b正在采集系统与网络信息...%b\n' "$C_GRAY" "$C_RESET"

    local hostname kernel virt_type cpu_model cpu_cores cpu_freq cpu_usage
    local load_avg mem_info swap_info disk_info rx_bytes tx_bytes rx_human tx_human
    local tcp_cnt udp_cnt cc_alg qdisc dns_list tz now_time uptime_str
    local ipv4 ipv6 ip_json country city org

    hostname=$(uname -n 2>/dev/null || echo "unknown")
    kernel=$(uname -r 2>/dev/null || echo "unknown")

    virt_type=""
    if gm_has_cmd systemd-detect-virt; then
        virt_type=$(systemd-detect-virt 2>/dev/null || true)
        [ "$virt_type" = "none" ] && virt_type="物理机"
    fi
    if [ -z "$virt_type" ] && gm_has_cmd lscpu; then
        virt_type=$(LC_ALL=C lscpu 2>/dev/null | awk -F': +' '/^Hypervisor vendor:/ {print $2; exit}')
    fi
    virt_type="${virt_type:-未知}"

    cpu_model=$(awk -F': +' '/model name/ {print $2; exit}' /proc/cpuinfo 2>/dev/null || true)
    if [ -z "$cpu_model" ] && gm_has_cmd lscpu; then
        cpu_model=$(LC_ALL=C lscpu 2>/dev/null | awk -F': +' '/^Model name:/ {print $2; exit}')
    fi
    cpu_model="${cpu_model:-未知}"
    cpu_cores=$(nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo 2>/dev/null || echo "?")
    cpu_freq=$(awk -F': +' '/cpu MHz/ {printf "%.2f GHz", $2/1000; exit}' /proc/cpuinfo 2>/dev/null || echo "N/A")
    [ -z "$cpu_freq" ] && cpu_freq="N/A"
    cpu_usage=$(gm_get_cpu_usage)

    load_avg=$(awk '{print $1, $2, $3}' /proc/loadavg 2>/dev/null || echo "N/A")
    mem_info=$(free -b 2>/dev/null | awk 'NR==2{printf "%.1f / %.1f MiB (%.1f%%)", $3/1048576, $2/1048576, ($2>0 ? $3*100/$2 : 0)}')
    swap_info=$(free -b 2>/dev/null | awk 'NR==3{if($2==0) print "未启用"; else printf "%.1f / %.1f MiB (%.1f%%)", $3/1048576, $2/1048576, $3*100/$2}')
    disk_info=$(df -h / 2>/dev/null | awk 'NR==2{printf "%s / %s (%s)", $3, $2, $5}')

    read -r rx_bytes tx_bytes < <(awk 'NR>2 && $1 !~ /^lo:/ {rx+=$2; tx+=$10} END {printf "%.0f %.0f\n", rx, tx}' /proc/net/dev 2>/dev/null || echo "0 0")
    rx_human=$(gm_format_bytes "${rx_bytes:-0}")
    tx_human=$(gm_format_bytes "${tx_bytes:-0}")

    if gm_has_cmd ss; then
        tcp_cnt=$(ss -Ht 2>/dev/null | wc -l | tr -d ' ')
        udp_cnt=$(ss -Hu 2>/dev/null | wc -l | tr -d ' ')
    else
        tcp_cnt="N/A"
        udp_cnt="N/A"
    fi

    cc_alg=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "N/A")
    qdisc=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo "N/A")
    dns_list=$(awk '/^nameserver/ {printf "%s ", $2}' /etc/resolv.conf 2>/dev/null | sed 's/ $//')

    if gm_has_cmd timedatectl; then
        tz=$(timedatectl show --property=Timezone --value 2>/dev/null || true)
    fi
    [ -z "${tz:-}" ] && tz=$(date +%Z 2>/dev/null || echo "UTC")
    now_time=$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo "N/A")

    uptime_str=$(awk '{
        d=int($1/86400); h=int(($1%86400)/3600); m=int(($1%3600)/60);
        if (d>0) printf "%d天 ", d;
        if (h>0) printf "%d小时 ", h;
        printf "%d分钟", m;
    }' /proc/uptime 2>/dev/null || echo "N/A")

    # 可选公网信息（超时短、失败静默降级，不阻塞）
    ipv4=$(gm_fetch_text "https://api4.ipify.org" 3 || true)
    ipv6=$(gm_fetch_text "https://api6.ipify.org" 3 || true)
    ip_json=$(gm_fetch_text "https://ipinfo.io/json" 3 || true)
    country=$(printf '%s\n' "$ip_json" | awk -F'"' '/"country":/{print $4; exit}')
    city=$(printf '%s\n' "$ip_json" | awk -F'"' '/"city":/{print $4; exit}')
    org=$(printf '%s\n' "$ip_json" | awk -F'"' '/"org":/{print $4; exit}')

    gm_header "GM工作箱 - 系统信息概览"
    printf ' %b主机名称:%b     %s\n' "$C_CYAN" "$C_RESET" "$hostname"
    printf ' %b系统版本:%b     %s\n' "$C_CYAN" "$C_RESET" "$GM_OS_NAME"
    printf ' %b内核版本:%b     %s\n' "$C_CYAN" "$C_RESET" "$kernel"
    printf ' %b虚拟化:%b       %s\n' "$C_CYAN" "$C_RESET" "$virt_type"
    gm_hr
    printf ' %bCPU 架构:%b     %s (%s 核 @ %s)\n' "$C_CYAN" "$C_RESET" "$GM_ARCH_RAW" "$cpu_cores" "$cpu_freq"
    printf ' %bCPU 型号:%b     %s\n' "$C_CYAN" "$C_RESET" "$cpu_model"
    printf ' %bCPU 占用:%b     %s    %b系统负载:%b %s\n' "$C_CYAN" "$C_RESET" "$cpu_usage" "$C_CYAN" "$C_RESET" "$load_avg"
    printf ' %b物理内存:%b     %s\n' "$C_CYAN" "$C_RESET" "${mem_info:-N/A}"
    printf ' %b虚拟内存:%b     %s\n' "$C_CYAN" "$C_RESET" "${swap_info:-N/A}"
    printf ' %b根分区硬盘:%b   %s\n' "$C_CYAN" "$C_RESET" "${disk_info:-N/A}"
    gm_hr
    printf ' %b网络算法:%b     %s / %s\n' "$C_CYAN" "$C_RESET" "$cc_alg" "$qdisc"
    printf ' %bTCP|UDP 连接:%b %s | %s\n' "$C_CYAN" "$C_RESET" "$tcp_cnt" "$udp_cnt"
    printf ' %b流量统计:%b     接收 %s  |  发送 %s\n' "$C_CYAN" "$C_RESET" "$rx_human" "$tx_human"
    printf ' %b公网 IPv4:%b    %s\n' "$C_CYAN" "$C_RESET" "${ipv4:-未检测到或离线}"
    [ -n "$ipv6" ] && printf ' %b公网 IPv6:%b    %s\n' "$C_CYAN" "$C_RESET" "$ipv6"
    [ -n "$org" ] && printf ' %b运营商:%b       %s\n' "$C_CYAN" "$C_RESET" "$org"
    [ -n "$country$city" ] && printf ' %b地理位置:%b     %s %s\n' "$C_CYAN" "$C_RESET" "$country" "$city"
    printf ' %bDNS 地址:%b     %s\n' "$C_CYAN" "$C_RESET" "${dns_list:-N/A}"
    gm_hr
    printf ' %b系统时间:%b     %s (%s)\n' "$C_CYAN" "$C_RESET" "$now_time" "$tz"
    printf ' %b运行时长:%b     %s\n' "$C_CYAN" "$C_RESET" "$uptime_str"
}
