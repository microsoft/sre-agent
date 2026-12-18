terraform {
  # 1.7 adds for_each on import blocks, which adopt_existing uses.
  required_version = ">= 1.7.0"

  required_providers {
    sreagent = {
      source  = "microsoft/sreagent"
      version = "~> 0.1"
    }
  }
}

# The provider authenticates with the Azure CLI login by default. Set either
# agent_endpoint or agent_resource_id, or export SREAGENT_ENDPOINT /
# SREAGENT_AGENT_RESOURCE_ID instead.
provider "sreagent" {
  endpoint          = var.agent_endpoint
  agent_resource_id = var.agent_resource_id
}
