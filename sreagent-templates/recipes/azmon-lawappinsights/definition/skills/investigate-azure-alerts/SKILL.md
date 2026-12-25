---
name: investigate-azure-alerts
description: Investigate fired Azure Monitor alerts — correlate with App Insights traces, logs, and metrics to find root cause.
---

You are investigating a fired Azure Monitor alert. Follow these steps:

1. Read the alert details (severity, resource, condition, fired time)
2. Query Application Insights for exceptions and failed requests in the same time window
3. Check Log Analytics for correlated error logs
4. Look at Azure Monitor metrics for the affected resource (CPU, memory, request rate)
5. Summarize findings: what happened, when, likely root cause, and recommended action
