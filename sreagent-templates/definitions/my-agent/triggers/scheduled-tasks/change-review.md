---
name: change-review
description: Review the last day's deployments and configuration changes for risk.
agent: change-reviewer
agentMode: Review
cronExpression: ${changeReviewCron}
status: Paused
---

Review the changes to ${serviceName} in the last 24 hours. Report only the changes that carry
risk, with evidence. Don't change anything.
