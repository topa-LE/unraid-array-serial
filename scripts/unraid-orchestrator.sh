#!/bin/bash
#
# topa-LE Unraid Array Serial
# Zentraler Installations-Orchestrator.

set -euo pipefail

BASE="/boot/config/custom/array-serial"
BASELINE="$BASE/identity-baseline.tsv"
GO="/boot/config/go"

MODUS="INSTALL"
RECOVERY_DIR=""

case "${1:-}" in
    "")
        ;;
    --new-server)
        [ "$#" -eq 1 ] || exit 1
        MODUS="NEW_SERVER"
        ;;
    --migrate-array)
        [ "$#" -eq 1 ] || {
            echo "Verwendung: $0 [--migrate-array | --complete-migration | --verify-migration | --recover-migration-baseline TRANSAKTIONSVERZEICHNIS]"
            exit 1
        }
        MODUS="MIGRATE_ARRAY"
        ;;
    --migration-status)
        [ "$#" -eq 1 ] || exit 1
        MODUS="MIGRATION_STATUS"
        ;;
    --verify-migration)
        [ "$#" -eq 1 ] || exit 1
        MODUS="VERIFY_MIGRATION"
        ;;
    --complete-migration)
        [ "$#" -eq 1 ] || exit 1
        MODUS="COMPLETE_MIGRATION"
        ;;
    --recover-migration-baseline)
        [ "$#" -eq 2 ] || {
            echo "Verwendung: $0 [--migrate-array | --complete-migration | --verify-migration | --recover-migration-baseline TRANSAKTIONSVERZEICHNIS]"
            exit 1
        }
        MODUS="RECOVER_MIGRATION_BASELINE"
        RECOVERY_DIR="$2"
        ;;
    *)
        echo "Verwendung: $0 [--migrate-array | --complete-migration | --verify-migration | --recover-migration-baseline TRANSAKTIONSVERZEICHNIS]"
        exit 1
        ;;
esac

echo "===== ARRAY-SERIAL – INSTALLATION / UPDATE ====="
echo

if [ "$(id -u)" -ne 0 ]; then
    echo "STOP: Root-Rechte erforderlich."
    exit 1
fi

echo "===== 1. PROJEKTDATEIEN PRUEFEN ====="

for DATEI in \
    activation-preflight.sh \
    install-new-server.sh \
    identity-baseline.sh \
    identity-tuple.sh \
    serial-id.sh \
    enable-boot.sh \
    install-boot.sh \
    install-flash-id.sh \
    boot-log.sh \
    boot-capture.sh \
    flash-id.sh \
    udev-authorized-id.sh \
    udev-authorized-partition-id.sh \
    migrate-array-ids.sh \
    md-migration-transaction.sh \
    md-migration-finalize.sh \
    md-migration-array-state.sh \
    md-migration-state-bridge.sh \
    md-migration-boot-resume.sh \
    migrate-pool-ids.sh \
    pool-migration-transaction.sh \
    pool-migration-baseline.sh \
    59-array-serial.rules \
    61-array-serial-nvme.rules \
    61-array-serial-z-usb-sata.rules \
    62-array-serial-partitions.rules \
    63-array-serial-nvme-links.rules \
    64-array-serial-flash.rules
do
    if [ ! -f "$BASE/$DATEI" ]; then
        echo "STOP: Projektdatei fehlt: $DATEI"
        exit 1
    fi
done

echo "OK: Erforderliche Projektdateien vorhanden."

echo
echo "===== 2. SHELL-SYNTAX PRUEFEN ====="

for DATEI in \
    activation-preflight.sh \
    install-new-server.sh \
    identity-baseline.sh \
    identity-tuple.sh \
    serial-id.sh \
    enable-boot.sh \
    install-boot.sh \
    install-flash-id.sh \
    boot-log.sh \
    boot-capture.sh \
    flash-id.sh \
    udev-authorized-id.sh \
    udev-authorized-partition-id.sh \
    migrate-array-ids.sh \
    md-migration-transaction.sh \
    md-migration-finalize.sh \
    md-migration-array-state.sh \
    md-migration-state-bridge.sh \
    md-migration-boot-resume.sh \
    migrate-pool-ids.sh \
    pool-migration-transaction.sh \
    pool-migration-baseline.sh
do
    /bin/bash -n "$BASE/$DATEI" || {
        echo "STOP: Syntaxfehler: $DATEI"
        exit 1
    }
done

echo "OK: Shell-Skripte syntaktisch sauber."

# Prepare a validated candidate without changing persistent metadata.
# Preserve all migration metadata before persistent changes.
combined_migration_gate() {
    local MDSTAT="$1"
    local DISKCFG="$2"
    local VARINI="$3"
    local STATE RESYNC AUTOSTART FSSTATE

    STATE="$(awk -F= '$1=="mdState"{print $2}' "$MDSTAT")" ||
        return 1
    RESYNC="$(awk -F= '$1=="mdResync"{print $2}' "$MDSTAT")" ||
        return 1

    AUTOSTART="$(tr -d '\r' < "$DISKCFG" |
        awk -F= '$1=="startArray"{print $2}')" ||
        return 1

    FSSTATE="$(tr -d '\r' < "$VARINI" |
        awk -F= '$1=="fsState"{print $2}')" ||
        return 1

    if [ "$STATE" != "STOPPED" ] ||
       [ "$RESYNC" != "0" ] ||
       [ "$AUTOSTART" != '"no"' ] ||
       [ "$FSSTATE" != '"Stopped"' ]; then
        echo "STOP: Unsafe migration runtime state."
        printf 'MD=%s Resync=%s Autostart=%s FS=%s\n' \
            "$STATE" "$RESYNC" "$AUTOSTART" "$FSSTATE"
        return 1
    fi

    echo "COMBINED_MIGRATION_GATE_OK"
}

# Complete pool migration after successful MD migration.
# Preserve only pool metadata and the current baseline.
# Never restore array metadata from this checkpoint.
combined_pool_checkpoint() (
    set -eo pipefail

    local POOLS="$1"
    local CURRENT_BASELINE="$2"
    local DEST="$3"
    local CFG

    umask 077

    [ -d "$POOLS" ] || exit 1
    [ -s "$CURRENT_BASELINE" ] || exit 1
    [ ! -e "$DEST" ] || exit 1

    mkdir -p "$DEST/pools" || exit 1

    cp -p "$CURRENT_BASELINE" "$DEST/baseline.tsv" ||
        exit 1

    cmp "$CURRENT_BASELINE" "$DEST/baseline.tsv" ||
        exit 1

    for CFG in "$POOLS"/*.cfg; do
        [ -e "$CFG" ] || continue
        [ -f "$CFG" ] && [ ! -L "$CFG" ] || exit 1

        cp -p "$CFG" "$DEST/pools/" || exit 1
        cmp "$CFG" "$DEST/pools/${CFG##*/}" || exit 1
    done

    (
        cd "$DEST" || exit 1
        find . -type f ! -name SHA256SUMS -print0 |
            sort -z |
            xargs -0 sha256sum > SHA256SUMS || exit 1

        sha256sum -c SHA256SUMS || exit 1
    ) || exit 1

    sync || exit 1
    touch "$DEST/CHECKPOINT_COMPLETE" || exit 1
    sync || exit 1

    echo "POOL_CHECKPOINT_OK"
)

combined_pool_restore() (
    set -eo pipefail

    local POOLS="$1"
    local CURRENT_BASELINE="$2"
    local DEST="$3"
    local CFG TMP

    [ -f "$DEST/CHECKPOINT_COMPLETE" ] || exit 1
    [ -d "$POOLS" ] || exit 1

    (
        cd "$DEST" || exit 1
        sha256sum -c SHA256SUMS
    ) || exit 1

    # Refuse unexpected additions or removals of pool files.
    diff -u \
        <(find "$DEST/pools" -maxdepth 1 -name '*.cfg' \
            -printf '%f\n' | sort) \
        <(find "$POOLS" -maxdepth 1 -name '*.cfg' \
            -printf '%f\n' | sort) || exit 1

    for CFG in "$DEST/pools"/*.cfg; do
        [ -e "$CFG" ] || continue

        [ -f "$POOLS/${CFG##*/}" ] &&
        [ ! -L "$POOLS/${CFG##*/}" ] || exit 1

        TMP="$(mktemp "$POOLS/.restore.XXXXXX")" ||
            exit 1

        cp -p "$CFG" "$TMP" || exit 1
        mv -f "$TMP" "$POOLS/${CFG##*/}" || exit 1
        cmp "$CFG" "$POOLS/${CFG##*/}" || exit 1
    done

    TMP="$(mktemp "${CURRENT_BASELINE}.restore.XXXXXX")" ||
        exit 1

    cp -p "$DEST/baseline.tsv" "$TMP" || exit 1
    mv -f "$TMP" "$CURRENT_BASELINE" || exit 1
    cmp "$DEST/baseline.tsv" "$CURRENT_BASELINE" || exit 1

    sync || exit 1
    echo "POOL_CHECKPOINT_RESTORED"
)

# Verify the completed migration without changing assignments.

combined_slot_verify() (
    set -eo pipefail

    local PLAN="$1"
    local MDSTAT="$2"

    awk -F '\t' '
        NR == FNR {
            if (NF != 6 || $2 !~ /^[0-9]+$/ ||
                $2 < 0 || $2 > 29 || $5 == "" ||
                ($2 in expected) || ($5 in identities)) {
                bad=1
                next
            }

            expected[$2]=$5
            identities[$5]=1
            count++
            next
        }

        /^diskId\.[0-9]+=/ {
            split($0, parts, "=")
            idx=parts[1]
            sub(/^diskId\./, "", idx)
            value=substr($0, index($0, "=")+1)

            if (idx in seen)
                bad=1

            seen[idx]=1

            if (idx in expected) {
                if (value != expected[idx])
                    bad=1
                else
                    matched++
            } else if (value != "") {
                bad=1
            }
        }

        END {
            if (bad || count == 0 || matched != count)
                exit 1

            printf "FINAL_SLOT_VERIFICATION_OK: %d slots\n", count
        }
    ' "$PLAN" "$MDSTAT"
)

combined_flash_identity() (
    set -eo pipefail

    local BOOT_SOURCE BOOT_DEVICE IDENTITY

    BOOT_SOURCE="$(findmnt -n -o SOURCE --target /boot)" ||
        exit 1

    BOOT_DEVICE="$(lsblk -rn -s -o NAME "$BOOT_SOURCE" |
        tail -n 1)" || exit 1

    [ -n "$BOOT_DEVICE" ] || exit 1

    IDENTITY="$(/bin/bash "$BASE/flash-id.sh" \
        "/dev/$BOOT_DEVICE")" || exit 1

    printf '%s\n' "$IDENTITY"
)

combined_flash_verify() (
    set -eo pipefail

    local EXPECTED="$1"
    local CURRENT SERIAL SHORT BOOT_SOURCE BOOT_DEVICE
    local PROPERTIES

    CURRENT="$(combined_flash_identity)" || exit 1

    [ "$CURRENT" = "$(cat "$EXPECTED")" ] || {
        echo "STOP: Flash identity changed."
        exit 1
    }

    SERIAL="$(printf '%s\n' "$CURRENT" |
        sed -n 's/^ID_SERIAL=//p')"

    SHORT="$(printf '%s\n' "$CURRENT" |
        sed -n 's/^ID_SERIAL_SHORT=//p')"

    [ -n "$SERIAL" ] && [ -n "$SHORT" ] || exit 1

    BOOT_SOURCE="$(findmnt -n -o SOURCE --target /boot)" ||
        exit 1

    BOOT_DEVICE="$(lsblk -rn -s -o NAME "$BOOT_SOURCE" |
        tail -n 1)" || exit 1

    [ -n "$BOOT_DEVICE" ] || exit 1

    PROPERTIES="$(udevadm info --query=property \
        --name="/dev/$BOOT_DEVICE")" || exit 1

    grep -Fxq "ID_SERIAL=$SERIAL" <<< "$PROPERTIES" ||
        exit 1

    grep -Fxq "ID_SERIAL_SHORT=$SHORT" <<< "$PROPERTIES" ||
        exit 1

    [ -L "/dev/disk/by-id/usb-$SERIAL" ] || exit 1

    [ "$(readlink -f "/dev/disk/by-id/usb-$SERIAL")" \
        = "/dev/$BOOT_DEVICE" ] || exit 1

    echo "FINAL_FLASH_VERIFICATION_OK"
)

# Report persistent migration state without modifying metadata.
combined_migration_status() (
    set -eo pipefail

    local STATE="$BASE/combined-migration.state"
    local REF DEST

    if [ ! -e "$STATE" ] && [ ! -L "$STATE" ]; then
        if [ -e "$BASE/md-migration-resume.state" ] ||
           [ -L "$BASE/md-migration-resume.state" ]; then
            echo "STATUS: MD_RESUME_PENDING"
        else
            echo "STATUS: NO_PENDING_COMBINED_MIGRATION"
        fi
        exit 0
    fi

    [ -f "$STATE" ] && [ ! -L "$STATE" ] || exit 1

    REF="$(cat "$STATE")" || exit 1
    [[ "$REF" =~ ^combined-migration-[0-9]{8}-[0-9]{6}-[0-9]+$ ]] ||
        exit 1

    DEST="$BASE/$REF"

    [ -d "$DEST" ] && [ ! -L "$DEST" ] || exit 1
    [ -f "$DEST/BACKUP_COMPLETE" ] || exit 1

    (
        cd "$DEST" || exit 1
        sha256sum -c SHA256SUMS || exit 1
        sha256sum -c target-baseline.sha256 || exit 1
        sha256sum -c original-identities.sha256 || exit 1
    ) || exit 1

    echo "Transaction: $DEST"

    if [ -e "$BASE/md-migration-resume.state" ] ||
       [ -L "$BASE/md-migration-resume.state" ]; then
        echo "STATUS: MD_RESUME_PENDING"
        echo "ACTION: Inspect MD boot-resume state."
    elif [ -f "$DEST/identities-complete.sha256" ]; then
        (
            cd "$DEST" || exit 1
            sha256sum -c identities-complete.sha256
        ) || exit 1
        echo "STATUS: FINAL_VERIFICATION_PENDING"
        echo "ACTION: Reboot if required, then --verify-migration."
    elif [ -e "$DEST/pool-checkpoint" ] ||
         [ -L "$DEST/pool-checkpoint" ]; then
        echo "STATUS: POOL_RECOVERY_REQUIRED"
        echo "ACTION: Review checkpoint before retry."
    else
        echo "STATUS: COMPLETION_REVIEW_REQUIRED"
        echo "ACTION: Confirm successful MD migration before completion."
    fi
)

combined_migration_verify() (
    set -eo pipefail

    local STATE="$BASE/combined-migration.state"
    local REF DEST WORK OLD_BOOT_ID CURRENT_BOOT_ID BOOT_VALUE

    [ -f "$STATE" ] && [ ! -L "$STATE" ] || exit 1

    [ ! -e "$BASE/md-migration-resume.state" ] &&
    [ ! -L "$BASE/md-migration-resume.state" ] || exit 1

    [ -s /boot/config/super.dat ] || exit 1

    combined_migration_gate \
        /proc/mdstat \
        /boot/config/disk.cfg \
        /var/local/emhttp/var.ini || exit 1

    REF="$(cat "$STATE")" || exit 1

    [[ "$REF" =~ ^combined-migration-[0-9]{8}-[0-9]{6}-[0-9]+$ ]] ||
        exit 1

    DEST="$BASE/$REF"

    [ -d "$DEST" ] && [ ! -L "$DEST" ] || exit 1
    [ -f "$DEST/BACKUP_COMPLETE" ] || exit 1
    [ -f "$DEST/identities-complete.sha256" ] || exit 1

    (
        cd "$DEST" || exit 1
        sha256sum -c SHA256SUMS || exit 1
        sha256sum -c target-baseline.sha256 || exit 1
        sha256sum -c identities-complete.sha256 || exit 1
    ) || exit 1

    /bin/bash "$BASE/identity-baseline.sh" \
        --validate "$DEST/target-baseline.tsv" || exit 1

    /bin/bash "$BASE/identity-baseline.sh" \
        --validate "$BASELINE" || exit 1

    OLD_BOOT_ID="$(cat "$DEST/completion-boot-id")" ||
        exit 1

    CURRENT_BOOT_ID="$(cat /proc/sys/kernel/random/boot_id)" ||
        exit 1

    for BOOT_VALUE in "$OLD_BOOT_ID" "$CURRENT_BOOT_ID"; do
        [[ "$BOOT_VALUE" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] ||
            exit 1
    done

    if [ "$OLD_BOOT_ID" = "$CURRENT_BOOT_ID" ]; then
        echo "STOP: Reboot required before verification."
        exit 1
    fi

    echo "MIGRATION_REBOOT_CONFIRMED"

    WORK="$(mktemp -d)" || exit 1
    trap 'rm -rf "$WORK"' EXIT

    sort "$BASELINE" > "$WORK/current.sorted" || exit 1
    sort "$DEST/target-baseline.tsv" \
        > "$WORK/target.sorted" || exit 1

    cmp -s "$WORK/current.sorted" "$WORK/target.sorted" ||
        exit 1

    (
        cd "$DEST" || exit 1
        sha256sum -c original-identities.sha256 || exit 1
    ) || exit 1

    combined_slot_verify \
        "$DEST/original-slot-plan.tsv" \
        /proc/mdstat || exit 1

    combined_flash_verify \
        "$DEST/original-flash.identity" || exit 1

    # Use the existing strict activation preflight.
    /bin/bash "$BASE/activation-preflight.sh" || exit 1

    # Confirm that no pool identity migration remains pending.
    POOL_MIGRATION_PLAN_FILE="$WORK/pool-plan.tsv" \
    POOL_IDENTITY_EXPORT_FILE="$WORK/pool-identities.tsv" \
        /bin/bash "$BASE/migrate-pool-ids.sh" || exit 1

    [ ! -s "$WORK/pool-plan.tsv" ] || {
        echo "STOP: Pool migration still required."
        exit 1
    }

    combined_migration_gate \
        /proc/mdstat \
        /boot/config/disk.cfg \
        /var/local/emhttp/var.ini || exit 1

    [ "$(cat "$STATE")" = "$REF" ] || exit 1

    [ ! -e "$DEST/combined-migration.completed" ] &&
    [ ! -L "$DEST/combined-migration.completed" ] || exit 1

    sync || exit 1

    mv "$STATE" "$DEST/combined-migration.completed" ||
        exit 1

    sync || exit 1

    echo "COMBINED_MIGRATION_VERIFIED"
    echo "Transaction archived: $DEST"
    echo "Array start remains under operator control."
)

combined_migration_complete() (
    set -eo pipefail

    local STATE="$BASE/combined-migration.state"
    local REF DEST WORK ENTRY CHECKPOINT BOOT_ID

    [ -f "$STATE" ] && [ ! -L "$STATE" ] || exit 1
    [ ! -e "$BASE/md-migration-resume.state" ] || exit 1
    [ -s /boot/config/super.dat ] || exit 1

    combined_migration_gate \
        /proc/mdstat \
        /boot/config/disk.cfg \
        /var/local/emhttp/var.ini || exit 1

    REF="$(cat "$STATE")" || exit 1

    [[ "$REF" =~ ^combined-migration-[0-9]{8}-[0-9]{6}-[0-9]+$ ]] ||
        exit 1

    DEST="$BASE/$REF"

    [ -d "$DEST" ] && [ ! -L "$DEST" ] || exit 1
    [ -f "$DEST/BACKUP_COMPLETE" ] || exit 1

    (
        cd "$DEST" || exit 1
        sha256sum -c SHA256SUMS || exit 1
        sha256sum -c target-baseline.sha256 || exit 1
    ) || exit 1

    /bin/bash "$BASE/identity-baseline.sh" \
        --validate "$DEST/target-baseline.tsv" || exit 1

    /bin/bash "$BASE/identity-baseline.sh" \
        --validate "$BASELINE" || exit 1

    WORK="$(mktemp -d)" || exit 1
    trap 'rm -rf "$WORK"' EXIT

    # Verify current array assignments against the target
    # before allowing any pool configuration changes.
    /bin/bash "$BASE/migrate-array-ids.sh" \
        > "$WORK/array-preview.log" 2>&1 || {
        cat "$WORK/array-preview.log"
        exit 1
    }

    awk -F '\t' '
        NF != 6 || $3 != $5 { bad=1 }
        { print $4 "\t" $6 "\t" $5 }
        END { if (bad || NR == 0) exit 1 }
    ' "$BASE/migration-plan.tsv" \
        > "$WORK/array-identities.tsv" || exit 1

    POOL_MIGRATION_PLAN_FILE="$WORK/pool-plan.tsv" \
    POOL_IDENTITY_EXPORT_FILE="$WORK/pool-identities.tsv" \
        /bin/bash "$BASE/migrate-pool-ids.sh" || exit 1

    cat "$WORK/array-identities.tsv" \
        "$WORK/pool-identities.tsv" \
        > "$WORK/current-target.tsv" || exit 1

    /bin/bash "$BASE/identity-baseline.sh" \
        --validate "$WORK/current-target.tsv" || exit 1

    sort "$WORK/current-target.tsv" > "$WORK/current.sorted" ||
        exit 1
    sort "$DEST/target-baseline.tsv" > "$WORK/target.sorted" ||
        exit 1

    cmp -s "$WORK/current.sorted" "$WORK/target.sorted" || {
        echo "STOP: Migration identities differ from target."
        exit 1
    }

    combined_migration_gate \
        /proc/mdstat \
        /boot/config/disk.cfg \
        /var/local/emhttp/var.ini || exit 1

    BOOT_ID="$(cat /proc/sys/kernel/random/boot_id)" ||
        exit 1

    [[ "$BOOT_ID" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] ||
        exit 1

    CHECKPOINT="$DEST/pool-checkpoint"

    if [ -e "$CHECKPOINT" ]; then
        echo "STOP: Previous pool checkpoint requires review."
        exit 1
    fi

    combined_pool_checkpoint \
        /boot/config/pools "$BASELINE" "$CHECKPOINT" ||
        exit 1

    if (
        if [ -s "$WORK/pool-plan.tsv" ]; then
            POOL_MIGRATION_WRITE_GATE=1 \
                /bin/bash "$BASE/pool-migration-transaction.sh" \
                "$WORK/pool-plan.tsv" || exit 1
        fi

        /bin/bash "$BASE/pool-migration-baseline.sh" \
            --extend || exit 1

        sort "$BASELINE" > "$WORK/final.sorted" || exit 1

        cmp -s "$WORK/final.sorted" "$WORK/target.sorted" ||
            exit 1
    ); then
        (
            cd "$DEST" || exit 1
            printf '%s\n' "$BOOT_ID" \
                > completion-boot-id || exit 1

            sha256sum target-baseline.tsv completion-boot-id \
                > identities-complete.sha256 || exit 1
        ) || exit 1

        sync || exit 1
    else
        echo "STOP: Pool completion failed."

        if combined_migration_gate \
            /proc/mdstat \
            /boot/config/disk.cfg \
            /var/local/emhttp/var.ini &&
           combined_pool_restore \
            /boot/config/pools "$BASELINE" "$CHECKPOINT"; then

            echo "Pool metadata restored."
            echo "Array metadata unchanged."
        else
            echo "STOP: Automatic pool recovery refused or failed."
            echo "Manual recovery required."
        fi

        echo "Checkpoint retained: $CHECKPOINT"
        exit 1
    fi

    echo "COMBINED_MIGRATION_IDENTITIES_OK"
    echo "Backup: $DEST"
    echo "Reboot and final verification required."
    echo "Transaction reference retained."
)

combined_migration_reference() (
    set -eo pipefail

    local DEST="$1"
    local STATE="$BASE/combined-migration.state"

    [ ! -e "$STATE" ] || exit 1
    [ ! -L "$STATE" ] || exit 1

    case "$DEST" in
        "$BASE"/combined-migration-*) ;;
        *) exit 1 ;;
    esac

    [ "$(dirname "$DEST")" = "$BASE" ] || exit 1
    [ -d "$DEST" ] && [ ! -L "$DEST" ] || exit 1
    [ -f "$DEST/BACKUP_COMPLETE" ] || exit 1

    (
        cd "$DEST" || exit 1
        sha256sum -c SHA256SUMS || exit 1
        sha256sum -c target-baseline.sha256 || exit 1
    ) || exit 1

    /bin/bash "$BASE/identity-baseline.sh" \
        --validate "$DEST/target-baseline.tsv" || exit 1

    (
        umask 077
        set -o noclobber
        printf '%s\n' "${DEST##*/}" > "$STATE"
    ) || exit 1

    sync || exit 1

    echo "COMBINED_MIGRATION_REFERENCE_OK"
)

persist_migration_candidate() (
    set -eo pipefail

    local CANDIDATE="$1"
    local DEST="$2"

    [ -f "$DEST/BACKUP_COMPLETE" ] || exit 1
    [ -s "$CANDIDATE" ] || exit 1
    [ ! -e "$DEST/target-baseline.tsv" ] || exit 1
    [ ! -e "$DEST/target-baseline.sha256" ] || exit 1

    /bin/bash "$BASE/identity-baseline.sh" \
        --validate "$CANDIDATE" || exit 1

    (
        cd "$DEST" || exit 1
        sha256sum -c SHA256SUMS
    ) || exit 1

    umask 077

    (
        set -o noclobber
        cat "$CANDIDATE" > "$DEST/target-baseline.tsv"
    ) || exit 1

    cmp "$CANDIDATE" "$DEST/target-baseline.tsv" ||
        exit 1

    (
        cd "$DEST" || exit 1
        set -o noclobber
        sha256sum target-baseline.tsv \
            > target-baseline.sha256 || exit 1
        sha256sum -c target-baseline.sha256 || exit 1
    ) || exit 1

    sync || exit 1

    echo "PERSISTENT_MIGRATION_CANDIDATE_OK"
)

combined_migration_backup() (
    set -eo pipefail
    local CONFIG="$1"
    local DEST="$2"
    local ITEM
    local CFG

    umask 077

    [ ! -e "$DEST" ] || exit 1

    for ITEM in super.dat disk.cfg go; do
        [ -f "$CONFIG/$ITEM" ] || exit 1
    done

    mkdir -p "$DEST" || exit 1

    for ITEM in super.dat disk.cfg go; do
        cp -p "$CONFIG/$ITEM" "$DEST/$ITEM" || exit 1
        cmp "$CONFIG/$ITEM" "$DEST/$ITEM" || exit 1
    done

    if [ -d "$CONFIG/pools" ]; then
        mkdir "$DEST/pools" || exit 1

        for CFG in "$CONFIG"/pools/*.cfg; do
            [ -e "$CFG" ] || continue
            [ -f "$CFG" ] || exit 1
            cp -p "$CFG" "$DEST/pools/" || exit 1
            cmp "$CFG" "$DEST/pools/${CFG##*/}" || exit 1
        done
    fi

    if [ -e "$BASELINE" ]; then
        cp -p "$BASELINE" "$DEST/identity-baseline.tsv" || exit 1
        cmp "$BASELINE" "$DEST/identity-baseline.tsv" || exit 1
    else
        : > "$DEST/baseline-originally-absent" || exit 1
    fi

    (
        cd "$DEST" || exit 1
        find . -type f ! -name SHA256SUMS \
            ! -name BACKUP_COMPLETE -print0 |
            sort -z |
            xargs -0 sha256sum > SHA256SUMS || exit 1

        sha256sum -c SHA256SUMS || exit 1
    ) || exit 1

    sync || exit 1
    : > "$DEST/BACKUP_COMPLETE" || exit 1
    sync || exit 1

    echo "COMBINED_MIGRATION_BACKUP_OK"
    echo "Backup: $DEST"
)

combined_identity_candidate() (
    set -e
    local ARRAY_PLAN="$1"
    local OUTPUT="$2"
    local WORK

    [ -s "$ARRAY_PLAN" ] || exit 1
    [ ! -e "$OUTPUT" ] || exit 1

    WORK="$(mktemp -d)" || exit 1
    trap 'rm -rf "$WORK"' EXIT

    awk -F '\t' '
        NF != 6 || $4 == "" || $5 == "" ||
        $6 !~ /^(ATA|NVME|USB_SAT)$/ { exit 1 }
        { printf "%s\t%s\t%s\n", $4, $6, $5 }
    ' "$ARRAY_PLAN" > "$WORK/array.tsv" || exit 1

    POOL_MIGRATION_PLAN_FILE="$WORK/pool-plan.tsv" \
    POOL_IDENTITY_EXPORT_FILE="$WORK/pool-identities.tsv" \
        /bin/bash "$BASE/migrate-pool-ids.sh" \
        > "$WORK/pool-preview.log" 2>&1 || {
            cat "$WORK/pool-preview.log"
            exit 1
        }

    [ -f "$WORK/pool-identities.tsv" ] || exit 1

    cat "$WORK/array.tsv" "$WORK/pool-identities.tsv" \
        > "$WORK/combined.tsv" || exit 1

    /bin/bash "$BASE/identity-baseline.sh" \
        --validate "$WORK/combined.tsv" || exit 1

    (umask 077; set -o noclobber;
        cat "$WORK/combined.tsv" > "$OUTPUT") || exit 1

    echo "COMBINED_IDENTITY_CANDIDATE_OK"
)

migrationsbaseline_erzeugen() {
    local PLAN="$1"
    local BASELINE_TMP=""

    [ -r "$PLAN" ] || {
        echo "STOP: Migrationsplan nicht lesbar:"
        echo "$PLAN"
        return 1
    }

    if [ -e "$BASELINE" ]; then
        echo "Vorhandene Identity-Baseline gefunden."
        echo "Die vorhandene Baseline wird NICHT ersetzt."

        /bin/bash "$BASE/identity-baseline.sh" \
            --validate "$BASELINE" || {
                echo "STOP: Vorhandene Identity-Baseline ist ungueltig."
                return 1
            }

        echo "OK: Vorhandene Identity-Baseline gueltig."
        return 0
    fi

    BASELINE_TMP="${BASELINE}.migration.$$"
    : > "$BASELINE_TMP"

    while IFS=$'\t' read -r NAME SLOT ALTE_ID HW SOURCE_ID SOURCE; do
        if [ -z "$NAME" ] ||
           [ -z "$SLOT" ] ||
           [ -z "$ALTE_ID" ] ||
           [ -z "$HW" ] ||
           [ -z "$SOURCE_ID" ] ||
           [ -z "$SOURCE" ]; then

            rm -f "$BASELINE_TMP"
            echo "STOP: Migrationsplan enthaelt eine unvollstaendige Zeile."
            return 1
        fi

        case "$SOURCE" in
            ATA|NVME|USB_SAT)
                ;;
            *)
                rm -f "$BASELINE_TMP"
                echo "STOP: Migrationsplan enthaelt keine persistente Identitaetsquelle:"
                echo "$SOURCE"
                return 1
                ;;
        esac

        printf '%s\t%s\t%s\n' \
            "$HW" "$SOURCE" "$SOURCE_ID" >> "$BASELINE_TMP"
    done < "$PLAN"

    if [ ! -s "$BASELINE_TMP" ]; then
        rm -f "$BASELINE_TMP"
        echo "STOP: Aus dem Migrationsplan konnte keine Baseline erzeugt werden."
        return 1
    fi

    /bin/bash "$BASE/identity-baseline.sh" \
        --validate "$BASELINE_TMP" || {
            rm -f "$BASELINE_TMP"
            echo "STOP: Aus dem Migrationsplan erzeugte Baseline ist ungueltig."
            return 1
        }

    mv "$BASELINE_TMP" "$BASELINE"
    chmod 600 "$BASELINE"
    sync

    /bin/bash "$BASE/identity-baseline.sh" \
        --validate "$BASELINE" || {
            echo "STOP: Persistierte Migrations-Baseline ist ungueltig."
            return 1
        }

    echo "OK: Identity-Baseline sicher aus dem verifizierten Migrationsplan erzeugt."
    echo "Baseline: $BASELINE"
}

if [ "$MODUS" = "RECOVER_MIGRATION_BASELINE" ]; then
    echo
    echo "===== ARRAY-MIGRATION – BASELINE-RECOVERY ====="

    [ -d "$RECOVERY_DIR" ] || {
        echo "STOP: Transaktionsverzeichnis fehlt:"
        echo "$RECOVERY_DIR"
        exit 1
    }

    case "$RECOVERY_DIR" in
        "$BASE"/md-migration-*)
            ;;
        *)
            echo "STOP: Recovery-Verzeichnis liegt nicht im erwarteten Array-Serial-Pfad."
            exit 1
            ;;
    esac

    if [ -e "$BASE/md-migration-resume.state" ]; then
        echo "STOP: Baseline-Recovery ist bei vorhandenem MD-Migrations-Resume-State nicht erlaubt."
        echo "$BASE/md-migration-resume.state"
        exit 1
    fi

    RECOVERY_PLAN="$RECOVERY_DIR/migration-plan.tsv"
    RECOVERY_PLAN_SHA="$RECOVERY_DIR/migration-plan.tsv.sha256"
    RECOVERY_MANIFEST="$RECOVERY_DIR/md-transaction.tsv"
    RECOVERY_MANIFEST_SHA="$RECOVERY_DIR/md-transaction.tsv.sha256"
    RECOVERY_SUPER_SHA="$RECOVERY_DIR/super.dat.after-migration.sha256"

    for DATEI in \
        "$RECOVERY_PLAN" \
        "$RECOVERY_PLAN_SHA" \
        "$RECOVERY_MANIFEST" \
        "$RECOVERY_MANIFEST_SHA" \
        "$RECOVERY_SUPER_SHA"
    do
        [ -r "$DATEI" ] || {
            echo "STOP: Recovery-Datei fehlt oder ist nicht lesbar:"
            echo "$DATEI"
            exit 1
        }
    done

    [ -r /boot/config/super.dat ] || {
        echo "STOP: Aktive /boot/config/super.dat fehlt oder ist nicht lesbar."
        exit 1
    }

    echo "Pruefe gesicherten Migrationsplan ..."
    sha256sum -c "$RECOVERY_PLAN_SHA" >/dev/null || {
        echo "STOP: SHA256-Pruefung des Migrationsplans fehlgeschlagen."
        exit 1
    }
    echo "Migrationsplan-SHA256: OK"

    echo "Pruefe gesichertes Transaktionsmanifest ..."
    sha256sum -c "$RECOVERY_MANIFEST_SHA" >/dev/null || {
        echo "STOP: SHA256-Pruefung des Transaktionsmanifests fehlgeschlagen."
        exit 1
    }
    echo "Transaktionsmanifest-SHA256: OK"

    echo "Pruefe aktive super.dat gegen abgeschlossene Phase B ..."

    RECOVERY_SUPER_EXPECTED=""
    RECOVERY_SUPER_PATH=""

    read -r RECOVERY_SUPER_EXPECTED RECOVERY_SUPER_PATH < "$RECOVERY_SUPER_SHA" || {
        echo "STOP: Gespeicherter super.dat-SHA256 konnte nicht gelesen werden."
        exit 1
    }

    if [ "${#RECOVERY_SUPER_EXPECTED}" -ne 64 ]; then
        echo "STOP: Gespeicherter super.dat-SHA256 hat keine gueltige Laenge."
        exit 1
    fi

    case "$RECOVERY_SUPER_EXPECTED" in
        *[!0-9a-fA-F]*)
            echo "STOP: Gespeicherter super.dat-SHA256 ist ungueltig."
            exit 1
            ;;
    esac

    if [ "$RECOVERY_SUPER_PATH" != "/boot/config/super.dat" ]; then
        echo "STOP: Gespeicherter super.dat-SHA256 verweist auf einen unerwarteten Pfad:"
        echo "$RECOVERY_SUPER_PATH"
        exit 1
    fi

    AKTUELLER_SUPER_HASH=""
    AKTUELLER_SUPER_PFAD=""

    read -r AKTUELLER_SUPER_HASH AKTUELLER_SUPER_PFAD < <(
        sha256sum /boot/config/super.dat
    ) || {
        echo "STOP: SHA256 der aktiven super.dat konnte nicht ermittelt werden."
        exit 1
    }

    if [ "$AKTUELLER_SUPER_HASH" != "$RECOVERY_SUPER_EXPECTED" ]; then
        echo "STOP: Aktive super.dat gehoert nicht zum abgeschlossenen Migrationszustand."
        echo "Erwartet: $RECOVERY_SUPER_EXPECTED"
        echo "Aktuell:  $AKTUELLER_SUPER_HASH"
        exit 1
    fi

    echo "Aktive super.dat SHA256: OK"
    echo "MD-Migrations-Resume-State: NICHT VORHANDEN"

    echo
    echo "===== ARRAY-MIGRATION – IDENTITY-BASELINE WIEDERHERSTELLEN ====="

    migrationsbaseline_erzeugen "$RECOVERY_PLAN" || {
        echo "STOP: Migrations-Baseline konnte nicht wiederhergestellt werden."
        exit 1
    }

    echo
    echo "===== BASELINE-RECOVERY ERFOLGREICH ====="
    echo "Identity-Baseline: $BASELINE"
    echo "Transaktionsverzeichnis: $RECOVERY_DIR"
    echo
    echo "BEREIT_FUER_NORMALE_INSTALLATION"
    exit 0
fi

flash_boot_hook_installieren() {
FLASH_PFAD="$BASE/install-flash-id.sh"
FLASH_ZEILE="/bin/bash $FLASH_PFAD"

FLASH_ANZAHL="$(grep -Fc "$FLASH_PFAD" "$GO" || true)"
EMHTTP_ANZAHL="$(grep -Fc '/usr/local/sbin/emhttp' "$GO" || true)"

echo "install-flash-id.sh = $FLASH_ANZAHL"
echo "emhttp               = $EMHTTP_ANZAHL"

if [ "$FLASH_ANZAHL" -gt 1 ]; then
    echo "STOP: Flash-Boot-Hook ist mehrfach vorhanden."
    exit 1
fi

if [ "$EMHTTP_ANZAHL" -ne 1 ]; then
    echo "STOP: emhttp ist nicht eindeutig in $GO vorhanden."
    exit 1
fi

if [ "$FLASH_ANZAHL" -eq 0 ]; then
    STAMP="$(date +%Y%m%d-%H%M%S)"
    BACKUP_GO="${GO}.array-serial-flash-${STAMP}.bak"
    TMP_GO="${GO}.array-serial-flash.$$"

    cp -p "$GO" "$BACKUP_GO" || {
        echo "STOP: Backup von $GO fehlgeschlagen."
        exit 1
    }

    while IFS= read -r ZEILE || [ -n "$ZEILE" ]; do
        if printf '%s\n' "$ZEILE" | grep -Fq '/usr/local/sbin/emhttp'; then
            echo "# array-serial: Flash-ID bei jedem Boot installieren"
            echo "$FLASH_ZEILE"
        fi

        printf '%s\n' "$ZEILE"
    done < "$GO" > "$TMP_GO" || {
        rm -f "$TMP_GO"
        echo "STOP: Neuer $GO-Inhalt konnte nicht erzeugt werden."
        exit 1
    }

    /bin/bash -n "$TMP_GO" || {
        rm -f "$TMP_GO"
        echo "STOP: Neuer $GO-Inhalt hat Syntaxfehler."
        exit 1
    }

    mv "$TMP_GO" "$GO" || {
        rm -f "$TMP_GO"
        echo "STOP: $GO konnte nicht aktualisiert werden."
        exit 1
    }

    echo "OK: Flash-Boot-Hook eingerichtet."
    echo "Backup: $BACKUP_GO"
else
    FLASH_LINE="$(grep -Fnx "$FLASH_ZEILE" "$GO" | cut -d: -f1)" || exit 1
    EMHTTP_LINE="$(grep -Fn '/usr/local/sbin/emhttp' "$GO" | cut -d: -f1)" || exit 1

    if ! [[ "$FLASH_LINE" =~ ^[0-9]+$ ]] ||
       ! [[ "$EMHTTP_LINE" =~ ^[0-9]+$ ]] ||
       [ "$FLASH_LINE" -ge "$EMHTTP_LINE" ]; then
        echo "STOP: Invalid existing flash boot hook or order."
        exit 1
    fi

    /bin/bash -n "$GO" || exit 1

    echo "OK: Flash-Boot-Hook bereits vorhanden."
fi

FLASH_ANZAHL="$(grep -Fc "$FLASH_PFAD" "$GO" || true)"

if [ "$FLASH_ANZAHL" -ne 1 ]; then
    echo "STOP: Flash-Boot-Hook ist nicht eindeutig."
    exit 1
fi

echo
echo "===== 6. ARRAY-/POOL-UDEV AKTIVIEREN ====="
}

if [ "$MODUS" = "MIGRATION_STATUS" ]; then
    combined_migration_status || {
        echo "STOP: Migration status could not be validated."
        exit 1
    }
    exit 0
fi

if [ "$MODUS" = "VERIFY_MIGRATION" ]; then
    combined_migration_verify || {
        echo "STOP: Final migration verification failed."
        exit 1
    }
    exit 0
fi

if [ "$MODUS" = "COMPLETE_MIGRATION" ]; then
    combined_migration_complete || {
        echo "STOP: Combined migration completion failed."
        echo "Transaction reference retained."
        exit 1
    }
    exit 0
fi

if [ "$MODUS" = "MIGRATE_ARRAY" ]; then

    if [ -e "$BASE/combined-migration.state" ] ||
       [ -L "$BASE/combined-migration.state" ]; then
        echo "STOP: Combined migration already pending."
        exit 1
    fi


    combined_migration_gate \
        /proc/mdstat \
        /boot/config/disk.cfg \
        /var/local/emhttp/var.ini || exit 1

    echo
    echo "===== ARRAY-MIGRATION – PREFLIGHT UND PLAN ====="

    if [ -e "$BASE/md-migration-resume.state" ]; then
        echo "STOP: Es existiert bereits ein MD-Migrations-Resume-State."
        echo "$BASE/md-migration-resume.state"
        exit 1
    fi

    /bin/bash "$BASE/migrate-array-ids.sh" || {
        echo "STOP: Array-Migrations-Preflight fehlgeschlagen."
        exit 1
    }

    MIGRATIONSPLAN="$BASE/migration-plan.tsv"

    if [ ! -s "$MIGRATIONSPLAN" ]; then
        echo "STOP: Migrationsplan fehlt oder ist leer:"
        echo "$MIGRATIONSPLAN"
        exit 1
    fi

    echo
    echo "===== ARRAY-MIGRATION – IDENTITY-BASELINE ====="

    # Validate all assigned identities before persistent migration.
    COMBINED_WORK="$(mktemp -d)" || exit 1
    COMBINED_CANDIDATE="$COMBINED_WORK/identity-baseline.tsv"

    if ! combined_identity_candidate \
        "$MIGRATIONSPLAN" "$COMBINED_CANDIDATE"; then
        rm -rf "$COMBINED_WORK"
        echo "STOP: Combined identity preflight failed."
        exit 1
    fi

    if [ -e "$BASELINE" ]; then
        if ! /bin/bash "$BASE/identity-baseline.sh" \
            --validate "$BASELINE"; then
            rm -rf "$COMBINED_WORK"
            exit 1
        fi

        while IFS= read -r IDENTITY_ROW; do
            if ! grep -Fxq -- "$IDENTITY_ROW" \
                "$COMBINED_CANDIDATE"; then
                rm -rf "$COMBINED_WORK"
                echo "STOP: Existing baseline identity mismatch."
                exit 1
            fi
        done < "$BASELINE"
    fi

    echo "COMBINED_MIGRATION_PREFLIGHT_OK"

    COMBINED_BACKUP="$BASE/combined-migration-$(date +%Y%m%d-%H%M%S)-$$"

    if ! combined_migration_backup \
        /boot/config "$COMBINED_BACKUP"; then
        rm -rf "$COMBINED_WORK"
        echo "STOP: Combined migration backup failed."
        exit 1
    fi

    if ! persist_migration_candidate \
        "$COMBINED_CANDIDATE" "$COMBINED_BACKUP"; then
        rm -rf "$COMBINED_WORK"
        echo "STOP: Persistent identity candidate failed."
        exit 1
    fi

    rm -rf "$COMBINED_WORK"

    (
        umask 077
        set -o noclobber

        cat "$MIGRATIONSPLAN" \
            > "$COMBINED_BACKUP/original-slot-plan.tsv" ||
            exit 1

        combined_flash_identity \
            > "$COMBINED_BACKUP/original-flash.identity" ||
            exit 1

        test -s "$COMBINED_BACKUP/original-slot-plan.tsv" ||
            exit 1

        test -s "$COMBINED_BACKUP/original-flash.identity" ||
            exit 1

        cd "$COMBINED_BACKUP" || exit 1

        sha256sum original-slot-plan.tsv original-flash.identity \
            > original-identities.sha256 || exit 1

        sync || exit 1
    ) || {
        echo "STOP: Original identity snapshot failed."
        exit 1
    }

    combined_migration_reference "$COMBINED_BACKUP" || {
        echo "STOP: Combined migration reference failed."
        exit 1
    }

    migrationsbaseline_erzeugen "$MIGRATIONSPLAN" || {
        echo "STOP: Migrations-Baseline konnte nicht erzeugt werden."
        exit 1
    }

    echo
    echo "===== ARRAY-MIGRATION – BOOT-RESUME EINRICHTEN ====="

    /bin/bash "$BASE/enable-boot.sh" || {
        echo "STOP: Boot-Resume konnte nicht eingerichtet werden."
        exit 1
    }

    RESUME_HOOK_ANZAHL="$(
        grep -Fc "$BASE/md-migration-boot-resume.sh" "$GO" || true
    )"

    if [ "$RESUME_HOOK_ANZAHL" -ne 1 ]; then
        echo "STOP: MD-Migrations-Resume-Hook ist nicht eindeutig."
        exit 1
    fi

    echo "OK: MD-Migrations-Resume-Hook genau einmal vorhanden."

    echo
    echo "===== ARRAY-MIGRATION – PHASE A ====="

    echo
    flash_boot_hook_installieren || exit 1

    /bin/bash "$BASE/md-migration-transaction.sh" \
        --prepare-reboot "$MIGRATIONSPLAN" || {
            echo "STOP: MD-Migrations-Phase A fehlgeschlagen."
            exit 1
        }

    if [ ! -r "$BASE/md-migration-resume.state" ]; then
        echo "STOP: Phase A hat keinen lesbaren Resume-State erzeugt."
        exit 1
    fi

    if [ -e "/boot/config/super.dat" ]; then
        echo "STOP: Phase A meldete Erfolg, aber super.dat ist noch aktiv."
        exit 1
    fi

    echo
    echo "===== ARRAY-MIGRATION – PHASE A ERFOLGREICH ====="
    echo "Resume-State: $BASE/md-migration-resume.state"
    echo "Boot-Resume:  OK"
    echo "super.dat:    fuer Phase B geparkt"
    echo
    echo "BEREIT_FUER_MIGRATIONS_REBOOT"
    exit 0
fi

echo
NEW_SERVER_INSTALL=0

if [ "$MODUS" = "NEW_SERVER" ]; then
    echo "===== NEW-SERVER – ERSTINSTALLATION ====="

    if [ -f "$BASELINE" ]; then
        echo "Vorhandene Baseline wird validiert."
        /bin/bash "$BASE/identity-baseline.sh"             --validate "$BASELINE" || exit 1
        echo "OK: Vorhandene Baseline gueltig."
    else
        /bin/bash "$BASE/install-new-server.sh" --apply || exit 1
        echo "OK: New-Server-Baseline erstellt."
        NEW_SERVER_INSTALL=1
    fi

    MODUS="INSTALL"
fi

echo "===== 3. SERVER-IDENTITAET / BASELINE ====="

if [ -f "$BASELINE" ]; then
    echo "Vorhandene Identity-Baseline gefunden."
    echo "Die vorhandene Baseline wird NICHT ersetzt."

    /bin/bash "$BASE/identity-baseline.sh" \
        --validate "$BASELINE" || {
            echo "STOP: Vorhandene Identity-Baseline ist ungueltig."
            exit 1
        }

    echo "OK: Vorhandene Identity-Baseline gueltig."
else
    echo "Keine Identity-Baseline vorhanden."
    echo "Erstinstallation und bestehende Serverkonfiguration werden geprueft."

    if /bin/bash "$BASE/install-new-server.sh" --preview; then
        echo "Neuer Unraid-Server erkannt."
        /bin/bash "$BASE/install-new-server.sh" --apply || exit 1
        echo "OK: Erstinstallations-Baseline erzeugt."
        NEW_SERVER_INSTALL=1

    elif /bin/bash "$BASE/activation-preflight.sh" \
        --write-baseline "$BASELINE"
    then
        echo "OK: Servereigene Identity-Baseline erzeugt."

    else
        echo
        echo "===== NEW-SERVER-SICHERHEITSSPERRE ====="

        if [ -r /proc/mdstat ] &&
           grep -qx 'mdNumDisks=0' /proc/mdstat &&
           ! grep -Eq '^diskId\.[0-9]+=.+$' /proc/mdstat &&
           [ -d /boot/config/pools ] &&
           ! compgen -G '/boot/config/pools/*.cfg' > /dev/null; then
            echo "STOP: Leeres Array erkannt, aber New-Server-Preflight fehlgeschlagen."
            echo "Keine automatische Migration."
            exit 1
        fi

        echo
        echo "STOP: Bestehende Array-/Pool-Zuweisungen erfordern eine ausdrueckliche Migration."
        echo "Der normale Installationsmodus fuehrt keine automatische Migration aus."
        echo "Es wurden keine Array-/Pool-Kennungen migriert."
        exit 1
    fi

    /bin/bash "$BASE/identity-baseline.sh" \
        --validate "$BASELINE" || {
            echo "STOP: Neu erzeugte Identity-Baseline ist ungueltig."
            exit 1
        }

    echo "OK: Servereigene Identity-Baseline erzeugt und validiert."
fi

echo
echo "===== 4. AKTIVIERUNGSFREIGABE VOR BOOT-AENDERUNGEN ====="

if /bin/bash "$BASE/activation-preflight.sh"; then
    echo "OK: Bestehende Array-/Pool-Zuweisungen sind freigegeben."
else
    echo "Bestehende Zuweisungen nicht freigegeben."
    echo "Pruefe ausschliesslich den zuweisungsfreien New-Server-Zustand."

    if /bin/bash "$BASE/install-new-server.sh" --preview; then
        echo "OK: New-Server-Preflight bestanden."
    else
        echo "STOP: Keine Aktivierungsfreigabe." >&2
        echo "Persistente Boot-Hooks wurden nicht veraendert." >&2
        exit 1
    fi
fi

echo
echo "===== 4. PERSISTENTEN KERN-BOOT-ABLAUF PRUEFEN ====="

if [ ! -f "$GO" ]; then
    echo "STOP: $GO fehlt."
    exit 1
fi

BOOT_LOG_ANZAHL="$(grep -Fc "$BASE/boot-log.sh" "$GO" || true)"
BOOT_CAPTURE_ANZAHL="$(grep -Fc "$BASE/boot-capture.sh" "$GO" || true)"
INSTALL_BOOT_ANZAHL="$(grep -Fc "$BASE/install-boot.sh" "$GO" || true)"
RESUME_BOOT_ANZAHL="$(grep -Fc "$BASE/md-migration-boot-resume.sh" "$GO" || true)"

echo "boot-log.sh                 = $BOOT_LOG_ANZAHL"
echo "boot-capture.sh             = $BOOT_CAPTURE_ANZAHL"
echo "install-boot.sh             = $INSTALL_BOOT_ANZAHL"
echo "md-migration-boot-resume.sh = $RESUME_BOOT_ANZAHL"

if [ "$BOOT_LOG_ANZAHL" -gt 1 ] ||
   [ "$BOOT_CAPTURE_ANZAHL" -gt 1 ] ||
   [ "$INSTALL_BOOT_ANZAHL" -gt 1 ] ||
   [ "$RESUME_BOOT_ANZAHL" -gt 1 ]; then
    echo "STOP: Kern-Boot-Hooks sind mehrfach vorhanden."
    exit 1
fi

if [ "$BOOT_LOG_ANZAHL" -eq 1 ] &&
   [ "$BOOT_CAPTURE_ANZAHL" -eq 1 ] &&
   [ "$INSTALL_BOOT_ANZAHL" -eq 1 ] &&
   [ "$RESUME_BOOT_ANZAHL" -eq 1 ]; then

    echo "OK: Kern-Boot-Hooks bereits vollstaendig vorhanden."
    echo "enable-boot.sh wird NICHT erneut ausgefuehrt."
else
    echo "Kern-Boot-Hooks noch nicht vollstaendig."
    echo "Einmalige Einrichtung mit enable-boot.sh."

    /bin/bash "$BASE/enable-boot.sh" || {
        echo "STOP: enable-boot.sh fehlgeschlagen."
        exit 1
    }

    BOOT_LOG_ANZAHL="$(grep -Fc "$BASE/boot-log.sh" "$GO" || true)"
    BOOT_CAPTURE_ANZAHL="$(grep -Fc "$BASE/boot-capture.sh" "$GO" || true)"
    INSTALL_BOOT_ANZAHL="$(grep -Fc "$BASE/install-boot.sh" "$GO" || true)"
    RESUME_BOOT_ANZAHL="$(grep -Fc "$BASE/md-migration-boot-resume.sh" "$GO" || true)"

    if [ "$BOOT_LOG_ANZAHL" -ne 1 ] ||
       [ "$BOOT_CAPTURE_ANZAHL" -ne 1 ] ||
       [ "$INSTALL_BOOT_ANZAHL" -ne 1 ] ||
       [ "$RESUME_BOOT_ANZAHL" -ne 1 ]; then
        echo "STOP: Kern-Boot-Hooks nach enable-boot.sh nicht eindeutig."
        exit 1
    fi

    echo "OK: Kern-Boot-Hooks eingerichtet."
fi

echo
echo "===== 5. FLASH-BOOT-PERSISTENZ ====="

flash_boot_hook_installieren

/bin/bash "$BASE/install-boot.sh" || {
    echo "STOP: install-boot.sh fehlgeschlagen."
    exit 1
}

echo
echo "===== 7. FLASH-ID AKTIVIEREN ====="

/bin/bash "$BASE/install-flash-id.sh" || {
    echo "STOP: install-flash-id.sh fehlgeschlagen."
    exit 1
}

echo
echo "===== 8. ABSCHLUSSKONTROLLE ====="

/bin/bash "$BASE/identity-baseline.sh" \
    --validate "$BASELINE" || {
        echo "STOP: Identity-Baseline nach Installation ungueltig."
        exit 1
    }

echo
echo "===== STRENGER ACTIVATION-PREFLIGHT ====="

if [ "$NEW_SERVER_INSTALL" -eq 1 ]; then
    echo "New-Server: Keine Array-/Pool-Zuweisungen vorhanden."
    echo "Strenger Activation-Preflight fuer bestehende Zuweisungen entfaellt."
else
    /bin/bash "$BASE/activation-preflight.sh" || {
        echo "STOP: Strenger Activation-Preflight nach Udev-Aktivierung fehlgeschlagen."
        exit 1
    }
fi

for REGEL in \
    59-array-serial.rules \
    61-array-serial-nvme.rules \
    61-array-serial-z-usb-sata.rules \
    62-array-serial-partitions.rules \
    63-array-serial-nvme-links.rules \
    64-array-serial-flash.rules
do
    if [ ! -f "/etc/udev/rules.d/$REGEL" ]; then
        echo "STOP: Runtime-Udev-Regel fehlt: $REGEL"
        exit 1
    fi

    if ! cmp -s "$BASE/$REGEL" "/etc/udev/rules.d/$REGEL"; then
        echo "STOP: Runtime-Udev-Regel ist nicht aktuell: $REGEL"
        exit 1
    fi

    echo "UDEV OK: $REGEL"
done

for AUFRUF in \
    "$BASE/boot-log.sh" \
    "$BASE/boot-capture.sh" \
    "$BASE/install-boot.sh" \
    "$BASE/md-migration-boot-resume.sh" \
    "$BASE/install-flash-id.sh"
do
    ANZAHL="$(grep -Fc "$AUFRUF" "$GO" || true)"

    if [ "$ANZAHL" -ne 1 ]; then
        echo "STOP: Persistenter Boot-Hook nicht eindeutig: $AUFRUF"
        exit 1
    fi

    echo "BOOT-HOOK OK: $AUFRUF"
done

echo
echo "===== INSTALLATION ERFOLGREICH ====="
echo "Identity-Baseline: $BASELINE"
echo "Runtime-Udev: OK"
echo "Persistenter Boot-Ablauf: OK"
echo "Flash-ID Runtime: OK"
echo "Flash-ID Boot-Persistenz: OK"
echo
echo "BEREIT_FUER_REBOOT"
