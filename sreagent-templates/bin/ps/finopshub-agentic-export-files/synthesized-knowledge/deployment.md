---
name: finops-hub-014-deployment
description: Verified local build/deploy commands and live FinOps Hub 014 version lookup.
---

## Source Build and Deploy

- [verified] source `package.json`: `npm run build` calls `pwsh -Command ./src/scripts/Build-Toolkit`.
- [verified] source `package.json`: `npm run deploy-test` calls `pwsh -Command ./src/scripts/Deploy-Toolkit -Build -Test`.
- [verified] source `src/scripts/Get-Version.ps1` reads the package version.

## What's Running

[verified] Run this to retrieve the deployed hub version:

```bash
az resource show --ids /subscriptions/0c75116a-7d19-4a9e-827c-d3ec692ae9be/resourceGroups/finopshub-public-014-rg/providers/Microsoft.DataFactory/factories/finops-hub14-engine-tudv7phre22au --query tags.ftk-version -o tsv
```

- [verified] Returned `14.0` on September 10, 2026.
- [verified] ADX `finopshubpublic014adx` also has `ftk-version: 14.0`.
- [unreachable] deployment history does not expose the original FinOps Hub deployment artifact/version; use current resource tags for the live version.

## Rollback

- [unreachable] no verified rollback procedure yet. Do not infer it from local development scripts.
