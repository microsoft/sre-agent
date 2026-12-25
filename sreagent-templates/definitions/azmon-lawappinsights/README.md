# azmon-lawappinsights as an agent definition

The configuration of the [azmon-lawappinsights recipe](../../recipes/azmon-lawappinsights/)
written as an [agent definition](https://sre.azure.com/docs/capabilities/agent-definitions),
so you can compare the two formats side by side. It mirrors the recipe's `config/` and
`automations/` folders at commit `adbdb7f9bbd7baccd29891d803a41cdc13b09c99`. If the recipe changes,
update both.

The recipe still creates the agent. This folder manages the agent's skills, custom agents,
hooks, triggers, repository and GitHub authentication after that.

## Layout

| File | Recipe file |
|---|---|
| `sreagent.md` | none: schema version and parameters only (see [Shared instructions](#shared-instructions)) |
| `skills/investigate-azure-alerts/SKILL.md` | `config/skills/investigate-azure-alerts.yaml` + `.md` |
| `skills/triage-app-errors/SKILL.md` | `config/skills/triage-app-errors.yaml` + `.md` |
| `custom-agents/alert-investigator.md` | `config/subagents/alert-investigator.yaml` + `.instructions.md` |
| `custom-agents/remediation-advisor.md` | `config/subagents/remediation-advisor.yaml` + `.instructions.md` |
| `hooks/deny-prod-deletes.yaml` | `config/hooks/deny-prod-deletes.yaml` |
| `hooks/require-approval-for-restarts.yaml` | `config/hooks/require-approval-for-restarts.yaml` |
| `triggers/response-plans/azmon-sev01.yaml` | `automations/incident-filters/azmon-sev01.yaml` |
| `triggers/scheduled-tasks/daily-health-check.md` | `automations/scheduled-tasks/daily-health-check.yaml` |
| `repositories/github-repo.yaml` | `config/repos/github-repo.yaml` |
| `authentication/github/github-com.yaml` | `config/github-domains/github-com.yaml` |
| `parameters/prod.json` | example values for the parameters below |

## Before you apply

- Create the agent with the recipe, or use an agent that already has Azure Monitor as its
  incident platform and Application Insights and Log Analytics connectors for the custom agents'
  queries. On an agent created by the recipe, the apply writes this folder's version over the
  resources with the same names.
- The GitHub authentication file configures a GitHub App whose private key is in Key Vault, as
  the recipe's `githubAppClientId` and `privateKeySecretUri` do. If you sign in to GitHub with
  OAuth instead, delete `authentication/github/github-com.yaml` and sign in from the
  [portal](https://sre.azure.com) before applying. To skip GitHub entirely, delete
  `authentication/` and `repositories/`, and remove their parameters from `sreagent.md` and
  `parameters/prod.json`.

## Parameters

| Parameter | Required | Example | Recipe prompt |
|---|---|---|---|
| `githubRepositoryUrl` | ✅ | `https://github.com/contoso/trading-app` | `githubRepo` (a full URL here; the recipe also accepts `org/repo`) |
| `githubAppClientId` | ✅ | `Iv1.…` | `githubAppClientId` |
| `githubAppPrivateKeyUri` | ✅ | `https://<vault>.vault.azure.net/keys/<name>` | `privateKeySecretUri` |
| `keyVaultIdentityId` | | empty | `existingUamiId`: the user-assigned identity that reads the key, when it isn't the default |

Edit `parameters/prod.json`, or pass values when you apply. None of them are secrets.

## Apply

In the [SRE Agent portal](https://sre.azure.com), open the agent's **Agent Canvas**, select
**Upload definition**, select this folder, review the dry run, then select **Apply definition**.

Or from `sreagent-templates/`:

```bash
./bin/apply-definition.sh -s <subscription-id> -g rg-azmon-contoso -n azmon-contoso \
  definitions/azmon-lawappinsights
```

## What changed in translation

### Shared instructions

`sreagent.md` has no body. The recipe doesn't set the agent's shared instructions, and a body
would replace whatever the agent already has. The recipe's common prompts
(`investigation-guidelines`, `safety-rules`) aren't a definition resource, so they aren't
copied into the body either.

### Fields

| Recipe | Definition |
|---|---|
| Skill `metadata.spec.tools` | No `SKILL.md` field. The custom agents' `tools` lists still select the tools. |
| Subagent `handoffDescription` | `description` |
| Subagent `agentType: Autonomous`, `handoffs: []` | Omitted: `agentType` isn't a custom-agent field, and the handoff list is empty |
| Hook `enabled: true` | The file is included, with `activationMode: always` |
| Response plan `deepInvestigationEnabled: false` | Omitted: no response-plan field; the agent's default applies |
| Scheduled task `schedule`, `prompt`, `enabled`, `mode` | `cronExpression`, the Markdown body, `status: Active`, `agentMode` |
| Repository `githubRepo` | `url`, with `type: GitHub` as the recipe's deploy scripts send it |

### Not included

| Recipe file | Why |
|---|---|
| `agent.json`, `roles.yaml` | The agent, its identity, model, access level and role assignments are created by the recipe's create step, not by a definition. |
| `connectors.json` | Definitions support `connectors/`, but these connectors use the identity and role assignments the create step makes, so they stay there. |
| `config/common-prompts/*` | Common prompts aren't part of the definition format. |
| `automations/incident-platforms/azure-monitor.yaml` | The incident platform is agent configuration set when the agent is created. |
| `expected-config.json` | Used by `verify-agent.sh`; a dry run lists every resource the folder contains. |
