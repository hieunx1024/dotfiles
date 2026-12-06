#!/usr/bin/env python3
"""Tự động chuyển audio output sang thiết bị vừa kết nối (tai nghe dây / Bluetooth).
Chỉ phản ứng khi có sự kiện KẾT NỐI MỚI - không ép lại mỗi vòng lặp, để không
đè lên lựa chọn thủ công (Super+Shift+A) giữa 2 lần sự kiện.
"""

import contextlib
import json
import os
import re
import selectors
import signal
import subprocess
import sys
import time
import fcntl

LOCK_FILE = f"/run/user/{os.getuid()}/sway-audio-autoswitch.lock"
_lock_fd = None


# Mặc định Ubuntu không dọn tiến trình khi logout (KillUserProcesses=no; máy này đã bật =yes, đây là lớp dự phòng): bản sót lại sẽ chạy song song với
# phiên sau (GNOME/Hyprland/sway) và tranh nhau đổi audio. Theo dõi compositor đã khởi chạy mình
# (đi ngược cây tiến trình; dự phòng: sway = chủ socket $SWAYSOCK, Hyprland = dòng 1 hyprland.lock) - nó chết thì thoát.
# Kiểm tra qua /proc, không mở IPC (mở/đóng IPC mỗi 2s làm sway log lỗi liên tục).
def _compositor_pid():
    sock = os.environ.get("SWAYSOCK")
    if sock:
        # KHÔNG suy PID từ tên socket: sway dùng lại SWAYSOCK sót trong env làm tên socket, số trong tên có
        # thể là PID của sway cũ đã chết. Đi ngược cây tiến trình, không thấy thì hỏi ai đang giữ socket.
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
    sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")
    if sig:
        # exec-once chạy TRƯỚC khi Hyprland tạo hyprland.lock -> tìm Hyprland trong cây tiến trình trước
        pid = os.getppid()
        while pid > 1:
            try:
                with open(f"/proc/{pid}/comm") as f:
                    if f.read().strip() == "Hyprland":
                        return pid, "Hyprland"
                with open(f"/proc/{pid}/status") as f:
                    pid = int(next(l for l in f if l.startswith("PPid:")).split()[1])
            except (OSError, StopIteration, ValueError):
                break
        runtime = os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
        try:
            with open(os.path.join(runtime, "hypr", sig, "hyprland.lock")) as f:
                return int(f.readline().strip()), "Hyprland"
        except (OSError, ValueError):
            pass
    return None, None


COMPOSITOR_PID, COMPOSITOR_NAME = _compositor_pid()


def compositor_alive():
    if COMPOSITOR_PID is None:
        return True  # chạy tay ngoài phiên đồ hoạ -> không ràng buộc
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
        notify("Audio", "Bluetooth Headphones", "audio-headphones")
    elif hp_plugged and card_id is not None and hp_index is not None:
        wpctl("set-profile", str(card_id), str(hp_index))
        notify("Audio", "Wired Headphones", "audio-headphones")
    elif card_id is not None and spk_index is not None:
        wpctl("set-profile", str(card_id), str(spk_index))
        notify("Audio", "Laptop Speakers", "audio-speakers")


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
        params = info.get("params") or {}
        enum_profiles = params.get("EnumProfile", [])
        has_hp_or_spk = any(p.get("name") in (PROFILE_HP, PROFILE_SPK) for p in enum_profiles)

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
            bt_sinks[props.get("node.name")] = obj["id"]

    return {
        "card_id": card_id,
        "hp_plugged": hp_available == "yes",
        "hp_index": hp_index,
        "spk_index": spk_index,
        "current_profile": current_profile,
        "bt_sinks": bt_sinks,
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
            # Lần đầu chạy: chỉ ghi nhận trạng thái, không tự chuyển gì cả
            prev_hp_plugged = hp_plugged
            prev_bt_names = bt_names
        else:
            # Tai nghe dây vừa CẮM VÀO
            if hp_plugged and not prev_hp_plugged and card_id is not None and state["hp_index"] is not None:
                wpctl("set-profile", str(card_id), str(state["hp_index"]))
                notify("Audio", "Wired Headphones connected", "audio-headphones")

            # Tai nghe dây vừa RÚT RA -> fallback: còn Bluetooth thì dùng BT, không thì mới về Loa
            elif (not hp_plugged) and prev_hp_plugged:
                apply_fallback(card_id, state["spk_index"], state["hp_index"], hp_plugged=False, bt_sinks=state["bt_sinks"])

            # Có thiết bị Bluetooth MỚI kết nối
            new_bt = bt_names - prev_bt_names
            if new_bt:
                new_sink_id = state["bt_sinks"][next(iter(new_bt))]
                wpctl("set-default", str(new_sink_id))
                notify("Audio", "Bluetooth connected", "audio-headphones")

            # Thiết bị Bluetooth vừa NGẮT hết -> fallback: còn tai nghe dây thì dùng tai dây, không thì mới về Loa
            removed_bt = prev_bt_names - bt_names
            if removed_bt and not bt_names:
                apply_fallback(card_id, state["spk_index"], state["hp_index"], hp_plugged=hp_plugged, bt_sinks={})

            prev_hp_plugged = hp_plugged
            prev_bt_names = bt_names


def main():
    ensure_single_instance()
    signal.signal(signal.SIGTERM, stop)
    with contextlib.closing(audio_updates()) as updates:
        route_audio(updates)


if __name__ == "__main__":
    main()
