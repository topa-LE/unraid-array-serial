#!/bin/bash
set -Eeuo pipefail
export LC_ALL=C

cd "$(dirname "$0")/.."

TEST_ROOT="$(mktemp -d)"
trap 'rm -rf "$TEST_ROOT"' EXIT

FILE="scripts/unraid-orchestrator.sh"

for FUNCTION in \
    combined_pool_checkpoint \
    combined_pool_restore
do
    sed -n "/^${FUNCTION}() (/,/^)/p" "$FILE"
done > "$TEST_ROOT/helpers.sh"

source "$TEST_ROOT/helpers.sh"

POOLS="$TEST_ROOT/pools"
BASELINE="$TEST_ROOT/baseline.tsv"
CHECKPOINT="$TEST_ROOT/checkpoint"

mkdir "$POOLS"

printf 'diskId="OLD-NVME"\n' > "$POOLS/cache.cfg"
printf 'diskId="OLD-SSD"\n' > "$POOLS/storage.cfg"
printf 'SERIAL-A\tATA\tDISK-A\n' > "$BASELINE"

printf 'new-array-metadata\n' > "$TEST_ROOT/super.dat"
cp "$TEST_ROOT/super.dat" "$TEST_ROOT/super.original"

combined_pool_checkpoint \
    "$POOLS" "$BASELINE" "$CHECKPOINT"

test -f "$CHECKPOINT/CHECKPOINT_COMPLETE"
echo "[PASS] Pool checkpoint created"

if combined_pool_checkpoint \
    "$POOLS" "$BASELINE" "$CHECKPOINT"; then
    exit 1
fi

echo "[PASS] Existing checkpoint protected"

printf 'diskId="NEW-NVME"\n' > "$POOLS/cache.cfg"
printf 'diskId="NEW-SSD"\n' > "$POOLS/storage.cfg"
printf 'changed-baseline\n' > "$BASELINE"

combined_pool_restore \
    "$POOLS" "$BASELINE" "$CHECKPOINT"

cmp "$POOLS/cache.cfg" "$CHECKPOINT/pools/cache.cfg"
cmp "$POOLS/storage.cfg" "$CHECKPOINT/pools/storage.cfg"
cmp "$BASELINE" "$CHECKPOINT/baseline.tsv"

echo "[PASS] Pool configuration and baseline restored"

cmp "$TEST_ROOT/super.dat" "$TEST_ROOT/super.original"
echo "[PASS] Array metadata unchanged"

touch "$POOLS/unexpected.cfg"

if combined_pool_restore \
    "$POOLS" "$BASELINE" "$CHECKPOINT"; then
    exit 1
fi

rm "$POOLS/unexpected.cfg"
echo "[PASS] Unexpected pool configuration rejected"

printf 'corrupted\n' >> "$CHECKPOINT/pools/cache.cfg"

if combined_pool_restore \
    "$POOLS" "$BASELINE" "$CHECKPOINT"; then
    exit 1
fi

grep -Fxq 'diskId="OLD-NVME"' "$POOLS/cache.cfg"
echo "[PASS] Corrupted checkpoint rejected"

echo "[PASS] 6/6 recovery tests"
