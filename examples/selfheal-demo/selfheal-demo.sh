#!/usr/bin/env bash
# selfheal-demo.sh — 3-minute demo of the companion-service self-healing guardian.
# Scenario (from the real-world failure behind upstream proposal #1665):
# a companion service crash-loops; the guardian restarts it with exponential
# backoff, keeps an append-only audit trail, and opens a circuit instead of
# looping forever when the failure persists.
#
# Run: bash examples/selfheal-demo/selfheal-demo.sh
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
G="$SCRIPT_DIR/guardian/guardian.sh"
TH="$(mktemp -d /tmp/selfheal-demo-XXXX)"
export GUARDIAN_HOME="$TH/home"
# demo-tuned knobs: fast backoff, low attempt cap so the circuit opens on screen
export GUARDIAN_SELFHEAL_BASE_DELAY=2
export GUARDIAN_SELFHEAL_MAX_DELAY=8
export GUARDIAN_SELFHEAL_MAX_ATTEMPTS=3
cleanup() { rm -rf "$TH"; }
trap cleanup EXIT

echo "== 1. a flaky companion service: crashes twice, then stays up =="
cat > "$TH/flaky-count" <<'EOF'
0
EOF
cat > "$TH/start-flaky.sh" <<EOF
#!/usr/bin/env bash
n=\$((\$(cat "$TH/flaky-count") + 1)); echo "\$n" > "$TH/flaky-count"
[ "\$n" -ge 3 ] && touch "$TH/alive"   # recovers on the 3rd start
exit 0
EOF
chmod +x "$TH/start-flaky.sh"
"$G" selfheal add flaky-demo "$TH/start-flaky.sh" "[ -f $TH/alive ]"

echo; echo "== 2. supervision rounds (tick = what cron runs every minute) =="
for i in 1 2 3 4 5 6; do
  "$G" selfheal tick
  echo "--- after tick $i:"; "$G" selfheal status
  sleep 2
done

echo; echo "== 3. the audit trail (append-only) =="
"$G" selfheal audit flaky-demo

echo; echo "== 4. a service that never comes back: the circuit opens =="
cat > "$TH/start-dead.sh" <<'EOF'
#!/usr/bin/env bash
exit 1   # never recovers
EOF
chmod +x "$TH/start-dead.sh"
"$G" selfheal add dead-demo "$TH/start-dead.sh" "false"
# attempts: t0 (immediate), t4 (delay 4s), t12 (delay capped 8s); the 4th
# attempt exceeds the cap -> circuit opens around t20
for i in $(seq 1 11); do "$G" selfheal tick; sleep 2; done
"$G" selfheal status
echo "--- audit:"; "$G" selfheal audit dead-demo
echo "--- further ticks do nothing while the circuit is open (fail-closed):"
"$G" selfheal tick; "$G" selfheal tick
"$G" selfheal audit dead-demo | grep -c circuit_open | xargs -I{} echo "circuit_open events: {} (exactly 1 — no loop)"

echo; echo "== 5. operator reset closes the circuit explicitly =="
"$G" selfheal reset dead-demo
"$G" selfheal status
echo
echo "Demo complete. State under $GUARDIAN_HOME (removed on exit)."
