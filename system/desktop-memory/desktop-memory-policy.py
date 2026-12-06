#!/usr/bin/python3
"""Softly protect desktop memory only while a real Sway/Hyprland session exists."""
import argparse
import json
import os
from pathlib import Path
import signal
import subprocess
import time

GIB = 1024 ** 3
STATE = Path('/run/desktop-memory-policy/state.json')


def desktop_active(proc=Path('/proc')):
    for entry in proc.iterdir():
        if not entry.name.isdigit():
            continue
        try:
            name = (entry / 'comm').read_text().strip()
            if name not in ('sway', 'Hyprland'):
                continue
            if int(next(line.split()[1] for line in (entry / 'status').read_text().splitlines()
                        if line.startswith('Uid:'))) == 0:
                continue
            env = dict(item.split(b'=', 1) for item in (entry / 'environ').read_bytes().split(b'\0') if b'=' in item)
            desktop = env.get(b'XDG_CURRENT_DESKTOP', b'').decode(errors='replace').split(':')
            if name == 'sway' and ('sway' in desktop or env.get(b'SWAYSOCK')):
                return True
            if name == 'Hyprland' and ('Hyprland' in desktop or env.get(b'HYPRLAND_INSTANCE_SIGNATURE')):
                return True
        except (OSError, ValueError, StopIteration):
            continue
    return False


def get_low():
    return int(subprocess.check_output(
        ['systemctl', 'show', 'user.slice', '-p', 'MemoryLow', '--value'], timeout=5))


def set_low(value):
    subprocess.run(['systemctl', 'set-property', '--runtime', 'user.slice', f'MemoryLow={value}'],
                   check=True, timeout=10)


def budget():
    total = int(next(line.split()[1] for line in Path('/proc/meminfo').read_text().splitlines()
                     if line.startswith('MemTotal:'))) * 1024
    return min(6 * GIB, total * 2 // 5)


class Policy:
    def __init__(self, state=STATE):
        self.state = state

    def update(self, active):
        previous = json.loads(self.state.read_text()) if self.state.exists() else None
        if active and previous is None:
            # Snapshot once; don't fight changes made by an administrator later.
            target = budget()
            data = {'before': get_low(), 'applied': target}
            self.state.parent.mkdir(parents=True, exist_ok=True)
            temporary = self.state.with_suffix('.tmp')
            temporary.write_text(json.dumps(data))
            temporary.replace(self.state)
            set_low(target)
            print(f'desktop active: user.slice MemoryLow={target}', flush=True)
        elif not active and previous is not None:
            if get_low() == previous['applied']:
                set_low(previous['before'])
            self.state.unlink()
            print('desktop stopped: restored prior memory protection', flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--status', action='store_true')
    args = parser.parse_args()
    if args.status:
        print(json.dumps({'desktop_active': desktop_active(), 'memory_low': get_low(),
                          'target': budget(), 'managed_state': json.loads(STATE.read_text()) if STATE.exists() else None}))
        return
    if os.geteuid() != 0:
        parser.error('service requires root')
    # Effective ancestor protection is inherited by descendants with this mount option.
    if 'memory_recursiveprot' not in Path('/proc/mounts').read_text():
        raise RuntimeError('cgroup2 memory_recursiveprot is required')
    running = True
    def stop(*_):
        nonlocal running
        running = False
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    policy = Policy()
    try:
        while running:
            policy.update(desktop_active())
            for _ in range(10):
                if not running:
                    break
                time.sleep(1)
    finally:
        policy.update(False)


if __name__ == '__main__':
    main()
