"""host mock 必须与生成器输出逐字一致。

新增宿主能力最容易漏的一步是「改了 Go 注册表、忘了重新生成 mock」。
漏了不会让任何门禁变红：契约测试只会报 `host.xxx is not a function`，
看起来像模块缺陷，实际是测试环境不全。这条检查把这一步钉住。
"""
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MOCK = ROOT / 'test' / 'modules' / 'host_mock.mjs'
COMMAND = 'python3 scripts/gen_host_mock.py > test/modules/host_mock.mjs'


def generate():
    return subprocess.run(
        [sys.executable, str(ROOT / 'scripts' / 'gen_host_mock.py')],
        cwd=ROOT,
        capture_output=True,
        text=True,
    )


class HostMockTests(unittest.TestCase):
    def test_mock_matches_generator(self):
        """文件与生成结果不一致时直接给出重生成命令，不要求看 diff。"""
        result = generate()
        self.assertEqual(result.returncode, 0, result.stderr)
        current = MOCK.read_text(encoding='utf-8')
        self.assertEqual(result.stdout, current, f'host_mock.mjs 已过期，请运行：{COMMAND}')

    def test_generator_reports_no_uncovered_capability(self):
        """扫到但不认识的注册名会被打到 stderr：那说明新能力只有 Go 侧。"""
        result = generate()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn('未覆盖', result.stderr, f'生成器有未覆盖的能力，请补 REAL 桩后再运行：{COMMAND}')


if __name__ == '__main__':
    unittest.main()
