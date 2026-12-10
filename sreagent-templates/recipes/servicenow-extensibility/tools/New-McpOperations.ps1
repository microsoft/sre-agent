<#
.SYNOPSIS
    Generates the ServiceNow MCP server operations list from the connector swagger.

.DESCRIPTION
    Reads the ServiceNow connector swagger (apiDefinition.swagger.json) and writes
    infra/servicenow-operations.json. Each swagger operation becomes one MCP tool.
    Every parameter becomes an agentParameter, so the agent supplies it at call time.
    Internal parameters with a default become fixed userParameters.
    UploadAttachment is always excluded. Its multipart "type: file" input is not a
    valid function schema, so Azure SRE Agent model calls fail with HTTP 400 when it is on.

.PARAMETER SwaggerPath
    Path to the ServiceNow connector apiDefinition.swagger.json.

.PARAMETER OutputPath
    Path of the generated operations JSON file.

.PARAMETER ExcludeOperation
    Operation IDs to leave out. UploadAttachment is always left out.

.EXAMPLE
    ./New-McpOperations.ps1 -SwaggerPath ./apiDefinition.swagger.json
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $SwaggerPath,

    [string] $OutputPath = (Join-Path $PSScriptRoot '..\infra\servicenow-operations.json'),

    [string[]] $ExcludeOperation = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$exclude = @('UploadAttachment') + $ExcludeOperation
$swagger = Get-Content -LiteralPath $SwaggerPath -Raw | ConvertFrom-Json -AsHashtable

function Resolve-Ref {
    param([hashtable] $Node)
    while ($Node -and $Node.ContainsKey('$ref')) {
        $parts = $Node['$ref'].TrimStart('#', '/').Split('/')
        $Node = $swagger
        foreach ($part in $parts) { $Node = $Node[$part] }
    }
    return $Node
}

function Get-Text {
    param([hashtable] $Node)
    foreach ($key in 'description', 'x-ms-summary', 'title', 'summary') {
        if ($Node.ContainsKey($key) -and $Node[$key]) { return [string] $Node[$key] }
    }
    return ''
}

function Convert-Schema {
    param([hashtable] $Node, [bool] $IsRequired, [int] $Depth = 0)

    $Node = Resolve-Ref $Node
    $type = if ($Node.ContainsKey('type')) { $Node['type'] } elseif ($Node.ContainsKey('properties')) { 'object' } else { 'string' }
    $out = [ordered]@{ type = $type }
    $text = Get-Text $Node
    if ($text) { $out.description = $text }
    if ($IsRequired) { $out.required = $true }
    if ($Node.ContainsKey('enum')) { $out.enum = @($Node['enum']) }

    if ($type -eq 'object' -and $Node.ContainsKey('properties') -and $Node['properties'].Count -gt 0 -and $Depth -lt 3) {
        $required = if ($Node.ContainsKey('required')) { @($Node['required']) } else { @() }
        $props = [ordered]@{}
        foreach ($name in ($Node['properties'].Keys | Sort-Object)) {
            $child = Resolve-Ref $Node['properties'][$name]
            $childInternal = $child.ContainsKey('x-ms-visibility') -and $child['x-ms-visibility'] -eq 'internal'
            if ($childInternal -and -not ($required -contains $name)) { continue }
            $props[$name] = Convert-Schema -Node $child -IsRequired ($required -contains $name) -Depth ($Depth + 1)
        }
        $out.properties = $props
    }
    elseif ($type -eq 'array' -and $Node.ContainsKey('items')) {
        $out.items = Convert-Schema -Node $Node['items'] -IsRequired $false -Depth ($Depth + 1)
    }
    return $out
}

$operations = foreach ($pathName in ($swagger.paths.Keys | Sort-Object)) {
    $pathItem = $swagger.paths[$pathName]
    $pathParams = @(if ($pathItem.ContainsKey('parameters')) { $pathItem['parameters'] })

    foreach ($method in 'get', 'post', 'put', 'patch', 'delete') {
        if (-not $pathItem.ContainsKey($method)) { continue }
        $op = $pathItem[$method]
        $id = $op['operationId']
        if (-not $id -or $exclude -contains $id) { continue }
        if ($op.ContainsKey('x-ms-trigger') -or ($op.ContainsKey('deprecated') -and $op['deprecated'])) { continue }

        $agentParameters = [System.Collections.Generic.List[object]]::new()
        $userParameters = [System.Collections.Generic.List[object]]::new()
        $opParams = @(if ($op.ContainsKey('parameters')) { $op['parameters'] })

        foreach ($raw in ($pathParams + $opParams)) {
            $p = Resolve-Ref $raw
            $isRequired = $p.ContainsKey('required') -and [bool] $p['required']
            $isInternal = $p.ContainsKey('x-ms-visibility') -and $p['x-ms-visibility'] -eq 'internal'

            if ($isInternal) {
                if ($p.ContainsKey('default')) { $userParameters.Add([ordered]@{ name = $p['name']; value = $p['default'] }) }
                continue
            }

            if ($p['in'] -eq 'body') {
                $schema = Convert-Schema -Node $p['schema'] -IsRequired $isRequired
                if (-not $schema.Contains('description')) {
                    $text = Get-Text $p
                    if ($text) { $schema.description = $text }
                }
            }
            else {
                $schema = Convert-Schema -Node $p -IsRequired $isRequired
            }
            $agentParameters.Add([ordered]@{ name = $p['name']; schema = $schema })
        }

        [ordered]@{
            name            = $id
            displayName     = $(if ($op.ContainsKey('summary') -and $op['summary']) { $op['summary'] } else { $id })
            description     = Get-Text $op
            userParameters  = @($userParameters)
            agentParameters = @($agentParameters)
        }
    }
}

$operations = @($operations | Sort-Object { $_.name })
$fullOutput = [System.IO.Path]::GetFullPath($OutputPath)
$json = ConvertTo-Json -InputObject $operations -Depth 30
[System.IO.File]::WriteAllText($fullOutput, $json, [System.Text.UTF8Encoding]::new($false))
Write-Host "Wrote $($operations.Count) operations to $fullOutput. Excluded: $($exclude -join ', ')."
