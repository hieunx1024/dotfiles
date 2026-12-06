#!/usr/bin/env bash
# tab-toggle.sh: Điều khiển chế độ Tabbed (Super + M) trên Sway
# - Nếu đang ở chế độ tabbed: thoát tabbed về split (giữ gaps = 0).
# - Nếu chưa ở chế độ tabbed:
#     + Nếu có từ 2 cửa sổ trở lên: chuyển sang tabbed (gaps = 0).
#     + Nếu chỉ có 1 (hoặc 0) cửa sổ: thông báo cần ít nhất 2 cửa sổ để gom tab.
set -u

ws_name=$(swaymsg -t get_workspaces 2>/dev/null | jq -r '[.[] | select(.focused)][0].name // empty')
[ -z "$ws_name" ] && exit 0

ws_info=$(swaymsg -t get_tree 2>/dev/null | jq -r --arg ws "$ws_name" '
    [.. | objects | select(.type? == "workspace" and .name? == $ws)][0] |
    {
        has_tab: ([.. | objects | select(.layout? == "tabbed")] | length > 0),
        win_count: ([.. | objects | select(.type? == "con" and .nodes? and (.nodes | length == 0) and (.window? or .app_id? or .name?))] | length)
    } | "\(.has_tab)|\(.win_count)"
')

IFS='|' read -r has_tab win_count <<< "${ws_info:-false|0}"

if [ "$has_tab" = "true" ]; then
    # Đang ở tabbed -> thoát tabbed về split và giữ gaps 0
    swaymsg "layout toggle tabbed split; gaps inner current set 0; gaps outer current set 0" >/dev/null 2>&1
else
    # Chưa ở tabbed
    if [ "${win_count:-0}" -ge 2 ]; then
        # Đủ 2 cửa sổ trở lên -> bật tabbed và thu gọn gaps
        swaymsg "layout toggle tabbed split; gaps inner current set 0; gaps outer current set 0" >/dev/null 2>&1
    else
        # Chỉ có 1 cửa sổ -> không cần bật tabbed
        notify-send -t 1500 -h string:x-canonical-private-synchronous:tab "Tab Mode" "Need at least 2 windows " 2>/dev/null
    fi
fi
