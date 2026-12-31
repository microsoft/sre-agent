"""Tests for recipe, secrets and export input handling (run: python3 -m unittest discover -s sreagent-templates/tests -p 'test_*.py').

Shell functions and blocks are lifted out of the scripts and run with stubs, so
nothing here signs in or reaches the network.
"""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

import yaml

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
WINDOWS = os.name == 'nt'
PWSH = shutil.which('pwsh')
MIXED_TEXT = 'it\'s \'\'\' "quoted" \\ back\\slash $HOME and `tick`\nsecond line'
OUTSIDE_TEXT = 'text kept outside the recipe'


def find_bash():
    if WINDOWS:
        # System32\bash.exe starts WSL, so look for Git Bash.
        for base in filter(None, (os.environ.get('ProgramFiles'), os.environ.get('LOCALAPPDATA', '') + '\\Programs')):
            path = os.path.join(base, 'Git', 'bin', 'bash.exe')
            if os.path.isfile(path):
                return path
        return None
    return shutil.which('bash')


BASH = find_bash()
HAS_BASH = bool(BASH and shutil.which('jq'))


def posix(path):
    return path.replace('\\', '/')


def source(rel):
    with open(os.path.join(ROOT, *rel.split('/')), encoding='utf-8') as f:
        return f.read()


def functions(rel, *names):
    """Return the named top-level functions; a missing one is left out."""
    text = source(rel)
    pattern = r'^function %s \{.*?^\}$' if rel.endswith('.ps1') else r'^%s\(\) \{.*?^\}$'
    found = (re.search(pattern % re.escape(name), text, re.M | re.S) for name in names)
    return '\n'.join(m.group(0) for m in found if m) + '\n'


def section(rel, start, end):
    text = source(rel)
    first = text.index(start)
    return text[first:text.index(end, first)]


class ScriptTestCase(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = os.path.realpath(tmp.name)
        self.recipe = os.path.join(self.tmp, 'recipe')
        self.write('recipe/agent.json', json.dumps({
            'name': 'demo-agent', 'location': 'eastus2', 'resourceGroup': 'rg-demo',
            'subscription': '00000000-0000-0000-0000-000000000001'}))

    def write(self, rel, text):
        path = os.path.join(self.tmp, *rel.split('/'))
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'w', encoding='utf-8', newline='\n') as f:
            f.write(text)
        return path

    def read(self, rel):
        with open(os.path.join(self.tmp, *rel.split('/')), encoding='utf-8') as f:
            return f.read()

    def link_outside_dir(self, rel):
        """Link a recipe path to a directory outside the recipe; returns False if unsupported."""
        target = os.path.join(self.tmp, 'outside')
        link = os.path.join(self.tmp, *rel.split('/'))
        os.makedirs(os.path.dirname(link), exist_ok=True)
        try:
            os.symlink(target, link, target_is_directory=True)
        except OSError:
            if not WINDOWS:
                return False
            import _winapi
            _winapi.CreateJunction(target, link)
        return True

    def run_process(self, args, env=None, cwd=None):
        return subprocess.run(args, env=dict(os.environ, **(env or {})), cwd=cwd or self.tmp,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, stdin=subprocess.DEVNULL,
                              encoding='utf-8', errors='replace', timeout=300)

    def bash(self, script, env=None):
        prelude = 'set -euo pipefail\n'
        if WINDOWS:
            prelude += ('jq() { command jq.exe -b "$@"; }; export -f jq\n'
                        'python3() { "$TEST_PYTHON" "$@"; }; export -f python3\n')
        path = self.write('run.sh', prelude + script)
        return self.run_process([BASH, posix(path)], dict(env or {}, TEST_PYTHON=posix(sys.executable)))

    def pwsh(self, script, env=None):
        path = self.write('run.ps1', "$ErrorActionPreference = 'Stop'\n" + script)
        return self.run_process([PWSH, '-NoProfile', '-File', path], env)

    def shells(self):
        return [name for name, present in (('bash', HAS_BASH), ('pwsh', PWSH)) if present]

    def assemble(self, shell):
        """Assemble the recipe; returns the process and every string in the output files."""
        out = os.path.join(self.tmp, 'out')
        shutil.rmtree(out, ignore_errors=True)
        os.makedirs(out)
        if shell == 'bash':
            result = self.bash('bash "$SCRIPT" "$RECIPE" --output "$OUT"\n', {
                'SCRIPT': posix(os.path.join(ROOT, 'bicep', 'assemble-agent.sh')),
                'RECIPE': posix(self.recipe), 'OUT': posix(os.path.join(out, 'demo'))})
        else:
            result = self.run_process([PWSH, '-NoProfile', '-File', os.path.join(ROOT, 'bicep', 'Assemble-Agent.ps1'),
                                       '-ConfigDir', self.recipe, '-Output', os.path.join(out, 'demo')])
        strings = []

        def collect(node):
            if isinstance(node, str):
                strings.append(node)
            elif isinstance(node, (list, dict)):
                for child in (node.values() if isinstance(node, dict) else node):
                    collect(child)

        for name in sorted(os.listdir(out)):
            text = self.read('out/' + name)
            if text.strip():
                collect(json.loads(text))
        return result, strings

    def write_skill(self, content, name='x'):
        self.write('recipe/config/skills/%s.yaml' % name, yaml.safe_dump(
            {'metadata': {'name': 'demo-skill', 'description': MIXED_TEXT}, 'spec': {'skillContent': content}}))


@unittest.skipUnless(HAS_BASH or PWSH, 'needs bash with jq, or pwsh')
class FileReferenceTests(ScriptTestCase):
    def test_reference_inside_the_recipe_is_inlined(self):
        self.write('recipe/config/skills/x.md', 'skill body')
        self.write_skill('skills/x.md')
        for shell in self.shells():
            with self.subTest(shell=shell):
                result, strings = self.assemble(shell)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn('skill body', strings)

    def test_missing_file_leaves_the_reference_unchanged(self):
        self.write_skill('skills/absent.md')
        for shell in self.shells():
            with self.subTest(shell=shell):
                result, strings = self.assemble(shell)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn('skills/absent.md', strings)

    def test_mixed_text_and_file_names_round_trip(self):
        name = "it's $HOME"
        self.write('recipe/config/skills/%s.md' % name, MIXED_TEXT + ' in a file')
        self.write_skill('skills/%s.md' % name, name)
        for shell in self.shells():
            with self.subTest(shell=shell):
                result, strings = self.assemble(shell)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(MIXED_TEXT, strings)
                self.assertIn(MIXED_TEXT + ' in a file', strings)

    def test_reference_outside_the_recipe_stops_assembly(self):
        outside = self.write('outside/x.md', OUTSIDE_TEXT)
        self.write('x.md', OUTSIDE_TEXT)
        references = ['_file:' + outside, '_file:../x.md', '_file:../absent.md', 'skills/../../../x.md']
        if self.link_outside_dir('recipe/config/skills/linked'):
            references += ['skills/linked/x.md', '_file:config/skills/linked/x.md']
        for reference in references:
            self.write_skill(reference)
            for shell in self.shells():
                with self.subTest(shell=shell, reference=reference):
                    result, strings = self.assemble(shell)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn('file reference', result.stderr)
                    self.assertEqual(strings, [])
                    self.assertNotIn(OUTSIDE_TEXT, result.stdout + result.stderr)

    def test_recipe_dir_is_recorded_only_for_local_paths(self):
        for entry, expected in (({'filename': 'a.txt', 'content': 'a'}, False),
                                ({'filename': 'a.txt', 'localPath': 'docs/a.txt'}, True)):
            self.write('recipe/data/knowledge.json', json.dumps([entry]))
            for shell in self.shells():
                with self.subTest(shell=shell, entry=entry):
                    result, _ = self.assemble(shell)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    extras = json.loads(self.read('out/demo.extras.json'))
                    self.assertEqual('recipeDir' in extras, expected)
                    if expected:
                        self.assertTrue(os.path.isabs(extras['recipeDir']))
                        self.assertTrue(os.path.samefile(extras['recipeDir'], self.recipe))


class SecretsLoaderTests(ScriptTestCase):
    def load(self, shell, text):
        """Run a loader on a secrets file; returns its log and the resulting environment."""
        secrets = self.write('secrets.env', text)
        env = {'SECRETS': secrets if shell == 'pwsh' else posix(secrets), 'ENV_OUT': os.path.join(self.tmp, 'env.json')}
        if shell == 'bash':
            block = section('bicep/assemble-agent.sh', '# ── Load secrets into env vars', '# ── Helper: resolve file references')
            result = self.bash(
                '_log() { echo "$*"; }; _info() { echo "$*"; }\nREAL_PYTHON=$(type -P python3 || true)\n' + block +
                '\n"${TEST_PYTHON:-$REAL_PYTHON}" -c \'\nimport json, os, sys\n'
                'json.dump(dict(os.environ), open(sys.argv[1], "w"))\n\' "$ENV_OUT"\n', env)
        else:
            block = section('bicep/Assemble-Agent.ps1', '# ── Load secrets into environment', '# ── Helper: resolve file references')
            result = self.pwsh(
                'function Write-Log { Write-Host "$args" }; function Write-Info { Write-Host "$args" }\n'
                '$out = $env:ENV_OUT; $Secrets = $env:SECRETS\n' + block +
                "\n[IO.File]::WriteAllText($out, ([Environment]::GetEnvironmentVariables('Process') | ConvertTo-Json))\n", env)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout + result.stderr, json.loads(self.read('env.json'))

    @unittest.skipUnless(HAS_BASH, 'needs bash and jq')
    def test_bash_values_load_literally(self):
        log, env = self.load('bash', '\n'.join([
            '# comment', '', 'PLAIN_KEY=v=1', 'DOUBLE_KEY="two words"', "SINGLE_KEY='two words'",
            'export EXPORTED_KEY=v', 'value=lowercase', 'CR_KEY=v\r', 'ONE_QUOTE="', 'MIXED_KEY="v\'',
            'DOLLAR_KEY=$HOME\\n',
            'not-a-key=hidden-text', 'hidden-text', 'LAST_KEY=end']))
        expected = {'PLAIN_KEY': 'v=1', 'DOUBLE_KEY': 'two words', 'SINGLE_KEY': 'two words', 'EXPORTED_KEY': 'v',
                    'CR_KEY': 'v', 'ONE_QUOTE': '"', 'MIXED_KEY': '"v\'', 'DOLLAR_KEY': '$HOME\\n',
                    'LAST_KEY': 'end'}
        self.assertEqual({key: env.get(key) for key in expected}, expected)
        # Windows reports environment names in upper case.
        self.assertEqual(env.get('VALUE' if WINDOWS else 'value'), 'lowercase')
        self.assertFalse('not-a-key' in env)
        self.assertEqual(log.count('WARN'), 2)
        self.assertNotIn('hidden-text', log)

    @unittest.skipUnless(HAS_BASH, 'needs bash and jq')
    def test_bash_values_are_not_run(self):
        marker = os.path.join(self.tmp, 'marker')
        expected = {'SUBST_KEY': '$(touch %s)' % posix(marker), 'TICK_KEY': '`touch %s`' % posix(marker)}
        _, env = self.load('bash', ''.join('%s="%s"\n' % item for item in expected.items()))
        self.assertFalse(os.path.exists(marker))
        self.assertEqual({key: env.get(key) for key in expected}, expected)

    def check_reserved_names(self, shell, names):
        log, env = self.load(shell, ''.join('%s=hidden-text\n' % name for name in names) + 'NORMAL_KEY=v\n')
        self.assertEqual(env.get('NORMAL_KEY'), 'v')
        self.assertEqual([key for key in env if env[key] == 'hidden-text'], [])
        self.assertNotIn('hidden-text', log)
        for name in names:
            self.assertIn(name, log)

    @unittest.skipUnless(HAS_BASH, 'needs bash and jq')
    def test_bash_skips_reserved_names(self):
        self.check_reserved_names('bash', ['PYTHONPATH', 'LD_PRELOAD', 'PATH', 'path', 'ComSpec'])

    @unittest.skipUnless(PWSH, 'needs pwsh')
    def test_pwsh_skips_reserved_names(self):
        self.check_reserved_names('pwsh', ['PYTHONPATH', 'LD_PRELOAD', 'PATH', 'path', 'comspec'])

    @unittest.skipUnless(PWSH, 'needs pwsh')
    def test_pwsh_skips_invalid_keys(self):
        log, env = self.load('pwsh', 'not-a-key=hidden-text\nNORMAL_KEY=$HOME\n')
        self.assertEqual(env.get('NORMAL_KEY'), '$HOME')
        self.assertEqual([key for key in env if env[key] == 'hidden-text'], [])
        self.assertNotIn('hidden-text', log)

    @unittest.skipUnless(HAS_BASH, 'needs bash and jq')
    def test_secrets_do_not_change_the_output_location(self):
        other = os.path.join(self.tmp, 'other.json')
        self.write('recipe/connectors.secrets.env', 'EXTRAS_FILE=%s\n' % posix(other))
        result, _ = self.assemble('bash')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(os.path.exists(other))
        self.assertTrue(os.path.isfile(os.path.join(self.tmp, 'out', 'demo.extras.json')))


class ApplyExtrasTests(ScriptTestCase):
    def upload_files(self, shell, path):
        """Stage one file with a private temp dir; the stubs record any token or network call."""
        shutil.rmtree(os.path.join(self.tmp, 'stage'), ignore_errors=True)
        os.makedirs(os.path.join(self.tmp, 'stage'))
        stage = os.path.join(self.tmp, 'stage')
        called = os.path.join(self.tmp, 'called')
        if os.path.exists(called):
            os.remove(called)
        files = json.dumps([{'path': 'ok.md', 'content': 'x'}, {'path': path, 'content': 'x'}], ensure_ascii=False)
        if shell == 'bash':
            return self.bash(
                functions('bicep/apply-extras.sh', 'is_safe_upload_path', 'dataplane_upload_tarball') +
                'az() { : > "$CALLED"; echo token; }\ncurl() { : > "$CALLED"; }\n'
                'dataplane_upload_tarball demo https://example.invalid "$FILES"\n',
                {'FILES': files, 'TMPDIR': posix(stage), 'CALLED': posix(called)})
        return self.pwsh(
            'function Get-DpToken { Set-Content $env:CALLED x; "token" }\n'
            'function Invoke-RestMethod { Set-Content $env:CALLED x }\n' +
            functions('bicep/Apply-Extras.ps1', 'Test-SafeUploadPath', 'DataPlane-UploadTarball') +
            '$files = @($env:FILES | ConvertFrom-Json)\n'
            'DataPlane-UploadTarball -Label demo -Url https://example.invalid -FilesArray $files\n',
            {'FILES': files, 'TMPDIR': stage, 'TEMP': stage, 'TMP': stage, 'CALLED': called})

    @unittest.skipUnless(HAS_BASH or PWSH, 'needs bash with jq, or pwsh')
    def test_upload_paths_stay_inside_the_stage(self):
        absolute = os.path.join(self.tmp, 'stage', 'abs.md')
        for path in ('../x', 'a/../../x', 'a/..', '', 'null', posix(absolute), '/abs.md', 'a\\b'):
            for shell in self.shells():
                with self.subTest(shell=shell, path=path):
                    result = self.upload_files(shell, path)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("FAILED — demo: file path '%s' must be relative" % path, result.stdout)
                    self.assertFalse(os.path.exists(os.path.join(self.tmp, 'called')))
                    self.assertEqual(os.listdir(os.path.join(self.tmp, 'stage')), [])

    @unittest.skipUnless(HAS_BASH or PWSH, 'needs bash with jq, or pwsh')
    def test_relative_upload_path_is_accepted(self):
        for shell in self.shells():
            with self.subTest(shell=shell):
                result = self.upload_files(shell, 'docs/a..b.md')
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertTrue(os.path.exists(os.path.join(self.tmp, 'called')))
                self.assertNotIn('FAILED', result.stdout)

    @unittest.skipUnless(HAS_BASH or PWSH, 'needs bash with jq, or pwsh')
    def test_knowledge_local_path_stays_inside_the_recipe(self):
        inside = self.write('recipe/docs/in.txt', 'inside')
        outside = self.write('outside/x.txt', OUTSIDE_TEXT)
        paths = ['docs/in.txt', '../outside/x.txt', outside]
        if self.link_outside_dir('recipe/linked'):
            paths.append('linked/x.txt')
        knowledge = [{'filename': 'f%d.txt' % i, 'localPath': path} for i, path in enumerate(paths)]
        locations = {'recorded': ('extras.json', {'recipeDir': self.recipe}), 'beside extras': ('recipe/extras.json', {})}
        for location, (name, extra) in locations.items():
            extras = self.write(name, json.dumps(dict(extra, knowledge=knowledge)))
            for shell in self.shells():
                with self.subTest(shell=shell, location=location):
                    if shell == 'bash':
                        result = self.bash(
                            functions('bicep/apply-extras.sh', 'resolve_recipe_path') +
                            'dataplane_upload_multipart() { echo "UPLOAD $6"; }\n'
                            'DP_TOKEN_AVAILABLE=true AGENT_ENDPOINT=https://example.invalid\n' +
                            section('bicep/apply-extras.sh', '# 4. knowledge', '# 4a-2.'), {'FILE': posix(extras)})
                    else:
                        script = (functions('bicep/Apply-Extras.ps1', 'Resolve-RecipePath') +
                                  section('bicep/Apply-Extras.ps1', '# 4. knowledge', '# 4a-2.'))
                        bicep = os.path.join(ROOT, 'bicep').replace("'", "''")
                        result = self.pwsh(
                            'function DataPlane-UploadMultipart { param($Label, $Url, $Filename, $Mime, $Trigger, $SrcPath)\n'
                            '  Write-Host "UPLOAD $SrcPath" }\n'
                            '$DpTokenAvailable = $true; $AgentEndpoint = "https://example.invalid"\n'
                            '$ExtrasFile = $env:FILE; $extras = Get-Content -Raw $ExtrasFile | ConvertFrom-Json\n' +
                            script.replace('$PSScriptRoot', "'%s'" % bicep), {'FILE': extras})
                    self.assertEqual(result.returncode, 0, result.stderr)
                    uploads = [line[7:] for line in result.stdout.splitlines() if line.startswith('UPLOAD ')]
                    self.assertEqual(len(uploads), 1, result.stdout)
                    self.assertTrue(os.path.samefile(uploads[0], inside))
                    self.assertEqual(result.stdout.count('localPath not accepted'), len(paths) - 1)


class ExportTests(ScriptTestCase):
    CONNECTORS = [
        {'name': 'first', 'properties': {'dataSource': 'Url=x;BearerToken=one\nEXTRA_KEY=1;Mode=y'}},
        {'name': 'second', 'properties': {'extendedProperties': {'bearerToken': 'two\nEXTRA_KEY=2'}}},
        {'name': 'third', 'properties': {'dataSource': 'BearerToken=three;Mode=y',
                                         'extendedProperties': {}}},
    ]

    def check_secrets(self, result):
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = self.read('connectors.secrets.env').splitlines()
        self.assertEqual([line for line in lines if line and not line.startswith('#')], ['THIRD_BEARER_TOKEN=three'])
        notes = result.stdout.split('CLEAN')[0]
        self.assertEqual(notes.count('line break'), 2)
        self.assertNotIn('EXTRA_KEY', result.stdout)
        self.assertIn('FIRST_BEARER_TOKEN', result.stdout)

    @unittest.skipUnless(HAS_BASH, 'needs bash and jq')
    def test_bash_token_with_a_line_break_is_not_written(self):
        result = self.bash(
            'MANUAL_ACTIONS=(); CONNECTOR_COUNT=3; : > "$SECRETS_ENV"\n' +
            section('bin/export-agent.sh', '# Process connectors: extract secrets', '# Sanitize anything remaining') +
            '\nprintf "%s\\n" "${MANUAL_ACTIONS[@]+"${MANUAL_ACTIONS[@]}"}"\necho CLEAN "$CONNECTORS_CLEAN"\n',
            {'CONNECTORS': json.dumps(self.CONNECTORS), 'SECRETS_ENV': posix(os.path.join(self.tmp, 'connectors.secrets.env'))})
        self.check_secrets(result)

    @unittest.skipUnless(PWSH and shutil.which('jq'), 'needs pwsh and jq')
    def test_pwsh_token_with_a_line_break_is_not_written(self):
        result = self.pwsh(
            '. $env:INVOKE_JQ\nfunction _warn { Write-Host "$args" }\n'
            '$CONNECTORS = $env:CONNECTORS; $CONNECTOR_COUNT = 3\n' +
            section('bin/ps/Export-Agent.ps1', '$secretLines = @(', '$CONNECTORS_CLEAN = Invoke-Sanitize') +
            '\nSet-Content -Path $env:OUT -Value $secretLines\nWrite-Host CLEAN $CONNECTORS_CLEAN\n',
            {'INVOKE_JQ': os.path.join(ROOT, 'bin', 'ps', 'Invoke-Jq.ps1'), 'CONNECTORS': json.dumps(self.CONNECTORS),
             'OUT': os.path.join(self.tmp, 'connectors.secrets.env')})
        self.check_secrets(result)

    @unittest.skipUnless(HAS_BASH, 'needs bash and jq')
    def test_platform_names_and_export_paths_are_data(self):
        export = os.path.join(self.tmp, "it's $HOME")
        os.makedirs(os.path.join(export, 'automations', 'incident-platforms', 'a'))
        spec = {'platformType': 'PagerDuty'}
        platforms = [{'name': name, 'spec': spec} for name in ('good.name', '../escaped', 'a/b', '..')]
        result = self.bash(
            'MANUAL_ACTIONS=(); PYTHON=python3\n_log() { :; }; _warn() { :; }\n' +
            functions('bin/export-agent.sh', 'json2yaml', 'set_connection_key', 'has_connection_key') +
            section('bin/export-agent.sh', '# Incident platforms → YAML (automations/)', '# Repos → YAML') +
            '\nprintf "%s\\n" "${MANUAL_ACTIONS[@]+"${MANUAL_ACTIONS[@]}"}"\n',
            {'EXPORT_DIR': posix(export), 'INCIDENT_PLATFORMS': json.dumps(platforms)})
        self.assertEqual(result.returncode, 0, result.stderr)
        written = [name for _, _, names in os.walk(self.tmp) for name in names if name.endswith('.yaml')]
        self.assertEqual(written, ['good.name.yaml'])
        self.assertEqual(result.stdout.count('invalid export name'), 3)
        with open(os.path.join(export, 'automations', 'incident-platforms', 'good.name.yaml'), encoding='utf-8') as f:
            self.assertEqual(yaml.safe_load(f)['spec']['connectionKey'], '${PAGERDUTY_API_KEY}')

    @unittest.skipUnless(HAS_BASH, 'needs bash and jq')
    def test_connection_key_override_is_stored_literally(self):
        self.write('automations/incident-platforms/demo.yaml', 'spec:\n  platformType: PagerDuty\n')
        result = self.bash(
            'PYTHON=python3\n_log() { :; }\n' + functions('bin/export-agent.sh', 'set_connection_key') +
            'key=connectionKey\ncase "$key" in\n' +
            section('bin/export-agent.sh', '      pagerdutyApiKey|servicenowApiKey|connectionKey)', '      *)\n') + 'esac\n',
            {'EXPORT_DIR': posix(self.tmp), 'val': MIXED_TEXT})
        self.assertEqual(result.returncode, 0, result.stderr)
        stored = yaml.safe_load(self.read('automations/incident-platforms/demo.yaml'))
        self.assertEqual(stored['spec']['connectionKey'], MIXED_TEXT)


if __name__ == '__main__':
    unittest.main()
