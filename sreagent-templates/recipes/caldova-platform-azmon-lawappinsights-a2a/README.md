# caldova-platform-azmon-lawappinsights-a2a

Shared-platform SRE Agent for Caldova Pharmacy. It observes the portal and gateway, can optionally handle ServiceNow P1/P2 incidents, and can delegate one task to either application-team agent before synthesizing the returned result.

## Quick Start

```bash
./bin/new-agent.sh --recipe caldova-platform-azmon-lawappinsights-a2a \
  --subscription <subscription-id> \
  --set lawId=<platform-law-resource-id> \
  --set appInsightsId=<platform-app-insights-resource-id> \
  --set appInsightsAppId=<platform-app-insights-app-id> \
  -o caldova-platform-sre/
```

## Parameters

| Param | Required | Default | Description |
|---|---|---|---|
| agentName | ✅ | `caldova-platform-sre` | Agent name |
| resourceGroup | ✅ | `caldova-agents-rg` | Resource group for the agents |
| location | ✅ | `westus2` | Region |
| targetRGs | ✅ | `caldova-pharmacy-showcase-platform-rg` | Platform resource groups to monitor (comma-separated) |
| lawId | ✅ | | Platform Log Analytics workspace resource ID |
| appInsightsId | ✅ | | Platform Application Insights resource ID |
| appInsightsAppId | ✅ | | Platform Application Insights Application ID |
| enableServiceNow | | `false` | Configure ServiceNow incident intake (see below) |
| snowInstance | when ServiceNow is on | | ServiceNow instance URL, such as `https://dev123456.service-now.com` |
| snowUser | when ServiceNow is on | | ServiceNow API username |
| snowPassword | when ServiceNow is on | | ServiceNow password (secret) |
| snowAssignmentGroup | when ServiceNow is on | | `sys_id` of the `Caldova Platform SRE` assignment group |
| enableAgent365Identity | | `false` | Create a Microsoft Entra Agent ID and Agent 365 user (see below) |
| agentIdentityName | | `caldova-platform-sre-agent-identity` | Agent ID name |
| agentIdentitySponsorObjectId | when Agent 365 is on | | Agent ID sponsor object ID |
| agentIdentityTenantId | | deployment tenant | Microsoft Entra tenant ID |
| agentUserName | | `caldova-platform-sre-a365` | Agent 365 user name |
| agentUserDomain | when Agent 365 is on | | Verified tenant domain for the Agent 365 user |
| agentUserDisplayName | | `Caldova Platform SRE Agent` | Agent 365 user display name |
| modelProvider | | `Anthropic` | AI model provider: `Anthropic` or `Azure OpenAI` |

## What You Get

| Category | Items |
|---|---|
| **Connectors** | Application Insights, Log Analytics, Azure Monitor |
| **Subagents** | servicenow-incident-responder (when ServiceNow is on) |
| **Hooks** | team-resource-group-write-guard |
| **Incident response** | ServiceNow incident platform and the `caldova-servicenow-p1p2` response plan (when ServiceNow is on) |
| **A2A** | Outgoing to `caldova-orders-sre` and `caldova-medication-risk-sre` |
| **Roles** | Reader on the Orders and Medication Risk resource groups |
| **Tool permissions** | Azure CLI reads allowed; Azure CLI writes need approval and are denied in the Orders and Medication Risk resource groups |

## Optional Agent ID and Agent 365 user

Agent 365 identity provisioning is a preview feature and is **off by default**. To create the Microsoft Entra Agent ID and its associated Agent 365 user during deployment, add:

```bash
  --set enableAgent365Identity=true \
  --set agentIdentitySponsorObjectId=<sponsor-object-id> \
  --set agentUserDomain=<verified-tenant-domain>
```

You can also override `agentIdentityName`, `agentIdentityTenantId`, `agentUserName`, and `agentUserDisplayName`; otherwise the recipe uses portable defaults and the deployment tenant. Keep `enableAgent365Identity=false` (or omit it) to deploy neither resource. Turning the setting off later does not delete an identity or user that was already provisioned.

The Agent 365 user needs an eligible Microsoft 365 license before it can participate in Teams chat. Agent 365 observability can receive chat prompts, responses, and tool content, and there is no per-agent data opt-out after integration is enabled. Review the [Agent ID setup](https://sre.azure.com/docs/tutorials/agent-config/setup-entra-agent-id) and [Teams integration](https://sre.azure.com/docs/tutorials/connectors/setup-teams-integration) guidance before enabling it.

Before enabling this option, complete Agent ID setup in the SRE Agent portal for the target tenant so the signed-in deployer has a current Agent User Creator credential. Without it, Azure can return `MosTitleAccessCredentialRequired` or `AgentUserCreatorCredentialRequired`. The tenant's Agent User quota also applies.

Deploy all three Caldova agents before applying extras so the target agent cards and managed identities are available.

```bash
./bin/deploy.sh caldova-platform-sre/
./bicep/apply-extras.sh <subscription-id> caldova-agents-rg caldova-platform-sre caldova-platform-sre/
```

## Optional ServiceNow incident intake

ServiceNow is off by default. Set `enableServiceNow=true`; the recipe then prompts for the ServiceNow instance, API username, hidden password, and the `sys_id` of the `Caldova Platform SRE` assignment group. Applying the extras configures the ServiceNow connection and installs `caldova-servicenow-p1p2`, a Review-mode response plan for all priorities scoped to that assignment group and routed to `servicenow-incident-responder`. When disabled, the generated extras contain no ServiceNow incident platform, response plan, or responder.

The responder acknowledges the incident, diagnoses it, and asks the Orders and Medication Risk agents to confirm findings (read-only). When the root cause is in another team's resources, it posts the root cause and recommended fix as a work note and reassigns the incident to `Caldova Orders SRE` or `Caldova Medication Risk SRE`. That team's agent mitigates in its own conversation with its own approvals, verifies recovery end to end, and resolves the incident. ServiceNow response plans start a conversation only for incidents an agent has not handled before, so incidents are not handed back to Platform.

Create the three assignment groups in ServiceNow before applying the recipes: `Caldova Platform SRE`, `Caldova Orders SRE`, and `Caldova Medication Risk SRE`. Enable ServiceNow in the Orders and Medication Risk recipes too, each with its own group `sys_id`.

## Team-scoped write governance

`roles.yaml` grants the Platform agent's managed identity Reader on the Orders and Medication Risk resource groups, so it can confirm root causes there without asking for user authorization. It still cannot write there.

All Azure reads are allowed, while every `RunAzCliWriteCommands` call requires approval. A deterministic `PreToolUse` command hook blocks writes unless every explicit resource-group target is `caldova-pharmacy-showcase-platform-rg`; shell chaining, raw REST, deployments, RBAC, resource moves, missing resource-group arguments, and out-of-scope resource IDs are denied. Orders and Medication Risk writes must be delegated to their owning agents.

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
  recipes/caldova-platform-azmon-lawappinsights-a2a/definition
```

[definition/README.md](definition/README.md) lists the parameters and what changed from `config/`.
