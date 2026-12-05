#!/usr/bin/env bash
# 通用部署执行模板（幂等、断点续装、台账追加写）
# 用法: bash deploy.sh
# 纪律: set -u -o pipefail 必须保留——管道会吞掉退出码，导致失败被误判为成功
set -u -o pipefail

APP="your-app"                 # TODO: 目标软件标识
APP_VERSION="1.0.0"            # TODO: 目标版本
INSTALL_DIR="$HOME/.${APP}"
LEDGER="./deploy-log.txt"

log() { echo "[$(date -u '+%Y-%m-%d %H:%M:%S UTC')] $*" | tee -a "$LEDGER"; }

log "== 开始部署 ${APP} ${APP_VERSION} =="

# 1. 部署前必须先跑探测
if [ ! -f ./precheck.sh ]; then
  log "[ABORT] 未找到 precheck.sh，请先完成环境探测"
  exit 1
fi

# 2. 幂等检查：已装且版本一致则跳过
if [ -x "${INSTALL_DIR}/bin/${APP}" ] && "${INSTALL_DIR}/bin/${APP}" --version 2>/dev/null | grep -q "${APP_VERSION}"; then
  log "[SKIP] ${APP} ${APP_VERSION} 已安装，跳过"
else
  log "[RUN] 安装 ${APP} ${APP_VERSION} ..."
  # TODO: 替换为实际安装命令，示例:
  #   npm install -g "${APP}@latest" --registry=https://registry.npmjs.org/
  #   或 python3 -m venv "${INSTALL_DIR}/venv" && "${INSTALL_DIR}/venv/bin/pip" install ...
  # 注意: venv 缺 pip 时先执行 python3 -m ensurepip 兜底
  log "[DONE] 安装完成"
fi

# 3. 配置（不写入任何密钥；密钥由使用者在应用界面自行配置）
if [ ! -f "${INSTALL_DIR}/config.yaml" ]; then
  log "[RUN] 生成默认配置 ..."
  # TODO: 输出默认配置文件
  log "[DONE] 配置就绪"
else
  log "[SKIP] 配置已存在，不覆盖"
fi

# 4. 启动服务
log "[RUN] 启动服务 ..."
# TODO: 替换为实际启动命令，建议 nohup 后台运行并把输出重定向到日志文件
log "[DONE] 服务已启动"

log "== 部署完成，请执行 bash verify.sh 验收 =="
