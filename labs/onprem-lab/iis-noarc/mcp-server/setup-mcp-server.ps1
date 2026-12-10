[CmdletBinding()]
param(
    [int]$Port = 3001,
    [string]$FirewallRuleName = "SRE On-Prem IIS MCP"
)

$ErrorActionPreference = "Stop"
$venvPath = Join-Path $PSScriptRoot ".venv"
$pythonPath = Join-Path $venvPath "Scripts\python.exe"
$requirementsPath = Join-Path $PSScriptRoot "requirements.txt"

$pythonCommand = Get-Command python -ErrorAction SilentlyContinue
if (-not $pythonCommand) {
    $pythonCommand = Get-Command py -ErrorAction SilentlyContinue
}
if (-not $pythonCommand) {
    throw "Python was not found. Install Python 3.10 or later and try again."
}

if (-not (Test-Path $pythonPath)) {
    Write-Host "Creating Python virtual environment..."
    & $pythonCommand.Source -m venv $venvPath
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to create the Python virtual environment."
    }
}

Write-Host "Installing MCP server dependencies..."
& $pythonPath -m pip install --upgrade pip
if ($LASTEXITCODE -ne 0) { throw "Failed to upgrade pip." }
& $pythonPath -m pip install -r $requirementsPath
if ($LASTEXITCODE -ne 0) { throw "Failed to install requirements.txt." }

$existingRule = Get-NetFirewallRule -DisplayName $FirewallRuleName -ErrorAction SilentlyContinue
if (-not $existingRule) {
    Write-Host "Creating Windows Firewall rule for TCP $Port..."
    New-NetFirewallRule -DisplayName $FirewallRuleName -Direction Inbound -Action Allow -Protocol TCP -LocalPort $Port -Profile Domain,Private | Out-Null
}
else {
    Write-Host "Windows Firewall rule already exists: $FirewallRuleName"
}

Write-Host "MCP server setup completed successfully."
Write-Host "Start it with: .\start-mcp-server.ps1"
