#!/bin/bash
#
# Autorisierter Udev-Wrapper fuer Partitionen.
#
# Eine Partition darf Projekt-Eigenschaften nur erhalten, wenn ihr
# physisches Parent-Laufwerk durch udev-authorized-id.sh autorisiert ist.

set -euo pipefail

BASE="/boot/config/custom/array-serial"
DISK_AUTH="$BASE/udev-authorized-id.sh"
TIMEOUT=20

PARTITION="${1:-}"

[ -n "$PARTITION" ] || exit 1
[ -b "$PARTITION" ] || exit 1
[ -f "$DISK_AUTH" ] || exit 1

NAME="${PARTITION##*/}"

SYSDEV="$(readlink -f "/sys/class/block/$NAME" 2>/dev/null)" || exit 1
[ -n "$SYSDEV" ] || exit 1

PARENT_SYS="$(dirname "$SYSDEV")"
PARENT_NAME="${PARENT_SYS##*/}"

case "$PARENT_NAME" in
    sd[a-z]*|nvme[0-9]*n[0-9]*)
        ;;
    *)
        exit 1
        ;;
esac

PARENT="/dev/$PARENT_NAME"

[ -b "$PARENT" ] || exit 1

# Parent auch unabhaengig ueber lsblk pruefen.
LSBLK_PARENT="$(
    lsblk -ndo PKNAME "$PARTITION" 2>/dev/null |
        awk 'NF {print; exit}'
)" || exit 1

[ "$LSBLK_PARENT" = "$PARENT_NAME" ] || exit 1

# Genau eine autorisierte Hardwareermittlung.
DISK_AUSGABE="$(
    timeout "$TIMEOUT" \
        /bin/bash "$DISK_AUTH" "$PARENT" \
        2>/dev/null
)" || exit 1

wert() {
    printf '%s\n' "$DISK_AUSGABE" |
        awk -F= -v key="$1" '
            $1 == key {
                count++
                value = substr($0, index($0, "=") + 1)
            }
            END {
                if (count != 1 || value == "") exit 1
                print value
            }
        '
}

MARKER="$(wert TOPA_ARRAY_SERIAL_AUTHORIZED)" || exit 1
SOURCE="$(wert IDENTITY_SOURCE)" || exit 1
SHORT="$(wert ID_SERIAL_SHORT)" || exit 1
SERIAL="$(wert ID_SERIAL)" || exit 1

[ "$MARKER" = "1" ] || exit 1

case "$SOURCE" in
    ATA|NVME|USB_SAT) ;;
    *) exit 1 ;;
esac

printf 'TOPA_ARRAY_SERIAL_AUTHORIZED=1\n'
printf 'IDENTITY_SOURCE=%s\n' "$SOURCE"

case "$SOURCE" in
    ATA|USB_SAT)
        printf 'ID_BUS=ata\n'
        ;;
esac

printf 'ID_SERIAL_SHORT=%s\n' "$SHORT"
printf 'ID_SERIAL=%s\n' "$SERIAL"
printf 'ID_SERIAL_PARENT=%s\n' "$PARENT_NAME"
