#!/usr/bin/env bash
set -euo pipefail

TLS_DIR="/etc/zt-moon-monitor/tls"
CERT_PATH="${TLS_DIR}/server.crt"
KEY_PATH="${TLS_DIR}/server.key"
RELOAD_CMD="systemctl reload-or-restart zt-moon-api.service"

usage() {
  cat << 'EOF'
用法:
  zt-moon-tls acme-http <公网IP或域名>           # 使用 acme.sh + Let's Encrypt HTTP-01 自动签发与续期（需放行 80/tcp）
  zt-moon-tls acme-dns  <域名> <dns_provider>    # 使用 acme.sh DNS-01 自动签发与续期（免开 80/tcp，需提前导出 DNS API 环境变量）
  zt-moon-tls self-signed <公网IP或域名>         # 生成 ECDSA P-256 自签证书（含 SAN，3650 天）

示例:
  sudo zt-moon-tls acme-http 203.0.113.10
  sudo zt-moon-tls acme-http moon-api.example.com
  sudo Ali_Key=xxx Ali_Secret=yyy zt-moon-tls acme-dns moon-api.example.com dns_ali
  sudo zt-moon-tls self-signed 203.0.113.10
EOF
}

is_ip() {
  python3 -c 'import ipaddress, sys; ipaddress.ip_address(sys.argv[1])' "$1" 2>/dev/null
}

ensure_root() {
  if [[ "${EUID}" -ne 0 ]]; then
    echo "错误：请使用 root 权限运行此脚本。" >&2
    exit 1
  fi
}

ensure_acme() {
  if ! command -v socat >/dev/null 2>&1; then
    if command -v apt-get >/dev/null 2>&1; then
      echo "正在安装 socat..."
      DEBIAN_FRONTEND=noninteractive apt-get update -qq
      DEBIAN_FRONTEND=noninteractive apt-get install -y -qq socat
    else
      echo "错误：缺少 socat，请先安装 socat。" >&2
      exit 1
    fi
  fi
  if [[ ! -x "${HOME}/.acme.sh/acme.sh" ]]; then
    echo "正在安装 acme.sh..."
    curl -fsSL https://get.acme.sh | sh -s email="admin@example.com"
  fi
  ACME_BIN="${HOME}/.acme.sh/acme.sh"
  "${ACME_BIN}" --upgrade --auto-upgrade >/dev/null 2>&1 || true
}

MODE="${1:-}"
TARGET="${2:-}"

if [[ -z "${MODE}" || -z "${TARGET}" ]]; then
  usage
  exit 1
fi

ensure_root
mkdir -p "${TLS_DIR}"
chmod 700 "${TLS_DIR}"

case "${MODE}" in
  acme-http)
    ensure_acme
    if is_ip "${TARGET}"; then
      echo "检测到纯 IP 目标 (${TARGET})，使用 Let's Encrypt shortlived profile + HTTP-01 standalone 签发..."
      "${ACME_BIN}" --issue \
        --server letsencrypt \
        --certificate-profile shortlived \
        --days 3 \
        -d "${TARGET}" \
        --standalone \
        --keylength ec-256 \
        --force
    else
      echo "检测到域名目标 (${TARGET})，使用 Let's Encrypt HTTP-01 standalone 签发..."
      "${ACME_BIN}" --issue \
        --server letsencrypt \
        -d "${TARGET}" \
        --standalone \
        --keylength ec-256
    fi
    "${ACME_BIN}" --install-cert -d "${TARGET}" --ecc \
      --key-file "${KEY_PATH}" \
      --fullchain-file "${CERT_PATH}" \
      --reloadcmd "${RELOAD_CMD}"
    chmod 644 "${CERT_PATH}"
    chmod 600 "${KEY_PATH}"
    echo "✅ ACME 证书已安装并配置自动续期热重载：${CERT_PATH}"
    ;;

  acme-dns)
    DNS_PROVIDER="${3:-}"
    if [[ -z "${DNS_PROVIDER}" ]]; then
      echo "错误：acme-dns 模式需要提供 dns_provider（如 dns_ali / dns_cf）。" >&2
      usage
      exit 1
    fi
    if is_ip "${TARGET}"; then
      echo "错误：Let's Encrypt 不支持纯 IP 的 DNS-01 验证，请改用 acme-http 或提供域名。" >&2
      exit 1
    fi
    ensure_acme
    "${ACME_BIN}" --issue \
      --server letsencrypt \
      --dns "${DNS_PROVIDER}" \
      -d "${TARGET}" \
      --keylength ec-256
    "${ACME_BIN}" --install-cert -d "${TARGET}" --ecc \
      --key-file "${KEY_PATH}" \
      --fullchain-file "${CERT_PATH}" \
      --reloadcmd "${RELOAD_CMD}"
    chmod 644 "${CERT_PATH}"
    chmod 600 "${KEY_PATH}"
    echo "✅ ACME DNS-01 证书已安装并配置自动续期热重载：${CERT_PATH}"
    ;;

  self-signed)
    if ! command -v openssl >/dev/null 2>&1; then
      echo "错误：缺少 openssl。" >&2
      exit 1
    fi
    if is_ip "${TARGET}"; then
      SAN="IP:${TARGET}"
    else
      SAN="DNS:${TARGET}"
    fi
    openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
      -days 3650 \
      -subj "/CN=${TARGET}" \
      -addext "subjectAltName=${SAN}" \
      -addext "basicConstraints=CA:FALSE" \
      -addext "keyUsage=digitalSignature,keyEncipherment" \
      -addext "extendedKeyUsage=serverAuth" \
      -keyout "${KEY_PATH}" \
      -out "${CERT_PATH}"
    chmod 644 "${CERT_PATH}"
    chmod 600 "${KEY_PATH}"
    echo "✅ 已生成自签 ECDSA P-256 证书（SAN=${SAN}）：${CERT_PATH}"
    if systemctl is-active --quiet zt-moon-api.service 2>/dev/null; then
      systemctl reload-or-restart zt-moon-api.service
      echo "✅ 已通知 zt-moon-api 热重载证书。"
    fi
    ;;

  *)
    usage
    exit 1
    ;;
esac

openssl x509 -in "${CERT_PATH}" -noout -subject -issuer -dates -ext subjectAltName 2>/dev/null || true
