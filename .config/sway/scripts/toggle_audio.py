#!/usr/bin/env python3
"""Chuyển đổi Loa laptop / Tai nghe dây / Tai nghe Bluetooth (Super+Shift+A).
Dùng pw-dump + wpctl (PipeWire thuần) thay cho pactl."""

import json
import subprocess
import sys

CARD_NAME = "alsa_card.pci-0000_07_00.6"
PROFILE_HP = "HiFi (Headphones, Mic1, Mic2)"
PROFILE_SPK = "HiFi (Mic1, Mic2, Speaker)"


def notify(title, body, icon):
    subprocess.run(["notify-send", title, body, "-i", icon], check=False)


def wpctl(*args):
    subprocess.run(["wpctl", *args], check=False)


def main():
    try:
        res = subprocess.run(["pw-dump"], capture_output=True, text=True, check=True)
        dump = json.loads(res.stdout)
    except Exception as e:
        notify("Audio", f"Error querying PipeWire: {e}", "dialog-error")
        return

    card_id = None
    hp_index = None
    hp_available = "no"
    spk_index = None
    current_profile = ""
    default_sink_name = ""
    bt_sink_id = None

    for obj in dump:
        info = obj.get("info") or {}
        props = info.get("props") or {}
        params = info.get("params") or {}
        enum_profiles = params.get("EnumProfile", [])
        has_hp_or_spk = any(p.get("name") in (PROFILE_HP, PROFILE_SPK) for p in enum_profiles)

        dev_name = str(props.get("device.name", ""))
        if (dev_name == CARD_NAME) or (card_id is None and dev_name.startswith("alsa_card.") and has_hp_or_spk):
            card_id = obj["id"]
            for p in enum_profiles:
                if p.get("name") == PROFILE_HP:
                    hp_index = p.get("index")
                    hp_available = p.get("available")
                elif p.get("name") == PROFILE_SPK:
                    spk_index = p.get("index")
            profile_list = params.get("Profile") or [{}]
            current_profile = profile_list[0].get("name", "")

        if props.get("media.class") == "Audio/Sink" and str(props.get("node.name", "")).startswith("bluez_output"):
            bt_sink_id = obj["id"]

        if obj.get("type") == "PipeWire:Interface:Metadata" and (obj.get("props") or {}).get("metadata.name") == "default":
            for m in obj.get("metadata", []):
                if m.get("key") == "default.audio.sink":
                    default_sink_name = (m.get("value") or {}).get("name", "")

    if card_id is None:
        notify("Audio", "No sound card found", "dialog-error")
        return

    hp_plugged = hp_available == "yes"
    bt_available = bt_sink_id is not None

    if not hp_plugged and not bt_available:
        if spk_index is not None:
            wpctl("set-profile", str(card_id), str(spk_index))
        notify("Audio", "Laptop Speakers (No headphones)", "audio-speakers")
        return

    is_speaker = current_profile == PROFILE_SPK and "bluez" not in default_sink_name

    if is_speaker:
        if bt_available:
            wpctl("set-default", str(bt_sink_id))
            notify("Audio", "Bluetooth Headphones", "audio-headphones")
        elif hp_index is not None:
            wpctl("set-profile", str(card_id), str(hp_index))
            notify("Audio", "Wired Headphones", "audio-headphones")
    else:
        if spk_index is not None:
            wpctl("set-profile", str(card_id), str(spk_index))
        notify("Audio", "Laptop Speakers", "audio-speakers")


if __name__ == "__main__":
    main()
