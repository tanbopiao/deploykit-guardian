#!/usr/bin/env bash
# test_selfheal.sh — acceptance test for the companion-service self-healing guardian
# Acceptance criteria:
#   1. crash detected and audited; restart executed with backoff
#   2. recovery audited; counters reset
#   3. persistent failure: bounded attempts, circuit opens exactly once (fail-closed)
#   4. explicit reset closes the circuit
#   5. audit log is append-only (never truncated)
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
G="$SCRIPT_DIR/guardian/guardian.sh"
TH="$(mktemp -d /tmp/selfheal-test-XXXX)"
export GUARDIAN_HOME="$TH/home"
export GUARDIAN_SELFHEAL_BASE_DELAY=1
export GUARDIAN_SELFHEAL_MAX_DELAY=4
export GUARDIAN_SELFHEAL_MAX_ATTEMPTS=2
PASS=0; FAIL=0
ok() { echo "PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "FAIL: $1"; FAIL=$((FAIL+1)); }
audit_has() { grep -q "\"service\":\"$1\",\"event\":\"$2\"" "$GUARDIAN_HOME/selfheal/audit.jsonl"; }
cleanup() { rm -rf "$TH"; }
trap cleanup EXIT

# --- fixture: flaky service, recovers on the 2nd start
echo 0 > "$TH/count"
cat > "$TH/start-flaky.sh" <<EOF
#!/usr/bin/env bash
n=\$((\$(cat "$TH/count") + 1)); echo "\$n" > "$TH/count"
[ "\$n" -ge 2 ] && touch "$TH/alive"
exit 0
EOF
chmod +x "$TH/start-flaky.sh"
"$G" selfheal add flaky "$TH/start-flaky.sh" "[ -f $TH/alive ]" >/dev/null && ok "add flaky" || bad "add flaky"

# --- 1. first tick: crash audited, immediate restart (attempt 1)
"$G" selfheal tick
audit_has flaky crash && ok "crash audited" || bad "crash audited"
audit_has flaky restart && ok "restart audited" || bad "restart audited"

# --- 2. backoff window: still dead, no second restart yet (delay = 1*2^1 = 2s)
sleep 0.2
"$G" selfheal tick
N=$(grep -c '"event":"restart"' "$GUARDIAN_HOME/selfheal/audit.jsonl" || true)
[ "$N" = "1" ] && ok "backoff window holds restart" || bad "backoff window holds restart (got $N)"

# --- 3. backoff expired: second restart, service comes alive
sleep 2.2
"$G" selfheal tick
[ -f "$TH/alive" ] && ok "service recovered after 2nd start" || bad "service recovered after 2nd start"

# --- 4. next tick: recovered audited, counters reset
"$G" selfheal tick
audit_has flaky recovered && ok "recovered audited" || bad "recovered audited"
S="$("$G" selfheal status)"
echo "$S" | grep -q "^flaky .*yes .*0 " && ok "status shows alive, 0 failures" || bad "status shows alive, 0 failures"

# --- 5. persistent failure: circuit opens after MAX_ATTEMPTS, exactly once
cat > "$TH/start-dead.sh" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$TH/start-dead.sh"
"$G" selfheal add dead "$TH/start-dead.sh" "false" >/dev/null
# attempt 1 immediate; failures=1 -> delay 2s; failures=2 -> delay 4s; then circuit opens
"$G" selfheal tick
sleep 2.2; "$G" selfheal tick
sleep 4.2; "$G" selfheal tick
audit_has dead circuit_open && ok "circuit_open audited" || bad "circuit_open audited"
N=$(grep -c '"service":"dead","event":"circuit_open"' "$GUARDIAN_HOME/selfheal/audit.jsonl" || true)
[ "$N" = "1" ] && ok "circuit opens exactly once (fail-closed)" || bad "circuit opens exactly once (got $N)"
N=$(grep -c '"service":"dead","event":"restart"' "$GUARDIAN_HOME/selfheal/audit.jsonl" || true)
[ "$N" = "2" ] && ok "restarts bounded by MAX_ATTEMPTS=2" || bad "restarts bounded (got $N)"

# --- 6. explicit reset closes the circuit
"$G" selfheal reset dead >/dev/null
S="$("$G" selfheal status)"
echo "$S" | grep -Eq '^dead[[:space:]]+no[[:space:]]+0[[:space:]]+closed' && ok "reset zeroes counters and closes circuit" || bad "reset zeroes counters"
audit_has dead reset && ok "reset audited" || bad "reset audited"

# --- 7. audit log append-only: entries never disappear
BEFORE=$(wc -l < "$GUARDIAN_HOME/selfheal/audit.jsonl")
"$G" selfheal tick
AFTER=$(wc -l < "$GUARDIAN_HOME/selfheal/audit.jsonl")
[ "$AFTER" -ge "$BEFORE" ] && ok "audit log append-only" || bad "audit log append-only"

echo
echo "selfheal acceptance: $PASS passed, $FAIL failed"
[ "$FAIL" = "0" ]
