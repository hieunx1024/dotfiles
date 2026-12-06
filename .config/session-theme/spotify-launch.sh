#!/bin/sh
# Keep compositor-specific scratchpad behavior out of GNOME.
case ":${XDG_CURRENT_DESKTOP:-}:" in
    *:GNOME:*)
        # A separate user service survives the launching terminal/ChatGPT cgroup.
        # GNOME's desktop identity takes priority over stale compositor variables.
        exec systemd-run --user --collect --quiet -- \
            /usr/bin/spotify --ozone-platform=x11 "$@"
        ;;
esac
exec "$HOME/.config/hypr/scripts/spotify.sh" --show "$@"
