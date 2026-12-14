"""G4：两个依赖私有模块仓库的门禁脚本，在仓库内必须可跑（不崩溃）。"""
from pathlib import Path
import subprocess
import sys
import unittest

SCRIPTS = Path(__file__).resolve().parent


def run(name, *args):
    return subprocess.run(
        [sys.executable, str(SCRIPTS / name), *args],
        cwd=SCRIPTS.parent,
        capture_output=True,
        text=True,
    )


class GateScriptsTests(unittest.TestCase):
    def test_check_registry_default_skips_when_modules_missing(self):
        result = run('check_registry.py')
        # 仓库内没有 ../modules 时应优雅跳过，而不是抛 traceback。
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('跳过', result.stdout)
        self.assertNotIn('Traceback', result.stderr)

    def test_check_registry_strict_fails_when_modules_missing(self):
        result = run('check_registry.py', '--strict')
        self.assertEqual(result.returncode, 1)
        self.assertIn('strict', result.stdout)

    def test_audit_builtin_default_skips_when_modules_missing(self):
        result = run('audit_builtin_sources.py')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('提示', result.stdout)
        self.assertNotIn('Traceback', result.stderr)

    def test_audit_builtin_strict_fails_when_modules_missing(self):
        result = run('audit_builtin_sources.py', '--strict')
        self.assertEqual(result.returncode, 1)
        self.assertIn('strict', result.stdout)


if __name__ == '__main__':
    unittest.main()
