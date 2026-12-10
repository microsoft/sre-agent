[CmdletBinding()]
param(
    [string]$PublishPath = "C:\inetpub\SreLabWebApp",
    [string]$SiteName = "Default Web Site",
    [string]$AppPoolName = "SreLabWebApp"
)

$ErrorActionPreference = "Stop"
$projectPath = Join-Path $PSScriptRoot "SreLabWebApp.csproj"

if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    throw "The dotnet CLI was not found. Install the .NET 10 SDK and try again."
}

if (-not (Get-WindowsOptionalFeature -Online -FeatureName IIS-WebServerRole).State -eq "Enabled") {
    throw "IIS Web Server is not enabled on this machine."
}

Write-Host "Publishing the sample application to $PublishPath..."
dotnet publish $projectPath -c Release -o $PublishPath
if ($LASTEXITCODE -ne 0) {
    throw "dotnet publish failed with exit code $LASTEXITCODE."
}

Import-Module WebAdministration

if (-not (Test-Path "IIS:\AppPools\$AppPoolName")) {
    Write-Host "Creating IIS application pool $AppPoolName..."
    New-WebAppPool -Name $AppPoolName | Out-Null
}

Set-ItemProperty "IIS:\AppPools\$AppPoolName" -Name managedRuntimeVersion -Value ""
Set-ItemProperty "IIS:\AppPools\$AppPoolName" -Name managedPipelineMode -Value "Integrated"

$site = Get-Website -Name $SiteName -ErrorAction Stop
Write-Host "Configuring IIS site $SiteName..."
Set-ItemProperty "IIS:\Sites\$SiteName" -Name physicalPath -Value $PublishPath
Set-ItemProperty "IIS:\Sites\$SiteName" -Name applicationPool -Value $AppPoolName

if ($site.State -ne "Started") {
    Start-Website -Name $SiteName
}

Write-Host "Restarting IIS..."
iisreset | Out-Host

Write-Host "Verifying the health endpoint..."
$response = Invoke-WebRequest -Uri "http://localhost/api/health" -UseBasicParsing
if ($response.StatusCode -ne 200) {
    throw "Health verification returned HTTP $($response.StatusCode)."
}

Write-Host "Sample IIS application setup completed successfully."
Write-Host "Open http://localhost/ or http://localhost/api/health to test it."
