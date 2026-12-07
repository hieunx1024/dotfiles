#!/bin/bash
# Super+Tab / Cử chỉ touchpad: overview mọi workspace qua hyprtasking.
# Hỗ trợ action: toggle (mặc định), open, close.
ACTION=${1:-toggle}

if hyprctl plugin list 2>/dev/null | grep -qi hyprtasking; then
    case "$ACTION" in
        open)  hyprctl dispatch hyprtasking:if_not_active "hyprtasking:toggle cursor" ;;
        close) hyprctl dispatch hyprtasking:if_active "hyprtasking:toggle cursor" ;;
        *)     hyprctl dispatch hyprtasking:toggle cursor ;;
    esac
elif [ "$ACTION" != "close" ]; then
    exec tiarun @w
fi
