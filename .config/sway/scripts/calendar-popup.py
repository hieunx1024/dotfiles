#!/usr/bin/env python3
import sys
import os
import signal
import gi
import datetime
import json
import subprocess
import re

gi.require_version('Gtk', '3.0')
gi.require_version('Gdk', '3.0')
from gi.repository import Gtk, Gdk, GLib

RUNTIME_DIR = os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
PID_FILE = os.path.join(RUNTIME_DIR, "floating_calendar.pid")

# Toggle logic: if already running, terminate old instance and exit
if os.path.exists(PID_FILE):
    try:
        with open(PID_FILE, "r") as f:
            old_pid = int(f.read().strip())
        os.remove(PID_FILE)
        os.kill(old_pid, signal.SIGTERM)
        sys.exit(0)
    except (ProcessLookupError, ValueError, PermissionError):
        pass

try:
    with open(PID_FILE, "w") as f:
        f.write(str(os.getpid()))
except Exception:
    pass

def cleanup():
    if os.path.exists(PID_FILE):
        try:
            os.remove(PID_FILE)
        except OSError:
            pass

GLib.set_prgname("floating_calendar")

css_style = b"""
window {
    background-color: transparent;
}

.calendar-card {
    background-color: #1c1c1c;
    border: 1px solid #3c3836;
    border-radius: 12px;
    padding: 14px 16px;
    box-shadow: 0 8px 24px rgba(0, 0, 0, 0.6);
}

.calendar-header-title {
    color: #e5b567;
    font-family: 'JetBrainsMono Nerd Font Propo', sans-serif;
    font-size: 13px;
    font-weight: 700;
    margin-bottom: 8px;
}

.calendar-close-btn {
    background: transparent;
    border: none;
    color: #9c9a92;
    font-size: 11px;
    padding: 0;
    min-width: 20px;
    min-height: 20px;
    border-radius: 4px;
    margin-bottom: 8px;
}

.calendar-close-btn:hover {
    background: rgba(255, 255, 255, 0.1);
    color: #dd5353;
}

calendar {
    background-color: transparent;
    color: #dedcd1;
    font-family: 'JetBrainsMono Nerd Font Propo', sans-serif;
    font-size: 12.5px;
    border: none;
}

calendar.header {
    color: #dedcd1;
    font-weight: bold;
}

calendar.button {
    color: #9c9a92;
}

calendar.button:hover {
    color: #e5b567;
}

calendar:selected {
    background-color: #e5b567;
    color: #181818;
    border-radius: 6px;
    font-weight: bold;
}

calendar.highlight {
    color: #e5b567;
}

calendar:indeterminate {
    color: #555555;
}
"""

provider = Gtk.CssProvider()
provider.load_from_data(css_style)
Gtk.StyleContext.add_provider_for_screen(
    Gdk.Screen.get_default(),
    provider,
    Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
)

win = Gtk.Window(type=Gtk.WindowType.TOPLEVEL)
win.set_title("Calendar")
win.set_decorated(False)
win.set_app_paintable(True)
win.set_resizable(False)

main_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
main_box.get_style_context().add_class("calendar-card")

# Date header with close button
header_box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)

now = datetime.datetime.now()
header_label = Gtk.Label()
header_label.set_markup(f"<span color='#e5b567'><b>  {now.strftime('%A, %d %B %Y')}</b></span>")
header_label.set_xalign(0)
header_label.set_hexpand(True)
header_label.get_style_context().add_class("calendar-header-title")
header_box.pack_start(header_label, True, True, 0)

close_btn = Gtk.Button(label="✕")
close_btn.get_style_context().add_class("calendar-close-btn")
close_btn.connect("clicked", lambda b: Gtk.main_quit())
header_box.pack_end(close_btn, False, False, 0)

main_box.pack_start(header_box, False, False, 0)

# GTK Calendar
cal = Gtk.Calendar()
main_box.pack_start(cal, True, True, 0)

win.add(main_box)

# Close on Escape or Q
def on_key(w, event):
    if event.keyval in (Gdk.KEY_Escape, Gdk.KEY_q, Gdk.KEY_Q):
        Gtk.main_quit()
        return True
    return False

win.connect("key-press-event", on_key)
win.connect("destroy", lambda w: cleanup())

def position_window():
    try:
        res = subprocess.check_output(['swaymsg', '-t', 'get_outputs'], timeout=1)
        outputs = json.loads(res)
        focused_out = next((o for o in outputs if o.get('focused')), outputs[0])
        rect = focused_out['rect']
        out_x, out_y, out_w, out_h = rect['x'], rect['y'], rect['width'], rect['height']

        win_w, win_h = win.get_size()
        if win_w < 50 or win_h < 50:
            win_w, win_h = 245, 220

        waybar_pos = "bottom"
        waybar_h = 28
        cfg_path = os.path.expanduser("~/.config/waybar/config.jsonc")
        if os.path.exists(cfg_path):
            try:
                with open(cfg_path) as f:
                    content = f.read()
                    if '"position": "top"' in content:
                        waybar_pos = "top"
                    m = re.search(r'"height":\s*(\d+)', content)
                    if m:
                        waybar_h = int(m.group(1))
            except Exception:
                pass

        clock_center_x = out_x + (out_w // 2) - 15
        target_x = clock_center_x - (win_w // 2)

        if waybar_pos == "top":
            target_y = out_y + waybar_h + 6
        else:
            target_y = out_y + out_h - waybar_h - 6 - win_h

        subprocess.run(
            ['swaymsg', f'[app_id="floating_calendar"] move absolute position {target_x} {target_y}'],
            capture_output=True,
            timeout=1
        )
    except Exception:
        pass
    return False

win.show_all()
GLib.timeout_add(30, position_window)
GLib.timeout_add(80, position_window)

try:
    Gtk.main()
finally:
    cleanup()
