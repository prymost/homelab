#!/bin/bash
# Unit tests for ansible/roles/kiosk/files/kiosk-net-watchdog.sh using stubbed system binaries.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
WATCHDOG_SCRIPT="${SCRIPT_DIR}/../files/kiosk-net-watchdog.sh"

TMPDIR_ROOT=$(mktemp -d)
trap 'rm -rf "${TMPDIR_ROOT}"' EXIT

STUB_BIN="${TMPDIR_ROOT}/bin"
mkdir -p "${STUB_BIN}"

export WATCHDOG_STATE_FILE="${TMPDIR_ROOT}/run/kiosk-net-watchdog.age"
export WATCHDOG_REBOOT_COUNT_FILE="${TMPDIR_ROOT}/var/lib/kiosk-net-watchdog/reboots"
export WATCHDOG_UPTIME_FILE="${TMPDIR_ROOT}/proc_uptime"
export PATH="${STUB_BIN}:${PATH}"

CALL_LOG="${TMPDIR_ROOT}/systemctl.calls"
PING_MODE_FILE="${TMPDIR_ROOT}/ping.mode"
IP_ROUTE_FILE="${TMPDIR_ROOT}/ip.route"
PING_ADVANCE_FILE="${TMPDIR_ROOT}/ping.advance"

cat > "${STUB_BIN}/ip" <<'EOF'
#!/bin/bash
set -euo pipefail
cat "${STUB_IP_ROUTE_FILE}"
EOF

cat > "${STUB_BIN}/ping" <<'EOF'
#!/bin/bash
set -euo pipefail
target="${@: -1}"
if [ -r "${STUB_PING_ADVANCE_FILE}" ]; then
    adv=$(cat "${STUB_PING_ADVANCE_FILE}")
    if [ "${adv}" -gt 0 ]; then
        cur=$(awk '{print int($1)}' "${WATCHDOG_UPTIME_FILE}")
        echo "$(( cur + adv )).00 0.00" > "${WATCHDOG_UPTIME_FILE}"
    fi
fi
mode=$(cat "${STUB_PING_MODE_FILE}")
case "${mode}" in
    all_ok) exit 0 ;;
    gw_only)
        if [ "${target}" = "192.168.50.1" ]; then
            exit 0
        fi
        exit 1
        ;;
    fallback_only)
        if [ "${target}" = "1.1.1.1" ]; then
            exit 0
        fi
        exit 1
        ;;
    all_fail) exit 1 ;;
    *) exit 1 ;;
esac
EOF

cat > "${STUB_BIN}/date" <<'EOF'
#!/bin/bash
set -euo pipefail
if [ -n "${STUB_DATE_EPOCH:-}" ]; then
    echo "${STUB_DATE_EPOCH}"
else
    PATH="${PATH#*:}" exec date "$@"
fi
EOF

cat > "${STUB_BIN}/logger" <<'EOF'
#!/bin/bash
exit 0
EOF

cat > "${STUB_BIN}/systemctl" <<'EOF'
#!/bin/bash
set -euo pipefail
echo "$*" >> "${STUB_CALL_LOG}"
EOF

chmod +x "${STUB_BIN}/ip" "${STUB_BIN}/ping" "${STUB_BIN}/date" "${STUB_BIN}/logger" "${STUB_BIN}/systemctl"

export STUB_CALL_LOG="${CALL_LOG}"
export STUB_PING_MODE_FILE="${PING_MODE_FILE}"
export STUB_IP_ROUTE_FILE="${IP_ROUTE_FILE}"
export STUB_PING_ADVANCE_FILE="${PING_ADVANCE_FILE}"

assert_eq() {
    local expected="$1"
    local actual="$2"
    local msg="$3"
    if [ "${expected}" != "${actual}" ]; then
        echo "FAIL: ${msg} (expected='${expected}', actual='${actual}')" >&2
        exit 1
    fi
}

assert_file_absent() {
    local path="$1"
    local msg="$2"
    if [ -e "${path}" ]; then
        echo "FAIL: ${msg} (expected '${path}' to be absent)" >&2
        exit 1
    fi
}

assert_file_value() {
    local path="$1"
    local expected="$2"
    local msg="$3"
    if [ ! -r "${path}" ]; then
        echo "FAIL: ${msg} (expected '${path}' to exist)" >&2
        exit 1
    fi
    local actual
    actual=$(cat "${path}")
    assert_eq "${expected}" "${actual}" "${msg}"
}

reset_env() {
    rm -rf "${TMPDIR_ROOT}/run" "${TMPDIR_ROOT}/var" "${CALL_LOG}"
    mkdir -p "${TMPDIR_ROOT}/run" "$(dirname "${WATCHDOG_REBOOT_COUNT_FILE}")"
    : > "${CALL_LOG}"
    echo "default via 192.168.50.1 dev wlan0" > "${IP_ROUTE_FILE}"
    echo "all_fail" > "${PING_MODE_FILE}"
    echo "0" > "${PING_ADVANCE_FILE}"
    echo "1000.00 0.00" > "${WATCHDOG_UPTIME_FILE}"
}

# 1. Online via default gateway (only GW reachable, 1.1.1.1 fails) clears both state files.
reset_env
echo "gw_only" > "${PING_MODE_FILE}"
echo "900" > "${WATCHDOG_STATE_FILE}"
echo "2" > "${WATCHDOG_REBOOT_COUNT_FILE}"
"${WATCHDOG_SCRIPT}"
assert_file_absent "${WATCHDOG_STATE_FILE}" "case 1: state cleared when online via GW"
assert_file_absent "${WATCHDOG_REBOOT_COUNT_FILE}" "case 1: reboot counter cleared when online via GW"
assert_eq "" "$(cat "${CALL_LOG}")" "case 1: no systemctl call when online"

# 2. Unreachable gateway / empty route / interface-only route with 1.1.1.1 fallback clears state.
reset_env
echo "fallback_only" > "${PING_MODE_FILE}"
echo "default dev wg0 scope link" > "${IP_ROUTE_FILE}"
echo "900" > "${WATCHDOG_STATE_FILE}"
echo "1" > "${WATCHDOG_REBOOT_COUNT_FILE}"
"${WATCHDOG_SCRIPT}"
assert_file_absent "${WATCHDOG_STATE_FILE}" "case 2a: interface-only route uses 1.1.1.1 fallback"
assert_file_absent "${WATCHDOG_REBOOT_COUNT_FILE}" "case 2a: reboot counter cleared on fallback"
: > "${IP_ROUTE_FILE}"
echo "900" > "${WATCHDOG_STATE_FILE}"
"${WATCHDOG_SCRIPT}"
assert_file_absent "${WATCHDOG_STATE_FILE}" "case 2b: empty route uses 1.1.1.1 fallback"
echo "default via 192.168.50.1 dev wlan0" > "${IP_ROUTE_FILE}"
echo "900" > "${WATCHDOG_STATE_FILE}"
echo "1" > "${WATCHDOG_REBOOT_COUNT_FILE}"
"${WATCHDOG_SCRIPT}"
assert_file_absent "${WATCHDOG_STATE_FILE}" "case 2c: unreachable GW falls back to 1.1.1.1"
assert_file_absent "${WATCHDOG_REBOOT_COUNT_FILE}" "case 2c: reboot counter cleared on GW fallback"
assert_eq "" "$(cat "${CALL_LOG}")" "case 2: no systemctl call when fallback reachable"

# 3. First offline detection writes pre-ping NOW to STATE_FILE with no systemctl call.
reset_env
echo "1234.56 0.00" > "${WATCHDOG_UPTIME_FILE}"
"${WATCHDOG_SCRIPT}"
assert_file_value "${WATCHDOG_STATE_FILE}" "1234" "case 3: grace clock started at 1234"
assert_eq "" "$(cat "${CALL_LOG}")" "case 3: no systemctl call on initial failure"

# 4. Offline with AGE=299 preserves STATE_FILE with no systemctl call.
reset_env
echo "1000" > "${WATCHDOG_STATE_FILE}"
echo "1299.00 0.00" > "${WATCHDOG_UPTIME_FILE}"
"${WATCHDOG_SCRIPT}"
assert_file_value "${WATCHDOG_STATE_FILE}" "1000" "case 4: state preserved at AGE=299"
assert_eq "" "$(cat "${CALL_LOG}")" "case 4: no systemctl call at AGE=299"

# 5. Offline with AGE=300 calls systemctl restart --no-block NetworkManager and preserves STATE_FILE.
reset_env
echo "1000" > "${WATCHDOG_STATE_FILE}"
echo "1300.00 0.00" > "${WATCHDOG_UPTIME_FILE}"
"${WATCHDOG_SCRIPT}"
assert_file_value "${WATCHDOG_STATE_FILE}" "1000" "case 5: state preserved after NM restart"
assert_eq "restart --no-block NetworkManager" "$(cat "${CALL_LOG}")" "case 5: NM restart triggered at AGE=300"

# 6. Post-ping timestamp skew check: 6s ping on Run 1 does not delay Run 2 NM restart at +300s.
reset_env
echo "1000.00 0.00" > "${WATCHDOG_UPTIME_FILE}"
echo "3" > "${PING_ADVANCE_FILE}" # 2 pings * 3s = +6s during Run 1
"${WATCHDOG_SCRIPT}"
assert_file_value "${WATCHDOG_STATE_FILE}" "1000" "case 6: Run 1 captures pre-ping uptime 1000"
echo "0" > "${PING_ADVANCE_FILE}"
echo "1300.00 0.00" > "${WATCHDOG_UPTIME_FILE}"
"${WATCHDOG_SCRIPT}"
assert_eq "restart --no-block NetworkManager" "$(cat "${CALL_LOG}")" "case 6: Run 2 triggers NM restart at exact +300s"

# 7. Offline with AGE=900 and REBOOTS=0 increments reboot counter, deletes STATE_FILE, calls reboot.
reset_env
echo "1000" > "${WATCHDOG_STATE_FILE}"
echo "1900.00 0.00" > "${WATCHDOG_UPTIME_FILE}"
"${WATCHDOG_SCRIPT}"
assert_file_absent "${WATCHDOG_STATE_FILE}" "case 7: state deleted before reboot"
assert_file_value "${WATCHDOG_REBOOT_COUNT_FILE}" "1" "case 7: reboot counter incremented to 1"
assert_eq "reboot" "$(cat "${CALL_LOG}")" "case 7: reboot triggered at AGE=900"

# 8. Exponential backoff and shift cap (REBOOTS=1 -> 1800s; REBOOTS=10 -> capped at 14400s).
reset_env
echo "1" > "${WATCHDOG_REBOOT_COUNT_FILE}"
echo "1000" > "${WATCHDOG_STATE_FILE}"
echo "1900.00 0.00" > "${WATCHDOG_UPTIME_FILE}"
"${WATCHDOG_SCRIPT}"
assert_eq "restart --no-block NetworkManager" "$(cat "${CALL_LOG}")" "case 8a: REBOOTS=1 at AGE=900 restarts NM instead of rebooting"
: > "${CALL_LOG}"
echo "2800.00 0.00" > "${WATCHDOG_UPTIME_FILE}"
"${WATCHDOG_SCRIPT}"
assert_file_value "${WATCHDOG_REBOOT_COUNT_FILE}" "2" "case 8b: REBOOTS=1 at AGE=1800 increments to 2"
assert_eq "reboot" "$(cat "${CALL_LOG}")" "case 8b: REBOOTS=1 triggers reboot at AGE=1800"

reset_env
echo "10" > "${WATCHDOG_REBOOT_COUNT_FILE}"
echo "1000" > "${WATCHDOG_STATE_FILE}"
echo "15399.00 0.00" > "${WATCHDOG_UPTIME_FILE}" # AGE=14399 < 14400 (900 * 16)
"${WATCHDOG_SCRIPT}"
assert_eq "restart --no-block NetworkManager" "$(cat "${CALL_LOG}")" "case 8c: REBOOTS=10 caps threshold at 14400s"
: > "${CALL_LOG}"
echo "15400.00 0.00" > "${WATCHDOG_UPTIME_FILE}" # AGE=14400
"${WATCHDOG_SCRIPT}"
assert_file_value "${WATCHDOG_REBOOT_COUNT_FILE}" "11" "case 8d: REBOOTS=10 increments to 11 at AGE=14400"
assert_eq "reboot" "$(cat "${CALL_LOG}")" "case 8d: REBOOTS=10 triggers reboot at AGE=14400"

# 9. Empty/corrupt state files, oversized reboot counter, and leading zeros are handled safely.
reset_env
: > "${WATCHDOG_STATE_FILE}"
echo "2000.00 0.00" > "${WATCHDOG_UPTIME_FILE}"
"${WATCHDOG_SCRIPT}"
assert_file_value "${WATCHDOG_STATE_FILE}" "2000" "case 9a: empty STATE_FILE resets grace clock without reboot"
assert_eq "" "$(cat "${CALL_LOG}")" "case 9a: no systemctl call on empty STATE_FILE"

reset_env
echo "corrupt-data" > "${WATCHDOG_STATE_FILE}"
echo "2000.00 0.00" > "${WATCHDOG_UPTIME_FILE}"
"${WATCHDOG_SCRIPT}"
assert_file_value "${WATCHDOG_STATE_FILE}" "2000" "case 9b: non-numeric STATE_FILE resets grace clock"
assert_eq "" "$(cat "${CALL_LOG}")" "case 9b: no systemctl call on corrupt STATE_FILE"

reset_env
echo "999999999999999999999" > "${WATCHDOG_REBOOT_COUNT_FILE}"
echo "1000" > "${WATCHDOG_STATE_FILE}"
echo "1900.00 0.00" > "${WATCHDOG_UPTIME_FILE}"
"${WATCHDOG_SCRIPT}"
assert_file_value "${WATCHDOG_REBOOT_COUNT_FILE}" "1" "case 9c: oversized REBOOT_COUNT_FILE falls back to 0->1"
assert_eq "reboot" "$(cat "${CALL_LOG}")" "case 9c: triggers base reboot threshold"

reset_env
echo "08" > "${WATCHDOG_REBOOT_COUNT_FILE}"
echo "0800" > "${WATCHDOG_STATE_FILE}"
echo "1100.00 0.00" > "${WATCHDOG_UPTIME_FILE}"
"${WATCHDOG_SCRIPT}"
assert_eq "restart --no-block NetworkManager" "$(cat "${CALL_LOG}")" "case 9d: leading-zero inputs parse as base-10"

# 10. Clock rollback (NOW < FIRST) resets grace clock cleanly.
reset_env
echo "5000" > "${WATCHDOG_STATE_FILE}"
echo "1000.00 0.00" > "${WATCHDOG_UPTIME_FILE}"
"${WATCHDOG_SCRIPT}"
assert_file_value "${WATCHDOG_STATE_FILE}" "1000" "case 10: NOW < FIRST resets grace clock"
assert_eq "" "$(cat "${CALL_LOG}")" "case 10: no systemctl call on clock rollback"

# 11. Recovery after previous NM restart + reboot clears both state and reboot counter.
reset_env
echo "1000" > "${WATCHDOG_STATE_FILE}"
echo "3" > "${WATCHDOG_REBOOT_COUNT_FILE}"
echo "all_ok" > "${PING_MODE_FILE}"
"${WATCHDOG_SCRIPT}"
assert_file_absent "${WATCHDOG_STATE_FILE}" "case 11: state cleared on recovery"
assert_file_absent "${WATCHDOG_REBOOT_COUNT_FILE}" "case 11: reboot counter cleared on recovery"
assert_eq "" "$(cat "${CALL_LOG}")" "case 11: no systemctl call on recovery"

# 12. Missing or non-numeric UPTIME_FILE falls back cleanly to date +%s.
reset_env
rm -f "${WATCHDOG_UPTIME_FILE}"
STUB_DATE_EPOCH="1700000000" "${WATCHDOG_SCRIPT}"
assert_file_value "${WATCHDOG_STATE_FILE}" "1700000000" "case 12a: missing UPTIME_FILE falls back to date +%s"
assert_eq "" "$(cat "${CALL_LOG}")" "case 12a: no systemctl call on initial failure"

reset_env
echo "invalid" > "${WATCHDOG_UPTIME_FILE}"
STUB_DATE_EPOCH="1700000000" "${WATCHDOG_SCRIPT}"
assert_file_value "${WATCHDOG_STATE_FILE}" "1700000000" "case 12b: non-numeric UPTIME_FILE falls back to date +%s"
assert_eq "" "$(cat "${CALL_LOG}")" "case 12b: no systemctl call on initial failure"

echo "PASS: all 12 kiosk-net-watchdog tests passed"
