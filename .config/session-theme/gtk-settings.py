"""Sync decoration and cursor settings for GTK 3 and GTK 4."""

import os
import pathlib
import re
import sys

button_layout = sys.argv[1]
cursor_theme = sys.argv[2]
cursor_size = sys.argv[3]

config = pathlib.Path(os.environ.get('XDG_CONFIG_HOME') or pathlib.Path.home() / '.config')
updates = {
    'gtk-decoration-layout': button_layout,
    'gtk-cursor-theme-name': cursor_theme,
    'gtk-cursor-theme-size': cursor_size,
}

for version in ('gtk-3.0', 'gtk-4.0'):
    path = config / version / 'settings.ini'
    path.parent.mkdir(parents=True, exist_ok=True)
    text = path.read_text() if path.exists() else '[Settings]\n'
    for k, v in updates.items():
        if not v:
            continue
        text = re.sub(r'^\s*' + re.escape(k) + r'\s*=.*\n?', '', text, flags=re.M)
        line = f'{k}={v}\n'
        text, count = re.subn(r'^(\[Settings\][^\S\n]*\n)', lambda m, l=line: m[0] + l, text, count=1, flags=re.M)
        if not count:
            text += f'\n[Settings]\n{line}'
    path.write_text(text)
