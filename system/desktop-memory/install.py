#!/usr/bin/python3
"""Install/rollback desktop memory tuning. Never swapoff, restart apps or reboot."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

SOURCE = Path(__file__).resolve().parent
BACKUP = Path('/var/lib/desktop-memory-tuning')
FILES = {
    '90-desktop-memory.conf': '/etc/sysctl.d/90-desktop-memory.conf',
    '90-desktop-zram.conf': '/etc/systemd/zram-generator.conf.d/90-desktop-zram.conf',
    'desktop-memory-policy.py': '/usr/local/libexec/desktop-memory-policy.py',
    'desktop-memory-policy.service': '/etc/systemd/system/desktop-memory-policy.service',
}


def run(*args):
    subprocess.run(args, check=True, timeout=30)


def replace(destination, source):
    destination.parent.mkdir(parents=True, exist_ok=True)
    fd, name = tempfile.mkstemp(prefix='.desktop-memory-', dir=destination.parent)
    os.close(fd)
    try:
        shutil.copyfile(source, name)
        os.chmod(name, 0o644)
        Path(name).replace(destination)
    finally:
        Path(name).unlink(missing_ok=True)


def rollback():
    manifest = json.loads((BACKUP / 'manifest.json').read_text())
    run('systemctl', 'stop', 'desktop-memory-policy.service')
    run('systemctl', 'disable', 'desktop-memory-policy.service')
    for name, destination in FILES.items():
        path = Path(destination)
        if manifest['files'][name]:
            replace(path, BACKUP / name)
            os.chmod(path, manifest['modes'][name])
        else:
            path.unlink(missing_ok=True)
    run('sysctl', '-w', f"vm.page-cluster={manifest['page_cluster']}")
    run('sysctl', '-w', f"vm.swappiness={manifest['swappiness']}")
    run('systemctl', 'daemon-reload')
    print('Previous files and live sysctls restored. Reboot later to restore ZRAM size.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--rollback', action='store_true')
    parser.add_argument('--dry-run', action='store_true')
    args = parser.parse_args()
    if args.dry_run:
        print(json.dumps(FILES, indent=2))
        print('Now: page-cluster=0; session-only soft memory protection (~40% RAM, max 6 GiB).')
        print('Next boot: 8 GiB ZRAM, lzo-rle, priority 100; swappiness=60. SSD swap retained.')
        return
    if os.geteuid() != 0:
        parser.error('Run with sudo; root is required to write /etc and system cgroups.')
    if args.rollback:
        rollback()
        return
    if not Path('/usr/lib/systemd/system-generators/zram-generator').exists():
        raise RuntimeError('systemd-zram-generator is not installed')
    memory_kib = int(next(line.split()[1] for line in Path('/proc/meminfo').read_text().splitlines()
                          if line.startswith('MemTotal:')))
    if memory_kib < 12 * 1024 * 1024:
        raise RuntimeError('This preset is intended for machines with at least 12 GiB RAM')
    BACKUP.mkdir(parents=True, mode=0o700, exist_ok=True)
    manifest = BACKUP / 'manifest.json'
    if not manifest.exists():
        data = {'files': {}, 'modes': {},
                'page_cluster': Path('/proc/sys/vm/page-cluster').read_text().strip(),
                'swappiness': Path('/proc/sys/vm/swappiness').read_text().strip()}
        for name, destination in FILES.items():
            path = Path(destination)
            data['files'][name] = path.exists()
            if path.exists():
                shutil.copyfile(path, BACKUP / name)
                data['modes'][name] = path.stat().st_mode & 0o777
        temporary_manifest = BACKUP / ".manifest.tmp"
        temporary_manifest.write_text(json.dumps(data, indent=2))
        temporary_manifest.replace(manifest)
    for name, destination in FILES.items():
        replace(Path(destination), SOURCE / name)
    # This does not reset or resize the active zram device.
    run('sysctl', '-w', 'vm.page-cluster=0')
    run('systemctl', 'daemon-reload')
    run('systemctl', 'enable', 'desktop-memory-policy.service')
    run('systemctl', 'restart', 'desktop-memory-policy.service')
    print('Installed. ZRAM expansion and swappiness=60 take effect after your next reboot.')
    print(f'Backup: {BACKUP}. Rollback: sudo python3 {SOURCE / "install.py"} --rollback')


if __name__ == '__main__':
    main()
