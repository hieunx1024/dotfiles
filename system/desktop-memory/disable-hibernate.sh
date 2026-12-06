#!/usr/bin/env bash
set -euo pipefail

if (( EUID != 0 )); then
    echo 'Run this script with sudo.' >&2
    exit 1
fi

old_swap=/swap.img
new_swap=/swap-desktop.img
swap_bytes=$((4 * 1024 * 1024 * 1024))

if ! awk '$1 == "/dev/zram0" && $5 >= 100 { found=1 } END { exit !found }' /proc/swaps; then
    echo 'Expected active zram0 with priority 100 or higher.' >&2
    exit 1
fi

if ! awk '$1 == "/swap.img" || $1 == "/swap-desktop.img" { count++ } END { exit count != 1 }' /etc/fstab; then
    echo 'Expected exactly one desktop swap entry in /etc/fstab.' >&2
    exit 1
fi

backup=$(mktemp -d /root/desktop-memory-before.XXXXXX)
for file in /etc/fstab /etc/default/grub /etc/initramfs-tools/conf.d/resume \
    /etc/systemd/sleep.conf.d/99-no-hibernation.conf /etc/sysctl.d/99-zram-desktop.conf; do
    if [[ -e "$file" ]]; then
        cp -a --parents "$file" "$backup"
    fi
done
printf 'Configuration backup: %s\n' "$backup"

install -d /etc/systemd/sleep.conf.d
cat > /etc/systemd/sleep.conf.d/99-no-hibernation.conf <<'CONFIG'
[Sleep]
AllowHibernation=no
AllowHybridSleep=no
AllowSuspendThenHibernate=no
CONFIG

printf 'RESUME=none\n' > /etc/initramfs-tools/conf.d/resume
sed -Ei '/^GRUB_CMDLINE_LINUX(_DEFAULT)?=/ s/ (resume|resume_offset)=[^"[:space:]]+//g' /etc/default/grub
update-initramfs -u -k all
update-grub

if [[ ! -e "$new_swap" ]]; then
    temporary_swap=$(mktemp /swap-desktop.img.XXXXXX)
    trap 'rm -f -- "$temporary_swap"' EXIT
    dd if=/dev/zero of="$temporary_swap" bs=1M count=4096 status=progress
    mkswap "$temporary_swap"
    mv -T -- "$temporary_swap" "$new_swap"
    trap - EXIT
fi

if [[ $(stat -c '%u:%a:%s' -- "$new_swap") != "0:600:$swap_bytes" || $(blkid -p -s TYPE -o value "$new_swap") != swap ]]; then
    echo "Unexpected metadata for $new_swap." >&2
    exit 1
fi

if ! awk -v path="$new_swap" '$1 == path { found=1 } END { exit !found }' /proc/swaps; then
    swapon --priority 10 "$new_swap"
fi

sed -Ei 's#^/swap(\.img|-desktop\.img)[[:blank:]]+none[[:blank:]]+swap[[:blank:]].*$#/swap-desktop.img none swap sw,pri=10 0 0#' /etc/fstab
findmnt --verify
systemctl daemon-reload

if awk -v path="$old_swap" '$1 == path { found=1 } END { exit !found }' /proc/swaps; then
    swapoff "$old_swap"
fi
rm -f -- "$old_swap"

cat > /etc/sysctl.d/99-zram-desktop.conf <<'CONFIG'
vm.swappiness = 100
vm.page-cluster = 0
CONFIG
sysctl -p /etc/sysctl.d/99-zram-desktop.conf

swapon --show
busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager CanHibernate
busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager CanSuspend
