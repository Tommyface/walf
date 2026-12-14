"""G4：两个依赖私有模块仓库的门禁脚本，在仓库内必须可跑（不崩溃）。"""
from pathlib import Path
import subprocess
import sys
import unittest

SCRIPTS = Path(__file__).resolve().parent


def run(name, *args, env=None):
    return subprocess.run(
        [sys.executable, str(SCRIPTS / name), *args],
        cwd=SCRIPTS.parent,
        capture_output=True,
        text=True,
        env=env,
    )


def without_modules():
    """把模块根指向必然不存在的路径，稳定复现「私有仓库未检出」。"""
    import os
    env = dict(os.environ)
    env['WEFT_MODULES_DIR'] = str(SCRIPTS.parent / '__no_such_modules__')
    return env


class GateScriptsTests(unittest.TestCase):
    def test_check_registry_fails_when_registry_missing(self):
        """缺目录默认失败：没校验过就不能是绿灯。"""
        result = run('check_registry.py')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn('缺少目录', result.stdout)
        self.assertNotIn('Traceback', result.stderr)

    def test_check_registry_allow_missing_skips_explicitly(self):
        """显式跳过时必须留下可 grep 的'跳过'字样。"""
        result = run('check_registry.py', '--allow-missing')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('跳过', result.stdout)
        self.assertNotIn('Traceback', result.stderr)

    def test_check_registry_strict_still_accepted(self):
        """--strict 已废弃但仍须被接受（兼容旧调用），语义同默认。"""
        result = run('check_registry.py', '--strict')
        self.assertEqual(result.returncode, 1)
        self.assertNotIn('Traceback', result.stderr)

    def test_audit_builtin_default_skips_when_modules_missing(self):
        result = run('audit_builtin_sources.py', env=without_modules())
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('提示', result.stdout)
        self.assertNotIn('Traceback', result.stderr)

    def test_audit_builtin_strict_fails_when_modules_missing(self):
        result = run('audit_builtin_sources.py', '--strict', env=without_modules())
        self.assertEqual(result.returncode, 1)
        self.assertIn('strict', result.stdout)

    def test_audit_builtin_sees_in_repo_modules(self):
        """模块在仓库内时应被识别，'待迁移'判定才有意义。"""
        result = run('audit_builtin_sources.py')
        self.assertNotIn('Traceback', result.stderr)
        self.assertIn('已有模块', result.stdout)


if __name__ == '__main__':
    unittest.main()
