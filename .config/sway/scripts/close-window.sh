#!/usr/bin/env bash
# Smart window close helper for Sway
# For scratchpad windows (Viber, Spotify, Discord, or any window in scratchpad),
# hide them to scratchpad instead of destroying their window surface.
# For regular windows, issue standard sway kill.
set -u

focused_info=$(swaymsg -t get_tree 2>/dev/null | jq -r '
    [.. | objects | select(.focused? == true)] | .[0] // empty |
    "\(.id)|\(.app_id // .window_properties?.class // "")|\(.scratchpad_state // "none")|\((.marks // []) | join(","))"
')

if [ -n "$focused_info" ]; then
    IFS='|' read -r node_id app_id scratch_state marks <<< "$focused_info"
    app_id_lower=$(echo "$app_id" | tr '[:upper:]' '[:lower:]')

    # If the focused window is in scratchpad or is a dedicated scratchpad app
    if [[ "$scratch_state" != "none" ]] || \
       [[ "$marks" =~ (viber|discord|spotify) ]] || \
       [[ "$app_id_lower" =~ ^(viber|discord|vesktop|webcord|spotify)$ ]]; then
        exec swaymsg "[con_id=$node_id] move scratchpad"
    fi
fi

exec swaymsg kill
