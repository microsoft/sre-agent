# dynatrace-servicenow

Dynatrace MCP, Log Analytics and GitHub source code for investigating application errors, with ServiceNow P1/P2 incident response, enterprise knowledge and tool governance.

## Prerequisites

- Azure subscription with target resource groups
- Dynatrace environment with MCP gateway access and an API token
- ServiceNow instance with API access
- Log Analytics workspace connected to your app
- GitHub repo with app source code
- All [CLI tools](../../README.md#prerequisites) installed (`./bin/install-prerequisites.sh --check`)

## Quick Start

### Step 1 — Generate agent config

**Bash:**
```bash
./bin/new-agent.sh --recipe dynatrace-servicenow --non-interactive \
  --subscription <subscription-id> \
  --set agentName=dt-snow-contoso \
  --set resourceGroup=rg-dt-snow-contoso \
  --set location=swedencentral \
  --set targetRGs=rg-contoso-prod \
  --set dtTenant=abc12345 \
  --set dtToken=<dynatrace-api-token> \
  --set lawId=<law-resource-id> \
  --set githubRepo=contoso/trading-app \
  --set snowInstance=https://contoso.service-now.com \
  --set snowUser=<servicenow-user> \
  --set snowPassword=<servicenow-password> \
  -o dt-snow-contoso/
```

**PowerShell:**
```powershell
./bin/ps/New-Agent.ps1 -Recipe dynatrace-servicenow -NonInteractive -Subscription <subscription-id> `
  -Set @{agentName='dt-snow-contoso'; resourceGroup='rg-dt-snow-contoso'; location='swedencentral';
    targetRGs='rg-contoso-prod'; dtTenant='abc12345'; dtToken='<dynatrace-api-token>';
    lawId='<law-resource-id>'; githubRepo='contoso/trading-app';
    snowInstance='https://contoso.service-now.com'; snowUser='<servicenow-user>'; snowPassword='<servicenow-password>'} `
  -Output dt-snow-contoso/
```

### Step 2 — Deploy (pick any backend)

| Backend | Command |
|---|---|
| Bicep | `./bin/deploy.sh dt-snow-contoso/` |
| Terraform | `./bin/deploy-tf.sh dt-snow-contoso/` |
| PowerShell | `./bin/ps/Deploy-Agent.ps1 -InputPath dt-snow-contoso/` |

## Parameters

| Param | Required | Default | Description |
|---|---|---|---|
| agentName | | `my-sre-agent` | Agent name |
| resourceGroup | | `sre-agent-rg` | Resource group for the agent |
| location | ✅ | | Region available to the target subscription |
| targetRGs | ✅ | | Resource groups to monitor (comma-separated) |
| dtTenant | ✅ | | Dynatrace tenant ID, the subdomain in `abc12345.apps.dynatrace.com` |
| dtToken | ✅ | | Dynatrace API token for the MCP gateway (secret) |
| lawId | ✅ | | Log Analytics workspace resource ID |
| githubRepo | ✅ | | GitHub repo in `org/repo` format |
| snowInstance | ✅ | | ServiceNow instance URL, such as `https://dev181595.service-now.com` |
| snowUser | ✅ | | ServiceNow username |
| snowPassword | ✅ | | ServiceNow password (secret) |
| existingUamiId | | (create new) | Existing user-assigned managed identity resource ID |
| existingAgentAppInsightsId | | (create new) | Existing Application Insights resource ID for agent telemetry |
| modelProvider | | `Anthropic` | AI model provider: `Anthropic` or `MicrosoftFoundry` |
| githubAppClientId | | (OAuth) | GitHub App client ID for BYO App auth (starts with `Iv`) |
| privateKeySecretUri | | (OAuth) | Key Vault key URI of the GitHub App private key |

## What You Get

| Category | Items |
|---|---|
| **Connectors** | Dynatrace (MCP, bearer token), Log Analytics |
| **Skills** | investigate-app-errors |
| **Subagents** | dynatrace-investigator |
| **Hooks** | deny-prod-deletes, require-approval-for-restarts |
| **Common Prompts** | safety-rules |
| **Repos** | GitHub repo for code context (GitHub App auth when `githubAppClientId` is set) |
| **Incident response** | ServiceNow incident platform and the `snow-p1p2` response plan (P1/P2, handled by dynatrace-investigator) |
| **Knowledge** | `data/`: enterprise architecture, enterprise runbook, incident report template |
| **Tool permissions** | `tool-permissions.json` |

## Configure with an agent definition (preview)

The easy way: keep this agent's configuration as one folder, [`definition/`](definition/), dry run it and apply it.
Prefer scripts? Nothing changes: `config/` and `deploy.sh` work as before.

| | Scripts (`config/`) | Definition (`definition/`): new, easier |
|---|---|---|
| What you edit | Paired YAML and Markdown files in `config/` and `automations/` | One file per resource, in one folder |
| How you apply | `./bin/deploy.sh <dir>/` | **Upload definition** in Agent Canvas, or `./bin/apply-definition.sh` |
| Check before applying | `deploy.sh <dir>/ --dry-run` assembles the files locally | A dry run on the agent checks every file; nothing changes until you apply |
| Reapply | Redeploys when files changed | Matching resources report `Unchanged`; an apply never deletes |
| Not covered | Nothing | Creating the agent, connectors, common prompts, the incident platform, knowledge files: keep using the scripts |

Create the agent with the scripts, then from `sreagent-templates/`:

```bash
./bin/apply-definition.sh -s <subscription-id> -g <resource-group> -n <agent-name> \
  recipes/dynatrace-servicenow/definition
```

[definition/README.md](definition/README.md) lists the parameters and what changed from `config/`.
