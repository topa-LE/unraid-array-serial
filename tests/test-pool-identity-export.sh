#!/bin/bash
set -Eeuo pipefail

cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

SOURCE="scripts/migrate-pool-ids.sh"

SETUP="$(sed -n \
    '/^# Optional complete identity export/,/^if \[ -n "\$PLAN_FILE" \]; then/p' \
    "$SOURCE" | sed '$d')"

EXPORT="$(sed -n \
    '/^        if \[ -n "\$IDENTITY_EXPORT" \]; then/,/^        fi$/p' \
    "$SOURCE")"

test -n "$SETUP"
test -n "$EXPORT"

MODE=preview
PLAN_FILE="$WORK/plan.tsv"
POOL_IDENTITY_EXPORT_FILE="$WORK/identities.tsv"

eval "$SETUP"

test -f "$POOL_IDENTITY_EXPORT_FILE"
test "$(stat -c '%a' "$POOL_IDENTITY_EXPORT_FILE")" = 600
echo "[PASS] Private export file created"

MATCH_SHORT="SERIAL-A"
MATCH_SOURCE="NVME"
MATCH_NEW="DISK-A"
ALT="OLD-DISK-A"

eval "$EXPORT"

grep -Fxq $'SERIAL-A\tNVME\tDISK-A' "$IDENTITY_EXPORT"
echo "[PASS] Legacy pool identity exported"

MATCH_SHORT="SERIAL-B"
MATCH_SOURCE="ATA"
MATCH_NEW="DISK-B"
ALT="$MATCH_NEW"

eval "$EXPORT"

grep -Fxq $'SERIAL-B\tATA\tDISK-B' "$IDENTITY_EXPORT"
test "$(wc -l < "$IDENTITY_EXPORT")" -eq 2
echo "[PASS] Already normalized pool identity exported"

bash scripts/identity-baseline.sh \
    --validate "$IDENTITY_EXPORT" > "$WORK/validation.log"

grep -qx BASELINE_VALID "$WORK/validation.log"
echo "[PASS] Original baseline validator accepts export"

cp "$IDENTITY_EXPORT" "$WORK/original"

reject() {
    local label="$1"
    shift

    if ( "$@" ) > "$WORK/test.log" 2>&1; then
        echo "[FAIL] $label"
        exit 1
    fi

    cmp "$IDENTITY_EXPORT" "$WORK/original"
    echo "[PASS] $label"
}

MATCH_SOURCE="CACHE"
reject "Unsupported identity source rejected" eval "$EXPORT"

reject "Existing export cannot be overwritten" eval "$SETUP"

reject_apply() {
    MODE=apply
    POOL_IDENTITY_EXPORT_FILE="$WORK/apply.tsv"
    eval "$SETUP"
}

reject "Export in apply mode rejected" reject_apply
test ! -e "$WORK/apply.tsv"

reject_collision() {
    MODE=preview
    POOL_IDENTITY_EXPORT_FILE="$WORK/collision.tsv"
    PLAN_FILE="$POOL_IDENTITY_EXPORT_FILE"
    eval "$SETUP"
}

reject "Plan and export path collision rejected" reject_collision
test ! -e "$WORK/collision.tsv"

echo "[PASS] 8/8 pool identity export tests"
