#!/usr/bin/env bash
# 通用部署验收模板（不接触任何密钥）
# 用法: bash verify.sh
set -u -o pipefail
FAIL=0
pass() { echo "[PASS] $1"; }
fail() { echo "[FAIL] $1"; FAIL=1; }

echo "== 部署验收探测 $(date -u '+%Y-%m-%d %H:%M UTC') =="

# TODO: 按目标软件调整命令名、端口与探活地址
APP="your-app"
PORT=3080

# A. 命令可用
if command -v "${APP}" >/dev/null 2>&1; then
  pass "A1 ${APP} 命令可用 ($("${APP}" --version 2>/dev/null || echo '版本未知'))"
else
  fail "A1 ${APP} 命令不可用"
fi

# B. 服务探活
if command -v curl >/dev/null 2>&1; then
  CODE=$(curl -s -o /dev/null -m 5 -w '%{http_code}' "http://127.0.0.1:${PORT}/" 2>/dev/null)
  if [ "$CODE" = "200" ]; then
    pass "B1 服务本机可达 (HTTP 200)"
  elif [ "$CODE" = "401" ]; then
    pass "B1 服务本机可达 (401 = 访问保护已启用，属正常)"
  else
    fail "B1 服务未就绪 (HTTP ${CODE:-无响应})"
  fi
else
  fail "B 组探测缺少 curl"
fi

# C. 人工确认项（不做密钥探测）
echo "[INFO] C 模型/外部服务接入: 请在应用界面确认已配置您自持的 API Key 并完成一次功能测试（本脚本不接触密钥）"

if [ "$FAIL" -eq 1 ]; then
  echo "== 验收未通过，请查看部署日志 =="
  exit 1
fi
echo "== 验收通过 =="
