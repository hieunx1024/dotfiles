#!/bin/bash
# Script quản lý & chọn chế độ hiệu năng (Performance, Balanced, Power Saver)
# Balanced ưu tiên phản hồi, giới hạn nhiệt; Silent vẫn do firmware điều tiết.
export PATH="$HOME/.local/bin:$PATH"

BOOST_FILE="/sys/devices/system/cpu/cpufreq/boost"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/hypr"
STATE_FILE="$STATE_DIR/power_mode"

# Cấu hình giới hạn xung nhịp phần cứng (kHz):
# - Performance: Mở hết công suất phần cứng (tối đa 4.4 GHz), quạt Auto
# - Balanced: Khóa trần ở 3.4 GHz (giảm nhiệt khi làm việc thường ngày)
# - Power Saver: Khóa trần ở 2.4 GHz, tiết kiệm pin tối đa
HW_MAX_FREQ=$(cat /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq 2>/dev/null || echo 4465261)
BALANCED_MAX_FREQ=3400000      # 3.4 GHz
POWER_SAVER_MAX_FREQ=2400000   # 2.4 GHz

# Tính chuỗi GHz hiển thị cho Balanced (3.4)
BALANCED_FREQ_GHZ=$(awk "BEGIN {printf \"%.1f\", $BALANCED_MAX_FREQ / 1000000}")

# Chỉ phiên Hyprland được áp dụng chính sách phần cứng này.
if [ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && [[ "${XDG_CURRENT_DESKTOP:-}" != *Hyprland* ]]; then
    echo "Power profile này chỉ áp dụng trong phiên Hyprland." >&2
    exit 1
fi
mkdir -p "$STATE_DIR" || exit 1

# Bound D-Bus stalls so a missing daemon cannot freeze Waybar/profile switching.
pctl_request() {
    timeout --kill-after=1s 3s powerprofilesctl "$@"
}

# No command-line arguments: compatible with the exact NOPASSWD sudoers entry.
ofc_request() {
    printf '%s\n' "$1" | timeout --kill-after=3s 8s sudo -n /usr/bin/python3 \
        "$HOME/.local/share/ofc/OFC.py" 2>/dev/null
}

set_fan_profile() {
    case "$1" in auto|silent|basic|advanced|cooler_booster) ;; *) return 2 ;; esac
    ofc_request "{\"action\":\"profile\",\"profile\":\"$1\"}" >/dev/null
}

get_current() {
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

    # Không suy mode từ phần cứng vì có thể còn trạng thái của phiên WM trước.
    echo balanced
}

# Số liệu trực tiếp cho tooltip (đã có sẵn ký tự \n dạng literal để nhúng vào JSON)
get_live_info() {
    local freq="" apu_uw="" apu_hwmon="" dgpu_uw="" dgpu_state="" sys_w="" h b f v

    # Xung nhịp hiện tại: trung bình & cao nhất trên các nhân
    freq=$(awk '{s+=$1; if ($1>m) m=$1; n++} END {if (n) printf "%.2f GHz (peak %.2f GHz)", s/n/1e6, m/1e6}' \
        /sys/devices/system/cpu/cpu*/cpufreq/scaling_cur_freq 2>/dev/null)

    # Cảm biến GPU:
    for h in /sys/class/hwmon/hwmon*; do
        [ "$(cat "$h/name" 2>/dev/null)" = "amdgpu" ] || continue
        if [ "$(cat "$h/device/boot_vga" 2>/dev/null)" = "1" ]; then
            apu_hwmon="$h"
        elif [ "$(cat "$h/device/power/runtime_status" 2>/dev/null)" = "active" ]; then
            dgpu_state="active"
        else
            dgpu_uw=0
            dgpu_state="sleep"
        fi
    done

    # Đọc công suất APU nhanh (đọc 1 lần, không sleep để tránh làm trễ Waybar)
    if [ -n "$apu_hwmon" ]; then
        read -r v < "$apu_hwmon/power1_input" 2>/dev/null && apu_uw="$v"
    fi

    # Công suất toàn máy khi chạy pin
    for b in /sys/class/power_supply/BAT*; do
        [ "$(cat "$b/status" 2>/dev/null)" = "Discharging" ] || break
        if [ -r "$b/power_now" ]; then
            sys_w=$(awk '{printf "%.1f W", $1/1e6}' "$b/power_now")
        else
            sys_w=$(awk -v i="$(cat "$b/current_now")" -v v="$(cat "$b/voltage_now")" 'BEGIN {printf "%.1f W", i*v/1e12}')
        fi
        break
    done

    # CLI chỉ đọc EC, phân biệt Unknown với quạt dừng thật (0 RPM).
    local fan_info
    fan_info=$(ofc_request '{"action":"status"}' | \
        python3 -c 'import json,sys
try:
 d=json.load(sys.stdin)
 allowed={"auto","silent","basic","advanced","cooler_booster","unknown"}
 mode=d.get("profile","unknown")
 if mode not in allowed: raise ValueError("invalid profile")
 parts=[mode.title()]
 for key,label in [("cpu_rpm","CPU"),("gpu_rpm","GPU")]:
  if key in d and isinstance(d[key],int) and d[key]>=0: parts.append(f"{label} {d[key]} RPM")
 print(" / ".join(parts))
except (ValueError,TypeError):
 print("Unknown (EC unavailable)")')
    printf '\\n\\n󰓅 Frequency: %s' "${freq:-N/A}"
    printf '\\n󰈐 Fan: %s' "${fan_info:-Unknown (EC unavailable)}"
    printf '\\n󰻠 APU: %s' "$(awk -v a="$apu_uw" 'BEGIN {if (a == "") print "N/A"; else printf "%.1f W", a/1e6}')"
    case "$dgpu_state" in
        active) printf '\\n󰢮 dGPU: Active' ;;
        sleep)  printf '\\n󰢮 dGPU: Suspended (0 W)' ;;
    esac
    [ -n "$sys_w" ] && printf '\\n󰚥 Battery: %s' "$sys_w"
}

apply_hardware_limits() {
    local target="$1"
    local expected_max
    local expected_boost
    local expected_epp
    local expected_pctl

    case "$target" in
        "power-saver")
            expected_max="$POWER_SAVER_MAX_FREQ"
            expected_boost=0
            expected_epp="power"
            expected_pctl="power-saver"
            ;;
        "balanced")
            expected_max="$BALANCED_MAX_FREQ"
            expected_boost=1
            expected_epp="balance_performance"
            expected_pctl="balanced"
            ;;
        "performance")
            expected_max="$HW_MAX_FREQ"
            expected_boost=1
            expected_epp="balance_performance"
            expected_pctl="balanced"
            ;;
        *)
            expected_max="$BALANCED_MAX_FREQ"
            expected_boost=1
            expected_epp="balance_performance"
            expected_pctl="balanced"
            ;;
    esac

    local failed=0 f actual policies=0
    if ! pctl_request get >/dev/null 2>&1; then
        failed=1
    elif [ "$(pctl_request get 2>/dev/null)" != "$expected_pctl" ]; then
        pctl_request set "$expected_pctl" >/dev/null 2>&1 || failed=1
    fi

    # Bật boost trước khi nâng trần xung. Kiểm tra từng policy, không chỉ CPU0.
    if [ -r "$BOOST_FILE" ]; then
        read -r actual < "$BOOST_FILE"
        if [ "$actual" != "$expected_boost" ]; then
            { printf '%s\n' "$expected_boost" > "$BOOST_FILE"; } 2>/dev/null || failed=1
        fi
    fi
    for f in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -d "$f" ] || continue
        policies=$((policies + 1))
        if [ -r "$f/energy_performance_preference" ]; then
            read -r actual < "$f/energy_performance_preference"
            if [ "$actual" != "$expected_epp" ]; then
                { printf '%s\n' "$expected_epp" > "$f/energy_performance_preference"; } 2>/dev/null || failed=1
            fi
        fi
        read -r actual < "$f/scaling_max_freq"
        if [ "$actual" != "$expected_max" ]; then
            { printf '%s\n' "$expected_max" > "$f/scaling_max_freq"; } 2>/dev/null || failed=1
        fi
        read -r actual < "$f/scaling_max_freq"
        [ "$actual" = "$expected_max" ] || failed=1
        if [ -r "$f/energy_performance_preference" ]; then
            read -r actual < "$f/energy_performance_preference"
            [ "$actual" = "$expected_epp" ] || failed=1
        fi
    done
    [ "$policies" -gt 0 ] || failed=1
    if [ -r "$BOOST_FILE" ]; then
        read -r actual < "$BOOST_FILE"
        [ "$actual" = "$expected_boost" ] || failed=1
    fi
    return "$failed"
}

# Snapshot CPU state before changes. Restore exact values, not merely the saved mode.
snapshot_cpu() {
    local f value
    snapshot_paths=() snapshot_values=()
    snapshot_pctl=$(pctl_request get 2>/dev/null) || return 1
    for f in "$BOOST_FILE" /sys/devices/system/cpu/cpufreq/policy*/scaling_max_freq \
        /sys/devices/system/cpu/cpufreq/policy*/energy_performance_preference; do
        [ -r "$f" ] || continue
        read -r value < "$f" || return 1
        snapshot_paths+=("$f") snapshot_values+=("$value")
    done
}

restore_cpu() {
    local i actual failed=0
    pctl_request set "$snapshot_pctl" >/dev/null 2>&1 || failed=1
    # Enable boost while restoring caps, then restore the original boost value last.
    if [ -r "$BOOST_FILE" ]; then
        { printf '1\n' > "$BOOST_FILE"; } 2>/dev/null || failed=1
    fi
    for ((i=${#snapshot_paths[@]}-1; i>=0; i--)); do
        { printf '%s\n' "${snapshot_values[i]}" > "${snapshot_paths[i]}"; } 2>/dev/null || failed=1
        read -r actual < "${snapshot_paths[i]}"
        [ "$actual" = "${snapshot_values[i]}" ] || failed=1
    done
    return "$failed"
}

set_profile() {
    local target="$1" quiet="${2:-}" fan=silent failed=0 previous_fan=unknown message
    local snapshot_pctl snapshot_paths snapshot_values
    local lock_dir="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    exec 9>"$lock_dir/hypr-power-profile.lock" || return 1
    flock -w 10 9 || return 1
    # Compute cycling under the same lock as writes so fast scrolls cannot race.
    case "$target" in
        next)
            case "$(get_current)" in
                performance) target=balanced ;; balanced) target=power-saver ;; *) target=performance ;;
            esac ;;
        prev)
            case "$(get_current)" in
                performance) target=power-saver ;; balanced) target=performance ;; *) target=balanced ;;
            esac ;;
        restore) target=$(get_current) ;;
    esac
    case "$target" in balanced|power-saver) ;; performance) fan=auto ;; *) flock -u 9; return 2 ;; esac
    previous_fan=$(ofc_request '{"action":"get-profile"}') || previous_fan=unknown
    case "$previous_fan" in auto|silent|basic|advanced|cooler_booster) ;; *)
        notify-send "Power Profile" "Không đọc được EC; giữ nguyên CPU và quạt."
        flock -u 9; return 1 ;;
    esac
    if ! snapshot_cpu; then
        notify-send "Power Profile" "Không đọc được profile nguồn; giữ nguyên CPU và quạt."
        flock -u 9; return 1
    fi
    apply_hardware_limits "$target" || failed=1
    if [ "$failed" -eq 0 ]; then
        set_fan_profile "$fan" || failed=1
    fi
    if [ "$failed" -eq 0 ]; then
        mkdir -p "$(dirname "$STATE_FILE")"
        local temporary
        temporary=$(mktemp "${STATE_FILE}.XXXXXX") || failed=1
        if [ "$failed" -eq 0 ]; then
            { printf '%s\n' "$target" > "$temporary" && mv -f "$temporary" "$STATE_FILE"; } || failed=1
            rm -f "$temporary"
        fi
    fi
    if [ "$failed" -eq 0 ]; then
        [ "$quiet" = quiet ] || notify-send -t 2000 -h string:x-canonical-private-synchronous:power \
            "Power Profile" "$target — fan $fan (EC verified)"
    else
        message="Áp dụng thất bại; đã yêu cầu khôi phục trạng thái trước."
        restore_cpu || message="Áp dụng thất bại; khôi phục CPU chưa đầy đủ."
        set_fan_profile "$previous_fan" || message="$message Khôi phục quạt thất bại."
        notify-send -u normal -t 6000 "Power Profile" "$message"
    fi
    # Waybar runs this script again after clicks and also polls every 10 seconds.
    flock -u 9
    return "$failed"
}

case "$1" in
    --status)
        current=$(get_current)
        # Đảm bảo phần cứng luôn đúng giới hạn (tự phục hồi sau reboot / suspend)
        cpu_status="OK"
        exec 9>"${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/hypr-power-profile.lock" || exit 1
        if flock -n 9; then
            if snapshot_cpu; then
                if ! apply_hardware_limits "$current"; then
                    cpu_status="apply failed; restored"
                    restore_cpu || cpu_status="apply and rollback failed"
                fi
            else
                cpu_status="power daemon unavailable"
            fi
            flock -u 9
        else
            cpu_status="switching"
        fi

        case "$current" in
            performance)
                icon="󱐋"
                desc="Performance"
                freq_info="\n⚡ Frequency: Max 4.4 GHz"
                ;;
            power-saver)
                icon="󱊢"
                desc="Power Saver"
                freq_info="\n⚡ Frequency: Cap 2.4 GHz"
                ;;
            *)
                icon="󰾆"
                desc="Balanced"
                current="balanced"
                freq_info="\n⚡ Frequency: Cap ${BALANCED_FREQ_GHZ} GHz"
                ;;
        esac

        # In JSON cho Waybar (tooltip là Pango markup: không dùng ký tự & < > trần)
        printf '{"text":"%s","alt":"%s","class":"%s","tooltip":"Profile: %s%s%s\\nCPU apply: %s"}\n' \
            "$icon" "$current" "$current" "$desc" "$freq_info" "$(get_live_info)" "$cpu_status"
        ;;

    --apply)
        set_profile "${2:-$(get_current)}"
        ;;

    --restore)
        set_profile restore quiet
        ;;

    --next)
        set_profile next
        ;;

    --prev)
        set_profile prev
        ;;

    --menu|*)
        current=$(get_current)
        choice=$(printf "󱐋  Performance   (Max 4.4 GHz, Fan Auto)\n󰾆  Balanced      (Max ${BALANCED_FREQ_GHZ} GHz, Fan Silent)\n󱊢  Power Saver   (Max 2.4 GHz, Fan Silent)" | \
            "$HOME/.config/hypr/apps/bin/fuzzel" -d -w 38 -l 3 -p "󱐋 Power Mode ($current) ❯ ")

        case "$choice" in
            *"Performance"*)
                set_profile "performance"
                ;;
            *"Balanced"*)
                set_profile "balanced"
                ;;
            *"Power Saver"*)
                set_profile "power-saver"
                ;;
        esac
        ;;
esac
