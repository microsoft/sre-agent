function Read-ZavaDemoProfile {
    param([string]$Path)
    $profile = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable
    foreach ($key in @('EnvironmentName', 'TenantId', 'SubscriptionId', 'Location', 'Owner', 'Expiry')) {
        if ($profile[$key] -isnot [string] -or [string]::IsNullOrWhiteSpace($profile[$key])) {
            throw "Profile requires a nonempty string: $key"
        }
    }
    foreach ($key in @('TenantId', 'SubscriptionId')) {
        $id = [guid]::Empty
        if (-not [guid]::TryParse($profile[$key], [ref]$id) -or $id -eq [guid]::Empty) {
            throw "Profile $key must be a non-placeholder GUID."
        }
        $profile[$key] = $id.ToString()
    }
    if ($profile.EnvironmentName -cnotmatch '^[a-z][a-z0-9-]{2,39}$') {
        throw 'EnvironmentName must be 3-40 lowercase letters, digits or hyphens, starting with a letter.'
    }
    if ($profile.Location -cnotmatch '^[a-z][a-z0-9]+$') { throw 'Location must be an Azure region name such as swedencentral.' }
    if ($profile.Owner -eq 'replace-with-responsible-owner') { throw 'Replace the example Owner before using the profile.' }
    $expiry = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($profile.Expiry, 'yyyy-MM-dd',
        [cultureinfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$expiry)) {
        throw 'Expiry must be a real date in yyyy-MM-dd format.'
    }
    $profile.ResourceGroup = "rg-$($profile.EnvironmentName)"
    return $profile
}

function Invoke-ZavaDemoNative {
    param([string]$Tool, [string[]]$Arguments)
    & $Tool @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Tool $($Arguments[0]) failed (exit $LASTEXITCODE). No automatic retry was made." }
}

function Get-ZavaDemoAzJson {
    param([string[]]$Arguments)
    $raw = & az @Arguments --output json --only-show-errors | Out-String
    if ($LASTEXITCODE -ne 0) { throw "Azure read failed: az $($Arguments -join ' '). See CLI diagnostics above." }
    try { ConvertFrom-Json -InputObject $raw -ErrorAction Stop }
    catch { throw "Azure read did not return valid JSON: az $($Arguments -join ' ')." }
}

function Assert-ZavaDemoContext {
    param([hashtable]$Profile)
    $account = Get-ZavaDemoAzJson @('account', 'show', '--subscription', $Profile.SubscriptionId)
    if ($account.id -ne $Profile.SubscriptionId -or $account.tenantId -ne $Profile.TenantId) {
        throw 'Azure subscription/tenant does not match the profile. No resource operation was performed.'
    }
    Invoke-ZavaDemoNative az @('account', 'set', '--subscription', $Profile.SubscriptionId)
}

function Get-ZavaDemoSingleResource {
    param([object[]]$Resources, [string]$Type)
    $matches = @($Resources | Where-Object type -eq $Type)
    if ($matches.Count -ne 1) { throw "Expected exactly one $Type in the target resource group; found $($matches.Count)." }
    return $matches[0]
}

function Get-ZavaDemoIngressAddress {
    param([string]$NodeResourceGroup)
    $loadBalancers = @(Get-ZavaDemoAzJson @('network', 'lb', 'list', '-g', $NodeResourceGroup))
    $ids = @(@(
        foreach ($lb in $loadBalancers) {
            foreach ($rule in $lb.loadBalancingRules) {
                if ($rule.frontendPort -eq 80 -and $rule.protocol -eq 'Tcp') {
                    foreach ($frontend in $lb.frontendIPConfigurations) {
                        if ($frontend.id -eq $rule.frontendIPConfiguration.id -and $frontend.publicIPAddress.id) {
                            $frontend.publicIPAddress.id
                        }
                    }
                }
            }
        }
    ) | Sort-Object -Unique)
    if (@($ids).Count -ne 1) { throw 'Could not identify exactly one public HTTP load-balancer frontend. No IP was guessed.' }
    $ip = Get-ZavaDemoAzJson @('network', 'public-ip', 'show', '--ids', $ids[0])
    $parsed = $null
    if (-not [Net.IPAddress]::TryParse([string]$ip.ipAddress, [ref]$parsed) -or
        $parsed.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) {
        throw 'Ingress does not have a valid public IPv4 address.'
    }
    return $parsed.ToString()
}

function Set-ZavaDemoIngressRule {
    param([string]$ResourceGroup, [string]$ClusterName, [string]$Address)
    $parsed = $null
    if (-not [Net.IPAddress]::TryParse($Address, [ref]$parsed) -or
        $parsed.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) {
        throw 'Refusing to configure ingress for an invalid IPv4 address.'
    }
    $cluster = Get-ZavaDemoAzJson @('aks', 'show', '-g', $ResourceGroup, '-n', $ClusterName)
    $subnets = @($cluster.agentPoolProfiles.vnetSubnetId | Sort-Object -Unique)
    if ($subnets.Count -ne 1) { throw 'Expected exactly one AKS node subnet; refusing to guess the ingress NSG.' }
    $subnet = Get-ZavaDemoAzJson @('network', 'vnet', 'subnet', 'show', '--ids', $subnets[0])
    $nsgId = [string]$subnet.networkSecurityGroup.id
    $expectedPrefix = "$($cluster.id.Split('/')[0..4] -join '/')/providers/Microsoft.Network/networkSecurityGroups/"
    if (-not $nsgId.StartsWith($expectedPrefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'AKS subnet NSG is missing or outside the target resource group. No rule was written.'
    }
    $nsg = Get-ZavaDemoAzJson @('network', 'nsg', 'show', '--ids', $nsgId)
    $name = 'allow-zava-ingress-http'
    if (@($nsg.securityRules | Where-Object { $_.direction -eq 'Inbound' -and $_.priority -eq 500 -and $_.name -ne $name }).Count) {
        throw 'NSG inbound priority 500 belongs to another rule. Resolve the conflict; no rule was written.'
    }
    Invoke-ZavaDemoNative az @('network', 'nsg', 'rule', 'create', '-g', $ResourceGroup,
        '--nsg-name', $nsg.name, '--name', $name, '--priority', '500', '--direction', 'Inbound',
        '--access', 'Allow', '--protocol', 'Tcp', '--source-address-prefixes', 'Internet',
        '--source-port-ranges', '*', '--destination-address-prefixes', $Address,
        '--destination-port-ranges', '80', '--description', 'Zava public HTTP restricted to the discovered ingress VIP',
        '--output', 'none')
    $rule = Get-ZavaDemoAzJson @('network', 'nsg', 'rule', 'show', '-g', $ResourceGroup, '--nsg-name', $nsg.name, '-n', $name)
    if ($rule.provisioningState -ne 'Succeeded' -or $rule.destinationAddressPrefix -ne $Address -or
        $rule.destinationPortRange -ne '80' -or $rule.sourceAddressPrefix -ne 'Internet' -or
        $rule.protocol -ne 'Tcp' -or $rule.access -ne 'Allow' -or $rule.direction -ne 'Inbound' -or
        $rule.priority -ne 500 -or $rule.sourcePortRange -ne '*') {
        throw 'VIP-scoped ingress rule readback did not match the requested configuration.'
    }
}

function Get-ZavaDemoFiredAlerts {
    param([hashtable]$Profile)
    $url = "https://management.azure.com/subscriptions/$($Profile.SubscriptionId)/resourceGroups/$($Profile.ResourceGroup)/providers/Microsoft.AlertsManagement/alerts?api-version=2019-03-01&monitorCondition=Fired"
    do {
        $page = Get-ZavaDemoAzJson @('rest', '--method', 'get', '--url', $url)
        foreach ($alert in $page.value) {
            $ruleName = ([string]$alert.properties.essentials.alertRule -split '/')[-1]
            if ($ruleName -in @('postgres-unreachable', 'Zava-products-query-slow', 'Zava-http-5xx-errors')) {
                $alert
            }
        }
        $url = $page.nextLink
    } while ($url)
}

function Assert-ZavaDemoPublicHealth {
    param([string]$Address)
    $health = Invoke-RestMethod "http://$Address/api/health" -TimeoutSec 20
    if ($health.status -ne 'healthy' -or $health.db_connected -ne $true) { throw 'Public API/database health is not healthy.' }
    $products = Invoke-RestMethod "http://$Address/api/products" -TimeoutSec 20
    if (@($products).Count -ne 50) { throw "Expected 50 catalog products; found $(@($products).Count)." }
    $store = Invoke-WebRequest "http://$Address/" -TimeoutSec 20
    if ($store.StatusCode -ne 200 -or $store.Content -notmatch 'ALL SYSTEMS OPERATIONAL') {
        throw 'The public storefront is degraded.'
    }
    $diag = Invoke-RestMethod "http://$Address/api/diagnostics" -TimeoutSec 20
    foreach ($name in @('idx_products_category', 'idx_products_category_name')) {
        if ($name -notin $diag.indexes.index_name) { throw "Baseline category index is absent: $name" }
    }
}

function Assert-ZavaDemoRole {
    param([string]$PrincipalId, [string]$Role, [string]$Scope)
    if (-not $PrincipalId) { throw "Missing principal for $Role role verification." }
    $roles = @(Get-ZavaDemoAzJson @('role', 'assignment', 'list', '--assignee-object-id', $PrincipalId, '--all'))
    if (-not @($roles | Where-Object { $_.roleDefinitionName -eq $Role -and $_.scope -eq $Scope }).Count) {
        throw "Missing $Role on $Scope for $PrincipalId."
    }
}

function Test-ZavaDemo {
    param([hashtable]$Profile, [string]$LabRoot)
    $rg = $Profile.ResourceGroup
    $group = Get-ZavaDemoAzJson @('group', 'show', '-n', $rg)
    if ($group.location -ne $Profile.Location -or $group.tags.owner -ne $Profile.Owner -or $group.tags.expiry -ne $Profile.Expiry) {
        throw 'Resource group location or owner/expiry tags do not match the profile.'
    }
    if ([datetime]::ParseExact($Profile.Expiry, 'yyyy-MM-dd', [cultureinfo]::InvariantCulture).Date -lt (Get-Date).Date) {
        throw 'Demo expiry is in the past. Update the profile and resource tags before presenting.'
    }
    $resources = @(Get-ZavaDemoAzJson @('resource', 'list', '-g', $rg))
    $aksResource = Get-ZavaDemoSingleResource $resources 'Microsoft.ContainerService/managedClusters'
    $pgResource = Get-ZavaDemoSingleResource $resources 'Microsoft.DBforPostgreSQL/flexibleServers'
    $agentResource = Get-ZavaDemoSingleResource $resources 'Microsoft.App/agents'
    $aks = Get-ZavaDemoAzJson @('aks', 'show', '--ids', $aksResource.id)
    $pg = Get-ZavaDemoAzJson @('postgres', 'flexible-server', 'show', '--ids', $pgResource.id)
    if ($aks.provisioningState -ne 'Succeeded' -or $aks.powerState.code -ne 'Running' -or $pg.state -ne 'Ready') {
        throw 'AKS must be Running/Succeeded and PostgreSQL must be Ready.'
    }
    $address = Get-ZavaDemoIngressAddress $aks.nodeResourceGroup
    Assert-ZavaDemoPublicHealth $address
    Assert-ZavaRequestTelemetry $rg
    $base = "https://management.azure.com/subscriptions/$($Profile.SubscriptionId)/resourceGroups/$rg"
    $rules = Get-ZavaDemoAzJson @('rest', '--method', 'get', '--url', "$base/providers/Microsoft.Insights/scheduledQueryRules?api-version=2023-03-15-preview")
    foreach ($name in @('postgres-unreachable', 'Zava-products-query-slow', 'Zava-http-5xx-errors')) {
        $rule = @($rules.value | Where-Object name -eq $name)
        if ($rule.Count -ne 1 -or $rule[0].properties.enabled -ne $true -or
            $rule[0].properties.evaluationFrequency -ne 'PT5M' -or $rule[0].properties.windowSize -ne 'PT5M' -or
            @($rule[0].properties.actions.actionGroups).Count -ne 1) {
            throw "Dispatch alert $name is missing or differs from the PT5M enabled contract."
        }
        $action = Get-ZavaDemoAzJson @('resource', 'show', '--ids', $rule[0].properties.actions.actionGroups[0], '--api-version', '2023-01-01')
        if ($action.properties.enabled -ne $true) { throw "Action group for $name is not enabled." }
    }
    if (@(Get-ZavaDemoFiredAlerts $Profile).Count) { throw 'A demo alert condition is still Fired. Wait for monitorCondition Resolved before another demo.' }
    $agent = Get-ZavaDemoAzJson @('resource', 'show', '--ids', $agentResource.id, '--api-version', '2025-05-01-preview')
    if ($agent.properties.provisioningState -ne 'Succeeded' -or $agent.properties.actionConfiguration.mode -ne 'autonomous' -or
        $agent.properties.actionConfiguration.accessLevel -ne 'High' -or $agent.properties.incidentManagementConfiguration.type -ne 'AzMonitor') {
        throw 'SRE Agent provisioning, access, mode, or incident platform does not match the demo.'
    }
    $connectors = Get-ZavaDemoAzJson @('rest', '--method', 'get', '--url', "$($agent.id)/connectors?api-version=2025-05-01-preview")
    foreach ($name in @('app-insights', 'log-analytics', 'azure-monitor', 'learn-docs', 'zava-architecture.md')) {
        $match = @($connectors.value | Where-Object name -eq $name)
        if ($match.Count -ne 1 -or $match[0].properties.provisioningState -ne 'Succeeded') { throw "Connector $name is missing or not Succeeded." }
    }
    $endpoint = [string]$agent.properties.agentEndpoint
    if ($endpoint -notmatch '^https://[a-z0-9.-]+\.azuresre\.ai/?$') { throw 'Unexpected SRE data-plane endpoint; refusing to send credentials.' }
    $token = Get-ZavaDemoAzJson @('account', 'get-access-token', '--resource', 'https://azuresre.dev')
    $headers = @{ Authorization = "Bearer $($token.accessToken)" }
    $collections = @{}
    foreach ($kind in @('tools', 'skills', 'agents', 'incidentFilters')) {
        $parsed = Invoke-RestMethod "$($endpoint.TrimEnd('/'))$(Get-ZavaCollectionPath $kind)" -Headers $headers -MaximumRedirection 0 -TimeoutSec 30
        if ($parsed.PSObject.Properties['nextLink'] -and $parsed.nextLink) { throw "Paginated $kind readback cannot prove full configuration." }
        if ($parsed -is [array]) { $collections[$kind] = @($parsed) }
        elseif ($parsed.PSObject.Properties['value'] -and $parsed.value -is [array]) { $collections[$kind] = @($parsed.value) }
        elseif ($kind -eq 'tools' -and $parsed.data.tools.data -is [array]) { $collections[$kind] = @($parsed.data.tools.data) }
        else { throw "SRE $kind did not return a collection." }
    }
    $identity = Get-ZavaDemoAzJson @('identity', 'show', '--ids', $agent.properties.actionConfiguration.identity)
    Assert-ZavaDemoRole $identity.principalId 'Reader' "/subscriptions/$($Profile.SubscriptionId)"
    Assert-ZavaDemoRole $identity.principalId 'Contributor' $group.id
    Assert-ZavaDemoRole $identity.principalId 'Monitoring Reader' $group.id
    Assert-ZavaDemoRole $identity.principalId 'Azure Kubernetes Service RBAC Cluster Admin' $aks.id
    Assert-ZavaDemoRole $agent.identity.principalId 'Contributor' $group.id
    Assert-ZavaDemoRole $agent.identity.principalId 'Azure Kubernetes Service RBAC Cluster Admin' $aks.id
    $registry = Get-ZavaDemoSingleResource $resources 'Microsoft.ContainerRegistry/registries'
    Assert-ZavaDemoRole $aks.identityProfile.kubeletidentity.objectId 'AcrPull' $registry.id
    $insights = Get-ZavaDemoSingleResource $resources 'Microsoft.Insights/components'
    $identities = @(Get-ZavaDemoAzJson @('identity', 'list', '-g', $rg))
    $appIdentity = @($identities | Where-Object name -Like 'id-Zava-app-*')
    if ($appIdentity.Count -ne 1) { throw 'Expected exactly one app workload identity.' }
    Assert-ZavaDemoRole $appIdentity[0].principalId 'Monitoring Metrics Publisher' $insights.id
    $configuration = Get-ZavaConfiguration (Join-Path $LabRoot 'sre-config') $rg 'SkillOwned' @{
        DB_HOST = $pg.fullyQualifiedDomainName; DB_NAME = 'zava_store'
        SRE_AGENT_CLIENT_ID = $identity.clientId; SRE_AGENT_PRINCIPAL_NAME = $identity.name
    }
    $instructions = Invoke-RestMethod "$($endpoint.TrimEnd('/'))/api/v2/agent/customInstructions" -Headers $headers -MaximumRedirection 0 -TimeoutSec 30
    $plan = New-ZavaSyncPlan $configuration $collections $instructions.instructions
    if (@($plan.Items | Where-Object Action -ne 'skip').Count -or $plan.InstructionsChanged) {
        throw 'Managed SRE configuration differs from this source revision. Check did not overwrite it; review setup-sre-agent drift explicitly.'
    }
    Write-Host "READY: http://$Address/ (50 products, database/indexes, telemetry, alerts, SRE configuration and roles checked)." -ForegroundColor Green
    Write-Host 'No fault-response rehearsal was performed. Action groups are intentionally empty; SRE polls Azure Monitor.'
    Write-Host "SRE portal: https://sre.azure.com/agents$($agent.id)"
}

function Wait-ZavaDemoRecovery {
    param([hashtable]$Profile, [string]$Address, [int]$TimeoutSeconds)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        $health = Invoke-WebRequest "http://$Address/api/health" -SkipHttpErrorCheck -TimeoutSec 20
        $products = Invoke-WebRequest "http://$Address/api/products" -SkipHttpErrorCheck -TimeoutSec 20
        if ($health.StatusCode -eq 200 -and $products.StatusCode -eq 200 -and @(Get-ZavaDemoFiredAlerts $Profile).Count -eq 0) { return }
        Write-Host 'Waiting for public recovery and demo alert monitor conditions to resolve...'
        Start-Sleep -Seconds 30
    } while ($clock.Elapsed.TotalSeconds -lt $TimeoutSeconds)
    throw "Recovery/alert resolution did not complete within $TimeoutSeconds seconds. Do not start another scenario."
}
