#!/usr/bin/env python3
"""Apply the UAMI role assignments and connector setup declared in a recipe's roles.yaml.

Shared by bin/deploy.sh and bin/ps/Deploy-Agent.ps1.

Every value from roles.yaml and from the deploy context is validated against the
expected Azure format, and the Azure CLI is always invoked with an argument list
(never through a shell), so recipe values are passed to az as literal arguments.
"""

import argparse
import json
import re
import shlex
import shutil
import subprocess
import sys

try:
    import yaml
except ImportError:  # pragma: no cover - reported by the calling script
    print('  Could not process roles.yaml (python3 + pyyaml required)')
    sys.exit(1)

GUID = r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
GUID_RE = re.compile(rf'^{GUID}$')
ROLE_DEF_ID_RE = re.compile(
    rf'^(/subscriptions/{GUID})?/providers/Microsoft\.Authorization/roleDefinitions/{GUID}$', re.IGNORECASE)
# Built-in role names, for example "Monitoring Reader" or "Log Analytics Reader".
ROLE_NAME_RE = re.compile(r'^[A-Za-z0-9][A-Za-z0-9 ._()-]{0,127}$')
# ARM scope: path segments of letters, digits and . _ ( ) -
SCOPE_RE = re.compile(r'^(/[A-Za-z0-9._()-]+)+$')
RG_RE = re.compile(r'^[A-Za-z0-9._()-]{1,90}$')
AGENT_RE = re.compile(r'^[A-Za-z0-9][A-Za-z0-9-]{0,63}$')
LOCATION_RE = re.compile(r'^[a-z0-9]{1,40}$')
KUSTO_CLUSTER_RE = re.compile(r'^[A-Za-z0-9][A-Za-z0-9.-]{0,252}$')
KUSTO_DB_RE = re.compile(r'^[A-Za-z0-9][A-Za-z0-9 ._-]{0,259}$')
ADX_ROLES = {'Admin', 'Ingestor', 'Monitor', 'User', 'UnrestrictedViewer', 'Viewer'}
API_NAME_RE = re.compile(r'^[A-Za-z0-9_-]{1,80}$')
# Characters a Windows command interpreter treats specially. az on Windows is az.cmd,
# so no argument may contain these even though subprocess is called without a shell.
UNSAFE_CHARS = set('"%&|<>^`$;!\r\n\\\'')


class InvalidValue(ValueError):
    pass


def check(value, pattern, field):
    value = '' if value is None else str(value)
    if not pattern.match(value) or any(c in UNSAFE_CHARS for c in value):
        raise InvalidValue(f'invalid {field}: {value!r}')
    return value


def check_text(value, field, max_len=256):
    value = '' if value is None else str(value)
    if len(value) > max_len or any(c in UNSAFE_CHARS for c in value):
        raise InvalidValue(f'invalid {field}: {value!r}')
    return value


def resolve_az():
    return shutil.which('az') or 'az'


def run_az(args, quiet=False, capture=False):
    """Run az with an argument list; never through a shell."""
    cmd = [resolve_az()] + list(args)
    kwargs = {'shell': False}
    if quiet:
        kwargs['stderr'] = subprocess.DEVNULL
    if capture:
        kwargs['stdout'] = subprocess.PIPE
        kwargs['text'] = True
    try:
        return subprocess.run(cmd, check=False, **kwargs)
    except OSError as exc:
        print(f'    Could not run az: {exc}')
        return subprocess.CompletedProcess(cmd, 1, stdout='')


def display(args):
    return shlex.join(['az'] + list(args))


def grant_azure_role(role, ctx):
    name = role.get('name', 'unnamed')
    print(f'  Granting Azure role: {name}')
    role_id = str(role.get('role_definition_id', '') or '')
    if not (GUID_RE.match(role_id) or ROLE_DEF_ID_RE.match(role_id)):
        check(role_id, ROLE_NAME_RE, 'role_definition_id')
    if any(c in UNSAFE_CHARS for c in role_id):
        raise InvalidValue(f'invalid role_definition_id: {role_id!r}')
    # Recipes may write the deploy subscription as a {{subscription}} placeholder; the
    # substituted value is the already-validated subscription GUID.
    scope = str(role.get('scope', '') or '').replace('{{subscription}}', ctx.subscription)
    scope = check(scope, SCOPE_RE, 'scope')
    args = ['role', 'assignment', 'create',
            '--assignee-object-id', ctx.uami or '<uami-principal-id>',
            '--assignee-principal-type', 'ServicePrincipal',
            '--role', role_id, '--scope', scope]
    print(f'    Command: {display(args)}')
    if ctx.uami:
        run_az(args)
    else:
        print('    SKIPPED - UAMI principal ID not available')


def grant_adx_principal(role, ctx):
    name = role.get('name', 'unnamed')
    scope = str(role.get('scope', '') or '')
    adx_role = str(role.get('role', 'Viewer') or 'Viewer')
    print(f'  Granting ADX role: {name} ({adx_role})')
    if adx_role not in ADX_ROLES:
        raise InvalidValue(f'invalid ADX role: {adx_role!r}')
    parts = scope.split('/databases/')
    if len(parts) != 2 or not ctx.uami:
        print(f'    Run manually after deploy - scope: {scope}')
        return
    cluster_name = check(parts[0].rstrip('/').split('/')[-1], KUSTO_CLUSTER_RE, 'ADX cluster name')
    db = check(parts[1], KUSTO_DB_RE, 'ADX database name')
    assignment = f'sre-agent-{ctx.agent}'
    create = ['kusto', 'database-principal-assignment', 'create',
              '--cluster-name', cluster_name, '--database-name', db,
              '--principal-id', ctx.uami, '--principal-type', 'App', '--role', adx_role,
              '--principal-assignment-name', assignment, '--subscription', ctx.subscription]
    fallback = ['kusto', 'database', 'add-principal',
                '--cluster-name', cluster_name, '--database-name', db,
                '--value', f'name={assignment}', 'type=App', f'app-id={ctx.uami}', f'role={adx_role}']
    if run_az(create, quiet=True).returncode == 0 or run_az(fallback, quiet=True).returncode == 0:
        print(f'    ADX {adx_role} granted on {db}')
    else:
        print('    Could not auto-grant. Run manually:')
        print(f'    {display(fallback)}')


def create_api_connection(role, ctx):
    name = check_text(role.get('name', 'unnamed'), 'connection display name')
    api_name = check(role.get('api', ''), API_NAME_RE, 'api')
    conn_name = f'{ctx.agent}-{api_name}'
    print(f'  Creating API connection: {name} ({api_name})')
    properties = json.dumps({
        'displayName': name,
        'api': {'id': f'/subscriptions/{ctx.subscription}/providers/Microsoft.Web/locations/'
                      f'{ctx.location}/managedApis/{api_name}'},
    }, separators=(',', ':'))
    create = ['resource', 'create', '--resource-group', ctx.resource_group,
              '--resource-type', 'Microsoft.Web/connections', '--name', conn_name,
              '--location', ctx.location, '--properties', properties, '--api-version', '2016-06-01']
    print('    Creating connection resource...')
    if run_az(create).returncode != 0:
        print('    Failed to create connection. Create manually in portal.')
        return
    body = json.dumps({'parameters': [{'parameterName': 'token', 'redirectUrl': 'https://portal.azure.com'}]},
                      separators=(',', ':'))
    consent = ['rest', '--method', 'POST',
               '--url', f'/subscriptions/{ctx.subscription}/resourceGroups/{ctx.resource_group}/providers/'
                        f'Microsoft.Web/connections/{conn_name}/listConsentLinks?api-version=2016-06-01',
               '--body', body, '--query', 'value[0].link', '-o', 'tsv']
    consent_url = (run_az(consent, quiet=True, capture=True).stdout or '').strip()
    if consent_url:
        print('    Connection created. Open this URL to sign in:')
        print(f'    {consent_url}')
    else:
        print('    Connection created. Get consent URL from portal:')
        print(f'    Portal -> Resource Group -> {conn_name} -> Edit API Connection -> Authorize')


def print_lines(text):
    for line in str(text).strip().splitlines():
        print(f'    {line}')


def apply_role(role, ctx):
    rtype = role.get('type', 'manual')
    name = role.get('name', 'unnamed')
    instructions = role.get('instructions', '')
    if rtype == 'azure-role':
        grant_azure_role(role, ctx)
    elif rtype == 'adx-principal':
        grant_adx_principal(role, ctx)
    elif rtype == 'token':
        env_var = role.get('env_var', '')
        print(f'  Token required: {name}')
        if env_var:
            print(f'    Set in connectors.secrets.env: {env_var}=<value>')
        if instructions:
            print_lines(instructions)
    elif rtype == 'manual':
        print(f'  Manual setup required: {name}')
        if instructions:
            print_lines(instructions)
        if ctx.uami:
            print(f'    UAMI principal ID: {ctx.uami}')
    elif rtype == 'api-connection':
        create_api_connection(role, ctx)
    print()


def parse_args(argv):
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--roles-file', required=True)
    p.add_argument('--uami', default='')
    p.add_argument('--subscription', required=True)
    p.add_argument('--resource-group', required=True)
    p.add_argument('--agent', required=True)
    p.add_argument('--location', required=True)
    ctx = p.parse_args(argv)
    if ctx.uami:
        check(ctx.uami, GUID_RE, 'UAMI principal ID')
    check(ctx.subscription, GUID_RE, 'subscription ID')
    check(ctx.resource_group, RG_RE, 'resource group')
    check(ctx.agent, AGENT_RE, 'agent name')
    check(ctx.location, LOCATION_RE, 'location')
    return ctx


def main(argv=None):
    try:
        ctx = parse_args(sys.argv[1:] if argv is None else argv)
    except InvalidValue as exc:
        print(f'  Not processing roles.yaml: {exc}')
        return 2
    with open(ctx.roles_file, encoding='utf-8') as f:
        data = yaml.safe_load(f) or {}
    failed = 0
    for role in (data.get('roles') or []):
        if not isinstance(role, dict):
            continue
        try:
            apply_role(role, ctx)
        except InvalidValue as exc:
            failed += 1
            print(f"    SKIPPED - {exc}. Fix roles.yaml entry '{role.get('name', 'unnamed')}' and rerun.")
            print()
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
