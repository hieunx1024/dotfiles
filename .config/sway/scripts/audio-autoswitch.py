#!/usr/bin/env python3
"""Tự động chuyển audio output sang thiết bị vừa kết nối (tai nghe dây / Bluetooth).
Hoạt động trên mọi card PipeWire: tự nhận diện card UCM (tách profile Speaker/Headphones)
và hỗ trợ fallback cho mọi hệ thống chỉ dùng Bluetooth / sink chuẩn.
"""

import contextlib
import fcntl
import json
import os
import re
import selectors
import signal
import subprocess
import sys
import time

LOCK_FILE = f"/run/user/{os.getuid()}/sway-audio-autoswitch.lock"
_lock_fd = None


def _compositor_pid():
    sock = os.environ.get("SWAYSOCK")
    if sock:
        pid = os.getppid()
        while pid > 1:
            try:
                with open(f"/proc/{pid}/comm") as f:
                    if f.read().strip() == "sway":
                        return pid, "sway"
                with open(f"/proc/{pid}/status") as f:
                    pid = int(next(l for l in f if l.startswith("PPid:")).split()[1])
            except (OSError, StopIteration, ValueError):
                break
        try:
            out = subprocess.run(["ss", "-xlpH"], capture_output=True, text=True).stdout
            for line in out.splitlines():
                parts = line.split()
                if len(parts) > 4 and parts[4] == sock:
                    m = re.search(r"pid=(\d+)", line)
                    if m:
                        return int(m.group(1)), "sway"
        except OSError:
            pass
        return None, None
    return None, None


COMPOSITOR_PID, COMPOSITOR_NAME = _compositor_pid()


def compositor_alive():
    if COMPOSITOR_PID is None:
        return True
    try:
        with open(f"/proc/{COMPOSITOR_PID}/comm") as f:
            return f.read().strip().startswith(COMPOSITOR_NAME)
    except OSError:
        return False


def ensure_single_instance():
    global _lock_fd
    _lock_fd = open(LOCK_FILE, "a+")
    try:
        fcntl.flock(_lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except (IOError, BlockingIOError):
        sys.exit(0)
    try:
        _lock_fd.truncate(0)
        _lock_fd.write(str(os.getpid()))
        _lock_fd.flush()
    except OSError:
        pass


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


def apply_fallback(card_id, spk_index, hp_index, hp_plugged, bt_sinks, alsa_sinks):
    """Chọn thiết bị tốt nhất còn lại theo thứ tự ưu tiên: Bluetooth > Tai nghe dây > Loa."""
    if bt_sinks:
        any_bt_id = next(iter(bt_sinks.values()))
        wpctl("set-default", str(any_bt_id))
        notify("Audio", "Bluetooth Headphones", "audio-headphones")
    elif hp_plugged and card_id is not None and hp_index is not None:
        wpctl("set-profile", str(card_id), str(hp_index))
        notify("Audio", "Wired Headphones", "audio-headphones")
    elif card_id is not None and spk_index is not None:
        wpctl("set-profile", str(card_id), str(spk_index))
        notify("Audio", "Laptop Speakers", "audio-speakers")
    elif alsa_sinks:
        any_alsa_id = next(iter(alsa_sinks.values()))
        wpctl("set-default", str(any_alsa_id))
        notify("Audio", "Speakers", "audio-speakers")


def get_state():
    dump = json.loads(subprocess.check_output(["pw-dump"], text=True, timeout=2))

    card_id = None
    hp_available = "no"
    hp_index = None
    spk_index = None
    bt_sinks = {}
    alsa_sinks = {}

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
                card_id = obj["id"]
                hp_index = hp_p.get("index")
                hp_available = hp_p.get("available", "no")
                spk_index = spk_p.get("index")

        if props.get("media.class") == "Audio/Sink":
            node_name = str(props.get("node.name", ""))
            if node_name.startswith("bluez_output"):
                bt_sinks[node_name] = obj["id"]
            elif node_name.startswith("alsa_output"):
                alsa_sinks[node_name] = obj["id"]

    return {
        "card_id": card_id,
        "hp_plugged": hp_available == "yes",
        "hp_index": hp_index,
        "spk_index": spk_index,
        "bt_sinks": bt_sinks,
        "alsa_sinks": alsa_sinks,
    }


def stop(_signal, _frame):
    raise SystemExit(0)


def audio_updates():
    """Yield after audio events, with a heartbeat for missed events."""
    while compositor_alive():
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
                while compositor_alive():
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
                        kind in line for line in lines for kind in (b" on card #", b" on sink #", b" on source #")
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
        if compositor_alive():
            time.sleep(POLL_INTERVAL)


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
            prev_hp_plugged = hp_plugged
            prev_bt_names = bt_names
        else:
            if hp_plugged and not prev_hp_plugged and card_id is not None and state["hp_index"] is not None:
                wpctl("set-profile", str(card_id), str(state["hp_index"]))
                notify("Audio", "Wired Headphones connected", "audio-headphones")
            elif (not hp_plugged) and prev_hp_plugged and card_id is not None:
                apply_fallback(
                    card_id, state["spk_index"], state["hp_index"],
                    hp_plugged=False, bt_sinks=state["bt_sinks"], alsa_sinks=state["alsa_sinks"],
                )

            new_bt = bt_names - prev_bt_names
            if new_bt:
                new_sink_id = state["bt_sinks"][next(iter(new_bt))]
                wpctl("set-default", str(new_sink_id))
                notify("Audio", "Bluetooth connected", "audio-headphones")

            removed_bt = prev_bt_names - bt_names
            if removed_bt and not bt_names:
                apply_fallback(
                    card_id, state["spk_index"], state["hp_index"],
                    hp_plugged=hp_plugged, bt_sinks={}, alsa_sinks=state["alsa_sinks"],
                )

            prev_hp_plugged = hp_plugged
            prev_bt_names = bt_names


def main():
    ensure_single_instance()
    signal.signal(signal.SIGTERM, stop)
    with contextlib.closing(audio_updates()) as updates:
        route_audio(updates)


if __name__ == "__main__":
    main()
