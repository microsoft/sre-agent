# caldova-medication-risk-azmon-lawappinsights-a2a: agent definition

This folder holds the [caldova-medication-risk-azmon-lawappinsights-a2a](../) recipe's `config/` and `automations/` as an
[agent definition](https://sre.azure.com/docs/capabilities/agent-definitions) (preview): one folder you
can dry run and apply to the agent. The recipe's scripts still create the agent, and `config/` with
`deploy.sh` works as before.

It mirrors the recipe at commit `adbdb7f9bbd7baccd29891d803a41cdc13b09c99`. When you change `config/` or `automations/`, update this
folder too.

## What's in it

| File | Recipe file |
|---|---|
| `sreagent.md` | none: no body, so the agent's shared instructions stay as they are |
| `custom-agents/servicenow-medication-risk-responder.md` | `config/subagents/servicenow-medication-risk-responder.yaml` + `.instructions.md` |
| `hooks/team-resource-group-write-guard.yaml` | `config/hooks/team-resource-group-write-guard.yaml` |
| `triggers/response-plans/caldova-servicenow-medication-risk.yaml` | `automations/incident-filters/caldova-servicenow-medication-risk.yaml` |
| `settings.yaml` | `tool-permissions.json` |
| `parameters/prod.json` | example values for the parameters below |

## Parameters

Parameter names match the recipe's prompts. None of them are secrets.

| Parameter | Required | Value |
|---|---|---|
| `snowAssignmentGroup` | ✅ | `sys_id` of the team's ServiceNow assignment group |

Edit `parameters/prod.json`, or pass values with `--param name=value` when you apply.

## Apply

Create the agent with the recipe first. Then, in the agent's **Agent Canvas**, select
**Upload definition**, select this folder, review the dry run and select **Apply definition**. Or, from
`sreagent-templates/`:

```bash
./bin/apply-definition.sh -s <subscription-id> -g <resource-group> -n <agent-name> \
  recipes/caldova-medication-risk-azmon-lawappinsights-a2a/definition
```

Before you apply:

- The custom agent and response plan exist in the recipe only with `enableServiceNow=true`. If ServiceNow isn't enabled, delete `custom-agents/`, `triggers/` and the `snowAssignmentGroup` parameter before applying.

## Not covered

Keep using the recipe for these:

| Recipe file | Why |
|---|---|
| `agent.json` | The agent, its identity, model and access level come from the recipe's create step. |
| `roles.yaml` | Role assignments and credentials are set up by the create step. |
| `connectors.json` | Connectors use the identity, role assignments and secrets that the create step sets up, so they stay there. |
| `automations/incident-platforms/` | The incident platform and its credentials are set by the create step. |
| `a2a.json` | A2A connections need the other agents' identities and role assignments, which the recipe resolves when it deploys. |
| `expected-config.json` | Used by `verify-agent.sh`. A dry run lists every resource in the folder instead. |

## Changes from config/

- Recipe placeholders become `${name}` parameters with the same names as the recipe's prompts.
- A subagent's `handoffDescription` becomes the custom agent's `description`, and its instructions file becomes the Markdown body.
- `agentType` isn't a custom-agent field, so it's left out.
- Empty values, such as `handoffs: []`, are left out.
- Hooks with `enabled: true` are included with `activationMode: always`. `hooks/` holds copies of `config/hooks/`; change both together.
- `tool-permissions.json` becomes `settings.yaml`. Like the recipe, it replaces the agent's `allow`, `ask` and `deny` lists.
