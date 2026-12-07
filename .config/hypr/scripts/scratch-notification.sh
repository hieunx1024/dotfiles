#!/usr/bin/env bash
# Tự động bung cửa sổ từ scratchpad khi click vào thông báo của app (Viber, Discord, Spotify).
set -u

app="${1:-}"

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
