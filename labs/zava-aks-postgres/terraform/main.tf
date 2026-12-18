# Data-plane configuration for the Zava lab, driven by the same
# sre-config/agent-config.json manifest that scripts/setup-sre-agent.ps1 uses.
# ARM connectors stay with the azd/Bicep deployment.

locals {
  config_root = "${path.module}/../sre-config"
  manifest    = jsondecode(file("${local.config_root}/agent-config.json"))

  shared_context = trimspace(replace(replace(
    file("${local.config_root}/skills/shared-context.md"), "\r", ""),
  "@@RG@@", var.resource_group_name))

  # Skills get the shared context, except the narrow zava-*-evidence skills.
  skill_content = {
    for skill in local.manifest.skills : skill.name => trimspace(replace(replace(replace(
      file("${local.config_root}/${skill.skillContentFile}"), "\r", ""),
      "@@RG@@", var.resource_group_name),
      "@@SHARED@@", can(regex("^zava-.*-evidence$", skill.name)) ? "" : local.shared_context,
    ))
  }

  tool_source = {
    for tool in local.manifest.tools : tool.name => trimspace(replace(replace(replace(replace(replace(replace(
      file("${local.config_root}/${tool.sourceFile}"), "\r", ""),
      "@@RG@@", var.resource_group_name),
      "@@DB_HOST@@", var.postgres_host),
      "@@DB_NAME@@", var.postgres_database),
      "@@SRE_AGENT_CLIENT_ID@@", var.sre_agent_client_id),
      "@@SRE_AGENT_PRINCIPAL_NAME@@", var.sre_agent_principal_name,
    ))
  }

  agents = {
    for agent in local.manifest.agents : agent.name => {
      properties = jsondecode(replace(
        file("${local.config_root}/${agent.propertiesFile}"),
      "@@RG@@", var.resource_group_name))
      pre_tool_use_script = trimspace(replace(replace(
        file("${local.config_root}/${agent.preToolUseScriptFile}"), "\r", ""),
      "@@RG@@", var.resource_group_name))
    }
  }

  custom_instructions = trimspace(replace(replace(
    file("${local.config_root}/custom-instructions.md"), "\r", ""),
  "@@RG@@", var.resource_group_name))

  knowledge_files = {
    for file_path in fileset("${local.config_root}/knowledge-base", "*.md") : file_path => replace(
      file("${local.config_root}/knowledge-base/${file_path}"),
    "@@RG@@", var.resource_group_name)
  }
}

# Same names as setup-sre-agent.ps1 uploads, so files it created can be imported.
resource "sreagent_knowledge_file" "this" {
  for_each = local.knowledge_files

  name    = each.key
  content = each.value
}

resource "sreagent_python_tool" "this" {
  for_each = { for tool in local.manifest.tools : tool.name => tool }

  name            = each.key
  description     = each.value.description
  function_code   = local.tool_source[each.key]
  timeout_seconds = each.value.properties.timeoutSeconds
  tool_mode       = each.value.properties.toolMode
  # The tools get their own PostgreSQL token from the agent's managed identity,
  # matching what setup-sre-agent.ps1 applies.
  dependencies = ["azure-identity", "pg8000"]

  parameters = {
    for parameter in each.value.properties.parameters : parameter.name => {
      type        = parameter.type
      description = parameter.description
      required    = parameter.required
    }
  }

  lifecycle {
    precondition {
      condition     = !strcontains(local.tool_source[each.key], "@@")
      error_message = "${each.value.sourceFile} still contains an unresolved @@ placeholder."
    }
  }
}

resource "sreagent_skill" "this" {
  for_each = { for skill in local.manifest.skills : skill.name => skill }

  name          = each.key
  description   = each.value.description
  tools         = length(each.value.tools) > 0 ? each.value.tools : null
  skill_content = local.skill_content[each.key]

  # Skill tool lists reference the custom Python tools by name.
  depends_on = [sreagent_python_tool.this]

  lifecycle {
    precondition {
      condition     = !strcontains(local.skill_content[each.key], "@@")
      error_message = "${each.value.skillContentFile} still contains an unresolved @@ placeholder."
    }
  }
}

resource "sreagent_subagent" "this" {
  for_each = local.agents

  name                      = each.key
  instructions              = each.value.properties.instructions
  handoff_description       = each.value.properties.handoffDescription
  tools                     = each.value.properties.tools
  mcp_tools                 = length(each.value.properties.mcpTools) > 0 ? each.value.properties.mcpTools : null
  common_tools              = length(each.value.properties.commonTools) > 0 ? each.value.properties.commonTools : null
  allow_parallel_tool_calls = each.value.properties.allowParallelToolCalls

  # Reference skills by resource so Terraform creates them first.
  allowed_skills = [
    for skill in each.value.properties.allowedSkills :
    contains(keys(sreagent_skill.this), skill) ? sreagent_skill.this[skill].name : skill
  ]

  hooks = {
    pre_tool_use = [
      {
        type    = "command"
        matcher = "(?s:.*)"
        timeout = 30
        # Lowercase matches what setup-sre-agent.ps1 writes, so adoption shows no diff.
        fail_mode = "block"
        script    = each.value.pre_tool_use_script
      },
    ]
  }
}

resource "sreagent_response_plan" "this" {
  for_each = { for plan in local.manifest.incidentFilters : plan.name => plan.properties }

  name                       = each.key
  incident_platform          = each.value.incidentPlatform
  handling_agent             = each.value.handlingAgent
  agent_mode                 = each.value.agentMode
  enabled                    = each.value.isEnabled
  priorities                 = each.value.priorities
  title_contains             = each.value.titleContains != "" ? each.value.titleContains : null
  title_not_contains         = length(each.value.titleNotContains) > 0 ? each.value.titleNotContains : null
  merge_enabled              = each.value.mergeEnabled
  merge_window_hours         = each.value.mergeWindowHours
  max_investigation_attempts = each.value.maxAutomatedInvestigationAttempts
}

# Singleton settings. Destroy removes it from state and leaves the live
# instructions in place.
resource "sreagent_agent_settings" "default" {
  custom_instructions = local.custom_instructions
}

# The provider does not manage MCP tool enablement yet, so a local PowerShell
# step turns on the Microsoft Learn tools that the skills use (the same as
# Step 5 of setup-sre-agent.ps1). Destroy leaves the tools enabled.
data "sreagent_client_config" "current" {}

resource "terraform_data" "learn_tools" {
  count = var.enable_learn_tools ? 1 : 0

  triggers_replace = [data.sreagent_client_config.current.endpoint]

  provisioner "local-exec" {
    interpreter = ["pwsh", "-NoProfile", "-NonInteractive", "-File"]
    command     = "${path.module}/scripts/enable-learn-tools.ps1"

    environment = {
      SREAGENT_ENDPOINT    = data.sreagent_client_config.current.endpoint
      SREAGENT_TOKEN_SCOPE = data.sreagent_client_config.current.token_scope
    }
  }

  depends_on = [sreagent_skill.this]
}
