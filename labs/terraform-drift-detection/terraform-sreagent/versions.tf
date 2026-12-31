terraform {
  required_version = ">= 1.7.0"

  required_providers {
    sreagent = {
      source  = "microsoft/sreagent"
      version = "~> 0.1"
    }
  }
}

# Authenticates with the Azure CLI login by default. Set either agent_endpoint
# or agent_resource_id, or export SREAGENT_ENDPOINT / SREAGENT_AGENT_RESOURCE_ID.
provider "sreagent" {
  endpoint          = var.agent_endpoint
  agent_resource_id = var.agent_resource_id
}
