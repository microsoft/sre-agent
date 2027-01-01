# pr-review: workflow template

Adds a read-only pull-request reviewer to an existing SRE Agent. Based on the
[pull-request review example](https://sre.azure.com/docs/capabilities/deploy/package-a-workflow#example-pull-request-review)
in the product docs.

## What it adds

| File | Resource |
|---|---|
| `custom-agents/pr-review-agent.md` | Custom agent `pr-review-agent`: reviews pull requests, never changes them |
| `skills/pr-review-checklist/SKILL.md` | Skill `pr-review-checklist`: the review procedure and report format |
| `triggers/scheduled-tasks/pr-review-weekdays.md` | Scheduled task `pr-review-weekdays`, created **paused** |
| `sreagent.md` | Parameters only. It has no body, so the agent's shared instructions stay as they are. |
| `parameters/prod.json` | Example values. Edit it before applying. |

Every name starts with `pr-review` so it won't overwrite another resource on the agent. There's
no `settings.yaml`, so tool permissions and other agent-wide settings don't change.

This is a scheduled review, not a GitHub pull-request event subscription, and it doesn't
publish comments. Findings appear in the task's thread.

## Before you apply

- Connect the repository to the agent with read access
  ([Connect source code](https://sre.azure.com/docs/tutorials/connectors/connect-source-code)).
- `pr-review-agent` has no `tools` list, so it uses the agent's enabled tools, including the
  pull-request tools of your GitHub or Azure DevOps integration. To narrow them, add a `tools:`
  list to `custom-agents/pr-review-agent.md`. Its instructions and Review mode ask for read-only
  behavior; to enforce it, deny write tools with
  [tool access policies](https://sre.azure.com/docs/concepts/tool-access-policies).
- Dry run and apply require the **SRE Agent Administrator** role on the agent.

## Parameters

| Parameter | Required | Default | Used in |
|---|---|---|---|
| `repositoryUrl` | ✅ | | The scheduled task's prompt: which repository to review |
| `reviewCron` | | `0 9 * * 1-5` (09:00 UTC on weekdays) | The scheduled task's `cronExpression` |

## Apply

In the agent's **Agent Canvas**, select **Upload definition**, select this folder, review the dry run and
select **Apply definition**. Or, from `sreagent-templates/`:

```bash
./bin/apply-definition.sh -s <subscription-id> -g <resource-group> -n <agent-name> \
  definitions/templates/pr-review --param repositoryUrl=https://github.com/<org>/<repo>
```

The dry run reports the scheduled task as `Skipped` with `DependencyNotLive`: it refers to
`pr-review-agent`, which this folder creates, so it's checked during the apply.

## Try it, then turn on the schedule

1. In a new chat, select `pr-review-agent` and ask it to review one pull request.
2. Check that the findings are useful and that it didn't change anything.
3. Select **Turn on** for `pr-review-weekdays` (see
   [Scheduled tasks](https://sre.azure.com/docs/capabilities/scheduled-tasks)), or set
   `status: Active` in its file and apply again.

## Remove it

An apply never deletes. To remove the workflow, delete these resources in the portal, in this
order: scheduled task `pr-review-weekdays`, custom agent `pr-review-agent`, skill
`pr-review-checklist`. Deleting the folder or a file leaves the resources on the agent.
