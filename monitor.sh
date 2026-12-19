#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=config.sh
source "${SCRIPT_DIR}/config.sh"

HOSTNAME_STR="$(scutil --get ComputerName 2>/dev/null || hostname)"

check_battery() {
    local pmset_out
    pmset_out="$(pmset -g batt)"

    # Extract percentage (e.g. 42%)
    local pct
    pct="$(echo "${pmset_out}" | grep -Eo '[0-9]+%' | head -n1 | tr -d '%')"
    [[ -z "${pct}" ]] && return 0

    local power_source="Battery"
    if echo "${pmset_out}" | grep -q "AC Power"; then
        power_source="AC Power"
    fi

    # Only alert when discharging; notify recovery if plugged back in
    if [[ "${power_source}" == "AC Power" ]]; then
        local recovered=1
        for lvl in ${BATTERY_LEVELS//,/ }; do
            clear_alert_state "battery_${lvl}" && recovered=0
        done
        if (( recovered == 0 )) || clear_alert_state "battery_critical" || clear_alert_state "battery_low"; then
            send_telegram "🔌 <b>[${HOSTNAME_STR}] Đã cắm sạc</b> (Pin: ${pct}%)" "${TOPIC_ID_BATTERY:-}" || true
        fi
        return 0
    fi

    # Extract remaining time estimate if available (e.g. 1:23 remaining)
    local time_left
    time_left="$(echo "${pmset_out}" | grep -Eo '[0-9]+:[0-9]+ remaining' | head -n1 || true)"
    [[ -z "${time_left}" ]] && time_left="Đang tính toán..."

    local levels="${BATTERY_LEVELS:-${BATTERY_LOW_THRESHOLD},${BATTERY_CRITICAL_THRESHOLD}}"
    local matched_lvl=""
    for lvl in ${levels//,/ }; do
        if (( pct <= lvl )); then
            if [[ -z "${matched_lvl}" ]] || (( lvl < matched_lvl )); then
                matched_lvl="${lvl}"
            fi
        fi
    done

    if [[ -n "${matched_lvl}" ]] && can_send_alert "battery_${matched_lvl}"; then
        local icon="🔋"
        (( matched_lvl <= 10 )) && icon="🚨"
        if send_telegram "${icon} <b>[${HOSTNAME_STR}] Pin còn ${pct}%</b> (mốc ≤${matched_lvl}%)
⏳ Dự báo còn lại: <code>${time_left}</code>" "${TOPIC_ID_BATTERY:-}"; then
            mark_alert_sent "battery_${matched_lvl}"
        fi
    fi
}

check_ram() {
    local page_size total_mem pages_active pages_wired pages_compressed used_mem ram_pct
    page_size="$(pagesize)"
    total_mem="$(sysctl -n hw.memsize)"

    local vm_out
    vm_out="$(vm_stat)"
    pages_active="$(echo "${vm_out}" | awk '/Pages active/ {gsub(/\./,"",$3); print $3}')"
    pages_wired="$(echo "${vm_out}" | awk '/Pages wired down/ {gsub(/\./,"",$4); print $4}')"
    pages_compressed="$(echo "${vm_out}" | awk '/Pages occupied by compressor/ {gsub(/\./,"",$5); print $5}')"

    used_mem=$(( (${pages_active:-0} + ${pages_wired:-0} + ${pages_compressed:-0}) * page_size ))
    ram_pct=$(( used_mem * 100 / total_mem ))

    local levels="${RAM_LEVELS:-${RAM_THRESHOLD}}"
    local matched_lvl=""
    for lvl in ${levels//,/ }; do
        if (( ram_pct >= lvl )); then
            if [[ -z "${matched_lvl}" ]] || (( lvl > matched_lvl )); then
                matched_lvl="${lvl}"
            fi
        fi
    done

    if [[ -n "${matched_lvl}" ]]; then
        if can_send_alert "ram_${matched_lvl}"; then
            if send_telegram "🧠 <b>[${HOSTNAME_STR}] RAM cao: ${ram_pct}%</b> (mốc ≥${matched_lvl}%)" "${TOPIC_ID_SYSTEM:-}"; then
                mark_alert_sent "ram_${matched_lvl}"
            fi
        fi
    else
        local recovered=1
        for lvl in ${levels//,/ }; do
            clear_alert_state "ram_${lvl}" && recovered=0
        done
        if (( recovered == 0 )); then
            send_telegram "✅ <b>[${HOSTNAME_STR}] RAM đã ổn định: ${ram_pct}%</b>" "${TOPIC_ID_SYSTEM:-}" || true
        fi
    fi
}

check_cpu() {
    local ncpu cpu_used
    ncpu="$(sysctl -n hw.ncpu 2>/dev/null || echo 1)"
    cpu_used="$(ps -A -o %cpu | awk -v n="${ncpu}" 'NR>1 {s+=$1} END {printf "%.0f", s/n}')"
    [[ -z "${cpu_used}" ]] && return 0

    local levels="${CPU_LEVELS:-${CPU_THRESHOLD}}"
    local matched_lvl=""
    for lvl in ${levels//,/ }; do
        if (( cpu_used >= lvl )); then
            if [[ -z "${matched_lvl}" ]] || (( lvl > matched_lvl )); then
                matched_lvl="${lvl}"
            fi
        fi
    done

    if [[ -n "${matched_lvl}" ]]; then
        if can_send_alert "cpu_${matched_lvl}"; then
            if send_telegram "🔥 <b>[${HOSTNAME_STR}] CPU cao: ${cpu_used}%</b> (mốc ≥${matched_lvl}%)" "${TOPIC_ID_SYSTEM:-}"; then
                mark_alert_sent "cpu_${matched_lvl}"
            fi
        fi
    else
        local recovered=1
        for lvl in ${levels//,/ }; do
            clear_alert_state "cpu_${lvl}" && recovered=0
        done
        if (( recovered == 0 )); then
            send_telegram "✅ <b>[${HOSTNAME_STR}] CPU đã ổn định: ${cpu_used}%</b>" "${TOPIC_ID_SYSTEM:-}" || true
        fi
    fi
}

check_process() {
    local procs="${WATCH_PROCESS:-}"
    [[ -z "${procs}" ]] && return 0

    local IFS=','
    local proc_pattern
    for proc_pattern in ${procs}; do
        proc_pattern="${proc_pattern// /}"
        [[ -z "${proc_pattern}" ]] && continue

        local safe_key
        safe_key="proc_$(echo "${proc_pattern}" | tr -cd '[:alnum:]_-')"

        if ! pgrep -f "${proc_pattern}" >/dev/null 2>&1; then
            if can_send_alert "${safe_key}"; then
                if send_telegram "⚠️ <b>[${HOSTNAME_STR}] Tiến trình ngừng chạy:</b> <code>${proc_pattern}</code>" "${TOPIC_ID_SYSTEM:-}"; then
                    mark_alert_sent "${safe_key}"
                fi
            fi
        elif clear_alert_state "${safe_key}"; then
            send_telegram "✅ <b>[${HOSTNAME_STR}] Tiến trình đã chạy lại:</b> <code>${proc_pattern}</code>" "${TOPIC_ID_SYSTEM:-}" || true
        fi
    done
}

main() {
    check_battery
    check_ram
    check_cpu
    check_process
}

main "$@"
