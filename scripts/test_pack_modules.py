"""pack_modules.py 的打包回归：rules.json 必须进包，且只打白名单文件。"""
from pathlib import Path
import json
import tempfile
import unittest
import zipfile
from unittest import mock

import pack_modules

MANIFEST = {
    'id': 'demo',
    'name': '演示',
    'version': '1.2.3',
    'runtime': 'js',
    'api': 2,
}


class PackModulesTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.module = self.root / 'demo'
        self.module.mkdir()
        (self.module / 'manifest.json').write_text(
            json.dumps(MANIFEST, ensure_ascii=False), encoding='utf-8'
        )
        (self.module / 'main.js').write_text(
            'exports.catalogPage = async () => ({ items: [] });', encoding='utf-8'
        )
        self.out = self.root / 'dist'
        self.out.mkdir()

    def _pack(self):
        return pack_modules.pack(self.module, self.out)

    def _target(self):
        return self.out / 'demo-1.2.3.zip'

    def test_rules_json_is_packed(self):
        (self.module / 'rules.json').write_text('{"rules": {}}', encoding='utf-8')
        message, ok = self._pack()
        self.assertTrue(ok, message)
        with zipfile.ZipFile(self._target()) as archive:
            self.assertEqual(
                set(archive.namelist()),
                {'manifest.json', 'main.js', 'rules.json'},
            )
            self.assertEqual(archive.read('rules.json'), b'{"rules": {}}')
        self.assertIn('打包', message)

    def test_unchanged_repack_is_skipped(self):
        (self.module / 'rules.json').write_text('{"rules": {"a": 1}}', encoding='utf-8')
        self._pack()
        message, ok = self._pack()
        self.assertTrue(ok, message)
        self.assertIn('已最新', message)

    def test_changed_rules_forces_repack(self):
        rules = self.module / 'rules.json'
        rules.write_text('{"rules": {"a": 1}}', encoding='utf-8')
        self._pack()
        rules.write_text('{"rules": {"a": 2}}', encoding='utf-8')
        message, ok = self._pack()
        self.assertTrue(ok, message)
        self.assertIn('打包', message)
        with zipfile.ZipFile(self._target()) as archive:
            self.assertIn(b'"a": 2', archive.read('rules.json'))

    def test_unrelated_files_are_not_packed(self):
        (self.module / 'README.md').write_text('内部文档', encoding='utf-8')
        (self.module / 'notes.txt').write_text('随手记', encoding='utf-8')
        message, ok = self._pack()
        self.assertTrue(ok, message)
        with zipfile.ZipFile(self._target()) as archive:
            self.assertEqual(set(archive.namelist()), {'manifest.json', 'main.js'})

    def test_missing_required_reports_failure(self):
        (self.module / 'main.js').unlink()
        message, ok = self._pack()
        self.assertFalse(ok)
        self.assertIn('main.js', message)

    def test_oversized_file_reports_failure(self):
        (self.module / 'rules.json').write_text('x' * 64, encoding='utf-8')
        with mock.patch.object(pack_modules, 'MAX_FILE_BYTES', 32):
            message, ok = self._pack()
        self.assertFalse(ok)
        self.assertIn('4MB', message)
        self.assertIn('rules.json', message)


if __name__ == '__main__':
    unittest.main()
