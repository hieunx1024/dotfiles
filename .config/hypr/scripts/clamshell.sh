#!/bin/bash
# Gập máy khi đang cắm màn ngoài -> tắt màn laptop; mở máy -> bật lại.
# Không có màn ngoài thì để logind xử lý (suspend) như bình thường.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

MONITORS=$(hyprctl monitors all -j 2>/dev/null)
PRIMARY=$(jq -r '[.[] | select(.name | test("^(eDP|LVDS|DSI)"))][0].name // "eDP-1"' <<<"$MONITORS")

case "$1" in
    close)
        if [ "$(jq '[.[] | select(.disabled | not)] | length' <<<"$MONITORS")" -gt 1 ]; then
            hyprctl keyword monitor "$PRIMARY, disable"
            sleep 0.35
            "$SCRIPT_DIR/recenter-scratchpads.sh"
        fi
        ;;
    open)
        hyprctl keyword monitor "$PRIMARY, preferred, 0x0, 1"
        sleep 0.35
        "$SCRIPT_DIR/recenter-scratchpads.sh"
        ;;
esac
