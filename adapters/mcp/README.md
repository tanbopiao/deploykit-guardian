# MCP 适配（任意支持 MCP 的客户端）

把 DeployKit Guardian 的守护能力封装为 MCP (Model Context Protocol) 工具，
供 Claude、OpenCode、Cline 等任意 MCP Client 直接调用。

- 传输：stdio（JSON-RPC 2.0），单文件零第三方依赖（纯标准库，Python >= 3.8）。
- 实现：`server.py`；PyPI 包名 `deploykit-guardian-mcp`，入口命令 `deploykit-guardian-mcp`。
- 安全契约：出站-only、不开入站端口；子进程以参数列表调用 `guardian.sh` /
  `selfheal.sh`（不经 shell 拼接，服务名白名单校验）；不读取、不存储任何凭据。

## 暴露的工具（9 个）

| 工具 | 说明 |
|---|---|
| `guardian_baseline_add` | 为一个文件登记基线指纹 |
| `guardian_baseline_list` | 列出已登记的基线指纹 |
| `guardian_patrol` | 巡检一轮（只读指纹比对，3 级异常分级） |
| `guardian_page` | （重）渲染静态回执页 |
| `guardian_selfheal_add` | 登记伴随服务自愈（有界重启＋指数退避＋只增审计） |
| `guardian_selfheal_tick` | 跑一轮自愈监督（cron 每分钟调用的同一入口） |
| `guardian_selfheal_status` | 自愈状态表（存活/失败计数/熔断状态） |
| `guardian_selfheal_reset` | 显式闭合熔断并清零计数（fail-closed 须显式复位） |
| `guardian_selfheal_audit` | 读取只增审计账（可按服务名过滤） |

## 快速开始

```sh
# 方式一：从源码直接起
python3 adapters/mcp/server.py

# 方式二：PyPI 安装后起
pip install deploykit-guardian-mcp
deploykit-guardian-mcp
```

MCP Client 配置示例（Claude Desktop / Cline 等）：

```json
{
  "mcpServers": {
    "deploykit-guardian": {
      "command": "deploykit-guardian-mcp",
      "env": { "GUARDIAN_HOME": "~/.guardian" }
    }
  }
}
```

环境变量：
- `GUARDIAN_HOME`：守护根目录（默认 `~/.guardian`，与 guardian.sh 一致）。
- `GUARDIAN_SCRIPTS`：`guardian.sh` / `selfheal.sh` 所在目录（可选；缺省依次探测
  `GUARDIAN_HOME`、包内相对路径）。
- `GUARDIAN_MCP_TIMEOUT`：单次工具调用超时秒数（默认 60）。

## 验收

`tests/test_mcp_server.sh`（33 项检查）：真实 stdio 起进程，initialize →
tools/list → tools/call 全链路，覆盖基线登记/巡检/自愈登记、tick、状态、
复位、审计账读取，以及注入式服务名拒绝与 `GUARDIAN_HOME` 状态隔离。
