variable "agent_endpoint" {
  description = "SRE Agent data-plane endpoint (azd output SRE_AGENT_ENDPOINT). Takes precedence over agent_resource_id."
  type        = string
  default     = null
}

variable "agent_resource_id" {
  description = "SRE Agent ARM resource ID, used to discover the endpoint when agent_endpoint is not set."
  type        = string
  default     = null
}

variable "adopt_existing" {
  description = "Import the objects that scripts/setup-sre-agent.ps1 already created (azd up runs it). Set to false only for an agent the script never configured."
  type        = bool
  default     = true
}

variable "enable_learn_tools" {
  description = "Run scripts/enable-learn-tools.ps1 after apply to turn on the Microsoft Learn MCP tools globally. Requires pwsh 7.4+ and the Azure CLI."
  type        = bool
  default     = true
}

variable "resource_group_name" {
  description = "Lab resource group (azd output RESOURCE_GROUP). Replaces @@RG@@ in skills, agents, and tools."
  type        = string

  validation {
    condition     = trimspace(var.resource_group_name) != "" && !strcontains(var.resource_group_name, "@@")
    error_message = "resource_group_name must be a non-empty resource group name."
  }
}

variable "postgres_host" {
  description = "PostgreSQL Flexible Server FQDN (azd output DB_HOST)."
  type        = string

  validation {
    condition     = trimspace(var.postgres_host) != "" && !strcontains(var.postgres_host, "@@")
    error_message = "postgres_host must be a non-empty FQDN."
  }
}

variable "postgres_database" {
  description = "PostgreSQL database name (azd output DB_NAME)."
  type        = string
  default     = "zava_store"

  validation {
    condition     = trimspace(var.postgres_database) != "" && !strcontains(var.postgres_database, "@@")
    error_message = "postgres_database must be a non-empty database name."
  }
}

variable "sre_agent_client_id" {
  description = "Client ID of the SRE Agent user-assigned managed identity (azd output SRE_AGENT_CLIENT_ID)."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-fA-F-]{36}$", var.sre_agent_client_id))
    error_message = "sre_agent_client_id must be a GUID."
  }
}

variable "sre_agent_principal_name" {
  description = "Name of the SRE Agent managed identity, used as the PostgreSQL Entra login (azd output SRE_AGENT_IDENTITY_NAME)."
  type        = string

  validation {
    condition     = trimspace(var.sre_agent_principal_name) != "" && !strcontains(var.sre_agent_principal_name, "@@")
    error_message = "sre_agent_principal_name must be a non-empty identity name."
  }
}
