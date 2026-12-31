"""Unit tests for bin/lib/apply_roles.py (run: python3 -m unittest discover -s sreagent-templates/tests -p 'test_*.py')."""

import glob
import os
import sys
import tempfile
import unittest
from unittest import mock

import yaml

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'bin', 'lib'))
import apply_roles  # noqa: E402

SUB = '00000000-0000-0000-0000-000000000001'
UAMI = '00000000-0000-0000-0000-0000000000aa'
BASE_ARGS = ['--uami', UAMI, '--subscription', SUB, '--resource-group', 'rg-demo',
             '--agent', 'demo-agent', '--location', 'eastus2']


def write_roles(roles):
    f = tempfile.NamedTemporaryFile('w', suffix='.yaml', delete=False, encoding='utf-8')
    yaml.safe_dump({'roles': roles}, f)
    f.close()
    return f.name


class ApplyRolesTests(unittest.TestCase):
    def run_roles(self, roles, extra=None):
        path = write_roles(roles)
        self.addCleanup(os.remove, path)
        with mock.patch.object(apply_roles.subprocess, 'run') as run:
            run.return_value = mock.Mock(returncode=0, stdout='')
            rc = apply_roles.main(['--roles-file', path] + (extra or BASE_ARGS))
        return rc, run

    def assert_no_shell(self, run):
        for call in run.call_args_list:
            self.assertIsInstance(call.args[0], list)
            self.assertFalse(call.kwargs.get('shell', False))

    def test_azure_role_passes_literal_argument_list(self):
        scope = f'/subscriptions/{SUB}/resourceGroups/rg-demo'
        rc, run = self.run_roles([{'type': 'azure-role', 'name': 'Reader',
                                   'role_definition_id': 'acdd72a7-3385-48ef-bd42-f606fba81ae7',
                                   'scope': scope}])
        self.assertEqual(rc, 0)
        self.assertEqual(run.call_count, 1)
        self.assert_no_shell(run)
        args = run.call_args.args[0]
        self.assertEqual(args[1:4], ['role', 'assignment', 'create'])
        self.assertEqual(args[args.index('--scope') + 1], scope)

    def test_special_characters_are_rejected_without_running_az(self):
        bad_values = ['x"y', '$(x)', '`x`', 'a && b', 'a | b', 'a\nb', '%PATH%', "a'b"]
        for bad in bad_values:
            for field in ('role_definition_id', 'scope'):
                role = {'type': 'azure-role', 'name': 'r',
                        'role_definition_id': 'acdd72a7-3385-48ef-bd42-f606fba81ae7',
                        'scope': f'/subscriptions/{SUB}'}
                role[field] = bad
                with self.subTest(field=field, value=bad):
                    rc, run = self.run_roles([role])
                    self.assertEqual(rc, 1)
                    run.assert_not_called()

    def test_adx_values_are_validated(self):
        good = {'type': 'adx-principal', 'name': 'adx', 'role': 'Viewer',
                'scope': 'https://mycluster.eastus2.kusto.windows.net/databases/MyDb'}
        rc, run = self.run_roles([good])
        self.assertEqual(rc, 0)
        self.assert_no_shell(run)
        for field, bad in (('role', 'Viewer"x'), ('scope', 'https://c/databases/db$(x)'),
                           ('scope', 'https://c;x/databases/db')):
            role = dict(good, **{field: bad})
            with self.subTest(field=field, value=bad):
                rc, run = self.run_roles([role])
                self.assertEqual(rc, 1)
                run.assert_not_called()

    def test_adx_fallback_is_a_separate_call(self):
        path = write_roles([{'type': 'adx-principal', 'name': 'adx', 'role': 'Viewer',
                             'scope': 'https://c1.kusto.windows.net/databases/db1'}])
        self.addCleanup(os.remove, path)
        with mock.patch.object(apply_roles.subprocess, 'run') as run:
            run.side_effect = [mock.Mock(returncode=1), mock.Mock(returncode=0)]
            self.assertEqual(apply_roles.main(['--roles-file', path] + BASE_ARGS), 0)
        self.assertEqual(run.call_count, 2)
        self.assert_no_shell(run)
        self.assertIn('add-principal', run.call_args_list[1].args[0])

    def test_api_connection_values_are_validated(self):
        rc, run = self.run_roles([{'type': 'api-connection', 'name': 'Teams', 'api': 'teams'}])
        self.assertEqual(rc, 0)
        self.assert_no_shell(run)
        for role in ({'type': 'api-connection', 'name': 'Teams', 'api': 'teams;x'},
                     {'type': 'api-connection', 'name': 'x"y', 'api': 'teams'}):
            with self.subTest(role=role):
                rc, run = self.run_roles([role])
                self.assertEqual(rc, 1)
                run.assert_not_called()

    def test_deploy_context_is_validated(self):
        args = list(BASE_ARGS)
        args[args.index('--resource-group') + 1] = "rg'x"
        rc, run = self.run_roles([], extra=args)
        self.assertEqual(rc, 2)
        run.assert_not_called()

    def test_existing_repo_roles_files_still_validate(self):
        root = os.path.join(HERE, '..')
        files = glob.glob(os.path.join(root, '**', 'roles.yaml'), recursive=True)
        self.assertTrue(files)
        for path in files:
            with self.subTest(path=os.path.relpath(path, root)):
                with mock.patch.object(apply_roles.subprocess, 'run') as run:
                    run.return_value = mock.Mock(returncode=0, stdout='')
                    with mock.patch('builtins.print') as out:
                        rc = apply_roles.main(['--roles-file', path] + BASE_ARGS)
                skipped = [c.args[0] for c in out.call_args_list if c.args and 'SKIPPED' in str(c.args[0])]
                self.assertEqual(rc, 0, skipped)


if __name__ == '__main__':
    unittest.main()
