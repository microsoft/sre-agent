#Requires -Version 7.4
<#
.SYNOPSIS
    Enables the Microsoft Learn MCP tools globally on the Zava SRE Agent.

.DESCRIPTION
    Terraform runs this script after apply (see terraform_data.learn_tools in
    main.tf). The sreagent provider does not manage MCP tool enablement yet,
    so this step does the same thing as Step 5 of scripts/setup-sre-agent.ps1.

    Inputs come from environment variables set by Terraform:
      SREAGENT_ENDPOINT     Agent data-plane endpoint (required)
      SREAGENT_TOKEN_SCOPE  Token scope (default https://azuresre.dev/.default)
      LEARN_TOOLS_TIMEOUT   Seconds to wait for the tools to register (default 300)

    The script exits with an error when the tools do not register in time, so
    Terraform runs it again on the next apply.
#>
$ErrorActionPreference = 'Stop'

$endpoint = "$env:SREAGENT_ENDPOINT".TrimEnd('/')
if (-not $endpoint.StartsWith('https://')) { throw 'SREAGENT_ENDPOINT must be an https:// URL.' }
$scope = if ($env:SREAGENT_TOKEN_SCOPE) { $env:SREAGENT_TOKEN_SCOPE } else { 'https://azuresre.dev/.default' }
$timeout = if ($env:LEARN_TOOLS_TIMEOUT) { [int]$env:LEARN_TOOLS_TIMEOUT } else { 300 }

# The second set keeps compatibility with the previous connector name.
$toolSets = @(
    , @('learn-docs_microsoft_docs_search', 'learn-docs_microsoft_code_sample_search', 'learn-docs_microsoft_docs_fetch')
    , @('microsoft-learn_microsoft_docs_search', 'microsoft-learn_microsoft_code_sample_search', 'microsoft-learn_microsoft_docs_fetch')
)
$expected = $toolSets[0].Count

function Get-Headers {
    $token = az account get-access-token --scope $scope --query accessToken -o tsv
    if ($LASTEXITCODE -ne 0 -or -not $token) { throw "Could not get a token for $scope. Run 'az login' first." }
    @{ Authorization = "Bearer $token" }
}

$deadline = (Get-Date).AddSeconds($timeout)
$tools = @(); $catalog = @()
while ($true) {
    try { $catalog = @((Invoke-RestMethod -Headers (Get-Headers) -Uri "$endpoint/api/v2/agent/tools").data) } catch { $catalog = @() }
    foreach ($set in $toolSets) {
        $present = @($set | Where-Object { $_ -in $catalog.name })
        if ($present.Count -gt $tools.Count) { $tools = $present }
    }
    if ($tools.Count -eq $expected -or (Get-Date) -ge $deadline) { break }
    Write-Host "Waiting for the Learn MCP tools to register ($($tools.Count)/$expected visible)..."
    Start-Sleep -Seconds 15
}

if ($tools.Count -lt $expected) {
    throw "Only $($tools.Count)/$expected Learn MCP tools are registered. Check that the learn-docs connector exists (azd deploys it), then run 'terraform apply' again."
}

$enabled = @($catalog | Where-Object { $_.name -in $tools -and $_.enabled })
if ($enabled.Count -eq $tools.Count) {
    Write-Host 'Learn MCP tools are already enabled.'
    return
}

$body = @{ overrides = @($tools | ForEach-Object { @{ name = $_; enabled = $true } }) } | ConvertTo-Json -Depth 4 -Compress
Invoke-RestMethod -Method Post -Headers (Get-Headers) -ContentType 'application/json' -Body $body -Uri "$endpoint/api/v2/agent/tools/configure" | Out-Null
Write-Host "Enabled $($tools.Count) Learn MCP tools globally."
