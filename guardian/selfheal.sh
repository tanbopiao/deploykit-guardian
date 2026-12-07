#!/usr/bin/env bash
# selfheal.sh — companion-service self-healing guardian (B2 extension).
#
# Capability provenance: distilled from upstream proposal #1665 (SoduWork,
# closed as "not planned" 2026-12-07). The real-world failure it guards
# against: a crash-looping companion service on a single-host deployment
# cascading into host-wide OOM and taking down the main service with it.
# Upstream declined to build a supervisor for companion services; the
# capability now lives here as a first-class, demo-able guardian feature.
#
# Design contract:
#   - bounded: restart attempts are capped (default 5). After the cap, the
#     circuit opens (fail-closed) and stays open until an explicit
#     `selfheal reset <name>` — no infinite crash loops, no resource cascade.
#   - backoff: exponential, base * 2^failures, capped at MAX_DELAY. The first
#     crash restarts immediately; each subsequent attempt waits longer.
#   - audit: every state transition (crash / restart / circuit_open /
#     recovered) is appended to audit.jsonl. The log is append-only and is
#     never truncated or rewritten.
#   - footprint: no persistent daemon, no inbound ports. Cron-driven one-shot
#     ticks (same model as the hourly heartbeat), one tick per minute.
#   - uninstall: `guardian.sh uninstall` removes the cron entry and state.
set -u

GUARDIAN_HOME="${GUARDIAN_HOME:-$HOME/.guardian}"
SELFHEAL_DIR="$GUARDIAN_HOME/selfheal"
SERVICES_DIR="$SELFHEAL_DIR/services"
AUDIT_LOG="$SELFHEAL_DIR/audit.jsonl"
LOG_FILE="$GUARDIAN_HOME/guardian.log"

MAX_ATTEMPTS="${GUARDIAN_SELFHEAL_MAX_ATTEMPTS:-5}"   # consecutive restarts before circuit opens
BASE_DELAY="${GUARDIAN_SELFHEAL_BASE_DELAY:-30}"      # seconds; doubles per failure
MAX_DELAY="${GUARDIAN_SELFHEAL_MAX_DELAY:-900}"       # seconds; backoff ceiling

now_iso() { date '+%Y-%m-%dT%H:%M:%S%z'; }
glog() { echo "[$(date '+%F %T')] selfheal: $*" >> "$LOG_FILE"; }

# audit: append one state transition to the append-only ledger, then mirror it
# to the guardian webhook (if configured). Payload carries service name, event
# and a short generic detail — never command output or file contents.
audit() { # $1=service $2=event $3=detail
  local payload
  payload=$(printf '{"ts":"%s","service":"%s","event":"%s","detail":"%s"}' \
    "$(now_iso)" "$1" "$2" "$(printf '%s' "${3:-}" | sed 's/"/\\"/g')")
  mkdir -p "$SELFHEAL_DIR"
  echo "$payload" >> "$AUDIT_LOG"
  glog "$1: $2 — ${3:-}"
  if [ -n "${GUARDIAN_WEBHOOK_URL:-}" ]; then
    curl -sfm 10 -o /dev/null -X POST -H "Content-Type: application/json" \
      --data "$payload" "$GUARDIAN_WEBHOOK_URL" 2>/dev/null || true
  fi
}

init_dirs() { mkdir -p "$SERVICES_DIR"; }

svc_state_get() { # $1=svcdir $2=file $3=default
  cat "$1/$2" 2>/dev/null || echo "$3"
}

# ---- add ----------------------------------------------------------------------
cmd_add() { # selfheal add <name> <start-command> [check-command]
  init_dirs
  local name="${1:-}"; [ -n "$name" ] || { echo "usage: selfheal add <name> <start-command> [check-command]"; exit 64; }
  shift
  local start_cmd="${1:-}"; [ -n "$start_cmd" ] || { echo "usage: selfheal add <name> <start-command> [check-command]"; exit 64; }
  shift || true
  local check_cmd="${1:-pgrep -f -- $name}"
  local d="$SERVICES_DIR/$name"
  [ ! -e "$d" ] || { echo "service already registered: $name"; exit 65; }
  mkdir -p "$d"
  printf '%s\n' "$start_cmd" > "$d/start.sh"
  printf '%s\n' "$check_cmd" > "$d/check.sh"
  chmod +x "$d/start.sh" "$d/check.sh"
  echo closed > "$d/circuit"
  echo 0 > "$d/failures"
  echo 0 > "$d/last_action"
  echo 0 > "$d/dead_seen"
  glog "service registered: $name"
  echo "registered: $name (max_attempts=$MAX_ATTEMPTS, base_delay=${BASE_DELAY}s, max_delay=${MAX_DELAY}s)"
}

# ---- tick (one supervision round, cron-invoked) --------------------------------
cmd_tick() {
  init_dirs
  local d name failures circuit dead_seen last delay now attempt
  for d in "$SERVICES_DIR"/*/; do
    [ -d "$d" ] || continue
    name="$(basename "$d")"
    [ -x "$d/check.sh" ] && [ -x "$d/start.sh" ] || continue
    failures="$(svc_state_get "$d" failures 0)"
    circuit="$(svc_state_get "$d" circuit closed)"
    dead_seen="$(svc_state_get "$d" dead_seen 0)"

    if bash "$d/check.sh" >/dev/null 2>&1; then
      if [ "$failures" -gt 0 ] || [ "$circuit" = "open" ]; then
        audit "$name" recovered "service alive again; failure counter reset"
        echo 0 > "$d/failures"; echo closed > "$d/circuit"; echo 0 > "$d/dead_seen"
      fi
      continue
    fi

    # dead
    if [ "$circuit" = "open" ]; then
      continue   # fail-closed: stay open until explicit reset (audited once at open)
    fi
    if [ "$dead_seen" != "1" ]; then
      audit "$name" crash "liveness check failed"
      echo 1 > "$d/dead_seen"
    fi
    now="$(date +%s)"
    last="$(svc_state_get "$d" last_action 0)"
    delay=$(( BASE_DELAY * (1 << failures) ))
    [ "$delay" -gt "$MAX_DELAY" ] && delay="$MAX_DELAY"
    if [ "$failures" -gt 0 ] && [ $((now - last)) -lt "$delay" ]; then
      continue   # inside backoff window: wait silently
    fi
    attempt=$((failures + 1))
    if [ "$attempt" -gt "$MAX_ATTEMPTS" ]; then
      echo open > "$d/circuit"
      audit "$name" circuit_open "attempt $attempt exceeds max attempts ($MAX_ATTEMPTS); manual reset required"
      continue
    fi
    audit "$name" restart "attempt $attempt/$MAX_ATTEMPTS (backoff ${delay}s)"
    bash "$d/start.sh" >> "$LOG_FILE" 2>&1 || true
    echo "$attempt" > "$d/failures"
    echo "$now" > "$d/last_action"
    echo 0 > "$d/dead_seen"
  done
}

# ---- cron install / remove ------------------------------------------------------
cmd_start() {
  init_dirs
  if [ "$(readlink -f "$0")" != "$SELFHEAL_DIR/selfheal.sh" ]; then
    cp -f "$(readlink -f "$0")" "$SELFHEAL_DIR/selfheal.sh"
  fi
  chmod +x "$SELFHEAL_DIR/selfheal.sh"
  local marker="# guardian-selfheal-cron"
  (crontab -l 2>/dev/null | grep -vF "$marker"; \
    echo "$marker"; \
    echo "* * * * * GUARDIAN_HOME=$GUARDIAN_HOME $SELFHEAL_DIR/selfheal.sh tick >/dev/null 2>&1") | crontab - 2>/dev/null || true
  glog "selfheal cron installed (every minute)"
  echo "selfheal started (every minute, outbound-only)"
}

cmd_stop() {
  (crontab -l 2>/dev/null | grep -vF "# guardian-selfheal-cron"; crontab -l 2>/dev/null | grep -vF "selfheal.sh tick") | crontab - 2>/dev/null || true
  glog "selfheal cron removed"
  echo "selfheal stopped"
}

# ---- status / reset / audit ------------------------------------------------------
cmd_status() {
  init_dirs
  local d name alive failures circuit
  printf '%-20s %-6s %-9s %-8s\n' "SERVICE" "ALIVE" "FAILURES" "CIRCUIT"
  for d in "$SERVICES_DIR"/*/; do
    [ -d "$d" ] || continue
    name="$(basename "$d")"
    if bash "$d/check.sh" >/dev/null 2>&1; then alive="yes"; else alive="no"; fi
    failures="$(svc_state_get "$d" failures 0)"
    circuit="$(svc_state_get "$d" circuit closed)"
    printf '%-20s %-6s %-9s %-8s\n' "$name" "$alive" "$failures" "$circuit"
  done
}

cmd_reset() { # selfheal reset <name>
  init_dirs
  local name="${1:-}" d="$SERVICES_DIR/${1:-}"
  [ -n "$name" ] && [ -d "$d" ] || { echo "usage: selfheal reset <name>"; exit 64; }
  echo 0 > "$d/failures"; echo closed > "$d/circuit"; echo 0 > "$d/dead_seen"; echo 0 > "$d/last_action"
  audit "$name" reset "circuit manually closed by operator"
  echo "reset: $name (circuit closed, counters zeroed)"
}

cmd_audit() { # selfheal audit [name]
  init_dirs
  [ -f "$AUDIT_LOG" ] || { echo "(no audit entries yet)"; return 0; }
  if [ -n "${1:-}" ]; then grep "\"service\":\"$1\"" "$AUDIT_LOG" || true; else cat "$AUDIT_LOG"; fi
}

# ---- entry -----------------------------------------------------------------------
case "${1:-}" in
  add)    shift; cmd_add "$@";;
  tick)   cmd_tick;;
  start)  cmd_start;;
  stop)   cmd_stop;;
  status) cmd_status;;
  reset)  shift; cmd_reset "$@";;
  audit)  shift; cmd_audit "$@";;
  *) cat <<'USAGE'
selfheal.sh — companion-service self-healing guardian (bounded restart + backoff + audit)
  add <name> <start-command> [check-command]   register a companion service
  tick                    run one supervision round (cron invokes this every minute)
  start|stop              install / remove the every-minute cron entry
  status                  one-line-per-service liveness and circuit table
  reset <name>            close an open circuit and zero counters (explicit human action)
  audit [name]            show the append-only audit ledger (optionally one service)
Env: GUARDIAN_HOME, GUARDIAN_WEBHOOK_URL,
     GUARDIAN_SELFHEAL_MAX_ATTEMPTS (default 5),
     GUARDIAN_SELFHEAL_BASE_DELAY (default 30s), GUARDIAN_SELFHEAL_MAX_DELAY (default 900s)
USAGE
    [ "${1:-}" = "help" ] || exit 64;;
esac
