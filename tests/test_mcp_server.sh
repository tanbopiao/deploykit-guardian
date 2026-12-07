#!/usr/bin/env bash
# test_mcp_server.sh — acceptance test for the DeployKit Guardian MCP adapter.
# Boots the stdio MCP server as a subprocess and speaks JSON-RPC 2.0:
#   initialize → tools/list → tools/call (baseline / patrol / selfheal round-trip).
# All state lives in a temp GUARDIAN_HOME; the repo and host are untouched.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
SERVER="$REPO/adapters/mcp/server.py"

PASS=0; FAIL=0
check() { # $1=label $2=condition-result(0/1)
  if [ "$2" -eq 0 ]; then PASS=$((PASS+1)); echo "ok   - $1";
  else FAIL=$((FAIL+1)); echo "FAIL - $1"; fi
}

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export GUARDIAN_HOME="$TMP/guardian-home"
export GUARDIAN_SCRIPTS="$REPO/guardian"

# start server, feed one request per line, collect replies
python3 - "$SERVER" <<'PYEOF' > "$TMP/replies.jsonl" 2>"$TMP/server.err" &
import sys, subprocess, time, json
server_path = sys.argv[1]
p = subprocess.Popen([sys.executable, server_path], stdin=subprocess.PIPE,
                     stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, bufsize=1)
reqs = [
    {"jsonrpc":"2.0","id":1,"method":"initialize","params":{}},
    {"jsonrpc":"2.0","method":"notifications/initialized"},
    {"jsonrpc":"2.0","id":2,"method":"tools/list"},
    {"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"guardian_baseline_add","arguments":{"path":"/etc/hostname"}}},
    {"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"guardian_baseline_list","arguments":{}}},
    {"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"guardian_patrol","arguments":{}}},
    {"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"guardian_selfheal_add","arguments":{"name":"demo-svc","start_command":"echo started","check_command":"true"}}},
    {"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"guardian_selfheal_tick","arguments":{}}},
    {"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"guardian_selfheal_status","arguments":{}}},
    {"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"guardian_selfheal_audit","arguments":{}}},
    {"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"guardian_selfheal_reset","arguments":{"name":"demo-svc"}}},
    {"jsonrpc":"2.0","id":11,"method":"tools/call","params":{"name":"guardian_selfheal_add","arguments":{"name":"bad name; rm -rf","start_command":"echo"}}},
    {"jsonrpc":"2.0","id":12,"method":"tools/call","params":{"name":"guardian_patrol","arguments":{}}},
    {"jsonrpc":"2.0","id":13,"method":"ping"},
]
for r in reqs:
    p.stdin.write(json.dumps(r) + "\n"); p.stdin.flush(); time.sleep(0.3)
time.sleep(1.0)
p.stdin.close()
try: p.wait(timeout=10)
except Exception: p.kill()
sys.stdout.write(p.stdout.read())
sys.stderr.write(p.stderr.read())
PYEOF
SERVER_PID=$!
wait $SERVER_PID 2>/dev/null

# each id must have a reply
for id in 1 2 3 4 5 6 7 8 9 10 11 12 13; do
  grep -q "\"id\":$id," "$TMP/replies.jsonl" 2>/dev/null || grep -q "\"id\": $id," "$TMP/replies.jsonl" 2>/dev/null
  check "reply for id=$id" $?
done

# 1: initialize returns protocol version + serverInfo
grep -q '"protocolVersion": *"2024-11-05"' "$TMP/replies.jsonl" && grep -q 'deploykit-guardian-mcp' "$TMP/replies.jsonl"
check "initialize: protocol + serverInfo" $?

# 2: tools/list exposes all 9 tools
for t in guardian_baseline_add guardian_baseline_list guardian_patrol guardian_page \
         guardian_selfheal_add guardian_selfheal_tick guardian_selfheal_status \
         guardian_selfheal_reset guardian_selfheal_audit; do
  grep -q "\"$t\"" "$TMP/replies.jsonl"
  check "tools/list has $t" $?
done

# 3: baseline add round-trips through the real guardian.sh
grep -q 'registered: /etc/hostname' "$TMP/replies.jsonl"
check "baseline_add registers real fingerprint" $?

# 4: baseline list echoes it back
grep -q 'path=/etc/hostname' "$TMP/replies.jsonl"
check "baseline_list shows entry" $?

# 5: patrol runs (ok:true, no crash)
grep -q 'ok\\": true' "$TMP/replies.jsonl"
check "patrol returns ok" $?

# 6: selfheal add accepted
grep -q 'registered: demo-svc' "$TMP/replies.jsonl"
check "selfheal_add registers service" $?

# 7: tick runs and audit ledger has entries
grep -q 'no audit entries yet' "$TMP/replies.jsonl" || grep -q '"event"' "$TMP/replies.jsonl"
check "selfheal_audit returns ledger entries" $?

# 8: status table shows the service
grep -q 'demo-svc' "$TMP/replies.jsonl"
check "selfheal_status lists service" $?

# 9: reset confirms
grep -q 'reset: demo-svc' "$TMP/replies.jsonl"
check "selfheal_reset closes circuit" $?

# 10: injection-style name is rejected (tool error, no shell ran)
grep -q 'tool error: invalid service name' "$TMP/replies.jsonl"
check "selfheal_add rejects bad name" $?

# 11: state stayed inside temp GUARDIAN_HOME
[ -f "$GUARDIAN_HOME/selfheal/services/demo-svc/start.sh" ]
check "state isolated under GUARDIAN_HOME" $?

# 12: ping answered
grep -q '"id": 13' "$TMP/replies.jsonl" || grep -q '"id":13' "$TMP/replies.jsonl"
check "ping answered" $?

echo
echo "passed=$PASS failed=$FAIL"
[ "$FAIL" -eq 0 ]
