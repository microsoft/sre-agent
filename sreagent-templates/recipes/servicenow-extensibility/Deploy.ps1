#requires -Version 7.0
<#
.SYNOPSIS
    Connects ServiceNow to an existing Azure SRE Agent in one run: MCP server, managed identity access, skill, and write-guard hook.

.DESCRIPTION
    Deploy.ps1 adds ServiceNow to an SRE Agent that you already have. It does not create an agent.
    Create the agent first in https://sre.azure.com or with the templates in
    https://github.com/microsoft/sre-agent/tree/main/sreagent-templates.

    The script does these steps:

    1. Finds the SRE Agent and its user-assigned managed identity. It stops if the agent does not exist
       or has no user-assigned managed identity.
    2. Uploads the ServiceNow skill and installs the write-guard hook before exposing the MCP tools.
    3. Deploys a Connector Namespace with a ServiceNow OAuth2 connection and a ServiceNow MCP server.
       The MCP server exposes all ServiceNow connector tools except "Upload a multipart file attachment",
       because that tool breaks SRE Agent model calls. API key access to the MCP server is OFF
       (Microsoft Entra ID only) unless you use -EnableApiKeyAuth.
    4. Gives the agent's managed identity access to the MCP server and adds the agent connector.
    5. Opens the ServiceNow sign-in page. You sign in and select Allow. The script waits until the
       connection is authorized.
    The hook blocks generic record writes, not specialized write tools. ServiceNow ACLs remain required.
    Infrastructure is in infra/main.bicep. The script uses the Connector Namespace and SRE Agent APIs.
    You can run the script again. It updates the resources and keeps the ServiceNow sign-in.

    The script does not ask for input. Supply all values as arguments. Only step 5 needs you:
    you sign in to ServiceNow in the browser.

    PREREQUISITES
    - PowerShell 7 or later, and Azure CLI 2.60 or later with Bicep ("az bicep install").
    - An existing SRE Agent with a user-assigned managed identity. The script uses the agent's action
      identity (actionConfiguration.identity), or the first user-assigned identity if none is set.
    - "az login" with an account that has:
        - Contributor on the subscription (the template manages a resource group),
        - Contributor and SRE Agent Administrator on the SRE Agent.
    - A ServiceNow OAuth application (System OAuth > Application Registry > "Create an OAuth API
      endpoint for external clients") with this redirect URL:
          https://logic-apis-<Location>.consent.azure-apim.net/redirect
      Example for the default region: https://logic-apis-westcentralus.consent.azure-apim.net/redirect

.PARAMETER ServiceNowInstanceName
    Required. ServiceNow instance name only. For https://contoso.service-now.com, use "contoso".

.PARAMETER OAuthClientId
    Required. Client ID of the ServiceNow OAuth application.

.PARAMETER OAuthClientSecret
    Client secret of the ServiceNow OAuth application, as a SecureString.
    If you do not supply it, the script reads the SERVICENOW_OAUTH_CLIENT_SECRET environment variable.
    One of the two is required. Do not type the secret in plain text on the command line,
    because it stays in your shell history.

.PARAMETER AgentResourceId
    Resource ID of an existing SRE Agent:
    /subscriptions/<sub>/resourceGroups/<rg>/providers/Microsoft.App/agents/<name>
    Use this, or AgentName with AgentResourceGroupName. Do not use both.

.PARAMETER AgentName
    Name of the existing SRE Agent. Use with AgentResourceGroupName.

.PARAMETER AgentResourceGroupName
    Resource group of the existing SRE Agent. Use with AgentName.

.PARAMETER ResourceGroupName
    Resource group for the Connector Namespace. The script creates it if it does not exist.
    Default: rg-servicenow-mcp.

.PARAMETER Location
    Region of the Connector Namespace: westcentralus, centralus, northeurope, or eastasia.
    Default: westcentralus. This value sets the OAuth redirect URL (see PREREQUISITES).

.PARAMETER SubscriptionId
    Subscription to deploy to. Default: the current Azure CLI subscription.

.PARAMETER AgentConnectorName
    Name of the MCP connector in the SRE Agent. Default: ServiceNow-Extended.
    The name must start with a letter and can have only letters, digits, and hyphens.
    Use a different name if the agent already has a connector with this name that you want to keep.

.PARAMETER ConsentTimeoutMinutes
    How long the script waits for you to authorize the ServiceNow connection. Default: 10. Range: 1 to 60.

.PARAMETER NoBrowser
    Does not open a browser for the ServiceNow sign-in. The script shows the sign-in link. Open it on any device.

.PARAMETER EnableApiKeyAuth
    Allows API key access to the MCP server. Default: OFF. The agent signs in with its managed identity
    and does not need a key. Turn this on only if another client must call the MCP server with a key.
    Anyone with a key can call the ServiceNow tools as the connected ServiceNow account.

.PARAMETER RunSmokeTest
    After the deployment, gives YOU access to the MCP server, lists its tools, and reads your
    ServiceNow user record. Use it to check the setup. Remove your access later if you do not need it.

.PARAMETER Help
    Shows this help and stops.

.EXAMPLE
    $secret = Read-Host -AsSecureString 'ServiceNow client secret'
    ./Deploy.ps1 -ServiceNowInstanceName contoso -OAuthClientId 1a2b3c... -OAuthClientSecret $secret `
        -AgentName sre-agent -AgentResourceGroupName rg-sre-agent

    Adds ServiceNow to the agent "sre-agent" in "rg-sre-agent".

.EXAMPLE
    $env:SERVICENOW_OAUTH_CLIENT_SECRET = '<secret>'
    ./Deploy.ps1 -ServiceNowInstanceName contoso -OAuthClientId 1a2b3c... `
        -AgentResourceId /subscriptions/<sub>/resourceGroups/rg-sre-agent/providers/Microsoft.App/agents/sre-agent `
        -Location northeurope -ResourceGroupName rg-snow-mcp-neu -RunSmokeTest

    Finds the agent by resource ID, reads the secret from the environment, deploys the
    namespace in North Europe, and runs the smoke test.

.EXAMPLE
    ./Deploy.ps1 -Help

    Shows this help.

.OUTPUTS
    None. The script writes progress and a summary to the console. It stops with an error if a step fails.

.NOTES
    Customize hooks/servicenow_write_guard.py in source before deploying. A rerun overwrites portal-only changes.

    Clean up (the agent is not changed except for the items below):
        az group delete --name <ResourceGroupName>
        In sre.azure.com, remove the <AgentConnectorName> connector, the skill, and the hook.
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [ValidatePattern('^[a-zA-Z0-9-]+$')]
    [string] $ServiceNowInstanceName,

    [string] $OAuthClientId,

    [securestring] $OAuthClientSecret,

    [string] $AgentResourceId,

    [string] $AgentName,

    [string] $AgentResourceGroupName,

    [string] $ResourceGroupName = 'rg-servicenow-mcp',

    [ValidateSet('westcentralus', 'centralus', 'northeurope', 'eastasia')]
    [string] $Location = 'westcentralus',

    [string] $SubscriptionId,

    [ValidatePattern('^[a-zA-Z][a-zA-Z0-9-]*$')]
    [string] $AgentConnectorName = 'ServiceNow-Extended',

    [ValidateRange(1, 60)]
    [int] $ConsentTimeoutMinutes = 10,

    [switch] $NoBrowser,

    [switch] $EnableApiKeyAuth,

    [switch] $RunSmokeTest,

    [Alias('h')]
    [switch] $Help
)

if ($Help -or $PSBoundParameters.Count -eq 0) {
    Get-Help -Name $PSCommandPath -Full
    return
}

$problems = [System.Collections.Generic.List[string]]::new()
if (-not $ServiceNowInstanceName) { $problems.Add('-ServiceNowInstanceName is required.') }
if (-not $OAuthClientId) { $problems.Add('-OAuthClientId is required.') }
if (-not $OAuthClientSecret -and $env:SERVICENOW_OAUTH_CLIENT_SECRET) {
    $OAuthClientSecret = ConvertTo-SecureString -String $env:SERVICENOW_OAUTH_CLIENT_SECRET -AsPlainText -Force
}
if (-not $OAuthClientSecret) { $problems.Add('Supply -OAuthClientSecret or set the SERVICENOW_OAUTH_CLIENT_SECRET environment variable.') }
$useAgentId = [bool] $AgentResourceId
if ($useAgentId -and ($AgentName -or $AgentResourceGroupName)) {
    $problems.Add('Use -AgentResourceId, or -AgentName with -AgentResourceGroupName. Do not use both.')
}
elseif (-not $useAgentId -and -not ($AgentName -and $AgentResourceGroupName)) {
    $problems.Add('Supply -AgentResourceId, or both -AgentName and -AgentResourceGroupName.')
}
if ($problems.Count) {
    $problems | ForEach-Object { Write-Host "ERROR: $_" -ForegroundColor Red }
    Write-Host "`nUsage: ./Deploy.ps1 -ServiceNowInstanceName <name> -OAuthClientId <id> [-OAuthClientSecret <SecureString>]"
    Write-Host '                   (-AgentResourceId <id> | -AgentName <name> -AgentResourceGroupName <rg>) [options]'
    Write-Host 'Run "./Deploy.ps1 -Help" for all options and examples.'
    exit 2
}

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = $PSScriptRoot
$cnApi = 'api-version=2026-05-01-preview'
$agentApi = 'api-version=2026-07-01'
$skillPath = Join-Path $root 'skills\servicenow-extended'
$hookPath = Join-Path $root 'hooks\servicenow_write_guard.py'
$hookName = 'servicenow-write-guard'
$hookMatcher = '.*_service_now_(CreateRecord|UpdateRecord|DeleteRecord).*'

function Write-Step([string] $Text) { Write-Host "`n==> $Text" -ForegroundColor Cyan }

# Deploy from the same reviewable source used to build the optional portal upload ZIP.
function Read-SkillPackage([string] $Path) {
    $content = Get-Content -LiteralPath (Join-Path $Path 'SKILL.md') -Raw
    $front = [regex]::Match($content, '(?s)^\uFEFF?---\s*\r?\n(.*?)\r?\n---')
    $name = [regex]::Match($front.Groups[1].Value, '(?m)^name:\s*(.+)$').Groups[1].Value.Trim()
    $description = [regex]::Match($front.Groups[1].Value, '(?m)^description:\s*(.+)$').Groups[1].Value.Trim()
    if (-not $name -or -not $description) { throw "SKILL.md in $Path needs 'name' and 'description' in its front matter." }
    $files = @(Get-ChildItem -LiteralPath (Join-Path $Path 'references') -Filter '*.md' -File |
        Sort-Object Name | ForEach-Object {
            @{ filePath = "references/$($_.Name)"; content = (Get-Content -LiteralPath $_.FullName -Raw) }
        })
    if (-not $files.Count) { throw "No reference files found in $Path." }
    [pscustomobject]@{ Name = $name; Description = $description; Content = $content; Files = $files }
}

function Invoke-Az {
    $out = & az @args 2>&1
    if ($LASTEXITCODE -ne 0) { throw "Azure CLI command failed: $($out -join "`n")" }
    return ($out | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n"
}

function Invoke-Arm([string] $Method, [string] $Path, [object] $Body) {
    $url = "https://management.azure.com$Path"
    if ($null -eq $Body) { return Invoke-Az rest --method $Method --url $url -o json | ConvertFrom-Json }
    $file = New-TemporaryFile
    try {
        [IO.File]::WriteAllText($file.FullName, ($Body | ConvertTo-Json -Depth 20), [Text.UTF8Encoding]::new($false))
        return Invoke-Az rest --method $Method --url $url --body "@$($file.FullName)" -o json | ConvertFrom-Json
    }
    finally { Remove-Item $file.FullName -Force }
}

function Get-Token([string] $Resource) {
    return Invoke-Az account get-access-token --resource $Resource --query accessToken -o tsv
}

function Invoke-AgentApi([string] $Endpoint, [string] $Path, [object] $Body) {
    $headers = @{ Authorization = "Bearer $(Get-Token 'https://azuresre.dev')" }
    $json = $Body | ConvertTo-Json -Depth 20
    for ($i = 1; $i -le 12; $i++) {
        try {
            return Invoke-RestMethod -Method Put -Uri "$Endpoint$Path" -Headers $headers -Body ([Text.Encoding]::UTF8.GetBytes($json)) -ContentType 'application/json'
        }
        catch {
            if (-not $_.Exception.PSObject.Properties['Response']) { throw }
            $code = [int] $_.Exception.Response.StatusCode
            if ($code -notin 401, 403, 404, 502, 503 -or $i -eq 12) { throw }
            Write-Host "    Agent API returned $code. Role assignments can take a few minutes. Retry $i of 12..."
            Start-Sleep -Seconds 20
            $headers.Authorization = "Bearer $(Get-Token 'https://azuresre.dev')"
        }
    }
}

# ---------------------------------------------------------------- prerequisites
Write-Step 'Checking prerequisites'
$skill = Read-SkillPackage $skillPath
$hookScript = (Get-Content -LiteralPath $hookPath -Raw) -replace "`r`n", "`n"
Write-Host "    Skill package: $($skill.Name) with $(@($skill.Files).Count) reference files"
if (-not (Get-Command az -ErrorAction SilentlyContinue)) { throw 'Install the Azure CLI: https://aka.ms/azcli' }
$null = Invoke-Az bicep version
if ($SubscriptionId) { $null = Invoke-Az account set --subscription $SubscriptionId }
$account = Invoke-Az account show -o json | ConvertFrom-Json
$SubscriptionId = $account.id
$deployerObjectId = if ($RunSmokeTest) { Invoke-Az ad signed-in-user show --query id -o tsv }
Write-Host "    Subscription: $($account.name) ($SubscriptionId)"

# The ServiceNow OAuth app must list this exact URL, or ServiceNow rejects the sign-in in step 5.
$redirectUrl = "https://logic-apis-$Location.consent.azure-apim.net/redirect"
$snowAppUrl = "https://$ServiceNowInstanceName.service-now.com/now/nav/ui/classic/params/target/oauth_entity_list.do"
Write-Host ''
Write-Host '    REQUIRED in ServiceNow before step 5:' -ForegroundColor Yellow
Write-Host "    The OAuth application with client ID $OAuthClientId must have this Redirect URL:" -ForegroundColor Yellow
Write-Host "        $redirectUrl" -ForegroundColor Yellow
Write-Host "    Check it in ServiceNow > System OAuth > Application Registry: $snowAppUrl" -ForegroundColor Yellow
Write-Host "    The URL depends on -Location ($Location). If you change -Location, update the URL in ServiceNow." -ForegroundColor Yellow

# ---------------------------------------------------------------- step 1: SRE Agent
Write-Step 'Step 1: finding the SRE Agent and its managed identity'
if ($useAgentId) {
    $parts = $AgentResourceId.Trim('/').Split('/')
    if ($parts.Count -ne 8 -or $parts[0] -ne 'subscriptions' -or $parts[2] -ne 'resourceGroups' -or
        $parts[4] -ne 'providers' -or $parts[5] -ne 'Microsoft.App' -or $parts[6] -ne 'agents' -or
        -not $parts[1] -or -not $parts[3] -or -not $parts[7]) { throw "Not an SRE Agent resource ID: $AgentResourceId" }
    if ($parts[1] -ne $SubscriptionId) { throw "The agent is in subscription $($parts[1]). Run with -SubscriptionId $($parts[1])." }
    $AgentResourceGroupName = $parts[3]
    $AgentName = $parts[7]
}
$agentPath = "/subscriptions/$SubscriptionId/resourceGroups/$AgentResourceGroupName/providers/Microsoft.App/agents/$AgentName"
$agent = $null
try { $agent = Invoke-Arm GET "$agentPath`?$agentApi" $null } catch { if ($_ -notmatch 'ResourceNotFound|ResourceGroupNotFound|NotFound') { throw } }

if ($null -eq $agent) {
    throw "SRE Agent '$AgentName' not found in resource group '$AgentResourceGroupName'. This script works only with an existing agent. Create the agent first, then run again."
}
$identityProperty = $agent.PSObject.Properties['identity']
$uamisProperty = if ($identityProperty -and $identityProperty.Value) {
    $identityProperty.Value.PSObject.Properties['userAssignedIdentities']
}
$uamis = if ($uamisProperty) { $uamisProperty.Value }
if (-not $uamis -or @($uamis.PSObject.Properties).Count -eq 0) { throw "Agent '$AgentName' has no user-assigned managed identity. Add one, then run again." }
$actionConfig = $agent.properties.PSObject.Properties['actionConfiguration']
$preferred = if ($actionConfig -and $actionConfig.Value -and $actionConfig.Value.PSObject.Properties['identity']) {
    $actionConfig.Value.identity
}
$entry = $uamis.PSObject.Properties | Where-Object { $_.Name -ieq $preferred } | Select-Object -First 1
if (-not $entry) { $entry = $uamis.PSObject.Properties | Select-Object -First 1 }
$identityId = $entry.Name
$identityPrincipalId = $entry.Value.principalId
Write-Host "    Agent: $AgentName ($($agent.location))"
Write-Host "    Managed identity: $(Split-Path $identityId -Leaf) (principal $identityPrincipalId)"
$agentEndpoint = $agent.properties.agentEndpoint.TrimEnd('/')
Write-Host "    Agent endpoint: $agentEndpoint"

Write-Step 'Installing the skill and write guard before registering MCP tools'
$skillName = $skill.Name
$skillBody = @{
    name       = $skillName
    type       = 'Skill'
    properties = @{
        name            = $skillName
        description     = $skill.Description
        tools           = @()
        skillContent    = $skill.Content
        additionalFiles = @($skill.Files)
    }
}
$null = Invoke-AgentApi $agentEndpoint "/api/v2/extendedAgent/skills/$skillName" $skillBody
$hookBody = @{
    name       = $hookName
    type       = 'GlobalHook'
    properties = @{
        eventType      = 'PreToolUse'
        activationMode = 'always'
        description    = 'Blocks ServiceNow generic writes (CreateRecord, UpdateRecord, DeleteRecord) unless a gate is open.'
        hook           = @{
            type     = 'command'
            matcher  = $hookMatcher
            timeout  = 30
            failMode = 'block'
            script   = $hookScript
        }
    }
}
$null = Invoke-AgentApi $agentEndpoint "/api/v2/extendedAgent/hooks/$hookName" $hookBody
Write-Host "    Skill '$skillName' uploaded. Hook '$hookName' installed from source. Review its gates and ServiceNow ACLs."

# ---------------------------------------------------------------- steps 2-4: Bicep
Write-Step 'Steps 2-4: deploying the Connector Namespace, ServiceNow MCP server, access, and agent connector'
$secretPlain = [Net.NetworkCredential]::new('', $OAuthClientSecret).Password
$parameters = @{
    '$schema'      = 'https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#'
    contentVersion = '1.0.0.0'
    parameters     = @{
        namespaceResourceGroupName = @{ value = $ResourceGroupName }
        location                   = @{ value = $Location }
        serviceNowInstanceName     = @{ value = $ServiceNowInstanceName }
        oauthClientId              = @{ value = $OAuthClientId }
        oauthClientSecret          = @{ value = $secretPlain }
        agentName                  = @{ value = $AgentName }
        agentResourceGroupName     = @{ value = $AgentResourceGroupName }
        agentIdentityResourceId    = @{ value = $identityId }
        agentIdentityPrincipalId   = @{ value = $identityPrincipalId }
        extraMcpCallerObjectIds    = @{ value = @(if ($RunSmokeTest) { $deployerObjectId }) }
        enableApiKeyAuth           = @{ value = [bool] $EnableApiKeyAuth }
        agentConnectorName         = @{ value = $AgentConnectorName }
    }
}
$paramFile = New-TemporaryFile
try {
    [IO.File]::WriteAllText($paramFile.FullName, ($parameters | ConvertTo-Json -Depth 10), [Text.UTF8Encoding]::new($false))
    $deploymentName = "servicenow-sre-$(Get-Date -Format 'yyyyMMddHHmmss')"
    $result = Invoke-Az deployment sub create --name $deploymentName --location $Location `
        --template-file (Join-Path $root 'infra\main.bicep') --parameters "@$($paramFile.FullName)" `
        --query properties.outputs -o json | ConvertFrom-Json
}
finally {
    Remove-Item $paramFile.FullName -Force
    $secretPlain = $null
}
$mcpUrl = $result.mcpEndpointUrl.value
$connectionId = $result.connectionId.value
Write-Host "    MCP server: $mcpUrl ($($result.toolCount.value) tools)"

# ---------------------------------------------------------------- step 5: OAuth sign-in
Write-Step 'Step 5: authorizing the ServiceNow connection'
$connection = Invoke-Arm GET "$connectionId`?$cnApi" $null
if ($connection.properties.overallStatus -ne 'Connected') {
    $consentBody = @{ parameters = @(@{
                objectId      = $connection.properties.createdBy.objectId
                tenantId      = $connection.properties.createdBy.tenantId
                redirectUrl   = 'https://microsoft.com'
                parameterName = 'token'
            }) }
    $link = (Invoke-Arm POST "$connectionId/listConsentLinks?$cnApi" $consentBody).value[0].link
    Write-Host '    Sign in to ServiceNow with the account the agent will use, then select Allow.'
    Write-Host "    If ServiceNow shows 'Invalid redirect_uri', add $redirectUrl to the OAuth application, then run this script again."
    Write-Host "    If the browser does not open, go to: $link"
    if (-not $NoBrowser) { try { Start-Process $link } catch { Write-Verbose 'Could not open a browser.' } }
    $deadline = (Get-Date).AddMinutes($ConsentTimeoutMinutes)
    do {
        Start-Sleep -Seconds 5
        $connection = Invoke-Arm GET "$connectionId`?$cnApi" $null
    } while ($connection.properties.overallStatus -ne 'Connected' -and (Get-Date) -lt $deadline)
    if ($connection.properties.overallStatus -ne 'Connected') {
        throw "The ServiceNow connection is not authorized. Make sure the ServiceNow OAuth application has the Redirect URL $redirectUrl and that you selected Allow, then run this script again."
    }
}
Write-Host '    Connection status: Connected'

# ---------------------------------------------------------------- optional smoke test
if ($RunSmokeTest) {
    Write-Step 'Smoke test: calling the MCP server as you'
    $headers = @{ Authorization = "Bearer $(Get-Token 'https://apihub.azure.com')"; Accept = 'application/json, text/event-stream' }
    function Invoke-Mcp([string] $Method, [hashtable] $Params, [int] $Id) {
        $body = @{ jsonrpc = '2.0'; id = $Id; method = $Method; params = $Params } | ConvertTo-Json -Depth 10
        $response = Invoke-WebRequest -Method Post -Uri $mcpUrl -Headers $headers -Body $body -ContentType 'application/json' -UseBasicParsing
        if ($response.Headers['Mcp-Session-Id']) { $headers['Mcp-Session-Id'] = "$($response.Headers['Mcp-Session-Id'])" }
        $text = "$($response.Content)"
        $data = ($text -split "`n" | Where-Object { $_ -like 'data:*' } | Select-Object -Last 1)
        if ($data) { $text = $data.Substring(5) }
        $message = $text | ConvertFrom-Json
        if ($message.PSObject.Properties['error']) {
            throw "MCP $Method failed: $($message.error | ConvertTo-Json -Compress -Depth 10)"
        }
        return $message
    }
    $null = Invoke-Mcp 'initialize' @{ protocolVersion = '2025-03-26'; capabilities = @{}; clientInfo = @{ name = 'deploy-smoke-test'; version = '1.0' } } 1
    $initialized = @{ jsonrpc = '2.0'; method = 'notifications/initialized' } | ConvertTo-Json
    $null = Invoke-WebRequest -Method Post -Uri $mcpUrl -Headers $headers -Body $initialized -ContentType 'application/json' -UseBasicParsing
    $tools = @((Invoke-Mcp 'tools/list' @{} 2).result.tools.name)
    Write-Host "    tools/list: $($tools.Count) tools"
    if ($tools.Count -ne $result.toolCount.value) { throw "Expected $($result.toolCount.value) MCP tools, found $($tools.Count)." }
    if ($tools | Where-Object { $_ -match 'UploadAttachment$|multipart' }) { throw 'UploadAttachment is exposed. It breaks SRE Agent model calls.' }
    $whoTool = $tools | Where-Object { $_ -match 'GetCurrentUserInfo' } | Select-Object -First 1
    if (-not $whoTool) { throw 'GetCurrentUserInfo is missing from the MCP server.' }
    $who = Invoke-Mcp 'tools/call' @{ name = $whoTool; arguments = @{} } 3
    if ($who.result.PSObject.Properties['isError'] -and $who.result.isError) {
        throw "GetCurrentUserInfo failed: $($who.result.content[0].text)"
    }
    Write-Host '    GetCurrentUserInfo: OK'
}

# ---------------------------------------------------------------- done
Write-Host @"

Done. ServiceNow is connected to SRE Agent '$AgentName'.

  MCP server     : $mcpUrl
  Agent connector: $AgentConnectorName (managed identity $(Split-Path $result.agentIdentityResourceId.value -Leaf))
  Skill          : $skillName
  Hook           : $hookName (PreToolUse)

NEXT: review the write-guard policy. Specialized writes still require ServiceNow ACLs.
  1. Edit hooks\servicenow_write_guard.py in this recipe; portal-only changes are overwritten on rerun.
  2. In GATES, enable only the writes you need, for example "incident": {"update": True}.
  3. Review KEY_DENY and VALUES. They block fields such as work_notes even when a gate is open.
  4. Deploy and test each change on a non-production instance before using it in production.
Then try: "Show me my open incidents, highest priority first."
"@ -ForegroundColor Green
