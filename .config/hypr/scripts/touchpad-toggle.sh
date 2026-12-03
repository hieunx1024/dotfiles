#!/bin/bash
# =============================================================================
# TOUCHPAD TOGGLE (bản riêng cho Hyprland)
# Usage: touchpad-toggle.sh [toggle|on|off]   (default: toggle)
# Hyprland không có lệnh toggle sẵn nên trạng thái được lưu ở ~/.local/state/hypr.
# Lưu ý: `hyprctl reload` bật lại touchpad và state file sẽ được tự sửa lần bấm sau.
# =============================================================================

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/hypr"; mkdir -p "$STATE_DIR"
STATE_FILE="$STATE_DIR/touchpad_enabled"

mapfile -t devices < <(hyprctl devices -j \
    | jq -r '.mice[].name | select(test("touchpad"; "i"))')

if [ "${#devices[@]}" -eq 0 ]; then
    notify-send -t 1500 "Touchpad" "Không tìm thấy touchpad."
    exit 1
fi

current=$(cat "$STATE_FILE" 2>/dev/null || echo true)

case "${1:-toggle}" in
    on)  target=true ;;
    off) target=false ;;
    *)   [ "$current" = "false" ] && target=true || target=false ;;
esac

for dev in "${devices[@]}"; do
    hyprctl keyword "device[$dev]:enabled" "$target" >/dev/null
done
echo "$target" > "$STATE_FILE"

if [ "$target" = "true" ]; then
    notify-send -t 1200 -h string:x-canonical-private-synchronous:touchpad \
        -i input-touchpad-symbolic "Touchpad" "Đã bật touchpad 󰟸"
else
    notify-send -t 1200 -h string:x-canonical-private-synchronous:touchpad \
        -i touchpad-disabled-symbolic "Touchpad" "Đã tắt touchpad 󰤳"
fi
