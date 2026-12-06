#!/usr/bin/env python3
"""
tab-autoclose.py: Tự động thoát chế độ tabbed trong Sway khi chỉ còn 1 cửa sổ duy nhất.
Lắng nghe sự kiện Sway IPC (window close/move), khôi phục layout split và gaps về 5.
"""

import os
import sys
import time
import json
import struct
import socket
import select
import signal
import fcntl

SWAYSOCK = os.environ.get("SWAYSOCK")
LOCK_FILE = f"/run/user/{os.getuid()}/sway-tab-autoclose.lock"
_lock_fd = None

def ensure_single_instance():
    global _lock_fd
    _lock_fd = open(LOCK_FILE, "w")
    try:
        fcntl.flock(_lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except (IOError, BlockingIOError):
        # Đã có 1 bản daemon đang chạy, thoát ngay tránh trùng lặp
        sys.exit(0)
    try:
        _lock_fd.write(str(os.getpid()))
        _lock_fd.flush()
    except OSError:
        pass

def cleanup_pid():
    global _lock_fd
    if _lock_fd:
        try:
            fcntl.flock(_lock_fd, fcntl.LOCK_UN)
            _lock_fd.close()
        except OSError:
            pass

def create_connection():
    if not SWAYSOCK:
        sys.exit(1)
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.connect(SWAYSOCK)
    return s

def send_ipc(sock, msg_type, payload=""):
    data = payload.encode("utf-8")
    header = struct.pack("=6sII", b"i3-ipc", len(data), msg_type)
    sock.sendall(header + data)

def recv_ipc(sock):
    header = sock.recv(14)
    if not header or len(header) < 14:
        return None, None
    magic, length, msg_type = struct.unpack("=6sII", header)
    data = b""
    while len(data) < length:
        chunk = sock.recv(min(4096, length - len(data)))
        if not chunk:
            break
        data += chunk
    try:
        return msg_type, json.loads(data.decode("utf-8"))
    except Exception:
        return msg_type, None

def get_tree():
    try:
        s = create_connection()
        send_ipc(s, 4, "")  # GET_TREE
        _, tree = recv_ipc(s)
        s.close()
        return tree
    except Exception:
        return None

def run_command(cmd):
    try:
        s = create_connection()
        send_ipc(s, 0, cmd)  # RUN_COMMAND
        recv_ipc(s)
        s.close()
    except Exception:
        pass

def check_and_untab():
    tree = get_tree()
    if not tree:
        return

    actions = []

    def scan_node(node, current_ws=None):
        if node.get("type") == "workspace":
            current_ws = node

        # Kiểm tra nếu container này có layout là tabbed
        if node.get("layout") == "tabbed":
            # Chỉ đếm các container tiling con bên trong
            tiling_nodes = [
                n for n in node.get("nodes", [])
                if n.get("type") in ("con", "workspace")
            ]
            if len(tiling_nodes) <= 1:
                ws_name = current_ws.get("name") if current_ws else None
                actions.append((node, tiling_nodes, ws_name))

        for child in node.get("nodes", []):
            scan_node(child, current_ws)

    scan_node(tree)

    if actions:
        commands = []
        for tabbed_con, child_nodes, ws_name in actions:
            safe_ws = ws_name.replace('"', '\\"') if ws_name else ""
            if len(child_nodes) == 1:
                child_id = child_nodes[0].get("id")
                commands.append(f"[con_id={child_id}] layout toggle tabbed split")
            elif tabbed_con.get("type") == "workspace" and safe_ws:
                commands.append(f'[workspace="{safe_ws}"] layout toggle tabbed split')

            if safe_ws:
                commands.append(f'[workspace="{safe_ws}"] gaps inner current set 0, gaps outer current set 0')

        if commands:
            run_command("; ".join(commands))

running = True

def handle_signal(sig, frame):
    global running
    running = False

signal.signal(signal.SIGTERM, handle_signal)
signal.signal(signal.SIGINT, handle_signal)

def main():
    if not SWAYSOCK:
        sys.exit(1)

    ensure_single_instance()

    sub_sock = None
    try:
        sub_sock = create_connection()
        send_ipc(sub_sock, 2, '["window"]')  # SUBSCRIBE window events
        recv_ipc(sub_sock)
    except Exception:
        cleanup_pid()
        sys.exit(1)

    # Initial check on startup
    check_and_untab()

    while running:
        try:
            r, _, _ = select.select([sub_sock], [], [], 1.0)
            if not r:
                continue

            msg_type, event = recv_ipc(sub_sock)
            if not event or not isinstance(event, dict):
                continue

            change = event.get("change")
            # Khi có cửa sổ đóng hoặc di chuyển sang workspace khác
            if change in ("close", "move"):
                check_and_untab()

        except (socket.error, select.error):
            break
        except Exception:
            pass

    if sub_sock:
        try:
            sub_sock.close()
        except Exception:
            pass
    cleanup_pid()

if __name__ == "__main__":
    main()
