#!/usr/bin/env bash
# Tự động bung cửa sổ từ scratchpad khi click vào thông báo của app (Viber, Discord, Spotify).
set -u

app="${1:-}"

# Đóng panel SwayNC một cách mượt mà sau khi action được kích hoạt (tránh race condition với unrealize)
(sleep 0.25 && swaync-client -cp) >/dev/null 2>&1 &

if [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || [ "${XDG_CURRENT_DESKTOP:-}" = "Hyprland" ]; then
    case "$app" in
        viber)
            "$HOME/.config/hypr/scripts/scratch-app.sh" '(?i)viber' viber --show
            ;;
        discord)
            "$HOME/.config/hypr/scripts/scratch-app.sh" '(?i)(discord|vesktop|webcord)' discord --show
            ;;
        spotify)
            "$HOME/.config/hypr/scripts/spotify.sh" --show
            ;;
    esac
elif [ -n "${SWAYSOCK:-}" ] || [ "${XDG_CURRENT_DESKTOP:-}" = "sway" ]; then
    "$HOME/.config/sway/scripts/scratch-toggle.sh" "$app" --show
fi
