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
ARCHIVE="$DEST/combined-migration.completed"

export BASE BASELINE TEST_ROOT

mkdir -p "$BASE"

python3 - "$REPO/scripts/unraid-orchestrator.sh" \
    "$TEST_ROOT/verify.sh" "$TEST_ROOT" <<'PY'
from pathlib import Path
import sys

s = Path(sys.argv[1]).read_text()
start = s.index("combined_migration_verify() (")
end = s.index("\n)\n", start) + 3
f = s[start:end]

for old, new in {
    "/boot/config/super.dat": "/super.dat",
    "/boot/config/disk.cfg": "/disk.cfg",
    "/var/local/emhttp/var.ini": "/var.ini",
    "/proc/mdstat": "/mdstat",
    "/proc/sys/kernel/random/boot_id": "/boot-id",
}.items():
    f = f.replace(old, sys.argv[3] + new)

Path(sys.argv[2]).write_text(f)
PY

source "$TEST_ROOT/verify.sh"

sed -n '/^combined_migration_gate() {/,/^}/p' \
    "$REPO/scripts/unraid-orchestrator.sh" \
    > "$TEST_ROOT/gate.sh"

source "$TEST_ROOT/gate.sh"

sed -n '/^combined_slot_verify() (/,/^)/p' \
    "$REPO/scripts/unraid-orchestrator.sh" \
    > "$TEST_ROOT/slots.sh"

source "$TEST_ROOT/slots.sh"

# Simulate the hardware-dependent flash interface.
combined_flash_verify() {
    cmp -s "$1" "$TEST_ROOT/current-flash.identity" &&
    test ! -e "$TEST_ROOT/fail-flash"
}


cp "$REPO/scripts/identity-baseline.sh" "$BASE/"

cat > "$BASE/activation-preflight.sh" <<'MOCK'
#!/bin/bash
set -eu
test ! -e "$TEST_ROOT/fail-activation"
MOCK

cat > "$BASE/migrate-pool-ids.sh" <<'MOCK'
#!/bin/bash
set -eu
cp "$TEST_ROOT/pool-plan.tsv" "$POOL_MIGRATION_PLAN_FILE"
cp "$TEST_ROOT/pool-identities.tsv" "$POOL_IDENTITY_EXPORT_FILE"
MOCK

fixture() {
    rm -rf "$DEST"

    rm -f "$STATE" \
        "$BASE/md-migration-resume.state" \
        "$TEST_ROOT/fail-activation"

    mkdir -p "$DEST"
    rm -f "$TEST_ROOT/fail-flash"

    printf 'ID_SERIAL=USB-TEST-FLASH\n' \
        > "$DEST/original-flash.identity"

    cp "$DEST/original-flash.identity" \
        "$TEST_ROOT/current-flash.identity"

    printf 'disk1\t1\tOLD-A\tSERIAL-A\tDISK-A\tATA\n' \
        > "$DEST/original-slot-plan.tsv"

    (
        cd "$DEST"
        sha256sum original-slot-plan.tsv original-flash.identity \
            > original-identities.sha256
    )


    printf 'array-metadata\n' > "$TEST_ROOT/super.dat"
    printf 'startArray="no"\n' > "$TEST_ROOT/disk.cfg"
    printf 'fsState="Stopped"\n' > "$TEST_ROOT/var.ini"
    printf 'mdState=STOPPED\nmdResync=0\ndiskId.1=DISK-A\n' \
        > "$TEST_ROOT/mdstat"

    printf '22222222-2222-4222-8222-222222222222\n' > "$TEST_ROOT/boot-id"

    printf '%s\n' "$REF" > "$STATE"

    printf 'SERIAL-A\tATA\tDISK-A\n' > "$BASELINE"
    printf 'SERIAL-B\tNVME\tPOOL-B\n' >> "$BASELINE"

    printf 'SERIAL-B\tNVME\tPOOL-B\n' \
        > "$TEST_ROOT/pool-identities.tsv"

    : > "$TEST_ROOT/pool-plan.tsv"

    cp "$BASELINE" "$DEST/target-baseline.tsv"
    cp "$TEST_ROOT/super.dat" "$DEST/super.dat"

    (
        cd "$DEST"
        sha256sum super.dat > SHA256SUMS
        sha256sum target-baseline.tsv > target-baseline.sha256
        printf '11111111-1111-4111-8111-111111111111\n' > completion-boot-id
        sha256sum target-baseline.tsv completion-boot-id > identities-complete.sha256
    )

    touch "$DEST/BACKUP_COMPLETE"
}

run_verify() {
    combined_migration_verify > "$TEST_ROOT/result.log" 2>&1
}

reject() {
    local LABEL="$1"

    if run_verify; then
        cat "$TEST_ROOT/result.log"
        echo "[FAIL] $LABEL"
        exit 1
    fi

    test -f "$STATE"
    echo "[PASS] $LABEL"
}

fixture
run_verify || {
    cat "$TEST_ROOT/result.log"
    exit 1
}

test ! -e "$STATE"
grep -Fxq "$REF" "$ARCHIVE"
cmp "$TEST_ROOT/super.dat" "$DEST/super.dat"
cmp "$BASELINE" "$DEST/target-baseline.tsv"

echo "[PASS] Valid migration archived without metadata changes"

fixture
touch "$BASE/md-migration-resume.state"
reject "Pending MD migration blocks verification"
test ! -e "$ARCHIVE"

fixture
rm "$DEST/identities-complete.sha256"
reject "Missing completion marker blocks verification"

fixture
printf 'corrupted\n' >> "$DEST/super.dat"
reject "Corrupted backup blocks verification"

fixture
printf 'corrupted\n' >> "$DEST/target-baseline.tsv"
reject "Corrupted target baseline blocks verification"

fixture
printf 'SERIAL-C\tATA\tDISK-C\n' >> "$BASELINE"
reject "Unexpected baseline identity blocks verification"

fixture
touch "$TEST_ROOT/fail-activation"
reject "Activation preflight failure retains state"

fixture
printf 'pending-pool-migration\n' > "$TEST_ROOT/pool-plan.tsv"
reject "Pending pool migration blocks archival"

fixture
printf 'mdState=STARTED\nmdResync=0\n' > "$TEST_ROOT/mdstat"
reject "Started array blocks verification"

fixture
printf 'existing-archive\n' > "$ARCHIVE"
reject "Existing archive cannot be overwritten"
grep -Fxq 'existing-archive' "$ARCHIVE"

fixture
cp "$DEST/completion-boot-id" "$TEST_ROOT/boot-id"
reject "Same boot identity blocks archival"

fixture
rm "$DEST/completion-boot-id"
reject "Missing completion boot identity rejected"

fixture
printf 'invalid-boot-id\n' > "$TEST_ROOT/boot-id"
reject "Invalid current boot identity rejected"

fixture
printf '33333333-3333-4333-8333-333333333333\n' \
    > "$DEST/completion-boot-id"
reject "Modified completion boot identity rejected"

fixture
sed -i 's/diskId.1=DISK-A/diskId.1=WRONG/' "$TEST_ROOT/mdstat"
reject "Unexpected slot identity blocks archival"

fixture
printf 'diskId.2=EXTRA\n' >> "$TEST_ROOT/mdstat"
reject "Unexpected occupied slot blocks archival"

fixture
printf 'ID_SERIAL=OTHER-FLASH\n' \
    > "$TEST_ROOT/current-flash.identity"
reject "Changed flash identity blocks archival"

fixture
touch "$TEST_ROOT/fail-flash"
reject "Flash runtime verification failure retains state"

fixture
printf 'corrupted\n' >> "$DEST/original-slot-plan.tsv"
reject "Modified slot snapshot rejected"

fixture
printf 'corrupted\n' >> "$DEST/original-flash.identity"
reject "Modified flash snapshot rejected"

echo "[PASS] 20/20 final verification tests"
