#!/bin/bash
# Restore the desktop appearance saved for each session.

SESSION="$1"
case "$SESSION" in
    sway|hyprland|kde|gnome) ;;
    *) echo "Dùng: $0 <sway|hyprland|kde|gnome>" >&2; exit 1 ;;
esac

DIR="$(dirname "$(readlink -f "$0")")"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/session-theme"
mkdir -p "$STATE"

KEYS=(
    "org.gnome.desktop.interface gtk-theme"
    "org.gnome.desktop.interface icon-theme"
    "org.gnome.desktop.interface cursor-theme"
    "org.gnome.desktop.interface cursor-size"
    "org.gnome.desktop.interface font-name"
    "org.gnome.desktop.interface document-font-name"
    "org.gnome.desktop.interface monospace-font-name"
    "org.gnome.desktop.interface color-scheme"
    "org.gnome.desktop.interface accent-color"
    "org.gnome.desktop.wm.preferences button-layout"
)

save_snapshot() {
    local out="$1" k tmp
    tmp="$(mktemp "$STATE/.tmp.XXXXXX")" || return 1
    for k in "${KEYS[@]}"; do
        # shellcheck disable=SC2086
        echo "$k $(gsettings get $k 2>/dev/null)" >> "$tmp"
    done
    mv "$tmp" "$out"
}

load_snapshot() {
    local schema key value
    while read -r schema key value; do
        [ -z "$schema" ] || [ "${schema:0:1}" = "#" ] || [ -z "$value" ] && continue
        gsettings set "$schema" "$key" "$value" 2>/dev/null
    done < "$1"
}

LAST="$(cat "$STATE/last" 2>/dev/null)"
[ -n "$LAST" ] && save_snapshot "$STATE/$LAST.conf"

if [ -f "$STATE/$SESSION.conf" ]; then
    load_snapshot "$STATE/$SESSION.conf"
else
    load_snapshot "$DIR/defaults/$SESSION.conf"
fi
# Apply the active desktop's typography after restoring its saved appearance.
case "$SESSION:${XDG_CURRENT_DESKTOP,,}" in
    sway:sway*|hyprland:hyprland*)
        [ -r "${2:-}" ] && load_snapshot "$2"
        ;;
    gnome:*gnome*)
        load_snapshot "$DIR/gnome-fonts.conf"
        ;;
esac
echo "$SESSION" > "$STATE/last"

# Restore GTK overrides when leaving GNOME.
python3 "$DIR/gtk-session-style.py" "$SESSION"

# Scope Qt integration to the actual GNOME session's activated applications.
if [ "$SESSION" = gnome ] && [[ "${XDG_CURRENT_DESKTOP,,}" == *gnome* ]]; then
    dbus-update-activation-environment --systemd QT_QPA_PLATFORMTHEME=gtk3 2>/dev/null
elif [ "$SESSION" = sway ] || [ "$SESSION" = hyprland ]; then
    dbus-update-activation-environment QT_QPA_PLATFORMTHEME= 2>/dev/null
    systemctl --user unset-environment QT_QPA_PLATFORMTHEME 2>/dev/null
fi

# Window controls are session policy, not a theme snapshot preference.
case "$SESSION" in
    sway|hyprland) button_layout=':' ;;
    gnome) button_layout=':minimize,maximize,close' ;;
    *) button_layout='' ;;
esac
[ -n "$button_layout" ] && gsettings set org.gnome.desktop.wm.preferences button-layout "$button_layout" 2>/dev/null

cursor="$(gsettings get org.gnome.desktop.interface cursor-theme 2>/dev/null | tr -d "'")"
size="$(gsettings get org.gnome.desktop.interface cursor-size 2>/dev/null | tr -d "'")"
[ -z "$size" ] || [ "$size" = "0" ] && size="24"

if [ -z "$cursor" ] || [ "$cursor" = "default" ]; then
    case "$SESSION" in
        gnome) cursor="Adwaita" ;;
        sway|hyprland) cursor="Banana" ;;
        kde) cursor="breeze_cursors" ;;
        *) cursor="Adwaita" ;;
    esac
    gsettings set org.gnome.desktop.interface cursor-theme "$cursor" 2>/dev/null || true
fi

# Set the fallback cursor for XWayland and X11.
mkdir -p "$HOME/.icons/default"
cat > "$HOME/.icons/default/index.theme" <<EOF
[Icon Theme]
Name=Default
Comment=Default Cursor Theme
Inherits=$cursor
EOF

# Keep GTK settings consistent with dconf.
python3 "$DIR/gtk-settings.py" "$button_layout" "$cursor" "$size"

dbus-update-activation-environment --systemd XCURSOR_THEME="$cursor" XCURSOR_SIZE="$size" 2>/dev/null
systemctl --user set-environment XCURSOR_THEME="$cursor" XCURSOR_SIZE="$size" 2>/dev/null

if command -v xrdb >/dev/null 2>&1; then
    printf 'Xcursor.theme: %s\nXcursor.size: %s\n' "$cursor" "$size" | xrdb -merge - 2>/dev/null || true
fi

if [ "$SESSION" = "sway" ] && [ -n "$SWAYSOCK" ]; then
    swaymsg seat "*" xcursor_theme "$cursor" "$size" >/dev/null 2>&1
fi

if [ "$SESSION" = "hyprland" ]; then
    hyprctl setcursor "$cursor" "$size" >/dev/null 2>&1
fi

# Clear stale compositor state before starting GNOME portals.
if [ "$SESSION" = "gnome" ]; then
    dbus-update-activation-environment SWAYSOCK= I3SOCK= HYPRLAND_INSTANCE_SIGNATURE= HYPRLAND_CMD= QT_QPA_PLATFORM= ELECTRON_OZONE_PLATFORM_HINT= 2>/dev/null
    systemctl --user unset-environment SWAYSOCK I3SOCK HYPRLAND_INSTANCE_SIGNATURE HYPRLAND_CMD QT_QPA_PLATFORM ELECTRON_OZONE_PLATFORM_HINT 2>/dev/null
    systemctl --user stop swaync 2>/dev/null
    systemctl --user restart --no-block xdg-desktop-portal-gnome xdg-desktop-portal-gtk xdg-desktop-portal 2>/dev/null
fi
