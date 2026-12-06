#!/usr/bin/env bash
# Scratchpad toggle helper for Sway
# Ensures floating scratchpad windows are comfortably sized (1400x900 on 1080p)
# and reliably centered on screen every time they are opened.
set -u

app="${1:-generic}"
mode="${2:---toggle}"

# Calculate optimal size (1400x900 on 1080p, proportional scaling on other resolutions)
read -r out_w out_h <<< "$(swaymsg -t get_outputs 2>/dev/null | jq -r '[.[] | select(.focused)][0].rect | "\(.width) \(.height)"' 2>/dev/null)"
out_w="${out_w:-1920}"
out_h="${out_h:-1080}"

if [ "$out_w" -ge 1920 ] && [ "$out_h" -ge 1080 ]; then
    target_w=1400
    target_h=900
else
    target_w=$(( out_w * 75 / 100 ))
    target_h=$(( out_h * 82 / 100 ))
fi

case "$app" in
    viber)
        mark="viber"
        launch_cmd="viber"
        ;;
    discord)
        mark="discord"
        launch_cmd="(command -v vesktop >/dev/null 2>&1 && exec vesktop) || (command -v discord >/dev/null 2>&1 && exec discord) || (command -v webcord >/dev/null 2>&1 && exec webcord)"
        ;;
    spotify)
        mark="spotify"
        launch_cmd="/usr/bin/spotify --enable-features=UseOzonePlatform --ozone-platform=wayland"
        ;;
    generic|"")
        mark=""
        launch_cmd=""
        ;;
    *)
        mark="$app"
        launch_cmd=""
        ;;
esac

if [ -n "$mark" ]; then
    # Query window state in Sway tree with fallback to app_id/class
    state=$(swaymsg -t get_tree 2>/dev/null | jq -r --arg app "$app" --arg mark "$mark" '
        [.. | objects | select(
            ($mark != "" and .marks? and (.marks | contains([$mark]))) or
            ($app == "viber" and ((.app_id? // "" | test("(?i)viber")) or (.window_properties?.class? // "" | test("(?i)viber")))) or
            ($app == "discord" and ((.app_id? // "" | test("(?i)(discord|vesktop|webcord)")) or (.window_properties?.class? // "" | test("(?i)(discord|vesktop|webcord)")))) or
            ($app == "spotify" and ((.app_id? // "" | test("(?i)spotify")) or (.window_properties?.class? // "" | test("(?i)spotify"))))
        )] | .[0] // empty |
        "\(.id)|\(.focused)|\(.visible)"
    ')

    if [ -z "$state" ]; then
        # App window is not in tree -> launch it if launch command defined
        if [ -n "$launch_cmd" ]; then
            eval "$launch_cmd" >/dev/null 2>&1 &
            for i in {1..20}; do
                sleep 0.1
                node_id=$(swaymsg -t get_tree 2>/dev/null | jq -r --arg mark "$mark" '[.. | objects | select(.marks? and (.marks | contains([$mark])))] | .[0].id // empty')
                if [ -n "$node_id" ]; then
                    swaymsg "[con_id=$node_id] scratchpad show, resize set $target_w $target_h, move position center, focus" >/dev/null 2>&1
                    break
                fi
            done
        fi
        exit 0
    fi

    IFS='|' read -r node_id is_focused is_visible <<< "$state"

    if [ "$mode" = "--show" ]; then
        if [ "$is_visible" = "true" ]; then
            swaymsg "[con_id=$node_id] focus" >/dev/null 2>&1
        else
            swaymsg "[con_id=$node_id] scratchpad show, resize set $target_w $target_h, move position center, focus" >/dev/null 2>&1
        fi
    else
        # --toggle mode
        if [ "$is_visible" = "true" ]; then
            # Currently visible on workspace -> hide to scratchpad
            swaymsg "[con_id=$node_id] move scratchpad" >/dev/null 2>&1
        else
            # Hidden in scratchpad or on another workspace -> summon, resize, center, focus
            swaymsg "[con_id=$node_id] scratchpad show, resize set $target_w $target_h, move position center, focus" >/dev/null 2>&1
        fi
    fi
else
    # Generic scratchpad toggle ($mod+minus)
    # 1. Nếu có bất kỳ cửa sổ scratchpad nào đang HIỂN THỊ (visible) -> cất vào scratchpad (toggle off)
    visible_scratch_id=$(swaymsg -t get_tree 2>/dev/null | jq -r '
        ([.. | objects | select(.focused? == true and .scratchpad_state? and .scratchpad_state != "none")] | .[0].id) //
        ([.. | objects | select(.scratchpad_state? and .scratchpad_state != "none" and .visible? == true)] | .[0].id) // empty
    ')

    if [ -n "$visible_scratch_id" ]; then
        swaymsg "[con_id=$visible_scratch_id] move scratchpad" >/dev/null 2>&1
        exit 0
    fi

    # 2. Nếu có cửa sổ trong scratchpad -> summon ra màn hình, định cỡ và canh giữa
    hidden_count=$(swaymsg -t get_tree 2>/dev/null | jq -r '
        [.. | objects | select(.scratchpad_state? and .scratchpad_state != "none")] | length
    ')

    if [ "$hidden_count" -gt 0 ]; then
        swaymsg "scratchpad show, resize set $target_w $target_h, move position center, focus" >/dev/null 2>&1
        exit 0
    fi

    # 3. Scratchpad trống hoàn toàn:
    # Nếu Viber đang mở cửa sổ nhưng chưa ở scratchpad -> cất vào và summon
    viber_node=$(swaymsg -t get_tree 2>/dev/null | jq -r '
        [.. | objects | select((.app_id? // "" | test("(?i)viber")) or (.window_properties?.class? // "" | test("(?i)viber")))] | .[0].id // empty
    ')
    if [ -n "$viber_node" ]; then
        swaymsg "[con_id=$viber_node] move scratchpad, scratchpad show, resize set $target_w $target_h, move position center, focus" >/dev/null 2>&1
        exit 0
    fi

    # Nếu tiến trình Viber đang chạy nền (thu về tray) nhưng chưa có cửa sổ -> kích hoạt mở lại cửa sổ âm thầm
    if pgrep -f "/opt/viber/Viber" >/dev/null 2>&1; then
        viber >/dev/null 2>&1 &
        for i in {1..20}; do
            sleep 0.1
            if swaymsg -t get_tree 2>/dev/null | jq -e '.. | objects | select(.app_id? == "viber")' >/dev/null 2>&1; then
                swaymsg '[app_id="viber"] scratchpad show, resize set '"$target_w"' '"$target_h"', move position center, focus' >/dev/null 2>&1
                exit 0
            fi
        done
        exit 0
    fi

    # Nếu Viber chưa chạy nhưng có cài đặt trên máy -> khởi chạy Viber âm thầm vào scratchpad
    if command -v viber >/dev/null 2>&1; then
        viber >/dev/null 2>&1 &
        for i in {1..30}; do
            sleep 0.1
            if swaymsg -t get_tree 2>/dev/null | jq -e '.. | objects | select(.app_id? == "viber")' >/dev/null 2>&1; then
                swaymsg '[app_id="viber"] scratchpad show, resize set '"$target_w"' '"$target_h"', move position center, focus' >/dev/null 2>&1
                exit 0
            fi
        done
        exit 0
    else
        notify-send -t 2500 -h string:x-canonical-private-synchronous:scratchpad "Scratchpad" "Scratchpad đang trống\n(Bấm Super+Shift+- để đưa cửa sổ hiện tại vào)"
    fi
fi
