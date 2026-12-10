#requires -Version 7.0
<#
.SYNOPSIS
    Builds the ServiceNow skill ZIP for manual SRE Agent import from local source.
.PARAMETER OutputPath
    Destination ZIP. Defaults to dist/servicenow-extended.zip in this recipe.
#>
[CmdletBinding()]
param(
    [string] $OutputPath = (Join-Path $PSScriptRoot '..\dist\servicenow-extended.zip')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$source = Join-Path $PSScriptRoot '..\skills\servicenow-extended'
$destination = [IO.Path]::GetFullPath($OutputPath)
$null = New-Item -ItemType Directory -Path (Split-Path $destination -Parent) -Force
Compress-Archive -LiteralPath $source -DestinationPath $destination -Force
Write-Host "Skill package: $destination"
