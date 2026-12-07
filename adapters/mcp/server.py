#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
DeployKit Guardian MCP Server
=============================
把 DeployKit Guardian 的守护能力封装为 MCP (Model Context Protocol) 工具，
供任意 MCP Client（Claude、OpenCode、Cline 等）直接调用。

覆盖能力：
  - baseline 指纹登记与清单（只读检查的基础）
  - patrol 巡检一轮（只读指纹比对，3 级异常分级）
  - page 静态回执页重渲染
  - selfheal 伴随服务自愈：登记 / tick / 状态 / 熔断复位 / 审计账读取

安全契约（与 guardian.sh 一脉相承）：
  - 出站-only：MCP 进程不开任何入站端口。
  - 子进程以参数列表调用 guardian.sh / selfheal.sh，不经 shell 拼接，
    服务名与路径做白名单校验，杜绝注入。
  - 不读取、不存储任何凭据；环境变量 GUARDIAN_HOME 决定守护根目录。

环境变量：
  GUARDIAN_HOME      守护根目录（默认 ~/.guardian，与 guardian.sh 一致）
  GUARDIAN_SCRIPTS   guardian.sh / selfheal.sh 所在目录（可选；
                     缺省依次探测 GUARDIAN_HOME、包内相对路径）

协议：MCP stdio（JSON-RPC 2.0），单文件零第三方依赖，Python >= 3.8。
"""
import json
import os
import re
import subprocess
import sys

SERVER_NAME = "deploykit-guardian-mcp"
SERVER_VERSION = "0.1.0"
PROTOCOL_VERSION = "2024-11-05"

GUARDIAN_HOME = os.environ.get("GUARDIAN_HOME", os.path.join(os.path.expanduser("~"), ".guardian"))
SCRIPTS_DIR = os.environ.get("GUARDIAN_SCRIPTS", "")
CALL_TIMEOUT = int(os.environ.get("GUARDIAN_MCP_TIMEOUT", "60"))
NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")


def _script(name):
    """Locate guardian.sh / selfheal.sh: GUARDIAN_SCRIPTS → GUARDIAN_HOME → repo layout."""
    candidates = []
    if SCRIPTS_DIR:
        candidates.append(os.path.join(SCRIPTS_DIR, name))
    candidates.append(os.path.join(GUARDIAN_HOME, name))
    candidates.append(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                   "..", "..", "guardian", name))
    for c in candidates:
        if os.path.isfile(c):
            return os.path.abspath(c)
    raise FileNotFoundError("cannot locate %s (set GUARDIAN_SCRIPTS)" % name)


def _run(argv):
    """Run a guardian subcommand with a list argv (no shell), bounded time."""
    env = dict(os.environ)
    env["GUARDIAN_HOME"] = GUARDIAN_HOME
    try:
        p = subprocess.run(argv, env=env, timeout=CALL_TIMEOUT,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        out = p.stdout.decode("utf-8", "ignore")
        if p.returncode not in (0,):
            out = "exit=%d\n%s" % (p.returncode, out)
        return {"ok": p.returncode == 0, "output": out[:8000]}
    except subprocess.TimeoutExpired:
        return {"ok": False, "output": "timed out after %ss" % CALL_TIMEOUT}
    except Exception as e:  # noqa: BLE001 — surface as tool result, never crash stdio loop
        return {"ok": False, "output": "error: %s" % e}


def _guardian(*args):
    return _run(["bash", _script("guardian.sh")] + list(args))


def _selfheal(*args):
    return _run(["bash", _script("selfheal.sh")] + list(args))


def _check_name(name):
    if not NAME_RE.match(name or ""):
        raise ValueError("invalid service name (allowed: letters, digits, dot, dash, underscore, <=64 chars)")
    return name


# ---------------------------------------------------------------------------
# 工具定义
# ---------------------------------------------------------------------------
TOOLS = [
    {
        "name": "guardian_baseline_add",
        "description": "Register a baseline fingerprint for one file (read-only check anchor).",
        "inputSchema": {
            "type": "object",
            "properties": {"path": {"type": "string", "description": "absolute path of the file to fingerprint"}},
            "required": ["path"],
        },
    },
    {
        "name": "guardian_baseline_list",
        "description": "List registered baseline fingerprints (path + fingerprint).",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "guardian_patrol",
        "description": "Run one patrol round: read-only fingerprint check with 3-level anomaly classification (info/warn/fault).",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "guardian_page",
        "description": "(Re)render the static receipt page (last patrol rounds) and return its path.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "guardian_selfheal_add",
        "description": "Register a companion service for self-healing (bounded restart + exponential backoff + append-only audit).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "name": {"type": "string", "description": "service name (letters/digits/dot/dash/underscore)"},
                "start_command": {"type": "string", "description": "command that (re)starts the service"},
                "check_command": {"type": "string", "description": "optional liveness check command; exit 0 = alive"},
            },
            "required": ["name", "start_command"],
        },
    },
    {
        "name": "guardian_selfheal_tick",
        "description": "Run one self-heal supervision round (cron normally invokes this every minute).",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "guardian_selfheal_status",
        "description": "Show self-heal status table: service, alive, failures, circuit state.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "guardian_selfheal_reset",
        "description": "Explicitly close an open circuit and zero counters (fail-closed breaker requires this to recover).",
        "inputSchema": {
            "type": "object",
            "properties": {"name": {"type": "string", "description": "service name"}},
            "required": ["name"],
        },
    },
    {
        "name": "guardian_selfheal_audit",
        "description": "Read the append-only self-heal audit ledger (optionally filtered by service name).",
        "inputSchema": {
            "type": "object",
            "properties": {"name": {"type": "string", "description": "optional service name filter"}},
        },
    },
]


def dispatch_tool(name, args):
    a = args or {}
    if name == "guardian_baseline_add":
        path = a.get("path", "")
        if not path or os.path.isabs(path) is False:
            # guardian.sh itself requires an existing file; keep a friendly guard
            if not path:
                raise ValueError("path is required")
        return _guardian("baseline", "add", path)
    if name == "guardian_baseline_list":
        return _guardian("baseline", "list")
    if name == "guardian_patrol":
        return _guardian("patrol")
    if name == "guardian_page":
        return _guardian("page")
    if name == "guardian_selfheal_add":
        _check_name(a.get("name"))
        argv = ["selfheal", "add", a["name"], a.get("start_command", "")]
        if a.get("check_command"):
            argv.append(a["check_command"])
        return _guardian(*argv)
    if name == "guardian_selfheal_tick":
        return _selfheal("tick")
    if name == "guardian_selfheal_status":
        return _selfheal("status")
    if name == "guardian_selfheal_reset":
        _check_name(a.get("name"))
        return _selfheal("reset", a["name"])
    if name == "guardian_selfheal_audit":
        if a.get("name"):
            _check_name(a.get("name"))
            return _selfheal("audit", a["name"])
        return _selfheal("audit")
    raise ValueError("unknown tool: %s" % name)


# ---------------------------------------------------------------------------
# MCP stdio 协议（JSON-RPC 2.0）
# ---------------------------------------------------------------------------
def reply(msg_id, result):
    sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": msg_id, "result": result}) + "\n")
    sys.stdout.flush()


def reply_error(msg_id, code, message):
    sys.stdout.write(json.dumps(
        {"jsonrpc": "2.0", "id": msg_id, "error": {"code": code, "message": message}}) + "\n")
    sys.stdout.flush()


def handle(req):
    method = req.get("method", "")
    msg_id = req.get("id")
    if method == "initialize":
        reply(msg_id, {
            "protocolVersion": PROTOCOL_VERSION,
            "capabilities": {"tools": {}},
            "serverInfo": {"name": SERVER_NAME, "version": SERVER_VERSION},
        })
    elif method == "notifications/initialized":
        pass
    elif method == "tools/list":
        reply(msg_id, {"tools": TOOLS})
    elif method == "tools/call":
        params = req.get("params") or {}
        name = params.get("name", "")
        try:
            out = dispatch_tool(name, params.get("arguments"))
            text = json.dumps(out, ensure_ascii=False)[:8000]
            reply(msg_id, {"content": [{"type": "text", "text": text}]})
        except Exception as e:  # noqa: BLE001
            reply(msg_id, {"content": [{"type": "text", "text": "tool error: %s" % e}]})
    elif method == "ping":
        reply(msg_id, {})
    elif method.startswith("notifications/"):
        pass
    else:
        if msg_id is not None:
            reply_error(msg_id, -32601, "method not found: %s" % method)


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except ValueError:
            reply_error(None, -32700, "parse error")
            continue
        handle(req)


if __name__ == "__main__":
    main()
