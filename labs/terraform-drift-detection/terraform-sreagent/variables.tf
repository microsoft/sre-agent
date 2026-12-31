variable "agent_endpoint" {
  description = "SRE Agent data-plane HTTPS endpoint (for example https://my-agent.eastus2.azuresre.ai). Leave null to use agent_resource_id or environment variables."
  type        = string
  default     = null
}

variable "agent_mode" {
  description = "Execution mode for the HTTP trigger: review or autonomous."
  type        = string
  default     = "review"

  validation {
    condition     = contains(["review", "autonomous"], var.agent_mode)
    error_message = "agent_mode must be review or autonomous."
  }
}

variable "agent_resource_id" {
  description = "ARM resource ID of the SRE Agent (/subscriptions/.../providers/Microsoft.App/agents/<name>). Used for endpoint discovery when agent_endpoint is null."
  type        = string
  default     = null
}

variable "skill_name" {
  description = "Name of the drift analysis skill to create on the SRE Agent."
  type        = string
  default     = "terraform-drift-analysis"
}

variable "skill_tools" {
  description = "Tool names made available to the drift analysis skill."
  type        = set(string)
  default     = ["RunAzCliReadCommands"]
}

variable "trigger_name" {
  description = "Name of the inbound HTTP trigger webhook to create on the SRE Agent."
  type        = string
  default     = "terraform-drift-webhook"
}
