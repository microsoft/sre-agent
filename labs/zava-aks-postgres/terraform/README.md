# Configure the Zava SRE Agent with Terraform

This folder manages the Zava agent configuration in `sre-config/` with the
[`microsoft/sreagent`](https://registry.terraform.io/providers/microsoft/sreagent/latest)
Terraform provider. It is an optional path next to
`scripts/setup-sre-agent.ps1`.

`azd up` runs `setup-sre-agent.ps1`, which deploys the connectors and creates
every object below. By default this stack imports those objects on its first
apply (`adopt_existing = true`), so Terraform owns them from then on.

## What it manages

| Resource | Source in `sre-config/` |
|---|---|
| 2 `sreagent_python_tool` | `tools/*.py`, settings in `agent-config.json` |
| 9 `sreagent_skill` | `skills/*.md` (with `shared-context.md` inlined) |
| 2 `sreagent_subagent` | `agents/*.json` with the `hooks/readonly-evidence.py` PreToolUse hook |
| 4 `sreagent_response_plan` | `incidentFilters` in `agent-config.json` |
| `sreagent_knowledge_file` | `knowledge-base/*.md` |
| `sreagent_agent_settings` | `custom-instructions.md` |
| Microsoft Learn tools | Enabled by `scripts/enable-learn-tools.ps1` |

The azd deployment keeps owning the agent and its connectors (App Insights,
Log Analytics, Azure Monitor, and Microsoft Learn). This stack configures only
the agent's data plane.

The provider does not manage MCP tool enablement yet. After apply, Terraform
runs `scripts/enable-learn-tools.ps1` to turn on the three Microsoft Learn
tools that the skills use, the same as Step 5 of the setup script.

## Control plane

This stack covers the data plane only. The agent resource
(`Microsoft.App/agents`) and its connectors (`Microsoft.App/agents/connectors`)
come from the lab's Bicep templates and `setup-sre-agent.ps1`.

Terraform can already manage the control plane in a separate root module. Use
the [AzAPI provider](https://registry.terraform.io/providers/Azure/azapi/latest)
with the stable `2026-07-01` API, as shown in the
[AzAPI SRE Agent example](https://github.com/Azure/terraform-provider-azapi/tree/main/examples/Microsoft.App_agents%402026-07-01).
A native `azurerm_sre_agent` resource is in review in
[hashicorp/terraform-provider-azurerm#33823](https://github.com/hashicorp/terraform-provider-azurerm/pull/33823).
Later pull requests will add a Terraform control-plane option for this lab.
The provider's
[two-stack guide](https://registry.terraform.io/providers/microsoft/sreagent/latest/docs)
explains how the two root modules connect.

## Prerequisites

- The lab is deployed with `azd up`.
- Terraform 1.7 or later.
- PowerShell 7.4 or later (`pwsh`) and the Azure CLI.
- `az login` as a user with the SRE Agent Administrator role on the agent.

## Steps

1. Create the variables file from the azd environment values:

   ```powershell
   cd terraform
   Copy-Item terraform.tfvars.example terraform.tfvars
   azd env get-values
   ```

   Copy `SRE_AGENT_ENDPOINT`, `RESOURCE_GROUP`, `DB_HOST`, `DB_NAME`,
   `SRE_AGENT_CLIENT_ID`, and `SRE_AGENT_IDENTITY_NAME` into
   `terraform.tfvars`.

2. Initialize and review the plan:

   ```powershell
   terraform init
   terraform plan
   ```

   The first plan imports the existing objects. It also updates the response
   plans (to set their display names) and re-uploads the knowledge file,
   because the agent does not return file content.

3. Apply:

   ```powershell
   terraform apply
   ```

4. Edit files in `sre-config/` and run `terraform apply` again to update the
   agent. A second `terraform plan` with no edits shows no changes.

## Notes

- If the setup script never ran on the agent, set `adopt_existing = false`.
  Otherwise the import fails because the objects do not exist.
- After Terraform owns the objects, use Terraform for changes. Rerunning
  `setup-sre-agent.ps1` writes the same objects and Terraform reports drift.
- If the Learn tools are not registered yet, the apply fails with a message
  from `enable-learn-tools.ps1`. Run `terraform apply` again after the
  `learn-docs` connector is ready. Set `enable_learn_tools = false` to skip
  this step.
- Content placeholders (`@@RG@@`, `@@SHARED@@`, `@@DB_HOST@@`, `@@DB_NAME@@`,
  `@@SRE_AGENT_CLIENT_ID@@`, `@@SRE_AGENT_PRINCIPAL_NAME@@`) are replaced the
  same way the setup script replaces them.
- Response plans match `AzMonitor` incidents. The agent's incident platform
  must be Azure Monitor, which the Bicep template sets.
- `terraform destroy` removes the tools, skills, subagents, response plans,
  and knowledge files. It leaves the custom instructions and the Learn tool
  settings in place.
- `terraform.tfvars` and state files are ignored by Git. State contains the
  rendered tool source and knowledge file content, so store it securely if you
  use a remote backend.
