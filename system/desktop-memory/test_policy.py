import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent


def load(name, file):
    spec = importlib.util.spec_from_file_location(name, ROOT / file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


policy = load('policy', 'desktop-memory-policy.py')
installer = load('installer', 'install.py')


class MemoryPolicyTests(unittest.TestCase):
    def test_only_matching_real_wm_activates(self):
        with tempfile.TemporaryDirectory() as directory:
            proc = Path(directory)
            entry = proc / '42'
            entry.mkdir()
            (entry / 'status').write_text('Uid:\t1000\t1000\t1000\t1000\n')
            for name, desktop, expected in [('sway', 'sway:wlroots', True),
                                             ('Hyprland', 'Hyprland', True),
                                             ('gnome-shell', 'GNOME', False),
                                             ('sway', 'GNOME', False)]:
                (entry / 'comm').write_text(name)
                (entry / 'environ').write_bytes(f'XDG_CURRENT_DESKTOP={desktop}\0'.encode())
                self.assertEqual(policy.desktop_active(proc), expected)

    def test_activate_restore_and_no_repeated_writes(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory) / 'state.json'
            current = [123]
            def setter(value):
                current[0] = value
            with patch.object(policy, 'get_low', side_effect=lambda: current[0]), \
                    patch.object(policy, 'set_low', side_effect=setter) as set_low, \
                    patch.object(policy, 'budget', return_value=456):
                manager = policy.Policy(state)
                manager.update(True)
                manager.update(True)
                self.assertEqual(set_low.call_count, 1)
                self.assertEqual(current[0], 456)
                manager.update(False)
                self.assertEqual(current[0], 123)
                self.assertFalse(state.exists())

    def test_does_not_overwrite_later_admin_changes(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory) / 'state.json'
            state.write_text(json.dumps({'before': 0, 'applied': 456}))
            with patch.object(policy, 'get_low', return_value=999), patch.object(policy, 'set_low') as setter:
                policy.Policy(state).update(False)
                setter.assert_not_called()

    def test_snapshot_can_be_recovered_after_restart(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory) / 'state.json'
            state.write_text(json.dumps({'before': 12, 'applied': 34}))
            with patch.object(policy, 'get_low', return_value=34), patch.object(policy, 'set_low') as setter:
                policy.Policy(state).update(False)
                setter.assert_called_once_with(12)

    def test_installer_backup_install_and_rollback(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            backup = root / 'backup'
            files = {name: str(root / 'dest' / name) for name in installer.FILES}
            existing = Path(files['90-desktop-memory.conf'])
            existing.parent.mkdir()
            existing.write_text('original configuration\n')
            with patch.object(installer, 'BACKUP', backup), patch.object(installer, 'FILES', files), \
                    patch.object(installer.os, 'geteuid', return_value=0), \
                    patch.object(installer, 'run') as run, \
                    patch('sys.argv', ['install.py']):
                installer.main()
                self.assertEqual((backup / '90-desktop-memory.conf').read_text(), 'original configuration\n')
                for name, destination in files.items():
                    self.assertEqual(Path(destination).read_bytes(), (ROOT / name).read_bytes())
                commands = [call.args for call in run.call_args_list]
                self.assertNotIn(('swapoff', '-a'), commands)
                self.assertFalse(any(command[0] in ('reboot', 'swapoff') for command in commands))
                installer.rollback()
                self.assertEqual(existing.read_text(), 'original configuration\n')
                self.assertFalse(Path(files['90-desktop-zram.conf']).exists())


if __name__ == '__main__':
    unittest.main()
