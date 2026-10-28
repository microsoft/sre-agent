# Exporting Azure SRE Agent Configuration

This runbook exports an Azure SRE Agent into a deployable configuration directory for backup, review, or cloning. It uses `bin\ps\Export-Agent.ps1`, which reads the agent's ARM resources and supported data-plane configuration, then creates files consumable by `Deploy-Agent.ps1` and `Verify-Agent.ps1`.

> [!IMPORTANT]
> Treat an export as sensitive customer data. It can contain runbooks, prompt content, repository instructions, session insights, endpoint metadata, and connector settings. The script writes recoverable connector secrets to `connectors.secrets.env`; that file is ignored by the generated `.gitignore` and must never be committed, emailed, or stored in an unencrypted archive.

## 1. Prepare the workstation

Run the procedure from a controlled administrator workstation or Azure Cloud Shell with access to the customer's tenant. The account needs permission to read the SRE Agent ARM resource and child resources, obtain a token for `https://azuresre.dev`, and read the agent's data-plane configuration.

Install or verify the following:

| Requirement | Check | Notes |
|---|---|---|
| PowerShell 7+ | `pwsh --version` | Required for the PowerShell exporter. |
| Azure CLI | `az version` | Authenticate to the customer tenant before exporting. |
| jq | `jq --version` | The exporter uses it to transform JSON. On Windows: `winget install -e --id jqlang.jq`. |
| Python 3 and PyYAML | `python --version`; `python -c "import yaml"` | If needed: `python -m pip install pyyaml`. |
| curl | `curl --version` | Used to retrieve supported data-plane configuration. |

Clone this repository on the controlled workstation, then change to the template folder:

```powershell
Set-Location C:\work\sre-agent\sreagent-templates
```

Authenticate and explicitly select the customer subscription. Do not rely on a previously selected subscription.

```powershell
az login --tenant <customer-tenant-id>
az account set --subscription <customer-subscription-id>
az account show --query "{subscription:id,name:name,tenant:tenantId}" -o jsonc
```

## 2. Discover the source agent

Record the subscription, resource group, and agent name with the customer. Confirm that the resource is healthy before exporting it:

```powershell
$Subscription = '<customer-subscription-id>'
$ResourceGroup = '<source-resource-group>'
$AgentName = '<source-agent-name>'

az resource show `
  --resource-group $ResourceGroup `
  --name $AgentName `
  --resource-type Microsoft.App/agents `
  --api-version 2025-05-01-preview `
  -o jsonc
```

If this command fails, resolve access, subscription, or resource-name issues before continuing. The exporter stops if it cannot read the agent or resolve its endpoint.

## 3. Preview the export

Run a dry run first. It authenticates to the source agent and prints the inventory without writing files:

```powershell
.\bin\ps\Export-Agent.ps1 `
  -Subscription $Subscription `
  -ResourceGroup $ResourceGroup `
  -AgentName $AgentName `
  -IncludeAll `
  -DryRun
```

Review the summary with the customer. It lists connectors, skills, subagents, hooks, common prompts, HTTP triggers, repositories, scheduled tasks, incident filters, incident platforms, plugin configuration, knowledge, and session insights found by the script. Investigate authentication errors or unexpected zero counts before taking the backup.

## 4. Export the complete configuration

Create the export under an encrypted, customer-approved location. `-IncludeAll` also includes repository instructions; omit it only when those instructions are intentionally out of scope.

```powershell
$Timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$ExportPath = "C:\CustomerBackups\SRE-Agent\$AgentName-$Timestamp"

.\bin\ps\Export-Agent.ps1 `
  -Subscription $Subscription `
  -ResourceGroup $ResourceGroup `
  -AgentName $AgentName `
  -Output $ExportPath `
  -IncludeAll
```

Do **not** use `-NoDownload` for a recoverable backup: it records metadata but skips downloadable content. The export can warn when a knowledge source has no download API or cannot be downloaded; retain the console output and obtain the missing original source files through the customer's approved process.

The resulting directory has this high-level structure:

```text
<export>\
  agent.json                    Agent identity, access configuration, model, and toggles
  connectors.json               Connector configuration with secret references
  connectors.secrets.env        Actual connector secrets; never commit or share
  expected-config.json          Expected inventory for post-deployment verification
  admin-settings.json           Present only when cross-tenant administrators exist
  config\                       Skills, subagents, tools, hooks, prompts, repos, plugins
  automations\                  Scheduled tasks, routing filters, triggers, platforms
  data\                         Knowledge, workspace memory, repo instructions, insights
  .gitignore                    Excludes secrets and downloaded data by default
```

## 5. Secure and validate the backup

Confirm that the expected files exist and that the generated ignore rules protect secrets and downloaded data:

```powershell
Test-Path "$ExportPath\agent.json"
Test-Path "$ExportPath\connectors.json"
Test-Path "$ExportPath\expected-config.json"
Test-Path "$ExportPath\connectors.secrets.env"

Get-Content "$ExportPath\agent.json" -Raw | ConvertFrom-Json | Out-Null
Get-Content "$ExportPath\connectors.json" -Raw | ConvertFrom-Json | Out-Null
Get-Content "$ExportPath\expected-config.json" -Raw | ConvertFrom-Json | Out-Null
```

Before placing the export in Git, retain only approved configuration files. The generated `.gitignore` excludes `connectors.secrets.env`, every `*.secrets.env` file, and `data\`; verify it has not been overridden:

```powershell
Set-Location $ExportPath
git init
git check-ignore -v connectors.secrets.env data\knowledge
```

Store `connectors.secrets.env` in the customer's approved secret manager. If the directory must be archived, use an encrypted archive and follow the customer's retention and access-control policy. Never treat `.gitignore` as a security boundary.

## 6. Restore or clone the configuration

For a backup, preserve the exported files unchanged. For a clone, create a working copy outside the protected backup and update it for the destination:

1. Change `identity.agentName`, `identity.resourceGroup`, `identity.location`, and, when applicable, `identity.subscription` in `agent.json`.
2. Replace source resource IDs in `connectors.json` with destination Application Insights, Log Analytics, ADX, or other connector resources.
3. Populate `connectors.secrets.env` from the customer's secret manager. PagerDuty and ServiceNow connection keys are commonly redacted by the API and must be supplied again.
4. Review `automations\`, `config\repos\`, HTTP triggers, skills, prompts, and access settings for source-environment names or customer data.
5. Ensure the destination managed identity has the least-privileged RBAC roles needed by each connector and target resource group.

The following creates a clone-oriented export directly. It changes only the provided identity fields; it does not retarget connector resources or recreate secrets.

```powershell
.\bin\ps\Export-Agent.ps1 `
  -Subscription $Subscription `
  -ResourceGroup $ResourceGroup `
  -AgentName $AgentName `
  -Output C:\work\customer-agent-clone `
  -IncludeAll `
  -Set @{
    agentName = '<destination-agent-name>'
    resourceGroup = '<destination-resource-group>'
    location = '<destination-azure-region>'
  }
```

Validate the working copy with an ARM what-if, then deploy it:

```powershell
.\bin\ps\Deploy-Agent.ps1 -InputPath C:\work\customer-agent-clone -WhatIf_
.\bin\ps\Deploy-Agent.ps1 -InputPath C:\work\customer-agent-clone
```

Deployment applies the ARM configuration and then the supported data-plane configuration. It does not transfer OAuth sessions; sign in again in the SRE Agent portal for GitHub, Azure DevOps, or other OAuth-backed integrations.

## 7. Verify the restored agent

After the deployment completes, verify the destination against the exported inventory:

```powershell
.\bin\ps\Verify-Agent.ps1 `
  -Subscription '<destination-subscription-id>' `
  -ResourceGroup '<destination-resource-group>' `
  -AgentName '<destination-agent-name>' `
  -Expected C:\work\customer-agent-clone
```

The verifier compares agent settings and exported counts/names for connectors, skills, subagents, hooks, common prompts, scheduled tasks, response plans, and repositories. It exits with a non-zero code when a comparison fails.

Complete a functional check in the portal after the scripted verification:

1. Confirm each connector is healthy and authorize OAuth-backed repositories again.
2. Test one read-only investigation against a non-production target resource.
3. Invoke each approved HTTP trigger from its authorized source.
4. Confirm scheduled-task timing and incident-filter routing with the customer.
5. Record the export timestamp, source identity, export warnings, validation result, and backup location in the customer's change record.

## Scope and recovery limitations

The exporter captures the configuration surfaces supported by the current ARM and data-plane APIs. It sanitizes known secret patterns in deployable configuration and separates extracted connector tokens into `connectors.secrets.env`, but it cannot export credentials that the APIs deliberately redact. OAuth sessions, portal sign-ins, and external-system state must be re-established separately.

Knowledge and workspace-memory content is downloaded only where the data plane exposes it. A successful export is therefore a configuration backup, not proof of end-to-end disaster-recovery readiness. Always retain the source knowledge documents and validate a restore in an approved non-production environment before relying on the backup for recovery.
