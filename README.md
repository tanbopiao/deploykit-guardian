# DeployKit Guardian

> 保存网络锚点：[github.com/tanbopiao](https://github.com/tanbopiao)（网络枢纽）· [huodouai.com](https://huodouai.com)（维护者站点）· 对齐收编网络装修标准
**English** · [简体中文](README.zh-CN.md)

> One command to deploy. One guardian watching after it.

**Deploy once, guarded for life.**

DeployKit Guardian is an open-source **post-deploy guardian** for systems installed by one-click deploy kits. When the installer finishes, the real-world pain begins: who watches the system, how do you notice drift, what breaks silently. Guardian answers this: **the deployed system speaks for itself.**

- **B1 — One-click deploy kit** (included): fully scripted deploy with precheck, troubleshooting, snapshots and an append-only audit ledger.
- **B2 — Post-deploy guardian v0** (included): hourly heartbeat (outbound-only), read-only baseline fingerprint checks, 3-level anomaly classification, a static receipt page, and companion-service self-healing (bounded restart + exponential backoff + append-only audit).
- **B3 — Deploy archive market** (planned): public archive of deploy packages with environment fit and verification records.
- **B4 — Website deploy channel** (planned): drag-and-drop publishing for non-developers.


## Agent 一键接入

给智能体/Agent 用的最短路径：

```bash
# 1. 安装
git clone https://github.com/tanbopiao/deploykit-guardian.git && cd deploykit-guardian

# 2. 验证（从源码克隆本仓后）
# 见 README 快速开始
```

完整自装手册（环境确认 → 安装 → 接入方式 → 验证 → 常见问题）见 **[docs/agent-setup.md](docs/agent-setup.md)**。
## Quick start

```sh
# deploy (dry-run validates profile and pipeline)
./start.sh deploy profiles/codex.json --dry-run

# real deploy
./start.sh deploy profiles/codex.json

# register baseline fingerprints right after deploy
./start.sh guardian baseline add /opt/myapp/main.conf

# start hourly heartbeat + patrol (outbound-only)
./start.sh guardian heartbeat start

# view receipts
./start.sh guardian page   # open ~/.guardian/page/receipt.html
```

`start.sh` is a thin wrapper around the unified Python entry `start.py` (see
[Platform support](#platform-support)); the plain `bash start-auto-deploy.sh …`
and `guardian/guardian.sh …` paths remain fully valid and unchanged.

### Companion-service self-healing

Guardian can also *act*, within strict bounds: register a companion service
(the sidecar services that one-click deploys tend to accumulate) and it will
restart it when it dies — with a capped number of attempts, exponential
backoff, and an append-only audit trail. When attempts run out, the circuit
opens (fail-closed) instead of looping forever; an explicit `selfheal reset`
by the operator closes it again.

```sh
# register a companion service: start command + liveness check
./start.sh guardian selfheal add my-sidecar "systemctl start my-sidecar" "systemctl is-active --quiet my-sidecar"

# supervision runs one tick per minute (cron, outbound-only, no daemon)
./start.sh guardian selfheal start

# inspect state and the audit trail
./start.sh guardian selfheal status
./start.sh guardian selfheal audit
```

A runnable walkthrough (a flaky service that recovers, and one that never
does — the circuit opens) lives in
[examples/selfheal-demo](examples/selfheal-demo/selfheal-demo.sh).

### MCP adapter

All guardian capabilities are also exposed as an MCP (Model Context Protocol)
server — 9 tools over stdio, single-file, pure stdlib — so any MCP client
(Claude, OpenCode, Cline, …) can drive baseline fingerprints, patrol, the
receipt page and self-healing directly. See
[adapters/mcp/README.md](adapters/mcp/README.md); install with
`pip install deploykit-guardian-mcp`.

## Proven in the field

The same pipeline has been run end-to-end against three mainstream open-source
AI projects (2026-12-05, real runs, not simulations):

| Target | Result |
| --- | --- |
| DeepSeek Harness (DSH) 0.2.2-rc.5 | precheck → install → security baseline → acceptance: all PASS |
| Jiuwen Swarm (九问) 0.1.23 | SDK install + smoke check passed |
| SoduWork (mainline commit `405c26c`, 2026-12-05) | full pipeline green: precheck → deploy → baseline 0 FAIL → acceptance 5/5 |

These records correspond to the pinned versions above; the experience pack's
deploy scripts default to the tested versions, so breaking changes in newer
upstream releases do not affect reproduction at the pinned versions.
Re-checked on 2026-12-20: after the Jiuwen Swarm 0.1.23 stable release, a clean
environment end-to-end rerun passed (precheck → install → security baseline →
acceptance all green) and the experience pack's pinned version was bumped to
0.1.23; DSH (npm latest) remains at the tested version.

The one-command experience flow that produced these runs lives in
[ai-deploy-suite](https://github.com/tanbopiao/ai-deploy-suite) — clone it and
run `bash experience.sh <dsh|jiuwen|soduwork>` to reproduce the same path on
your own machine.

## Platform support

| Feature | Linux | macOS | Windows native | WSL2 |
| --- | --- | --- | --- | --- |
| B1 deploy pipeline | ✅ (bash, original path) | ✅ | via WSL2 (`start.py deploy` delegates automatically when WSL2 is present) | ✅ |
| B2 guardian core | ✅ cron heartbeat | ✅ cron heartbeat (default) | — | ✅ cron heartbeat |
| B2 guardian native scheduling | — | optional launchd adapter (`guardian/adapters/macos/`) | ✅ schtasks hourly task (`guardian/adapters/windows/guardian.ps1`) | — |
| Receipt page, patrol, clean uninstall | ✅ | ✅ | ✅ | ✅ |
| Entry point | `start.sh` / `start.command` | `start.sh` / `start.command` (double-click friendly) | `start.cmd` (calls `start.py`, delegates guardian to the PowerShell adapter) | `start.sh` |

All platforms share the same design guarantees: outbound-only, read-only
patrol, fingerprints only (never file contents), one-command clean uninstall
(`start.py guardian uninstall` / `guardian.ps1 uninstall`). Platform
differences (scheduling, hashing tool, outbound request) are confined to
[`guardian/adapters/`](guardian/adapters/README.md).

## Design guarantees (v0)

| Guarantee | How |
| --- | --- |
| Outbound-only | Guardian never opens inbound ports; heartbeat and webhook are client-side POSTs |
| Read-only checks | Patrol compares fingerprints; it never rewrites the guarded system |
| Drift is recorded, not repaired | Auto-repair is out of scope for v0 (see ROADMAP) |
| Clean uninstall | `guardian.sh uninstall` removes cron entry and all files in one command |
| Privacy | Receipts and webhooks carry fingerprints only, never file contents |

## Guardian levels

- `info` — all registered baselines match
- `warn` — drift detected (content changed)
- `fault` — baseline file removed (or check script failure escalated)

## Deployment archive (B3)

Every automated deploy is recorded in an append-only local ledger. One command
turns it into a public, static archive — a JSON ledger plus a single-file HTML
page showing package ID, environment profile, verification status and SHA-256
fingerprint. Customer content and absolute paths never leave the ledger:

```sh
python3 modules/archive-market.py build --out ./archive
```

## Website deployment channel (B4)

For non-developers: a four-step wizard guide page (prepare zip → submit
request → automated deploy → verify receipt) plus an intake board showing
order ID, type and status. Customer notes never appear on the public board:

```sh
python3 modules/site-channel.py intake add --type static-site
python3 modules/site-channel.py board --out ./channel
python3 modules/site-channel.py guide --out ./channel
```

## Repository layout

```
├── start.py                # unified cross-platform entry (deploy / guardian)
├── start.sh                # POSIX thin wrapper (Linux / macOS / WSL2)
├── start.command           # macOS thin wrapper (double-click friendly)
├── start.cmd               # Windows thin wrapper
├── start-auto-deploy.sh    # B1 orchestrator (precheck → deploy → verify → ledger)
├── guardian/               # B2 post-deploy guardian v0
│   ├── guardian.sh         # heartbeat / patrol / page / uninstall (cron default)
│   └── adapters/           # platform adaptation layer (windows / macos)
├── lib/ modules/ profiles/ adapters/   # B1 modules (incl. archive-market.py, site-channel.py)
├── examples/               # worked examples
├── tests/                  # acceptance tests (sandbox e2e + entry dispatch)
├── docs/                   # install guide, design docs
└── ROADMAP.md              # B-series product line plan
```

## Status

- B1: shipped (v1.1), used in production deploys.
- B2: v0 implemented, sandbox acceptance passing (see `tests/e2e-run-*.log`).
- B3: v0 implemented, sandbox acceptance passing (13/13, `tests/test_archive_market.sh`).
- B4: v0 implemented, sandbox acceptance passing (13/13, `tests/test_site_channel.sh`).

## License

MIT — see [LICENSE](LICENSE).

## deploy-templates — 通用部署三件套模板

从多条真实部署线实战沉淀的通用部署模板：`precheck`（环境探测）→ `deploy`（幂等部署）→ `verify`（验收），
配套 `guardian` 装后守护使用。见 [deploy-templates/README.md](deploy-templates/README.md)。

## security-baseline — 服务器安全基线

私有化部署后的安全加固清单（HTTPS / 访问控制 / 限频 / 审计 / 备份），
配套 `baseline-check.sh` 一键只读体检。见 [security-baseline/README.md](security-baseline/README.md)。

<!-- PORTAL:START (auto portal links, do not remove) -->

---

<p align="center">
  🌐 <a href="https://www.huodouai.com">火斗云智AIOS · 官网</a> ｜
  🧩 <a href="https://www.modelscope.cn/profile/zongyuanroot">魔搭 · ModelScope</a> ｜
  🧭 <a href="https://github.com/tanbopiao#从这里开始--start-here">更多作品 · 门面导航</a>
</p>

<p align="center"><sub>Portal links auto-appended · 只增不覆盖 · Powered by 火斗云智AIOS</sub></p>
<!-- PORTAL:END -->


## Contact / 联系

- Email: [195162494@qq.com](mailto:195162494@qq.com)
- Website / 官网: [huodouai.com](https://www.huodouai.com)


## FAQ

**What is deploykit-guardian?**
DeployKit Guardian (deploykit-guardian) — DeployKit Guardian is an open-source post-deploy guardian for systems installed by one-click deploy kits. When the insta. It is an original work of the tanbopiao preservation network, aligned with the network's curation standard and actively maintained.

**Who maintains this repository?**
The [tanbopiao preservation network](https://github.com/tanbopiao) — maintainer site: [huodouai.com](https://huodouai.com).

**Is this part of a larger network?**
Yes. It belongs to the [tanbopiao preservation network](https://github.com/tanbopiao), whose curation standard this repository follows; see [huodouai.com](https://huodouai.com) for the maintainer site.
