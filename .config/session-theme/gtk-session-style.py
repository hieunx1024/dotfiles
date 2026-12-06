#!/usr/bin/env python3
"""Apply GNOME GTK styling, restoring other sessions' original values on exit."""
import json
import os
from pathlib import Path
import re
import sys

session = sys.argv[1]
config = Path(os.environ.get('XDG_CONFIG_HOME') or Path.home() / '.config')
state = Path(os.environ.get('XDG_STATE_HOME') or Path.home() / '.local/state') / 'session-theme'
backup = state / 'gtk-before-gnome.json'
keys = {'gtk-theme-name': 'Adwaita-dark', 'gtk-application-prefer-dark-theme': '1'}

def read_values(text):
    return {key: (m.group(1) if (m := re.search(r'^' + re.escape(key) + r'\s*=(.*)$', text, re.M)) else None) for key in keys}

def update(text, values):
    for key, value in values.items():
        text = re.sub(r'^' + re.escape(key) + r'\s*=.*\n?', '', text, flags=re.M)
        if value is not None:
            line = f'{key}={value}\n'
            if re.search(r'^\[Settings\]\s*$', text, re.M):
                text = re.sub(r'^(\[Settings\][^\S\n]*\n)', lambda m: m[0] + line, text, count=1, flags=re.M)
            else:
                text += '\n[Settings]\n' + line
    return text

if session != 'gnome' and not backup.exists():
    sys.exit(0)
saved = json.loads(backup.read_text()) if backup.exists() else {}
texts = {}
for version in ('gtk-3.0', 'gtk-4.0'):
    path = config / version / 'settings.ini'
    texts[version] = path.read_text() if path.exists() else '[Settings]\n'
    if session == 'gnome' and version not in saved:
        saved[version] = read_values(texts[version])
if session == 'gnome':
    state.mkdir(parents=True, exist_ok=True)
    backup.write_text(json.dumps(saved, indent=2) + '\n')
for version, text in texts.items():
    path = config / version / 'settings.ini'
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(update(text, keys if session == 'gnome' else saved[version]))
if session != 'gnome':
    backup.unlink()
