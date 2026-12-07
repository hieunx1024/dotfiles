#!/bin/bash
wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-

vol=$(wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null | grep -oP '[0-9.]+' | head -1)
if [ -n "$vol" ] && (( $(echo "$vol <= 0" | bc -l 2>/dev/null) )); then
    wpctl set-mute @DEFAULT_AUDIO_SINK@ 1
fi
