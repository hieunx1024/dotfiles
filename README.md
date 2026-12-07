# Hyprland Dotfiles

Personal configuration for Hyprland compositor on Linux (Ubuntu/Debian, Fedora, Arch).

This branch is completely self-contained. All Hyprland-specific configs and app overrides live inside `~/.config/hypr/` so they never clash with Sway or default system paths.

## Setup

```bash
git clone -b hypr https://github.com/hieunx1024/dotfiles.git ~/.dotfiles-hypr
cd ~/.dotfiles-hypr
./setup.sh
```

`setup.sh` handles:
- Package installation via `apt`, `dnf`, or `pacman`.
- Downloading and caching JetBrainsMono Nerd Font.
- Installing `waypaper` via pipx, `tiarun` from GitHub Releases, and tmux TPM.
- Symlinking `~/.config/hypr` and common tools (`nvim`, `tmux`, `fcitx5`, `.bashrc`, `.zshrc`).
- Universal polkit authentication launcher via `launch-polkit.sh`.

After setup finishes, log out and select the Hyprland session.

### Manual steps
- `.gitconfig` is intentionally ignored to preserve local git credentials.

## Directory Structure

Hyprland isolates all app configurations under its own directory:

- `~/.config/hypr/hyprland.conf`: Entry point for the ordered compositor files in `conf.d/`.
- `~/.config/hypr/waybar/`: Config and stylesheet (`config.jsonc`, `style.css`).
- `~/.config/hypr/apps/`: Dedicated configs for `alacritty`, `swaync`, `waypaper`.
- `~/.config/hypr/scripts/`: Helper daemons and utilities (audio switcher, scratchpad rescue daemon, power profiles).
- Common tools: `~/.config/nvim/`, `~/.config/tmux/`, `~/.config/fcitx5/`.

## Dotfiles Management

Manage changes using the `dotfiles-hypr` alias:

```bash
dotfiles-hypr status
dotfiles-hypr add -A
dotfiles-hypr commit -m "commit message"
dotfiles-hypr push origin hypr
```

Shortcuts cheatsheet is viewable inside Hyprland via `$mod+i` (`~/.config/hypr/shortcut.md`).
