# azmon-lawappinsights: agent definition

This folder holds the [azmon-lawappinsights](../) recipe's `config/` and `automations/` as an
[agent definition](https://sre.azure.com/docs/capabilities/agent-definitions) (preview): one folder you
can dry run and apply to the agent. The recipe's scripts still create the agent, and `config/` with
`deploy.sh` works as before.

It mirrors the recipe at commit `adbdb7f9bbd7baccd29891d803a41cdc13b09c99`. When you change `config/` or `automations/`, update this
folder too.

## What's in it

| File | Recipe file |
|---|---|
| `sreagent.md` | none: no body, so the agent's shared instructions stay as they are |
| `skills/investigate-azure-alerts/SKILL.md` | `config/skills/investigate-azure-alerts.yaml` + `.md` |
| `skills/triage-app-errors/SKILL.md` | `config/skills/triage-app-errors.yaml` + `.md` |
| `custom-agents/alert-investigator.md` | `config/subagents/alert-investigator.yaml` + `.instructions.md` |
| `custom-agents/remediation-advisor.md` | `config/subagents/remediation-advisor.yaml` + `.instructions.md` |
| `hooks/deny-prod-deletes.yaml` | `config/hooks/deny-prod-deletes.yaml` |
| `hooks/require-approval-for-restarts.yaml` | `config/hooks/require-approval-for-restarts.yaml` |
| `repositories/github-repo.yaml` | `config/repos/github-repo.yaml` |
| `authentication/github/github-com.yaml` | `config/github-domains/github-com.yaml` |
| `triggers/response-plans/azmon-sev01.yaml` | `automations/incident-filters/azmon-sev01.yaml` |
| `triggers/scheduled-tasks/daily-health-check.md` | `automations/scheduled-tasks/daily-health-check.yaml` |
| `parameters/prod.json` | example values for the parameters below |

## Parameters

Parameter names match the recipe's prompts. None of them are secrets.

| Parameter | Required | Value |
|---|---|---|
| `existingUamiId` |  | User-assigned identity that reads the key; empty uses the default |
| `githubAppClientId` | ✅ | GitHub App client ID |
| `githubRepo` | ✅ | Full repository URL, such as `https://github.com/<org>/<repo>` (the recipe also accepts `org/repo`) |
| `privateKeySecretUri` | ✅ | Key Vault key URI of the GitHub App private key |

Edit `parameters/prod.json`, or pass values with `--param name=value` when you apply.

## Apply

Create the agent with the recipe first. Then, in the agent's **Agent Canvas**, select
**Upload definition**, select this folder, review the dry run and select **Apply definition**. Or, from
`sreagent-templates/`:

```bash
./bin/apply-definition.sh -s <subscription-id> -g <resource-group> -n <agent-name> \
  recipes/azmon-lawappinsights/definition
```

## Not covered

Keep using the recipe for these:

| Recipe file | Why |
|---|---|
| `agent.json` | The agent, its identity, model and access level come from the recipe's create step. |
| `roles.yaml` | Role assignments and credentials are set up by the create step. |
| `connectors.json` | Connectors use the identity, role assignments and secrets that the create step sets up, so they stay there. |
| `config/common-prompts/` | Common prompts aren't part of the definition format. |
| `automations/incident-platforms/` | The incident platform and its credentials are set by the create step. |
| `expected-config.json` | Used by `verify-agent.sh`. A dry run lists every resource in the folder instead. |

## Changes from config/

- Recipe placeholders become `${name}` parameters with the same names as the recipe's prompts.
- A skill's `metadata.spec.tools` has no `SKILL.md` field, so it's left out. A skill runs with the tools of the agent that uses it.
- A subagent's `handoffDescription` becomes the custom agent's `description`, and its instructions file becomes the Markdown body.
- `agentType` isn't a custom-agent field, so it's left out.
- Empty values, such as `handoffs: []`, are left out.
- Hooks with `enabled: true` are included with `activationMode: always`. `hooks/` holds copies of `config/hooks/`; change both together.
- `deepInvestigationEnabled` has no response-plan field, so it's left out.
- `githubRepo` must be a full URL here. `type: GitHub` matches what the deploy scripts send.
- `config/github-domains/github-com.yaml` becomes `authentication/github/github-com.yaml` with `scope.githubDomain`. It configures a GitHub App; for OAuth, delete the file and sign in from the [portal](https://sre.azure.com) before applying.
- A scheduled task's `schedule`, `prompt`, `enabled` and `mode` become `cronExpression`, the Markdown body, `status` and `agentMode`.
