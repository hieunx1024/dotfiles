#!/bin/bash
# Danh sách cửa sổ nhóm theo workspace, tự động ôm sát nội dung và cân đối theo màn hình (Super+Tab)

# 1. Nhận diện màn hình đang active để tự động tính toán kích thước hiển thị tối ưu
read -r FOCUSED_OUT OUT_W OUT_H <<< "$(swaymsg -t get_outputs 2>/dev/null | jq -r '([.[] | select(.focused)][0] // .[0]) | "\(.name) \(.rect.width) \(.rect.height)"')"
FOCUSED_OUT="${FOCUSED_OUT:-}"
OUT_W="${OUT_W:-1920}"
OUT_H="${OUT_H:-1080}"

# Giới hạn kích thước tối đa theo màn hình:
# - Màn nhỏ (Laptop 768p, 800p, hoặc 1080p scale 1.25x/1.5x): tối đa 25 đơn vị Fuzzel (~385px), 7 dòng
# - Màn trung bình (900p, 1050p, 1080p scale 1.25x): tối đa 28 đơn vị Fuzzel (~425px), 8 dòng
# - Màn lớn (1080p 1.0x, 2K, 4K): tối đa 32 đơn vị Fuzzel (~480px), 9 dòng
if [ "$OUT_W" -le 1400 ] || [ "$OUT_H" -le 800 ]; then
    MAX_SCREEN_WIDTH=25
    MAX_LINES=7
    TITLE_MAX=34
elif [ "$OUT_W" -le 1680 ] || [ "$OUT_H" -le 960 ]; then
    MAX_SCREEN_WIDTH=28
    MAX_LINES=8
    TITLE_MAX=38
else
    MAX_SCREEN_WIDTH=32
    MAX_LINES=9
    TITLE_MAX=42
fi

# 2. Lấy danh sách cửa sổ từ cây Sway
rows=$(swaymsg -t get_tree 2>/dev/null | jq -r '
def windows_in(ws):
  ws as $w
  | [($w.nodes // [])[], ($w.floating_nodes // [])[]]
  | .. | objects
  | select((.type=="con" or .type=="floating_con") and .name != null and .name != "" and (.app_id != null or .window_properties.class? != null) and .app_id != "view-launcher")
  | [
      (if $w.name == "__i3_scratch" then "scratch" else ($w.num // $w.name // "?") | tostring end),
      .id,
      (.app_id // .window_properties.class // "unknown"),
      .name
    ];

[.. | objects | select(.type=="workspace")]
| sort_by(.num // 999)
| map(windows_in(.))
| .[]
| @tsv
')

if [ -z "$rows" ]; then
    exit 0
fi

TOTAL_WINDOWS=$(echo "$rows" | wc -l)
LINES=$TOTAL_WINDOWS
[ "$LINES" -gt "$MAX_LINES" ] && LINES=$MAX_LINES
[ "$LINES" -lt 1 ] && LINES=1

# 3. Quản lý Cache icon trong RAM để phản hồi tức thì (0ms)
CACHE_FILE="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/sway_icon_cache.tsv"
[ -f "$CACHE_FILE" ] || touch "$CACHE_FILE"

declare -A ICON_CACHE
TAB="$(printf '\t')"
while IFS="$TAB" read -r c_app c_icon || [ -n "$c_app" ]; do
    [ -n "$c_app" ] && [ -n "$c_icon" ] && ICON_CACHE["$c_app"]="$c_icon"
done < "$CACHE_FILE"

resolve_icon() {
    local appid="$1"
    [ -z "$appid" ] && return

    if [ -n "${ICON_CACHE[$appid]:-}" ]; then
        echo "${ICON_CACHE[$appid]}"
        return
    fi

    local desktop_file icon
    desktop_file=$(find /usr/share/applications ~/.local/share/applications -maxdepth 1 -iname "${appid}.desktop" 2>/dev/null | head -1)
    if [ -z "$desktop_file" ]; then
        desktop_file=$(grep -rl "^StartupWMClass=${appid}$" /usr/share/applications ~/.local/share/applications 2>/dev/null | head -1)
    fi
    if [ -n "$desktop_file" ]; then
        icon=$(grep -m1 "^Icon=" "$desktop_file" | cut -d= -f2- | tr -d '\r"' | tr -d "'")
        if [ -n "$icon" ]; then
            if [ -f "$icon" ]; then
                ICON_CACHE["$appid"]="$icon"
                echo -e "${appid}\t${icon}" >> "$CACHE_FILE"
                echo "$icon"
                return
            fi
            for ext in "" ".png" ".svg"; do
                if [ -f "/usr/share/pixmaps/${icon}${ext}" ]; then
                    ICON_CACHE["$appid"]="/usr/share/pixmaps/${icon}${ext}"
                    echo -e "${appid}\t/usr/share/pixmaps/${icon}${ext}" >> "$CACHE_FILE"
                    echo "/usr/share/pixmaps/${icon}${ext}"
                    return
                fi
            done
            ICON_CACHE["$appid"]="$icon"
            echo -e "${appid}\t${icon}" >> "$CACHE_FILE"
            echo "$icon"
            return
        fi
    fi
    for ext in ".png" ".svg"; do
        if [ -f "/usr/share/pixmaps/${appid}${ext}" ]; then
            ICON_CACHE["$appid"]="/usr/share/pixmaps/${appid}${ext}"
            echo -e "${appid}\t/usr/share/pixmaps/${appid}${ext}" >> "$CACHE_FILE"
            echo "/usr/share/pixmaps/${appid}${ext}"
            return
        fi
    done
    ICON_CACHE["$appid"]="$appid"
    echo -e "${appid}\t${appid}" >> "$CACHE_FILE"
    echo "$appid"
}

# 4. Rút gọn tên App (dùng làm fallback khi tiêu đề rỗng)
clean_app_name() {
    local app="$1"
    case "${app,,}" in
        firefox) echo "Firefox" ;;
        *chrome*) echo "Chrome" ;;
        *coccoc*) echo "CocCoc" ;;
        *telegram*) echo "Telegram" ;;
        *claude*) echo "Claude" ;;
        code|code-oss|*visual-studio-code*) echo "Code" ;;
        alacritty) echo "Alacritty" ;;
        kitty) echo "Kitty" ;;
        antigravity) echo "Antigravity" ;;
        *nautilus*|files) echo "Files" ;;
        *spotify*) echo "Spotify" ;;
        *viber*) echo "Viber" ;;
        *discord*) echo "Discord" ;;
        *slack*) echo "Slack" ;;
        *)
            local base="${app##*.}"
            base="${base%-desktop}"
            base="${base%-browser}"
            base="${base%-stable}"
            base="${base%-bin}"
            echo "${base^}"
            ;;
    esac
}

# 5. Tiêu đề tối giản: Lược bỏ hậu tố trùng lặp từ browser/editor, không lặp lại tên app vì đã có icon
clean_title() {
    local app="$1"
    local title="$2"
    
    title="${title% — Mozilla Firefox}"
    title="${title% - Mozilla Firefox}"
    title="${title% - Firefox}"
    title="${title% - Google Chrome}"
    title="${title% — Google Chrome}"
    title="${title% - Cốc Cốc}"
    title="${title% - CocCoc}"
    title="${title% - Visual Studio Code}"
    title="${title% — Visual Studio Code}"
    title="${title% - Code - OSS}"

    title="$(echo -e "${title}" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"

    if [ -z "$title" ] || [ "${title,,}" = "untitled" ]; then
        clean_app_name "$app"
    else
        echo "$title"
    fi
}

# 6. Tính toán chiều rộng ôm sát nội dung (Dynamic Hugging) triệt tiêu khoảng trống bên phải
max_item_len=0
items_file=$(mktemp "${XDG_RUNTIME_DIR:-/tmp}/sway_switcher_items.XXXXXX")
trap 'rm -f "$items_file"' EXIT

while IFS="$TAB" read -r ws wid appid title; do
    icon=$(resolve_icon "$appid")
    content=$(clean_title "$appid" "$title")
    
    if [ "$ws" = "scratch" ]; then
        ws_tag="[S]"
    else
        ws_tag="[${ws}]"
    fi

    display_str="${ws_tag} ${content}"
    if [ "${#display_str}" -gt "$TITLE_MAX" ]; then
        display_str="${display_str:0:$((TITLE_MAX - 1))}…"
    fi

    len=${#display_str}
    [ "$len" -gt "$max_item_len" ] && max_item_len=$len

    printf '%s\t%s\x00icon\x1f%s\n' "$wid" "$display_str" "$icon" >> "$items_file"
done <<< "$rows"

# Quy đổi độ dài ký tự sang đơn vị Fuzzel để ôm khít nội dung, không thừa khoảng đen bên phải:
TARGET_WIDTH=$(( (max_item_len * 75 / 10 + 80) / 14 ))
[ "$TARGET_WIDTH" -lt 18 ] && TARGET_WIDTH=18
[ "$TARGET_WIDTH" -gt "$MAX_SCREEN_WIDTH" ] && TARGET_WIDTH=$MAX_SCREEN_WIDTH

# 7. Gọi fuzzel với tham số output, font fallback Nerd Font và kích thước ôm khít hoàn hảo
OUTPUT_ARGS=()
[ -n "$FOCUSED_OUT" ] && OUTPUT_ARGS=(-o "$FOCUSED_OUT")

id=$(fuzzel -d -f "Noto Sans, Symbols Nerd Font:size=12" -p "󰍉 Switch ❯ " --with-nth=2 --accept-nth=1 -l "$LINES" -w "$TARGET_WIDTH" "${OUTPUT_ARGS[@]}" < "$items_file")

if [ -n "$id" ]; then
    exec swaymsg -q "[con_id=$id] focus"
fi
