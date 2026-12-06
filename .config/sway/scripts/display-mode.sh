#!/bin/bash

# 1. Tự động phát hiện màn hình
PRIMARY=$(swaymsg -t get_outputs | jq -r '.[] | select(.name | startswith("eDP") or startswith("LVDS") or startswith("DSI")) | .name' | head -n 1)
if [ -z "$PRIMARY" ]; then
    PRIMARY=$(swaymsg -t get_outputs | jq -r '.[0].name')
fi

SECONDARY=$(swaymsg -t get_outputs | jq -r --arg prim "$PRIMARY" '.[] | select(.name != $prim) | .name' | head -n 1)

# Kiểm tra nếu không có màn hình ngoài
if [ -z "$SECONDARY" ]; then
    notify-send -u critical "Display" "No external display detected"
    # Đảm bảo màn hình laptop luôn bật nếu không có màn hình ngoài
    swaymsg output "$PRIMARY" enable position 0 0
    exit 1
fi

# 2. Lấy độ phân giải động bằng jq
PRIMARY_WIDTH=$(swaymsg -t get_outputs | jq -r --arg prim "$PRIMARY" '.[] | select(.name == $prim) | .current_mode.width // .modes[0].width')
PRIMARY_HEIGHT=$(swaymsg -t get_outputs | jq -r --arg prim "$PRIMARY" '.[] | select(.name == $prim) | .current_mode.height // .modes[0].height')
SECONDARY_WIDTH=$(swaymsg -t get_outputs | jq -r --arg sec "$SECONDARY" '.[] | select(.name == $sec) | .current_mode.width // .modes[0].width')
SECONDARY_HEIGHT=$(swaymsg -t get_outputs | jq -r --arg sec "$SECONDARY" '.[] | select(.name == $sec) | .current_mode.height // .modes[0].height')

# Dự phòng nếu không lấy được độ phân giải hoặc bị lỗi EDID (tụt về 640x480)
if [ "$SECONDARY" = "HDMI-A-1" ] && { [ -z "$SECONDARY_WIDTH" ] || [ "$SECONDARY_WIDTH" -lt 1920 ]; }; then
    SECONDARY_WIDTH=1920
    SECONDARY_HEIGHT=1080
    swaymsg output HDMI-A-1 mode --custom 1920x1080@100Hz 2>/dev/null
fi
PRIMARY_WIDTH=${PRIMARY_WIDTH:-1920}
PRIMARY_HEIGHT=${PRIMARY_HEIGHT:-1080}
SECONDARY_WIDTH=${SECONDARY_WIDTH:-1920}
SECONDARY_HEIGHT=${SECONDARY_HEIGHT:-1080}

OPTIONS="󰌢  Laptop Only\n󰍹  External Only\n󰍺  Extend Right\n󰍺  Extend Left\n󰍺  Extend Above\n󰍻  Mirror"

CHOICE=$(echo -e "$OPTIONS" | fuzzel -d -w 24 -l 6 -p "󰍹 Display ❯ ")

# Hàm dọn dẹp các tiến trình wl-mirror cũ
cleanup_mirror() {
    pkill wl-mirror 2>/dev/null
}

case "$CHOICE" in
    *"Laptop Only"*)
        cleanup_mirror
        # Bật màn hình laptop trước
        swaymsg output "$PRIMARY" enable position 0 0
        # Tắt màn hình ngoài: sway tự dời các workspace sang màn laptop mà không tạo workspace rỗng
        swaymsg output "$SECONDARY" disable
        notify-send -t 1500 -h string:x-canonical-private-synchronous:display \
            -i video-display "Display" "Laptop Only ($PRIMARY)"
        ;;
    *"External Only"*)
        cleanup_mirror
        # Bật màn hình ngoài tại vị trí 0 0
        swaymsg output "$SECONDARY" enable position 0 0
        # Tắt màn hình laptop: sway tự dời các workspace sang màn ngoài mà không tạo workspace rỗng
        swaymsg output "$PRIMARY" disable
        notify-send -t 1500 -h string:x-canonical-private-synchronous:display \
            -i video-display "Display" "External Only ($SECONDARY)"
        ;;
    *"Extend Right"*)
        cleanup_mirror
        # Màn hình laptop làm tham chiếu ở (0, 0), màn ngoài ở bên phải (primary_width, 0)
        swaymsg output "$PRIMARY" enable position 0 0
        swaymsg output "$SECONDARY" enable position "$PRIMARY_WIDTH" 0
        notify-send -t 1500 -h string:x-canonical-private-synchronous:display \
            -i video-display "Display" "Extend: Laptop ← | → External"
        ;;
    *"Extend Left"*)
        cleanup_mirror
        # Màn hình laptop làm tham chiếu ở (secondary_width, 0), màn ngoài ở bên trái (0, 0)
        swaymsg output "$SECONDARY" enable position 0 0
        swaymsg output "$PRIMARY" enable position "$SECONDARY_WIDTH" 0
        notify-send -t 1500 -h string:x-canonical-private-synchronous:display \
            -i video-display "Display" "Extend: External ← | → Laptop"
        ;;
    *"Extend Above"*)
        cleanup_mirror
        # Màn hình ngoài làm tham chiếu ở (0, 0), màn laptop ở dưới (0, secondary_height)
        swaymsg output "$SECONDARY" enable position 0 0
        swaymsg output "$PRIMARY" enable position 0 "$SECONDARY_HEIGHT"
        notify-send -t 1500 -h string:x-canonical-private-synchronous:display \
            -i video-display "Display" "Extend: External ↑ / ↓ Laptop"
        ;;
    *"Mirror"*)
        if ! command -v wl-mirror >/dev/null 2>&1; then
            notify-send -u critical "Display" "wl-mirror is not installed"
            exit 1
        fi
        cleanup_mirror
        # Bật màn hình laptop tại (0, 0)
        swaymsg output "$PRIMARY" enable position 0 0
        # Bật màn ngoài ở vị trí biệt lập (4000, 0) để khóa chuột không bị trôi
        swaymsg output "$SECONDARY" enable position 4000 0
        # Chỉ dời các workspace đang thực sự mở về màn hình laptop để wl-mirror kế thừa trọn vẹn
        for ws in $(swaymsg -t get_workspaces 2>/dev/null | jq -r '.[].num // empty'); do
            swaymsg "workspace number $ws, move workspace to output $PRIMARY" 2>/dev/null
        done
        
        # Đợi màn hình ngoài thực sự active trước khi khởi chạy wl-mirror
        for k in {1..20}; do
            if swaymsg -t get_outputs | jq -e --arg sec "$SECONDARY" '.[] | select(.name == $sec and .active == true)' >/dev/null; then
                break
            fi
            sleep 0.1
        done
        
        # Chạy wl-mirror toàn màn hình trên màn ngoài để phản chiếu màn laptop
        wl-mirror -b screencopy-shm --fullscreen-output "$SECONDARY" "$PRIMARY" >/dev/null 2>&1 &
        notify-send -t 1500 -h string:x-canonical-private-synchronous:display \
            -i video-display "Display" "Mirroring ($PRIMARY ➔ $SECONDARY)"
        ;;
    *)
        exit 1
        ;;
esac
