// Registers the ServiceNow MCP server on the SRE Agent as a streamable HTTP MCP connector.
// The agent authenticates with its user-assigned managed identity.

@description('Name of the existing SRE Agent.')
param agentName string

@description('Name of the connector in the SRE Agent.')
param connectorName string = 'ServiceNow-Extended'

@description('MCP endpoint URL of the Connector Namespace MCP server.')
param mcpEndpointUrl string

@description('Resource ID of the user-assigned managed identity that the agent uses to call the MCP server.')
param identityResourceId string

@description('MCP operation names to select for the default agent, for example "GetRecords".')
param operationNames array

@description('Name of the connector inside the MCP server configuration.')
param mcpConnectorName string = 'service-now'

// The agent names each tool <agent connector>_<MCP connector, "-" as "_">_<operation>.
// Without this list the portal shows "Default-agent tool selection is not specified" and the tools do not work.
var toolsVisibleToMetaAgent = map(operationNames, op => '${connectorName}_${replace(mcpConnectorName, '-', '_')}_${op}')
// The portal also sends the same names without the "<agent connector>_" prefix.
var selectedTools = map(operationNames, op => '${replace(mcpConnectorName, '-', '_')}_${op}')

#disable-next-line BCP081
resource agent 'Microsoft.App/agents@2026-07-01' existing = {
  name: agentName
}

#disable-next-line BCP081
resource mcpConnector 'Microsoft.App/agents/connectors@2026-07-01' = {
  parent: agent
  name: connectorName
  properties: {
    dataConnectorType: 'Mcp'
    dataSource: mcpEndpointUrl
    identity: identityResourceId
    extendedProperties: {
      type: 'http'
      endpoint: mcpEndpointUrl
      authType: 'AzureARM'
      armScope: 'https://apihub.azure.com/.default'
      toolsVisibleToMetaAgent: toolsVisibleToMetaAgent
      selectedTools: selectedTools
    }
  }
}

output connectorId string = mcpConnector.id
