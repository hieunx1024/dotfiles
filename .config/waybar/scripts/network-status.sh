#!/bin/bash
# Hiển thị đúng icon Wi-Fi hoặc Ethernet cho card mạng vật lý (bỏ qua tun/docker/veth).

fmt_rate() {
    awk -v b="${1:-0}" 'BEGIN {
        if (b >= 1048576) printf "%.1f MB/s", b / 1048576;
        else if (b >= 1024) printf "%.1f KB/s", b / 1024;
        else printf "%d B/s", b;
    }'
}

get_rates() {
    local dev="$1"
    local rx tx now prev_t=0 prev_rx=0 prev_tx=0 dt drx=0 dtx=0
    rx=$(cat "/sys/class/net/$dev/statistics/rx_bytes" 2>/dev/null || echo 0)
    tx=$(cat "/sys/class/net/$dev/statistics/tx_bytes" 2>/dev/null || echo 0)
    now=$(date +%s)
    local cache="${XDG_RUNTIME_DIR:-/tmp}/waybar-net-${dev}.stat"
    if [ -r "$cache" ]; then
        read -r prev_t prev_rx prev_tx < "$cache"
        dt=$((now - prev_t))
        if [ "$dt" -gt 0 ] && [ "$rx" -ge "$prev_rx" ] && [ "$tx" -ge "$prev_tx" ]; then
            drx=$(( (rx - prev_rx) / dt ))
            dtx=$(( (tx - prev_tx) / dt ))
        fi
    fi
    printf '%s %s %s\n' "$now" "$rx" "$tx" > "$cache"
    printf '%s\t%s\n' "$(fmt_rate "$dtx")" "$(fmt_rate "$drx")"
}

get_ipv4() {
    ip -4 -o addr show dev "$1" scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1
}

is_phys_up() {
    local dev="$1"
    [ -e "/sys/class/net/$dev/device" ] || return 1
    [ "$(cat "/sys/class/net/$dev/operstate" 2>/dev/null)" = "up" ] || return 1
    [ -n "$(get_ipv4 "$dev")" ] || return 1
}

active_dev=""
while read -r dev; do
    [ -n "$dev" ] || continue
    if is_phys_up "$dev"; then
        active_dev="$dev"
        break
    fi
done < <(ip -4 route show default 2>/dev/null | awk '{for (i=1;i<=NF;i++) if ($i=="dev") {print $(i+1); break}}')

if [ -z "$active_dev" ]; then
    for d in /sys/class/net/*; do
        dev=${d##*/}
        [ -d "$d/wireless" ] && continue
        if is_phys_up "$dev"; then
            active_dev="$dev"
            break
        fi
    done
fi

if [ -z "$active_dev" ]; then
    for d in /sys/class/net/*; do
        dev=${d##*/}
        [ -d "$d/wireless" ] || continue
        if is_phys_up "$dev"; then
            active_dev="$dev"
            break
        fi
    done
fi

if [ -z "$active_dev" ]; then
    jq -n -c --arg text "󰖪" --arg tooltip "Disconnected" --arg cls "disconnected" \
        '{text: $text, tooltip: $tooltip, class: $cls}'
    exit 0
fi

ip4=$(get_ipv4 "$active_dev")
IFS=$'\t' read -r up_rate down_rate <<< "$(get_rates "$active_dev")"

if [ -d "/sys/class/net/$active_dev/wireless" ]; then
    essid=$(nmcli -t -f DEVICE,CONNECTION dev status 2>/dev/null | awk -F: -v d="$active_dev" '$1==d {print $2; exit}')
    [ -z "$essid" ] && essid="$active_dev"
    sig=$(awk -v d="$active_dev:" '$1==d {v=int($3*100/70); if (v>100) v=100; print v; exit}' /proc/net/wireless 2>/dev/null)
    [ -z "$sig" ] && sig=0
    tooltip=$(printf '󰖩 %s (%s%%)\n󰩟 %s\n󰁝 %s  󰁅 %s' "$essid" "$sig" "$ip4" "$up_rate" "$down_rate")
    jq -n -c --arg text "󰖩" --arg tooltip "$tooltip" --arg cls "wifi" \
        '{text: $text, tooltip: $tooltip, class: $cls}'
else
    tooltip=$(printf '󰈀 %s\n󰩟 %s\n󰁝 %s  󰁅 %s' "$active_dev" "$ip4" "$up_rate" "$down_rate")
    jq -n -c --arg text "󰈀" --arg tooltip "$tooltip" --arg cls "ethernet" \
        '{text: $text, tooltip: $tooltip, class: $cls}'
fi
