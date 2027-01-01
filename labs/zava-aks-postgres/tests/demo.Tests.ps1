#Requires -Version 7.4
$ErrorActionPreference = 'Stop'
$lab = Split-Path $PSScriptRoot -Parent
$entry = Join-Path $lab 'scripts\demo.ps1'
. (Join-Path $lab 'scripts\_demo-helpers.ps1')
function Assert([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw "Assertion failed: $Message" }
}
function Assert-Throws([scriptblock]$Action, [string]$Pattern) {
    try { & $Action } catch {
        if ($_.Exception.Message -notmatch $Pattern) { throw }
        return
    }
    throw "Expected failure matching: $Pattern"
}
$fixture = Join-Path ([IO.Path]::GetTempPath()) "zava-demo-test-$([guid]::NewGuid().ToString('N')).json"
$profile = @{
    EnvironmentName = 'zava-test'; SubscriptionId = '11111111-1111-1111-1111-111111111111'
    TenantId = '22222222-2222-2222-2222-222222222222'; Location = 'swedencentral'
    Owner = 'test-owner'; Expiry = '2099-12-25'
}
try {
    $profile | ConvertTo-Json | Set-Content -LiteralPath $fixture
    $settings = Read-ZavaDemoProfile $fixture
    $profile.EnvironmentName = '..\other'
    $profile | ConvertTo-Json | Set-Content -LiteralPath $fixture
    Assert-Throws { Read-ZavaDemoProfile $fixture } 'EnvironmentName'
    $profile.EnvironmentName = 'zava-test'
    $profile.Expiry = '2099-02-30'
    $profile | ConvertTo-Json | Set-Content -LiteralPath $fixture
    Assert-Throws { Read-ZavaDemoProfile $fixture } 'Expiry'
    $profile.Expiry = '2099-12-25'
    $profile | ConvertTo-Json | Set-Content -LiteralPath $fixture
    Assert-Throws { Read-ZavaDemoProfile (Join-Path $lab 'demo.example.json') } 'non-placeholder GUID'

    & {
        function az { throw 'WhatIf must not call Azure CLI.' }
        function azd { throw 'WhatIf must not call azd.' }
        foreach ($action in @('Deploy', 'Check', 'Reset', 'Remove')) {
            $argsForEntry = @{ Action = $action; Profile = $fixture; WhatIf = $true }
            if ($action -eq 'Reset') { $argsForEntry.Scenario = 'Database' }
            & $entry @argsForEntry
        }
        Assert-Throws { & $entry -Action Reset -Profile $fixture -WhatIf } 'requires -Scenario'
    }
    & {
        $before = [Environment]::GetEnvironmentVariable('AZURE_CONFIG_DIR')
        $locationBefore = (Get-Location).Path
        function az {
            $global:LASTEXITCODE = 0
            if (($args -join ' ') -eq 'account list --output json --only-show-errors') {
                return '[{"id":"11111111-1111-1111-1111-111111111111"}]'
            }
            if (($args -join ' ') -match '^account show') {
                return '{"id":"11111111-1111-1111-1111-111111111111","tenantId":"33333333-3333-3333-3333-333333333333"}'
            }
            throw 'Wrong-tenant guard must stop before any other Azure operation.'
        }
        function azd { throw 'Wrong-tenant guard must stop before azd.' }
        Assert-Throws { & $entry -Action Check -Profile $fixture } 'subscription/tenant does not match'
        Assert ([Environment]::GetEnvironmentVariable('AZURE_CONFIG_DIR') -ceq $before) 'Failure restores caller Azure config path'
        Assert ((Get-Location).Path -eq $locationBefore) 'Failure restores caller directory'
    }
    & {
        function Invoke-ZavaDemoNative { throw 'Wrong tenant must never select an account.' }
        function Get-ZavaDemoAzJson { return @{ id = $settings.SubscriptionId; tenantId = 'wrong' } }
        Assert-Throws { Assert-ZavaDemoContext $settings } 'subscription/tenant does not match'
    }
    & {
        $publicId = '/subscriptions/test/resourceGroups/nodes/providers/Microsoft.Network/publicIPAddresses/ingress'
        function Get-ZavaDemoAzJson {
            param($Arguments)
            switch ($Arguments[1]) {
                'lb' {
                    return @{
                        loadBalancingRules = @(@{frontendPort=80;protocol='Tcp';frontendIPConfiguration=@{id='front-http'}})
                        frontendIPConfigurations = @(
                            @{id='front-outbound';publicIPAddress=@{id='not-the-ingress'}}
                            @{id='front-http';publicIPAddress=@{id=$publicId}}
                        )
                    }
                }
                'public-ip' {
                    Assert ($Arguments[-1] -eq $publicId) 'Resolve whole ingress resource ID, not its first character or outbound address'
                    return @{ipAddress='203.0.113.10'}
                }
            }
            throw 'Unexpected network query.'
        }
        Assert ((Get-ZavaDemoIngressAddress 'nodes') -eq '203.0.113.10') 'Find exact HTTP frontend without Kubernetes writes'
    }
    & {
        $rgId = "/subscriptions/$($settings.SubscriptionId)/resourceGroups/rg-zava-test"
        $script:nsgId = "$rgId/providers/Microsoft.Network/networkSecurityGroups/nsg-test"
        $script:collision = $false
        $script:writes = 0
        function Get-ZavaDemoAzJson {
            param($Arguments)
            $command = $Arguments -join ' '
            if ($command -match '^aks show') { return @{id="$rgId/providers/Microsoft.ContainerService/managedClusters/aks-test";agentPoolProfiles=@(@{vnetSubnetId='subnet-id'})} }
            if ($command -match '^network vnet subnet show') { return @{networkSecurityGroup=@{id=$script:nsgId}} }
            if ($command -match '^network nsg show') {
                return @{name='nsg-test';securityRules=@(if($script:collision){@{name='owned-by-someone-else';priority=500;direction='Inbound'}})}
            }
            if ($command -match '^network nsg rule show') {
                return @{provisioningState='Succeeded';destinationAddressPrefix='203.0.113.10';destinationPortRange='80';sourceAddressPrefix='Internet';protocol='Tcp';access='Allow';direction='Inbound';priority=500;sourcePortRange='*'}
            }
            throw "Unexpected query: $command"
        }
        function Invoke-ZavaDemoNative {
            param($Tool, $Arguments)
            $script:writes++
            Assert ($Tool -eq 'az' -and ($Arguments -join ' ') -match '--destination-address-prefixes 203.0.113.10 --destination-port-ranges 80') 'Ingress permission is restricted to the discovered VIP and HTTP'
        }
        Set-ZavaDemoIngressRule 'rg-zava-test' 'aks-test' '203.0.113.10'
        Assert ($script:writes -eq 1) 'Valid scoped rule is written and verified'
        $script:collision = $true
        Assert-Throws { Set-ZavaDemoIngressRule 'rg-zava-test' 'aks-test' '203.0.113.10' } 'belongs to another rule'
        $script:nsgId = '/subscriptions/other/resourceGroups/other/providers/Microsoft.Network/networkSecurityGroups/unrelated'
        Assert-Throws { Set-ZavaDemoIngressRule 'rg-zava-test' 'aks-test' '203.0.113.10' } 'outside the target'
        Assert-Throws { Set-ZavaDemoIngressRule 'rg-zava-test' 'aks-test' '*' } 'invalid IPv4'
        Assert ($script:writes -eq 1) 'Collision, cross-RG NSG and invalid address never mutate rules'
    }
    & {
        $script:productCount = 50
        $script:connected = $true
        $script:indexes = @('idx_products_category','idx_products_category_name')
        function Invoke-RestMethod {
            param($Uri, $TimeoutSec)
            switch -Wildcard ($Uri) {
                '*/api/health' { return @{status='healthy';db_connected=$script:connected} }
                '*/api/products' { Write-Output -NoEnumerate @(1..$script:productCount | ForEach-Object { @{id=$_} }); return }
                '*/api/diagnostics' { return @{indexes=@($script:indexes | ForEach-Object { @{index_name=$_} })} }
            }
        }
        function Invoke-WebRequest { return @{StatusCode=200;Content='ALL SYSTEMS OPERATIONAL'} }
        Assert-ZavaDemoPublicHealth '203.0.113.10'
        $script:productCount = 49
        Assert-Throws { Assert-ZavaDemoPublicHealth '203.0.113.10' } 'Expected 50'
        $script:productCount = 50
        $script:indexes = @()
        Assert-Throws { Assert-ZavaDemoPublicHealth '203.0.113.10' } 'index is absent'
        $script:connected = $false
        Assert-Throws { Assert-ZavaDemoPublicHealth '203.0.113.10' } 'not healthy'
    }
    & {
        function Get-ZavaDemoAzJson { return @(@{roleDefinitionName='Reader';scope='/subscriptions/unrelated'}) }
        Assert-Throws { Assert-ZavaDemoRole 'principal' 'Reader' "/subscriptions/$($settings.SubscriptionId)" } 'Missing Reader'
    }
    & {
        $script:page = 0
        function Get-ZavaDemoAzJson {
            param($Arguments)
            $script:page++
            if ($script:page -eq 1) { return @{value=@();nextLink='https://management.azure.com/next'} }
            Assert ($Arguments[-1] -eq 'https://management.azure.com/next') 'Read all alert pages'
            return @{value=@(
                @{properties=@{essentials=@{alertRule='unrelated-alert'}}}
                @{properties=@{essentials=@{alertRule='/subscriptions/test/resourceGroups/rg-test/providers/Microsoft.Insights/scheduledQueryRules/postgres-unreachable'}}}
            )}
        }
        Assert (@(Get-ZavaDemoFiredAlerts $settings).Count -eq 1) 'Only owned Fired alerts prevent another demo, including later pages'
    }
    Write-Host 'All demo-kit contracts passed.'
} finally {
    Remove-Item -LiteralPath $fixture -Force
}
