---
name: finops-hub-014-architecture
description: Verified Azure resource and code map for FinOps Hub 014.
---

## Components

| Component | Source | Azure resource | Purpose |
|---|---|---|---|
| Orchestration | [verified] `src/templates/finops-hub/modules/fx/hub-app.bicep` | ADF `finops-hub14-engine-tudv7phre22au` | Executes hub ingestion and analytics pipelines. System-assigned identity enabled. |
| Data lake | [verified] same module | Storage `finopshub14tudv7phre22au` | Hierarchical-namespace storage for hub data. Public access disabled. |
| Analytics | [verified] `src/templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics/app.bicep` | ADX `finopshubpublic014adx`, database `Hub` | Receives FinOps data through ADF ingestion. Cluster is running. |
| Trigger control | [verified] same source module | UAMI `finops-hub14-engine-tudv7phre22au_triggerManager` | Starts and stops ADF triggers. |
| File upload management | [verified] `src/templates/finops-hub/modules/fx/hub-storage.bicep` | UAMI `finopshub14tudv7phre22au_blobManager` | Manages file uploads to hub storage. |

## Verified Flow

```mermaid
flowchart LR
  Exports[Cost / query exports] --> Storage[finopshub14tudv7phre22au]
  Storage --> ADF[finops-hub14-engine-tudv7phre22au]
  ADF --> ADX[finopshubpublic014adx / Hub]
  TriggerManager --> ADF
```

- [verified] deployed ADF pipelines include `config_InitializeHub`, `ingestion_ExecuteETL`, `ingestion_ETL_dataExplorer`, `msexports_ExecuteETL`, `msexports_ETL_ingestion`, and Resource Graph query ingestion.
- [verified] the storage account is the source for a system Event Grid topic; event-driven ingestion is part of the deployment footprint.
- [verified] the attached repository is `dev`; its package version is `15.0.0-dev.0`, whereas deployed hub resources are tagged `ftk-version: 14.0`.
