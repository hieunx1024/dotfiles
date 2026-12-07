#!/bin/bash
# Nạp plugin hyprtasking (gọi bằng `exec =`, chạy lại mỗi lần reload - đã nạp thì bỏ qua).
LOCK="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/hypr-plugins-loading.lock"
exec 9>"$LOCK" || exit 1
flock -n 9 || exit 0

HYPRTASKING=$HOME/.local/lib/hyprland/hyprtasking.so
[ -f "$HYPRTASKING" ] || exit 0

LOADED=$(hyprctl plugin list) || exit 1
grep -qi hyprtasking <<<"$LOADED" && exit 0

hyprctl plugin load "$HYPRTASKING" >/dev/null || {
    notify-send "Hyprland overview" "Không nạp được hyprtasking; dùng trình chuyển cửa sổ dự phòng."
    exit 1
}

# Nạp xong reload để plugin đọc khối plugin {}
hyprctl reload >/dev/null
