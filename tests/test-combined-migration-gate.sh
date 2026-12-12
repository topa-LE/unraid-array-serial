#!/bin/bash
set -Eeuo pipefail

cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

sed -n '/^combined_migration_gate() {/,/^}/p' \
    scripts/unraid-orchestrator.sh > "$WORK/gate.sh"

source "$WORK/gate.sh"

fixture() {
    printf 'mdState=%s\nmdResync=%s\n' \
        "$1" "$2" > "$WORK/mdstat"
    printf 'startArray="%s"\r\n' \
        "$3" > "$WORK/disk.cfg"
    printf 'fsState="%s"\n' \
        "$4" > "$WORK/var.ini"
}

gate() {
    combined_migration_gate \
        "$WORK/mdstat" \
        "$WORK/disk.cfg" \
        "$WORK/var.ini"
}

reject() {
    local LABEL="$1"
    shift
    fixture "$@"

    if gate > "$WORK/result.log" 2>&1; then
        echo "[FAIL] $LABEL"
        exit 1
    fi

    echo "[PASS] $LABEL"
}

fixture STOPPED 0 no Stopped
gate
echo "[PASS] Safe stopped state accepted (CRLF supported)"

reject "Started array blocked" STARTED 0 no Stopped
reject "Active resync blocked" STOPPED 100 no Stopped
reject "Autostart enabled blocked" STOPPED 0 yes Stopped
reject "Started filesystem blocked" STOPPED 0 no Started
reject "Unknown MD state blocked" UNKNOWN 0 no Stopped
reject "Missing MD state blocked" "" 0 no Stopped
reject "Missing resync state blocked" STOPPED "" no Stopped
reject "Missing autostart blocked" STOPPED 0 "" Stopped
reject "Missing filesystem state blocked" STOPPED 0 no ""

echo "[PASS] 10/10 migration safety tests"
