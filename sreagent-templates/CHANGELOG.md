# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

- **MAJOR**: Breaking changes (new required params, changed agent.json format, removed recipes)
- **MINOR**: New features (new recipe, new deploy backend, new CLI flag)
- **PATCH**: Bug fixes, docs, test improvements

## [Unreleased]

### Breaking Changes
- `webhookBridgeName` replaces `webhookBridgeUrl` in the main Bicep template, and the standalone bridge template no longer returns `logicAppCallbackUrl`. Consumers must retrieve the callback URL explicitly with `listCallbackUrl`.
- Webhook bridge lookup or deployment failures now stop Bash and PowerShell `apply-extras`, so later configuration steps do not run after a bridge failure.

### Added
- Agent definitions (preview), the easy way to configure an agent: keep its configuration as one folder, dry run it, apply it. `definitions/` holds the `my-agent` example and the `pr-review` and `memory-curation` workflow templates, every recipe except `minimal` gains a `definition/` folder beside `config/`, and `bin/apply-definition.sh` dry-runs and applies a definition folder. Recipes, `config/`, deploy scripts and backends work as before.
- `examples/teams-outlook-connectors/` shows how to deploy the Teams and Outlook managed connectors through `connectors.json`, followed by a one-time portal sign-in. It distinguishes the managed Teams connector from the separate native Teams integration.

### Changed
- Connector resource loops no longer serialize separate connector deployments.
- `deploy.sh` prints a sign-in reminder when Teams or Outlook connectors are deployed. `clone-agent.sh`, `GETTING-STARTED.md`, and recipe `roles.yaml` comments now point to managed connectors in `connectors.json` instead of `api-connection` roles.
- Webhook bridge scripts print the Logic App name and a `listCallbackUrl` retrieval command instead of the callback URL.

### Fixed
- Assemble an enabled legacy production-delete toggle into one data-plane hook,
  preserving customer definitions. Apply the assembled extras or force
  redeployment to install it; direct Bicep deployment does not convert the toggle.
- Detect added defaults, changed same-name hook definitions and removed hook
  fields before deployment, while keeping identical normalized definitions
  unchanged. Unreadable deployed hooks are reapplied rather than blocking
  ARM-only deployments.
- Classify AWS tool names by every name word so verb-first, multi-word service,
  kebab-case and PascalCase destructive operations are denied.
- Align recipe governance hooks with tool names and verify matcher coverage.
  Preserve AWS read-only queries and existing Bicep parameter compatibility.
- Discover available Azure SRE Agent regions from the selected subscription in Bash and PowerShell workflows, with all 20 live regions as the offline fallback.
- Made `export-agent.sh` detect and install PyYAML before export, with an isolated-environment fallback and actionable failure guidance.
- `new-agent` and `add-recipe` (Bash and PowerShell) again treat a `{{key:bool}}` value such as a Log Analytics or Application Insights resource ID as `true`; only empty and false-style values (`false`, `0`, `no`, `n`, `off`) are `false`. Since the Agent 365 change, a resource ID stopped generation with "must be a boolean value".
- Recipe dry-run tests report the Terraform plan as skipped, not failed, when no Azure login is available; the generated Terraform variables are still checked.

## [1.0.0] — 2026-05-07

### Deploy Backends
- **Bicep** (`deploy.sh`) — ARM deployment via `az deployment sub create`
- **Terraform** (`deploy-tf.sh`) — azapi provider, per-agent workspaces, same config dir
- **PowerShell** (`Deploy-Agent.ps1`) — full PS7 port of all bash scripts
- **azd** (`azd up`) — Azure Developer CLI wrapper via hooks

### Recipes (3P)
- `azmon-lawappinsights` — Azure Monitor alert response with App Insights + Log Analytics
- `pagerduty-law-vmcosmos` — PagerDuty with VM, CosmosDB, HTTP error investigation
- `dynatrace-mcp` — Dynatrace MCP connector for app error investigation

### Core Scripts
- `new-agent.sh` / `New-Agent.ps1` — interactive or `--non-interactive` recipe setup
- `deploy.sh` / `deploy-tf.sh` / `Deploy-Agent.ps1` — multi-backend deploy
- `export-agent.sh` / `Export-Agent.ps1` — export live agent for cloning
- `verify-agent.sh` / `Verify-Agent.ps1` — 22-point post-deploy verification
- `diff-agent.sh` / `Diff-Agent.ps1` — compare config vs live agent
- `apply-extras.sh` / `Apply-Extras.ps1` — ARM sub-resources + data-plane config

### Infrastructure
- Bicep: `main.bicep` + `agent-core.bicep` + `agent-extensions.bicep`
- Terraform: `main.tf` + `variables.tf` + `outputs.tf` + `versions.tf`
- RBAC: system MI + UAMI roles on target RGs (Reader, Log Analytics Reader, Contributor)
- Connector timeouts: 10min guard for K8s extension install hangs

### Testing
- Dry-run test suite: 6 recipes × 4 backends (Bicep, TF, PS, azd-style)
- Content validation: skill specs, subagent handoffs, connector types, no unreplaced placeholders

### Fixes in this release
- ARM sub-resource migration for Cloud Shell compatibility
- System MI RBAC on target RGs (was missing — caused 403 on connector queries)
- Skill encoding for TF (restructured to match Bicep: name, description, tools, skillContent)
- KnowledgeFile connectors via apply-extras ARM PUT (not Bicep — avoids K8s hang)
- Region: removed hardcoded `eastus2` default, location now required
- Model provider: added prompt with Anthropic/GitHubCopilot/MicrosoftFoundry + EU data residency warning
- PS bugs: Get-ChildItem -Include, stderr in JSON parse, StrictMode safety, parameter mismatches
- Empty repo URL handling: skip GitHub auth prompt when no repo configured
- Recipe fixes: incident platform type casing, trailing commas, missing fields, expected-config.json connector lists

---

_When upgrading: check Breaking Changes section. If empty, upgrade is safe._
_To check your version: `cat VERSION`_
_To see what changed: `git log v<old>..v<new> --oneline`_
