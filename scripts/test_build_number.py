import os
import sys
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_number  # noqa: E402


class BuildNumberTest(unittest.TestCase):
    def test_within_android_limit(self):
        value = build_number.current_build_number()
        self.assertGreater(value, 1_000_000_000, '时间戳应大于 10 亿')
        self.assertLess(value, 2_147_483_647, 'versionCode 必须小于 2^31-1')

    def test_monotonic(self):
        first = build_number.current_build_number()
        time.sleep(1.05)
        second = build_number.current_build_number()
        self.assertGreater(second, first, 'versionCode 必须随时间单调递增')

    def test_utc_based(self):
        # 与本机 UTC 时间戳一致（秒级容差），确保本地与 CI 同一基准。
        self.assertLessEqual(abs(build_number.current_build_number() - int(time.time())), 1)


if __name__ == '__main__':
    unittest.main()
