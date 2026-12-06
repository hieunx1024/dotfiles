#!/bin/bash
# Điểm khởi động phiên Hyprland (GDM gọi qua
# /usr/local/share/wayland-sessions/hyprland.desktop: cùng tên nên che bản gốc trong
# /usr/share; mẫu ở ~/.config/hypr/session/).
# AQ_DRM_DEVICES phải có TRƯỚC khi aquamarine dựng backend, và việc dò màn hình cắm
# vào GPU nào phải chạy mỗi lần đăng nhập, nên đặt ở đây thay vì hyprland.conf.
# Phiên Sway/GNOME không chạy script này.

# --- Chọn GPU chính cho aquamarine ---
# Mặc định aquamarine lấy GPU boot_vga (iGPU Cezanne) làm GPU chính để render. Cổng
# HDMI lại nối vào dGPU (Navi 14), nên mỗi khung hình phải chép iGPU -> dGPU với buffer
# linear (log: "Buffer is marked as multigpu, forcing linear") => animation lệch nhịp, trễ.
# Khi lúc đăng nhập có màn hình cắm vào dGPU thì đưa dGPU lên đầu AQ_DRM_DEVICES
# (thiết bị đầu = GPU chính). Không có màn ngoài thì giữ iGPU để dGPU được ngủ, đỡ pin.
# Số cardN có thể đổi giữa các lần boot -> dò lúc chạy theo boot_vga.
# Đặt sẵn AQ_DRM_DEVICES từ ngoài thì giữ nguyên (dùng để ép tay khi cần).
pick_primary_gpu() {
    local card name igpu="" dgpu="" status
    [ -n "${AQ_DRM_DEVICES:-}" ] && return
    for card in /sys/class/drm/card[0-9]*; do
        name=${card##*/}
        [[ $name =~ ^card[0-9]+$ ]] || continue
        if [ "$(cat "$card/device/boot_vga" 2>/dev/null)" = 1 ]; then
            igpu=/dev/dri/$name
        else
            dgpu=/dev/dri/$name
        fi
    done
    [ -n "$igpu" ] && [ -n "$dgpu" ] || return
    for status in /sys/class/drm/"${dgpu##*/}"-*/status; do
        if [ "$(cat "$status" 2>/dev/null)" = connected ]; then
            export AQ_DRM_DEVICES="$dgpu:$igpu"
            logger -t hyprland-session "Màn hình trên dGPU (${status%/status}) -> GPU chính: $dgpu"
            return
        fi
    done
    logger -t hyprland-session "Không có màn hình trên dGPU -> giữ iGPU ($igpu) làm GPU chính"
}
pick_primary_gpu

exec /usr/bin/start-hyprland "$@"
