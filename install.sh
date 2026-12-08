#!/usr/bin/env bash
# install.sh - Áp dụng cấu hình hiệu năng hệ thống Ubuntu (độc lập với Sway/Hyprland).
# Chạy lại bao nhiêu lần cũng được: chỉ thay đổi những gì còn khác.
#
#   ./install.sh            cài đặt (sẽ hỏi mật khẩu sudo)
#   ./install.sh --dry-run  chỉ in ra những gì sẽ làm, không thay đổi gì
#   ./install.sh --no-grub  bỏ qua tham số kernel amdgpu trong GRUB
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/system/etc"
BACKUP="/var/backups/dotfiles-ubuntu/$(date +%Y%m%d-%H%M%S)"

PACKAGES=(earlyoom systemd-zram-generator power-profiles-daemon)
# kdump giữ RAM cho crash dump và dựng thêm initramfs mỗi lần cập nhật kernel: không cần trên máy cá nhân.
PURGE_PACKAGES=(linux-crashdump kdump-tools makedumpfile)
ENABLE_UNITS=(earlyoom.service power-profiles-daemon.service fstrim.timer)
# apport: báo lỗi crash về Ubuntu, tốn ~3s lúc khởi động.
DISABLE_UNITS=(apport.service)
# thermald chỉ hỗ trợ CPU Intel; trên AMD nó khởi động rồi tự thoát.
if grep -qm1 GenuineIntel /proc/cpuinfo; then
    PACKAGES+=(thermald); ENABLE_UNITS+=(thermald.service); INTEL=1
else
    INTEL=0
fi
GRUB_PARAM="amdgpu.ppfeaturemask=0xfff73fff"   # tắt GFXOFF: giảm micro-stutter trên GPU AMD
SWAPFILE=/swap-desktop.img
SWAPSIZE_MIB=4096

DRY=0
DO_GRUB=1
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY=1 ;;
        --no-grub) DO_GRUB=0 ;;
        -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
        *) echo "Tham số không hợp lệ: $arg" >&2; exit 2 ;;
    esac
done

B='\033[1m'; G='\033[0;32m'; Y='\033[0;33m'; N='\033[0m'
step() { echo -e "${B}==>${N} $*"; }
info() { echo -e "    $*"; }
warn() { echo -e "    ${Y}!${N} $*"; }

# Chạy lệnh với quyền root; ở chế độ --dry-run chỉ in ra.
run() {
    if (( DRY )); then
        echo -e "    ${G}+${N} $*"
    elif (( EUID == 0 )); then
        "$@"
    else
        sudo "$@"
    fi
}

. /etc/os-release
if [[ "${ID:-} ${ID_LIKE:-}" != *ubuntu* && "${ID:-} ${ID_LIKE:-}" != *debian* ]]; then
    echo "Script này dành cho Ubuntu/Debian (phát hiện: ${PRETTY_NAME:-unknown})." >&2
    exit 1
fi
(( DRY )) || (( EUID == 0 )) || sudo -v
REBOOT=0
NEED_UPDATE_GRUB=0
installed() { dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q 'install ok installed'; }

# --- 1. Gói cần thiết -------------------------------------------------------
step "Gói hệ thống"
missing=()
for p in "${PACKAGES[@]}"; do
    installed "$p" || missing+=("$p")
done
if (( ${#missing[@]} )); then
    run apt-get update
    run apt-get install -y "${missing[@]}"
else
    info "đã đủ: ${PACKAGES[*]}"
fi
# zram-tools / zram-config tạo zram riêng, xung đột với systemd-zram-generator.
for p in zram-tools zram-config; do
    if installed "$p"; then
        warn "$p đang cài và sẽ xung đột với systemd-zram-generator -> gỡ bỏ"
        run apt-get remove -y "$p"
    fi
done
purge=()
for p in "${PURGE_PACKAGES[@]}"; do installed "$p" && purge+=("$p"); done
if (( ${#purge[@]} )); then
    run apt-get purge -y "${purge[@]}"
    info "đã gỡ: ${purge[*]}"
    NEED_UPDATE_GRUB=1; REBOOT=1   # bỏ grub.d/kdump-tools.cfg -> tạo lại grub.cfg
else
    info "không có gói kdump"
fi

# --- 2. File cấu hình -------------------------------------------------------
step "File cấu hình trong /etc"
changed=()
while IFS= read -r -d '' src; do
    rel="${src#"$SRC"/}"
    dst="/etc/$rel"
    if [[ -f "$dst" ]] && cmp -s "$src" "$dst"; then
        info "giữ nguyên: $dst"
        continue
    fi
    if [[ -f "$dst" ]]; then
        run install -Dm644 "$dst" "$BACKUP/$rel"
    fi
    run install -Dm644 "$src" "$dst"
    info "cập nhật: $dst"
    changed+=("$rel")
done < <(find "$SRC" -type f -print0 | sort -z)
(( ${#changed[@]} )) && [[ -d "$BACKUP" || $DRY -eq 1 ]] && info "bản cũ lưu ở: $BACKUP"

has_change() { local c; for c in "${changed[@]}"; do [[ "$c" == $1 ]] && return 0; done; return 1; }

# --- 3. Dịch vụ -------------------------------------------------------------
step "Dịch vụ"
for u in "${ENABLE_UNITS[@]}"; do
    if systemctl is-enabled --quiet "$u" 2>/dev/null && systemctl is-active --quiet "$u" 2>/dev/null; then
        info "đang chạy: $u"
    else
        run systemctl enable --now "$u"
    fi
done
# earlyoom thay thế systemd-oomd: chạy cả hai sẽ tranh nhau kill tiến trình.
if [[ "$(systemctl is-enabled systemd-oomd.service 2>/dev/null)" != masked ]] \
    && systemctl cat systemd-oomd.service >/dev/null 2>&1; then
    run systemctl mask --now systemd-oomd.service systemd-oomd.socket
else
    info "systemd-oomd đã mask (hoặc không có)"
fi
if (( ! INTEL )) && systemctl is-enabled --quiet thermald.service 2>/dev/null; then
    run systemctl disable thermald.service
    info "tắt thermald (CPU không phải Intel)"
fi
for u in "${DISABLE_UNITS[@]}"; do
    if systemctl is-enabled --quiet "$u" 2>/dev/null; then
        run systemctl disable --now "$u"
        info "tắt $u"
    else
        info "đã tắt (hoặc không có): $u"
    fi
done

# --- 4. Áp dụng ngay những gì có thể ---------------------------------------
step "Áp dụng thay đổi"
if has_change 'sysctl.d/*'; then run sysctl -q --system; info "đã nạp sysctl"; fi
if has_change 'default/earlyoom'; then run systemctl restart earlyoom.service; fi
if has_change 'initramfs-tools/*'; then run update-initramfs -u; fi
has_change 'default/grub.d/*' && { NEED_UPDATE_GRUB=1; REBOOT=1; }
if has_change 'systemd/zram-generator.conf.d/*'; then
    run systemctl daemon-reload
    REBOOT=1
fi
has_change 'systemd/sleep.conf.d/*' && run systemctl daemon-reload
(( ${#changed[@]} )) || info "không có gì cần áp dụng"

# --- 5. Swap file dự phòng (chỉ tạo khi chưa có swap trên đĩa) --------------
step "Swap file dự phòng"
disk_swap=$(awk 'NR>1 && $1 !~ /^\/dev\/zram/ {print $1}' /proc/swaps)
fstab_swap=$(awk '$1 !~ /^#/ && $3 == "swap" {print $1}' /etc/fstab)
if [[ -n "$disk_swap$fstab_swap" ]]; then
    info "đã có: $(echo $disk_swap $fstab_swap | tr ' ' '\n' | sort -u | tr '\n' ' ')(ưu tiên thấp hơn zram)"
else
    run dd if=/dev/zero of="$SWAPFILE" bs=1M count="$SWAPSIZE_MIB" status=none
    run chmod 600 "$SWAPFILE"
    run mkswap "$SWAPFILE"
    run swapon --priority 10 "$SWAPFILE"
    if (( DRY )); then
        info "+ thêm vào /etc/fstab: $SWAPFILE none swap sw,pri=10 0 0"
    else
        run cp -a /etc/fstab "/etc/fstab.dotfiles-ubuntu.bak"
        echo "$SWAPFILE none swap sw,pri=10 0 0" | run tee -a /etc/fstab >/dev/null
        run findmnt --verify --tab-file /etc/fstab
    fi
fi

# --- 6. GRUB: tham số kernel cho GPU AMD ------------------------------------
step "GRUB"
# Bỏ GRUB_TOP_LEVEL ghim cứng một kernel cụ thể: để GRUB luôn boot kernel mới nhất.
if grep -q '^GRUB_TOP_LEVEL=' /etc/default/grub; then
    run install -Dm644 /etc/default/grub "$BACKUP/default/grub"
    run sed -i '/^GRUB_TOP_LEVEL=/d' /etc/default/grub
    info "bỏ ghim kernel (GRUB_TOP_LEVEL)"
    NEED_UPDATE_GRUB=1; REBOOT=1
fi
if (( ! DO_GRUB )); then
    info "bỏ qua (--no-grub)"
elif [[ ! -d /sys/module/amdgpu ]]; then
    info "không dùng driver amdgpu -> bỏ qua $GRUB_PARAM"
elif grep -qE "^GRUB_CMDLINE_LINUX_DEFAULT=.*${GRUB_PARAM}" /etc/default/grub; then
    info "đã có $GRUB_PARAM"
else
    run install -Dm644 /etc/default/grub "$BACKUP/default/grub"
    run sed -Ei "s/^(GRUB_CMDLINE_LINUX_DEFAULT=\"[^\"]*)\"/\1 ${GRUB_PARAM}\"/" /etc/default/grub
    NEED_UPDATE_GRUB=1; REBOOT=1
fi
(( NEED_UPDATE_GRUB )) && run update-grub

# --- 7. Kết quả -------------------------------------------------------------
step "Trạng thái"
if (( DRY )); then
    info "(dry-run: chưa thay đổi gì)"
else
    info "swappiness=$(sysctl -n vm.swappiness) page-cluster=$(sysctl -n vm.page-cluster) tcp=$(sysctl -n net.ipv4.tcp_congestion_control)"
    swapon --show | sed 's/^/    /'
fi
(( REBOOT )) && warn "Cần reboot để áp dụng zram/GRUB mới."
echo -e "${G}Xong.${N}"
