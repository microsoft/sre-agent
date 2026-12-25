# caldova-medication-risk-azmon-lawappinsights-a2a

Application-team SRE Agent for Caldova Pharmacy medication-safety decisions. It accepts A2A work only from the Caldova platform agent.

## Quick Start

```bash
./bin/new-agent.sh --recipe caldova-medication-risk-azmon-lawappinsights-a2a --non-interactive \
  --subscription <subscription-id> \
  --set lawId=<risk-law-resource-id> \
  --set appInsightsId=<risk-app-insights-resource-id> \
  --set appInsightsAppId=<risk-app-insights-app-id> \
  -o caldova-medication-risk-sre/
```

```bash
./bin/deploy.sh caldova-medication-risk-sre/
./bicep/apply-extras.sh <subscription-id> caldova-agents-rg caldova-medication-risk-sre caldova-medication-risk-sre/
```

This recipe contains no skills, knowledge documents, or diagnostic instructions. All Azure reads are allowed, while every `RunAzCliWriteCommands` call requires approval. A deterministic `PreToolUse` command hook blocks writes unless every explicit resource-group target is `caldova-pharmacy-showcase-risk-rg`.

## Parameters

| Param | Required | Default | Description |
|---|---|---|---|
| agentName | ✅ | `caldova-medication-risk-sre` | Agent name |
| resourceGroup | ✅ | `caldova-agents-rg` | Resource group for the agents |
| location | ✅ | `westus2` | Region |
| targetRGs | ✅ | `caldova-pharmacy-showcase-risk-rg,caldova-pharmacy-showcase-platform-rg` | Medication Risk and shared-observability resource groups to monitor (comma-separated) |
| lawId | ✅ | | Medication Risk Log Analytics workspace resource ID |
| appInsightsId | ✅ | | Medication Risk Application Insights resource ID |
| appInsightsAppId | ✅ | | Medication Risk Application Insights Application ID |
| enableServiceNow | | `false` | Configure ServiceNow incident intake (see below) |
| snowInstance | when ServiceNow is on | | ServiceNow instance URL, such as `https://dev123456.service-now.com` |
| snowUser | when ServiceNow is on | | ServiceNow API username |
| snowPassword | when ServiceNow is on | | ServiceNow password (secret) |
| snowAssignmentGroup | when ServiceNow is on | | `sys_id` of the `Caldova Medication Risk SRE` assignment group |
| modelProvider | | `Anthropic` | AI model provider: `Anthropic` or `Azure OpenAI` |

## What You Get

| Category | Items |
|---|---|
| **Connectors** | Application Insights, Log Analytics, Azure Monitor |
| **Subagents** | servicenow-medication-risk-responder (when ServiceNow is on) |
| **Hooks** | team-resource-group-write-guard |
| **Incident response** | ServiceNow incident platform and the `caldova-servicenow-medication-risk` response plan (when ServiceNow is on) |
| **A2A** | Incoming from `caldova-platform-sre` only |
| **Tool permissions** | Azure CLI reads allowed; Azure CLI writes need approval and are denied in the Platform and Orders resource groups |

## Optional ServiceNow hand-off

ServiceNow is off by default. Set `enableServiceNow=true`; the recipe then prompts for the ServiceNow instance, API username, hidden password, and the `sys_id` of the `Caldova Medication Risk SRE` assignment group. Applying the extras configures the ServiceNow connection and installs `caldova-servicenow-medication-risk`, a Review-mode response plan scoped to that assignment group and routed to `servicenow-medication-risk-responder`.

The Platform agent assigns an incident to `Caldova Medication Risk SRE` after it diagnoses a root cause in this team's resources. This responder confirms the root cause with its own reads, proposes the fix in its own resource group for approval, verifies recovery end to end, and resolves the incident. If the root cause is not in this team's resources, it asks for human review instead of reassigning back. Incidents opened directly in this group that belong elsewhere are escalated once to `Caldova Platform SRE`. Every responder reads the latest incident and full journal before each action.

## Configure with an agent definition (preview)

The easy way: keep this agent's configuration as one folder, [`definition/`](definition/), dry run it and apply it.
Prefer scripts? Nothing changes: `config/` and `deploy.sh` work as before.

| | Scripts (`config/`) | Definition (`definition/`): new, easier |
|---|---|---|
| What you edit | Paired YAML and Markdown files in `config/` and `automations/` | One file per resource, in one folder |
| How you apply | `./bin/deploy.sh <dir>/` | **Upload definition** in Agent Canvas, or `./bin/apply-definition.sh` |
| Check before applying | `deploy.sh <dir>/ --dry-run` assembles the files locally | A dry run on the agent checks every file; nothing changes until you apply |
| Reapply | Redeploys when files changed | Matching resources report `Unchanged`; an apply never deletes |
| Not covered | Nothing | Creating the agent, connectors, the incident platform, A2A connections: keep using the scripts |

Create the agent with the scripts, then from `sreagent-templates/`:

```bash
./bin/apply-definition.sh -s <subscription-id> -g <resource-group> -n <agent-name> \
  recipes/caldova-medication-risk-azmon-lawappinsights-a2a/definition
```

[definition/README.md](definition/README.md) lists the parameters and what changed from `config/`.
