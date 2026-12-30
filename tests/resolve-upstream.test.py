#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Exercise resolve_upstream.py on disposable repositories."""
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / 'tools' / 'tee' / 'resolve_upstream.py'

GIT_ENV = {
    'GIT_AUTHOR_NAME': 'test', 'GIT_AUTHOR_EMAIL': 'test@example.invalid',
    'GIT_COMMITTER_NAME': 'test', 'GIT_COMMITTER_EMAIL': 'test@example.invalid',
    'GIT_CONFIG_GLOBAL': os.devnull, 'GIT_CONFIG_SYSTEM': os.devnull,
}


def git(repo, *args):
    proc = subprocess.run(['git', *args], cwd=repo, capture_output=True, text=True,
                          env={**os.environ, **GIT_ENV})
    if proc.returncode:
        raise RuntimeError('git ' + ' '.join(args) + ' failed: ' + proc.stderr)
    return proc.stdout.strip()


def write(repo, path, text):
    target = Path(repo) / path
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(text)


def commit(repo, message):
    git(repo, 'add', '-A')
    git(repo, 'commit', '-q', '-m', message)
    return git(repo, 'rev-parse', 'HEAD')


README = '# TOPG\n\nTOPG build.\n\n## COPG-VD\n\nold docs\n'
UPSTREAM_README = '# COPG-VD\n\nupstream docs for 6.28\n'
PROP = 'id=COPG-VD\nname=TOPG\nauthor=wfire06100\nversion={version}\nversionCode={code}\ndescription=TOPG\n'


class ResolverCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.repo = self.tmp.name
        git(self.repo, 'init', '-q', '-b', 'main')

    def tearDown(self):
        self.tmp.cleanup()

    def base_commit(self, version='v6.27.0', code='627'):
        write(self.repo, 'README.md', README)
        write(self.repo, 'module/module.prop', PROP.format(version=version, code=code))
        write(self.repo, 'tools/tee/resolve_upstream.py', '# local tool\n')
        write(self.repo, 'module/webroot/scripts.js', 'console.log(1);\n')
        write(self.repo, 'module/vdlu/keys/ed25519-mini', 'binary\n')
        return commit(self.repo, 'base')

    def branch(self, name, parent, files):
        git(self.repo, 'checkout', '-q', '-b', name, parent)
        for path, text in files.items():
            if text is None:
                (Path(self.repo) / path).unlink()
            else:
                write(self.repo, path, text)
        return commit(self.repo, name)

    def run_resolver(self, base, upstream):
        return subprocess.run([sys.executable, str(SCRIPT), base, upstream], cwd=self.repo,
                              capture_output=True, text=True,
                              env={**os.environ, **GIT_ENV, 'GITHUB_STEP_SUMMARY': ''})

    def test_normal_release(self):
        base = self.base_commit()
        upstream = self.branch('upstream', base, {
            'README.md': UPSTREAM_README,
            'module/module.prop': PROP.format(version='v6.28.0', code='628'),
            'module/new-module.sh': '#!/system/bin/sh\necho hi\n',
            'tools/tee/upstream-helper.py': 'raise SystemExit(0)\n',
        })
        git(self.repo, 'checkout', '-q', 'main')
        result = self.run_resolver(base, upstream)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((Path(self.repo) / 'module/module.prop').read_text().splitlines()[3], 'version=v6.28.0')
        self.assertTrue((Path(self.repo) / 'module/new-module.sh').exists())
        self.assertEqual((Path(self.repo) / 'tools/tee/resolve_upstream.py').read_text(), '# local tool\n')
        self.assertFalse((Path(self.repo) / 'tools/tee/upstream-helper.py').exists())

    def test_conflict_is_reported(self):
        base = self.base_commit()
        upstream = self.branch('upstream', base, {
            'README.md': UPSTREAM_README,
            'module/module.prop': PROP.format(version='v6.28.0', code='628'),
            'module/webroot/scripts.js': 'console.log("upstream");\n',
        })
        git(self.repo, 'checkout', '-q', 'main')
        write(self.repo, 'module/webroot/scripts.js', 'console.log("local");\n')
        base = commit(self.repo, 'local edit')
        result = self.run_resolver(base, upstream)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('module/webroot/scripts.js', result.stderr)
        self.assertTrue((Path(self.repo) / 'sync-report/conflicts.txt').exists())

    def test_downgrade_is_refused(self):
        base = self.base_commit(version='v6.28.0', code='628')
        upstream = self.branch('upstream', base, {
            'README.md': UPSTREAM_README,
            'module/module.prop': PROP.format(version='v6.27.0', code='627'),
        })
        git(self.repo, 'checkout', '-q', 'main')
        result = self.run_resolver(base, upstream)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('downgrade', result.stderr)


if __name__ == '__main__':
    unittest.main(verbosity=2)
