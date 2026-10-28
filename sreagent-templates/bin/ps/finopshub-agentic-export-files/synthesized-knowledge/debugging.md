---
name: finops-hub-014-debugging
description: First-response procedure verified from the FinOps Hub 014 alert configuration and live metric.
---

## First Move: ADF Pipeline Failures

1. [verified] Check `PipelineFailedRuns` on ADF `finops-hub14-engine-tudv7phre22au` for the alert window.
2. [verified] Alert `sev0-adf-pipeline-failure-hub014` is Sev0, evaluates every 5 minutes, and triggers when total failed runs exceed 0.
3. [verified] Live ADF pipeline names include `ingestion_ExecuteETL`, `ingestion_ETL_dataExplorer`, `msexports_ExecuteETL`, `msexports_ETL_ingestion`, `queries_ExecuteETL`, and `queries_ResourceGraph_ExecuteQuery`.
4. [unreachable] pipeline-run detail queries and ADX operational logs were not available through agent tools; use the Azure portal or grant a query-capable monitoring connector to identify the failing run and its error.

## Related Service State

- [verified] ADX `finopshubpublic014adx` was `Running` on September 10, 2026.
- [verified] storage `finopshub14tudv7phre22au` was available; public network access is disabled.
