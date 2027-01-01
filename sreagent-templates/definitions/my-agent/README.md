# my-agent: example agent definition

A complete [agent definition](https://sre.azure.com/docs/capabilities/agent-definitions) (preview)
for an SRE agent that looks after a web API. Start here to see what a definition can hold, then
copy the folder and make it yours.

## What the agent does

- Follows shared instructions written for your service: start from evidence, prefer read-only
  steps, lead reports with user impact.
- Investigates high-severity Azure Monitor alerts for the service with `incident-investigator`,
  in Review mode, using skills for latency, errors and recent changes.
- Reviews the last day's deployments and configuration changes with `change-reviewer` on a
  weekday schedule, created paused.
- Asks for evidence behind every root cause before it finishes a response.
- Adds team instructions to the built-in incident triage agent.

## What's in it

```text
my-agent/
├── sreagent.md                                shared instructions and parameter declarations
├── parameters/
│   ├── test.json                              serviceName web-api-test, looser latency target
│   └── prod.json                              serviceName web-api
├── custom-agents/
│   ├── incident-investigator.md               investigates alerts; selects three skills
│   └── change-reviewer.md                     reviews recent changes; read-only
├── skills/
│   ├── latency-investigation/
│   │   ├── SKILL.md                           where the time goes, step by step
│   │   └── references/latency-queries.md      Application Insights queries the skill links to
│   ├── error-triage/SKILL.md                  group failures by cause and impact
│   └── change-correlation/SKILL.md            line changes up with telemetry
├── built-in-agents/incident-triage.md         team instructions for azsre_incident_triage
├── hooks/require-evidence.yaml                Stop hook: cite evidence before finishing
├── triggers/
│   ├── response-plans/web-api-high-severity.yaml   Sev0 and Sev1 alerts → incident-investigator, Review mode
│   └── scheduled-tasks/change-review.md       weekdays 08:00 UTC → change-reviewer, paused
└── repositories/web-api.yaml                  the service's source code
```

Each file is one resource. Its folder sets the resource type and `name:` sets its identity; the
file name is only a label. `README.md` isn't part of the definition and is ignored when you apply.

## Parameters

`sreagent.md` declares the values that differ per environment. Files use them as `${name}`.

| Parameter | Type | test | prod | Used in |
|---|---|---|---|---|
| `serviceName` | string | `web-api-test` | `web-api` | Instructions, prompts, queries, response-plan title filter |
| `serviceResourceGroup` | string | `rg-web-api-test` | `rg-web-api-prod` | Instructions, `change-reviewer` |
| `repositoryUrl` | string | `https://github.com/contoso/web-api` | same | Instructions, repository |
| `latencyTargetMs` | int | `1000` | `500` (default) | Instructions |
| `changeReviewCron` | string | `0 8 * * 1-5` (default) | same | Scheduled task |

There are no secrets in this folder. If you add a resource with a credential, declare a
`secureString` parameter and supply its value when you apply; never put it in a file.

## Apply

Create the agent first, for example with a [recipe](../../recipes/). Applying requires the
**SRE Agent Administrator** role on the agent.

In the agent's **Agent Canvas**, select **Upload definition**, select this folder, choose the
`test` or `prod` environment, review the dry run and select **Apply definition**. Or, from
`sreagent-templates/`:

```bash
./bin/apply-definition.sh -s <subscription-id> -g <resource-group> -n <agent-name> \
  definitions/my-agent --environment test
```

The dry run reports resources that depend on others in the same folder, such as the scheduled
task's `change-reviewer`, as `Skipped` with `DependencyNotLive`; they're checked during the apply.
Applying the same folder again leaves matching resources `Unchanged`.

## Make it yours

- Set your service in `parameters/test.json` and `parameters/prod.json`.
- Rewrite the body of `sreagent.md`. It replaces the agent's shared instructions; to keep the
  agent's current instructions instead, delete the body and keep only the front matter.
- Change the response plan's platform and filters to match how your alerts arrive. It needs
  Azure Monitor as the agent's incident platform.
- Adjust each custom agent's `tools` list to the tools your agent has.
- Try `change-reviewer` in a chat, then turn on `change-review` in
  [Scheduled tasks](https://sre.azure.com/docs/capabilities/scheduled-tasks), or set
  `status: Active` and apply again.
- To pin the built-in triage agent's availability, add `allowAsTopLevelAgent` and
  `allowAsSubagent` to `built-in-agents/incident-triage.md`. Leaving them out keeps the product
  defaults.
- To keep the configuration you have, select **Download definition** in Agent Canvas and compare it
  with this folder first.

## Not covered

| Not in this folder | Why |
|---|---|
| The agent itself, its identity and role assignments | Created with a recipe, Bicep, Terraform or the portal |
| Connectors | Supported in `connectors/`, but each needs your data source and identity; see the [reference](https://sre.azure.com/docs/reference/agent-definitions#resource-types-and-fields) |
| `settings.yaml` | Supported, but it replaces the agent's tool permission lists; add it only when you mean to |
| Common prompts, knowledge files, the incident platform | Not part of the definition format |

An apply creates or updates the resources in the folder and never deletes. Removing a file
leaves its resource on the agent; delete it in the portal.
