#!/bin/bash
set -Eeuo pipefail

cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

BASE="$WORK/array-serial"
GO="$WORK/go"
mkdir -p "$BASE"

sed -n \
    '/^flash_boot_hook_installieren() {/,/^}/p' \
    scripts/unraid-orchestrator.sh > "$WORK/function.sh"

grep -q '^flash_boot_hook_installieren() {' "$WORK/function.sh"
bash -n "$WORK/function.sh"
source "$WORK/function.sh"

HOOK="/bin/bash $BASE/install-flash-id.sh"
EMHTTP="/usr/local/sbin/emhttp &"

printf '#!/bin/bash\n%s\n' "$EMHTTP" > "$GO"
cp "$GO" "$WORK/original"

run_hook() {
    ( flash_boot_hook_installieren ) > "$WORK/test.log" 2>&1
}

run_hook
grep -Fxq "$HOOK" "$GO"
echo "[PASS] Flash hook installed"

HOOK_LINE="$(grep -Fnx "$HOOK" "$GO" | cut -d: -f1)"
EMHTTP_LINE="$(grep -Fnx "$EMHTTP" "$GO" | cut -d: -f1)"

test "$HOOK_LINE" -lt "$EMHTTP_LINE"
bash -n "$GO"
echo "[PASS] Flash hook precedes emhttp"

shopt -s nullglob
BACKUPS=("$GO".array-serial-flash-*.bak)
test "${#BACKUPS[@]}" -eq 1
cmp "$WORK/original" "${BACKUPS[0]}"
echo "[PASS] Original boot configuration backed up"

cp "$GO" "$WORK/installed"
run_hook
cmp "$GO" "$WORK/installed"
echo "[PASS] Repeated installation is idempotent"

reject() {
    local label="$1"

    cp "$GO" "$WORK/before"

    if run_hook; then
        echo "[FAIL] $label"
        exit 1
    fi

    cmp "$GO" "$WORK/before"
    echo "[PASS] $label"
}

printf '#!/bin/bash\n%s\n%s\n%s\n' \
    "$HOOK" "$HOOK" "$EMHTTP" > "$GO"

reject "Duplicate flash hooks rejected"

printf '#!/bin/bash\n' > "$GO"
reject "Missing emhttp rejected"

printf '#!/bin/bash\n%s\n%s\n' \
    "$EMHTTP" "$EMHTTP" > "$GO"

reject "Duplicate emhttp rejected"

printf '#!/bin/bash\nif\n%s\n' "$EMHTTP" > "$GO"
reject "Invalid boot syntax rejected"

printf '#!/bin/bash\n%s\n%s\n' \
    "$EMHTTP" "$HOOK" > "$GO"

reject "Existing flash hook after emhttp rejected"

printf '#!/bin/bash\n# %s\n%s\n' \
    "$HOOK" "$EMHTTP" > "$GO"

reject "Commented flash hook rejected"

echo "[PASS] 10/10 flash boot hook tests"
