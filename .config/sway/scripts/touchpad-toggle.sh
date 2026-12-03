#!/bin/bash
# =============================================================================
# TOUCHPAD TOGGLE (Sway)
# Usage: touchpad-toggle.sh [toggle|on|off]   (default: toggle)
# =============================================================================

case "${1:-toggle}" in
    on)  swaymsg -q input type:touchpad events enabled ;;
    off) swaymsg -q input type:touchpad events disabled ;;
    *)   swaymsg -q input type:touchpad events toggle enabled disabled ;;
esac

state=$(swaymsg -t get_inputs -r \
    | jq -r '[.[] | select(.type == "touchpad") | .libinput.send_events][0] // "none"')

case "$state" in
    enabled)  notify-send -t 1200 -h string:x-canonical-private-synchronous:touchpad \
                  -i input-touchpad-symbolic "Touchpad" "Đã bật touchpad 󰟸" ;;
    disabled) notify-send -t 1200 -h string:x-canonical-private-synchronous:touchpad \
                  -i touchpad-disabled-symbolic "Touchpad" "Đã tắt touchpad 󰤳" ;;
    *)        notify-send -t 1500 "Touchpad" "Không tìm thấy touchpad." ;;
esac
