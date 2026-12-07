#!/bin/bash
# Quản lý chế độ hiệu năng chuẩn cộng đồng qua power-profiles-daemon (powerprofilesctl)
export PATH="$HOME/.local/bin:$PATH"

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/hypr"
STATE_FILE="$STATE_DIR/power_mode"

if [ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && [[ "${XDG_CURRENT_DESKTOP:-}" != *Hyprland* ]]; then
    echo "Power profile này chỉ áp dụng trong phiên Hyprland." >&2
    exit 1
fi
mkdir -p "$STATE_DIR" || exit 1

pctl_request() {
    command -v powerprofilesctl >/dev/null 2>&1 || return 127
    timeout --kill-after=1s 3s powerprofilesctl "$@"
}

get_current() {
    local active
    active=$(pctl_request get 2>/dev/null)
    case "$active" in
        performance|balanced|power-saver)
            echo "$active"
            return
            ;;
    esac
    if [ -f "$STATE_FILE" ]; then
        local saved
        saved=$(cat "$STATE_FILE" 2>/dev/null)
        case "$saved" in
            performance|balanced|power-saver)
                echo "$saved"
                return
                ;;
        esac
    fi
    echo balanced
}

get_live_info() {
    local freq="" sys_w="" b
    freq=$(awk '{s+=$1; if ($1>m) m=$1; n++} END {if (n) printf "%.2f GHz (peak %.2f GHz)", s/n/1e6, m/1e6}' \
        /sys/devices/system/cpu/cpu*/cpufreq/scaling_cur_freq 2>/dev/null)

    for b in /sys/class/power_supply/BAT*; do
        [ -d "$b" ] || break
        [ "$(cat "$b/status" 2>/dev/null)" = "Discharging" ] || break
        if [ -r "$b/power_now" ]; then
            sys_w=$(awk '{printf "%.1f W", $1/1e6}' "$b/power_now")
        elif [ -r "$b/current_now" ] && [ -r "$b/voltage_now" ]; then
            sys_w=$(awk -v i="$(cat "$b/current_now")" -v v="$(cat "$b/voltage_now")" 'BEGIN {printf "%.1f W", i*v/1e12}')
        fi
        break
    done

    printf '\\n󰓅 Frequency: %s' "${freq:-N/A}"
    [ -n "$sys_w" ] && printf '\\n󰚥 Battery: %s' "$sys_w"
}

set_profile() {
    local target="$1" quiet="${2:-}"
    local lock_dir="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    exec 9>"$lock_dir/hypr-power-profile.lock" || return 1
    flock -w 10 9 || return 1

    case "$target" in
        next)
            case "$(get_current)" in
                performance) target=balanced ;;
                balanced) target=power-saver ;;
                *) target=performance ;;
            esac ;;
        prev)
            case "$(get_current)" in
                performance) target=power-saver ;;
                balanced) target=performance ;;
                *) target=balanced ;;
            esac ;;
        restore)
            if [ -f "$STATE_FILE" ]; then
                target=$(cat "$STATE_FILE" 2>/dev/null)
            else
                target=$(get_current)
            fi
            ;;
    esac

    case "$target" in
        performance|balanced|power-saver) ;;
        *) flock -u 9; return 2 ;;
    esac

    if ! pctl_request set "$target" >/dev/null 2>&1; then
        [ "$quiet" = quiet ] || notify-send -u normal "Power Profile" "Không thể đặt profile '$target' (kiểm tra power-profiles-daemon)."
        flock -u 9
        return 1
    fi

    printf '%s\n' "$target" > "$STATE_FILE"
    [ "$quiet" = quiet ] || notify-send -t 2000 -h string:x-canonical-private-synchronous:power \
        "Power Profile" "Switched to $target"
    pkill -RTMIN+2 waybar 2>/dev/null || true
    flock -u 9
}

case "$1" in
    --status)
        current=$(get_current)
        case "$current" in
            performance) icon="󱐋"; desc="Performance" ;;
            power-saver) icon="󱊢"; desc="Power Saver" ;;
            *)           icon="󰾆"; desc="Balanced"; current="balanced" ;;
        esac
        printf '{"text":"%s","alt":"%s","class":"%s","tooltip":"Profile: %s%s"}\n' \
            "$icon" "$current" "$current" "$desc" "$(get_live_info)"
        ;;
    --apply)   set_profile "${2:-$(get_current)}" ;;
    --restore) set_profile restore quiet ;;
    --next)    set_profile next ;;
    --prev)    set_profile prev ;;
    --menu|*)
        current=$(get_current)
        choice=$(printf "󱐋  Performance\n󰾆  Balanced\n󱊢  Power Saver" | \
            tiarun -d -p "󱐋 Power ($current) ❯ ")
        case "$choice" in
            *"Performance"*) set_profile "performance" ;;
            *"Balanced"*)    set_profile "balanced" ;;
            *"Power Saver"*) set_profile "power-saver" ;;
        esac
        ;;
esac
