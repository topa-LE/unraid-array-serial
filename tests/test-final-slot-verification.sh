#!/bin/bash
set -Eeuo pipefail
export LC_ALL=C

cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

sed -n '/^combined_slot_verify() (/,/^)/p' \
    scripts/unraid-orchestrator.sh > "$WORK/function.sh"

source "$WORK/function.sh"

PLAN="$WORK/plan.tsv"
MD="$WORK/mdstat"

printf 'parity\t0\tOLD-P\tSERIAL-P\tNEW-P\tATA\n' > "$PLAN"
printf 'disk1\t1\tOLD-A\tSERIAL-A\tNEW-A\tUSB_SAT\n' >> "$PLAN"

fixture() {
    printf 'diskId.0=NEW-P\n' > "$MD"
    printf 'diskId.1=NEW-A\n' >> "$MD"
    printf 'diskId.2=\n' >> "$MD"
}

reject() {
    if combined_slot_verify "$PLAN" "$MD"; then
        echo "[FAIL] $1"
        exit 1
    fi
    echo "[PASS] $1"
}

fixture
combined_slot_verify "$PLAN" "$MD"
echo "[PASS] Correct slots accepted"

fixture
sed -i 's/NEW-A/OLD-A/' "$MD"
reject "Legacy identity rejected"

fixture
printf 'diskId.0=NEW-A\ndiskId.1=NEW-P\n' > "$MD"
reject "Swapped slots rejected"

fixture
sed -i '/diskId.1=/d' "$MD"
reject "Missing slot rejected"

fixture
sed -i 's/diskId.2=/diskId.2=EXTRA/' "$MD"
reject "Unexpected occupied slot rejected"

fixture
printf 'diskId.1=NEW-A\n' >> "$MD"
reject "Duplicate MD slot rejected"

fixture
cp "$PLAN" "$WORK/original.tsv"
cat "$WORK/original.tsv" >> "$PLAN"
reject "Duplicate planned slots rejected"

: > "$PLAN"
reject "Empty slot plan rejected"

echo "[PASS] 8/8 final slot tests"
