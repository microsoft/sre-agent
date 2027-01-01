# Repeatable Zava demos

Use the committed source revision that you have rehearsed. Do not fetch/merge
upstream immediately before presenting. The kit reuses `azd up` and the existing
deployment hooks; it does not depend on a chat session or a portal-only setup.
PowerShell 7.4+, Azure CLI, and azd are required; local Docker/kubectl are not.

## One-time setup

From `labs\zava-aks-postgres`:

```powershell
Copy-Item .\demo.example.json .\demo.local.json
notepad .\demo.local.json
```

Set the real tenant/subscription GUIDs, responsible owner, expiry (`yyyy-MM-dd`),
region, and a distinct lowercase environment name for each new environment.
The resource group is always `rg-<EnvironmentName>`. Keep the same profile when
checking, resetting, or removing that environment. After teardown, use a fresh
environment name to avoid reusing a deleted workspace identity.

`demo.local.json` and `demo.*.local.json` are ignored by Git. Never commit actual
deployment profiles, `.azure`, tokens, snapshots, or exported runtime state.
The lab's Bicep and `sre-config` are the source of truth for infrastructure and
agent configuration.

## Commands

Run these through `pwsh`, even if the terminal itself is Windows PowerShell 5.1:

```powershell
# Preview the target and cost notice without signing in or changing resources.
pwsh -NoProfile -File .\scripts\demo.ps1 -Action Deploy -WhatIf

# Explicitly confirm provisioning. Reuses the existing azd hooks and source.
pwsh -NoProfile -File .\scripts\demo.ps1 -Action Deploy

# Read-only cloud readiness checks. Does not reset, remediate or close alerts.
pwsh -NoProfile -File .\scripts\demo.ps1 -Action Check

# AFTER the demo: operator cleanup, not evidence of autonomous recovery.
pwsh -NoProfile -File .\scripts\demo.ps1 -Action Reset -Scenario Database

# Separately confirm permanent teardown, including azd predown cleanup.
pwsh -NoProfile -File .\scripts\demo.ps1 -Action Remove
```

Use `-Profile .\demo.customer.local.json` for another profile.
Reset requires one of `Database`, `Network`, `Performance`, `BadDeploy`, or
`Compound`. It repairs only the selected scenario, checks its cleanup, and waits
up to 900 seconds for public recovery and demo alert monitor conditions to resolve.
Use `-RecoveryTimeoutSeconds` to change that bounded wait. Other active faults
make readiness fail rather than being silently repaired.

Deploy, Reset, and Remove use PowerShell confirmation prompts. `-WhatIf` returns
before authentication or Azure operations. Do not suppress confirmations unless
you have explicitly reviewed the exact target and operation.

The first real operation signs in interactively to the profile's tenant.
CLI/AZD authentication is isolated under `.azure\demo-kit`; the machine's shared
subscription/default is not changed. The profile must match the token tenant
and subscription. Existing azd target bindings cannot silently be retargeted.
These local auth caches are sensitive: use an access-controlled workstation.
Check performs cloud reads only, but may sign in/cache tokens locally.

Deploy previews provision changes before `azd up`; it does not retry failed
provisioning, change SKUs/regions, or delete failed clusters automatically.
It persists owner/expiry tags through Bicep, discovers the new ingress VIP and
attached node-subnet NSG, and permits Internet TCP/80 to that VIP only.
Port 443 is not opened/configured by this helper; the lab is HTTP-only.
A priority-500 conflict stops instead of overwriting another rule.

When using plain `azd up` rather than the wrapper, first set `AZURE_LOCATION` and
`ZAVA_RESOURCE_TAGS` (a JSON object containing owner/expiry) in that environment.
Without resource tags supplied, Bicep cannot preserve manually applied owner/expiry
values. Do not combine plain azd operations with an unrelated shared CLI context.

## Before each call

For occasional calls, deploy the day before and rehearse. For closely spaced calls,
keep the same environment and run Check before each call and Reset after each
rehearsal. Azure capacity, permissions and service startup remain external
dependencies; a source snapshot is not a capacity reservation.

Check verifies public health, 50 products, the operational storefront banner,
both baseline category indexes, recent API telemetry, enabled PT5M dispatch
alerts, resolved demo monitor conditions, connectors, source-matched managed SRE
configuration, agent mode/access/platform, and key live identity roles.
It fails loudly on drift; it does not run setup to overwrite it. Investigate
before explicitly using the existing setup script's `-UpdateExisting`.
It does not prove a successful autonomous remediation or compare performance
under sustained load. Rehearse the intended scenario once before presenting.

Expected infrastructure allowance: USD 1,500-1,800/month at low traffic, PLUS
unpriced SRE consumption and variable telemetry/egress/build charges. This is
not a spending cap. Expiry tags do not stop/delete resources. Stopping only
PostgreSQL or AKS still leaves firewall and other costs.

## Presentation flow (15-20 minutes)

1. Show the healthy storefront and its 50 products. Explain AKS, PostgreSQL and telemetry.
2. Show the SRE connectors, architecture knowledge and response plans. Known
   incidents are autonomous/High; unknown Zava incidents require Review.
3. Inject ONE scenario in a correctly targeted terminal. Never stack faults
   unintentionally or run an operator fix during an autonomous recovery demo.
4. Show the public symptom, then the actual SRE incident, evidence and actions.
   The storefront's "agent investigating" label is static, not live agent status.
5. Show healthy endpoints/products after recovery. Claim only actions you observed.
6. Wait for `monitorCondition == Resolved` before another scenario. Closing an
   alert is not the same as resolving its underlying monitor condition.

For database outage, the existing `break-sql.ps1` stops PostgreSQL: health becomes
unhealthy/DB disconnected and products return 503. Expected agent action is to
identify the stopped ARM state and start the server.

For bad deployment, `break-bad-deploy.ps1` creates a rollout with `FAULT_INJECT=500`.
Products return 500 while health/DB remain healthy. This is a controlled config
regression, not a new image. Expected agent action is evidence-based rollback.

Invoke break scripts only from the correct Azure context. To avoid returning to
an unrelated shared context after the wrapper exits, start a dedicated shell:

```powershell
pwsh -NoProfile
$env:AZURE_CONFIG_DIR = Join-Path (Get-Location) '.azure\demo-kit\cli'
az account show --query '{subscription:id,tenant:tenantId}' -o table

# Confirm those IDs match demo.local.json before running ONE command:
.\.github\skills\running-demo\scripts\break-sql.ps1 -ResourceGroup 'rg-<EnvironmentName>'
# OR:
.\.github\skills\running-demo\scripts\break-bad-deploy.ps1 -ResourceGroup 'rg-<EnvironmentName>' -ClusterName '<actual-cluster-name>'
```

Do not pass `-SkipTelemetryCheck` to work around an error. Query errors and an
empty workspace are different conditions. If the agent fails, show the result
honestly and explicitly label any subsequent Reset as operator intervention.

## Preserve and restore

Commit source, tests and this guide on a dedicated branch; tag a release only
after a real rehearsal. A local Git commit is not a remote backup. Push to an
approved private fork/branch separately when authorized.

Keep the profile and original `.azure\<EnvironmentName>` deployment metadata in
access-controlled backup if you need to move to another workstation. Do not move
cached tokens between machines; sign in again. Fresh deployments can start from
source plus a new profile. Remove requires the original environment metadata,
because `azd down` also cleans subscription Reader and AMPLS links outside the
ordinary resource deletion path. It verifies group deletion and the runtime
identity's subscription Reader removal. Do not substitute `az group delete`.
