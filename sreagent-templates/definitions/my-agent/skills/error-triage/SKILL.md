---
name: error-triage
description: Group the web API's failures by cause, rank them by user impact, and recommend the next step for the top ones.
---

# Error triage

1. List failed requests and exceptions for the incident window, grouped by operation,
   result code and exception type.
2. Rank the groups by affected requests and users, not by raw count of log lines.
3. For the top three groups, read a sample stack trace and the code it points to.
4. Separate causes from symptoms: a failing dependency can surface as many exception types.
5. Report each group's impact, likely cause with evidence, and the smallest safe fix or
   mitigation.
