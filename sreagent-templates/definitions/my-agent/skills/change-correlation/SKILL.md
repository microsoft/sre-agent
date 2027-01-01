---
name: change-correlation
description: Check whether a deployment, configuration change or commit lines up with a change in the web API's behavior.
---

# Change correlation

1. List changes in the window that starts six hours before the problem began: deployments,
   configuration and scaling changes in the Azure activity log, and merged commits.
2. Line each change up with the telemetry. A change that came before the problem started is a
   candidate; one that came after it isn't the cause.
3. For each candidate, read the diff or the changed settings and explain how it could cause
   the observed behavior.
4. Report candidates in order of likelihood, with the evidence for and against each, and
   whether rolling back is safe.
