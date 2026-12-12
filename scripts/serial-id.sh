#!/bin/bash

# topa-LE Unraid Array Serial
#
# Ermittelt die echte Hardware-Identitaet eines Laufwerks.
#
# Hardware-Identitaet:
#   SMART-Modell + echte SMART-Seriennummer
#
# Sichtbare Kennung:
#   Hardware-ID
#   plus Transporthinweis bei physischem USB
#
# Beispiele:
#   WDC-WD40EFRX-68N32N0-WD-WCC7K5ZJKT08
#   WDC-WD40EFRX-68N32N0-WD-WCC7K5ZJKT08-USB3
#
# ID_SERIAL_SHORT bleibt immer die echte Hardware-Seriennummer.

set -euo pipefail

NO_CACHE=0

if [ "${1:-}" = "--no-cache" ]; then
    NO_CACHE=1
    shift
fi

[ "$#" -eq 1 ] || exit 1

DISK="$1"

if [[ ! "$DISK" =~ ^/dev/(sd[a-z]+|hd[a-z]+|nvme[0-9]+n[0-9]+|vd[a-z]+)$ ]] ||
   [ ! -b "$DISK" ]; then
    exit 1
fi

for PROGRAMM in smartctl jq; do
    command -v "$PROGRAMM" >/dev/null 2>&1 || exit 1
done

VERZEICHNIS="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
FORMATIERER="$VERZEICHNIS/format-disk-id.sh"
TRANSPORT_ERKENNUNG="$VERZEICHNIS/detect-transport.sh"

[ -r "$FORMATIERER" ] || exit 1
[ -r "$TRANSPORT_ERKENNUNG" ] || exit 1

CACHE_RESOLVER="$VERZEICHNIS/resolve-cached-id.sh"
IDENTITY_CACHE="/boot/config/custom/array-serial/identity-cache.tsv"

# Schneller persistenter Pfad fuer Laufwerke, deren Bridge die echte
# Hardware-Identitaet zur Bootzeit nicht verlaesslich bereitstellt.
#
# Nur ein eindeutiger, sicher passender Cache-Eintrag wird akzeptiert.
# Ohne Treffer geht die normale Hardware-Erkennung unveraendert weiter.
if [ "$NO_CACHE" -eq 0 ] &&
   [ -r "$CACHE_RESOLVER" ] &&
   [ -r "$IDENTITY_CACHE" ]; then
    if CACHE_ID="$(bash "$CACHE_RESOLVER" "$DISK" "$IDENTITY_CACHE" 2>/dev/null)"; then
        printf 'IDENTITY_SOURCE=CACHE\n'
        printf '%s\n' "$CACHE_ID"
        exit 0
    fi
fi

TRANSPORT="$(bash "$TRANSPORT_ERKENNUNG" "$DISK")" || exit 1

JSON=""

case "$TRANSPORT" in
    USB1|USB2|USB3|USB)
        # Bei USB-SATA nur die echte Laufwerksidentitaet hinter der Bridge
        # akzeptieren. Wenn SAT keine eindeutige Identitaet liefert,
        # wird keine Adapter-/Bridge-Kennung als Ersatz erfunden.
        JSON="$(smartctl -i -d sat -j "$DISK" 2>/dev/null)" || exit 1
        ;;
    *)
        JSON="$(smartctl -i -j "$DISK" 2>/dev/null)" || exit 1
        ;;
esac

SERIENNUMMER="$(
    printf '%s\n' "$JSON" |
        jq -r '.serial_number // empty' 2>/dev/null
)" || exit 1

MODELL="$(
    printf '%s\n' "$JSON" |
        jq -r '.model_name // empty' 2>/dev/null
)" || exit 1

if [[ ! "$SERIENNUMMER" =~ ^[A-Za-z0-9-]+$ ]] ||
   [[ "$SERIENNUMMER" =~ ^0+$ ]]; then
    exit 1
fi

[ -n "$MODELL" ] || exit 1

if [[ ! "$MODELL" =~ ^[A-Za-z0-9._\ -]+$ ]]; then
    exit 1
fi

HARDWARE_ID="$(
    bash "$FORMATIERER" "$MODELL" "$SERIENNUMMER"
)" || exit 1

case "$TRANSPORT" in
    USB1|USB2|USB3|USB)
        IDENTITY_SOURCE="USB_SAT"
        KENNUNG="${HARDWARE_ID}-USB"
        ;;
    NVME)
        IDENTITY_SOURCE="NVME"
        KENNUNG="$HARDWARE_ID"
        ;;
    *)
        IDENTITY_SOURCE="ATA"
        KENNUNG="$HARDWARE_ID"
        ;;
esac

printf 'IDENTITY_SOURCE=%s\n' "$IDENTITY_SOURCE"

# serial-id.sh liefert bei erfolgreicher eigener Hardware-Erkennung
# einen vollständigen Metadatensatz. Damit hängt die Geräteidentität
# nicht davon ab, ob ata_id bei einer USB-SATA-Bridge erfolgreich war.
case "$IDENTITY_SOURCE" in
    USB_SAT|ATA)
        printf 'ID_BUS=ata\n'
        printf 'ID_MODEL=%s\n' "${HARDWARE_ID%-${SERIENNUMMER}}"
        ;;
esac

printf 'ID_SERIAL_SHORT=%s\n' "$SERIENNUMMER"
printf 'ID_SERIAL=%s\n' "$KENNUNG"
