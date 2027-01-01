# pagerduty-law-vmcosmos: agent definition

This folder holds the [pagerduty-law-vmcosmos](../) recipe's `config/` and `automations/` as an
[agent definition](https://sre.azure.com/docs/capabilities/agent-definitions) (preview): one folder you
can dry run and apply to the agent. The recipe's scripts still create the agent, and `config/` with
`deploy.sh` works as before.

It mirrors the recipe at commit `adbdb7f9bbd7baccd29891d803a41cdc13b09c99`. When you change `config/` or `automations/`, update this
folder too.

## What's in it

| File | Recipe file |
|---|---|
| `sreagent.md` | none: no body, so the agent's shared instructions stay as they are |
| `skills/investigate-cosmosdb/SKILL.md` | `config/skills/investigate-cosmosdb.yaml` + `.md` |
| `skills/investigate-http-errors/SKILL.md` | `config/skills/investigate-http-errors.yaml` + `.md` |
| `skills/investigate-vm-issues/SKILL.md` | `config/skills/investigate-vm-issues.yaml` + `.md` |
| `hooks/deny-prod-deletes.yaml` | `config/hooks/deny-prod-deletes.yaml` |
| `hooks/vm-remediation-approval.yaml` | `config/hooks/vm-remediation-approval.yaml` |
| `triggers/response-plans/pd-p1p2.yaml` | `automations/incident-filters/pd-p1p2.yaml` |

## Apply

Create the agent with the recipe first. Then, in the agent's **Agent Canvas**, select
**Upload definition**, select this folder, review the dry run and select **Apply definition**. Or, from
`sreagent-templates/`:

```bash
./bin/apply-definition.sh -s <subscription-id> -g <resource-group> -n <agent-name> \
  recipes/pagerduty-law-vmcosmos/definition
```

Before you apply:

- The response plan needs PagerDuty configured as the incident platform.

## Not covered

Keep using the recipe for these:

| Recipe file | Why |
|---|---|
| `agent.json` | The agent, its identity, model and access level come from the recipe's create step. |
| `connectors.json` | Connectors use the identity, role assignments and secrets that the create step sets up, so they stay there. |
| `config/common-prompts/` | Common prompts aren't part of the definition format. |
| `automations/incident-platforms/` | The incident platform and its credentials are set by the create step. |
| `data/` | Knowledge files aren't part of the definition format. |
| `expected-config.json` | Used by `verify-agent.sh`. A dry run lists every resource in the folder instead. |

## Changes from config/

- A skill's `metadata.spec.tools` has no `SKILL.md` field, so it's left out. A skill runs with the tools of the agent that uses it.
- Hooks with `enabled: true` are included with `activationMode: always`. `hooks/` holds copies of `config/hooks/`; change both together.
- `deepInvestigationEnabled` has no response-plan field, so it's left out.
- An empty `handlingAgent` becomes `meta_agent`, the agent the deploy scripts select with `default`.
