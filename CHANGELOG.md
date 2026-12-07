# Changelog

All notable changes to this project will be documented in this file.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- MCP adapter `adapters/mcp/server.py` (PyPI: `deploykit-guardian-mcp`): the
  guardian toolkit as 9 MCP tools over stdio (baseline add/list, patrol, page,
  selfheal add/tick/status/reset/audit). Single-file, pure stdlib, JSON-RPC
  2.0; subprocess argv calls (no shell interpolation), service-name allowlist,
  no credentials read or stored. Acceptance test `tests/test_mcp_server.sh`
  (33 checks: initialize/tools-list/tools-call round-trip, injection-style
  name rejection, GUARDIAN_HOME isolation).
- B2 companion-service self-healing guardian: `guardian/selfheal.sh` (wired as
  `guardian.sh selfheal …`) — bounded restart (capped attempts, fail-closed
  circuit breaker requiring explicit `selfheal reset`), exponential backoff
  (base doubling per failure, capped), and an append-only audit ledger
  (`audit.jsonl`, never truncated). Cron-driven one-minute ticks, no daemon,
  no inbound ports; capability distilled from upstream proposal #1665
  (closed as not planned 2026-12-07).
- Runnable demo `examples/selfheal-demo/selfheal-demo.sh` (flaky service
  recovers; dead service trips the circuit exactly once).
- Acceptance test `tests/test_selfheal.sh` (13 checks: crash/restart/backoff
  window/recovery/circuit-open-exactly-once/bounded attempts/reset/append-only).

## [0.4.0] - 2026-11-20

### Added
- B4 website deployment channel v0: `modules/site-channel.py` — intake board
  (order IDs, type, status; customer notes never rendered) and a no-code
  wizard guide page for non-developers. Static build-time render, zero new
  server components; idempotent rebuild; torn tail lines tolerated.
- Acceptance test `tests/test_site_channel.sh` (13 checks: intake → board →
  status transition → leak tests → guide → idempotency).

## [0.3.0] - 2026-11-20

### Added
- B3 deployment-archive market v0: `modules/archive-market.py build` turns the
  append-only deploy ledger into a public static archive (JSON ledger +
  single-file HTML page). Public fields only — package ID, timestamp, mode,
  profile, package basename, SHA-256 fingerprint, status; customer content and
  absolute paths are dropped by construction. Idempotent rebuild; torn ledger
  tail lines never block the build.
- Acceptance test `tests/test_archive_market.sh` (13 checks: ledger → build →
  field shape → leak tests → idempotency → torn-line tolerance).

## [0.2.0] - 2026-11-20

### Added
- B2 post-deploy guardian v0: hourly heartbeat (outbound-only), read-only baseline
  fingerprint patrol, 3-level anomaly classification (info/warn/fault),
  static receipt page, one-command clean uninstall.
- Acceptance test `tests/test_guardian_e2e.sh` covering the full sandbox flow
  (baseline → patrol → drift → fault → page → uninstall).
- Cross-platform adaptation (ROADMAP item): unified Python entry `start.py`
  (auto-detects python3/python; subcommands `deploy` and `guardian`), with
  thin per-platform wrappers `start.sh` (POSIX), `start.command` (macOS,
  double-click friendly) and `start.cmd` (Windows). POSIX behavior is
  unchanged (delegates to `start-auto-deploy.sh` / `guardian/guardian.sh`).
- Guardian platform adapter layer `guardian/adapters/`: Windows native
  PowerShell adapter (`schtasks` hourly heartbeat, `Get-FileHash` SHA256
  patrol, `Invoke-WebRequest` outbound-only reporting, receipt page, clean
  uninstall — outbound-only, fingerprints only) and optional macOS launchd
  adapter; cron remains the default scheduler. Platform differences
  (scheduling, paths, hashing tool, outbound request) are confined to the
  adapters; core logic untouched.
- Entry dispatch test `tests/test_start_py_dispatch.sh` (POSIX dispatch is
  real-run; Windows adapter logic is verified under pwsh when available,
  otherwise marked SKIP — real-environment first run to be confirmed once).

### Changed
- Ledger webhook backend generalized: `LEDGER_WEBHOOK` (was vendor-specific).
- Docs: platform support matrix added to `docs/INSTALL.md` and both READMEs
  (Linux / macOS / Windows native / WSL2).

## [B1 v1.1] — 2026-11-05

### Added
- Deploy profile `deepseek-codex` (DeepSeek API via Codex).
- Customer onboarding quick-guide generation (verify command, common errors,
  support entry) auto-delivered after deploy.

### Changed
- Orchestrator hardening: fuse counter (3 consecutive failures → stop, human handoff).

## [B1 v1.0] — 2026-11-05

### Added
- Initial release: one-click deploy kit with precheck, env baseline,
  target deploy, API verify, snapshot backup, append-only audit ledger (JSONL + SHA256 receipts).
