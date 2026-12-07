#!/usr/bin/env bash
# Smart window close helper for Hyprland (port từ sway/scripts/close-window.sh).
# Với các cửa sổ scratchpad (Viber, Spotify, Discord, hoặc cửa sổ đang stash),
# ẩn về special workspace tương ứng thay vì hủy tiến trình; cửa sổ thường thì killactive.
set -u

STATE_DIR="${XDG_RUNTIME_DIR:-/tmp}/hypr-scratch-state"
client="$(hyprctl activewindow -j 2>/dev/null)" || exit 0
address="$(jq -r '.address // ""' <<<"$client")"
ws="$(jq -r '.workspace.name // ""' <<<"$client")"
cls="$(jq -r '.class // ""' <<<"$client")"

[ -n "$address" ] || exit 0

cls_lower="$(printf '%s' "$cls" | tr '[:upper:]' '[:lower:]')"
raw_addr="${address#0x}"
state_file="$STATE_DIR/${raw_addr}.json"

target_ws=""
case "$cls_lower" in
    viber|viberpc) target_ws="special:viber" ;;
    discord|vesktop|webcord) target_ws="special:discord" ;;
    spotify) target_ws="special:spotify" ;;
    *)
        if [ -s "$state_file" ] || [[ "$ws" == special:* ]]; then
            target_ws="special:scratch-${raw_addr}"
        fi
        ;;
esac

if [ -n "$target_ws" ]; then
    if [[ "$target_ws" == special:scratch-* ]]; then
        hyprctl dispatch movetoworkspacesilent "$target_ws,address:$address" >/dev/null
    else
        # Cất toàn bộ cửa sổ của app này trên cùng workspace (vd: Viber chính + popup)
        hyprctl clients -j 2>/dev/null \
            | jq -r --arg cls "$cls_lower" --arg ws "$ws" \
                '.[] | select((.class | ascii_downcase) == $cls and .workspace.name == $ws) | .address' \
            | while read -r addr; do
                [ -n "$addr" ] && hyprctl dispatch movetoworkspacesilent "$target_ws,address:$addr" >/dev/null
            done
    fi
    exit 0
fi

exec hyprctl dispatch killactive
