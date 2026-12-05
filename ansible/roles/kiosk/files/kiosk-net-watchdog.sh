#!/bin/bash
# Kiosk network watchdog: self-heal lost connectivity without human action.
# Restarts NetworkManager after 5 min offline and reboots with exponential
# backoff starting at 15 min (15m -> 30m -> 1h -> 2h -> 4h cap). Runs from a
# systemd timer and acts locally so it works even when the network is down.
set -euo pipefail

STATE_FILE="${WATCHDOG_STATE_FILE:-/run/kiosk-net-watchdog.age}"
REBOOT_COUNT_FILE="${WATCHDOG_REBOOT_COUNT_FILE:-/var/lib/kiosk-net-watchdog/reboots}"
UPTIME_FILE="${WATCHDOG_UPTIME_FILE:-/proc/uptime}"
FALLBACK_HOST="${WATCHDOG_FALLBACK_HOST:-1.1.1.1}"
NM_RESTART_AGE="${WATCHDOG_NM_RESTART_AGE:-300}"
BASE_REBOOT_AGE="${WATCHDOG_BASE_REBOOT_AGE:-900}"
MAX_BACKOFF_SHIFT="${WATCHDOG_MAX_BACKOFF_SHIFT:-4}"

write_atomic() {
    local path="$1"
    local value="$2"
    local dir tmp
    dir=$(dirname "${path}")
    mkdir -p "${dir}"
    tmp=$(mktemp "${dir}/.tmp.XXXXXX")
    if ! printf '%s\n' "${value}" > "${tmp}" || ! mv -f "${tmp}" "${path}"; then
        rm -f "${tmp}"
        return 1
    fi
}

# Capture monotonic clock BEFORE pinging so ping timeouts cannot skew AGE.
NOW_RAW=$(awk '{if ($1 ~ /^[0-9]+(\.[0-9]+)?$/) {sub(/\..*/, "", $1); print $1} exit}' "${UPTIME_FILE}" 2>/dev/null || true)
if [[ "${NOW_RAW}" =~ ^[0-9]{1,12}$ ]]; then
    NOW=$(( 10#${NOW_RAW} ))
else
    NOW=$(( 10#$(date +%s) ))
fi

GW=$(ip route show default 2>/dev/null | awk '$2 == "via" && $3 != "" {print $3; exit}' || true)

OFFLINE=1
if [ -n "${GW}" ] && ping -c1 -W3 "${GW}" >/dev/null 2>&1; then
    OFFLINE=0
elif ping -c1 -W3 "${FALLBACK_HOST}" >/dev/null 2>&1; then
    OFFLINE=0
fi

if [ "${OFFLINE}" -eq 0 ]; then
    rm -f "${STATE_FILE}" "${REBOOT_COUNT_FILE}"
    exit 0
fi

FIRST=""
if [ -r "${STATE_FILE}" ]; then
    RAW_FIRST=$(cat "${STATE_FILE}" 2>/dev/null || true)
    if [[ "${RAW_FIRST}" =~ ^[0-9]{1,12}$ ]]; then
        FIRST=$(( 10#${RAW_FIRST} ))
    fi
fi

if [ -z "${FIRST}" ] || [ "${NOW}" -lt "${FIRST}" ]; then
    write_atomic "${STATE_FILE}" "${NOW}"
    logger -t kiosk-net-watchdog "connectivity lost, grace clock started"
    exit 0
fi

REBOOTS=0
if [ -r "${REBOOT_COUNT_FILE}" ]; then
    RAW_REBOOTS=$(cat "${REBOOT_COUNT_FILE}" 2>/dev/null || true)
    if [[ "${RAW_REBOOTS}" =~ ^[0-9]{1,6}$ ]]; then
        REBOOTS=$(( 10#${RAW_REBOOTS} ))
    fi
fi

SHIFT=${REBOOTS}
if [ "${SHIFT}" -gt "${MAX_BACKOFF_SHIFT}" ]; then
    SHIFT=${MAX_BACKOFF_SHIFT}
fi
REBOOT_AGE=$(( BASE_REBOOT_AGE * (1 << SHIFT) ))

AGE=$(( NOW - FIRST ))
if [ "${AGE}" -ge "${REBOOT_AGE}" ]; then
    NEXT_REBOOTS=$(( REBOOTS + 1 ))
    logger -t kiosk-net-watchdog "offline for ${AGE}s (attempt ${NEXT_REBOOTS}, threshold ${REBOOT_AGE}s), rebooting as last resort"
    write_atomic "${REBOOT_COUNT_FILE}" "${NEXT_REBOOTS}"
    rm -f "${STATE_FILE}"
    systemctl reboot
elif [ "${AGE}" -ge "${NM_RESTART_AGE}" ]; then
    logger -t kiosk-net-watchdog "offline for ${AGE}s, restarting NetworkManager"
    systemctl restart --no-block NetworkManager
fi
