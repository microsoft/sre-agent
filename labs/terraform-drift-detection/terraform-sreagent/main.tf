locals {
  raw_skill_markdown = file("${path.module}/../skills/terraform-drift-analysis.md")
  # Strip optional YAML frontmatter so SKILL.md contains the instruction body.
  skill_body = trimspace(replace(local.raw_skill_markdown, "/\\A---\\r?\\n[\\s\\S]*?\\r?\\n---\\r?\\n/", ""))
}

resource "sreagent_skill" "terraform_drift_analysis" {
  name          = var.skill_name
  description   = "Analyze Terraform plan output to detect infrastructure drift, classify severity, and recommend remediation actions."
  skill_content = local.skill_body
  tools         = var.skill_tools
}

resource "sreagent_http_trigger" "terraform_drift_webhook" {
  name        = var.trigger_name
  description = "Receives Terraform Cloud run notifications forwarded by the Logic App auth bridge."
  agent_mode  = var.agent_mode

  agent_prompt = <<-EOT
    A Terraform Cloud drift notification arrived from the Logic App bridge.
    Use the ${sreagent_skill.terraform_drift_analysis.name} skill to investigate the payload fields
    (workspace_name, organization, run_id, run_url, run_message, run_status):
    1. Inspect the affected Azure resources and identify drifted settings.
    2. Correlate recent Activity Log entries and Application Insights telemetry to explain why the change occurred.
    3. Classify each drift item as Benign, Risky, or Critical and recommend safe remediation steps.
  EOT

  depends_on = [sreagent_skill.terraform_drift_analysis]
}
