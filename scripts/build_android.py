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
                    help='目标 ABI，可重复。默认构建 arm64-v8a + armeabi-v7a（64 位与 32 位安卓手机）；'
                         'x86_64 仅供模拟器调试，不用于发布。')
parser.add_argument('--universal', action='store_true',
                    help='额外产出一个包含所选 ABI 的通用（fat）APK')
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
# 默认出两个手机 ABI：
#   arm64-v8a    当代安卓手机（绝大多数）
#   armeabi-v7a  32 位老机型，存量仍然不小，且体积只多几十 MB
# x86_64 只用于模拟器，不进默认值；需要时显式 `--abi x86_64`。
selected_abi = options.abi or ['arm64-v8a', 'armeabi-v7a']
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
    targets = {'arm64-v8a': 'android-arm64', 'armeabi-v7a': 'android-arm', 'x86_64': 'android-x64'}
    target_platform = ['--target-platform', ','.join(targets[abi] for abi in selected_abi)]

    # 通用（fat）包**先**构建，并且只打 ARM 两套 ABI。
    #
    # 两个原因：
    # 1) 依赖的 AAR 会带上 x86_64 的 .so，而 app 自身的 libapp.so / libflutter.so /
    #    libduanju_core.so 只有 ARM 两份 —— 通用包里于是留着一个半套的
    #    lib/x86_64/，既白占体积，也可能让安装器按错误 ABI 校验后判「解析失败」。
    #    这里用 Gradle 项目属性注入白名单（见 android/app/build.gradle.kts）。
    # 2) 先通用后分包：`--split-per-abi` 只写 app-<abi>-release.apk，不会覆盖
    #    app-release.apk；顺序固定下来，打包阶段拿到的就一定是这次刚出的通用包。
    if options.universal:
        universal_env = dict(env)
        universal_env['ORG_GRADLE_PROJECT_universalAbiFilters'] = ','.join(
            selected_abi or ['arm64-v8a', 'armeabi-v7a'])
        # 通用包 versionCode 抬高 4000：Flutter 给分包加的是 1000/2000/4000，
        # 通用包不加偏移时会被当成「版本降级」，装过再装就报解析失败。
        universal_env['ORG_GRADLE_PROJECT_universalVersionCodeOffset'] = '4000'
        universal_args = [flutter, 'build', 'apk', '--release', '--no-pub',
                          '--android-skip-build-dependency-validation',
                          '--build-number', str(build_number), *variant.flutter_arguments,
                          *target_platform]
        subprocess.run(universal_args, cwd=root, env=universal_env, check=True)

    build_args = [flutter, 'build', 'apk', '--release', '--split-per-abi', '--no-pub',
                  '--android-skip-build-dependency-validation',
                  '--build-number', str(build_number), *variant.flutter_arguments]
    build_args += target_platform
    subprocess.run(build_args, cwd=root, env=env, check=True)

    package_args = [sys.executable, str(root / 'scripts' / 'package_release.py'), '--platform', 'android',
                    '--build-number', str(build_number), *abi_args, *variant.arguments]
    if options.universal:
        package_args.append('--universal')
    subprocess.run(package_args, cwd=root, env=env, check=True)
