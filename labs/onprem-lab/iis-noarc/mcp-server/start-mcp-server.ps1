[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"
$pythonPath = Join-Path $PSScriptRoot ".venv\Scripts\python.exe"
$serverPath = Join-Path $PSScriptRoot "server.py"

if (-not (Test-Path $pythonPath)) {
    throw "The virtual environment was not found. Run setup-mcp-server.ps1 first."
}

Write-Host "Starting the SRE On-Prem IIS Lab MCP server on port 3001..."
& $pythonPath $serverPath
