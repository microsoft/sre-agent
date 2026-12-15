<#
.SYNOPSIS
    Creates caldova-chaos-maker with hourly random faults and adds half-hourly
    autonomous monitoring, investigation, and remediation to sre-caldova-expense.

.DESCRIPTION
    Run after the existing Azure and Arc monitoring setup. Reuses the existing
    agent's region, model, and Application Insights configuration. The chaos agent
    gets Arc Resource Administrator only on the lab machine; the monitoring agent
    also gets Contributor on the lab resource groups so it can fix any issue found.
    Enables High action access; preserves the existing agent's interactive mode.
    Re-running updates the two named tasks without replacing unrelated tasks.
    Requires role-assignment permissions, SRE Agent Administrator on the existing
    agent, and az login --scope "https://azuresre.dev/.default".

.EXAMPLE
    .\azure\3-setup-scheduled-agents.ps1 -SubscriptionId "<subscription-id>"
#>
[CmdletBinding()]
param(
    [string] $SubscriptionId = "",
    [string] $HybridResourceGroup = "rg-hybrid-connectivity",
    [string] $WorkspaceResourceGroup = "",
    [string] $WorkspaceName = "law-caldova-central",
    [string] $MachineName = "win-caldova-exp01",
    [string] $AgentResourceGroup = "rg-caldova-sre-agent",
    [string] $AgentName = "sre-caldova-expense",
    [string] $ChaosAgentName = "caldova-chaos-maker",
    [ValidateRange(35, 55)]
    [int] $FaultDurationMinutes = 55,
    [ValidateRange(1, 65535)]
    [int] $Port = 8080
)

$ErrorActionPreference = "Stop"
$apiVersion = "2025-05-01-preview"
if (-not $WorkspaceResourceGroup) { $WorkspaceResourceGroup = $HybridResourceGroup }
if ($AgentName -eq $ChaosAgentName) { throw "The chaos and monitoring agents must have different names." }

function Invoke-AzJson {
    param([Parameter(Mandatory)][string[]] $ArgsList)
    $output = & az @ArgsList
    if ($LASTEXITCODE -ne 0) { throw "Azure CLI command '$($ArgsList[0])' failed (exit $LASTEXITCODE)." }
    $text = ($output | Out-String).Trim()
    if ($text) { return $text | ConvertFrom-Json }
}

function Invoke-ArmRest {
    param([string] $Method, [string] $Url, $Body)
    $tmp = [System.IO.Path]::GetTempFileName()
    try {
        $Body | ConvertTo-Json -Depth 30 | Set-Content -Path $tmp -Encoding utf8
        Invoke-AzJson -ArgsList @("rest", "--method", $Method, "--url", $Url,
            "--headers", "Content-Type=application/json", "--body", "@$tmp", "-o", "json")
    }
    finally { Remove-Item -Path $tmp -Force }
}

function Ensure-RoleAssignment {
    param([string] $PrincipalId, [string] $RoleId, [string] $Scope)
    if (-not $PrincipalId) { throw "Cannot assign role '$RoleId': principal ID is missing." }
    $existing = @(Invoke-AzJson -ArgsList @("role", "assignment", "list",
        "--scope", $Scope, "-o", "json") | Where-Object {
        $_.principalId -eq $PrincipalId -and $_.roleDefinitionId -like "*/$RoleId"
    })
    if ($existing.Count -gt 0) { return }
    [void](Invoke-AzJson -ArgsList @("role", "assignment", "create",
        "--assignee-object-id", $PrincipalId, "--assignee-principal-type", "ServicePrincipal",
        "--role", $RoleId, "--scope", $Scope, "-o", "json"))
}

function Enable-LabActions {
    param($Agent, [switch] $Remediator)
    $action = $Agent.properties.actionConfiguration
    if (-not $action.identity) { throw "Agent '$($Agent.name)' has no configured action identity." }
    $actionIdentity = Invoke-AzJson -ArgsList @("identity", "show", "--ids", $action.identity, "-o", "json")
    $principals = @($actionIdentity.principalId, $Agent.identity.principalId) | Select-Object -Unique
    foreach ($principal in $principals) {
        Ensure-RoleAssignment -PrincipalId $principal -RoleId "acdd72a7-3385-48ef-bd42-f606fba81ae7" -Scope $hybridScope
        Ensure-RoleAssignment -PrincipalId $principal -RoleId "73c42c96-874c-492b-b04d-ab87d138a893" -Scope $workspace.id
        Ensure-RoleAssignment -PrincipalId $principal -RoleId "cd570a14-e51a-42ad-bac8-bafd67325302" -Scope $machine.id
        if ($Remediator) {
            # The monitoring agent fixes any lab issue: Arc extensions, DCR associations, alert rules, etc.
            foreach ($scope in @($hybridScope, $workspaceScope) | Select-Object -Unique) {
                Ensure-RoleAssignment -PrincipalId $principal -RoleId "b24988ac-6180-42a0-ab88-20f7382dd24c" -Scope $scope
            }
        }
    }
    Ensure-RoleAssignment -PrincipalId $actionIdentity.principalId `
        -RoleId "e79298df-d852-4c6d-84f9-5d13249d1e55" -Scope $Agent.id
    if ($action.accessLevel -ne "High") {
        $action.accessLevel = "High"
        [void](Invoke-ArmRest -Method "PATCH" -Url "$armBase/$($Agent.name)?api-version=$apiVersion" `
            -Body @{ properties = @{ actionConfiguration = $action } })
    }
}

function Set-ScheduledTask {
    param($Agent, [string] $Name, [string] $Cron, [string] $Description, [string] $Prompt)
    $token = Invoke-AzJson -ArgsList @("account", "get-access-token",
        "--scope", "https://azuresre.dev/.default", "-o", "json")
    if (-not $token.accessToken) { throw "No SRE Agent data-plane token. Run az login --scope https://azuresre.dev/.default." }
    $url = "$($Agent.properties.agentEndpoint.TrimEnd('/'))/api/v2/extendedAgent/scheduledtasks/$Name"
    $body = @{
        name = $Name
        type = "ScheduledTask"
        tags = @()
        properties = @{
            name = $Name
            cronExpression = $Cron
            description = $Description
            agentPrompt = $Prompt
            agentMode = "autonomous"
            status = "Active"
        }
    }
    $headers = @{ Authorization = "Bearer $($token.accessToken)" }
    for ($attempt = 1; $attempt -le 13; $attempt++) {
        try {
            [void](Invoke-RestMethod -Uri $url -Method Put -Headers $headers -ContentType "application/json" `
                -Body ($body | ConvertTo-Json -Depth 10) -TimeoutSec 60)
            break
        }
        catch {
            if ([int]$_.Exception.Response.StatusCode -ne 403 -or $attempt -eq 13) { throw }
            Write-Host "Waiting for SRE Agent RBAC propagation on '$($Agent.name)'..." -ForegroundColor Yellow
            Start-Sleep -Seconds 10
        }
    }
    $saved = Invoke-RestMethod -Uri $url -Method Get -Headers $headers -TimeoutSec 60
    if ($saved.properties.cronExpression -ne $Cron -or
        $saved.properties.agentPrompt -ne $Prompt -or
        $saved.properties.agentMode -ne "autonomous" -or $saved.properties.status -ne "Active") {
        throw "Scheduled task '$Name' did not persist the requested configuration."
    }
    Write-Host "Configured $($Agent.name)/$Name ($Cron, autonomous)." -ForegroundColor Green
}

if (-not (Get-Command az -ErrorAction SilentlyContinue)) { throw "Azure CLI (az) is required." }
if ($SubscriptionId) {
    [void](Invoke-AzJson -ArgsList @("account", "set", "--subscription", $SubscriptionId))
}
$account = Invoke-AzJson -ArgsList @("account", "show", "-o", "json")
$SubscriptionId = $account.id
$hybridScope = "/subscriptions/$SubscriptionId/resourceGroups/$HybridResourceGroup"
$workspaceScope = "/subscriptions/$SubscriptionId/resourceGroups/$WorkspaceResourceGroup"
$armBase = "https://management.azure.com/subscriptions/$SubscriptionId/resourceGroups/$AgentResourceGroup/providers/Microsoft.App/agents"
$agent = Invoke-AzJson -ArgsList @("resource", "show", "-g", $AgentResourceGroup, "-n", $AgentName,
    "--resource-type", "Microsoft.App/agents", "--api-version", $apiVersion, "-o", "json")
if ($agent.properties.provisioningState -ne "Succeeded" -or -not $agent.properties.agentEndpoint) {
    throw "Existing SRE Agent '$AgentName' must be fully provisioned first."
}
$workspace = Invoke-AzJson -ArgsList @("monitor", "log-analytics", "workspace", "show",
    "-g", $WorkspaceResourceGroup, "-n", $WorkspaceName, "-o", "json")
$machine = Invoke-AzJson -ArgsList @("resource", "show", "-g", $HybridResourceGroup, "-n", $MachineName,
    "--resource-type", "Microsoft.HybridCompute/machines", "-o", "json")
if (-not $workspace.id -or -not $machine.id -or -not $machine.location) {
    throw "The Log Analytics workspace and Arc machine must exist before scheduling faults."
}
# Fail before provisioning if the operator has not signed in for the data plane.
$dpToken = Invoke-AzJson -ArgsList @("account", "get-access-token", "--scope", "https://azuresre.dev/.default", "-o", "json")
if (-not $dpToken.accessToken) { throw "Run az login --scope https://azuresre.dev/.default first." }

$agents = @(Invoke-AzJson -ArgsList @("resource", "list", "-g", $AgentResourceGroup,
    "--resource-type", "Microsoft.App/agents", "-o", "json"))
$chaosAgent = $agents | Where-Object { $_.name -eq $ChaosAgentName }
if (-not $chaosAgent) {
    $logConfiguration = $agent.properties.logConfiguration
    $insightsConfiguration = $logConfiguration.applicationInsightsConfiguration
    if ($insightsConfiguration.appId -and -not $insightsConfiguration.connectionString) {
        $insights = Invoke-AzJson -ArgsList @("resource", "show",
            "--ids", $insightsConfiguration.applicationInsightsResourceId,
            "--api-version", "2020-02-02", "-o", "json")
        if (-not $insights.properties.ConnectionString) {
            throw "Cannot retrieve the existing agent's Application Insights connection string."
        }
        $insightsConfiguration | Add-Member -NotePropertyName connectionString `
            -NotePropertyValue $insights.properties.ConnectionString -Force
    }
    $identity = Invoke-AzJson -ArgsList @("identity", "create", "-g", $AgentResourceGroup,
        "-n", "$ChaosAgentName-identity", "-l", $agent.location, "-o", "json")
    Ensure-RoleAssignment -PrincipalId $identity.principalId `
        -RoleId "acdd72a7-3385-48ef-bd42-f606fba81ae7" -Scope $hybridScope
    Ensure-RoleAssignment -PrincipalId $identity.principalId `
        -RoleId "73c42c96-874c-492b-b04d-ab87d138a893" -Scope $workspace.id
    $body = @{
        location = $agent.location
        tags = @{ workload = "CaldovaExpense"; environment = "HybridOnPremLab" }
        identity = @{
            type = "SystemAssigned, UserAssigned"
            userAssignedIdentities = @{ "$($identity.id)" = @{} }
        }
        properties = @{
            knowledgeGraphConfiguration = @{
                identity = $identity.id
                managedResources = @($hybridScope)
            }
            actionConfiguration = @{ accessLevel = "High"; identity = $identity.id; mode = "Autonomous" }
            incidentManagementConfiguration = @{ type = "AzMonitor"; connectionName = "azmonitor" }
            logConfiguration = $logConfiguration
            defaultModel = $agent.properties.defaultModel
            upgradeChannel = "Preview"
            monthlyAgentUnitLimit = 10000
            experimentalSettings = @{ EnableWorkspaceTools = $true; EnableV2AgentLoop = $true }
        }
    }
    [void](Invoke-ArmRest -Method "PUT" -Url "$armBase/$ChaosAgentName`?api-version=$apiVersion" -Body $body)
}
$deadline = (Get-Date).AddMinutes(20)
do {
    $chaosAgent = Invoke-AzJson -ArgsList @("resource", "show", "-g", $AgentResourceGroup, "-n", $ChaosAgentName,
        "--resource-type", "Microsoft.App/agents", "--api-version", $apiVersion, "-o", "json")
    $state = $chaosAgent.properties.provisioningState
    if ($state -eq "Succeeded") { break }
    if ($state -in @("Failed", "Canceled")) { throw "Chaos agent provisioning ended in state '$state'." }
    Start-Sleep -Seconds 15
} while ((Get-Date) -lt $deadline)
if ($state -ne "Succeeded" -or -not $chaosAgent.properties.agentEndpoint) {
    throw "Timed out waiting for '$ChaosAgentName' to become ready."
}

Enable-LabActions -Agent $agent -Remediator
Enable-LabActions -Agent $chaosAgent

# Give the current caller access to the new agent (supports user and service-principal sign-in).
$armToken = Invoke-AzJson -ArgsList @("account", "get-access-token", "--resource", "https://management.azure.com/", "-o", "json")
$claimsPart = $armToken.accessToken.Split('.')[1].Replace('-', '+').Replace('_', '/')
$claimsPart = $claimsPart.PadRight($claimsPart.Length + ((4 - $claimsPart.Length % 4) % 4), '=')
$claims = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($claimsPart)) | ConvertFrom-Json
if (-not $claims.oid) { throw "Cannot determine the signed-in caller's object ID." }
$adminRole = "e79298df-d852-4c6d-84f9-5d13249d1e55"
$assignments = @(Invoke-AzJson -ArgsList @("role", "assignment", "list", "--scope", $chaosAgent.id, "-o", "json"))
if (-not ($assignments | Where-Object { $_.principalId -eq $claims.oid -and $_.roleDefinitionId -like "*/$adminRole" })) {
    [void](Invoke-AzJson -ArgsList @("role", "assignment", "create", "--assignee-object-id", $claims.oid,
        "--role", $adminRole, "--scope", $chaosAgent.id, "-o", "json"))
    Write-Host "Granted SRE Agent Administrator to the caller; RBAC propagation may require a rerun." -ForegroundColor Yellow
}

foreach ($target in @($agent, $chaosAgent)) {
    $connectorBase = "$armBase/$($target.name)/connectors"
    [void](Invoke-ArmRest -Method "PUT" -Url "$connectorBase/log-analytics?api-version=$apiVersion" -Body @{
        properties = @{
            dataConnectorType = "LogAnalytics"; dataSource = $workspace.id; identity = "system"
            extendedProperties = @{ armResourceId = $workspace.id; resource = @{ name = $WorkspaceName } }
        }
    })
    [void](Invoke-ArmRest -Method "PUT" -Url "$connectorBase/azure-monitor?api-version=$apiVersion" -Body @{
        properties = @{
            dataConnectorType = "AzureMonitor"; dataSource = "/subscriptions/$SubscriptionId"; identity = "system"
            extendedProperties = @{ armResourceId = "/subscriptions/$SubscriptionId"; lookbackDays = 7 }
        }
    })
}

$invokeChaos = Join-Path $PSScriptRoot "invoke-arc-chaos.ps1"
$randomPayload = & $invokeChaos -Mode random -DurationMinutes $FaultDurationMinutes -Port $Port -ScriptOnly
$statusPayload = & $invokeChaos -Mode status -Port $Port -ScriptOnly
$resetPayload = & $invokeChaos -Mode reset -Port $Port -ScriptOnly
$runbook = Get-Content -Raw (Join-Path (Split-Path -Parent $PSScriptRoot) "sre-agent\knowledge\caldova-expense-runbook.md")
$arcInstructions = @"
Authorized LAB target ONLY: $($machine.id), region $($machine.location).
Use your Azure CLI execution tool to run az connectedmachine run-command create
with --subscription '$SubscriptionId' --resource-group '$HybridResourceGroup'
--machine-name '$MachineName' --location '$($machine.location)' and the run-command name
specified below. Pass the supplied PowerShell payload as --script (use a file or
an SDK string argument to preserve quoting). This executes on the Windows host
over Arc, NOT in your local shell. No repository checkout or local pwsh is needed.
Check provisioningState AND instanceView.executionState/exitCode; if instanceView
is missing, read/poll the run-command resource with instanceView expanded.
Do not treat successful ARM submission as successful execution. Report stderr or
timeouts explicitly. Do not create additional schedules or change these schedules.
"@
$chaosLimits = @"
Only create/update the named Arc run-command resources on this machine. Do not
modify other Azure resources, machines, database permissions, or networks.
"@
$chaosPrompt = @"
Run one randomized Caldova Expense LAB fault drill.
$arcInstructions
$chaosLimits
First inspect current status using run-command name caldova-chaos-status:
~~~powershell
$statusPayload
~~~
If the pool is stopped, health is not HTTP 200, or an unexpired chaos mode is
active, report an existing incident and skip injection; do not stack faults.
The raw chaos.json file can retain an expired mode: compare expiresUtc to UTC now
and check the effective mode in the health response before deciding it is active.
Otherwise execute the following payload EXACTLY ONCE using run-command name
caldova-chaos. It chooses randomly at execution time from sap-unavailable,
sql-lock, db-auth-broken, cpu-pressure, and apppool-stop. Do not choose a favorite.
~~~powershell
$randomPayload
~~~
Do not reset or fix the fault: the monitoring agent owns recovery. Record UTC
injection time, selected mode, target, execution result, and expected telemetry.
Non-pool faults expire after $FaultDurationMinutes minutes as a fallback; a stopped
pool requires explicit recovery. A resulting unhealthy service is expected,
but a failed Arc command is not a successful injection.
"@
$monitorPrompt = @"
Monitor Caldova Expense now; if any issue is found, investigate it and fix it
autonomously WITHOUT human approval.
Scope: Arc machine '$MachineName' ($($machine.id)), Log Analytics workspace
'$WorkspaceName' ($($workspace.id), workspace customer ID $($workspace.customerId)).
Use Azure Monitor to inspect fired/unresolved alerts for this target and query
Log Analytics over the last 40 minutes (overlap for ingestion delay). Correlate
Heartbeat, W3CIISLog, Event, Perf, and CaldovaExpenseApp_CL; filter all data to this
machine/application. Detect 5xx, latency, CPU pressure, missing heartbeats/telemetry,
and CaldovaExpense error events 5001-5005 even when no alert rule has fired.
No data or a query failure is NOT proof of health. Report monitoring gaps.
Use the runbook below to identify impact, onset, evidence, and likely root cause.
$arcInstructions
Inspect live state before deciding to remediate; old errors may already be resolved.
Use run-command name caldova-monitor-status with this payload:
~~~powershell
$statusPayload
~~~
If the issue is an active lab chaos mode or a stopped CaldovaExpensePool, execute
this reset payload using run-command name caldova-monitor-reset:
~~~powershell
$resetPayload
~~~
For ANY other root cause you identify, you are authorized and expected to fix it
as well. On the host, use additional Arc run commands named caldova-monitor-fix-*
(for example: restart IIS, the app pool, the site, SQL Server, or the Azure Monitor
Agent; restore application or IIS configuration; free disk space; stop runaway
processes). In Azure, you may repair lab resources in '$HybridResourceGroup' and
'$WorkspaceResourceGroup' (for example: Arc machine extensions such as
AzureMonitorWindowsAgent, data collection rule associations, alert rules). Prefer
the least disruptive reversible fix, record the before-state of anything you
change, and fix the root cause rather than only the symptom. Do not delete data,
resources, or databases; do not touch resources outside these resource groups or
other machines. If a fix is impossible with your permissions or would require
destructive changes, report the blocker and the exact recommended action.
After any fix, check Arc execution success, pool Started, chaos mode normal,
/api/health HTTP 200, GET /api/expenses HTTP 200, and a synthetic expense POST
with syncSap=true (label it as a lab recovery probe). Health alone does not check
expense queries or SAP sync. Requery recent telemetry, allowing for ingestion delay; distinguish
historical errors from new failures. Report recovery only when live probes pass.
If healthy, report no active issue and make no changes. Always summarize UTC scan
time, evidence, diagnosis, actions, verification, and any unresolved issue.

Runbook (target IDs and port above override runbook defaults):
$runbook
"@

# Schedule recovery first: an authorization failure must not leave new recurring faults enabled.
Set-ScheduledTask -Agent $agent -Name "caldova-monitor-and-repair" -Cron "*/30 * * * *" `
    -Description "Monitor Azure Monitor, investigate, and repair Caldova lab faults every 30 minutes." -Prompt $monitorPrompt
Set-ScheduledTask -Agent $chaosAgent -Name "caldova-hourly-chaos" -Cron "5 * * * *" `
    -Description "Inject one random Caldova lab fault hourly, five minutes after the hour." -Prompt $chaosPrompt
