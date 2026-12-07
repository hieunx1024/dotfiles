#!/usr/bin/env bash
# Tự động bung cửa sổ từ scratchpad khi click vào thông báo của app (Viber, Discord, Spotify).
set -u

app="${1:-}"
[ -n "$app" ] || exit 0

# Đóng panel SwayNC mượt sau khi action được kích hoạt (tránh race condition với unrealize)
(sleep 0.25 && swaync-client -cp) >/dev/null 2>&1 &

exec "$HOME/.config/sway/scripts/scratch-toggle.sh" "$app" --show
