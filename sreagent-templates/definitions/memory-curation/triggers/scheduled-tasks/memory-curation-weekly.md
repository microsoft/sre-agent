---
name: memory-curation-weekly
description: Weekly read-only audit of the agent's synthesized memory.
agent: memory-curation-agent
agentMode: Review
cronExpression: ${curationCron}
status: Paused
---

Use the memory-curation-audit skill to audit memories/synthesizedKnowledge/. Return the report
in this task's thread. Do not change any files, send mail or post to Teams.
