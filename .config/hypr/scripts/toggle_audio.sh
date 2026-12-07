#!/usr/bin/env python3
"""Chuyển đổi thiết bị phát âm thanh (Super+Shift+A) dùng PipeWire thuần (pw-dump + wpctl).
Tự động nhận diện cả card UCM (tách profile Loa / Tai nghe dây) lẫn card chuẩn (Analog Stereo / USB / HDMI / Bluetooth).
"""

import json
import subprocess
import time


def notify(title, body, icon):
    subprocess.run(["notify-send", "-h", "string:x-canonical-private-synchronous:audio-toggle", title, body, "-i", icon])


def wpctl(*args):
    subprocess.run(["wpctl", *args])


def get_state():
    try:
        dump = json.loads(subprocess.run(["pw-dump"], capture_output=True, text=True, timeout=2).stdout)
    except Exception:
        return None

    card_id = None
    hp_index = None
    hp_available = "no"
    spk_index = None
    current_profile = ""
    hp_profile_name = ""
    spk_profile_name = ""
    default_sink_name = ""
    sinks = []

    for obj in dump:
        info = obj.get("info") or {}
        props = info.get("props") or {}

        dev_name = str(props.get("device.name", ""))
        params = info.get("params") or {}
        enum_profiles = params.get("EnumProfile", [])

        if card_id is None and dev_name.startswith("alsa_card.") and enum_profiles:
            hp_p = next((p for p in enum_profiles if "headphone" in str(p.get("name", "")).lower()), None)
            spk_p = next((p for p in enum_profiles if "speaker" in str(p.get("name", "")).lower()), None)
            if hp_p and spk_p:
                card_id = obj.get("id")
                hp_index = hp_p.get("index")
                hp_available = hp_p.get("available", "no")
                hp_profile_name = hp_p.get("name", "")
                spk_index = spk_p.get("index")
                spk_profile_name = spk_p.get("name", "")
                profile_list = params.get("Profile") or [{}]
                current_profile = profile_list[0].get("name", "")

        if props.get("media.class") == "Audio/Sink":
            node_name = str(props.get("node.name", ""))
            if node_name in ("auto_null", "Dummy-Driver"):
                continue
            desc = str(props.get("node.description") or props.get("node.nick") or node_name)
            sinks.append({"id": obj.get("id"), "name": node_name, "desc": desc})

        if obj.get("type") == "PipeWire:Interface:Metadata" and (obj.get("props") or {}).get("metadata.name") == "default":
            for m in obj.get("metadata", []):
                if m.get("key") == "default.audio.sink":
                    default_sink_name = (m.get("value") or {}).get("name", "")

    return {
        "card_id": card_id,
        "spk_index": spk_index,
        "hp_index": hp_index,
        "hp_plugged": hp_available == "yes",
        "hp_profile_name": hp_profile_name,
        "spk_profile_name": spk_profile_name,
        "current_profile": current_profile,
        "sinks": sinks,
        "default_sink_name": default_sink_name,
    }


def main():
    s = get_state()
    if not s:
        notify("Audio Output", "Không đọc được PipeWire.", "dialog-error")
        return

    sinks = s["sinks"]
    bt_sinks = [x for x in sinks if x["name"].startswith("bluez_output")]
    spk_sink = next((x for x in sinks if "speaker" in x["name"].lower() or "speaker" in x["desc"].lower()), None)
    default_name = s["default_sink_name"]

    # Nhánh 1: Card dùng UCM HiFi tách profile Loa / Tai nghe dây
    if s["card_id"] is not None:
        card_id = s["card_id"]
        hp_plugged = s["hp_plugged"]
        is_bt = "bluez_output" in default_name
        is_speaker = ("speaker" in default_name.lower()) or (s["current_profile"] == s["spk_profile_name"] and not is_bt)

        if not hp_plugged and not bt_sinks:
            wpctl("set-profile", str(card_id), str(s["spk_index"]))
            if spk_sink:
                wpctl("set-default", str(spk_sink["id"]))
            notify("Audio Output", "Không có tai nghe nào được kết nối.\nĐang dùng Loa.", "audio-speakers")
            return

        if is_speaker:
            if bt_sinks:
                wpctl("set-default", str(bt_sinks[0]["id"]))
                notify("Audio Output", f"Bluetooth: {bt_sinks[0]['desc']}", "audio-headphones")
            elif hp_plugged:
                wpctl("set-profile", str(card_id), str(s["hp_index"]))
                time.sleep(0.05)
                s2 = get_state() or s
                hp_sink = next((x for x in s2["sinks"] if "headphone" in x["name"].lower()), None)
                if hp_sink:
                    wpctl("set-default", str(hp_sink["id"]))
                notify("Audio Output", "Tai nghe dây", "audio-headphones")
        elif is_bt:
            if hp_plugged:
                wpctl("set-profile", str(card_id), str(s["hp_index"]))
                time.sleep(0.05)
                s2 = get_state() or s
                hp_sink = next((x for x in s2["sinks"] if "headphone" in x["name"].lower()), None)
                if hp_sink:
                    wpctl("set-default", str(hp_sink["id"]))
                notify("Audio Output", "Tai nghe dây", "audio-headphones")
            else:
                wpctl("set-profile", str(card_id), str(s["spk_index"]))
                time.sleep(0.05)
                s2 = get_state() or s
                target = next((x for x in s2["sinks"] if "speaker" in x["name"].lower()), spk_sink)
                if target:
                    wpctl("set-default", str(target["id"]))
                notify("Audio Output", "Loa tích hợp", "audio-speakers")
        else:
            wpctl("set-profile", str(card_id), str(s["spk_index"]))
            time.sleep(0.05)
            s2 = get_state() or s
            target = next((x for x in s2["sinks"] if "speaker" in x["name"].lower()), spk_sink)
            if target:
                wpctl("set-default", str(target["id"]))
            notify("Audio Output", "Loa tích hợp", "audio-speakers")
        return

    # Nhánh 2: Card phổ thông (Analog Stereo / USB / HDMI / Bluetooth) -> xoay vòng các Audio/Sink
    if not sinks:
        notify("Audio Output", "Không tìm thấy thiết bị âm thanh.", "dialog-error")
        return
    if len(sinks) == 1:
        wpctl("set-default", str(sinks[0]["id"]))
        notify("Audio Output", f"Đang dùng: {sinks[0]['desc']}", "audio-speakers")
        return

    cur_idx = next((i for i, x in enumerate(sinks) if x["name"] == default_name), -1)
    nxt = sinks[(cur_idx + 1) % len(sinks)]
    wpctl("set-default", str(nxt["id"]))
    icon = "audio-headphones" if ("bluez" in nxt["name"] or "headphone" in nxt["desc"].lower()) else "audio-speakers"
    notify("Audio Output", f"Đã chuyển sang: {nxt['desc']}", icon)


if __name__ == "__main__":
    main()
