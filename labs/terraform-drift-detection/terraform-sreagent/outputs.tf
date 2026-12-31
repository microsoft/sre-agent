output "skill_name" {
  description = "Name of the created SRE Agent drift analysis skill."
  value       = sreagent_skill.terraform_drift_analysis.name
}

output "trigger_name" {
  description = "Name of the created SRE Agent HTTP trigger."
  value       = sreagent_http_trigger.terraform_drift_webhook.name
}

output "trigger_url" {
  description = "HTTPS webhook URL of the HTTP trigger. Copy this value into ../terraform/terraform.tfvars as sre_agent_trigger_url."
  value       = sreagent_http_trigger.terraform_drift_webhook.trigger_url
}
