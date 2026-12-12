#!/bin/bash
set -Eeuo pipefail

cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp scripts/pool-migration-baseline.sh "$WORK/"
BASELINE="$WORK/identity-baseline.tsv"

OLD=$'SERIAL-A\tATA\tDISK-A'
NEW=$'SERIAL-B\tNVME\tDISK-B'
FULL="$OLD"$'\n'"$NEW"

cat > "$WORK/activation-preflight.sh" <<'MOCK'
#!/bin/bash
set -eu
[ "$1" = "--write-transition-baseline" ]
[ "${MOCK_PREFLIGHT_FAIL:-0}" = 0 ] || exit 1
printf '%s\n' "$MOCK_CANDIDATE" > "$2"
MOCK

cat > "$WORK/identity-baseline.sh" <<'MOCK'
#!/bin/bash
set -eu
[ "$1" = "--validate" ]
[ -s "$2" ]

if [ "${MOCK_INVALID:-0}" = 1 ] &&
   [[ "$2" == */candidate.tsv ]]; then
    exit 1
fi

if [ "${MOCK_FINAL_FAIL:-0}" = 1 ] &&
   [[ "$2" == */identity-baseline.tsv ]] &&
   grep -q SERIAL-B "$2"; then
    exit 1
fi
MOCK

PASS=0

check() {
    local label="$1"
    local expected_rc="$2"
    local candidate="$3"
    local expected_content="$4"
    local preflight_fail="${5:-0}"
    local invalid="${6:-0}"
    local final_fail="${7:-0}"
    local rc=0

    printf '%s\n' "$OLD" > "$BASELINE"

    MOCK_CANDIDATE="$candidate" \
    MOCK_PREFLIGHT_FAIL="$preflight_fail" \
    MOCK_INVALID="$invalid" \
    MOCK_FINAL_FAIL="$final_fail" \
        bash "$WORK/pool-migration-baseline.sh" \
        --extend > "$WORK/test.log" 2>&1 || rc=$?

    if [ "$rc" -ne "$expected_rc" ] ||
       [ "$(cat "$BASELINE")" != "$expected_content" ]; then
        echo "[FAIL] $label"
        cat "$WORK/test.log"
        exit 1
    fi

    echo "[PASS] $label"
    PASS=$((PASS+1))
}

check "Pool identity added" 0 "$FULL" "$FULL"

check "Existing baseline unchanged" 0 "$OLD" "$OLD"

check "Existing identity removal blocked" 1 "$NEW" "$OLD"

check "Existing identity modification blocked" 1 \
    $'SERIAL-A\tATA\tCHANGED-ID' "$OLD"

check "Preflight failure preserves baseline" 1 \
    "$FULL" "$OLD" 1

check "Invalid candidate rejected" 1 \
    "$FULL" "$OLD" 0 1

check "Final validation failure restores baseline" 1 \
    "$FULL" "$OLD" 0 0 1

printf '%s\n' "$FULL" > "$BASELINE"

MOCK_CANDIDATE="$FULL" \
    bash "$WORK/pool-migration-baseline.sh" \
    --extend > "$WORK/test.log" 2>&1

grep -qx BASELINE_ALREADY_COMPLETE "$WORK/test.log"
test "$(cat "$BASELINE")" = "$FULL"

echo "[PASS] Repeated extension is idempotent"
PASS=$((PASS+1))

echo "[PASS] $PASS/8 baseline extension tests"
