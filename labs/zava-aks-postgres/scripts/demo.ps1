#Requires -Version 7.4
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)][ValidateSet('Deploy', 'Check', 'Reset', 'Remove')][string]$Action,
    [string]$Profile = (Join-Path $PSScriptRoot '..\demo.local.json'),
    [ValidateSet('Database', 'Network', 'Performance', 'BadDeploy', 'Compound')][string]$Scenario,
    [ValidateRange(60, 3600)][int]$RecoveryTimeoutSeconds = 900
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '_demo-helpers.ps1')
. (Join-Path $PSScriptRoot '_aks-helpers.ps1')
. (Join-Path $PSScriptRoot '_sre-config.ps1')
$settings = Read-ZavaDemoProfile $Profile
$lab = Split-Path $PSScriptRoot -Parent
if ($Action -eq 'Reset' -and -not $Scenario) { throw 'Reset requires -Scenario. It never resets unrelated scenarios automatically.' }
if ($Scenario -and $Action -ne 'Reset') { throw '-Scenario is supported only with Reset.' }
if ($Action -eq 'Deploy' -and [datetime]::ParseExact($settings.Expiry, 'yyyy-MM-dd', [cultureinfo]::InvariantCulture).Date -lt (Get-Date).Date) {
    throw 'Set a current/future Expiry in the profile before provisioning.'
}
$target = "$($settings.TenantId) / $($settings.SubscriptionId) / $($settings.Location) / $($settings.ResourceGroup)"
Write-Host "Target: $target"
if ($Action -eq 'Deploy') {
    Write-Host 'Estimated infrastructure: USD 1,500-1,800/month PLUS SRE consumption and variable telemetry/egress/build costs. Not a spending cap.'
    Write-Host 'Includes HTTP ingress, autonomous/High SRE access, RG remediation permissions and subscription Reader. Expiry is a tag, not automatic teardown.'
}
if (($Action -ne 'Check' -or $WhatIfPreference) -and -not $PSCmdlet.ShouldProcess($target, "$Action $Scenario demo resources")) { return }

$values = @{
    AZURE_CONFIG_DIR = Join-Path $lab '.azure\demo-kit\cli'
    AZD_CONFIG_DIR = Join-Path $lab '.azure\demo-kit\azd'
    AZURE_SUBSCRIPTION_ID = $settings.SubscriptionId
    AZURE_TENANT_ID = $settings.TenantId
    AZURE_LOCATION = $settings.Location
    AZURE_ENV_NAME = $settings.EnvironmentName
    RESOURCE_GROUP = $settings.ResourceGroup
    ZAVA_RG_NAME = $settings.ResourceGroup
    ZAVA_RESOURCE_TAGS = (@{ owner = $settings.Owner; expiry = $settings.Expiry } | ConvertTo-Json -Compress)
}
$saved = @{}
foreach ($key in $values.Keys) {
    $saved[$key] = [Environment]::GetEnvironmentVariable($key)
    [Environment]::SetEnvironmentVariable($key, $values[$key])
}
Push-Location $lab
try {
    foreach ($tool in @('az', 'azd', 'pwsh')) { $null = Get-Command $tool -ErrorAction Stop }
    $accounts = @(Get-ZavaDemoAzJson @('account', 'list'))
    if (-not $accounts.Count) {
        Invoke-ZavaDemoNative az @('login', '--tenant', $settings.TenantId, '--output', 'none')
    }
    Assert-ZavaDemoContext $settings
    if ($Action -in @('Deploy', 'Remove')) {
        Invoke-ZavaDemoNative azd @('config', 'set', 'auth.useAzCliAuth', 'true')
        $envFile = Join-Path $lab ".azure\$($settings.EnvironmentName)\.env"
        if (Test-Path -LiteralPath $envFile) {
            $lines = @(Invoke-ZavaDemoNative azd @('env', 'get-values', '--environment', $settings.EnvironmentName))
            $existing = @{}
            foreach ($line in $lines) {
                if ("$line" -match '^([A-Z_]+)="?([^"]*)"?$') { $existing[$Matches[1]] = $Matches[2] }
            }
            foreach ($key in @('AZURE_SUBSCRIPTION_ID', 'AZURE_TENANT_ID', 'AZURE_LOCATION', 'RESOURCE_GROUP', 'ZAVA_RG_NAME')) {
                if ($existing[$key] -and $existing[$key] -ne $values[$key]) { throw "Existing azd environment $key differs from this profile. No provisioning/removal was run." }
            }
            if ($Action -eq 'Remove' -and (-not $existing['AZURE_SUBSCRIPTION_ID'] -or
                -not ($existing['RESOURCE_GROUP'] -or $existing['ZAVA_RG_NAME']))) {
                throw 'Remove requires saved subscription and resource-group bindings in the original azd environment.'
            }
        } elseif ($Action -eq 'Remove') {
            throw 'Remove requires the original local azd environment for subscription-role and AMPLS cleanup. Do not replace it with a guessed environment.'
        } else {
            $groupExists = Get-ZavaDemoAzJson @('group', 'exists', '-n', $settings.ResourceGroup)
            if ($groupExists) { throw 'Target RG already exists but its local azd environment is missing. Restore the original environment instead of adopting unknown resources.' }
            Invoke-ZavaDemoNative azd @('env', 'new', $settings.EnvironmentName, '--subscription', $settings.SubscriptionId, '--location', $settings.Location, '--no-prompt')
        }
        if ($Action -eq 'Deploy') {
            $arguments = @('env', 'set')
            foreach ($key in @('AZURE_SUBSCRIPTION_ID', 'AZURE_TENANT_ID', 'AZURE_LOCATION', 'ZAVA_RG_NAME', 'ZAVA_RESOURCE_TAGS')) {
                $arguments += "$key=$($values[$key])"
            }
            Invoke-ZavaDemoNative azd ($arguments + @('--environment', $settings.EnvironmentName))
            Invoke-ZavaDemoNative azd @('provision', '--preview', '--environment', $settings.EnvironmentName, '--no-prompt')
            Invoke-ZavaDemoNative azd @('up', '--environment', $settings.EnvironmentName, '--no-prompt')
            Test-ZavaDemo $settings $lab
        } else {
            $ids = @()
            if (Get-ZavaDemoAzJson @('group', 'exists', '-n', $settings.ResourceGroup)) {
                $identities = @(Get-ZavaDemoAzJson @('identity', 'list', '-g', $settings.ResourceGroup))
                $ids = @($identities | Where-Object name -Like 'id-sre-agent-*' | ForEach-Object principalId)
            }
            if ($existing['SRE_AGENT_PRINCIPAL_ID']) { $ids += $existing['SRE_AGENT_PRINCIPAL_ID'] }
            $ids = @($ids | Sort-Object -Unique)
            if (-not $ids.Count) { throw 'Cannot verify external subscription-role cleanup without the saved/live SRE identity. No removal was run.' }
            Invoke-ZavaDemoNative azd @('down', '--environment', $settings.EnvironmentName, '--force', '--purge', '--no-prompt')
            if (Get-ZavaDemoAzJson @('group', 'exists', '-n', $settings.ResourceGroup)) { throw 'Resource group still exists after teardown.' }
            foreach ($id in $ids) {
                $roles = @(Get-ZavaDemoAzJson @('role', 'assignment', 'list', '--assignee-object-id', $id, '--all'))
                if (@($roles | Where-Object { $_.scope -eq "/subscriptions/$($settings.SubscriptionId)" -and $_.roleDefinitionName -eq 'Reader' }).Count) {
                    throw "Residual subscription Reader assignment for $id. Cleanup is incomplete."
                }
            }
            Write-Host 'Removal verified: resource group absent and runtime subscription Reader assignments absent.' -ForegroundColor Green
        }
    } elseif ($Action -eq 'Reset') {
        $resources = @(Get-ZavaDemoAzJson @('resource', 'list', '-g', $settings.ResourceGroup))
        $aks = Get-ZavaDemoSingleResource $resources 'Microsoft.ContainerService/managedClusters'
        $scripts = @{ Database = 'fix-sql.ps1'; Network = 'fix-network.ps1'; Performance = 'fix-db-perf.ps1'; BadDeploy = 'fix-bad-deploy.ps1'; Compound = 'fix-compound.ps1' }
        $arguments = @('-NoProfile', '-File', (Join-Path $lab ".github\skills\running-demo\scripts\$($scripts[$Scenario])"), '-ResourceGroup', $settings.ResourceGroup)
        if ($Scenario -ne 'Database') { $arguments += @('-ClusterName', $aks.name) }
        Invoke-ZavaDemoNative pwsh $arguments
        $cluster = Get-ZavaDemoAzJson @('aks', 'show', '--ids', $aks.id)
        $address = Get-ZavaDemoIngressAddress $cluster.nodeResourceGroup
        if ($Scenario -in @('Performance', 'Compound')) {
            $diag = Invoke-RestMethod "http://$address/api/diagnostics" -TimeoutSec 30
            foreach ($name in @('idx_products_category', 'idx_products_category_name')) {
                if ($name -notin $diag.indexes.index_name) { throw "Reset did not restore $name." }
            }
            $result = Invoke-AksCommand -ResourceGroup $settings.ResourceGroup -ClusterName $aks.name -Command 'kubectl get job zava-cat-load -n zava-demo --ignore-not-found -o name' -Quiet
            Assert-AksCommandSucceeded $result 'Load job cleanup verification'
            if ($result.logs.Trim()) { throw 'Load job still exists after reset.' }
            Write-Host 'Indexes restored and load job absent; comparable-load performance must still be rehearsed.'
        }
        if ($Scenario -eq 'Network') {
            $result = Invoke-AksCommand -ResourceGroup $settings.ResourceGroup -ClusterName $aks.name -Command 'kubectl get networkpolicy database-tier-isolation -n zava-demo --ignore-not-found -o name' -Quiet
            Assert-AksCommandSucceeded $result 'NetworkPolicy cleanup verification'
            if ($result.logs.Trim()) { throw 'Demo NetworkPolicy still exists after reset.' }
            $nsg = Get-ZavaDemoSingleResource $resources 'Microsoft.Network/networkSecurityGroups'
            $rules = Get-ZavaDemoAzJson @('network', 'nsg', 'show', '--ids', $nsg.id)
            if (@($rules.securityRules | Where-Object name -eq 'restrict-egress-database-tier').Count) {
                throw 'The demo NSG deny rule still exists after reset.'
            }
        }
        if ($Scenario -in @('BadDeploy', 'Compound')) {
            $result = Invoke-AksCommand -ResourceGroup $settings.ResourceGroup -ClusterName $aks.name -Command 'kubectl get deployment zava-api -n zava-demo -o json' -Quiet
            Assert-AksCommandSucceeded $result 'Bad deployment cleanup verification'
            $deployment = $result.logs | ConvertFrom-Json
            if (@($deployment.spec.template.spec.containers.env | Where-Object { $_.name -eq 'FAULT_INJECT' -and $_.value }).Count) {
                throw 'FAULT_INJECT remains configured after reset.'
            }
        }
        Wait-ZavaDemoRecovery $settings $address $RecoveryTimeoutSeconds
        Test-ZavaDemo $settings $lab
        Write-Host 'Operator reset completed; this is not evidence of autonomous agent recovery.' -ForegroundColor Yellow
    } else {
        Test-ZavaDemo $settings $lab
    }
} finally {
    Pop-Location
    foreach ($key in $saved.Keys) {
        $previous = if ($null -eq $saved[$key]) { [NullString]::Value } else { $saved[$key] }
        [Environment]::SetEnvironmentVariable($key, $previous)
    }
}
