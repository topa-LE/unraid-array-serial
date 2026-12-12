#!/bin/bash
set -Eeuo pipefail

cd "$(dirname "$0")/.."

SOURCE="scripts/pool-migration-transaction.sh"

GUARD="$(sed -n \
    '/^# POOL_RUNTIME_GATE$/,/^echo "OK: MD stopped, no active parity operation\."$/p' \
    "$SOURCE")"

test -n "$GUARD"
grep -q 'STOP: Pool migration requires stopped MD' <<< "$GUARD"

awk() {
    case "$2" in
        *mdState*) printf '%s\n' "$MOCK_STATE" ;;
        *mdResync*) printf '%s\n' "$MOCK_RESYNC" ;;
        *) return 1 ;;
    esac
}

PASS=0

check() {
    local label="$1"
    local expected="$2"
    local MOCK_STATE="$3"
    local MOCK_RESYNC="$4"
    local actual=0

    ( eval "$GUARD" ) >/dev/null 2>&1 || actual=$?

    if [ "$actual" -ne "$expected" ]; then
        echo "[FAIL] $label: expected=$expected actual=$actual"
        exit 1
    fi

    echo "[PASS] $label"
    PASS=$((PASS+1))
}

check "Stopped MD permits pool migration" 0 STOPPED 0
check "Started MD blocks pool migration" 1 STARTED 0
check "Active parity sync blocks migration" 1 STOPPED 100
check "Unknown MD state blocks migration" 1 UNKNOWN 0
check "Missing MD state blocks migration" 1 "" 0
check "Missing resync state blocks migration" 1 STOPPED ""

echo "[PASS] $PASS/6 pool runtime gate tests"
