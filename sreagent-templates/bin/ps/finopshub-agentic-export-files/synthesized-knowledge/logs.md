---
name: finops-hub-014-observability
description: Available operational signals and current telemetry-query gap for FinOps Hub 014.
---

## Operational Signals

- [verified] ADF `finops-hub14-engine-tudv7phre22au` exposes the `PipelineFailedRuns` metric.
- [verified] query used on September 10, 2026:

```bash
az monitor metrics list --resource /subscriptions/0c75116a-7d19-4a9e-827c-d3ec692ae9be/resourceGroups/finopshub-public-014-rg/providers/Microsoft.DataFactory/factories/finops-hub14-engine-tudv7phre22au --metric PipelineFailedRuns --interval PT5M --aggregation Total --start-time 2026-09-10T13:51:00Z --end-time 2026-09-10T14:51:00Z --subscription 0c75116a-7d19-4a9e-827c-d3ec692ae9be -o json
```

- [verified] the query returned 0 failures for every 5-minute point in that window.
- [verified] a Sev0 metric alert `sev0-adf-pipeline-failure-hub014` fires when `PipelineFailedRuns > 0` over 5 minutes.

## Destinations and Gaps

- [verified] ADX `https://finopshubpublic014adx.uksouth.kusto.windows.net`, database `Hub`, is the analytics destination used by the hub templates.
- [unreachable] no available query tool successfully queried ADX or Log Analytics in this session; no table, component filter, event message, or correlation field is verified.
- [unreachable] no logs-to-code round trip until a query-capable ADX or Log Analytics connector is available.
