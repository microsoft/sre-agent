variable "agent_endpoint" {
  description = "SRE Agent data-plane HTTPS endpoint. Leave null to discover the endpoint from agent_resource_id or environment variables."
  type        = string
  default     = null
}

variable "agent_resource_id" {
  description = "ARM resource ID of the SRE Agent (from ../terraform output -raw agent_id). Used for endpoint discovery when agent_endpoint is null."
  type        = string
  default     = null
}

variable "custom_instructions" {
  description = "Optional agent-wide custom instructions applied via sreagent_agent_settings. Leave null to skip managing agent settings."
  type        = string
  default     = null
}

variable "http_triggers" {
  description = "Map of inbound HTTP triggers keyed by trigger name."
  type = map(object({
    agent        = optional(string)
    agent_mode   = optional(string, "review")
    agent_prompt = optional(string)
    description  = optional(string)
    model_tier   = optional(string)
  }))
  default = {}
}

variable "knowledge_files" {
  description = "Map of knowledge-base Markdown/text files keyed by filename (including extension, for example runbook.md)."
  type = map(object({
    content     = string
    description = optional(string)
  }))
  default = {}
}

variable "response_plans" {
  description = "Map of incident response plans keyed by plan name."
  type = map(object({
    agent_mode        = optional(string, "review")
    display_name      = optional(string)
    enabled           = optional(bool, true)
    handling_agent    = string
    incident_platform = string
    priorities        = optional(set(string))
    title_contains    = optional(string)
  }))
  default = {}
}

variable "skills" {
  description = "Map of custom skills keyed by skill name."
  type = map(object({
    description   = string
    skill_content = string
    tools         = optional(set(string))
  }))
  default = {}
}

variable "subagents" {
  description = "Map of custom subagents keyed by subagent name."
  type = map(object({
    allowed_skills      = optional(set(string))
    handoff_description = string
    instructions        = string
    mcp_tools           = optional(set(string))
    tools               = optional(set(string))
  }))
  default = {}
}
