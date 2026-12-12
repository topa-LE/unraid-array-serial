#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
source scripts/md-migration-finalize.sh

md_finalize_read() {
    case "$1" in
        mdState) echo "$STATE" ;;
        mdResync) echo "$RESYNC" ;;
        *) return 1 ;;
    esac
}

md_finalize_mounts_clear() {
    [ "$MOUNTED" = 0 ]
}

md_finalize_stop() {
    CALLS=$((CALLS + 1))
    [ "$STOP_FAIL" = 0 ] || return 1
    [ "$STUCK" = 1 ] || STATE=STOPPED
}

md_finalize_wait() {
    :
}

run_test() {
    local name="$1" expected="$2" expected_calls="$3"
    local result=0

    CALLS=0
    md_finalize >/dev/null || result=$?

    if [ "$result" = "$expected" ] &&
       [ "$CALLS" = "$expected_calls" ]; then
        echo "[PASS] $name"
    else
        echo "[FAIL] $name"
        exit 1
    fi
}

STATE=STARTED RESYNC=0 MOUNTED=0 STOP_FAIL=0 STUCK=0
run_test "Started MD safely stopped" 0 1

STATE=STOPPED
run_test "Already stopped - idempotent" 0 0

STATE=STARTED MOUNTED=1
run_test "Mounted filesystem blocks stop" 1 0

MOUNTED=0 RESYNC=1
run_test "Active parity sync blocks stop" 1 0

RESYNC=0 STATE=NEW_ARRAY
run_test "Unexpected state blocks stop" 1 0

STATE=STARTED STOP_FAIL=1
run_test "Stop command failure detected" 1 1

STOP_FAIL=0 STUCK=1
run_test "Stop timeout detected" 1 1

echo "[PASS] 7/7 simulated regression tests"
