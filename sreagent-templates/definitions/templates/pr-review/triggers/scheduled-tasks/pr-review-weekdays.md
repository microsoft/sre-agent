---
name: pr-review-weekdays
description: Review up to three open pull requests and report actionable findings.
agent: pr-review-agent
agentMode: Review
cronExpression: ${reviewCron}
status: Paused
---

Use the pr-review-checklist skill to review up to three open pull requests in ${repositoryUrl},
oldest first, skipping drafts. Return the findings for each pull request in this task's thread.
Do not edit code, approve or merge pull requests, or publish comments.
