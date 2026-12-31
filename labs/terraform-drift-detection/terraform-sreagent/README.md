# Configure the SRE Agent Skill and HTTP Trigger with Terraform

This folder sets up the drift detection skill and HTTP trigger with the
[`microsoft/sreagent`](https://registry.terraform.io/providers/microsoft/sreagent/latest)
Terraform provider. Use it instead of creating them in the portal.

## What it creates

- `sreagent_skill.terraform_drift_analysis`: uploads
  `../skills/terraform-drift-analysis.md` as a custom skill.
- `sreagent_http_trigger.terraform_drift_webhook`: creates the inbound HTTP
  trigger and outputs `trigger_url` for `../terraform/terraform.tfvars`.

## Prerequisites

- An existing Azure SRE Agent instance.
- Terraform 1.7 or later.
- `az login` as a user with permission to manage SRE Agent configuration
  (`SRE Agent Administrator` if setting `agent_mode = "autonomous"`).

## Usage

```powershell
cd labs/terraform-drift-detection/terraform-sreagent
Copy-Item terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars with your SRE Agent endpoint or resource ID

terraform init
terraform apply

# Copy the generated trigger URL into ../terraform/terraform.tfvars
terraform output -raw trigger_url
```

Paste the `trigger_url` output into `../terraform/terraform.tfvars` as
`sre_agent_trigger_url`, then run `terraform apply` in `../terraform/`.
