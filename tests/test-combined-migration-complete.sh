#!/bin/bash
set -Eeuo pipefail
export LC_ALL=C

cd "$(dirname "$0")/.."
REPO="$PWD"
TEST_ROOT="$(mktemp -d)"
trap 'rm -rf "$TEST_ROOT"' EXIT

BASE="$TEST_ROOT/scripts"
BASELINE="$BASE/identity-baseline.tsv"
STATE="$BASE/combined-migration.state"
REF="combined-migration-20261212-100000-123"
DEST="$BASE/$REF"

export BASE BASELINE TEST_ROOT

mkdir -p "$BASE"

# Extract the actual completion function.
# Redirect only the production configuration paths.
python3 - "$REPO/scripts/unraid-orchestrator.sh" \
    "$TEST_ROOT/function.sh" "$TEST_ROOT" <<'PY'
from pathlib import Path
import sys

s = Path(sys.argv[1]).read_text()
start = s.index("combined_migration_complete() (")
end = s.index("\n)\n", start) + 3
f = s[start:end]

for old, new in {
    "/boot/config/pools": "/pools",
    "/boot/config/super.dat": "/super.dat",
    "/boot/config/disk.cfg": "/disk.cfg",
    "/var/local/emhttp/var.ini": "/var.ini",
    "/proc/mdstat": "/mdstat",
    "/proc/sys/kernel/random/boot_id": "/boot-id",
}.items():
    f = f.replace(old, sys.argv[3] + new)

Path(sys.argv[2]).write_text(f)
PY

source "$TEST_ROOT/function.sh"

sed -n '/^combined_migration_gate() {/,/^}/p' \
    "$REPO/scripts/unraid-orchestrator.sh" \
    > "$TEST_ROOT/gate.sh"

source "$TEST_ROOT/gate.sh"

for FUNCTION in combined_pool_checkpoint combined_pool_restore
do
    sed -n "/^${FUNCTION}() (/,/^)/p" \
        "$REPO/scripts/unraid-orchestrator.sh"
done > "$TEST_ROOT/recovery.sh"

source "$TEST_ROOT/recovery.sh"

cp "$REPO/scripts/identity-baseline.sh" "$BASE/"

cat > "$BASE/migrate-array-ids.sh" <<'MOCK'
#!/bin/bash
set -eu
cp "$TEST_ROOT/array-plan.tsv" "$BASE/migration-plan.tsv"
MOCK

cat > "$BASE/migrate-pool-ids.sh" <<'MOCK'
#!/bin/bash
set -eu
cp "$TEST_ROOT/pool-identities.tsv" "$POOL_IDENTITY_EXPORT_FILE"
cp "$TEST_ROOT/pool-plan.tsv" "$POOL_MIGRATION_PLAN_FILE"
MOCK

cat > "$BASE/pool-migration-transaction.sh" <<'MOCK'
#!/bin/bash
set -eu
test "${POOL_MIGRATION_WRITE_GATE:-}" = 1
touch "$TEST_ROOT/pool-write-attempted"
test ! -e "$TEST_ROOT/fail-pool"
printf 'diskId="NEW-NVME"\n' \
    > "$TEST_ROOT/pools/cache.cfg"
touch "$TEST_ROOT/pool-write-completed"
MOCK

cat > "$BASE/pool-migration-baseline.sh" <<'MOCK'
#!/bin/bash
set -eu
test "$1" = "--extend"
test ! -e "$TEST_ROOT/fail-extension"
cat "$TEST_ROOT/array-identities.tsv" \
    "$TEST_ROOT/pool-identities.tsv" > "$BASELINE"
MOCK

fixture() {
    rm -rf "$DEST"
    rm -f "$STATE" \
        "$BASE/md-migration-resume.state" \
        "$TEST_ROOT/pool-write-attempted" \
        "$TEST_ROOT/pool-write-completed" \
        "$TEST_ROOT/fail-pool" \
        "$TEST_ROOT/fail-extension"

    mkdir -p "$DEST" "$TEST_ROOT/pools"

    printf 'diskId="OLD-NVME"\n' \
        > "$TEST_ROOT/pools/cache.cfg"

    printf 'mock-super\n' > "$TEST_ROOT/super.dat"
    printf 'startArray="no"\n' > "$TEST_ROOT/disk.cfg"
    printf 'fsState="Stopped"\n' > "$TEST_ROOT/var.ini"
    printf 'mdState=STOPPED\nmdResync=0\n' > "$TEST_ROOT/mdstat"

    printf '22222222-2222-4222-8222-222222222222\n' > "$TEST_ROOT/boot-id"

    printf '%s\n' "$REF" > "$STATE"

    printf 'SERIAL-A\tATA\tDISK-A\n' \
        > "$TEST_ROOT/array-identities.tsv"

    printf 'SERIAL-B\tNVME\tPOOL-B\n' \
        > "$TEST_ROOT/pool-identities.tsv"

    printf 'disk1\t1\tDISK-A\tSERIAL-A\tDISK-A\tATA\n' \
        > "$TEST_ROOT/array-plan.tsv"

    printf 'mock-pool-plan\n' > "$TEST_ROOT/pool-plan.tsv"

    cp "$TEST_ROOT/array-identities.tsv" "$BASELINE"
    cp "$TEST_ROOT/super.dat" "$DEST/super.dat"

    cat "$TEST_ROOT/array-identities.tsv" \
        "$TEST_ROOT/pool-identities.tsv" \
        > "$DEST/target-baseline.tsv"

    (
        cd "$DEST"
        sha256sum super.dat > SHA256SUMS
        sha256sum target-baseline.tsv > target-baseline.sha256
    )

    touch "$DEST/BACKUP_COMPLETE"
}

run_complete() {
    combined_migration_complete > "$TEST_ROOT/result.log" 2>&1
}

reject() {
    local LABEL="$1"
    if run_complete; then
        cat "$TEST_ROOT/result.log"
        echo "[FAIL] $LABEL"
        exit 1
    fi

    test -f "$STATE"
    echo "[PASS] $LABEL"
}

fixture
run_complete || {
    cat "$TEST_ROOT/result.log"
    exit 1
}
test -f "$TEST_ROOT/pool-write-completed"
cmp "$BASELINE" "$DEST/target-baseline.tsv"
test -f "$STATE"
test -f "$DEST/identities-complete.sha256"
test -f "$DEST/pool-checkpoint/CHECKPOINT_COMPLETE"
grep -Fxq 'diskId="NEW-NVME"' "$TEST_ROOT/pools/cache.cfg"
cmp "$TEST_ROOT/super.dat" "$DEST/super.dat"
echo "[PASS] Combined completion succeeds"

fixture
: > "$TEST_ROOT/pool-plan.tsv"
run_complete
test ! -e "$TEST_ROOT/pool-write-attempted"
echo "[PASS] Already normalized pool skips writes"

fixture
printf 'OTHER\tNVME\tOTHER-POOL\n' \
    > "$TEST_ROOT/pool-identities.tsv"
reject "Unexpected pool identity rejected"
test ! -e "$TEST_ROOT/pool-write-attempted"

fixture
touch "$BASE/md-migration-resume.state"
reject "Pending MD migration blocks completion"
test ! -e "$TEST_ROOT/pool-write-attempted"

fixture
printf 'corrupted\n' >> "$DEST/super.dat"
reject "Corrupted backup blocks completion"
test ! -e "$TEST_ROOT/pool-write-attempted"

fixture
touch "$TEST_ROOT/fail-pool"
reject "Pool transaction failure retains state"
grep -Fxq 'diskId="OLD-NVME"' "$TEST_ROOT/pools/cache.cfg"
test ! -e "$DEST/identities-complete.sha256"
cmp "$TEST_ROOT/super.dat" "$DEST/super.dat"
test ! -e "$TEST_ROOT/pool-write-completed"
cmp "$BASELINE" "$TEST_ROOT/array-identities.tsv"

fixture
touch "$TEST_ROOT/fail-extension"
reject "Baseline extension failure retains state"
test -f "$TEST_ROOT/pool-write-completed"

grep -Fxq 'diskId="OLD-NVME"' "$TEST_ROOT/pools/cache.cfg"
cmp "$BASELINE" "$TEST_ROOT/array-identities.tsv"
cmp "$TEST_ROOT/super.dat" "$DEST/super.dat"

test -f "$DEST/pool-checkpoint/CHECKPOINT_COMPLETE"
test ! -e "$DEST/identities-complete.sha256"

grep -Fq 'POOL_CHECKPOINT_RESTORED' "$TEST_ROOT/result.log"
echo "[PASS] Integrated rollback verified byte-identically"

fixture
printf 'disk1\t1\tOLD-A\tSERIAL-A\tDISK-A\tATA\n' \
    > "$TEST_ROOT/array-plan.tsv"
reject "Unmigrated array identity blocks pool writes"
test ! -e "$TEST_ROOT/pool-write-attempted"

fixture
printf 'mdState=STARTED\nmdResync=0\n' > "$TEST_ROOT/mdstat"
reject "Started array blocks completion"
test ! -e "$TEST_ROOT/pool-write-attempted"

echo "[PASS] 9/9 completion integration tests"
