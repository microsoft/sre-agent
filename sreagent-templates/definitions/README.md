# Agent definitions (preview)

An [agent definition](https://sre.azure.com/docs/capabilities/agent-definitions) is a folder of
files that describes an agent's configuration: skills, custom agents, hooks, triggers,
connectors and more, one file per resource. You check it with a dry run, then apply it to an
existing agent. An apply creates or updates the resources in the folder, leaves everything else
as it is, and never deletes.

Agent definitions are in preview.

## How definitions relate to recipes

A [recipe](../recipes/) creates an agent and its starting configuration with scripts. A
definition manages configuration only, as one folder with a dry run. They work together:

1. Create the agent with a recipe, as today.
2. In Agent Canvas, select **Download definition** to get the agent's configuration as a
   definition, and keep it in Git.
3. Apply workflow templates, such as the ones below, to add a workflow on top.

Recipes, deploy scripts and backends don't change. [azmon-lawappinsights](azmon-lawappinsights/)
shows the same recipe's configuration in both formats.

| Recipe file | Definition equivalent |
|---|---|
| `config/skills/*.yaml` + `.md` | `skills/<name>/SKILL.md` |
| `config/subagents/*` | `custom-agents/<name>.md` |
| `config/hooks/*` | `hooks/<name>.yaml` |
| `config/repos/*` | `repositories/<name>.yaml` |
| `config/github-domains/*` | `authentication/github/<name>.yaml` (GitHub App or PAT; OAuth sign-in stays interactive) |
| `automations/incident-filters/*` | `triggers/response-plans/<name>.yaml` |
| `automations/scheduled-tasks/*` | `triggers/scheduled-tasks/<name>.md` |
| `connectors.json` | `connectors/<name>.yaml` is supported, but recipes create connectors with the agent's identity and role assignments, so keep them in the create step |
| `agent.json`, `roles.yaml` | None: the agent, identity, model and role assignments come from the create step |
| `config/common-prompts/*`, `automations/incident-platforms/*` | None: keep using the recipe |

For every file and field, see the
[Agent Definition Reference](https://sre.azure.com/docs/reference/agent-definitions).

## What's here

| Folder | Kind | Adds |
|---|---|---|
| [azmon-lawappinsights](azmon-lawappinsights/) | Full configuration | The azmon-lawappinsights recipe's skills, custom agents, hooks, response plan, scheduled task, repository and GitHub authentication |
| [pr-review](pr-review/) | Workflow template | A read-only pull-request reviewer with a paused weekday schedule |
| [memory-curation](memory-curation/) | Workflow template | A read-only audit of the agent's memory with a paused weekly schedule |

A workflow template is a definition that adds one workflow to any existing agent. Following
[Package a Workflow](https://sre.azure.com/docs/capabilities/deploy/package-a-workflow), each
one has a `sreagent.md` without a body, so the agent's shared instructions are preserved; no
`settings.yaml`; names that start with the template's name; and schedules that start paused.
Each folder's README lists its parameters and permissions, and how to remove it.

## Apply a definition

Applying requires the **SRE Agent Administrator** role on the agent.

**Agent Canvas:** in the [SRE Agent portal](https://sre.azure.com), open the agent's
**Agent Canvas**, select **Upload definition**, and select the folder. Review the dry run, then
select **Apply definition**.

**Script:** [`bin/apply-definition.sh`](../bin/apply-definition.sh) packs the folder, runs a dry
run, stops if it's invalid, then applies and waits for the result. It needs `az` (signed in),
`curl` 7.84 or later, `jq` and `tar`.

```bash
cd sreagent-templates

# Dry run only: changes nothing
./bin/apply-definition.sh -s <subscription-id> -g <resource-group> -n <agent-name> \
  definitions/pr-review --param repositoryUrl=https://github.com/<org>/<repo> --dry-run-only

# Dry run, then apply
./bin/apply-definition.sh -s <subscription-id> -g <resource-group> -n <agent-name> \
  definitions/pr-review --param repositoryUrl=https://github.com/<org>/<repo>
```

| Option | Meaning |
|---|---|
| `-e`, `--environment <name>` | Use `parameters/<name>.json`. Needed when the folder has more than one parameter file. |
| `-p`, `--param <name>=<value>` | A parameter value. Overrides the parameter file and defaults. Repeat for each value. |
| `--secret <name>` | A `secureString` parameter. Its value comes from the environment variable `<name>`, or a hidden prompt. It isn't printed. |
| `--dry-run-only` | Run the dry run and stop. |

The script calls the [data-plane API](https://sre.azure.com/docs/reference/agent-definitions#apply-with-the-api).
It will be replaced by `az sre definition` commands when they're available.
