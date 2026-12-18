output "python_tools" {
  description = "Custom Python tool names."
  value       = sort([for tool in sreagent_python_tool.this : tool.name])
}

output "skills" {
  description = "Skill names."
  value       = sort([for skill in sreagent_skill.this : skill.name])
}

output "subagents" {
  description = "Subagent names."
  value       = sort([for agent in sreagent_subagent.this : agent.name])
}

output "knowledge_files" {
  description = "Knowledge file names."
  value       = sort([for file in sreagent_knowledge_file.this : file.name])
}

output "response_plans" {
  description = "Response plan names."
  value       = sort([for plan in sreagent_response_plan.this : plan.name])
}
