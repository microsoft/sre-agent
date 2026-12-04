# caldova-platform-azmon-lawappinsights-a2a

Shared-platform SRE Agent for Caldova Pharmacy. It observes the portal and gateway, then can delegate one task to either application-team agent and synthesize the returned result.

## Create

```bash
./bin/new-agent.sh --recipe caldova-platform-azmon-lawappinsights-a2a --non-interactive \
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

After deployment, the Caldova lab's [`configure-servicenow.sh`](../../../labs/caldova-pharmacy-a2a/scripts/configure-servicenow.sh) helper can configure this agent as a ServiceNow incident platform and install a P1/P2 Review-mode response plan routed to `servicenow-incident-responder`. It reads credentials from the environment or a hidden password prompt and does not store them in the recipe.

The custom responder owns the lifecycle prompt and has the ServiceNow acknowledgement, discussion-entry, update, mitigation, and resolution tools plus Azure read/write and remote-agent coordination tools. It posts factual work notes after meaningful status changes and resolves only after verified mitigation.
