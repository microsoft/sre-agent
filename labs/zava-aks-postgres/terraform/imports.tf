# Adopt objects that scripts/setup-sre-agent.ps1 already created. azd up runs
# that script, so after azd up every object exists and a plain create fails.
# Set adopt_existing = false only for an agent the script never configured.

import {
  for_each = var.adopt_existing ? toset([for tool in local.manifest.tools : tool.name]) : toset([])
  to       = sreagent_python_tool.this[each.value]
  id       = each.value
}

import {
  for_each = var.adopt_existing ? toset([for skill in local.manifest.skills : skill.name]) : toset([])
  to       = sreagent_skill.this[each.value]
  id       = each.value
}

import {
  for_each = var.adopt_existing ? toset(keys(local.agents)) : toset([])
  to       = sreagent_subagent.this[each.value]
  id       = each.value
}

import {
  for_each = var.adopt_existing ? toset([for plan in local.manifest.incidentFilters : plan.name]) : toset([])
  to       = sreagent_response_plan.this[each.value]
  id       = each.value
}

import {
  for_each = var.adopt_existing ? toset(keys(local.knowledge_files)) : toset([])
  to       = sreagent_knowledge_file.this[each.value]
  id       = each.value
}

import {
  for_each = var.adopt_existing ? toset(["default"]) : toset([])
  to       = sreagent_agent_settings.default
  id       = each.value
}
