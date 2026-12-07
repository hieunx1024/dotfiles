#!/usr/bin/env bash

set -u

class_regex="${1:?usage: scratch-app.sh CLASS_REGEX WORKSPACE [--show|--toggle]}"
workspace="${2:?usage: scratch-app.sh CLASS_REGEX WORKSPACE [--show|--toggle]}"
mode="${3:---toggle}"

find_client() {
    hyprctl clients -j 2>/dev/null \
        | jq -c --arg regex "$class_regex" '
            [.[] | select(.class | test($regex))]
            | sort_by(if (.title | test("(?i)Rakuten Viber")) then 0 else 1 end)
            | .[0] // empty
        '
}

# 1. Tìm thông tin cửa sổ khớp với class_regex (ưu tiên cửa sổ chính nếu có nhiều cửa sổ như xem ảnh/popup)
client_json="$(find_client)"

# Nếu app chưa chạy -> tự khởi chạy giống scratch-toggle.sh bên Sway
if [[ -z "$client_json" ]]; then
    launch_cmd=""
    case "$workspace" in
        discord)
            launch_cmd='(command -v vesktop >/dev/null 2>&1 && exec vesktop) || (command -v discord >/dev/null 2>&1 && exec discord) || (command -v webcord >/dev/null 2>&1 && exec webcord)'
            ;;
        viber)
            command -v viber >/dev/null 2>&1 && launch_cmd="viber"
            ;;
    esac
    if [[ -n "$launch_cmd" ]]; then
        eval "$launch_cmd" >/dev/null 2>&1 &
        for _ in {1..30}; do
            sleep 0.1
            client_json="$(find_client)"
            [[ -n "$client_json" ]] && break
        done
    fi
fi

[[ -n "$client_json" ]] || exit 0

client_ws="$(jq -r '.workspace.name // ""' <<<"$client_json")"
client_addr="$(jq -r '.address // ""' <<<"$client_json")"

# 2. Lấy workspace hiện tại đang active
active_ws="$(hyprctl activeworkspace -j 2>/dev/null | jq -r '.name // "1"')"
visible_special="$(hyprctl monitors -j 2>/dev/null \
    | jq -r '[.[] | select(.focused)][0].specialWorkspace.name // ""')"

# Đóng overlay special workspace cũ nếu đang hiển thị dở
if [[ "$visible_special" == "special:$workspace" ]]; then
    hyprctl dispatch togglespecialworkspace "$workspace" >/dev/null
    sleep 0.05
fi

# 3. Nếu app đang nằm ở chính workspace hiện tại (tức là đang hiển thị trước mắt người dùng):
if [[ "$client_ws" == "$active_ws" ]]; then
    if [[ "$mode" == "--toggle" ]]; then
        # Người dùng bấm toggle -> cất toàn bộ cửa sổ của app này vào special workspace ẩn
        hyprctl clients -j 2>/dev/null \
            | jq -r --arg regex "$class_regex" --arg ws "$active_ws" \
                '.[] | select(.class | test($regex)) | select(.workspace.name == $ws) | .address' \
            | while read -r addr; do
                [[ -n "$addr" ]] && hyprctl dispatch movetoworkspacesilent "special:$workspace,address:$addr" >/dev/null
            done
        exit 0
    fi
fi

# 4. Khi cần hiển thị: Đưa app về NGAY WORKSPACE HIỆN TẠI (regular workspace)
# Nhờ chạy trên workspace thường, mọi tính năng xem ảnh, popup, menu, call của Qt/Wayland hoạt động 100% không bị xung đột overlay
if [[ "$client_ws" =~ ^special: ]]; then
    hyprctl clients -j 2>/dev/null \
        | jq -r --arg regex "$class_regex" --arg ws "$client_ws" \
            '.[] | select(.class | test($regex)) | select(.workspace.name == $ws) | .address' \
        | while read -r addr; do
            [[ -n "$addr" ]] && hyprctl dispatch movetoworkspace "$active_ws,address:$addr" >/dev/null
        done
fi

hyprctl dispatch movetoworkspace "$active_ws,address:$client_addr" >/dev/null
hyprctl dispatch setfloating "address:$client_addr" >/dev/null
hyprctl dispatch resizewindowpixel "exact 1200 800,address:$client_addr" >/dev/null
hyprctl dispatch centerwindow "address:$client_addr" >/dev/null
hyprctl dispatch focuswindow "address:$client_addr" >/dev/null
