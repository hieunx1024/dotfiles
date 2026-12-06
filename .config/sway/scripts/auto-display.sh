#!/bin/bash

LOCK_FILE="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/sway-auto-display.lock"
exec 200>"$LOCK_FILE"
flock -n 200 || exit 0

cleanup() {
    trap - EXIT
    pkill -P $$ 2>/dev/null
    exit 0
}
trap cleanup SIGTERM SIGINT SIGHUP EXIT

# Tự động tìm tên màn hình laptop chính (e.g. eDP-1)
PRIMARY=$(swaymsg -t get_outputs 2>/dev/null | jq -r '.[] | select(.name | startswith("eDP") or startswith("LVDS") or startswith("DSI")) | .name' | head -n 1)
if [ -z "$PRIMARY" ]; then
    PRIMARY="eDP-1"
fi

# Lắng nghe sự kiện thay đổi output từ Sway
swaymsg -m -t subscribe '["output"]' 2>/dev/null | while read -r event; do
    # Đếm số lượng màn hình đang hoạt động (active == true)
    ACTIVE_COUNT=$(swaymsg -t get_outputs 2>/dev/null | jq '[.[] | select(.active == true)] | length' 2>/dev/null)
    
    # 1. Nếu không còn màn hình nào hoạt động (bằng 0), tự động bật lại màn hình laptop
    if [ "${ACTIVE_COUNT:-1}" -eq 0 ] 2>/dev/null; then
        swaymsg output "$PRIMARY" enable position 0 0
        notify-send -u critical "Display" "Restored laptop display ($PRIMARY)"
        continue
    fi

    # 2. Xử lý cắm nóng (Hotplug): Nếu có màn ngoài vừa cắm vào và bị Sway đặt đè tọa độ (0, 0)
    PRIMARY_ACTIVE=$(swaymsg -t get_outputs 2>/dev/null | jq -r --arg prim "$PRIMARY" '.[] | select(.name == $prim and .active == true) | .name')
    if [ -n "$PRIMARY_ACTIVE" ]; then
        # Tìm màn ngoài đang active nhưng bị trùng tọa độ (0, 0) với màn laptop
        OVERLAPPED_SECONDARY=$(swaymsg -t get_outputs 2>/dev/null | jq -r --arg prim "$PRIMARY" '
            .[] | select(.name != $prim and .active == true and .rect.x == 0 and .rect.y == 0) | .name
        ' | head -n 1)

        if [ -n "$OVERLAPPED_SECONDARY" ]; then
            PRIMARY_WIDTH=$(swaymsg -t get_outputs 2>/dev/null | jq -r --arg prim "$PRIMARY" '.[] | select(.name == $prim) | .current_mode.width // 1920')
            PRIMARY_WIDTH=${PRIMARY_WIDTH:-1920}
            if [ "$OVERLAPPED_SECONDARY" = "HDMI-A-1" ]; then
                swaymsg output "$OVERLAPPED_SECONDARY" enable mode --custom 1920x1080@100Hz position "$PRIMARY_WIDTH" 0
            else
                swaymsg output "$OVERLAPPED_SECONDARY" enable position "$PRIMARY_WIDTH" 0
            fi
            notify-send -t 1500 -h string:x-canonical-private-synchronous:display \
                -i video-display "Display" "Tự động mở rộng màn hình ($OVERLAPPED_SECONDARY)"
        fi
    fi

    # 3. Bảo vệ chống lỗi EDID (kernel amdgpu không đọc được EDID khiến màn tụt về 640x480)
    HDMI_WIDTH=$(swaymsg -t get_outputs 2>/dev/null | jq -r '.[] | select(.name == "HDMI-A-1" and .active == true) | .current_mode.width // empty')
    if [ -n "$HDMI_WIDTH" ] && [ "$HDMI_WIDTH" -lt 1920 ]; then
        swaymsg output HDMI-A-1 mode --custom 1920x1080@100Hz
    fi
done
