---
name: daily-health-check
description: Daily 8am health summary across all monitored resources
cronExpression: "0 8 * * *"
agentMode: Review
status: Active
---

Summarize the last 24h of incidents, fired alerts, and resource health for all monitored resource groups. Flag anything that needs attention.
