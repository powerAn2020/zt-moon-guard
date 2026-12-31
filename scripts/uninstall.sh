#!/usr/bin/env bash
set -euo pipefail

PURGE=false
if [[ "${1:-}" == "--purge" ]]; then
  PURGE=true
fi

if [[ "${EUID}" -ne 0 ]]; then
  echo "错误：请使用 root 权限运行此卸载脚本（例如：sudo bash scripts/uninstall.sh [--purge]）" >&2
  exit 1
fi

systemctl disable --now zt-moon-guard.timer zt-moon-aibot.service 2>/dev/null || true
systemctl stop zt-moon-guard.service 2>/dev/null || true

rm -f /etc/systemd/system/zt-moon-guard.service \
      /etc/systemd/system/zt-moon-guard.timer \
      /etc/systemd/system/zt-moon-aibot.service
systemctl daemon-reload

rm -f /usr/local/bin/zt-moon-guard /usr/local/bin/zt-moon-aibot /run/zt-moon-aibot.sock

if command -v nft >/dev/null 2>&1; then
  nft delete table inet zt_moon_guard 2>/dev/null || true
fi

if [[ "${PURGE}" == "true" ]]; then
  rm -rf /etc/zt-moon-monitor /var/lib/zt-moon-monitor
  rm -f /var/log/zt-moon-monitor.log /var/log/zt-moon-monitor.log.1
  echo "✅ 已完全卸载并清理配置文件、状态文件与日志。"
else
  echo "✅ 已卸载服务与 nftables 表；配置与日志已保留（如需彻底清理请运行：sudo bash scripts/uninstall.sh --purge）。"
fi
