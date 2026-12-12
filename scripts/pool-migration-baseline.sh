#!/bin/bash
#
# topa-LE Unraid Array Serial
#
# Kontrollierter Uebergang zwischen bereits migrierten Pool-CFGs und
# der anschliessenden Aktivierung der persistenten Udev-Identitaeten.
#
# Dieses Skript erzeugt keine Pool-only-Baseline.
# Die Identity-Baseline muss immer alle aktuell gespeicherten
# Array- und Pool-Zuweisungen vollstaendig abdecken.
#
# Sicherheitsprinzip:
# - Eine vorhandene Baseline wird niemals ersetzt.
# - Der normale Activation-Preflight bleibt unveraendert streng.
# - Fuer diesen kontrollierten Uebergang darf ausschliesslich die
#   aktuelle Udev-ID noch von der Projekt-ID abweichen.
# - Gespeicherte Assignment-ID und Projekt-ID muessen bereits
#   uebereinstimmen.
# - Hardware-Zuordnung, Quellen, Eindeutigkeit und Vollstaendigkeit
#   werden durch activation-preflight.sh geprueft.
# - Die erzeugte Baseline wird danach erneut validiert.
#
# Dieses Skript veraendert keine Pool-CFGs und keine Udev-Regeln.
#

set -euo pipefail

BASE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

PREFLIGHT="$BASE/activation-preflight.sh"
BASELINE_HELPER="$BASE/identity-baseline.sh"
BASELINE="$BASE/identity-baseline.tsv"

# Extension is explicit; default creation remains unchanged.
case "${1:-}" in
    --extend)
        [ "$#" -eq 1 ] || exit 2
        MODE="extend"
        ;;
    --create)
        MODE="create"
        [ "$#" -eq 1 ] || {
            echo "Verwendung: $0 [--create | --extend]" >&2
            exit 2
        }
        ;;
    *)
        echo "Verwendung: $0 [--create | --extend]" >&2
        exit 2
        ;;
esac

[ -f "$PREFLIGHT" ] || {
    echo "STOP: activation-preflight.sh fehlt: $PREFLIGHT" >&2
    exit 1
}

[ -f "$BASELINE_HELPER" ] || {
    echo "STOP: identity-baseline.sh fehlt: $BASELINE_HELPER" >&2
    exit 1
}

if [ "$MODE" = "extend" ]; then
    [ -s "$BASELINE" ] || {
        echo "STOP: Existing baseline required."
        exit 1
    }

    /bin/bash "$BASELINE_HELPER" --validate "$BASELINE"

    WORK="$(mktemp -d "$BASE/.baseline-extension.XXXXXX")"
    trap 'rm -rf "$WORK"' EXIT

    CANDIDATE="$WORK/candidate.tsv"
    cp -p "$BASELINE" "$WORK/original.tsv"

    /bin/bash "$PREFLIGHT" --write-transition-baseline "$CANDIDATE"
    /bin/bash "$BASELINE_HELPER" --validate "$CANDIDATE"

    # Every existing identity must remain byte-identical.
    while IFS= read -r ENTRY || [ -n "$ENTRY" ]; do
        if ! grep -Fxq -- "$ENTRY" "$CANDIDATE"; then
            echo "STOP: Existing identity would change or disappear."
            exit 1
        fi
    done < "$WORK/original.tsv"

    cmp -s "$BASELINE" "$WORK/original.tsv" || {
        echo "STOP: Existing baseline changed during preparation."
        exit 1
    }

    if cmp -s "$BASELINE" "$CANDIDATE"; then
        echo "BASELINE_ALREADY_COMPLETE"
        exit 0
    fi

    SAVED="$(mktemp "${BASELINE}.pre-extension.XXXXXX")"
    cp -p "$BASELINE" "$SAVED"
    cmp -s "$BASELINE" "$SAVED"

    chmod 600 "$CANDIDATE"
    mv -f "$CANDIDATE" "$BASELINE"

    if ! /bin/bash "$BASELINE_HELPER" --validate "$BASELINE"; then
        cp -p "$SAVED" "$WORK/restore.tsv"
        mv -f "$WORK/restore.tsv" "$BASELINE"
        sync
        echo "STOP: Original baseline restored."
        exit 1
    fi

    sync
    echo "Backup: $SAVED"
    echo "BASELINE_EXTENSION_OK"
    exit 0
fi

if [ -e "$BASELINE" ]; then
    echo "STOP: Persistente Identity-Baseline existiert bereits:" >&2
    echo "$BASELINE" >&2
    exit 1
fi

echo "===== POOL-MIGRATION – VOLLSTAENDIGE TRANSITION-BASELINE ====="
echo

/bin/bash "$PREFLIGHT" \
    --write-transition-baseline "$BASELINE" || {
        echo "STOP: Vollstaendige Transition-Baseline konnte nicht erzeugt werden." >&2
        exit 1
    }

echo
echo "===== TRANSITION-BASELINE VALIDIEREN ====="

/bin/bash "$BASELINE_HELPER" \
    --validate "$BASELINE" || {
        echo "STOP: Erzeugte Transition-Baseline ist ungueltig." >&2
        exit 1
    }

sync

echo
echo "Identity-Baseline: $BASELINE"
echo "ERGEBNIS: POOL_MIGRATION_BASELINE_OK"
