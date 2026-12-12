#!/bin/bash
set -euo pipefail

BASE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BASE

python3 - <<'PY'
from pathlib import Path
import os
import re
import sys

base = Path(os.environ["BASE"])
scripts = base / "scripts"
fehler = 0

namen = {
    "sata": "59-array-serial.rules",
    "nvme": "61-array-serial-nvme.rules",
    "usb": "61-array-serial-z-usb-sata.rules",
    "partitionen": "62-array-serial-partitions.rules",
    "links": "63-array-serial-nvme-links.rules",
}

def pruefen(name, bedingung):
    global fehler
    if bedingung:
        print("OK:", name)
    else:
        print("FEHLER:", name)
        fehler += 1

print("===== REGELDATEIEN =====")

texte = {}
for schluessel, dateiname in namen.items():
    pfad = scripts / dateiname
    pruefen("Datei vorhanden: " + dateiname, pfad.is_file())
    texte[schluessel] = pfad.read_text() if pfad.is_file() else ""

print()
print("===== REGELREIHENFOLGE =====")

sortiert = sorted(p.name for p in scripts.glob("*.rules"))
erwartet = [
    namen["sata"],
    namen["nvme"],
    namen["usb"],
    namen["partitionen"],
    namen["links"],
]

pruefen(
    "59 vor 61 NVMe vor 61 USB-SATA vor 62 vor 63",
    all(name in sortiert for name in erwartet)
    and [sortiert.index(name) for name in erwartet]
        == sorted(sortiert.index(name) for name in erwartet)
)

pruefen(
    "USB-SATA-Regel nach Standardregel 60",
    namen["usb"] > "60-persistent-storage.rules"
)

print()
print("===== NVME =====")

pruefen(
    "NVMe-Regel mit autorisiertem Resolver",
    bool(re.search(
        r'(?m)^ACTION=="add\|change".*'
        r'KERNEL=="nvme\[0-9\]\*n\[0-9\]\*".*'
        r'IMPORT\{program\}=".*/udev-authorized-id\.sh /dev/%k"$',
        texte["nvme"]
    ))
)

print()
print("===== USB-SATA =====")

usb_regeln = [
    zeile for zeile in texte["usb"].splitlines()
    if zeile.strip() and not zeile.lstrip().startswith("#")
]

pruefen(
    "Genau eine aktive USB-SATA-Regel",
    len(usb_regeln) == 1
)

pruefen(
    "USB-SATA nur fuer USB-Datentraeger mit Baseline-Resolver",
    len(usb_regeln) == 1
    and all(muster in usb_regeln[0] for muster in (
        'ACTION=="add|change"',
        'SUBSYSTEM=="block"',
        'ENV{DEVTYPE}=="disk"',
        'KERNEL=="sd*[!0-9]"',
        'SUBSYSTEMS=="usb"',
        'IMPORT{program}="/bin/bash '
        '/boot/config/custom/array-serial/udev-authorized-id.sh /dev/%k"'
    ))
)

print()
print("===== SATA =====")

pruefen(
    "Bestehende SATA-Regel 59 bleibt vorhanden",
    bool(re.search(
        r'(?m)^ACTION=="add".*'
        r'KERNEL=="sd\*\[!0-9\]".*'
        r'udev-authorized-id\.sh',
        texte["sata"]
    ))
)

print()
print("===== PARTITIONEN UND LINKS =====")

pruefen(
    "Partitionsregel",
    'ENV{DEVTYPE}=="partition"' in texte["partitionen"]
)

pruefen(
    "NVMe-Link verwendet ID_SERIAL",
    'SYMLINK+="disk/by-id/nvme-$env{ID_SERIAL}"'
    in texte["links"]
)

print()
print("===== INSTALLER UND ORCHESTRATOR =====")

installer = (scripts / "install-boot.sh").read_text()
orchestrator = (scripts / "unraid-orchestrator.sh").read_text()

pruefen(
    "Installer enthaelt USB-SATA-Quelle und Ziel",
    'REGEL_USB_QUELLE="$QUELLE/' + namen["usb"] + '"' in installer
    and 'REGEL_USB_ZIEL="/etc/udev/rules.d/' + namen["usb"] + '"'
        in installer
    and installer.count('"$REGEL_USB_QUELLE"') >= 2
    and '"$REGEL_USB_QUELLE|$REGEL_USB_ZIEL"' in installer
)

pruefen(
    "Orchestrator prueft USB-SATA-Projektdatei und Runtime",
    orchestrator.count(namen["usb"]) == 2
)

print()
print("===== ERGEBNIS =====")

if fehler:
    print(f"REGRESSIONSTEST_FEHLGESCHLAGEN: {fehler}")
    sys.exit(1)

print("REGRESSIONSTEST_BESTANDEN")
PY
