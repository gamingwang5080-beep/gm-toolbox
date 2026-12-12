# GM工作箱 (`gm`)

个人专属、模块化、100% 官方/正规上游源、零遥测、零广告的 Linux VPS 运维工具箱。

## 核心特点

- **零遥测 / 零广告 / 零个人中转**：不向任何第三方统计接口上报数据，不使用野鸡反代或个人打包镜像。
- **强制 HTTPS & 正规上游源**：所有下载强制 TLS 1.2+ 证书校验，禁用 `-k` / `--no-check-certificate`。
- **防失联安全守卫**：修改 SSH、防火墙、Hosts、Swap、Sysctl 等关键配置前自动备份至 `/var/backups/gm-toolbox/`；修改 SSH 自动执行 `sshd -t` 校验。
- **清晰模块化结构**：告别数万行单文件脚本，每个模块职责独立、易于人工审阅与扩展。
- **手动可控更新**：无后台静默覆盖定时任务，仅在你主动执行 `gm update` 或菜单 `u` 时从个人 GitHub 仓库拉取更新。

## 功能菜单 (`1~6`)

1. **系统信息查询**：硬件、负载、内存/Swap、磁盘、流量、BBR 状态、公网 IP 与时区全景概览。
2. **系统更新**：调用发行版原生包管理器（`apt` / `dnf` / `yum` / `apk`）安全更新系统。
3. **系统清理**：清理包缓存、无用依赖、超期 `journald` 日志与过期临时文件，展示释放空间。
4. **BBR 管理**：纯本地开启/还原原生 BBR（`fq` / `cake`），可选通过 XanMod 官方 GPG 签名源启用 BBRv3（Debian/Ubuntu x86_64）。
5. **测试脚本合集**：
   - 本地零外链安全诊断（监听端口、磁盘读写、CPU 加密基准、Ping / `mtr`）
   - 精选社区开源测评白名单（执行前展示完整 HTTPS 源码地址，支持先预览源码再确认执行）
6. **系统工具**：
   - **Nginx 一键安装与管理**（官方源安装、启停/重载、快速建反代、Certbot 申请 HTTPS）
   - **3x-ui 一键安装与管理**（官方 `MHSanaei/3x-ui`，支持锁定仅监听 `127.0.0.1` 配合 Nginx 反代）
   - **Hermes Agent 一键安装与管理**（官方 `NousResearch/hermes-agent`，含 Gateway 启停、初始化向导与配置编辑）
   - 基础配置：时区、主机名、Swap、DNS、IPv4/IPv6 优先、官方/清华/阿里云正规软件源切换
   - 安全防护：改密码、改 SSH 端口（防失联校验）、SSH 密钥登录与禁用密码、Fail2ban、最小权限防火墙（UFW）、用户管理与强密码生成
   - 运维调优：端口占用、Crontab、Hosts、本地可还原内核网络参数优化、日志/磁盘/网卡查看、新机安全初始化向导、自动备份查看

## 快速安装

### 方式一：公开 GitHub 仓库一键安装

```bash
curl -fsSL https://raw.githubusercontent.com/gamingwang5080-beep/gm-toolbox/main/install.sh | bash
```

### 方式二：私有 GitHub 仓库安装（传入 Personal Access Token）

```bash
GITHUB_TOKEN=你的token GM_REPO=gamingwang5080-beep/gm-toolbox \
  bash -c "$(curl -fsSL -H "Authorization: Bearer $GITHUB_TOKEN" https://raw.githubusercontent.com/gamingwang5080-beep/gm-toolbox/main/install.sh)"
```

### 方式三：本地仓库直接安装

```bash
git clone https://github.com/gamingwang5080-beep/gm-toolbox.git
cd gm-toolbox
sudo bash install.sh --local
```

安装完成后，在终端直接输入：

```bash
gm
```

## 安全自检

修改或扩展代码后，push 前可执行内置安全与语法自检：

```bash
bash tests/audit_check.sh
```
