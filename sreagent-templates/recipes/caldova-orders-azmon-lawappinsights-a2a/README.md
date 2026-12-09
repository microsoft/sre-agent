# caldova-orders-azmon-lawappinsights-a2a

Application-team SRE Agent for Caldova Pharmacy prescription ordering and fulfillment. It accepts A2A work only from the Caldova platform agent.

## Create

```bash
./bin/new-agent.sh --recipe caldova-orders-azmon-lawappinsights-a2a --non-interactive \
  --subscription <subscription-id> \
  --set lawId=<orders-law-resource-id> \
  --set appInsightsId=<orders-app-insights-resource-id> \
  --set appInsightsAppId=<orders-app-insights-app-id> \
  -o caldova-orders-sre/
```

```bash
./bin/deploy.sh caldova-orders-sre/
./bicep/apply-extras.sh <subscription-id> caldova-agents-rg caldova-orders-sre caldova-orders-sre/
```

This recipe contains no skills, knowledge documents, or diagnostic instructions. All Azure reads are allowed, while every `RunAzCliWriteCommands` call requires approval. A deterministic `PreToolUse` command hook blocks writes unless every explicit resource-group target is `caldova-pharmacy-showcase-orders-rg`.

## Optional ServiceNow hand-off

ServiceNow is off by default. Set `enableServiceNow=true`; the recipe then prompts for the ServiceNow instance, API username, hidden password, and the `sys_id` of the `Caldova Orders SRE` assignment group. Applying the extras configures the ServiceNow connection and installs `caldova-servicenow-orders`, a Review-mode response plan scoped to that assignment group and routed to `servicenow-orders-responder`.

The Platform agent assigns an incident to `Caldova Orders SRE` after it diagnoses a root cause in this team's resources. This responder confirms the root cause with its own reads, proposes the fix in its own resource group for approval, verifies this team's service recovered, and sets `assignment_group` back to `Caldova Platform SRE` so the Platform agent can verify end to end and resolve. Incidents opened directly in this group are acknowledged, mitigated, and resolved by this responder. Every responder reads the latest incident and the full journal before each action.
