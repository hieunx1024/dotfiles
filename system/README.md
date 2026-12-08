# Ubuntu system performance config

System-level tuning, independent of Sway/Hyprland. Files under `system/etc/`
mirror their real paths under `/etc/`.

## Install on a new machine

```bash
git clone -b ubuntu https://github.com/hieunx1024/dotfiles.git ~/.dotfiles-ubuntu
~/.dotfiles-ubuntu/install.sh --dry-run   # preview
~/.dotfiles-ubuntu/install.sh             # apply (asks for sudo), then reboot
```

After `git pull`, run `./install.sh` again: it is idempotent and only touches
what differs. Replaced files are backed up to `/var/backups/dotfiles-ubuntu/<time>/`.
Use `--no-grub` to skip the kernel parameter.

## What it sets up

| Item | Purpose |
|---|---|
| `etc/sysctl.d/99-ram-optimization.conf` | `watermark_scale_factor=200`, writeback 64M/256M, inotify, sysrq, panic reboot |
| `etc/sysctl.d/99-zram-desktop.conf` | `swappiness=100`, `page-cluster=0` (only place swappiness is set) |
| `etc/sysctl.d/99-bbr.conf` | TCP BBR + fq |
| `etc/systemd/zram-generator.conf.d/90-zram-desktop.conf` | zram0: min(RAM, 8 GiB), zstd, priority 100 |
| `etc/default/earlyoom` | earlyoom thresholds, avoid list (WM, gnome-session, gdm, audio, shells, terminals), prefer list |
| `etc/systemd/sleep.conf.d/99-no-hibernation.conf` | Disable hibernate |
| `etc/initramfs-tools/conf.d/resume` | `RESUME=none` |
| `etc/default/grub.d/zz-no-crashkernel.cfg` | Strip `crashkernel=` added by kdump-tools (frees ~512M RAM) |
| Packages | `earlyoom`, `systemd-zram-generator`, `power-profiles-daemon` (+ `thermald` on Intel only); purge `kdump-tools`, `makedumpfile`, `linux-crashdump` |
| Services | enable earlyoom, power-profiles-daemon, fstrim.timer; mask systemd-oomd; disable thermald on non-Intel CPUs; disable apport |
| Swap file | creates `/swap-desktop.img` 4G `pri=10` only if no disk swap exists |
| GRUB | adds `amdgpu.ppfeaturemask=0xfff73fff` (GFXOFF off) only when the amdgpu driver is loaded; removes any `GRUB_TOP_LEVEL` kernel pin |

zram size and GRUB changes take effect after reboot.
