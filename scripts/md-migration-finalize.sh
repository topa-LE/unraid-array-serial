#!/bin/bash
# Safe MD runtime handover after identity migration.
# Source this module; never start an array here.

md_finalize() {
    local state resync attempt

    state="$(md_finalize_read mdState)" || return 1
    resync="$(md_finalize_read mdResync)" || return 1

    case "$state" in
        STARTED|STOPPED) ;;
        *)
            echo "[FAIL] Unexpected MD state: $state"
            return 1
            ;;
    esac

    if [ "$resync" != "0" ]; then
        echo "[FAIL] Active parity operation"
        return 1
    fi

    if ! md_finalize_mounts_clear; then
        echo "[FAIL] Active array filesystem or mount check failed"
        return 1
    fi

    if [ "$state" = "STOPPED" ]; then
        echo "[PASS] MD already stopped"
        return 0
    fi

    md_finalize_stop || return 1

    for ((attempt=1; attempt<=15; attempt++)); do
        state="$(md_finalize_read mdState)" || return 1

        if [ "$state" = "STOPPED" ]; then
            echo "[PASS] MD runtime stopped"
            return 0
        fi

        md_finalize_wait
    done

    echo "[FAIL] MD stop not confirmed"
    return 1
}

md_finalize_read() {
    awk -F= -v key="$1" '
        $1 == key { print $2; found=1 }
        END { if (!found) exit 1 }
    ' /proc/mdstat
}

md_finalize_mounts_clear() {
    local mounts

    mounts="$(findmnt -rn -o SOURCE,TARGET)" || return 1

    if grep -Eq '^/dev/md| /mnt/(disk[0-9]+|cache|user|user0)(/|$)' \
        <<< "$mounts"; then
        return 1
    fi

    return 0
}

md_finalize_stop() {
    printf '%s\n' stop > /proc/mdcmd
}

md_finalize_wait() {
    sleep 1
}
