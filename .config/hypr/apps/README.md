# Cấu hình app RIÊNG của Hyprland

Bản sao đầy đủ cấu hình alacritty, swaync, waypaper cho Hyprland. Sửa thoải mái ở đây
(font, bố cục, màu, hình nền...): **không ảnh hưởng sway**. Hyprland không đọc/ghi
`~/.config/{alacritty,swaync,waypaper,gtk-3.0,gtk-4.0}` (thuộc sway, branch `sway`).

| App      | Cách Hyprland dùng bản riêng                                                          |
|----------|---------------------------------------------------------------------------------------|
| alacritty| `bin/alacritty` (đầu PATH của Hyprland) thêm `--config-file alacritty/alacritty.toml` |
| waypaper | `bin/waypaper` thêm `--config-file waypaper/config.ini --state-file waypaper/state.ini` |
| swaync   | swaync.service (drop-in `session-style.conf`) dùng `swaync/style.css` + `config.json` khi XDG_CURRENT_DESKTOP=Hyprland |
| GTK/icon | chỉ gsettings; `~/.config/session-theme` lưu riêng cho từng phiên                     |

Hình nền đang dùng nằm trong `waypaper/state.ini` (không commit).
