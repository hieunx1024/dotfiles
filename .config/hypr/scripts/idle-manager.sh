#!/bin/bash
# Quản lý tự động khóa màn hình và tắt màn hình theo nguồn điện (Pin / Sạc) cho Hyprland
# (port từ sway/scripts/idle-manager.sh):
# - Dùng Pin: 10 phút (600s) khóa màn hình, 10s sau tắt màn hình
# - Cắm Sạc: 20 phút (1200s) khóa màn hình, 10s sau tắt màn hình

RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
PID_FILE="$RUNTIME_DIR/hypr-idle-manager.pid"
if [ -f "$PID_FILE" ]; then
    OLD_PID=$(cat "$PID_FILE" 2>/dev/null)
    if [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null; then
        kill "$OLD_PID" 2>/dev/null
        sleep 0.1
    fi
fi
echo "$$" > "$PID_FILE"

hypr_pid() {
    local p=$$
    while [ "${p:-1}" -gt 1 ] 2>/dev/null; do
        [ "$(cat "/proc/$p/comm" 2>/dev/null)" = Hyprland ] && { echo "$p"; return; }
        p=$(awk '/^PPid:/{print $2}' "/proc/$p/status" 2>/dev/null)
    done
    [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && \
        head -1 "$RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/hyprland.lock" 2>/dev/null
}
HYPR_PID=$(hypr_pid)
hypr_alive() { [ -z "$HYPR_PID" ] || [ "$(cat "/proc/$HYPR_PID/comm" 2>/dev/null)" = Hyprland ]; }

CURRENT_STATE=""
CURRENT_PID=""
UDEV_PID=""

pkill -x hypridle 2>/dev/null

is_ac() {
    for f in /sys/class/power_supply/*/online; do
        if [ -f "$f" ] && [ "$(cat "$f" 2>/dev/null)" = "1" ]; then
            return 0
        fi
    done
    for f in /sys/class/power_supply/*/status; do
        if [ -f "$f" ]; then
            local status
            status=$(cat "$f" 2>/dev/null)
            if [ "$status" = "Charging" ] || [ "$status" = "Full" ]; then
                return 0
            fi
        fi
    done
    return 1
}

write_cfg() {
    local lock_sec="$1" dpms_sec="$2" out="$3"
    cat > "$out" <<EOF
general {
    lock_cmd = pidof hyprlock || hyprlock
    before_sleep_cmd = loginctl lock-session
    after_sleep_cmd = hyprctl dispatch dpms on; ~/.config/hypr/scripts/power-profile.sh --restore
}

listener {
    timeout = $lock_sec
    on-timeout = loginctl lock-session
}

listener {
    timeout = $dpms_sec
    on-timeout = hyprctl dispatch dpms off
    on-resume = hyprctl dispatch dpms on
}
EOF
}

cleanup() {
    [ -n "$CURRENT_PID" ] && kill "$CURRENT_PID" 2>/dev/null
    [ -n "$UDEV_PID" ] && kill "$UDEV_PID" 2>/dev/null
    rm -f "$PID_FILE" "$RUNTIME_DIR/hypr-idle-AC.conf" "$RUNTIME_DIR/hypr-idle-BAT.conf"
    exit 0
}

trap cleanup SIGTERM SIGINT SIGHUP EXIT

update_idle() {
    local target_state="BAT"
    if is_ac; then
        target_state="AC"
    fi

    if [ "$CURRENT_STATE" = "$target_state" ] && [ -n "$CURRENT_PID" ] && kill -0 "$CURRENT_PID" 2>/dev/null; then
        return 0
    fi

    CURRENT_STATE="$target_state"
    if [ -n "$CURRENT_PID" ]; then
        kill "$CURRENT_PID" 2>/dev/null
        wait "$CURRENT_PID" 2>/dev/null
    fi

    local cfg="$RUNTIME_DIR/hypr-idle-${target_state}.conf"
    if [ "$target_state" = "AC" ]; then
        write_cfg 1200 1210 "$cfg"
    else
        write_cfg 600 610 "$cfg"
    fi

    hypridle -c "$cfg" >/dev/null 2>&1 &
    CURRENT_PID=$!
}

update_idle

exec 3< <(exec udevadm monitor --udev --subsystem-match=power_supply 2>/dev/null)
UDEV_PID=$!
while true; do
    read -t 10 _event <&3
    rc=$?
    hypr_alive || exit 0
    update_idle
    if [ "$rc" -gt 0 ] && [ "$rc" -le 128 ]; then sleep 10; fi
done
