#!/bin/bash
# Điểm khởi động phiên Sway (GDM gọi qua /usr/local/share/wayland-sessions/sway.desktop).
# GDM chạy phiên Wayland mà KHÔNG source ~/.profile, nên biến môi trường cho
# phiên sway phải đặt tại đây. Phiên GNOME/Hyprland không chạy script này.

# --- Bộ gõ fcitx5 ---
# Chỉ đặt XMODIFIERS cho app X11 chạy dưới Xwayland.
# Cố ý KHÔNG đặt GTK_IM_MODULE / QT_IM_MODULE: để trống thì GTK3/4 và Qt5/6
# đi thẳng qua zwp_text_input_v3 của sway (fcitx5 addon waylandim), mượt hơn
# và không bị treo khi fcitx5 chưa kịp khởi động.
export XMODIFIERS=@im=fcitx
# Dọn biến ibus nếu môi trường cha lỡ mang sang, tránh xung đột.
unset GTK_IM_MODULE QT_IM_MODULE IBUS_ENABLE_SYNC_MODE

# --- Wayland native cho Chromium/Electron, Qt, SDL, Clutter, Firefox, Java ---
export ELECTRON_OZONE_PLATFORM_HINT=auto
export QT_QPA_PLATFORM="wayland;xcb"
export SDL_VIDEODRIVER="wayland,x11"
export CLUTTER_BACKEND="wayland"
export MOZ_ENABLE_WAYLAND=1
export _JAVA_AWT_WM_NONREPARENTING=1

# --- Mesa & Vulkan RADV (chỉ export khi máy dùng GPU AMD) ---
for drv in /sys/class/drm/card[0-9]*/device/driver; do
    if [ "$(basename "$(readlink -f "$drv" 2>/dev/null)" 2>/dev/null)" = "amdgpu" ]; then
        export AMD_VULKAN_ICD=RADV
        export RADV_PERFTEST=aco
        break
    fi
done
export NO_AT_BRIDGE=1
export LIBSEAT_BACKEND=logind

# --- Con trỏ chuột Banana cho Wayland và Xwayland ---
export XCURSOR_THEME=Banana
export XCURSOR_SIZE=24
export PATH="$HOME/.local/bin:$PATH"

# --- Chọn GPU chính cho wlroots ---
# Mặc định wlroots dùng GPU boot_vga (iGPU) làm GPU chính để ghép hình. Màn ngoài HDMI
# lại cắm vào dGPU, nên mỗi khung hình game (vẽ trên dGPU) phải đi
# dGPU -> iGPU (ghép) -> dGPU (xuất HDMI) => khựng/trễ. Khi lúc đăng nhập có màn
# hình cắm vào dGPU thì đưa dGPU lên đầu WLR_DRM_DEVICES (thiết bị đầu = GPU chính).
# Số cardN có thể đổi giữa các lần boot -> dò lúc chạy theo boot_vga.
# Đặt sẵn WLR_DRM_DEVICES từ ngoài thì giữ nguyên (dùng để ép tay khi cần).
pick_primary_gpu() {
    local card name igpu="" dgpu="" status
    [ -n "${WLR_DRM_DEVICES:-}" ] && return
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
            export WLR_DRM_DEVICES="$dgpu:$igpu"
            logger -t sway-session "Màn hình trên dGPU (${status%/status}) -> GPU chính: $dgpu"
            return
        fi
    done
    logger -t sway-session "Không có màn hình trên dGPU -> giữ iGPU ($igpu) làm GPU chính"
}
pick_primary_gpu

exec sway "$@"
