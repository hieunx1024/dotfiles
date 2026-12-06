#!/usr/bin/env python3
"""Tự động chuyển audio output sang thiết bị vừa kết nối (tai nghe dây / Bluetooth).
Chỉ phản ứng khi có sự kiện KẾT NỐI MỚI - không ép lại mỗi vòng lặp, để không
đè lên lựa chọn thủ công (Super+Shift+A) giữa 2 lần sự kiện.
"""

import contextlib
import fcntl
import json
import os
from pathlib import Path
import selectors
import signal
import subprocess
import time


def compositor_pid(runtime, signature):
    # Hyprland may launch autostart commands before writing its lock file.
    pid = os.getppid()
    while pid > 1:
        try:
            proc = Path(f"/proc/{pid}")
            if (proc / "comm").read_text().strip() == "Hyprland":
                return pid
            status = (proc / "status").read_text()
            pid = int(next(line.split()[1] for line in status.splitlines() if line.startswith("PPid:")))
        except (OSError, StopIteration, ValueError):
            break
    try:
        return int((runtime / "hypr" / signature / "hyprland.lock").read_text().splitlines()[0])
    except (OSError, IndexError, ValueError):
        return None


def compositor_alive(pid):
    try:
        return Path(f"/proc/{pid}/comm").read_text().strip() == "Hyprland"
    except OSError:
        return False


def stop(_signal, _frame):
    raise SystemExit(0)


def audio_updates(pid):
    """Yield after audio events, with a heartbeat for missed events."""
    while compositor_alive(pid):
        try:
            process = subprocess.Popen(
                ["pactl", "subscribe"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                env={**os.environ, "LC_ALL": "C"},
            )
        except OSError:
            yield
            time.sleep(POLL_INTERVAL)
            continue

        try:
            with selectors.DefaultSelector() as selector:
                selector.register(process.stdout, selectors.EVENT_READ)
                yield
                pending = b""
                deadline = time.monotonic() + HEARTBEAT
                settle_until = None
                while compositor_alive(pid):
                    now = time.monotonic()
                    next_update = min(deadline, settle_until) if settle_until is not None else deadline
                    if now >= next_update:
                        yield
                        deadline = time.monotonic() + HEARTBEAT
                        settle_until = None
                        continue
                    if not selector.select(min(POLL_INTERVAL, next_update - now)):
                        continue
                    data = os.read(process.stdout.fileno(), 8192)
                    if not data:
                        break
                    *lines, pending = (pending + data).split(b"\n")
                    if settle_until is None and any(
                        kind in line for line in lines for kind in (b" on card #", b" on sink #")
                    ):
                        settle_until = time.monotonic() + 0.15
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=0.5)
                except subprocess.TimeoutExpired:
                    process.kill()
            process.wait()
            process.stdout.close()
        if compositor_alive(pid):
            time.sleep(POLL_INTERVAL)


CARD_NAME = "alsa_card.pci-0000_07_00.6"
PROFILE_HP = "HiFi (Headphones, Mic1, Mic2)"
PROFILE_SPK = "HiFi (Mic1, Mic2, Speaker)"
POLL_INTERVAL = 2
HEARTBEAT = 20


def notify(title, body, icon):
    run_command("notify-send", title, body, "-i", icon)


def wpctl(*args):
    run_command("wpctl", *args)


def run_command(*args):
    try:
        subprocess.run(args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2)
    except (OSError, subprocess.TimeoutExpired):
        pass


def apply_fallback(card_id, spk_index, hp_index, hp_plugged, bt_sinks):
    """Chọn thiết bị tốt nhất còn lại theo thứ tự ưu tiên: Bluetooth > Tai nghe dây > Loa (chót)."""
    if bt_sinks:
        any_bt_id = next(iter(bt_sinks.values()))
        wpctl("set-default", str(any_bt_id))
        notify("Audio Output", "Chuyển sang Tai nghe Bluetooth", "audio-headphones")
    elif hp_plugged and card_id is not None and hp_index is not None:
        wpctl("set-profile", str(card_id), str(hp_index))
        notify("Audio Output", "Chuyển sang Tai nghe dây", "audio-headphones")
    elif card_id is not None and spk_index is not None:
        wpctl("set-profile", str(card_id), str(spk_index))
        notify("Audio Output", "Chuyển sang Loa Laptop", "audio-speakers")


def get_state():
    dump = json.loads(subprocess.check_output(["pw-dump"], text=True, timeout=2))

    card_id = None
    hp_available = "no"
    hp_index = None
    spk_index = None
    current_profile = ""
    bt_sinks = {}  # node.name -> id

    for obj in dump:
        info = obj.get("info") or {}
        props = info.get("props") or {}

        dev_name = str(props.get("device.name", ""))
        if (dev_name == CARD_NAME) or (card_id is None and dev_name.startswith("alsa_card.")):
            card_id = obj["id"]
            params = info.get("params") or {}
            for p in params.get("EnumProfile", []):
                if p.get("name") == PROFILE_HP:
                    hp_index = p.get("index")
                    hp_available = p.get("available")
                elif p.get("name") == PROFILE_SPK:
                    spk_index = p.get("index")
            profile_list = params.get("Profile") or [{}]
            current_profile = profile_list[0].get("name", "")

        if props.get("media.class") == "Audio/Sink" and str(props.get("node.name", "")).startswith("bluez_output"):
            bt_sinks[props.get("node.name")] = obj["id"]

    return {
        "card_id": card_id,
        "hp_plugged": hp_available == "yes",
        "hp_index": hp_index,
        "spk_index": spk_index,
        "current_profile": current_profile,
        "bt_sinks": bt_sinks,
    }


def route_audio(updates):
    prev_hp_plugged = None
    prev_bt_names = None

    for _ in updates:
        try:
            state = get_state()
        except (OSError, ValueError, subprocess.SubprocessError):
            continue

        card_id = state["card_id"]
        hp_plugged = state["hp_plugged"]
        bt_names = set(state["bt_sinks"].keys())

        if prev_hp_plugged is None:
            # Lần đầu chạy: chỉ ghi nhận trạng thái, không tự chuyển gì cả
            prev_hp_plugged = hp_plugged
            prev_bt_names = bt_names
            continue

        # Tai nghe dây vừa CẮM VÀO
        if hp_plugged and not prev_hp_plugged and card_id is not None and state["hp_index"] is not None:
            wpctl("set-profile", str(card_id), str(state["hp_index"]))
            notify("Audio Output", "Tự động chuyển sang Tai nghe dây", "audio-headphones")

        # Tai nghe dây vừa RÚT RA -> fallback: còn Bluetooth thì dùng BT, không thì mới về Loa
        elif (not hp_plugged) and prev_hp_plugged:
            apply_fallback(card_id, state["spk_index"], state["hp_index"], hp_plugged=False, bt_sinks=state["bt_sinks"])

        # Có thiết bị Bluetooth MỚI kết nối
        new_bt = bt_names - prev_bt_names
        if new_bt:
            new_sink_id = state["bt_sinks"][next(iter(new_bt))]
            wpctl("set-default", str(new_sink_id))
            notify("Audio Output", "Tự động chuyển sang Tai nghe Bluetooth", "audio-headphones")

        # Thiết bị Bluetooth vừa NGẮT hết -> fallback: còn tai nghe dây thì dùng tai dây, không thì mới về Loa
        removed_bt = prev_bt_names - bt_names
        if removed_bt and not bt_names:
            apply_fallback(card_id, state["spk_index"], state["hp_index"], hp_plugged=hp_plugged, bt_sinks={})

        prev_hp_plugged = hp_plugged
        prev_bt_names = bt_names


def main():
    signature = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")
    if not signature:
        return
    runtime = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
    pid = compositor_pid(runtime, signature)
    if pid is None:
        return

    signal.signal(signal.SIGTERM, stop)
    with (runtime / f"hypr-audio-{signature}.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        with contextlib.closing(audio_updates(pid)) as updates:
            route_audio(updates)


if __name__ == "__main__":
    main()
