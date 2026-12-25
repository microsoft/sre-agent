# memory-curation: workflow template

Adds a read-only audit of the agent's own memory to an existing SRE Agent. It reports duplicated
or stale notes and proposes changes; it doesn't change the memory. Based on the
[memory curation example](https://sre.azure.com/docs/capabilities/deploy/package-a-workflow#example-memory-curation)
in the product docs.

## What it adds

| File | Resource |
|---|---|
| `custom-agents/memory-curation-agent.md` | Custom agent `memory-curation-agent`, with file-reading and memory-search tools |
| `skills/memory-curation-audit/SKILL.md` | Skill `memory-curation-audit`: the audit procedure and report format |
| `triggers/scheduled-tasks/memory-curation-weekly.md` | Scheduled task `memory-curation-weekly`, created **paused** |
| `sreagent.md` | Parameters only. It has no body, so the agent's shared instructions stay as they are. |

Every name starts with `memory-curation` so it won't overwrite another resource on the agent.
There's no `settings.yaml`, so tool permissions and other agent-wide settings don't change.
The template supplies the procedure, not memory files, and doesn't move, restore or version the
agent's existing memory.

## Before you apply

- The custom agent reads the agent's memory in `memories/synthesizedKnowledge/`. An agent with
  little history has little to audit.
- The custom agent's instructions and Review mode ask for read-only behavior. To enforce it, deny
  file-writing tools with [tool access policies](https://sre.azure.com/docs/concepts/tool-access-policies).
- Dry run and apply require the **SRE Agent Administrator** role on the agent.

## Parameters

| Parameter | Required | Default | Used in |
|---|---|---|---|
| `curationCron` | | `0 7 * * 1` (07:00 UTC on Mondays) | The scheduled task's `cronExpression` |

## Apply

In the agent's **Agent Canvas**, select **Upload definition**, select this folder, review the dry run and
select **Apply definition**. Or, from `sreagent-templates/`:

```bash
./bin/apply-definition.sh -s <subscription-id> -g <resource-group> -n <agent-name> \
  definitions/templates/memory-curation
```

The dry run reports the scheduled task as `Skipped` with `DependencyNotLive`: it refers to
`memory-curation-agent`, which this folder creates, so it's checked during the apply.

## Try it, then turn on the schedule

1. In a new chat, select `memory-curation-agent` and ask for an audit.
2. Check the report, and that no files changed.
3. Select **Turn on** for `memory-curation-weekly` (see
   [Scheduled tasks](https://sre.azure.com/docs/capabilities/scheduled-tasks)), or set
   `status: Active` in its file and apply again.

If you later allow writes, name the files the agent may change and protect files that other
automations use.

## Remove it

An apply never deletes. To remove the workflow, delete these resources in the portal, in this
order: scheduled task `memory-curation-weekly`, custom agent `memory-curation-agent`, skill
`memory-curation-audit`. Deleting the folder or a file leaves the resources on the agent.
