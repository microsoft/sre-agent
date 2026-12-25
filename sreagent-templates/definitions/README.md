# Agent definitions (preview)

The easy way to configure an agent: keep its configuration as one folder, dry run it, apply it.

An [agent definition](https://sre.azure.com/docs/capabilities/agent-definitions) is a folder with one
file per resource: shared instructions, custom agents, skills, hooks, triggers, repositories and
more.

- **One folder.** Review it in a pull request like any other code.
- **One command or upload.** Apply it with `bin/apply-definition.sh` or **Upload definition** in
  Agent Canvas.
- **Dry run first.** A dry run checks every file against the agent before anything changes.
- **Safe to reapply.** Applying the same folder again leaves matching resources `Unchanged`. An
  apply never deletes.
- **No secrets in files.** Credentials are `secureString` parameters that you supply when you apply.
- **Start from what you have.** **Download definition** in Agent Canvas gives you the agent's
  current configuration as a definition at any time.

Prefer scripts? Nothing changes: the [recipes](../recipes/), `config/` and `deploy.sh` work as before.

## Start here: my-agent

[my-agent/](my-agent/) is a complete example for a web API: shared instructions, test and prod
parameters, two custom agents, three skills, a built-in agent customization, a hook, a response
plan, a paused scheduled task and a repository. Copy it and make it yours.

## Workflow templates

A workflow template adds one workflow to any existing agent. Following
[Package a Workflow](https://sre.azure.com/docs/capabilities/deploy/package-a-workflow), each has a
`sreagent.md` without a body, so the agent's shared instructions stay as they are; no
`settings.yaml`; names that start with the template's name; and a schedule created paused.

| Template | Adds |
|---|---|
| [templates/pr-review](templates/pr-review/) | A read-only pull-request reviewer with a weekday schedule |
| [templates/memory-curation](templates/memory-curation/) | A read-only audit of the agent's memory with a weekly schedule |

## Recipes with a definition

Each of these recipes keeps its `config/` for the scripts and adds a `definition/` folder with the
same configuration as an agent definition. Create the agent with the recipe's scripts, then apply
its `definition/`.

| Recipe | Definition |
|---|---|
| [azmon-lawappinsights](../recipes/azmon-lawappinsights/) | [definition/](../recipes/azmon-lawappinsights/definition/) |
| [azuretoaws-sre-agent](../recipes/azuretoaws-sre-agent/) | [definition/](../recipes/azuretoaws-sre-agent/definition/) |
| [caldova-medication-risk-azmon-lawappinsights-a2a](../recipes/caldova-medication-risk-azmon-lawappinsights-a2a/) | [definition/](../recipes/caldova-medication-risk-azmon-lawappinsights-a2a/definition/) |
| [caldova-orders-azmon-lawappinsights-a2a](../recipes/caldova-orders-azmon-lawappinsights-a2a/) | [definition/](../recipes/caldova-orders-azmon-lawappinsights-a2a/definition/) |
| [caldova-platform-azmon-lawappinsights-a2a](../recipes/caldova-platform-azmon-lawappinsights-a2a/) | [definition/](../recipes/caldova-platform-azmon-lawappinsights-a2a/definition/) |
| [dynatrace-mcp](../recipes/dynatrace-mcp/) | [definition/](../recipes/dynatrace-mcp/definition/) |
| [dynatrace-servicenow](../recipes/dynatrace-servicenow/) | [definition/](../recipes/dynatrace-servicenow/definition/) |
| [law-dynatrace-github-httptrigger-prvalidation](../recipes/law-dynatrace-github-httptrigger-prvalidation/) | [definition/](../recipes/law-dynatrace-github-httptrigger-prvalidation/definition/) |
| [pagerduty-law-vmcosmos](../recipes/pagerduty-law-vmcosmos/) | [definition/](../recipes/pagerduty-law-vmcosmos/definition/) |

[minimal](../recipes/minimal/) has no `definition/`: its only configuration is a common prompt,
which definitions don't cover.

### How recipe files map to a definition

| Recipe file | Definition file |
|---|---|
| `config/skills/*.yaml` + `.md` | `skills/<name>/SKILL.md` |
| `config/subagents/*` | `custom-agents/<name>.md` |
| `config/hooks/*` | `hooks/<name>.yaml` |
| `config/repos/*` | `repositories/<name>.yaml` |
| `config/github-domains/*` | `authentication/github/<label>.yaml` (GitHub App or PAT; OAuth sign-in stays in the portal) |
| `automations/incident-filters/*` | `triggers/response-plans/<name>.yaml` |
| `automations/scheduled-tasks/*` | `triggers/scheduled-tasks/<name>.md` |
| `automations/http-triggers/*` | `triggers/http/<name>.md` |
| `tool-permissions.json` | `settings.yaml` (`toolPermissions`) |
| `connectors.json` | `connectors/<name>.yaml` is supported, but recipes create connectors with the agent's identity, role assignments and secrets, so they stay in the create step |
| `agent.json`, `roles.yaml`, `a2a.json` | None: the agent, identities, role assignments and A2A connections come from the create step |
| `config/common-prompts/*`, `automations/incident-platforms/*`, `data/` | None: common prompts, incident platforms and knowledge files aren't part of the definition format |

For every file and field, see the
[Agent Definition Reference](https://sre.azure.com/docs/reference/agent-definitions).

## Apply a definition

Applying requires the **SRE Agent Administrator** role on the agent.

**Agent Canvas:** in the [SRE Agent portal](https://sre.azure.com), open the agent's
**Agent Canvas**, select **Upload definition** and select the folder. Review the dry run, then
select **Apply definition**.

**Script:** [`bin/apply-definition.sh`](../bin/apply-definition.sh) packs the folder, runs a dry
run, stops if it's invalid, then applies and waits for the result. It needs `az` (signed in),
`curl` 7.84 or later, `jq` and `tar`.

```bash
cd sreagent-templates

# Dry run only: changes nothing
./bin/apply-definition.sh -s <subscription-id> -g <resource-group> -n <agent-name> \
  definitions/my-agent --environment test --dry-run-only

# Dry run, then apply
./bin/apply-definition.sh -s <subscription-id> -g <resource-group> -n <agent-name> \
  definitions/my-agent --environment test
```

| Option | Meaning |
|---|---|
| `-e`, `--environment <name>` | Use `parameters/<name>.json`. Needed when the folder has more than one parameter file. |
| `-p`, `--param <name>=<value>` | A parameter value. Overrides the parameter file and defaults. Repeat for each value. |
| `--secret <name>` | A `secureString` parameter. Its value comes from the environment variable `<name>`, or a hidden prompt. It isn't printed. |
| `--dry-run-only` | Run the dry run and stop. |

The script calls the [data-plane API](https://sre.azure.com/docs/reference/agent-definitions#apply-with-the-api).
It will be replaced by `az sre definition` commands when they're available.
