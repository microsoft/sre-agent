resource "sreagent_agent_settings" "this" {
  count = var.custom_instructions != null ? 1 : 0

  custom_instructions = var.custom_instructions
}

resource "sreagent_knowledge_file" "this" {
  for_each = var.knowledge_files

  name        = each.key
  content     = each.value.content
  description = each.value.description
}

resource "sreagent_skill" "this" {
  for_each = var.skills

  name          = each.key
  description   = each.value.description
  skill_content = each.value.skill_content
  tools         = each.value.tools
}

resource "sreagent_subagent" "this" {
  for_each = var.subagents

  name                = each.key
  handoff_description = each.value.handoff_description
  instructions        = each.value.instructions
  tools               = each.value.tools
  mcp_tools           = each.value.mcp_tools
  allowed_skills      = each.value.allowed_skills

  depends_on = [sreagent_skill.this]
}

resource "sreagent_response_plan" "this" {
  for_each = var.response_plans

  name              = each.key
  display_name      = each.value.display_name
  incident_platform = each.value.incident_platform
  handling_agent    = each.value.handling_agent
  agent_mode        = each.value.agent_mode
  enabled           = each.value.enabled
  priorities        = each.value.priorities
  title_contains    = each.value.title_contains

  depends_on = [sreagent_subagent.this]
}

resource "sreagent_http_trigger" "this" {
  for_each = var.http_triggers

  name         = each.key
  description  = each.value.description
  agent        = each.value.agent
  agent_mode   = each.value.agent_mode
  agent_prompt = each.value.agent_prompt
  model_tier   = each.value.model_tier

  depends_on = [sreagent_subagent.this]
}
