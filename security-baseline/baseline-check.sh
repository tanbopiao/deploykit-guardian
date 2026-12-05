#!/usr/bin/env bash
# 服务器安全基线一键体检（只读检查，不修改任何配置）
# 用法: bash baseline-check.sh
set -u
FAIL=0
pass() { echo "[PASS] $1"; }
fail() { echo "[FAIL] $1"; FAIL=1; }
warn() { echo "[WARN] $1"; }

echo "== 安全基线体检 $(date -u '+%Y-%m-%d %H:%M UTC') =="

# 1. SSH 加固
SSHD_CONFIG=""
for f in /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf; do
  [ -f "$f" ] && SSHD_CONFIG="$SSHD_CONFIG $(cat "$f")"
done
if [ -n "${SSHD_CONFIG// }" ]; then
  if echo "$SSHD_CONFIG" | grep -qi '^\s*PasswordAuthentication\s+no'; then
    pass "SSH 已禁用密码登录"
  else
    fail "SSH 仍允许密码登录（建议 PasswordAuthentication no）"
  fi
  if echo "$SSHD_CONFIG" | grep -qi '^\s*PermitRootLogin\s+no'; then
    pass "SSH 已禁用 root 直接登录"
  else
    warn "root 直接登录未显式禁用（建议 PermitRootLogin no）"
  fi
else
  warn "未找到 sshd 配置（容器环境可跳过）"
fi

# 2. 防火墙
if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q 'Status: active'; then
  pass "防火墙 (ufw) 已启用"
elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state 2>/dev/null | grep -q running; then
  pass "防火墙 (firewalld) 已启用"
elif command -v iptables >/dev/null 2>&1 && [ "$(iptables -L -n 2>/dev/null | wc -l)" -gt 5 ]; then
  pass "iptables 规则存在"
else
  warn "未检测到启用的防火墙，请确认云安全组已收紧"
fi

# 3. 待更新安全补丁（只统计，不安装）
if command -v apt-get >/dev/null 2>&1; then
  SEC=$(apt-get -s upgrade 2>/dev/null | grep -ci secur || true)
  if [ "${SEC:-0}" -eq 0 ]; then
    pass "无待安装安全更新（apt）"
  else
    warn "有 ${SEC} 项安全更新待安装（本脚本不代装，请尽快 apt upgrade）"
  fi
elif command -v yum >/dev/null 2>&1; then
  warn "yum 系请定期执行 yum updateinfo summary 检查安全更新"
else
  warn "未识别包管理器，跳过更新检查"
fi

# 4. 公网监听端口
if command -v ss >/dev/null 2>&1; then
  LISTEN=$(ss -ltn 2>/dev/null | awk 'NR>1{print $4}' | grep -v '127.0.0.1\|::1\|\[::1\]' | wc -l)
  if [ "${LISTEN:-0}" -eq 0 ]; then
    pass "无非本机回环监听端口"
  else
    warn "有 ${LISTEN} 个非回环监听端口，请逐一确认是否需要公网暴露:"
    ss -ltn 2>/dev/null | awk 'NR>1{print $4}' | grep -v '127.0.0.1\|::1\|\[::1\]' | sed 's/^/       /'
  fi
else
  warn "无 ss，跳过监听端口检查"
fi

# 5. 磁盘余量
if command -v df >/dev/null 2>&1; then
  USED_PCT=$(df -Pk / 2>/dev/null | awk 'NR==2{gsub("%","");print $5}')
  if [ "${USED_PCT:-0}" -lt 85 ]; then
    pass "根分区使用率 ${USED_PCT}%（< 85%）"
  else
    fail "根分区使用率 ${USED_PCT}%，磁盘将满会影响日志与服务"
  fi
fi

# 6. 日志留存
if [ -f /var/log/auth.log ] || [ -f /var/log/secure ]; then
  pass "系统认证日志存在，可回溯登录记录"
else
  warn "未找到认证日志（auth.log/secure），出问题将无法回溯"
fi

if [ "$FAIL" -eq 1 ]; then
  echo "== 体检发现 [FAIL] 项，请尽快处理 =="
  exit 1
fi
echo "== 体检完成，[FAIL] 为 0；[WARN] 项请按清单 README 逐条加固 =="
