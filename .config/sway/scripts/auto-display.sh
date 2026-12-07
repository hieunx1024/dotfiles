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
    PRIMARY=$(swaymsg -t get_outputs 2>/dev/null | jq -r '.[0].name // "eDP-1"')
fi

# Lắng nghe sự kiện thay đổi output từ Sway
swaymsg -m -t subscribe '["output"]' 2>/dev/null | while read -r _event; do
    outputs_json=$(swaymsg -t get_outputs 2>/dev/null) || continue

    # 1. Nếu không còn màn hình nào hoạt động, tự động bật lại màn hình chính
    ACTIVE_COUNT=$(jq '[.[] | select(.active == true)] | length' <<<"$outputs_json" 2>/dev/null)
    if [ "${ACTIVE_COUNT:-1}" -eq 0 ] 2>/dev/null; then
        swaymsg output "$PRIMARY" enable position 0 0
        notify-send -u critical "Display" "Restored laptop display ($PRIMARY)"
        continue
    fi

    # 2. Xử lý cắm nóng: nếu màn ngoài bị trùng tọa độ (0, 0) với màn laptop -> đẩy sang phải
    PRIMARY_ACTIVE=$(jq -r --arg prim "$PRIMARY" '.[] | select(.name == $prim and .active == true) | .name' <<<"$outputs_json")
    if [ -n "$PRIMARY_ACTIVE" ]; then
        OVERLAPPED_SECONDARY=$(jq -r --arg prim "$PRIMARY" '
            .[] | select(.name != $prim and .active == true and .rect.x == 0 and .rect.y == 0) | .name
        ' <<<"$outputs_json" | head -n 1)

        if [ -n "$OVERLAPPED_SECONDARY" ]; then
            PRIMARY_WIDTH=$(jq -r --arg prim "$PRIMARY" '.[] | select(.name == $prim) | .current_mode.width // 1920' <<<"$outputs_json")
            PRIMARY_WIDTH=${PRIMARY_WIDTH:-1920}
            swaymsg output "$OVERLAPPED_SECONDARY" enable position "$PRIMARY_WIDTH" 0
            notify-send -t 1500 -h string:x-canonical-private-synchronous:display \
                -i video-display "Display" "Tự động mở rộng màn hình ($OVERLAPPED_SECONDARY)"
        fi
    fi

    # 3. Nếu màn active bị tụt độ phân giải xuống dưới 1280 dù hỗ trợ chế độ cao hơn -> khôi phục mode lớn nhất
    while IFS=$'\t' read -r out_name best_mode; do
        [ -n "$out_name" ] && [ -n "$best_mode" ] && swaymsg output "$out_name" mode "$best_mode"
    done < <(jq -r '
        .[] | select(.active == true and (.current_mode.width // 9999) < 1280)
        | .name as $n
        | ([.modes[]? | select(.width >= 1280)] | max_by([.width * .height, .refresh])) as $m
        | select($m != null)
        | "\($n)\t\($m.width)x\($m.height)@\($m.refresh / 1000)Hz"
    ' <<<"$outputs_json" 2>/dev/null)
done
