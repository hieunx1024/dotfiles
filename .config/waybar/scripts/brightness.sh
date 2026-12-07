#!/bin/bash

BRIGHTNESS=$(brightnessctl -m | cut -d, -f4 | tr -d '%')
if ! [[ "$BRIGHTNESS" =~ ^[0-9]+$ ]]; then
    BRIGHTNESS=50
fi

jq -n -c \
  --arg text "󰃠 $BRIGHTNESS%" \
  --arg tooltip "Brightness: $BRIGHTNESS%" \
  --argjson percentage "$BRIGHTNESS" \
  '{text: $text, class: "normal", tooltip: $tooltip, percentage: $percentage}'
