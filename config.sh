#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DATA_DIR="${MAC_MONITOR_DATA_DIR:-${SCRIPT_DIR}}"
ENV_FILE="${DATA_DIR}/.env"
STATE_DIR="${DATA_DIR}/state"
LOG_DIR="${DATA_DIR}/logs"

mkdir -p "${STATE_DIR}" "${LOG_DIR}"

if [[ -f "${ENV_FILE}" ]]; then
    set -a
    # shellcheck disable=SC1090
    source "${ENV_FILE}"
    set +a
else
    echo "[ERROR] Missing .env file at ${ENV_FILE}. Copy .env.example to .env and configure it." >&2
    exit 1
fi

: "${TELEGRAM_BOT_TOKEN:?TELEGRAM_BOT_TOKEN is required in .env}"
if [[ -z "${TOPIC_LINKS:-}" && -z "${TELEGRAM_TARGETS:-}" && -z "${TELEGRAM_CHAT_ID:-}" ]]; then
    echo "[ERROR] TOPIC_LINKS, TELEGRAM_TARGETS, or TELEGRAM_CHAT_ID is required in .env" >&2
    exit 1
fi

BATTERY_LOW_THRESHOLD="${BATTERY_LOW_THRESHOLD:-20}"
BATTERY_CRITICAL_THRESHOLD="${BATTERY_CRITICAL_THRESHOLD:-10}"
RAM_THRESHOLD="${RAM_THRESHOLD:-85}"
CPU_THRESHOLD="${CPU_THRESHOLD:-85}"
ALERT_COOLDOWN="${ALERT_COOLDOWN:-300}"

# Send a single Telegram message to one chat_id and optional topic_id
_send_telegram_one() {
    local chat_id="$1"
    local message="$2"
    local topic_id="${3:-}"
    local url="https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage"

    local args=(
        -4
        --silent
        --show-error
        --fail
        --max-time 10
        --retry 2
        --retry-delay 2
        -X POST "${url}"
        -d "chat_id=${chat_id}"
        --data-urlencode "text=${message}"
        -d "parse_mode=HTML"
    )

    if [[ -n "${topic_id}" && "${topic_id}" != "1" ]]; then
        args+=(-d "message_thread_id=${topic_id}")
    fi

    if ! curl "${args[@]}" >/dev/null; then
        echo "[ERROR] Failed to send Telegram message to ${chat_id}${topic_id:+:${topic_id}}" >&2
        return 1
    fi
}

# Send a Telegram message to TOPIC_LINKS / TELEGRAM_TARGETS (if set) or fallback to TELEGRAM_CHAT_ID + optional topic_id
# Usage: send_telegram "<message>" ["<topic_id>"]
send_telegram() {
    local message="$1"
    local fallback_topic_id="${2:-}"
    local sent_any=1

    if [[ -n "${TOPIC_LINKS:-}" ]]; then
        local IFS=','
        local link
        for link in ${TOPIC_LINKS}; do
            link="${link// /}"
            [[ -z "${link}" ]] && continue
            if [[ "${link}" =~ t\.me/c/([0-9]+)/([0-9]+) ]]; then
                local cid="-100${BASH_REMATCH[1]}"
                local tid="${BASH_REMATCH[2]}"
                if _send_telegram_one "${cid}" "${message}" "${tid}"; then
                    sent_any=0
                fi
            fi
        done
        return "${sent_any}"
    fi

    if [[ -n "${TELEGRAM_TARGETS:-}" ]]; then
        local IFS=','
        local target
        for target in ${TELEGRAM_TARGETS}; do
            target="${target// /}"
            [[ -z "${target}" ]] && continue
            local cid="${target%%:*}"
            local tid=""
            [[ "${target}" == *:* ]] && tid="${target#*:}"
            if _send_telegram_one "${cid}" "${message}" "${tid}"; then
                sent_any=0
            fi
        done
        return "${sent_any}"
    fi

    _send_telegram_one "${TELEGRAM_CHAT_ID}" "${message}" "${fallback_topic_id}"
}

# Check if an alert key can be sent
# Usage: can_send_alert "<key>" ["<repeat_sec>"]
#   repeat_sec="0" -> notify once until cleared; >0 -> repeat every repeat_sec
can_send_alert() {
    local key="$1"
    local repeat_sec="${2:-${ALERT_COOLDOWN}}"
    local state_file="${STATE_DIR}/${key}.state"
    local now
    now="$(date +%s)"

    if [[ -f "${state_file}" ]]; then
        if (( repeat_sec == 0 )); then
            return 1
        fi
        local last_sent
        last_sent="$(cat "${state_file}" 2>/dev/null || echo 0)"
        if (( now - last_sent < repeat_sec )); then
            return 1
        fi
    fi

    return 0
}

# Mark an alert key as sent (call after send_telegram succeeds)
mark_alert_sent() {
    local key="$1"
    date +%s > "${STATE_DIR}/${key}.state"
}

# Trim log files if they exceed 1MB to prevent unbounded disk growth
for log_file in "${LOG_DIR}"/*.log; do
    [[ -f "${log_file}" ]] || continue
    if (( $(wc -c < "${log_file}") > 1048576 )); then
        tail -n 200 "${log_file}" > "${log_file}.tmp" && mv "${log_file}.tmp" "${log_file}"
    fi
done
# Clear alert state on recovery; returns 0 if state existed, 1 otherwise
clear_alert_state() {
    local key="$1"
    local state_file="${STATE_DIR}/${key}.state"
    if [[ -f "${state_file}" ]]; then
        rm -f "${state_file}"
        return 0
    fi
    return 1
}
