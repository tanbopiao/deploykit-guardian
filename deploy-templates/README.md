# deploy-templates — 通用部署三件套模板

从多条真实部署线（DeepSeek Harness、九问 Swarm 等）实战中沉淀出来的通用部署模板，
配套 `guardian` 装后守护使用。每套部署包由三个脚本组成：

| 脚本 | 职责 | 原则 |
| --- | --- | --- |
| `precheck.template.sh` | 部署前环境探测：操作系统、依赖版本、端口占用、磁盘余量 | 只探测，不改环境 |
| `deploy.template.sh` | 部署执行：幂等、断点续装、部署台账追加写 | `set -u -o pipefail`，失败即停 |
| `verify.template.sh` | 部署后验收：命令可用性、服务探活、人工确认项 | 不接触任何密钥 |

## 使用方法

1. 复制三个模板到你的部署包目录，去掉 `.template` 后缀。
2. 按目标软件修改标记为 `TODO` 的段落（依赖名称、版本要求、端口、服务探活地址）。
3. 依次执行 `precheck.sh` → `deploy.sh` → `verify.sh`，三步全绿才算部署完成。

## 实战要点（踩过的坑）

- npm 预发布版本必须显式指定 `@latest` 标签并使用官方源，否则可能装到 404 的 canary 版。
- venv 里可能缺 pip，部署脚本应先 `python -m ensurepip` 兜底。
- 管道会吞掉验收脚本的退出码，脚本头部必须加 `set -u -o pipefail`。
- 验收脚本永远不要读取或回显 API Key，密钥只应由使用者在应用界面内自行配置。

## License

MIT — 见仓库根目录 LICENSE。
