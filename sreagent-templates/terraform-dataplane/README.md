# SRE Agent Data-Plane Terraform Stack

Companion root module for [`../terraform`](../terraform/) that manages an
existing Azure SRE Agent's data-plane configuration using the
[`microsoft/sreagent`](https://registry.terraform.io/providers/microsoft/sreagent/latest)
Terraform provider.

Keep this module in its own state file (separate from `../terraform`) so the
control-plane `Microsoft.App/agents` resource exists before `microsoft/sreagent`
connects to the agent's data-plane endpoint.

## What it manages

- `sreagent_agent_settings` (when `custom_instructions` is set)
- `sreagent_knowledge_file`
- `sreagent_skill`
- `sreagent_subagent`
- `sreagent_response_plan`
- `sreagent_http_trigger`

## Usage

```bash
# 1. Deploy the control plane first
cd sreagent-templates/terraform
terraform apply

# 2. Configure the data plane using the deployed agent's ARM resource ID
AGENT_ID=$(terraform output -raw agent_id)
cd ../terraform-dataplane
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars with your skills, subagents, response plans, and triggers

terraform init
terraform apply -var="agent_resource_id=${AGENT_ID}"
```
