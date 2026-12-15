"""Android versionCode 自动递增。

覆盖安装要求「新包 versionCode >= 旧包」。本模块用 UTC Unix 时间戳（秒）作为
versionCode：单调递增、全球一致（本地与 CI 用同一时钟基准）、10 位整数，
在 Android 上限 2^31-1（2147483647）之内，2038 年前安全。

刻意不改 pubspec.yaml 的语义版本 1.7.14：Flutter 用 --build-number 覆盖内里的
versionCode，pubspec 仍是唯一的可读版本真源。
"""

import time


def current_build_number() -> int:
    """返回当前 UTC Unix 时间戳（秒），作为本次构建的 versionCode。"""
    return int(time.time())


if __name__ == '__main__':
    print(current_build_number())
