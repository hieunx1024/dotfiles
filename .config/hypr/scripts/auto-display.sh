#!/usr/bin/env bash
# Daemon bảo vệ màn hình khi hotplug trên Hyprland:
# 1. Cứu màn hình chính nếu không còn monitor nào active.
# 2. Khôi phục mode lớn nhất nếu màn hình bị tụt xuống dưới 1280px (lỗi EDID).
# 3. Căn giữa lại các cửa sổ scratchpad sau khi thay đổi monitor.
set -u

RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
LOCK_FILE="$RUNTIME_DIR/hypr-auto-display.lock"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

exec 200>"$LOCK_FILE"
flock -n 200 || exit 0

SIG="${HYPRLAND_INSTANCE_SIGNATURE:-}"
[ -n "$SIG" ] || exit 0

SOCK2="$RUNTIME_DIR/hypr/$SIG/.socket2.sock"
[ -S "$SOCK2" ] || SOCK2="/tmp/hypr/$SIG/.socket2.sock"
for _ in {1..50}; do
    [ -S "$SOCK2" ] && break
    [ -S "$RUNTIME_DIR/hypr/$SIG/.socket2.sock" ] && SOCK2="$RUNTIME_DIR/hypr/$SIG/.socket2.sock" && break
    [ -S "/tmp/hypr/$SIG/.socket2.sock" ] && SOCK2="/tmp/hypr/$SIG/.socket2.sock" && break
    sleep 0.2
done

check_displays() {
    local monitors active_count primary
    monitors="$(hyprctl monitors -j 2>/dev/null)" || return 0
    active_count="$(jq 'length' <<<"$monitors" 2>/dev/null)"

    if [ "${active_count:-1}" -eq 0 ] 2>/dev/null; then
        primary="$(hyprctl monitors all -j 2>/dev/null | jq -r '[.[] | select(.name | test("^(eDP|LVDS|DSI)"))][0].name // .[0].name // "eDP-1"')"
        hyprctl keyword monitor "$primary, preferred, 0x0, 1" >/dev/null 2>&1
        notify-send -u critical "Display" "Đã khôi phục màn hình chính ($primary)"
    fi

    # Nếu màn nào active bị tụt độ phân giải < 1280 dù hỗ trợ mode >= 1280 -> khôi phục mode lớn nhất
    while IFS=$'\t' read -r mon_name best_mode; do
        [ -n "$mon_name" ] && [ -n "$best_mode" ] && \
            hyprctl keyword monitor "$mon_name, $best_mode, auto, 1" >/dev/null 2>&1
    done < <(jq -r '
        .[] | select(.width < 1280)
        | .name as $n
        | ([.availableModes[]? | capture("^(?<w>[0-9]+)x(?<h>[0-9]+)@(?<r>[0-9.]+)")
            | {w: (.w|tonumber), h: (.h|tonumber), r: (.r|tonumber)}
            | select(.w >= 1280)] | max_by([.w * .h, .r])) as $m
        | select($m != null)
        | "\($n)\t\($m.w)x\($m.h)@\($m.r)"
    ' <<<"$monitors" 2>/dev/null)

    "$SCRIPT_DIR/recenter-scratchpads.sh" >/dev/null 2>&1 || true
}

while [ -S "$SOCK2" ]; do
    python3 - "$SOCK2" <<'PY' 2>/dev/null | while IFS= read -r line; do
import socket, sys
with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
    s.connect(sys.argv[1])
    for line in s.makefile("r", encoding="utf-8", errors="replace"):
        if line.startswith(("monitoradded>>", "monitorremoved>>", "monitoraddedv2>>", "monitorremovedv2>>")):
            print(line, end="", flush=True)
PY
        sleep 0.3
        check_displays
    done
    sleep 1
done
