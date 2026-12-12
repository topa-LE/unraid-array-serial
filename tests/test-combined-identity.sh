#!/bin/bash
set -Eeuo pipefail

cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

BASE="$WORK/scripts"
mkdir -p "$BASE"

cp scripts/identity-baseline.sh "$BASE/"

sed -n \
    '/^combined_identity_candidate() (/,/^)/p' \
    scripts/unraid-orchestrator.sh > "$WORK/function.sh"

bash -n "$WORK/function.sh"
source "$WORK/function.sh"

cat > "$BASE/migrate-pool-ids.sh" <<'MOCK'
#!/bin/bash
set -eu

: > "$POOL_MIGRATION_PLAN_FILE"

case "${MOCK_POOL:-normal}" in
    normal)
        printf 'SERIAL-B\tNVME\tDISK-B\n'
        ;;
    empty)
        ;;
    duplicate-hw)
        printf 'SERIAL-A\tNVME\tDISK-B\n'
        ;;
    duplicate-id)
        printf 'SERIAL-B\tNVME\tDISK-A\n'
        ;;
    fail)
        printf 'SERIAL-B\tNVME\tDISK-B\n'
        exit 1
        ;;
esac > "$POOL_IDENTITY_EXPORT_FILE"
MOCK

PLAN="$WORK/array-plan.tsv"
OUT="$WORK/candidate.tsv"

printf 'disk1\t1\tOLD-A\tSERIAL-A\tDISK-A\tATA\n' \
    > "$PLAN"

cp "$PLAN" "$WORK/original-plan"

combined_identity_candidate "$PLAN" "$OUT"

test "$(wc -l < "$OUT")" -eq 2
grep -Fxq $'SERIAL-A\tATA\tDISK-A' "$OUT"
grep -Fxq $'SERIAL-B\tNVME\tDISK-B' "$OUT"
echo "[PASS] Array and NVMe pool identities combined"

cp "$OUT" "$WORK/original-candidate"

if combined_identity_candidate "$PLAN" "$OUT"; then
    exit 1
fi

cmp "$OUT" "$WORK/original-candidate"
echo "[PASS] Existing candidate protected"

rm "$OUT"

MOCK_POOL=empty combined_identity_candidate "$PLAN" "$OUT"
test "$(wc -l < "$OUT")" -eq 1
echo "[PASS] Array without pools supported"

rm "$OUT"

reject() {
    local label="$1"
    local mode="$2"
    local plan="$3"

    if MOCK_POOL="$mode" \
        combined_identity_candidate "$plan" "$OUT" \
        > "$WORK/reject.log" 2>&1; then
        echo "[FAIL] $label"
        exit 1
    fi

    test ! -e "$OUT"
    echo "[PASS] $label"
}

reject "Duplicate hardware serial blocked" \
    duplicate-hw "$PLAN"

reject "Duplicate project identity blocked" \
    duplicate-id "$PLAN"

reject "Failed pool preview blocked" \
    fail "$PLAN"

printf 'invalid-plan\n' > "$WORK/invalid.tsv"

reject "Malformed array plan blocked" \
    normal "$WORK/invalid.tsv"

: > "$WORK/empty.tsv"

reject "Empty array plan blocked" \
    normal "$WORK/empty.tsv"

cmp "$PLAN" "$WORK/original-plan"

echo "[PASS] 8/8 combined identity tests"
