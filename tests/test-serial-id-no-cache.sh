#!/bin/bash
set -euo pipefail

BASE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT

mkdir -p "$TMP/bin"

cp "$BASE/scripts/serial-id.sh" "$TMP/serial-id.sh"
cp "$BASE/scripts/format-disk-id.sh" "$TMP/format-disk-id.sh"

cat > "$TMP/detect-transport.sh" <<'MOCK'
#!/bin/bash
printf '%s\n' "${TEST_USB_TRANSPORT:-USB3}"
MOCK

cat > "$TMP/resolve-cached-id.sh" <<'MOCK'
#!/bin/bash
printf 'ID_SERIAL_SHORT=CACHESERIAL\n'
printf 'ID_SERIAL=TEST-DISK-CACHESERIAL-USB3\n'
MOCK

cat > "$TMP/bin/smartctl" <<'MOCK'
#!/bin/bash
printf '{"model_name":"WDC WD20EFZX-68AWUN0","serial_number":"WD-WX32DB1AR37D"}\n'
MOCK

chmod +x "$TMP/detect-transport.sh" \
    "$TMP/resolve-cached-id.sh" "$TMP/bin/smartctl"

touch "$TMP/identity-cache.tsv"

python3 - "$TMP/serial-id.sh" "$TMP/identity-cache.tsv" <<'PY'
from pathlib import Path
import sys

script = Path(sys.argv[1])
cache = Path(sys.argv[2])
text = script.read_text()

old_device = '[ ! -b "$DISK" ]'
if text.count(old_device) != 1:
    raise SystemExit("STOP: Geraetepruefung nicht eindeutig.")

text = text.replace(
    old_device,
    '[ "$DISK" != "/dev/sdz" ]'
)

old_cache = 'IDENTITY_CACHE="/boot/config/custom/array-serial/identity-cache.tsv"'
if text.count(old_cache) != 1:
    raise SystemExit("STOP: Cache-Pfad nicht eindeutig.")

text = text.replace(
    old_cache,
    'IDENTITY_CACHE="' + str(cache) + '"'
)

script.write_text(text)
PY

export PATH="$TMP/bin:$PATH"

echo "===== 1. NORMALER AUFRUF MIT CACHE ====="
NORMAL="$(bash "$TMP/serial-id.sh" /dev/sdz)"
printf '%s\n' "$NORMAL"

grep -Fxq 'IDENTITY_SOURCE=CACHE' <<< "$NORMAL"
grep -Fxq 'ID_SERIAL=TEST-DISK-CACHESERIAL-USB3' <<< "$NORMAL"

if grep -Fq 'WD-WX32DB1AR37D' <<< "$NORMAL"; then
    echo "FEHLER: Normaler Aufruf hat Cache unerwartet ignoriert."
    exit 1
fi

echo "OK: Normaler Aufruf verwendet Cache."

echo
echo "===== 2. CACHE-FREIER AUFRUF ====="
OHNE_CACHE="$(bash "$TMP/serial-id.sh" --no-cache /dev/sdz)"
printf '%s\n' "$OHNE_CACHE"

grep -Fxq 'IDENTITY_SOURCE=USB_SAT' <<< "$OHNE_CACHE"
grep -Fxq 'ID_SERIAL_SHORT=WD-WX32DB1AR37D' <<< "$OHNE_CACHE"
grep -Fxq \
    'ID_SERIAL=WDC-WD20EFZX-68AWUN0-WD-WX32DB1AR37D-USB' \
    <<< "$OHNE_CACHE"

if grep -Fq 'CACHESERIAL' <<< "$OHNE_CACHE"; then
    echo "FEHLER: Cache-Kennung im cachefreien Modus."
    exit 1
fi

echo "OK: --no-cache verwendet simulierte SMART-Hardwarekennung."

echo

echo
echo "===== 3. USB2-/USB3-STABILITAET ====="

USB2_AUSGABE="$(
    TEST_USB_TRANSPORT=USB2 bash "$TMP/serial-id.sh" --no-cache /dev/sdz
)"

USB3_AUSGABE="$(
    TEST_USB_TRANSPORT=USB3 bash "$TMP/serial-id.sh" --no-cache /dev/sdz
)"

USB2_ID="$(sed -n 's/^ID_SERIAL=//p' <<< "$USB2_AUSGABE")"
USB3_ID="$(sed -n 's/^ID_SERIAL=//p' <<< "$USB3_AUSGABE")"

printf 'USB2: %s\\n' "$USB2_ID"
printf 'USB3: %s\\n' "$USB3_ID"

[ -n "$USB2_ID" ] || exit 1
[ "$USB2_ID" = "$USB3_ID" ] || {
    echo "FEHLER: USB-Identitaeten unterscheiden sich."
    exit 1
}

echo "OK: USB2 und USB3 ergeben dieselbe Festplattenkennung."

echo "CACHE_FUNKTIONSTEST_BESTANDEN"
