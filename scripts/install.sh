#!/usr/bin/env bash
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "错误：请使用 root 权限运行此安装脚本（例如：sudo bash scripts/install.sh 或 curl -fsSL ... | sudo bash）" >&2
  exit 1
fi

SCRIPT_SRC="${BASH_SOURCE[0]:-}"
REPO_ROOT=""
TMP_DIR=""

if [[ -n "${SCRIPT_SRC}" && -f "${SCRIPT_SRC}" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "${SCRIPT_SRC}")" && pwd)"
  CANDIDATE_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
  if [[ -f "${CANDIDATE_ROOT}/bin/zt-moon-guard" ]]; then
    REPO_ROOT="${CANDIDATE_ROOT}"
  fi
fi

if [[ -z "${REPO_ROOT}" ]]; then
  for cmd in curl tar; do
    if ! command -v "${cmd}" >/dev/null 2>&1; then
      echo "错误：缺少必要依赖命令 '${cmd}'，请先安装后再执行。" >&2
      exit 1
    fi
  done

  TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "${TMP_DIR}"' EXIT

  ZT_BRANCH="${ZT_BRANCH:-main}"
  GH_PROXY="${GH_PROXY:-}"
  if [[ -n "${GH_PROXY}" && "${GH_PROXY}" != */ ]]; then
    GH_PROXY="${GH_PROXY}/"
  fi

  ARCHIVE_URL="${GH_PROXY}https://github.com/powerAn2020/zt-moon-guard/archive/refs/heads/${ZT_BRANCH}.tar.gz"
  echo "正在从 GitHub 下载 zt-moon-guard (${ZT_BRANCH})..."
  curl -fsSL "${ARCHIVE_URL}" -o "${TMP_DIR}/repo.tar.gz"
  tar -xzf "${TMP_DIR}/repo.tar.gz" -C "${TMP_DIR}"

  REPO_ROOT="$(find "${TMP_DIR}" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
  if [[ -z "${REPO_ROOT}" || ! -f "${REPO_ROOT}/bin/zt-moon-guard" ]]; then
    echo "错误：下载的归档包结构异常，未找到 bin/zt-moon-guard。" >&2
    exit 1
  fi
fi

for cmd in nft zerotier-cli python3 systemctl; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "错误：缺少必要依赖命令 '${cmd}'，请先安装后再执行。" >&2
    exit 1
  fi
done

if ! python3 -c "import websockets" >/dev/null 2>&1; then
  if command -v apt-get >/dev/null 2>&1; then
    echo "正在安装 python3-websockets..."
    DEBIAN_FRONTEND=noninteractive apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq python3-websockets
  else
    echo "错误：当前 Python 环境缺少 'websockets' 模块，请先通过系统包管理器或 pip 安装 websockets。" >&2
    exit 1
  fi
fi

install -m 0755 "${REPO_ROOT}/bin/zt-moon-guard" /usr/local/bin/zt-moon-guard
install -m 0755 "${REPO_ROOT}/bin/zt-moon-aibot" /usr/local/bin/zt-moon-aibot
install -m 0755 "${REPO_ROOT}/bin/zt-moon-api" /usr/local/bin/zt-moon-api
install -m 0755 "${REPO_ROOT}/scripts/setup-tls.sh" /usr/local/bin/zt-moon-tls

install -m 0644 "${REPO_ROOT}/systemd/zt-moon-guard.service" /etc/systemd/system/zt-moon-guard.service
install -m 0644 "${REPO_ROOT}/systemd/zt-moon-guard.timer" /etc/systemd/system/zt-moon-guard.timer
install -m 0644 "${REPO_ROOT}/systemd/zt-moon-aibot.service" /etc/systemd/system/zt-moon-aibot.service
install -m 0644 "${REPO_ROOT}/systemd/zt-moon-api.service" /etc/systemd/system/zt-moon-api.service

install -d -m 0700 /etc/zt-moon-monitor /etc/zt-moon-monitor/tls /var/lib/zt-moon-monitor

if command -v fail2ban-client >/dev/null 2>&1; then
  install -m 0644 "${REPO_ROOT}/fail2ban/filter.d/zt-moon-api.conf" /etc/fail2ban/filter.d/zt-moon-api.conf
  if [[ ! -f /etc/fail2ban/jail.d/zt-moon-api.local ]]; then
    install -m 0644 "${REPO_ROOT}/fail2ban/jail.d/zt-moon-api.local" /etc/fail2ban/jail.d/zt-moon-api.local
  fi
  echo "已安装 fail2ban 规则（请核对 /etc/fail2ban/jail.d/zt-moon-api.local 中的 port 与 http_api.port 一致）"
else
  echo "提示：未检测到 fail2ban，如需 API 防爆破请先安装 fail2ban 后复制 fail2ban/ 目录下的规则。"
fi

if [[ ! -f /etc/zt-moon-monitor/config.json ]]; then
  install -m 0600 "${REPO_ROOT}/config/config.example.json" /etc/zt-moon-monitor/config.json
  echo "已初始化配置文件：/etc/zt-moon-monitor/config.json（权限 600）"
else
  echo "检测到已有配置文件：/etc/zt-moon-monitor/config.json（已保留，未覆盖）"
fi

systemctl daemon-reload
systemctl enable --now zt-moon-guard.timer zt-moon-aibot.service

cat << 'EOF'

✅ 安装完成！后续步骤：
1. 编辑配置文件：nano /etc/zt-moon-monitor/config.json
   - 将 moon_port 设为你的 ZeroTier Moon 监听 UDP 端口（默认 9993）
   - 在 allowed_nodes 中填入自有设备的 10 位 Node ID 及备注（建议保留网络控制器 ID）
   - 配置企业微信推送通道（wecom_aibot 智能机器人长连接 和/或 wecom_bot 群机器人 Webhook）
2. 修改配置后重启长连接服务：systemctl restart zt-moon-aibot.service
3. 查看运行状态：zt-moon-guard status
4. 绑定与验证：
   - 智能机器人长连接：在企业微信单聊向机器人发送 /bind，再发送 /help 与 /test card
   - 群机器人 Webhook：执行 zt-moon-guard test-notify
5. （可选）启用 HTTPS REST API 与 ACME 证书：
   - 生成 128 位 HMAC 密钥：sudo zt-moon-guard api rotate
   - 签发证书：sudo zt-moon-tls acme-http <公网IP或域名>（或 self-signed <IP>）
   - 启用服务：sudo zt-moon-guard api on（查看地址与状态：sudo zt-moon-guard api status）
   - 详见 docs/API.md
EOF
