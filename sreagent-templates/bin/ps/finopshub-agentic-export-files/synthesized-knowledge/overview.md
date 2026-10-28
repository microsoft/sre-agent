---
name: finops-hub-014-overview
description: Verified operational map for FinOps Hub 014 in finopshub-public-014-rg and its attached FinOps Toolkit source.
---

## FinOps Hub 014

Cost-data hub deployed in `finopshub-public-014-rg` (UK South). Attached source: `codeRefs/finops-toolkit`, branch `dev`.

### The Map

| Component | Code | Runs on | Logs / data destination | Version check |
|---|---|---|---|---|
| Hub engine | [verified] `src/templates/finops-hub/modules/fx/hub-app.bicep` | [verified] ADF `finops-hub14-engine-tudv7phre22au` | [unreachable] no query-capable operational-log connector; ADF metric available | [verified] resource tag `ftk-version` = `14.0` |
| Analytics | [verified] `src/templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics/app.bicep` | [verified] ADX `finopshubpublic014adx`, database `Hub` | [unreachable] ADX query probe unavailable to agent | [verified] resource tag `ftk-version` = `14.0` |
| Hub data lake | [verified] `src/templates/finops-hub/modules/fx/hub-app.bicep` | [verified] Storage `finopshub14tudv7phre22au` | [unreachable] private network access; no blob query attempted | [verified] tag on hub engine identifies hub version |

- Code -> infra: [verified] deployed ADF and ADX have `cm-resource-parent` for `Microsoft.Cloud/hubs/finops-hub14`; names and pipelines match FinOps Hub templates.
- Logs -> code: [unreachable] no successful telemetry query; therefore no log-message-to-source round trip yet.
- Correlation: [unreachable] no queryable run/log sample. Candidate operational key is ADF pipeline run ID.
- Incident first move: [verified] inspect `PipelineFailedRuns` for the ADF; 0 failures from 13:51-14:51 UTC on September 10, 2026. A Sev0 alert fires when this metric exceeds 0.
- Version distinction: [verified] deployed hub is `14.0`; attached `dev` branch reports `15.0.0-dev.0` in `package.json`, so source head is not evidence of the deployed build.

### Quick Links
- [Architecture](architecture.md) - components, paths, environments
- [Deployment](deployment.md) - build/deploy commands and live version lookup
- [Logs](logs.md) - available signals, queries, and access gap
- [Debugging](debugging.md) - alert and first response
