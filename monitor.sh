#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=config.sh
source "${SCRIPT_DIR}/config.sh"

HOSTNAME_STR="$(scutil --get ComputerName 2>/dev/null || hostname)"

get_ram_pct() {
    local page_size total_mem vm_out pages_active pages_wired pages_compressed used_mem
    page_size="$(pagesize)"
    total_mem="$(sysctl -n hw.memsize)"
    vm_out="$(vm_stat)"
    pages_active="$(echo "${vm_out}" | awk '/Pages active/ {gsub(/\./,"",$3); print $3}')"
    pages_wired="$(echo "${vm_out}" | awk '/Pages wired down/ {gsub(/\./,"",$4); print $4}')"
    pages_compressed="$(echo "${vm_out}" | awk '/Pages occupied by compressor/ {gsub(/\./,"",$5); print $5}')"
    used_mem=$(( (${pages_active:-0} + ${pages_wired:-0} + ${pages_compressed:-0}) * page_size ))
    echo $(( used_mem * 100 / total_mem ))
}

get_cpu_pct() {
    local ncpu
    ncpu="$(sysctl -n hw.ncpu 2>/dev/null || echo 1)"
    ps -A -o %cpu | awk -v n="${ncpu}" 'NR>1 {s+=$1} END {printf "%.0f", s/n}'
}

get_ssd_pct() {
    (df -h /System/Volumes/Data 2>/dev/null || df -h /) | awk 'NR==2 {print $5 " (" $4 " trống)"}'
}

get_cpu_temp_c() {
    local bin=""
    if command -v osx-cpu-temp >/dev/null 2>&1; then
        bin="osx-cpu-temp"
    elif [[ -x /usr/local/bin/osx-cpu-temp ]]; then
        bin="/usr/local/bin/osx-cpu-temp"
    elif [[ -x /opt/homebrew/bin/osx-cpu-temp ]]; then
        bin="/opt/homebrew/bin/osx-cpu-temp"
    fi
    [[ -n "${bin}" ]] && "${bin}" 2>/dev/null | grep -Eo '[0-9]+(\.[0-9]+)?' | head -n1 || true
}

system_summary() {
    local pmset_out pct power_state
    pmset_out="$(pmset -g batt 2>/dev/null || true)"
    pct="$(echo "${pmset_out}" | grep -Eo '[0-9]+%' | head -n1 || echo "?%")"
    power_state="Đang dùng pin"
    echo "${pmset_out}" | grep -q "AC Power" && power_state="Đang sạc"
    echo "• <b>Pin:</b> ${pct} (${power_state})"

    local cpu ram ssd therm temp_c
    cpu="$(get_cpu_pct)"
    ram="$(get_ram_pct)"
    ssd="$(get_ssd_pct)"
    local ssd_num="${ssd%%\%*}"
    temp_c="$(get_cpu_temp_c)"
    therm="$(sysctl -n machdep.xcpm.cpu_thermal_level 2>/dev/null || true)"

    if (( cpu >= 80 )); then
        echo "• 🔥 <b>CPU: ${cpu}% (CAO)</b>"
    else
        echo "• <b>CPU:</b> ${cpu}%"
    fi

    if (( ram >= 80 )); then
        echo "• 🧠 <b>RAM: ${ram}% (CAO)</b>"
    else
        echo "• <b>RAM:</b> ${ram}%"
    fi

    if [[ -n "${ssd_num}" ]] && (( ssd_num >= 95 )); then
        echo "• 💾 <b>SSD: ${ssd} (ĐẦY)</b>"
    else
        echo "• <b>SSD:</b> ${ssd}"
    fi

    if [[ -n "${temp_c}" ]]; then
        local temp_int="${temp_c%.*}"
        local temp_thresh="${THERMAL_THRESHOLD:-85}"
        if (( temp_int >= temp_thresh )); then
            echo "• 🌡️ <b>Nhiệt: ${temp_c}°C (NÓNG)</b>"
        else
            echo "• <b>Nhiệt:</b> ${temp_c}°C"
        fi
    elif [[ -n "${therm}" ]]; then
        if (( therm >= 80 )); then
            echo "• 🌡️ <b>Nhiệt: Nóng (${therm}/100)</b>"
        elif (( therm >= 50 )); then
            echo "• <b>Nhiệt:</b> Ấm (${therm}/100)"
        else
            echo "• <b>Nhiệt:</b> Bình thường (${therm}/100)"
        fi
    fi

    local swap_used up_str
    swap_used="$(sysctl -n vm.swapusage 2>/dev/null | awk -F'used = ' '{print $2}' | awk '{print $1}' || true)"
    [[ -n "${swap_used}" ]] && echo "• <b>Swap:</b> ${swap_used}"

    up_str="$(uptime | sed -E 's/.*up ([^,]+(, [0-9]+:[0-9]+)?), [0-9]+ user.*/\1/' | xargs || true)"
    [[ -n "${up_str}" ]] && echo "• <b>Uptime:</b> ${up_str}"

    local wifi_name
    wifi_name="$(ipconfig getsummary en0 2>/dev/null | awk -F' SSID : ' '/ SSID : / {print $2}' || true)"
    if [[ -n "${wifi_name}" && "${wifi_name}" != "<redacted>" ]]; then
        echo "• <b>Mạng:</b> Wi-Fi (${wifi_name})"
    elif [[ "${wifi_name}" == "<redacted>" ]]; then
        echo "• <b>Mạng:</b> Wi-Fi (đã kết nối)"
    else
        echo "• <b>Mạng:</b> LAN / Ethernet"
    fi

    local top_cpu
    top_cpu="$(ps -Aceo pcpu,comm -r 2>/dev/null | awk 'NR==2 {printf "%s (%.0f%%)", $2, $1}' || true)"
    [[ -n "${top_cpu}" ]] && echo "• <b>Top CPU:</b> <code>${top_cpu}</code>"

    if [[ -n "${WATCH_PROCESS:-}" ]]; then
        local proc_status=""
        local IFS=','
        local p
        for p in ${WATCH_PROCESS}; do
            p="${p// /}"
            [[ -z "${p}" ]] && continue
            if pgrep -f "${p}" >/dev/null 2>&1; then
                proc_status+="${p}:🟢  "
            else
                proc_status+="${p}:🔴  "
            fi
        done
        [[ -n "${proc_status}" ]] && echo "• <b>Tiến trình:</b> ${proc_status%  }"
    fi
}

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
            send_telegram "🔌 <b>ĐÃ CẮM SẠC</b> • <code>${HOSTNAME_STR}</code>
• <b>Mức pin:</b> ${pct}%
• <b>Thời gian:</b> $(date '+%H:%M %d/%m/%Y')" "${TOPIC_ID_BATTERY:-}" || true
        fi
        return 0
    fi

    # Extract remaining time estimate if available (e.g. 5:16 remaining -> 5 giờ 16 phút)
    local time_left
    time_left="$(echo "${pmset_out}" | grep -Eo '[0-9]+:[0-9]+ remaining' | head -n1 | sed -E 's/([0-9]+):([0-9]+) remaining/\1 giờ \2 phút/' || true)"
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

    if [[ -n "${matched_lvl}" ]]; then
        local repeat_sec=0
        local icon="🔋"
        local title="THÔNG BÁO MỨC PIN"
        if (( matched_lvl <= 10 )); then
            icon="🚨"
            title="PIN KHẨN CẤP"
            repeat_sec="${ALERT_COOLDOWN}"
        elif (( matched_lvl <= 20 )); then
            title="CẢNH BÁO PIN YẾU"
        fi
        if can_send_alert "battery_${matched_lvl}" "${repeat_sec}" && send_telegram "${icon} <b>${title}</b> • <code>${HOSTNAME_STR}</code>
• <b>Mức pin:</b> ${pct}% (mốc ≤${matched_lvl}%)
• <b>Dự báo còn lại:</b> <code>${time_left}</code>
$(system_summary)
• <b>Thời gian:</b> $(date '+%H:%M %d/%m/%Y')" "${TOPIC_ID_BATTERY:-}"; then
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
        local repeat_sec=0
        (( matched_lvl >= 95 )) && repeat_sec="${ALERT_COOLDOWN}"
        if can_send_alert "ram_${matched_lvl}" "${repeat_sec}"; then
            if send_telegram "🧠 <b>CẢNH BÁO RAM CAO</b> • <code>${HOSTNAME_STR}</code>
• <b>Mức sử dụng:</b> ${ram_pct}% (mốc ≥${matched_lvl}%)
$(system_summary)
• <b>Thời gian:</b> $(date '+%H:%M %d/%m/%Y')" "${TOPIC_ID_SYSTEM:-}"; then
                mark_alert_sent "ram_${matched_lvl}"
            fi
        fi
    else
        local recovered=1
        for lvl in ${levels//,/ }; do
            clear_alert_state "ram_${lvl}" && recovered=0
        done
        if (( recovered == 0 )); then
            send_telegram "✅ <b>RAM ĐÃ ỔN ĐỊNH</b> • <code>${HOSTNAME_STR}</code>
• <b>Mức sử dụng:</b> ${ram_pct}%
$(system_summary)
• <b>Thời gian:</b> $(date '+%H:%M %d/%m/%Y')" "${TOPIC_ID_SYSTEM:-}" || true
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
        local repeat_sec=0
        (( matched_lvl >= 95 )) && repeat_sec="${ALERT_COOLDOWN}"
        if can_send_alert "cpu_${matched_lvl}" "${repeat_sec}"; then
            if send_telegram "🔥 <b>CẢNH BÁO CPU CAO</b> • <code>${HOSTNAME_STR}</code>
• <b>Mức sử dụng:</b> ${cpu_used}% (mốc ≥${matched_lvl}%)
$(system_summary)
• <b>Thời gian:</b> $(date '+%H:%M %d/%m/%Y')" "${TOPIC_ID_SYSTEM:-}"; then
                mark_alert_sent "cpu_${matched_lvl}"
            fi
        fi
    else
        local recovered=1
        for lvl in ${levels//,/ }; do
            clear_alert_state "cpu_${lvl}" && recovered=0
        done
        if (( recovered == 0 )); then
            send_telegram "✅ <b>CPU ĐÃ ỔN ĐỊNH</b> • <code>${HOSTNAME_STR}</code>
• <b>Mức sử dụng:</b> ${cpu_used}%
$(system_summary)
• <b>Thời gian:</b> $(date '+%H:%M %d/%m/%Y')" "${TOPIC_ID_SYSTEM:-}" || true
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
                if send_telegram "⚠️ <b>TIẾN TRÌNH NGỪNG CHẠY</b> • <code>${HOSTNAME_STR}</code>
• <b>Tiến trình:</b> <code>${proc_pattern}</code>
$(system_summary)
• <b>Thời gian:</b> $(date '+%H:%M %d/%m/%Y')" "${TOPIC_ID_SYSTEM:-}"; then
                    mark_alert_sent "${safe_key}"
                fi
            fi
        elif clear_alert_state "${safe_key}"; then
            send_telegram "✅ <b>TIẾN TRÌNH ĐÃ CHẠY LẠI</b> • <code>${HOSTNAME_STR}</code>
• <b>Tiến trình:</b> <code>${proc_pattern}</code>
$(system_summary)
• <b>Thời gian:</b> $(date '+%H:%M %d/%m/%Y')" "${TOPIC_ID_SYSTEM:-}" || true
        fi
    done
}

check_ssd() {
    local ssd_pct ssd_avail
    ssd_pct="$((df -h /System/Volumes/Data 2>/dev/null || df -h /) | awk 'NR==2 {gsub(/%/,"",$5); print $5}')"
    ssd_avail="$((df -h /System/Volumes/Data 2>/dev/null || df -h /) | awk 'NR==2 {print $4}')"
    [[ -z "${ssd_pct}" ]] && return 0

    local ssd_thresh="${SSD_THRESHOLD:-95}"
    if (( ssd_pct >= ssd_thresh )); then
        if can_send_alert "ssd_critical" "${ALERT_COOLDOWN}"; then
            if send_telegram "💾 <b>CẢNH BÁO SSD ĐẦY</b> • <code>${HOSTNAME_STR}</code>
• <b>Đã dùng:</b> ${ssd_pct}% (còn ${ssd_avail} trống)
$(system_summary)
• <b>Thời gian:</b> $(date '+%H:%M %d/%m/%Y')" "${TOPIC_ID_SYSTEM:-}"; then
                mark_alert_sent "ssd_critical"
            fi
        fi
    elif clear_alert_state "ssd_critical"; then
        send_telegram "✅ <b>SSD ĐÃ ỔN ĐỊNH</b> • <code>${HOSTNAME_STR}</code>
• <b>Đã dùng:</b> ${ssd_pct}% (còn ${ssd_avail} trống)
$(system_summary)
• <b>Thời gian:</b> $(date '+%H:%M %d/%m/%Y')" "${TOPIC_ID_SYSTEM:-}" || true
    fi
}

check_thermal() {
    local temp_c
    temp_c="$(get_cpu_temp_c)"
    local temp_thresh="${THERMAL_THRESHOLD:-85}"
    if [[ -n "${temp_c}" ]]; then
        local temp_int="${temp_c%.*}"
        if (( temp_int >= temp_thresh )); then
            if can_send_alert "thermal_high" "${ALERT_COOLDOWN}"; then
                if send_telegram "🌡️ <b>CẢNH BÁO NHIỆT ĐỘ CAO</b> • <code>${HOSTNAME_STR}</code>
• <b>Nhiệt độ CPU:</b> ${temp_c}°C (≥${temp_thresh}°C)
$(system_summary)
• <b>Thời gian:</b> $(date '+%H:%M %d/%m/%Y')" "${TOPIC_ID_SYSTEM:-}"; then
                    mark_alert_sent "thermal_high"
                fi
            fi
        elif clear_alert_state "thermal_high"; then
            send_telegram "✅ <b>NHIỆT ĐỘ ĐÃ ỔN ĐỊNH</b> • <code>${HOSTNAME_STR}</code>
• <b>Nhiệt độ CPU:</b> ${temp_c}°C
$(system_summary)
• <b>Thời gian:</b> $(date '+%H:%M %d/%m/%Y')" "${TOPIC_ID_SYSTEM:-}" || true
        fi
        return 0
    fi

    local therm
    therm="$(sysctl -n machdep.xcpm.cpu_thermal_level 2>/dev/null || true)"
    [[ -z "${therm}" ]] && return 0

    if (( therm >= 80 )); then
        if can_send_alert "thermal_high" "${ALERT_COOLDOWN}"; then
            if send_telegram "🌡️ <b>CẢNH BÁO NHIỆT ĐỘ CAO</b> • <code>${HOSTNAME_STR}</code>
• <b>Mức nhiệt:</b> Nóng (${therm}/100)
$(system_summary)
• <b>Thời gian:</b> $(date '+%H:%M %d/%m/%Y')" "${TOPIC_ID_SYSTEM:-}"; then
                mark_alert_sent "thermal_high"
            fi
        fi
    elif clear_alert_state "thermal_high"; then
        send_telegram "✅ <b>NHIỆT ĐỘ ĐÃ ỔN ĐỊNH</b> • <code>${HOSTNAME_STR}</code>
• <b>Mức nhiệt:</b> ${therm}/100
$(system_summary)
• <b>Thời gian:</b> $(date '+%H:%M %d/%m/%Y')" "${TOPIC_ID_SYSTEM:-}" || true
    fi
}

daily_heartbeat() {
    local target_hours="${DAILY_REPORT_HOUR:-08}"
    [[ -z "${target_hours}" ]] && return 0

    local cur_hour cur_min today
    cur_hour="$(date +%H)"
    cur_min=$(( 10#$(date +%H) * 60 + 10#$(date +%M) ))
    today="$(date +%Y%m%d)"

    local IFS=','
    local entry
    for entry in ${target_hours}; do
        entry="${entry// /}"
        [[ -z "${entry}" ]] && continue

        local matched=1 state_key="" label_time=""
        if [[ "${entry}" == *:* ]]; then
            local hh="${entry%%:*}" mm="${entry#*:}"
            (( ${#hh} == 1 )) && hh="0${hh}"
            (( ${#mm} == 1 )) && mm="0${mm}"
            local target_min=$(( 10#${hh} * 60 + 10#${mm} ))
            if (( cur_min >= target_min && cur_min < target_min + 10 )); then
                matched=0
                state_key="${hh}${mm}"
                label_time="${hh}:${mm}"
            fi
        else
            local h="${entry}"
            (( ${#h} == 1 )) && h="0${h}"
            if [[ "${cur_hour}" == "${h}" ]]; then
                matched=0
                state_key="${h}00"
                label_time="${h}:00"
            fi
        fi

        local state_file="${STATE_DIR}/daily_${today}_${state_key}.state"
        if (( matched == 0 )) && [[ ! -f "${state_file}" ]]; then
            local pmset_out pct power_state
            pmset_out="$(pmset -g batt)"
            pct="$(echo "${pmset_out}" | grep -Eo '[0-9]+%' | head -n1 || echo "?%")"
            power_state="Đang dùng pin"
            echo "${pmset_out}" | grep -q "AC Power" && power_state="Đang sạc"

            if send_telegram "☀️ <b>BÁO CÁO ĐỊNH KỲ (${label_time})</b> • <code>${HOSTNAME_STR}</code>
$(system_summary)
• <b>Thời gian:</b> $(date '+%H:%M %d/%m/%Y')" "${TOPIC_ID_SYSTEM:-}"; then
                find "${STATE_DIR}" -name "daily_*.state" ! -name "daily_${today}_*.state" -delete 2>/dev/null || true
                touch "${state_file}"
            fi
        fi
    done
}

check_network() {
    local offline_file="${STATE_DIR}/offline_since.state"
    if ! ping -c 1 -W 2 1.1.1.1 >/dev/null 2>&1; then
        [[ ! -f "${offline_file}" ]] && date '+%H:%M %d/%m/%Y' > "${offline_file}"
        return 0
    fi

    if [[ -f "${offline_file}" ]]; then
        local since
        since="$(cat "${offline_file}" 2>/dev/null || echo "không rõ")"
        if send_telegram "🌐 <b>ĐÃ CÓ MẠNG LẠI</b> • <code>${HOSTNAME_STR}</code>
• <b>Mất kết nối từ:</b> ${since}
$(system_summary)
• <b>Thời gian:</b> $(date '+%H:%M %d/%m/%Y')" "${TOPIC_ID_SYSTEM:-}"; then
            rm -f "${offline_file}"
        fi
    fi
}

main() {
    check_network
    check_battery
    check_ram
    check_cpu
    check_ssd
    check_thermal
    check_process
    daily_heartbeat
}

main "$@"
