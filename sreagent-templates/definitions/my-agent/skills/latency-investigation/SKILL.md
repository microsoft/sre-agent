---
name: latency-investigation
description: Find where and why the web API got slower, using request duration, dependency timings and recent changes.
---

# Latency investigation

1. Measure the regression. Compare p50, p95 and p99 request duration for the last hour
   with the same hour a day earlier. Use the queries in
   [references/latency-queries.md](references/latency-queries.md).
2. Find where the time goes. Break duration down by operation, then by dependency
   (database, cache, downstream HTTP calls).
3. Check saturation: CPU, memory, thread or connection pools, and instance count.
4. Check for a change in the same window with the change-correlation skill.
5. Report the slowest operations, the dependency or resource that explains the extra time,
   the evidence, and the smallest safe next step.
