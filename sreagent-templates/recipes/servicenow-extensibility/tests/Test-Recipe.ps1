#requires -Version 7.0
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = Split-Path $PSScriptRoot -Parent

function Assert([bool] $Condition, [string] $Message) {
    if (-not $Condition) { throw $Message }
}

Get-ChildItem -LiteralPath $root -Recurse -Filter '*.ps1' | ForEach-Object {
    $parseErrors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$null, [ref]$parseErrors)
    Assert ($parseErrors.Count -eq 0) "PowerShell parse errors in $($_.FullName): $parseErrors"
}

$operations = @(Get-Content (Join-Path $root 'infra\servicenow-operations.json') -Raw | ConvertFrom-Json)
$operationNames = @($operations.name)
Assert ($operationNames -notcontains 'UploadAttachment') 'Multipart uploads must not be exposed.'
$skillRoot = Join-Path $root 'skills\servicenow-extended'
foreach ($file in (Get-ChildItem -LiteralPath $skillRoot -Recurse -Filter '*.md')) {
    $content = Get-Content -LiteralPath $file.FullName -Raw
    foreach ($match in [regex]::Matches($content, '\]\(([^)#]+\.md)(?:#[^)]*)?\)')) {
        $target = Join-Path $file.DirectoryName $match.Groups[1].Value
        Assert (Test-Path -LiteralPath $target) "Broken reference in $($file.Name): $target"
    }
    $prereq = [regex]::Match($content, '(?m)^Prereq:.*$')
    foreach ($tool in [regex]::Matches($prereq.Value, '`(\w+)`')) {
        Assert ($operationNames -contains $tool.Groups[1].Value) "Missing tool in $($file.Name): $($tool.Value)"
    }
}

$temporaryDirectory = Join-Path ([IO.Path]::GetTempPath()) "servicenow-recipe-$([guid]::NewGuid())"
$null = New-Item -ItemType Directory -Path $temporaryDirectory
try {
    $archive = Join-Path $temporaryDirectory 'skill.zip'
    & (Join-Path $root 'tools\New-SkillPackage.ps1') -OutputPath $archive
    $zip = [IO.Compression.ZipFile]::OpenRead($archive)
    try {
        $sourceFiles = @(Get-ChildItem -LiteralPath $skillRoot -Recurse -File)
        $entries = @($zip.Entries | Where-Object { $_.Name })
        Assert ($entries.Count -eq $sourceFiles.Count) 'Skill ZIP lost source files.'
        foreach ($file in $sourceFiles) {
            $name = 'servicenow-extended/' + [IO.Path]::GetRelativePath($skillRoot, $file.FullName).Replace('\', '/')
            $entry = $entries | Where-Object { $_.FullName.Replace('\', '/') -eq $name }
            Assert ($null -ne $entry) "Skill ZIP missing $name"
            $reader = [IO.StreamReader]::new($entry.Open())
            try {
                Assert ($reader.ReadToEnd() -ceq (Get-Content -LiteralPath $file.FullName -Raw)) "Skill ZIP changed $name"
            }
            finally { $reader.Dispose() }
        }
    }
    finally { $zip.Dispose() }

    $swaggerPath = Join-Path $temporaryDirectory 'swagger.json'
    $outputPath = Join-Path $temporaryDirectory 'operations.json'
    @{
        parameters = @{
            Table = @{ name = 'tableType'; in = 'path'; type = 'string'; required = $true }
        }
        paths = @{
            '/records' = @{
                parameters = @(@{ '$ref' = '#/parameters/Table' })
                get = @{
                    operationId = 'GetRecords'
                    parameters = @(
                        @{ name = 'sysparm_limit'; in = 'query'; type = 'integer' }
                        @{ name = 'internal'; in = 'query'; type = 'string'; 'x-ms-visibility' = 'internal'; default = 'fixed' }
                    )
                }
                post = @{ operationId = 'UploadAttachment'; parameters = @() }
                delete = @{ operationId = 'OldOperation'; deprecated = $true }
            }
        }
    } | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $swaggerPath
    & (Join-Path $root 'tools\New-McpOperations.ps1') -SwaggerPath $swaggerPath -OutputPath $outputPath
    $generated = @(Get-Content -LiteralPath $outputPath -Raw | ConvertFrom-Json)
    Assert ($generated.Count -eq 1 -and $generated[0].name -eq 'GetRecords') 'Excluded Swagger operations were generated.'
    $table = $generated[0].agentParameters | Where-Object name -EQ 'tableType'
    Assert ($table.schema.required) 'Shared required Swagger parameter was lost.'
    Assert ($generated[0].agentParameters.name -contains 'sysparm_limit') 'Optional paging parameter was lost.'
    Assert ($generated[0].userParameters[0].value -eq 'fixed') 'Internal default was not fixed.'
}
finally {
    Remove-Item -LiteralPath $temporaryDirectory -Recurse -Force
}

# All external calls below are mocked. Unexpected calls fail rather than reach Azure.
function az {
    $global:LASTEXITCODE = 0
    $command = $args -join ' '
    if ($command -eq 'bicep version') { return 'test-bicep' }
    if ($command -eq 'account show -o json') { return '{"id":"test-sub","name":"test subscription"}' }
    if ($command -eq 'account set --subscription test-sub') { return }
    if ($command -like 'account get-access-token *') { return 'test-token' }
    if ($command -like 'ad signed-in-user *') {
        $state.UserLookup = $true
        return 'test-user'
    }
    if ($command -like 'deployment sub create *') {
        Assert ($state.Events.Contains('hook')) 'Connector deployment ran before the guard was installed.'
        $state.Events.Add('deployment')
        $parameterIndex = [array]::IndexOf($args, '--parameters') + 1
        $state.ParameterFile = $args[$parameterIndex].Substring(1)
        $state.Parameters = Get-Content -LiteralPath $state.ParameterFile -Raw | ConvertFrom-Json -AsHashtable
        return (@{
            mcpEndpointUrl = @{ value = 'https://mcp.example.test/mcp' }
            connectionId = @{ value = '/test-connection' }
            toolCount = @{ value = $operationNames.Count }
            agentIdentityResourceId = @{ value = '/identities/preferred' }
        } | ConvertTo-Json -Depth 10)
    }
    if ($command -like 'rest --method GET *Microsoft.App/agents/*') {
        $properties = @{ agentEndpoint = 'https://agent.example.test/' }
        if ($state.Preferred) { $properties.actionConfiguration = @{ identity = '/identities/preferred' } }
        return (@{
            location = 'eastus2'
            identity = @{ userAssignedIdentities = $state.Identities }
            properties = $properties
        } | ConvertTo-Json -Depth 10)
    }
    if ($command -like 'rest --method GET *test-connection*') {
        $state.ConnectionReads++
        return (@{
            properties = @{
                overallStatus = $(if ($state.Consent -and $state.ConnectionReads -eq 1) { 'Disconnected' } else { 'Connected' })
                createdBy = @{ objectId = 'test-user'; tenantId = 'test-tenant' }
            }
        } | ConvertTo-Json -Depth 10)
    }
    if ($command -like 'rest --method POST *listConsentLinks*') {
        $state.Events.Add('consent')
        return '{"value":[{"link":"https://consent.example.test"}]}'
    }
    throw "Unexpected Azure CLI call: $command"
}

function Invoke-RestMethod {
    param($Method, $Uri, $Headers, $Body, $ContentType)
    Assert ($Method -eq 'Put') 'Agent settings must not be overwritten.'
    $payload = [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json -AsHashtable
    if ($Uri -like '*/skills/servicenow-extended') {
        $state.Skill = $payload
        $state.Events.Add('skill')
    }
    elseif ($Uri -like '*/hooks/servicenow-write-guard') {
        if ($state.FailHook) { throw 'simulated hook failure' }
        $state.Hook = $payload
        $state.Events.Add('hook')
    }
    else { throw "Unexpected agent API call: $Uri" }
    return @{}
}

function Invoke-WebRequest {
    param($Method, $Uri, $Headers, $Body, $ContentType, [switch] $UseBasicParsing)
    $request = $Body | ConvertFrom-Json -AsHashtable
    $state.Events.Add($request.method)
    $result = switch ($request.method) {
        'initialize' { @{ protocolVersion = '2025-03-26'; capabilities = @{}; serverInfo = @{ name = 'test'; version = '1' } } }
        'notifications/initialized' { return @{ Headers = @{}; Content = '' } }
        'tools/list' {
            Assert ($state.Events.Contains('notifications/initialized')) 'MCP initialization notification missing.'
            if ($state.McpError) {
                return @{ Headers = @{}; Content = '{"jsonrpc":"2.0","id":2,"error":{"code":-32603,"message":"test RPC failure"}}' }
            }
            @{ tools = @($operationNames | ForEach-Object { @{ name = "service_now_$_" } }) }
        }
        'tools/call' { @{ content = @(@{ type = 'text'; text = '{"result":{"sys_id":"test-user"}}' }) } }
        default { throw "Unexpected MCP method: $($request.method)" }
    }
    return @{
        Headers = @{ 'Mcp-Session-Id' = 'test-session' }
        Content = 'data: ' + (@{ jsonrpc = '2.0'; id = $request.id; result = $result } | ConvertTo-Json -Depth 10 -Compress)
    }
}

function Start-Sleep { param($Seconds) }

foreach ($scenario in 'fallback-identity', 'preferred-identity', 'no-identity', 'hook-failure', 'consent-and-smoke', 'mcp-error') {
    $state = @{
        Events = [Collections.Generic.List[string]]::new()
        Identities = [ordered]@{
            '/identities/first' = @{ principalId = 'first-principal' }
            '/identities/preferred' = @{ principalId = 'preferred-principal' }
        }
        Preferred = $scenario -eq 'preferred-identity'
        FailHook = $scenario -eq 'hook-failure'
        Consent = $scenario -eq 'consent-and-smoke'
        McpError = $scenario -eq 'mcp-error'
        ConnectionReads = 0
        UserLookup = $false
        ParameterFile = ''
    }
    if ($scenario -eq 'no-identity') { $state.Identities = @{} }
    $smoke = $scenario -in 'consent-and-smoke', 'mcp-error'
    $failure = $null
    try {
        & (Join-Path $root 'Deploy.ps1') -ServiceNowInstanceName contoso -OAuthClientId test-client `
            -OAuthClientSecret (ConvertTo-SecureString 'test-only-value' -AsPlainText -Force) `
            -AgentResourceId '/subscriptions/test-sub/resourceGroups/test-rg/providers/Microsoft.App/agents/test-agent' `
            -SubscriptionId test-sub -NoBrowser -RunSmokeTest:$smoke
    }
    catch { $failure = $_ }
    if ($scenario -in 'no-identity', 'hook-failure', 'mcp-error') {
        $expected = switch ($scenario) {
            'no-identity' { 'has no user-assigned managed identity' }
            'hook-failure' { 'simulated hook failure' }
            'mcp-error' { 'test RPC failure' }
        }
        Assert ($null -ne $failure -and "$failure" -like "*$expected*") "Wrong failure for ${scenario}: $failure"
        if ($scenario -ne 'mcp-error') {
            Assert (-not $state.Events.Contains('deployment')) "Deployment must not continue after $scenario."
        }
    }
    else {
        Assert ($null -eq $failure) "Deployment failed for ${scenario}: $failure"
        $parameters = $state.Parameters.parameters
        $identity = if ($state.Preferred) { '/identities/preferred' } else { '/identities/first' }
        Assert ($parameters.agentIdentityResourceId.value -eq $identity) 'Wrong managed identity selected.'
        Assert (-not $parameters.enableApiKeyAuth.value) 'API key authentication must default to off.'
        Assert ($parameters.extraMcpCallerObjectIds.value.Count -eq [int]$smoke) 'Unexpected extra MCP callers.'
        Assert ($state.UserLookup -eq $smoke) 'Normal deployment must not require Microsoft Graph user lookup.'
        Assert ($state.Skill.properties.additionalFiles.Count -eq 18) 'Skill upload lost references.'
        Assert ($state.Skill.properties.tools -is [array]) 'Skill tools must remain an array.'
        Assert ($state.Hook.properties.hook.failMode -eq 'block') 'Hook must fail closed.'
        if ($state.Consent) { Assert ($state.Events.Contains('consent')) 'Consent branch was not exercised.' }
    }
    if ($state.ParameterFile) {
        Assert (-not (Test-Path -LiteralPath $state.ParameterFile)) 'Secret parameter file was not removed.'
    }
    Write-Host "PASS: $scenario"
}
Write-Host 'PASS: syntax, references, tool prerequisites, package round trip, and mocked deployment.'
