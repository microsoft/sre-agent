<#
.SYNOPSIS
    Reconstruct deploy-ready files from an exported directory layout.

.DESCRIPTION
    Reads the structured directory produced by export-agent.sh and assembles:
      <dir>.parameters.json  — Bicep-deployable (for deploy.sh)
      <dir>.extras.json      — Data-plane config (for apply-extras.sh)

    The directory must contain agent.json. All other files are optional.
    File references in config/ JSONs (paths to .md files) are resolved inline and
    must stay inside the export directory.

.EXAMPLE
    ./Assemble-Agent.ps1 -ConfigDir ./my-agent-export
    ./Assemble-Agent.ps1 -ConfigDir ./my-agent-export -Secrets ./connectors.secrets.env
    ./Assemble-Agent.ps1 -ConfigDir ./my-agent-export -Output /tmp/my-agent

.NOTES
    Prerequisites: jq, python3, PyYAML (pip install pyyaml)
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [Alias("d")]
    [string]$ConfigDir,

    [Alias("o")]
    [string]$Output,

    [Alias("s")]
    [string]$Secrets
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ── Resolve paths ──

$ConfigDir = (Resolve-Path $ConfigDir).Path.TrimEnd([IO.Path]::DirectorySeparatorChar)

if (-not (Test-Path $ConfigDir -PathType Container)) {
    Write-Error "Directory not found: $ConfigDir"
}
if (-not (Test-Path (Join-Path $ConfigDir 'agent.json'))) {
    Write-Error "agent.json not found in $ConfigDir"
}
if (-not (Get-Command jq -ErrorAction SilentlyContinue)) {
    Write-Error "jq is required but not found in PATH"
}

if (-not $Output) { $Output = $ConfigDir }
if (-not $Secrets) { $Secrets = Join-Path $ConfigDir 'connectors.secrets.env' }

$ParamsFile = "${Output}.parameters.json"
$ExtrasFile = "${Output}.extras.json"

function Write-Log  { param([string]$Msg) Write-Host "  $Msg" }
function Write-Info { param([string]$Msg) Write-Host "── $Msg ──" }

# ── Load safe jq wrapper (avoids PS 7.3+ argument mangling) ──
$InvokeJqPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'bin/ps/Invoke-Jq.ps1'
if (-not (Test-Path $InvokeJqPath)) {
    $InvokeJqPath = Join-Path $PSScriptRoot '../bin/ps/Invoke-Jq.ps1'
}
. $InvokeJqPath

# ── Resolve Python executable (python3 on Windows may be a Store stub) ──
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'bin\ps\Check-Prerequisites.ps1')
$Python = Resolve-PythonWithYaml

$AssemblyScratch = (New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) "sre-assemble-$([guid]::NewGuid())")).FullName
try {
function Get-AssemblyTempPath {
    return (Join-Path $AssemblyScratch ([guid]::NewGuid().ToString()))
}

# ── Load secrets into environment variables (for connector token substitution) ──

# Names that change how the shell, interpreters or loaders behave are not settings.
$ReservedEnvNames = @(
    'PATH', 'BASH_ENV', 'ENV', 'SHELLOPTS', 'BASHOPTS', 'IFS', 'PS4', 'PROMPT_COMMAND', 'CDPATH', 'GLOBIGNORE',
    'PERL5LIB', 'PERL5OPT', 'RUBYOPT', 'RUBYLIB', 'NODE_OPTIONS', 'NODE_PATH', 'JQ_LIBRARY_PATH',
    'PSModulePath', 'HOME', 'TMPDIR', 'TEMP', 'TMP', 'ComSpec', 'PATHEXT', 'SystemRoot'
)

if (Test-Path $Secrets -PathType Leaf) {
    Write-Info "Loading secrets from $Secrets"
    foreach ($line in (Get-Content $Secrets)) {
        $line = $line.Trim()
        if ($line -eq '' -or $line.StartsWith('#')) { continue }
        $eqIdx = $line.IndexOf('=')
        if ($eqIdx -gt 0) {
            $key   = $line.Substring(0, $eqIdx)
            $value = $line.Substring($eqIdx + 1)
            if ($key -cnotmatch '\A[A-Za-z_][A-Za-z0-9_]*\z') {
                Write-Log 'WARN: skipped a line of the secrets file with an invalid key'
                continue
            }
            if ($key -in $ReservedEnvNames -or $key -match '^(LD_|DYLD_|PYTHON|BASH_FUNC_)') {
                Write-Log "WARN: skipped reserved name $key in the secrets file"
                continue
            }
            [Environment]::SetEnvironmentVariable($key, $value, 'Process')
        }
    }
}

# ── Helper: resolve file references in JSON ──
# Config JSONs use relative paths like "skills/my-skill.md" for content fields.
# This reads the file and inlines its content. A reference that leaves the recipe
# directory stops assembly; a missing file leaves the string unchanged.

function Resolve-FileRefs {
    param([string]$Json, [string]$BaseDir)

    $pyScript = @'
import json, sys, os

base = os.path.realpath(sys.argv[1])
data = json.load(sys.stdin.buffer)

def read_inside(rel):
    if os.path.isabs(rel):
        raise SystemExit('file reference must be relative to the recipe: ' + rel)
    path = os.path.realpath(os.path.join(base, rel))
    try:
        inside = os.path.commonpath([base, path]) == base
    except ValueError:
        inside = False
    if not inside:
        raise SystemExit('file reference resolves outside the recipe directory: ' + rel)
    if os.path.isfile(path):
        with open(path, encoding='utf-8') as f:
            return f.read()
    return None

def resolve(obj):
    if isinstance(obj, str):
        for prefix in ['skills/', 'subagents/', 'common-prompts/']:
            if obj.startswith(prefix) and obj.endswith(('.md', '.txt')):
                text = read_inside(os.path.join('config', obj))
                if text is not None:
                    return text
        if obj.startswith('_file:'):
            text = read_inside(obj[6:])
            if text is not None:
                return text
        return obj
    elif isinstance(obj, dict):
        return {k: resolve(v) for k, v in obj.items()}
    elif isinstance(obj, list):
        return [resolve(v) for v in obj]
    return obj

print(json.dumps(resolve(data)))
'@

    $pyTmp = Get-AssemblyTempPath
    try {
        Set-Content -Path $pyTmp -Value $pyScript -Encoding UTF8
        $result = $Json | & $Python $pyTmp $BaseDir
        if ($LASTEXITCODE -ne 0 -or -not $result) {
            throw "Could not resolve file references in $BaseDir (exit code $LASTEXITCODE)"
        }
        return $result
    } finally {
        Remove-Item $pyTmp -Force -ErrorAction SilentlyContinue
    }
}

# ── Helper: collect all YAML (or JSON) files from a config subdirectory into a JSON array ──
# Reads from config/ and automations/

function Collect-Config {
    param([string]$Subdir)

    $result = '[]'
    foreach ($base in @((Join-Path $ConfigDir 'config'), (Join-Path $ConfigDir 'automations'))) {
        $full = Join-Path $base $Subdir
        if (-not (Test-Path $full -PathType Container)) { continue }

        $items = '[]'

        # Read YAML files
        # NOTE: Get-ChildItem ignores -Include unless the path has a wildcard or -Recurse
        # is used, so we glob explicitly per extension via -Filter.
        $yamlFiles = @()
        $yamlFiles += Get-ChildItem $full -File -Filter '*.yaml' -ErrorAction SilentlyContinue
        $yamlFiles += Get-ChildItem $full -File -Filter '*.yml'  -ErrorAction SilentlyContinue
        foreach ($f in $yamlFiles) {
            $pyYaml = @'
import sys, yaml, json
with open(sys.argv[1]) as fh:
    data = yaml.safe_load(fh)
print(json.dumps(data))
'@
            try {
                $pyTmp = Get-AssemblyTempPath
                Set-Content -Path $pyTmp -Value $pyYaml -Encoding UTF8
                $item = & $Python $pyTmp $f.FullName 2>$null
                Remove-Item $pyTmp -Force -ErrorAction SilentlyContinue
                if ($LASTEXITCODE -ne 0 -or -not $item) { continue }
                # Use --slurpfile to safely pass JSON without --argjson quoting issues
                $tmpItem = Get-AssemblyTempPath
                Set-Content -Path $tmpItem -Value $item -NoNewline -Encoding UTF8
                $items = $items | Invoke-Jq -Compact -Filter '. + [$i[0]]' -ExtraArgs @('--slurpfile', 'i', $tmpItem)
                Remove-Item $tmpItem -ErrorAction SilentlyContinue
            } catch { continue }
        }

        # Read JSON files (backward compat)
        foreach ($f in (Get-ChildItem $full -File -Filter '*.json' -ErrorAction SilentlyContinue)) {
            try {
                $item = Get-Content $f.FullName -Raw
                $items = @($items, $item) -join "`n" | Invoke-Jq -Compact -Slurp -Filter 'add // []'
                if ($LASTEXITCODE -ne 0) { continue }
            } catch { continue }
        }

        $result = @($result, $items) -join "`n" | Invoke-Jq -Compact -Slurp -Filter 'add // []'
    }
    return ($result | Invoke-Jq -Compact -Filter '[.[] | select((if has("enabled") then .enabled else true end) == true) | del(.enabled)]')
}

# ── Helper: substitute env vars in connector JSON ──

function Resolve-EnvVars {
    param([string]$Json)

    $pyScript = @'
import json, sys, os, re

data = json.load(sys.stdin)

def sub(obj):
    if isinstance(obj, str):
        return re.sub(r'\$\{(\w+)\}', lambda m: os.environ.get(m.group(1), m.group(0)), obj)
    elif isinstance(obj, dict):
        return {k: sub(v) for k, v in obj.items()}
    elif isinstance(obj, list):
        return [sub(v) for v in obj]
    return obj

print(json.dumps(sub(data)))
'@

    try {
        $pyTmp = Get-AssemblyTempPath
        Set-Content -Path $pyTmp -Value $pyScript -Encoding UTF8
        $result = $Json | & $Python $pyTmp 2>$null
        Remove-Item $pyTmp -Force -ErrorAction SilentlyContinue
        if ($LASTEXITCODE -eq 0 -and $result) { return $result }
    } catch {}
    return $Json
}

# ═══════ Read agent.json ═══════

Write-Info 'Reading agent.json'
$agentJson = Get-Content (Join-Path $ConfigDir 'agent.json') -Raw

# Sandbox egress, read from the same .networkConfiguration key assemble-agent.sh uses.
# Properties are probed rather than dereferenced: the script runs under StrictMode and an
# export predating this key would otherwise throw.
$netObj = $null
try { $netObj = ($agentJson | ConvertFrom-Json).networkConfiguration } catch { }
function Get-NetProp {
    param($Obj, [string]$Name, $Default)
    if ($Obj -and $Obj.PSObject.Properties[$Name] -and $null -ne $Obj.$Name) { return $Obj.$Name }
    return $Default
}
$netType = [string](Get-NetProp $netObj 'type' 'unrestricted')
$egressMode = switch ($netType.ToLowerInvariant()) {
    { $_ -in @('vnet', 'azurevnet') } { 'AzureVNet'; break }
    'limited'                         { 'Limited'; break }
    default                           { 'Unrestricted' }
}
$netAllowedHosts      = @(Get-NetProp $netObj 'allowedHosts'            @())
$netAllowedRegistries = @(Get-NetProp $netObj 'allowedRegistries'       @())
$netAllowedCodeRepos  = @(Get-NetProp $netObj 'allowedCodeRepositories' @())
$netAllowMcp   = [bool](Get-NetProp $netObj 'allowHttpMcpServerNetworkAccess' $true)
$netPrivateDns = [bool](Get-NetProp $netObj 'usePrivateDnsResolution'         $false)
$netSubnetId   = [string](Get-NetProp $netObj 'vnetSubnetId'                  '')

$agentName      = $agentJson | jq -r '.identity.agentName'
$agentRg        = $agentJson | jq -r '.identity.resourceGroup'
$agentSub       = $agentJson | Invoke-Jq -Raw -Filter '.identity.subscription // empty'
$agentLoc       = $agentJson | jq -r '.identity.location'
$targetRgs      = $agentJson | Invoke-Jq -Compact -Filter 'if .identity.targetResourceGroups | type == "array" then .identity.targetResourceGroups elif .identity.targetResourceGroups | type == "string" and length > 0 then [.identity.targetResourceGroups | split(",")[] | gsub("^\\s+|\\s+$"; "")] else [] end'
$access         = $agentJson | jq -r '.access.accessLevel'
$action         = $agentJson | jq -r '.access.actionMode'
$toggles        = $agentJson | Invoke-Jq -Compact -Filter '.toggles // {}'
$upgradeChannel = $agentJson | Invoke-Jq -Raw -Filter '.upgradeChannel // "Preview"'
$modelProvider  = $agentJson | Invoke-Jq -Raw -Filter '.defaultModelProvider // "Anthropic"'
if ($modelProvider -in @('Azure OpenAI', 'AzureOpenAI')) {
    $modelProvider = 'MicrosoftFoundry'
}
$monthlyLimit   = $agentJson | Invoke-Jq -Raw -Filter '.monthlyAgentUnitLimit // 10000'
$tags           = $agentJson | Invoke-Jq -Compact -Filter '.tags // {}'
$existingUami   = $agentJson | Invoke-Jq -Raw -Filter '.existingUamiId // empty'
$existingAi     = $agentJson | Invoke-Jq -Raw -Filter '.existingAgentAppInsightsId // empty'
$agent365EnabledText = $agentJson | Invoke-Jq -Raw -Filter '.agent365.enabled // false'
$agentIdentityName = $agentJson | Invoke-Jq -Raw -Filter '.agent365.identityName // empty'
$agentIdentitySponsor = $agentJson | Invoke-Jq -Raw -Filter '.agent365.sponsorObjectId // empty'
$agentIdentityTenant = $agentJson | Invoke-Jq -Raw -Filter '.agent365.tenantId // empty'
$agentUserName = $agentJson | Invoke-Jq -Raw -Filter '.agent365.agentUser.userName // empty'
$agentUserDomain = $agentJson | Invoke-Jq -Raw -Filter '.agent365.agentUser.domain // empty'
$agentUserDisplayName = $agentJson | Invoke-Jq -Raw -Filter '.agent365.agentUser.displayName // empty'

if ($agent365EnabledText -notin @('true', 'false')) {
    throw 'agent365.enabled must be true or false.'
}
$agent365Enabled = $agent365EnabledText -eq 'true'
if ($agent365Enabled) {
    $missing = @()
    if ([string]::IsNullOrWhiteSpace($agentIdentitySponsor)) { $missing += 'agent365.sponsorObjectId' }
    if ([string]::IsNullOrWhiteSpace($agentUserDomain)) { $missing += 'agent365.agentUser.domain' }
    if ($missing.Count -gt 0) {
        throw "Agent 365 identity provisioning requires: $($missing -join ', ')"
    }
}

Write-Log "Agent: $agentName ($agentLoc, $agentRg)"

# ═══════ Read connectors.json ═══════

Write-Info 'Reading connectors.json'
$connectors       = '[]'
$connectorToggles = '{}'
$connFile = Join-Path $ConfigDir 'connectors.json'

if (Test-Path $connFile -PathType Leaf) {
    $rawConn = Resolve-EnvVars (Get-Content $connFile -Raw)
    $isArray = $rawConn | jq -e 'type == "array"' 2>$null
    if ($LASTEXITCODE -eq 0) {
        $connectors = $rawConn
    } else {
        $connectorToggles = $rawConn | Invoke-Jq -Compact -Filter '.toggles // {}'
        $connectors       = $rawConn | Invoke-Jq -Compact -Filter '.connectors // []'
    }
    $connCount = $connectors | jq 'length'
    Write-Log "$connCount connector(s) from connectors.json"

    # Auto-enrich AppInsights connectors: resolve missing appId / armResourceId / resource.name
    # from the connector's dataSource (full ARM resource ID).
    $connArr = @($connectors | ConvertFrom-Json -ErrorAction SilentlyContinue)
    $changed = $false
    foreach ($c in $connArr) {
        if ($null -eq $c -or $null -eq $c.properties) { continue }
        if ($c.properties.dataConnectorType -ne 'AppInsights') { continue }
        $aiId = "$($c.properties.dataSource)"
        if ([string]::IsNullOrWhiteSpace($aiId)) { continue }

        if (-not $c.properties.PSObject.Properties['extendedProperties'] -or $null -eq $c.properties.extendedProperties) {
            $c.properties | Add-Member -NotePropertyName extendedProperties -NotePropertyValue ([pscustomobject]@{}) -Force
        }
        $ep = $c.properties.extendedProperties

        $needsAppId = (-not $ep.PSObject.Properties['appId']) -or [string]::IsNullOrWhiteSpace("$($ep.appId)")
        $needsArm   = (-not $ep.PSObject.Properties['armResourceId']) -or [string]::IsNullOrWhiteSpace("$($ep.armResourceId)")
        $needsName  = (-not $ep.PSObject.Properties['resource']) -or (-not $ep.resource.PSObject.Properties['name']) -or [string]::IsNullOrWhiteSpace("$($ep.resource.name)")

        if ($needsAppId) {
            Write-Log "  resolving AppInsights AppId for connector '$($c.name)'"
            $appId = az resource show --ids $aiId --query 'properties.AppId' -o tsv 2>$null
            if ([string]::IsNullOrWhiteSpace($appId)) {
                Write-Error "Could not resolve AppId for AppInsights resource: $aiId. Ensure UAMI/principal has Reader on this resource."
                exit 1
            }
            $ep | Add-Member -NotePropertyName appId -NotePropertyValue $appId -Force
            $changed = $true
        }
        if ($needsArm) {
            $ep | Add-Member -NotePropertyName armResourceId -NotePropertyValue $aiId -Force
            $changed = $true
        }
        if ($needsName) {
            $resName = ($aiId -split '/')[-1]
            $ep | Add-Member -NotePropertyName resource -NotePropertyValue ([pscustomobject]@{ name = $resName }) -Force
            $changed = $true
        }
    }
    if ($changed) {
        $connectors = ($connArr | ConvertTo-Json -Depth 32 -Compress)
        # Single-element arrays: ConvertTo-Json may emit an object — re-wrap.
        if ($connectors -notmatch '^\s*\[') { $connectors = "[$connectors]" }
        Write-Log 'AppInsights connectors enriched (appId/armResourceId/resource.name auto-resolved)'
    }
}

$totalConn = $connectors | jq 'length'
Write-Log "Total: $totalConn connector(s)"

# ═══════ Read config/ ═══════

Write-Info 'Assembling config/'

# Skills — read JSON, resolve .md file references
$rawSkills = Collect-Config 'skills'
$skills    = Resolve-FileRefs $rawSkills $ConfigDir
Write-Log "skills: $($skills | jq 'length')"

# Subagents — read JSON, resolve .md file references
$rawSubagents = Collect-Config 'subagents'
$subagents    = Resolve-FileRefs $rawSubagents $ConfigDir
Write-Log "subagents: $($subagents | jq 'length')"

# Simple config arrays (no file refs needed)
$tools = Collect-Config 'tools'
Write-Log "tools: $($tools | jq 'length')"

$hooks = Collect-Config 'hooks'
if (($toggles | Invoke-Jq -Raw -Filter '.enableDenyProdDeletesHook == true') -eq 'true') {
    $hasProdDeleteHook = $hooks | Invoke-Jq -Raw -Filter 'any(.[]; (.metadata.name // .name) == "deny-prod-deletes")'
    if ($hasProdDeleteHook -ne 'true') {
        $defaultHookPath = Join-Path $PSScriptRoot 'defaults/hooks/deny-prod-deletes.yaml'
        $defaultHook = & $Python -c 'import json,sys,yaml; print(json.dumps(yaml.safe_load(open(sys.argv[1], encoding=''utf-8''))))' $defaultHookPath
        if ($LASTEXITCODE -ne 0 -or -not $defaultHook) {
            throw "Could not read the default production-deletion hook: $defaultHookPath"
        }
        $defaultHookJson = Get-AssemblyTempPath
        Set-Content -LiteralPath $defaultHookJson -Value $defaultHook -NoNewline -Encoding utf8
        $hooks = $hooks | Invoke-Jq -Compact -Filter '. + [$hook[0]]' -ExtraArgs @('--slurpfile', 'hook', $defaultHookJson)
        Remove-Item -LiteralPath $defaultHookJson
        Write-Log 'enableDenyProdDeletesHook is deprecated; added config hook deny-prod-deletes from defaults. Move it to config/hooks.'
    }
}
Write-Log "hooks: $($hooks | jq 'length')"

$rawPrompts    = Collect-Config 'common-prompts'
$commonPrompts = Resolve-FileRefs $rawPrompts $ConfigDir
Write-Log "common-prompts: $($commonPrompts | jq 'length')"

$scheduledTasks = Collect-Config 'scheduled-tasks'
Write-Log "scheduled-tasks: $($scheduledTasks | jq 'length')"

$incidentFilters = Collect-Config 'incident-filters'
Write-Log "incident-filters: $($incidentFilters | jq 'length')"

$httpTriggers = Collect-Config 'http-triggers'
Write-Log "http-triggers: $($httpTriggers | jq 'length')"

$pluginConfigs = Collect-Config 'plugin-configs'
Write-Log "plugin-configs: $($pluginConfigs | jq 'length')"

$incidentPlatforms = Resolve-EnvVars (Collect-Config 'incident-platforms')
Write-Log "incident-platforms: $($incidentPlatforms | jq 'length')"

$repos = Collect-Config 'repos'
Write-Log "repos: $($repos | jq 'length')"

$toolPermissions = '{}'
$toolPermissionsFile = Join-Path $ConfigDir 'tool-permissions.json'
if (Test-Path $toolPermissionsFile -PathType Leaf) {
    $toolPermissions = Get-Content $toolPermissionsFile -Raw
    Write-Log 'tool-permissions: loaded'
}

$a2a = '{"incoming":[],"outgoing":[]}'
$a2aFile = Join-Path $ConfigDir 'a2a.json'
if (Test-Path $a2aFile -PathType Leaf) {
    $a2a = Resolve-EnvVars (Get-Content $a2aFile -Raw)
    $validA2a = $a2a | jq -e 'type == "object" and ((.incoming // []) | type == "array") and ((.outgoing // []) | type == "array")' 2>$null
    if ($LASTEXITCODE -ne 0) {
        throw "$a2aFile must contain incoming and outgoing arrays"
    }
    Write-Log "a2a: $($a2a | jq '((.incoming // []) | length) + ((.outgoing // []) | length)') connection(s)"
}

$connectorV2 = Collect-Config 'connectorv2'
Write-Log "connectorv2: $($connectorV2 | jq 'length')"

$marketplaces = '[]'
if (Test-Path (Join-Path $ConfigDir 'config/plugins/marketplaces') -PathType Container) {
    $marketplaces = Collect-Config 'plugins/marketplaces'
}
$installations = '[]'
if (Test-Path (Join-Path $ConfigDir 'config/plugins/installations') -PathType Container) {
    $installations = Collect-Config 'plugins/installations'
}

# ═══════ Read data/ ═══════

Write-Info 'Reading data/'

$knowledge      = '[]'
$knowledgeItems = '[]'
$synthKnowledge = '[]'
$synthKnowledgeDir = ''
$repoInstructions = '[]'

$dataDir = Join-Path $ConfigDir 'data'

if (Test-Path (Join-Path $dataDir 'knowledge.json') -PathType Leaf) {
    $knowledge = Get-Content (Join-Path $dataDir 'knowledge.json') -Raw
}
if (Test-Path (Join-Path $dataDir 'knowledge-items.json') -PathType Leaf) {
    $knowledgeItems = Get-Content (Join-Path $dataDir 'knowledge-items.json') -Raw
}
if (Test-Path (Join-Path $dataDir 'synthesized-knowledge.json') -PathType Leaf) {
    $synthKnowledge = Get-Content (Join-Path $dataDir 'synthesized-knowledge.json') -Raw
}
$synthDir = Join-Path $dataDir 'synthesized-knowledge'
if (Test-Path $synthDir -PathType Container) {
    $skFiles = @(Get-ChildItem $synthDir -File -Recurse | Where-Object { -not $_.Name.StartsWith('.') })
    if ($skFiles.Count -gt 0) {
        $synthKnowledgeDir = (Resolve-Path $synthDir).Path
        Write-Log "Found $($skFiles.Count) synthesized knowledge file(s) in data/synthesized-knowledge/"
    }
}
if (Test-Path (Join-Path $dataDir 'repo-instructions.json') -PathType Leaf) {
    $repoInstructions = Get-Content (Join-Path $dataDir 'repo-instructions.json') -Raw
}

# Auto-discover .md files in data/, data/knowledge/, data/session-insights/ → knowledgeItems
# Session insights from a prior agent are made available as knowledge items on the new agent.
$mdFiles = @()
if (Test-Path $dataDir -PathType Container) {
    $mdFiles += Get-ChildItem $dataDir -Filter '*.md' -File -ErrorAction SilentlyContinue
}
$knowledgeSubdir = Join-Path $dataDir 'knowledge'
if (Test-Path $knowledgeSubdir -PathType Container) {
    $mdFiles += Get-ChildItem $knowledgeSubdir -Filter '*.md' -File -ErrorAction SilentlyContinue
}
$insightsSubdir = Join-Path $dataDir 'session-insights'
if (Test-Path $insightsSubdir -PathType Container) {
    $mdFiles += Get-ChildItem $insightsSubdir -Filter '*.md' -File -ErrorAction SilentlyContinue
}

if ($mdFiles.Count -gt 0) {
    Write-Log "Found $($mdFiles.Count) knowledge .md file(s) in data/"
    foreach ($mdf in $mdFiles) {
        $fname   = $mdf.Name
        $content = Get-Content $mdf.FullName -Raw
        # Build JSON item via Python to avoid jq --arg quoting issues with large content
        $tmpContent = Get-AssemblyTempPath
        Set-Content -Path $tmpContent -Value $content -NoNewline -Encoding UTF8
        $pyKnowledge = @'
import json, sys
with open(sys.argv[1]) as f:
    content = f.read()
print(json.dumps({"name": sys.argv[2], "type": "KnowledgeText", "content": content}))
'@
        $pyTmp = Get-AssemblyTempPath
        Set-Content -Path $pyTmp -Value $pyKnowledge -Encoding UTF8
        $item = & $Python $pyTmp $tmpContent $fname 2>$null
        Remove-Item $pyTmp -Force -ErrorAction SilentlyContinue
        Remove-Item $tmpContent -ErrorAction SilentlyContinue
        if ($LASTEXITCODE -eq 0 -and $item) {
            $tmpItem = Get-AssemblyTempPath
            Set-Content -Path $tmpItem -Value $item -NoNewline -Encoding UTF8
            $knowledgeItems = $knowledgeItems | Invoke-Jq -Compact -Filter '. + [$i[0]]' -ExtraArgs @('--slurpfile', 'i', $tmpItem)
            Remove-Item $tmpItem -ErrorAction SilentlyContinue
        }
    }
}

$kLen  = $knowledge      | jq 'length'
$kiLen = $knowledgeItems | jq 'length'
Write-Log "knowledge: $kLen, items: $kiLen"

# ═══════ Write parameters.json (Bicep) ═══════

Write-Info "Writing $ParamsFile"

# Helper: read a property off a PSObject (or hashtable) with a default; works in StrictMode
function Get-Prop {
    param($Obj, [string]$Name, $Default = $null)
    if ($null -eq $Obj) { return $Default }
    if ($Obj -is [System.Collections.IDictionary]) {
        if ($Obj.Contains($Name)) {
            $v = $Obj[$Name]
            if ($null -ne $v) { return $v }
        }
        return $Default
    }
    $p = $Obj.PSObject.Properties[$Name]
    if ($p -and $null -ne $p.Value) { return $p.Value }
    return $Default
}

# Helper: emit an empty object as {} not null when ConvertTo-Json sees an empty PSObject
function Ensure-Obj { param($v) if ($null -eq $v) { return @{} } else { return $v } }

# Helper: emit empty array consistently
function Ensure-Arr { param($v) if ($null -eq $v) { return @() } else { return ,$v } }

# Parse JSON-string vars into native objects
$togglesObj         = ($toggles         | ConvertFrom-Json -ErrorAction SilentlyContinue)
$ctogObj            = ($connectorToggles | ConvertFrom-Json -ErrorAction SilentlyContinue)
$tagsObj            = ($tags            | ConvertFrom-Json -ErrorAction SilentlyContinue)
$targetRgsArr       = @(($targetRgs     | ConvertFrom-Json -ErrorAction SilentlyContinue))
$connectorsArr      = @(($connectors    | ConvertFrom-Json -ErrorAction SilentlyContinue))
$toolsArr           = @(($tools         | ConvertFrom-Json -ErrorAction SilentlyContinue))
$skillsArr          = @(($skills        | ConvertFrom-Json -ErrorAction SilentlyContinue))
$subagentsArr       = @(($subagents     | ConvertFrom-Json -ErrorAction SilentlyContinue))
$commonPromptsArr   = @(($commonPrompts | ConvertFrom-Json -ErrorAction SilentlyContinue))
$pluginConfigsArr   = @(($pluginConfigs | ConvertFrom-Json -ErrorAction SilentlyContinue))

# Filter: connectors going into the Bicep "connectors" array exclude KnowledgeFile (handled by extras)
$bicepConnectors = @($connectorsArr | Where-Object {
    $t = ''
    if ($null -ne $_) { $t = (Get-Prop (Get-Prop $_ 'properties') 'dataConnectorType' '') }
    $t -ne 'KnowledgeFile'
})

# Transform commonPrompts: {metadata, spec} → {name, type, tags, properties}
$commonPromptsArm = @($commonPromptsArr | ForEach-Object {
    [pscustomobject]@{
        name       = (Get-Prop (Get-Prop $_ 'metadata') 'name' (Get-Prop $_ 'name' ''))
        type       = (Get-Prop $_ 'type' 'CommonPrompt')
        tags       = @((Get-Prop $_ 'tags' @()))
        properties = (Ensure-Obj (Get-Prop $_ 'spec' (Get-Prop $_ 'properties' @{})))
    }
})

# Build the parameters object as a hashtable, then ConvertTo-Json (works on Windows + Linux pwsh)
$paramsObj = [ordered]@{
    '$schema'        = 'https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#'
    'contentVersion' = '1.0.0.0'
    'parameters'     = [ordered]@{
        'agentName'                   = @{ value = $agentName }
        'agentResourceGroupName'      = @{ value = $agentRg }
        'location'                    = @{ value = $agentLoc }
        'targetResourceGroups'        = @{ value = $targetRgsArr }
        'accessLevel'                 = @{ value = $access }
        'actionMode'                  = @{ value = $action }
        'upgradeChannel'              = @{ value = $upgradeChannel }
        'defaultModelProvider'        = @{ value = $modelProvider }
        'monthlyAgentUnitLimit'       = @{ value = [int]$monthlyLimit }
        'tags'                        = @{ value = (Ensure-Obj $tagsObj) }
        'existingManagedIdentityId'   = @{ value = $existingUami }
        'existingAgentAppInsightsId'  = @{ value = $existingAi }
        'enableAgent365Identity'      = @{ value = $agent365Enabled }
        'agentIdentityName'           = @{ value = $agentIdentityName }
        'agentIdentitySponsorObjectId'= @{ value = $agentIdentitySponsor }
        'agentIdentityTenantId'       = @{ value = $agentIdentityTenant }
        'agentUserName'               = @{ value = $agentUserName }
        'agentUserDomain'             = @{ value = $agentUserDomain }
        'agentUserDisplayName'        = @{ value = $agentUserDisplayName }
        'enableAppInsightsConnector'  = @{ value = [bool](Get-Prop $ctogObj    'enableAppInsightsConnector'  $false) }
        'appInsightsResourceId'       = @{ value = [string](Get-Prop $ctogObj  'appInsightsResourceId'       '') }
        'appInsightsAppId'            = @{ value = [string](Get-Prop $ctogObj  'appInsightsAppId'            '') }
        'enableLogAnalyticsConnector' = @{ value = [bool](Get-Prop $ctogObj    'enableLogAnalyticsConnector' $false) }
        'lawResourceId'               = @{ value = [string](Get-Prop $ctogObj  'lawResourceId'               '') }
        'enableAzureMonitorConnector' = @{ value = [bool](Get-Prop $ctogObj    'enableAzureMonitorConnector' $false) }
        'azureMonitorLookbackDays'    = @{ value = [int](Get-Prop $ctogObj     'azureMonitorLookbackDays'    7) }
        'enableDailyHealthCheckTask'  = @{ value = [bool](Get-Prop $togglesObj 'enableDailyHealthCheckTask'  $false) }
        'enableDenyProdDeletesHook'   = @{ value = [bool](Get-Prop $togglesObj 'enableDenyProdDeletesHook'   $false) }
        'enableSafetyRulesPrompt'     = @{ value = [bool](Get-Prop $togglesObj 'enableSafetyRulesPrompt'     $false) }
        'enableA2A'                   = @{ value = [bool](Get-Prop $togglesObj 'enableA2A'                    $false) }
        'enableWebhookBridge'         = @{ value = [bool](Get-Prop $togglesObj 'enableWebhookBridge'         $false) }
        'webhookBridgeTriggerUrl'     = @{ value = [string](Get-Prop $togglesObj 'webhookBridgeTriggerUrl'   '') }
        # Sandbox egress. assemble-agent.sh emits all seven of these; without them a
        # PowerShell clone cannot inherit the source's egress at all and deploys with the
        # template default, which is more permissive than a Limited source.
        'egressMode'                  = @{ value = $egressMode }
        'allowedHosts'                = @{ value = $netAllowedHosts }
        'allowedRegistries'           = @{ value = $netAllowedRegistries }
        'allowedCodeRepositories'     = @{ value = $netAllowedCodeRepos }
        'allowHttpMcpServerNetworkAccess' = @{ value = $netAllowMcp }
        'usePrivateDnsResolution'     = @{ value = $netPrivateDns }
        'vnetSubnetId'                = @{ value = $netSubnetId }
        'connectors'                  = @{ value = $bicepConnectors }
        'tools'                       = @{ value = @() }  # deployed via data-plane (apply-extras)
        'skills'                      = @{ value = @() }  # deployed via data-plane (apply-extras)
        'subagents'                   = @{ value = @() }  # deployed via data-plane (apply-extras)
        'scheduledTasks'              = @{ value = @() }
        'incidentFilters'             = @{ value = @() }
        'commonPrompts'               = @{ value = @() }  # deployed via data-plane (apply-extras)
        'pluginConfigs'               = @{ value = @() }  # deployed via data-plane (apply-extras)
    }
}

$paramsObj | ConvertTo-Json -Depth 32 | Out-File -FilePath $ParamsFile -Encoding utf8NoBOM

$paramsSize = (Get-Item $ParamsFile).Length
Write-Log "Wrote $paramsSize bytes"

# ═══════ Write extras.json (data-plane) ═══════

Write-Info "Writing $ExtrasFile"

# Parse extras-only JSON-string vars
$reposArr             = @(($repos             | ConvertFrom-Json -ErrorAction SilentlyContinue))
$incidentPlatformsArr = @(($incidentPlatforms | ConvertFrom-Json -ErrorAction SilentlyContinue))
$incidentFiltersArr   = @(($incidentFilters   | ConvertFrom-Json -ErrorAction SilentlyContinue))
$scheduledTasksArr    = @(($scheduledTasks    | ConvertFrom-Json -ErrorAction SilentlyContinue))
$hooksArr             = @(($hooks             | ConvertFrom-Json -ErrorAction SilentlyContinue))
$httpTriggersArr      = @(($httpTriggers      | ConvertFrom-Json -ErrorAction SilentlyContinue))
$knowledgeArr         = @(($knowledge         | ConvertFrom-Json -ErrorAction SilentlyContinue))
$knowledgeItemsArr    = @(($knowledgeItems    | ConvertFrom-Json -ErrorAction SilentlyContinue))
$synthKnowledgeArr    = @(($synthKnowledge    | ConvertFrom-Json -ErrorAction SilentlyContinue))
$repoInstructionsArr  = @(($repoInstructions  | ConvertFrom-Json -ErrorAction SilentlyContinue))
$toolPermissionsObj   = ($toolPermissions     | ConvertFrom-Json -ErrorAction SilentlyContinue)
$a2aObj               = ($a2a                 | ConvertFrom-Json -ErrorAction Stop)
$connectorV2Arr       = @(($connectorV2       | ConvertFrom-Json -ErrorAction SilentlyContinue))
$marketplacesArr      = @(($marketplaces      | ConvertFrom-Json -ErrorAction SilentlyContinue))
$installationsArr     = @(($installations     | ConvertFrom-Json -ErrorAction SilentlyContinue))

# Transform hooks: {metadata, spec} → {name, type, tags, properties}
$hooksArm = @($hooksArr | ForEach-Object {
    [pscustomobject]@{
        name       = (Get-Prop (Get-Prop $_ 'metadata') 'name' (Get-Prop $_ 'name' ''))
        type       = (Get-Prop $_ 'type' 'GlobalHook')
        tags       = @((Get-Prop $_ 'tags' @()))
        properties = (Ensure-Obj (Get-Prop $_ 'spec' (Get-Prop $_ 'properties' @{})))
    }
})

# commonPrompts already transformed above ($commonPromptsArm)
# Filter: connectors going into extras = only Mcp types (KnowledgeFile uses knowledgeItems path)
$extrasConnectors = @($connectorsArr | Where-Object {
    $t = ''
    if ($null -ne $_) { $t = (Get-Prop (Get-Prop $_ 'properties') 'dataConnectorType' '') }
    $t -eq 'Mcp'
})

$extrasObj = [ordered]@{
    repos                  = $reposArr
    incidentPlatforms      = $incidentPlatformsArr
    incidentFilters        = $incidentFiltersArr
    scheduledTasks         = $scheduledTasksArr
    hooks                  = $hooksArm
    commonPrompts          = $commonPromptsArm
    skills                 = $skillsArr
    subagents              = $subagentsArr
    tools                  = $toolsArr
    pluginConfigs          = $pluginConfigsArr
    httpTriggers           = $httpTriggersArr
    knowledge              = $knowledgeArr
    knowledgeItems         = $knowledgeItemsArr
    synthesizedKnowledge   = $synthKnowledgeArr
    synthesizedKnowledgeDir = $synthKnowledgeDir
    repoInstructions       = $repoInstructionsArr
    toolPermissions        = (Ensure-Obj $toolPermissionsObj)
    a2a                    = (Ensure-Obj $a2aObj)
    connectorV2            = $connectorV2Arr
    plugins                = [ordered]@{
        marketplaces  = $marketplacesArr
        installations = $installationsArr
    }
    connectors             = $extrasConnectors
}

# Apply-Extras resolves knowledge[].localPath against the recipe directory.
if (@($knowledgeArr | Where-Object { $null -ne $_ -and (Get-Prop $_ 'localPath' '') }).Count -gt 0) {
    $extrasObj['recipeDir'] = $ConfigDir
}

$extrasObj | ConvertTo-Json -Depth 32 | Out-File -FilePath $ExtrasFile -Encoding utf8NoBOM

# Merge admin settings if present (adminUsers for cross-tenant access)
$adminFile = Join-Path $ConfigDir 'admin-settings.json'
if (Test-Path $adminFile -PathType Leaf) {
    Write-Log 'Merging admin-settings.json (adminUsers) into extras'
    $existing = Get-Content $ExtrasFile -Raw | ConvertFrom-Json
    $admin    = Get-Content $adminFile -Raw  | ConvertFrom-Json
    $adminUsers = @((Get-Prop $admin 'adminUsers' @()))
    # Re-emit as ordered hashtable so we don't lose key ordering
    $merged = [ordered]@{}
    foreach ($p in $existing.PSObject.Properties) { $merged[$p.Name] = $p.Value }
    $merged['adminUsers'] = $adminUsers
    $merged | ConvertTo-Json -Depth 32 | Out-File -FilePath $ExtrasFile -Encoding utf8NoBOM
}

$extrasSize = (Get-Item $ExtrasFile).Length
Write-Log "Wrote $extrasSize bytes"

Write-Host ''
Write-Info 'Assembly complete'
Write-Host ''
Write-Host "  $ParamsFile  <- for deploy.sh (Bicep)"
Write-Host "  $ExtrasFile  <- for apply-extras.sh (data-plane)"
Write-Host ''
$subDisplay = if ($agentSub) { $agentSub } else { '$(az account show -q id -o tsv)' }
Write-Host "Deploy with:"
Write-Host "  ./deploy.sh $ParamsFile"
Write-Host "  ./apply-extras.sh $subDisplay $agentRg $agentName $ExtrasFile"
Write-Host ''
} finally {
    Remove-Item -LiteralPath $AssemblyScratch -Recurse -Force
}
