output "http_trigger_urls" {
  description = "Map of HTTP trigger names to their generated HTTPS webhook URLs."
  value       = { for k, v in sreagent_http_trigger.this : k => v.trigger_url }
}

output "response_plan_names" {
  description = "Names of managed incident response plans."
  value       = sort(keys(sreagent_response_plan.this))
}

output "skill_names" {
  description = "Names of managed custom skills."
  value       = sort(keys(sreagent_skill.this))
}

output "subagent_names" {
  description = "Names of managed custom subagents."
  value       = sort(keys(sreagent_subagent.this))
}
