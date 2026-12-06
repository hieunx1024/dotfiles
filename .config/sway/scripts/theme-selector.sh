#!/bin/bash
# =============================================================================
# THEME SELECTOR & SWITCHER FOR SWAY DESKTOP
# Supports: Sway, Waybar, Alacritty, Fuzzel, SwayNC, Wlogout
# Usage:
#   theme-selector.sh              (Opens Fuzzel menu)
#   theme-selector.sh <theme-name> (Directly applies theme)
# =============================================================================

DOTFILES="$HOME/.dotfiles/.config"

# Danh sách theme
declare -A THEMES
THEMES["monochrome"]="󰔎  Monochrome"
THEMES["gruvbox"]="󰟡  Gruvbox Dark"
THEMES["tokyonight"]="󰖔  Tokyo Night"
THEMES["graphite"]="󰝤  Graphite"
THEMES["dracula"]="󰄛  Dracula Dark"
THEMES["white"]="󰄯  Pure White"
THEMES["sepia"]="󰷉  Sepia Paper"

apply_theme() {
    local target="$1"

    # Kiểm tra tính hợp lệ
    case "$target" in
        dracula|tokyonight|graphite|gruvbox|monochrome|white|sepia) ;;
        *)
            notify-send "Theme Switcher" "Theme không hợp lệ: $target" -u critical
            exit 1
            ;;
    esac

    # 1. Cập nhật Sway
    (cd "$HOME/.config/sway" && ln -sfn "themes/${target}.conf" "theme.conf")

    # 2. Cập nhật Waybar (giữ nguyên nếu đang ở chế độ minimal/default - xem waybar/scripts/toggle-mode.sh)
    local cur_waybar_mode
    cur_waybar_mode=$(basename "$(dirname "$(readlink -f "$HOME/.config/waybar/config.jsonc")")")
    if [ -d "$HOME/.config/waybar/themes/${target}" ] \
        && [ "$cur_waybar_mode" != "minimal" ] && [ "$cur_waybar_mode" != "default" ]; then
        local waybar_config="themes/${target}/config.jsonc"
        [ -e "$HOME/.config/waybar/$waybar_config" ] || waybar_config="shared/config.jsonc"
        (cd "$HOME/.config/waybar" && ln -sfn "$waybar_config" "config.jsonc" && ln -sfn "themes/${target}/style.css" "style.css")
    fi

    # 3. Cập nhật Alacritty
    if [ -f "$HOME/.config/alacritty/themes/${target}.toml" ]; then
        (cd "$HOME/.config/alacritty" && ln -sfn "themes/${target}.toml" "current-theme.toml")
        touch "$HOME/.config/alacritty/alacritty.toml" 2>/dev/null || true
    fi

    # 4. Cập nhật Fuzzel
    if [ -f "$HOME/.config/fuzzel/themes/${target}.ini" ]; then
        (cd "$HOME/.config/fuzzel" && ln -sfn "themes/${target}.ini" "theme.ini")
    fi

    # 5. Cập nhật SwayNC
    if [ -f "$HOME/.config/swaync/themes/${target}.css" ]; then
        (cd "$HOME/.config/swaync" && ln -sfn "themes/${target}.css" "colors.css")
        timeout 2s swaync-client -rs >/dev/null 2>&1 || true
    fi

    # 6. Cập nhật Wlogout
    if [ -f "$HOME/.config/wlogout/themes/${target}.css" ]; then
        (cd "$HOME/.config/wlogout" && ln -sfn "themes/${target}.css" "colors.css")
    fi

    # Lưu trạng thái theme hiện tại trước khi reload để các tiến trình con đọc đúng theme mới
    echo "$target" > "$HOME/.config/sway/current_theme"

    # 7. Reload Sway (tự động cập nhật màu viền Sway & restart Waybar)
    timeout 2s swaymsg reload >/dev/null 2>&1 || true

    # Hiển thị thông báo
    local title="Dracula Dark"
    [ "$target" = "tokyonight" ] && title="Tokyo Night"
    [ "$target" = "graphite" ] && title="Graphite"
    [ "$target" = "gruvbox" ] && title="Gruvbox Dark"
    [ "$target" = "monochrome" ] && title="Monochrome"
    [ "$target" = "white" ] && title="Pure White"
    [ "$target" = "sepia" ] && title="Sepia Paper"
    timeout 2s notify-send "Theme" "Switched to $title" -i preferences-desktop-theme || true
}

# Nếu có tham số truyền vào -> áp dụng trực tiếp
if [ -n "$1" ]; then
    apply_theme "$1"
    exit 0
fi

# Nếu không có tham số -> Mở menu Fuzzel
MENU_OPTIONS="${THEMES["monochrome"]}\n${THEMES["gruvbox"]}\n${THEMES["tokyonight"]}\n${THEMES["graphite"]}\n${THEMES["dracula"]}\n${THEMES["white"]}\n${THEMES["sepia"]}"

SELECTED=$(echo -e "$MENU_OPTIONS" | fuzzel --dmenu --prompt="󰔎 Theme ❯ " --width=24 --lines=7)

[ -z "$SELECTED" ] && exit 0

case "$SELECTED" in
    *"Dracula"*)
        apply_theme "dracula"
        ;;
    *"Tokyo Night"*)
        apply_theme "tokyonight"
        ;;
    *"Graphite"*)
        apply_theme "graphite"
        ;;
    *"Gruvbox Dark"*)
        apply_theme "gruvbox"
        ;;
    *"Monochrome"*)
        apply_theme "monochrome"
        ;;
    *"Pure White"*)
        apply_theme "white"
        ;;
    *"Sepia"*)
        apply_theme "sepia"
        ;;
esac
