import argparse
import hashlib
import os
import re
import shutil
import subprocess
import zipfile
from pathlib import Path

from app_build import BuildVariant


def read_apk_version_code(apk: Path, fallback: int) -> int:
    """从 APK 读取真实 versionCode，使产物文件名与安装表现一致。

    某些 Flutter + AGP 组合会对 --build-number 施加固定偏移，传入值与 APK 内
    versionCode 可能不同。文件名以 APK 内真实值为准，避免误导。读不到（无 SDK
    build-tools）时回退到传入的 build number。
    """
    sdk = os.environ.get('ANDROID_HOME') or os.environ.get('ANDROID_SDK_ROOT')
    if not sdk:
        return fallback
    candidates = sorted(Path(sdk, 'build-tools').glob('*/aapt')) if Path(sdk, 'build-tools').exists() else []
    for aapt in candidates:
        try:
            output = subprocess.run([str(aapt), 'dump', 'badging', str(apk)],
                                    capture_output=True, text=True, timeout=30, check=False).stdout
            match = re.search(r"versionCode='(\d+)'", output)
            if match:
                return int(match.group(1))
        except (OSError, subprocess.SubprocessError):
            continue
    return fallback

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--platform', choices=['android', 'windows'], required=True)
parser.add_argument('--abi', action='append', choices=['arm64-v8a', 'armeabi-v7a', 'x86_64'])
parser.add_argument('--build-number', type=int, default=0,
                    help='Android versionCode；用于产物文件名，需与 flutter --build-number 一致。')
parser.add_argument('--universal', action='store_true',
                    help='额外打包 app-release.apk 为通用（fat）包，并校验其中只含 ARM 两套 ABI。')
options = parser.parse_args()
variant = BuildVariant()
match = re.search(r'^version:\s*([\w.+-]+)\s*$', (root / 'pubspec.yaml').read_text(encoding='utf-8'), re.MULTILINE)
if not match:
    raise SystemExit('pubspec.yaml 缺少合法版本号。')
version = match.group(1)
output = root / 'dist' / options.platform
output.mkdir(parents=True, exist_ok=True)
artifacts = []

if options.platform == 'android':
    # 与 build_android.py 的默认值保持一致：只打两个手机 ABI。
    for abi in options.abi or ['arm64-v8a', 'armeabi-v7a']:
        source = root / 'build' / 'app' / 'outputs' / 'flutter-apk' / f'app-{abi}-release.apk'
        if not source.is_file():
            raise SystemExit('缺少 APK：' + str(source))
        with zipfile.ZipFile(source) as archive:
            names = set(archive.namelist())
            required = [f'lib/{abi}/{library}' for library in
                        ['libduanju_core.so', 'libflutter.so', 'libapp.so', 'libmpv.so', 'libffmpegkit.so']]
            missing = set(required) - names
            if missing:
                raise SystemExit('APK 缺少原生库：' + ', '.join(sorted(missing)))
        # 语义版本只取主版本号（pubspec 的 +93 是旧 build 号，已被自动递增取代）。
        semantic = version.split('+', 1)[0]
        # 文件名带上 APK 内真实 versionCode，与安装后所见一致；读不到时回退到传入值。
        if options.build_number:
            real_code = read_apk_version_code(source, options.build_number)
            label = f'{semantic}+{real_code}'
        else:
            label = version
        target = output / f'{variant.slug}-{label}-{abi}.apk'
        shutil.copy2(source, target)
        artifacts.append(target)

    if options.universal:
        # 通用（fat）包：Flutter 不 --split-per-abi 时写的就是 app-release.apk。
        universal_source = root / 'build' / 'app' / 'outputs' / 'flutter-apk' / 'app-release.apk'
        if not universal_source.is_file():
            raise SystemExit('缺少通用包：' + str(universal_source) + '（先跑 build_android.py --universal）')
        with zipfile.ZipFile(universal_source) as archive:
            names = set(archive.namelist())
            # 必须只含 ARM 两套，且每套都要有全部关键库。
            present = {name.split('/')[1] for name in names if name.startswith('lib/') and name.count('/') >= 2}
            unexpected = present - {'arm64-v8a', 'armeabi-v7a'}
            if unexpected:
                raise SystemExit('通用包含多余 ABI（安装器会判解析失败）：' + ', '.join(sorted(unexpected)))
            for abi in sorted(present):
                required = [f'lib/{abi}/{library}' for library in
                            ['libduanju_core.so', 'libflutter.so', 'libapp.so', 'libmpv.so', 'libffmpegkit.so']]
                missing = set(required) - names
                if missing:
                    raise SystemExit(f'通用包 lib/{abi}/ 缺原生库：' + ', '.join(sorted(missing)))
        if options.build_number:
            real_code = read_apk_version_code(universal_source, options.build_number)
            label = f'{version.split("+", 1)[0]}+{real_code}'
        else:
            label = version
        target = output / f'{variant.slug}-{label}-universal.apk'
        shutil.copy2(universal_source, target)
        artifacts.append(target)
else:
    bundle = root / 'build' / 'windows' / 'x64' / 'runner' / 'Release'
    required = ['weft.exe', 'duanju_core.dll', 'flutter_windows.dll', 'libffmpegkit.dll',
                'libmpv-2.dll', 'msvcp140.dll', 'vcruntime140.dll',
                'data/icudtl.dat', 'data/app.so']
    missing = [name for name in required if not (bundle / name).is_file()]
    if missing:
        raise SystemExit('Windows 安装包缺少文件：' + ', '.join(missing))
    target = output / f'{variant.slug}-{version}-windows-x64.zip'
    with zipfile.ZipFile(target, 'w', zipfile.ZIP_DEFLATED) as archive:
        for source in sorted(bundle.rglob('*')):
            if source.is_file():
                relative = source.relative_to(bundle).as_posix()
                if relative == 'weft.exe':
                    relative = variant.slug + '.exe'
                archive.write(source, relative)
    artifacts.append(target)

checksums = []
# 只对本轮产物（artifacts）生成校验和，避免多轮构建的旧包混入。
for artifact in sorted(artifacts):
    digest = hashlib.sha256()
    with artifact.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    checksums.append(f'{digest.hexdigest()}  {artifact.name}')
    print(artifact)
(output / 'SHA256SUMS.txt').write_text('\n'.join(checksums) + '\n', encoding='ascii')
