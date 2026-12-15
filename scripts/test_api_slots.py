"""API 槽位在 manifest、registry 生成与三方核对链路上的行为。"""
from __future__ import annotations

import hashlib
import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

SCRIPTS = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPTS))

from module_api_slots import parse_api_slots, select_api_slot  # noqa: E402


def run(name, *args):
    return subprocess.run(
        [sys.executable, str(SCRIPTS / name), *args],
        cwd=SCRIPTS.parent, capture_output=True, text=True,
    )


class APISlotTests(unittest.TestCase):
    def test_parse_accepts_single_array_and_extra(self):
        self.assertEqual(parse_api_slots({'api': 2}), [2])
        self.assertEqual(parse_api_slots({'api': [1, 2, 3]}), [1, 2, 3])
        self.assertEqual(parse_api_slots({'api': 2, 'apis': [1, 3]}), [1, 2, 3])

    def test_parse_rejects_invalid_or_unsupported(self):
        for manifest in ({'api': 0}, {'api': [3]}, {'api': '2'}, {'api': [2, True]}):
            with self.subTest(manifest=manifest), self.assertRaises(ValueError):
                parse_api_slots(manifest)

    def test_select_prefers_supported_slot(self):
        self.assertEqual(select_api_slot([1, 2, 3]), 2)
        with self.assertRaises(ValueError):
            select_api_slot([3])

    def test_build_registry_writes_selected_and_full_slots(self):
        with tempfile.TemporaryDirectory() as raw:
            root = pathlib.Path(raw)
            module = root / 'modules' / 'api-slots'
            module.mkdir(parents=True)
            code = b'module.exports = {};'
            (module / 'main.js').write_bytes(code)
            (module / 'manifest.json').write_text(json.dumps({
                'id': 'api-slots', 'name': '槽位', 'version': '1.0.0',
                'runtime': 'js', 'api': [2, 3], 'minApi': 2, 'adult': False,
                'mainSha256': hashlib.sha256(code).hexdigest(),
            }, ensure_ascii=False), encoding='utf-8')

            result = run('build_registry.py', str(root / 'modules'),
                         '--out', str(root / 'registry'))
            self.assertEqual(result.returncode, 0, result.stderr)
            entry = json.loads((root / 'registry' / 'registry.json').read_text(encoding='utf-8'))['plugins'][0]
            self.assertEqual(entry['api'], 2, '旧客户端只读 api，不能看到 api3')
            self.assertEqual(entry['apis'], [2, 3], '新客户端需要完整槽位')

            # 指向临时空 dist，避免回退到仓库 dist/ 而把 Android 构建产物误当模块 zip 校验。
            check = run('check_registry.py', '--modules', str(root / 'modules'),
                        '--dist', str(root / 'dist'),
                        '--registry', str(root / 'registry'))
            self.assertEqual(check.returncode, 0, check.stdout + check.stderr)

            for name in ('registry-all.json', 'registry.json', 'registry-adult.json'):
                path = root / 'registry' / name
                if not path.exists():
                    continue
                data = json.loads(path.read_text(encoding='utf-8'))
                for item in data.get('plugins', []):
                    item['apis'] = [1]
                path.write_text(json.dumps(data, ensure_ascii=False), encoding='utf-8')
            mismatch = run('check_registry.py', '--modules', str(root / 'modules'),
                           '--registry', str(root / 'registry'))
            self.assertEqual(mismatch.returncode, 1)
            self.assertIn('api 槽位不一致', mismatch.stdout)


if __name__ == '__main__':
    unittest.main()
