#!/usr/bin/env bash
# 通用部署环境探测模板（只探测，不改环境）
# 用法: bash precheck.sh
set -u
FAIL=0
pass() { echo "[PASS] $1"; }
fail() { echo "[FAIL] $1"; FAIL=1; }
warn() { echo "[WARN] $1"; }

echo "== 部署环境探测 $(date -u '+%Y-%m-%d %H:%M UTC') =="

# 1. 操作系统
if command -v uname >/dev/null 2>&1; then
  pass "操作系统: $(uname -s) $(uname -r 2>/dev/null)"
else
  fail "无法识别操作系统"
fi

# TODO: 按目标软件调整依赖与版本要求
# 2. 运行时（示例: Node.js >= 20）
NODE_OK=0
if command -v node >/dev/null 2>&1; then
  NODE_VER=$(node -v 2>/dev/null | sed 's/^v//')
  NODE_MAJOR=${NODE_VER%%.*}
  if [ "${NODE_MAJOR:-0}" -ge 20 ] 2>/dev/null; then
    pass "Node.js v${NODE_VER} (>= 20)"
    NODE_OK=1
  else
    fail "Node.js 版本过低: v${NODE_VER}，需要 >= 20"
  fi
else
  fail "未安装 Node.js（需要 >= 20）"
fi

# 3. Python3（多数部署脚本需要）
if command -v python3 >/dev/null 2>&1; then
  pass "python3 $(python3 -V 2>&1)"
else
  fail "未安装 python3"
fi

# TODO: 按目标软件调整端口
# 4. 端口占用检查
PORT=3080
if command -v ss >/dev/null 2>&1; then
  if ss -ltn 2>/dev/null | grep -q ":${PORT} "; then
    fail "端口 ${PORT} 已被占用"
  else
    pass "端口 ${PORT} 空闲"
  fi
elif command -v netstat >/dev/null 2>&1; then
  if netstat -ltn 2>/dev/null | grep -q ":${PORT} "; then
    fail "端口 ${PORT} 已被占用"
  else
    pass "端口 ${PORT} 空闲"
  fi
else
  warn "无 ss/netstat，跳过端口检查"
fi

# 5. 磁盘空间 >= 2GB（当前目录所在分区）
if command -v df >/dev/null 2>&1; then
  AVAIL_KB=$(df -Pk . 2>/dev/null | awk 'NR==2{print $4}')
  if [ "${AVAIL_KB:-0}" -ge 2097152 ] 2>/dev/null; then
    pass "磁盘可用空间充足 ($(( AVAIL_KB / 1048576 )) GB)"
  else
    fail "磁盘可用空间不足 2GB"
  fi
else
  warn "无 df，跳过磁盘检查"
fi

# 6. 出网连通性（可选，离线环境可注释掉）
if command -v curl >/dev/null 2>&1; then
  if curl -s -o /dev/null -m 5 https://github.com; then
    pass "出网连通（github.com 可达）"
  else
    warn "github.com 不可达，若需在线安装请检查网络或代理"
  fi
fi

if [ "$FAIL" -eq 1 ]; then
  echo "== 探测未通过，请先修复以上 [FAIL] 项 =="
  exit 1
fi
echo "== 探测全部通过 =="
