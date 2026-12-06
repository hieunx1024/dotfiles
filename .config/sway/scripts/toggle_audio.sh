#!/bin/bash
# Shell wrapper for toggle_audio.py to maintain backward compatibility with Sway keybindings
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 "$SCRIPT_DIR/toggle_audio.py" "$@"
