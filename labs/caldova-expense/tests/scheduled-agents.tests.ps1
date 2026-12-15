$labRoot = Split-Path -Parent $PSScriptRoot
$setupScript = Join-Path $labRoot "azure\3-setup-scheduled-agents.ps1"
$chaosScript = Join-Path $labRoot "azure\invoke-arc-chaos.ps1"

function Invoke-SetupFixture {
    param([int] $Runs = 1, [string] $Failure = "")
    $scope = "/subscriptions/test-sub/resourceGroups/hybrid-test"
    $agentBase = "/subscriptions/test-sub/resourceGroups/agents-test/providers/Microsoft.App/agents"
    $fixture = @{
        Agents = @{}
        Roles = @()
        Tasks = @{}
        Creates = 0
        TaskWrites = @()
        Error = $null
    }
    $fixture.Agents["repair-test"] = @{
        id = "$agentBase/repair-test"; name = "repair-test"; location = "swedencentral"
        identity = @{ principalId = "repair-system" }
        properties = @{
            provisioningState = "Succeeded"; agentEndpoint = "https://repair-test.example.invalid"
            actionConfiguration = @{ identity = "/identities/repair"; accessLevel = "Low"; mode = "Review" }
            logConfiguration = @{ applicationInsightsConfiguration = @{
                appId = "shared-insights"
                applicationInsightsResourceId = "/insights/shared"
                connectionString = $null
            } }
            defaultModel = @{ provider = "MicrosoftFoundry"; name = "Automatic" }
        }
    }

    function Get-Option {
        param($Options, [string] $Name)
        $index = [Array]::IndexOf($Options, $Name)
        if ($index -lt 0) { throw "Missing CLI option $Name" }
        return $Options[$index + 1]
    }
    function az {
        $options = @($args)
        $global:LASTEXITCODE = 0
        $verb = ($options | Select-Object -First 3) -join " "
        $result = switch -Wildcard ($verb) {
            "account set *" { $null; break }
            "account show *" { @{ id = "test-sub" }; break }
            "account get-access-token *" {
                if ($Failure -eq "token") { $global:LASTEXITCODE = 1; return }
                $claims = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"oid":"operator"}'))
                @{ accessToken = "header.$claims.signature" }
                break
            }
            "monitor log-analytics workspace" {
                @{ id = "$scope/providers/Microsoft.OperationalInsights/workspaces/law-test"; customerId = "workspace-guid" }
                break
            }
            "resource list *" { @($fixture.Agents.Values); break }
            "resource show *" {
                if ($options -contains "--ids") {
                    if ((Get-Option $options "--ids") -ne "/insights/shared") { throw "Unexpected resource ID" }
                    @{ properties = @{ ConnectionString = "fixture-connection-string" } }
                } elseif ((Get-Option $options "--resource-type") -eq "Microsoft.HybridCompute/machines") {
                    @{ id = "$scope/providers/Microsoft.HybridCompute/machines/host-test"; location = "eastus2" }
                } else {
                    $fixture.Agents[(Get-Option $options "-n")]
                }
                break
            }
            "identity create *" { @{ id = "/identities/chaos"; principalId = "chaos-action" }; break }
            "identity show *" {
                @{ principalId = if ((Get-Option $options "--ids") -eq "/identities/repair") { "repair-action" } else { "chaos-action" } }
                break
            }
            "role assignment list" {
                $roleScope = Get-Option $options "--scope"
                @($fixture.Roles | Where-Object { $_.scope -eq $roleScope })
                break
            }
            "role assignment create" {
                $role = @{
                    principalId = Get-Option $options "--assignee-object-id"
                    roleDefinitionId = "/roles/$(Get-Option $options '--role')"
                    scope = Get-Option $options "--scope"
                }
                $fixture.Roles += $role
                $role
                break
            }
            "rest --method *" {
                $url = Get-Option $options "--url"
                $bodyPath = (Get-Option $options "--body").Substring(1)
                $body = Get-Content -Raw $bodyPath | ConvertFrom-Json
                if ($url -match "/connectors/") { @{}; break }
                if ((Get-Option $options "--method") -eq "PUT") {
                    if ($body.properties.logConfiguration.applicationInsightsConfiguration.connectionString -ne "fixture-connection-string") {
                        throw "The Application Insights connection string must be restored before creation"
                    }
                    $fixture.Creates++
                    $fixture.Agents["chaos-test"] = @{
                        id = "$agentBase/chaos-test"; name = "chaos-test"; location = $body.location
                        identity = @{ principalId = "chaos-system" }
                        properties = @{
                            provisioningState = "Succeeded"; agentEndpoint = "https://chaos-test.example.invalid"
                            actionConfiguration = $body.properties.actionConfiguration
                            logConfiguration = $body.properties.logConfiguration
                        }
                    }
                } else {
                    $fixture.Agents["repair-test"].properties.actionConfiguration = $body.properties.actionConfiguration
                }
                @{}
                break
            }
            default { throw "Unexpected Azure CLI call: $($options -join ' ')" }
        }
        if ($null -ne $result) { ConvertTo-Json -InputObject $result -Depth 30 -Compress }
    }
    function Invoke-RestMethod {
        param($Uri, $Method, $Headers, $ContentType, $Body, $TimeoutSec)
        if ($Method -eq "Put") {
            if ($Failure -eq "monitor-write" -and $Uri -like "*repair-test*") {
                throw "Simulated monitoring task write failure"
            }
            $fixture.TaskWrites += $Uri
            $fixture.Tasks[$Uri] = $Body | ConvertFrom-Json
            if ($fixture.Tasks[$Uri].properties.status -ne "Active") {
                throw "The scheduled task API requires status Active, not isEnabled"
            }
        } elseif ($Method -eq "Get") {
            if ($Failure -eq "readback") {
                return @{ properties = @{ cronExpression = "wrong" } }
            }
            return $fixture.Tasks[$Uri]
        } else { throw "Unexpected data-plane method $Method" }
    }
    for ($run = 0; $run -lt $Runs; $run++) {
        try {
            & $setupScript -SubscriptionId "test-sub" -AgentResourceGroup "agents-test" `
                -AgentName "repair-test" -ChaosAgentName "chaos-test" -HybridResourceGroup "hybrid-test" `
                -WorkspaceName "law-test" -MachineName "host-test" -Port 8090
        }
        catch {
            $fixture.Error = $_
            break
        }
    }
    return $fixture
}

Describe "Caldova scheduled agents" {
    It "creates both autonomous schedules and grants machine-scoped actions while preserving interactive review" {
        $state = Invoke-SetupFixture
        $state.Error | Should BeNullOrEmpty
        $state.Creates | Should Be 1
        $state.Tasks.Count | Should Be 2
        $monitor = $state.Tasks["https://repair-test.example.invalid/api/v2/extendedAgent/scheduledtasks/caldova-monitor-and-repair"]
        $chaos = $state.Tasks["https://chaos-test.example.invalid/api/v2/extendedAgent/scheduledtasks/caldova-hourly-chaos"]
        $monitor.properties.cronExpression | Should Be "*/30 * * * *"
        $chaos.properties.cronExpression | Should Be "5 * * * *"
        $monitor.properties.agentMode | Should Be "autonomous"
        $chaos.properties.agentMode | Should Be "autonomous"
        $monitor.properties.status | Should Be "Active"
        $chaos.properties.status | Should Be "Active"
        $monitor.properties.agentPrompt | Should Match "host-test"
        $monitor.properties.agentPrompt | Should Match "law-test"
        $monitor.properties.agentPrompt | Should Match '\$port = 8090'
        $monitor.properties.agentPrompt | Should Match "reset"
        $monitor.properties.agentPrompt | Should Match "ANY other root cause"
        $monitor.properties.agentPrompt | Should Not Match "Only create/update the named Arc run-command"
        $chaos.properties.agentPrompt | Should Match "Only create/update the named Arc run-command"
        $chaos.properties.agentPrompt | Should Match '\$mode = ''random'''
        $chaos.properties.agentPrompt | Should Match '\$duration = 55'
        $state.Agents["repair-test"].properties.actionConfiguration.accessLevel | Should Be "High"
        $state.Agents["repair-test"].properties.actionConfiguration.mode | Should Be "Review"
        $state.Agents["chaos-test"].properties.logConfiguration.applicationInsightsConfiguration.appId | Should Be "shared-insights"
        $arcRoles = @($state.Roles | Where-Object { $_.roleDefinitionId -like "*/cd570a14-e51a-42ad-bac8-bafd67325302" })
        $arcRoles.Count | Should Be 4
        foreach ($role in $arcRoles) {
            $role.scope | Should Be "/subscriptions/test-sub/resourceGroups/hybrid-test/providers/Microsoft.HybridCompute/machines/host-test"
        }
        $contributors = @($state.Roles | Where-Object { $_.roleDefinitionId -like "*/b24988ac-6180-42a0-ab88-20f7382dd24c" })
        ($contributors.principalId | Sort-Object) -join "," | Should Be "repair-action,repair-system"
        foreach ($role in $contributors) {
            $role.scope | Should Be "/subscriptions/test-sub/resourceGroups/hybrid-test"
        }
    }

    It "updates the same tasks without recreating the agent or duplicating role assignments" {
        $state = Invoke-SetupFixture -Runs 2
        $state.Error | Should BeNullOrEmpty
        $state.Creates | Should Be 1
        $state.Tasks.Count | Should Be 2
        $state.Roles.Count | Should Be 17
    }

    It "fails before creating an agent when data-plane authentication fails" {
        $state = Invoke-SetupFixture -Failure "token"
        $state.Error | Should Not BeNullOrEmpty
        $state.Creates | Should Be 0
        $state.Tasks.Count | Should Be 0
    }

    It "does not schedule faults when creating the monitoring task fails" {
        $state = Invoke-SetupFixture -Failure "monitor-write"
        $state.Error.Exception.Message | Should Match "Simulated monitoring task write failure"
        $state.Tasks.Count | Should Be 0
    }

    It "does not schedule faults if the monitoring task readback differs" {
        $state = Invoke-SetupFixture -Failure "readback"
        $state.Error.Exception.Message | Should Match "did not persist"
        $state.Tasks.Count | Should Be 1
    }
}

Describe "Caldova remote chaos payloads" {
    It "renders valid offline payloads and selects random faults at execution time" {
        function az { throw "ScriptOnly must not contact Azure" }
        foreach ($mode in @("status", "random", "reset", "sap-unavailable", "sql-lock", "db-auth-broken", "cpu-pressure", "apppool-stop")) {
            $payload = & $chaosScript -Mode $mode -ScriptOnly
            $parseErrors = $null
            [void][System.Management.Automation.Language.Parser]::ParseInput($payload, [ref]$null, [ref]$parseErrors)
            $parseErrors.Count | Should Be 0
            $payload | Should Match ([regex]::Escape("`$mode = '$mode'"))
            $payload | Should Match "Get-Random"
        }
    }

    It "randomly chooses only injectable modes on the remote host, excluding status and reset" {
        function az { throw "ScriptOnly must not contact Azure" }
        function Get-Random {
            $choices = @($input)
            $script:randomChoices = $choices
            return $choices[-1]
        }
        $payload = & $chaosScript -Mode random -ScriptOnly
        $selectionCode = ($payload -split [regex]::Escape('$duration ='))[0]
        $selected = & ([scriptblock]::Create($selectionCode + "`n`$mode"))
        $selected | Should Be $script:randomChoices[-1]
        $modeAttribute = (Get-Command $chaosScript).Parameters["Mode"].Attributes |
            Where-Object { $_ -is [System.Management.Automation.ValidateSetAttribute] }
        $expected = $modeAttribute.ValidValues | Where-Object { $_ -notin @("random", "status", "reset") } | Sort-Object
        ($script:randomChoices | Sort-Object) -join "," | Should Be ($expected -join ",")
    }
}
