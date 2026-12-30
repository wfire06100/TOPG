#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Resolve TOPG policies against a COPG-VD upstream release.

The TOPG-owned trees are kept as-is. Every other file follows a normal
three-way merge: an untouched file takes the upstream version, a file changed
on both sides blocks the sync and is reported.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import traceback
from pathlib import Path

PROTECTED = (
    '.github/workflows/',
    'tools/',
    'tests/',
    'module/tee/',
    'module/webroot/tee/',
)

IDENTITY = ('README.md', 'module/module.prop')

VDLU_PREFIXES = ('module/vdlu/', 'module/webroot/vdlu-i18n/')
VDLU_FILES = ('module/webroot/vdlu.js', 'module/webroot/vdlu.css')


def git(*args):
    return subprocess.check_output(['git', *args], text=True)


def run(*args):
    proc = subprocess.run(['git', *args], capture_output=True, text=True)
    if proc.returncode:
        raise RuntimeError('git ' + ' '.join(args[:8]) + ' failed: ' + proc.stderr.strip())


def tree(rev):
    return sorted(p for p in git('ls-tree', '-r', '-z', '--name-only', rev).split('\0') if p)


def blob(rev, path):
    return git('show', rev + ':' + path)


def drop_missing(base, *paths):
    present = set(git('ls-tree', '-r', '--name-only', '-z', base, '--', *paths).split('\0'))
    stale = [p for p in git('ls-files', '-z', '--', *paths).split('\0') if p and p not in present]
    if stale:
        run('rm', '-r', '-f', '--ignore-unmatch', '--', *stale)


def is_protected(path):
    return any(path == p.rstrip('/') or path.startswith(p) for p in PROTECTED)


def is_vdlu(path):
    return path.startswith(VDLU_PREFIXES) or path in VDLU_FILES


def is_verifier(path):
    return path.startswith('module/vdlu/') and (
        path.endswith('/ed25519-mini') or path.startswith('module/vdlu/keyring/'))


def read_props(text):
    values = {}
    for line in text.splitlines():
        if not line.strip() or line.lstrip().startswith('#'):
            continue
        key, sep, value = line.partition('=')
        if not sep or key in values:
            raise ValueError('Malformed or duplicate module property: ' + key)
        values[key] = value
    return values


def once(text, old, new):
    if text.count(old) != 1:
        raise ValueError('Reviewed integration anchor changed: ' + old[:100])
    return text.replace(old, new, 1)


def classify(path, base_sha, upstream_sha, ancestor_sha, base, upstream, ancestor):
    in_base, in_up, in_anc = path in base, path in upstream, path in ancestor
    if in_base and in_up:
        local, remote = blob(base_sha, path), blob(upstream_sha, path)
        prior = blob(ancestor_sha, path) if in_anc else None
        if local == remote:
            return 'keep'
        if prior is None:
            return 'conflict'
        if local == prior:
            return 'upstream'
        if remote == prior:
            return 'keep'
        return 'conflict'
    if in_up and not in_base:
        return 'conflict' if in_anc else 'upstream'
    if in_base and not in_up:
        if not in_anc:
            return 'keep'
        return 'delete' if blob(base_sha, path) == blob(ancestor_sha, path) else 'conflict'
    return 'skip'


def check_syntax(text, path):
    suffix = Path(path).suffix
    try:
        if suffix == '.py':
            compile(text, path, 'exec')
        elif suffix == '.json':
            json.loads(text)
        elif suffix in ('.js', '.cjs', '.mjs'):
            if not text.strip():
                raise ValueError('empty script')
            if shutil.which('node'):
                proc = subprocess.run(['node', '--check', '-'], input=text, capture_output=True, text=True)
                if proc.returncode:
                    raise ValueError(proc.stderr.strip()[:400])
        elif suffix == '.sh':
            if not text.startswith('#!'):
                raise ValueError('missing shebang')
            if shutil.which('sh'):
                proc = subprocess.run(['sh', '-n'], input=text, capture_output=True, text=True)
                if proc.returncode:
                    raise ValueError(proc.stderr.strip()[:400])
    except Exception as exc:
        raise ValueError('Syntax check failed for ' + path + ': ' + exc)


def resolve(base_sha, upstream_sha):
    report = Path('sync-report')
    report.mkdir(exist_ok=True)
    ancestor_sha = git('merge-base', base_sha, upstream_sha).strip()
    base, upstream, ancestor = tree(base_sha), tree(upstream_sha), tree(ancestor_sha)
    base_set, up_set, anc_set = set(base), set(upstream), set(ancestor)

    local_readme = blob(base_sha, 'README.md')
    remote_readme = blob(upstream_sha, 'README.md')
    marker = '\n## COPG-VD\n'
    if local_readme.count(marker) != 1 or not re.search(r'^# COPG-VD\s*$', remote_readme, re.M):
        raise ValueError('README structure changed; manual resolution required')

    local = read_props(blob(base_sha, 'module/module.prop'))
    remote = read_props(blob(upstream_sha, 'module/module.prop'))
    prior = read_props(blob(ancestor_sha, 'module/module.prop'))

    version = re.fullmatch(r'v(\d+)\.(\d+)(?:\.(\d+))?(?:-vd)?', remote.get('version', ''))
    if not version:
        raise ValueError('Unsupported upstream version format')
    normalized = 'v' + '.'.join(part or '0' for part in version.groups())
    if not re.fullmatch(r'v\d+\.\d+\.\d+', local.get('version', '')):
        raise ValueError('Unsupported TOPG version format')
    if tuple(map(int, normalized[1:].split('.'))) < tuple(map(int, local['version'][1:].split('.'))):
        raise ValueError('Refusing a base version downgrade')

    protected = {'id', 'name', 'author', 'support', 'description', 'updateJson'}
    if local.get('id') != 'COPG-VD' or remote.get('id') != 'COPG-VD' or local.get('name') != 'TOPG':
        raise ValueError('Unexpected module identity')
    if not local.get('versionCode', '').isdigit() or not remote.get('versionCode', '').isdigit():
        raise ValueError('Invalid versionCode')

    merged, missing = {}, object()
    for key in dict.fromkeys([*local, *remote]):
        left, right, old = local.get(key, missing), remote.get(key, missing), prior.get(key, missing)
        if key in protected:
            value = left
        elif key == 'version':
            value = normalized
        elif key == 'versionCode':
            value = str(max(int(local[key]), int(remote[key])))
        elif left == right or right == old:
            value = left
        elif left == old:
            value = right
        else:
            raise ValueError('Manual module property resolution required: ' + key)
        if value is not missing:
            merged[key] = value

    Path('README.md').write_text(local_readme.split(marker, 1)[0] + marker + '\n' + remote_readme)
    Path('module/module.prop').write_text(''.join(k + '=' + v + '\n' for k, v in merged.items()))
    run('add', '--', 'README.md', 'module/module.prop')

    conflicts, taken, removed = [], [], []
    for path in sorted(set(base) | set(upstream)):
        if path in IDENTITY:
            continue
        if is_protected(path):
            if path in up_set and path not in base_set:
                run('rm', '-f', '--ignore-unmatch', '--', path)
                removed.append(path)
            continue
        action = classify(path, base_sha, upstream_sha, ancestor_sha, base_set, up_set, anc_set)
        if action == 'upstream':
            run('checkout', upstream_sha, '--', path)
            taken.append(path)
        elif action == 'delete':
            run('rm', '-f', '--ignore-unmatch', '--', path)
            removed.append(path)
        elif action == 'conflict':
            conflicts.append(path)

    for path in sorted(set(base) | set(upstream)):
        if is_vdlu(path) and not is_verifier(path):
            if Path(path).exists():
                run('rm', '-f', '--ignore-unmatch', '--', path)
                removed.append(path)
    for path in sorted(p for p in upstream if is_verifier(p)):
        run('checkout', upstream_sha, '--', path)
        taken.append(path)

    if any(p.startswith('.github/workflows/') for p in base) or Path('.github/workflows').is_dir():
        drop_missing(base_sha, '.github/workflows')
        run('restore', '--source=' + base_sha, '--staged', '--worktree', '--', '.github/workflows')

    if conflicts:
        listing = '\n'.join('  - ' + p for p in sorted(conflicts))
        (report / 'conflicts.txt').write_text(listing + '\n')
        raise ValueError('Changed on both sides, manual review required (' + str(len(conflicts)) + '):\n' + listing)

    for path in taken:
        if Path(path).exists():
            check_syntax(Path(path).read_text(errors='replace'), path)

    unresolved = git('ls-files', '-u').strip()
    if unresolved:
        raise ValueError('Unresolved conflicts remain after TOPG policy:\n' + unresolved[:2000])

    (report / 'upstream-README.md').write_text(remote_readme)
    (report / 'upstream-module.prop').write_text(blob(upstream_sha, 'module/module.prop'))
    (report / 'upstream-workflows.txt').write_text(git('diff', '--name-status', base_sha, upstream_sha, '--', '.github/workflows'))
    (report / 'resolutions.txt').write_text(
        'Workflows: TOPG retained; upstream CI changes require review.\n'
        'README: TOPG introduction/credits retained, upstream documentation refreshed.\n'
        'module.prop: TOPG identity/update channel retained; base version ' + normalized + '.\n'
        'Protected TOPG trees (' + ', '.join(PROTECTED) + ') kept byte-for-byte.\n'
        'VDLU removed except signature verifier and keyring.\n'
        'Upstream files taken (' + str(len(taken)) + '): ' + (', '.join(taken) or 'none') + '\n'
        'Local files removed (' + str(len(removed)) + '): ' + (', '.join(removed) or 'none') + '\n')


if __name__ == '__main__':
    if len(sys.argv) != 3:
        raise SystemExit('Usage: resolve_upstream.py BASE_SHA UPSTREAM_SHA')
    try:
        resolve(sys.argv[1], sys.argv[2])
    except BaseException:
        summary = os.environ.get('GITHUB_STEP_SUMMARY')
        if summary:
            with open(summary, 'a') as out:
                out.write('\nResolver error:\n```\n' + traceback.format_exc()[-3000:] + '```\n')
        raise
