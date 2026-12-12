#!/usr/bin/env bash
# GM工作箱 (gm) 一键安装脚本
# 支持：公开仓库安装 / 私有仓库 (GITHUB_TOKEN) 安装 / 本地目录安装 (--local)

set -euo pipefail

GM_REPO="${GM_REPO:-gamingwang5080-beep/gm-toolbox}"
GM_BRANCH="${GM_BRANCH:-main}"
GM_INSTALL_DIR="${GM_INSTALL_DIR:-/opt/gm-toolbox}"
GM_BIN_LINK="/usr/local/bin/gm"

info() { printf '\033[96m[信息]\033[0m %s\n' "$*"; }
ok()   { printf '\033[32m[成功]\033[0m %s\n' "$*"; }
err()  { printf '\033[31m[错误]\033[0m %s\n' "$*" >&2; }

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    err "请使用 root 权限运行安装脚本（例如 sudo bash install.sh）。"
    exit 1
fi

install_from_local() {
    local src_dir
    src_dir=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
    info "正在从本地目录安装: $src_dir -> $GM_INSTALL_DIR"
    mkdir -p "$GM_INSTALL_DIR"
    cp -a "$src_dir/." "$GM_INSTALL_DIR/"
}

install_from_github() {
    if [ "$GM_REPO" = "YOUR_GITHUB_USER/gm-toolbox" ]; then
        err "请先在 install.sh 中设置你的 GM_REPO（格式：用户名/仓库名），或通过环境变量传入：GM_REPO=user/repo bash install.sh"
        exit 1
    fi

    if command -v git >/dev/null 2>&1 && [ -z "${GITHUB_TOKEN:-}" ]; then
        local repo_url="https://github.com/${GM_REPO}.git"
        if [ -d "$GM_INSTALL_DIR/.git" ]; then
            info "检测到已有安装，正在从 ${repo_url} (${GM_BRANCH}) 更新..."
            git -C "$GM_INSTALL_DIR" fetch --prune origin "$GM_BRANCH"
            git -C "$GM_INSTALL_DIR" checkout "$GM_BRANCH"
            git -C "$GM_INSTALL_DIR" merge --ff-only "origin/$GM_BRANCH"
        else
            rm -rf "$GM_INSTALL_DIR"
            info "正在从 ${repo_url} (${GM_BRANCH}) 克隆 GM工作箱..."
            git clone --depth 1 --branch "$GM_BRANCH" "$repo_url" "$GM_INSTALL_DIR"
        fi
    else
        # 无 git 或私有仓库（使用 GITHUB_TOKEN）时，通过 GitHub 官方 HTTPS API Tarball 安全拉取
        command -v curl >/dev/null 2>&1 || { err "需要 curl 才能下载安装包。"; exit 1; }
        command -v tar >/dev/null 2>&1 || { err "需要 tar 才能解压安装包。"; exit 1; }

        local tmp_dir tmp_tar url
        tmp_dir=$(mktemp -d /tmp/gm-install.XXXXXX)
        tmp_tar="${tmp_dir}/gm.tar.gz"
        trap 'rm -rf -- "$tmp_dir"' EXIT

        url="https://api.github.com/repos/${GM_REPO}/tarball/${GM_BRANCH}"
        info "正在通过 HTTPS 下载 GM工作箱 (${GM_REPO}@${GM_BRANCH})..."

        if [ -n "${GITHUB_TOKEN:-}" ]; then
            curl -fsSL --proto '=https' --tlsv1.2 --connect-timeout 15 --max-time 90 \
                -H "Authorization: Bearer ${GITHUB_TOKEN}" \
                -H "Accept: application/vnd.github+json" \
                -o "$tmp_tar" "$url"
        else
            curl -fsSL --proto '=https' --tlsv1.2 --connect-timeout 15 --max-time 90 \
                -H "Accept: application/vnd.github+json" \
                -o "$tmp_tar" "$url"
        fi

        tar -xzf "$tmp_tar" -C "$tmp_dir"
        local extracted
        extracted=$(find "$tmp_dir" -mindepth 1 -maxdepth 1 -type d | head -n 1)
        if [ -z "$extracted" ] || [ ! -f "$extracted/bin/gm" ]; then
            err "解压结果异常，未找到 bin/gm。"
            exit 1
        fi
        rm -rf "$GM_INSTALL_DIR"
        mkdir -p "$GM_INSTALL_DIR"
        cp -a "$extracted/." "$GM_INSTALL_DIR/"
    fi
}

if [ "${1:-}" = "--local" ]; then
    install_from_local
else
    install_from_github
fi

chmod +x "$GM_INSTALL_DIR/bin/gm" "$GM_INSTALL_DIR/install.sh"
chmod +x "$GM_INSTALL_DIR/tests/"*.sh 2>/dev/null || true
ln -sf "$GM_INSTALL_DIR/bin/gm" "$GM_BIN_LINK"

ok "GM工作箱安装完成！"
info "安装路径: $GM_INSTALL_DIR"
info "快捷命令: gm（直接输入 gm 即可启动主菜单）"
