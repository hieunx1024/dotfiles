# Ubuntu system performance config

System-level tuning (independent of Sway/Hyprland). Files under `system/etc/`
mirror their real paths under `/etc/`.

| File | Purpose |
|---|---|
| `etc/sysctl.d/99-ram-optimization.conf` | VM/writeback tuning, inotify, sysrq |
| `etc/sysctl.d/99-zram-desktop.conf` | `swappiness=100`, `page-cluster=0` for zram |
| `etc/sysctl.d/99-bbr.conf` | TCP BBR + fq |
| `etc/systemd/zram-generator.conf.d/90-zram-desktop.conf` | zram0: 8 GiB, zstd, priority 100 |
| `etc/default/earlyoom` | earlyoom thresholds, avoid/prefer lists |
| `etc/systemd/sleep.conf.d/99-no-hibernation.conf` | Disable hibernate |
| `etc/initramfs-tools/conf.d/resume` | `RESUME=none` |

Not stored as files:
- `/etc/default/grub`: `GRUB_CMDLINE_LINUX_DEFAULT="quiet splash amdgpu.ppfeaturemask=0xfff73fff"` (GFXOFF disabled).
- `systemd-oomd` masked (earlyoom is used instead); `power-profiles-daemon`, `thermald`, `fstrim.timer` enabled.
- Swap file `/swap-desktop.img` 4G, `pri=10` in `/etc/fstab`.

## Install

```bash
cd ~/.dotfiles-ubuntu/system
for f in $(find etc -type f); do sudo install -Dm644 "$f" "/$f"; done
sudo sysctl --system
sudo update-initramfs -u   # for the resume change
sudo systemctl restart earlyoom
```

zram changes apply after reboot.
