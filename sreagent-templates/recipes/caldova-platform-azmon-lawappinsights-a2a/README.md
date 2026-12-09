# caldova-platform-azmon-lawappinsights-a2a

Shared-platform SRE Agent for Caldova Pharmacy. It observes the portal and gateway, can optionally handle ServiceNow P1/P2 incidents, and can delegate one task to either application-team agent before synthesizing the returned result.

## Create

```bash
./bin/new-agent.sh --recipe caldova-platform-azmon-lawappinsights-a2a \
  --subscription <subscription-id> \
  --set lawId=<platform-law-resource-id> \
  --set appInsightsId=<platform-app-insights-resource-id> \
  --set appInsightsAppId=<platform-app-insights-app-id> \
  -o caldova-platform-sre/
```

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

ServiceNow is off by default. Set `enableServiceNow=true`; the recipe then prompts for the ServiceNow instance, API username, hidden password, and the `sys_id` of the `Caldova Platform SRE` assignment group. Applying the extras configures the ServiceNow connection and installs `caldova-servicenow-p1p2`, a P1/P2 Review-mode response plan scoped to that assignment group and routed to `servicenow-incident-responder`. When disabled, the generated extras contain no ServiceNow incident platform, response plan, or responder.

The responder acknowledges the incident, diagnoses it, and asks the Orders and Medication Risk agents to confirm findings (read-only). When the root cause is in another team's resources, it posts the root cause and recommended fix as a work note and sets `assignment_group` to `Caldova Orders SRE` or `Caldova Medication Risk SRE`. That team's agent mitigates in its own conversation with its own approvals and hands the incident back to `Caldova Platform SRE`, where this responder verifies recovery end to end and resolves. A reassignment back to a group does not start a new response-plan conversation for an incident the agent has already handled, so the recipe also installs `caldova-servicenow-handback-check`, a scheduled task that runs every 10 minutes. It finds incidents that another team's agent reassigned to `Caldova Platform SRE`, either back after mitigation or as an escalation at any priority, and routes them to this responder.

Create the three assignment groups in ServiceNow before applying the recipes: `Caldova Platform SRE`, `Caldova Orders SRE`, and `Caldova Medication Risk SRE`. Enable ServiceNow in the Orders and Medication Risk recipes too, each with its own group `sys_id`.

## Team-scoped write governance

All Azure reads are allowed, while every `RunAzCliWriteCommands` call requires approval. A deterministic `PreToolUse` command hook blocks writes unless every explicit resource-group target is `caldova-pharmacy-showcase-platform-rg`; shell chaining, raw REST, deployments, RBAC, resource moves, missing resource-group arguments, and out-of-scope resource IDs are denied. Orders and Medication Risk writes must be delegated to their owning agents.
