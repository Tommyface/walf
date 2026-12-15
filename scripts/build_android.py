import argparse
import os
import platform
import shutil
import subprocess
import sys
from pathlib import Path

from build_mirrors import china_mirror_environment, mirrored_pub_lockfile
from build_number import current_build_number
from app_build import BuildVariant

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--abi', action='append', choices=['arm64-v8a', 'armeabi-v7a', 'x86_64'],
                    help='目标 ABI，可重复。默认只构建 arm64-v8a（真机装机用）；'
                         '需要模拟器或 32 位设备时显式追加 --abi armeabi-v7a / --abi x86_64。')
parser.add_argument('--cn-mirrors', action='store_true', help='使用 Flutter 中国镜像和阿里云 Maven 镜像')
parser.add_argument('--build-number', type=int, default=0,
                    help='覆盖 versionCode；默认用 UTC Unix 时间戳自动递增，保证每次构建都能覆盖安装。')
options = parser.parse_args()
variant = BuildVariant()
environment = os.environ.copy()
if platform.system() == 'Darwin':
    environment['LANG'] = 'en_US.UTF-8'
    environment['LC_ALL'] = 'en_US.UTF-8'
environment.setdefault('GOPROXY', 'https://goproxy.cn,direct')
environment.setdefault('GOSUMDB', 'off')
flutter = shutil.which('flutter')
if not flutter:
    raise SystemExit('请先将 Flutter SDK 的 bin 目录加入 PATH。')
# 默认只出 arm64：真机是 aarch64，另外两个 ABI 每次构建多花 3-4 分钟且没人装。
# 需要时显式 `--abi armeabi-v7a` 追加，不要靠改默认值。
selected_abi = options.abi or ['arm64-v8a']
abi_args = [item for abi in selected_abi for item in ['--abi', abi]]
with china_mirror_environment(environment, options.cn_mirrors) as env, mirrored_pub_lockfile(root, env):
    if options.cn_mirrors:
        print('本次构建启用国内依赖镜像，保留官方 Maven 仓库备用。', flush=True)
    subprocess.run([sys.executable, str(root / 'scripts' / 'build_native.py'), '--platform', 'android', *abi_args, *variant.arguments],
                   cwd=root, env=env, check=True)
    subprocess.run([flutter, 'pub', 'get'], cwd=root, env=env, check=True)
    # versionCode 用 UTC 时间戳自动递增（可显式覆盖），让每次构建都能覆盖安装同一包名的旧版。
    # 只改 APK 内里的 versionCode，pubspec.yaml 的语义版本 1.7.14 不变。
    build_number = options.build_number or current_build_number()
    if build_number <= 0 or build_number >= 2_147_483_647:
        raise SystemExit('build number 必须在 1 ~ 2147483646 之间。')
    print('本次 versionCode = ' + str(build_number), flush=True)
    # Flutter 3.50.3 要求 AGP >= 9.1.1，项目锁定 9.1.0（仅差一个补丁号）。
    # 跳过该项纯版本校验，不影响产物；待升级 AGP 后可移除。
    build_args = [flutter, 'build', 'apk', '--release', '--split-per-abi', '--no-pub',
                  '--android-skip-build-dependency-validation',
                  '--build-number', str(build_number), *variant.flutter_arguments]
    targets = {'arm64-v8a': 'android-arm64', 'armeabi-v7a': 'android-arm', 'x86_64': 'android-x64'}
    build_args += ['--target-platform', ','.join(targets[abi] for abi in selected_abi)]
    subprocess.run(build_args, cwd=root, env=env, check=True)
    subprocess.run([sys.executable, str(root / 'scripts' / 'package_release.py'), '--platform', 'android',
                    '--build-number', str(build_number), *abi_args, *variant.arguments],
                   cwd=root, env=env, check=True)
