"""Regression for candidate bootstrap and integer/dotted update fixtures."""
import importlib.util
from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location('product_basics', ROOT / 'scripts/accept/product_basics.py')
BASICS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(BASICS)


class CandidateRegressionTests(unittest.TestCase):
    def test_update_fixture_build(self):
        for current, expected in [('0.3.7', '0.3.8'), ('2026101602', '2026101603'), ('022', '23')]:
            with self.subTest(current=current):
                self.assertEqual(BASICS.next_build(current), expected)

    def test_invalid_fixture_build(self):
        for current in ['', '1..2', 'unknown']:
            with self.subTest(current=current), self.assertRaises(ValueError):
                BASICS.next_build(current)

    def test_clean_checkout_bootstraps_before_compiling(self):
        with tempfile.TemporaryDirectory() as directory:
            check_bootstrap(Path(directory))


def check_bootstrap(tmp_path):
    (tmp_path / 'scripts').mkdir()
    shutil.copy2(ROOT / 'scripts/build-app.sh', tmp_path / 'scripts/build-app.sh')
    (tmp_path / 'VERSION').write_text('0.3.7')
    commands = tmp_path / 'commands'
    commands.mkdir()
    uv = commands / 'uv'
    uv.write_text('''#!/bin/bash
echo "$1" >> "$HOME/bootstrap.log"
if [ "$1" = venv ]; then
  mkdir -p "$4/bin"
  printf '#!/bin/bash\\n[ -f "$HOME/installed" ]\\n' > "$4/bin/python"
  chmod +x "$4/bin/python"
elif [ "$1" = pip ]; then
  touch "$HOME/installed"
fi
''')
    uv.chmod(0o755)
    xcrun = commands / 'xcrun'
    xcrun.write_text('#!/bin/bash\n[ "$1" = swiftc ] && exit 42\necho /fixture-sdk\n')
    xcrun.chmod(0o755)
    env = {k: v for k, v in os.environ.items() if not k.startswith(('MACKIT_', 'APP_LIFECYCLE_'))}
    env.update(HOME=str(tmp_path), PATH=str(commands) + ':' + env['PATH'])
    for _ in range(2):
        result = subprocess.run(['bash', str(tmp_path / 'scripts/build-app.sh'), '--local'], env=env, capture_output=True)
        assert result.returncode == 42, result.stderr.decode()
    assert (tmp_path / 'bootstrap.log').read_text().splitlines() == ['venv', 'pip']
