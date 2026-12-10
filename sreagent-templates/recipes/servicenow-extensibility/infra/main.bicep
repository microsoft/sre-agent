// ServiceNow for Azure SRE Agent: one-run deployment.
// Uses an existing SRE Agent, deploys a Connector Namespace with a ServiceNow OAuth2 connection
// and MCP server, grants the agent identity access, and registers the MCP server on the agent.
// Deploy.ps1 installs the skill and write guard before this template, then completes OAuth sign-in.
targetScope = 'subscription'

// ---------- Connector Namespace ----------

@description('Resource group for the Connector Namespace. Created if missing.')
param namespaceResourceGroupName string

@description('Region of the Connector Namespace (preview regions only).')
@allowed([
  'westcentralus'
  'centralus'
  'northeurope'
  'eastasia'
])
param location string = 'westcentralus'

@description('Name of the Connector Namespace.')
param namespaceName string = 'cn-servicenow-${uniqueString(subscription().id, namespaceResourceGroupName)}'

// ---------- ServiceNow ----------

@description('ServiceNow instance name only, for example "contoso" for https://contoso.service-now.com.')
param serviceNowInstanceName string

@description('Client ID of the OAuth application in ServiceNow.')
param oauthClientId string

@secure()
@description('Client secret of the OAuth application in ServiceNow.')
param oauthClientSecret string

// ---------- SRE Agent ----------

@description('Name of the existing SRE Agent.')
param agentName string

@description('Resource group of the existing SRE Agent.')
param agentResourceGroupName string

@description('Resource ID of the agent user-assigned managed identity that calls the MCP server.')
param agentIdentityResourceId string

@description('Principal (object) ID of the same managed identity.')
param agentIdentityPrincipalId string
@description('Name of the MCP connector in the SRE Agent.')
param agentConnectorName string = 'ServiceNow-Extended'

@description('More object IDs (users or groups) that may call the MCP server, for example for testing.')
param extraMcpCallerObjectIds array = []

@description('Allow API key access to the MCP server. Default: false. The agent uses its managed identity and does not need a key.')
param enableApiKeyAuth bool = false

param tags object = {
  solution: 'servicenow-sre-agent'
}

var operations = loadJsonContent('servicenow-operations.json')

resource namespaceRg 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: namespaceResourceGroupName
  location: location
  tags: tags
}

// Steps 1 and 2: Connector Namespace, connection, MCP server, and access for the agent identity.
module connectorNamespace 'modules/connectorNamespace.bicep' = {
  name: 'connector-namespace'
  scope: namespaceRg
  params: {
    namespaceName: namespaceName
    location: location
    serviceNowInstanceName: serviceNowInstanceName
    oauthClientId: oauthClientId
    oauthClientSecret: oauthClientSecret
    operations: operations
    mcpCallerObjectIds: union([agentIdentityPrincipalId], extraMcpCallerObjectIds)
    enableApiKeyAuth: enableApiKeyAuth
    tags: tags
  }
}

// Step 3: register the MCP server on the agent with managed identity authentication.
module agentConnector 'modules/agentMcpConnector.bicep' = {
  name: 'sre-agent-mcp-connector'
  scope: resourceGroup(agentResourceGroupName)
  params: {
    agentName: agentName
    connectorName: agentConnectorName
    mcpEndpointUrl: connectorNamespace.outputs.mcpEndpointUrl
    identityResourceId: agentIdentityResourceId
    operationNames: map(operations, op => op.name)
  }
}

output namespaceId string = connectorNamespace.outputs.namespaceId
output connectionId string = connectorNamespace.outputs.connectionId
output mcpEndpointUrl string = connectorNamespace.outputs.mcpEndpointUrl
output agentIdentityResourceId string = agentIdentityResourceId
output agentIdentityPrincipalId string = agentIdentityPrincipalId
output toolCount int = length(operations)
