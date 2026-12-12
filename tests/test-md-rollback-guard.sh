#!/bin/bash
set -Eeuo pipefail

cd "$(dirname "$0")/.."

SOURCE="scripts/md-migration-transaction.sh"

GUARD="$(sed -n \
    '/^    # Never restore persistent MD metadata while MD is active\./,/^    fi$/p' \
    "$SOURCE")"

test -n "$GUARD"
grep -q 'ROLLBACK BLOCKED' <<< "$GUARD"

# Execute only the extracted guard with simulated MD status.
awk() {
    case "$2" in
        *mdState*) printf '%s\n' "$MOCK_STATE" ;;
        *mdResync*) printf '%s\n' "$MOCK_RESYNC" ;;
        *) return 1 ;;
    esac
}

guard_test() {
    local RC=42
    local ORIGINAL="/mock/super.dat"
    local RESUME_STATE="/mock/resume.state"
    eval "$GUARD"
    return 0
}

PASS=0

check() {
    local label="$1"
    local expected="$2"
    local MOCK_STATE="$3"
    local MOCK_RESYNC="$4"
    local actual=0

    guard_test >/dev/null 2>&1 || actual=$?

    if [ "$actual" -ne "$expected" ]; then
        echo "[FAIL] $label: expected=$expected actual=$actual"
        exit 1
    fi

    echo "[PASS] $label"
    PASS=$((PASS+1))
}

check "Stopped MD permits rollback" 0 STOPPED 0
check "Started MD blocks rollback" 42 STARTED 0
check "Active resync blocks rollback" 42 STOPPED 100
check "Unknown state blocks rollback" 42 UNKNOWN 0
check "Missing state blocks rollback" 42 "" 0
check "Missing resync blocks rollback" 42 STOPPED ""

echo "[PASS] $PASS/6 rollback guard tests"
