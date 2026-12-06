#!/bin/bash
set -e

waybar_dir="$HOME/.config/hypr/waybar"
if grep -q '"group/center"' "$waybar_dir/config.jsonc" 2>/dev/null; then
    layout=full
    message='Waybar: chế độ đầy đủ'
else
    layout=minimal
    message='Waybar: chế độ minimal'
fi

layout_dir="$waybar_dir/layouts/$layout"
[[ -f "$layout_dir/config.jsonc" && -f "$layout_dir/style.css" ]]
cp "$layout_dir/config.jsonc" "$waybar_dir/config.jsonc"
cp "$layout_dir/style.css" "$waybar_dir/style.css"

while read -r pid; do
    { mapfile -d '' -t args < "/proc/$pid/cmdline"; } 2>/dev/null || continue
    if [[ ${args[1]:-} == -c && ${args[2]:-} == "$waybar_dir/config.jsonc" ]]; then
        kill -USR2 "$pid" 2>/dev/null || true
    fi
done < <(pgrep -u "$UID" -x waybar)

notify-send 'Waybar (Hyprland)' "$message" -i preferences-desktop-theme
