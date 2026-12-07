import contextlib
import io
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import release


class ReleaseChecksTests(unittest.TestCase):
    def test_build_must_increase_independently_of_version_and_all_history(self):
        manifest = {'latest': {'version': '1.0.0', 'build': 5},
                    'history': [{'version': '0.9.0', 'build': 7}]}
        for version, build in [('2.0.0', 1), ('2.0.0', 5), ('2.0.0', 7), ('0.9.0', 8)]:
            with self.assertRaises(ValueError):
                release.validate_release_target(version, build, '1.0.0', 6, manifest, True)
        release.validate_release_target('2.0.0', 8, '1.0.0', 6, manifest, True)

    def test_same_build_is_only_for_explicit_same_version_retry(self):
        manifest = {'latest': {'version': '1.0.0', 'build': 1}}
        release.validate_release_target('1.0.1', 2, '1.0.1', 2, manifest, True)
        for version, explicit in [('1.0.2', True), ('1.0.1', False)]:
            with self.assertRaises(ValueError):
                release.validate_release_target(version, 2, '1.0.1', 2, manifest, explicit)

    def fixture(self, directory, *, suffix=''):
        root = Path(directory)
        (root / 'lib/core/config').mkdir(parents=True)
        (root / 'pubspec.yaml').write_text('version: 1.0.0+1\n', encoding='utf-8')
        (root / 'lib/core/config/app_config.dart').write_text(
            "static const appVersion = '1.0.0';\nstatic const appBuild = 1;\n", encoding='utf-8')
        (root / 'LICENSE').write_text('license', encoding='utf-8')
        release.write_json(root / 'version.json', {'latest': {'version': '1.0.0', 'build': 1}})
        release.write_json(root / 'release_config.json', {
            'repo': 'example/project', 'branch': 'main', 'name': 'Test',
            'asset_prefix': 'mlink', 'windows_exe': 'code.exe', 'installer': 'installer.iss'})
        asset = '1.0.1' + suffix
        out = root / f'build/releases/{asset}+2'
        out.mkdir(parents=True)
        files = [out / f'mlink-setup-{asset}.exe', out / f'mlink-windows-{asset}.zip']
        for file in files:
            file.write_bytes(b'artifact')
        return root, out, files

    def invoke(self, root, *, publish=False, build=False, extra=(),
               fail_upload=False, manifest_dirty=False, remote_head='abc'):
        calls = []

        def command(*args, **kwargs):
            calls.append(args)
            if args[0] == 'flutter':
                self.assertEqual(args, ('flutter', 'build', 'windows', '--release'))
                bundle = root / 'build/windows/x64/runner/Release'
                bundle.mkdir(parents=True)
                for name in ('code.exe', 'flutter_windows.dll'):
                    (bundle / name).write_bytes(b'binary')
                return
            if args[:3] == ('git', 'branch', '--show-current'):
                return 'main'
            if args[:3] == ('git', 'status', '--porcelain'):
                self.assertEqual(args[3:], ('--', 'version.json'))
                return ' M version.json' if manifest_dirty else ''
            if args[:2] == ('git', 'ls-remote'):
                return f'{remote_head} refs/heads/main'
            if args[:3] == ('git', 'rev-parse', 'HEAD'):
                return 'abc'
            if args[:3] == ('git', 'remote', 'get-url'):
                return 'https://github.com/example/project.git'
            if fail_upload and args[:3] == ('gh', 'release', 'upload'):
                raise subprocess.CalledProcessError(1, args)
            return '' if kwargs.get('capture') else None

        args = ['--version', '1.0.1', '--build', '2', *extra]
        if not build:
            args.append('--skip-build')
        if publish:
            args.extend(['--notes', 'test'])
        else:
            args.append('--local-only')
        with patch.object(release, 'ROOT', root), \
             patch.object(release.sys, 'platform', 'win32'), \
             patch.object(release, 'flutter_executable', return_value='flutter'), \
             patch.object(release, 'compiler', return_value='iscc'), \
             patch.object(release.shutil, 'which', return_value='gh'), \
             patch.object(release, 'run', side_effect=command), \
             patch.object(release.subprocess, 'run') as probe, \
             contextlib.redirect_stdout(io.StringIO()):
            probe.return_value.returncode = 1
            if fail_upload or manifest_dirty or (publish and remote_head != 'abc' and '--no-push' not in extra):
                with self.assertRaises((ValueError, subprocess.CalledProcessError)):
                    release.main(args)
            else:
                release.main(args)
        return calls

    def test_reuse_needs_no_flutter_git_metadata_or_notes_locally(self):
        with tempfile.TemporaryDirectory() as directory:
            root, out, _ = self.fixture(directory)
            self.assertEqual(self.invoke(root), [])
            self.assertFalse((out / 'artifacts.json').exists())
            self.assertIn('1.0.1+2', (root / 'pubspec.yaml').read_text())
            self.assertIn("appVersion = '1.0.1'", (root / 'lib/core/config/app_config.dart').read_text())
            self.assertEqual(release.read_json(root / 'version.json')['latest']['build'], 1)

    def test_one_command_builds_packages_and_only_pushes_manifest(self):
        with tempfile.TemporaryDirectory() as directory:
            root, out, _ = self.fixture(directory)
            calls = self.invoke(root, publish=True, build=True)
            self.assertEqual([call for call in calls if call[0] == 'flutter'],
                             [('flutter', 'build', 'windows', '--release')])
            self.assertFalse((out / 'artifacts.json').exists())
            self.assertTrue((out / 'SHA256SUMS.txt').is_file())
            with release.zipfile.ZipFile(out / 'mlink-windows-1.0.1.zip') as archive:
                self.assertEqual(set(archive.namelist()), {'code.exe', 'flutter_windows.dll', 'LICENSE'})
            create = next(call for call in calls if call[:3] == ('gh', 'release', 'create'))
            self.assertIn('--draft', create)
            upload = next(call for call in calls if call[:3] == ('gh', 'release', 'upload'))
            edit = next(call for call in calls if call[:3] == ('gh', 'release', 'edit'))
            self.assertLess(calls.index(create), calls.index(upload))
            self.assertLess(calls.index(upload), calls.index(edit))
            self.assertIn(('git', 'commit', '--only', '-m', 'chore: update manifest to v1.0.1', '--', 'version.json'), calls)
            self.assertIn(('git', 'push', 'origin', 'HEAD:refs/heads/main'), calls)
            self.assertEqual(release.read_json(root / 'version.json')['latest']['build'], 2)

    def test_upload_failure_keeps_manifest_and_draft(self):
        with tempfile.TemporaryDirectory() as directory:
            root, _, _ = self.fixture(directory)
            before = (root / 'version.json').read_bytes()
            calls = self.invoke(root, publish=True, fail_upload=True)
            self.assertEqual((root / 'version.json').read_bytes(), before)
            self.assertFalse(any(call[:3] == ('gh', 'release', 'edit') for call in calls))
            self.assertFalse(any(call[:2] == ('git', 'commit') for call in calls))

    def test_beta_does_not_write_or_push_stable_manifest(self):
        with tempfile.TemporaryDirectory() as directory:
            root, _, _ = self.fixture(directory, suffix='-beta')
            before = (root / 'version.json').read_bytes()
            calls = self.invoke(root, publish=True, extra=['--beta'])
            self.assertEqual((root / 'version.json').read_bytes(), before)
            self.assertTrue(any('--prerelease' in call for call in calls))
            self.assertFalse(any(call[:2] == ('git', 'push') for call in calls))

    def test_manifest_changes_and_unpushed_commits_block_before_upload(self):
        for options in ({'manifest_dirty': True}, {'remote_head': 'different'}):
            with self.subTest(options=options), tempfile.TemporaryDirectory() as directory:
                root, _, _ = self.fixture(directory)
                calls = self.invoke(root, publish=True, **options)
                self.assertFalse(any(call[:3] == ('gh', 'release', 'create') for call in calls))
                self.assertIn('1.0.0+1', (root / 'pubspec.yaml').read_text())

    def test_no_push_allows_local_commits_without_pushing_them(self):
        with tempfile.TemporaryDirectory() as directory:
            root, _, _ = self.fixture(directory)
            calls = self.invoke(root, publish=True, extra=['--no-push', '--skip-checks'], remote_head='different')
            self.assertEqual(release.read_json(root / 'version.json')['latest']['build'], 2)
            self.assertFalse(any(call[:2] in (('git', 'push'), ('git', 'commit')) for call in calls))

    def test_reuse_rejects_missing_or_empty_artifact(self):
        with tempfile.TemporaryDirectory() as directory:
            _, _, files = self.fixture(directory)
            files[0].write_bytes(b'')
            with self.assertRaises(ValueError):
                release.verify_artifacts({'windows': files[0]})
            with self.assertRaises(ValueError):
                release.verify_artifacts({'windows': files[0].with_name('missing.exe')})

    def test_dry_run_rejects_higher_version_with_same_build_without_commands(self):
        with patch.object(release, 'run', side_effect=AssertionError('unexpected command')):
            with self.assertRaises(ValueError):
                release.main(['--version', '99.0.0', '--build', '1', '--dry-run'])


if __name__ == '__main__':
    unittest.main()
