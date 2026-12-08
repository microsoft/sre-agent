// Connector Namespace with a ServiceNow OAuth2 connection and a ServiceNow MCP server.
// Pattern from microsoft/sql-server-samples samples/applications/azure-sql-mcp (connectorNamespace.bicep).

@description('Name of the Connector Namespace.')
param namespaceName string

@description('Azure region of the Connector Namespace. Must be a Connector Namespace preview region.')
param location string

@description('ServiceNow instance name only, for example "contoso" for https://contoso.service-now.com.')
param serviceNowInstanceName string

@description('Client ID of the OAuth application in ServiceNow.')
param oauthClientId string

@secure()
@description('Client secret of the OAuth application in ServiceNow.')
param oauthClientSecret string

@description('MCP tools. Generated from the connector swagger by tools/New-McpOperations.ps1. UploadAttachment is not included.')
param operations array

@description('Object IDs that may call the MCP server. Include the SRE Agent user-assigned managed identity.')
param mcpCallerObjectIds array

@description('Allow API key access to the MCP server. Default: false (Microsoft Entra ID only).')
param enableApiKeyAuth bool = false

param tags object = {}

var apiVersion = '2026-05-01-preview'
var connectionName = 'servicenow'
var mcpServerName = 'servicenow-mcp'
var tenantId = tenant().tenantId

#disable-next-line BCP081
resource namespace 'Microsoft.Web/connectorGateways@2026-05-01-preview' = {
  name: namespaceName
  location: location
  tags: tags
  identity: {
    type: 'SystemAssigned'
  }
  properties: {}
}

#disable-next-line BCP081
resource connection 'Microsoft.Web/connectorGateways/connections@2026-05-01-preview' = {
  parent: namespace
  name: connectionName
  location: location
  properties: {
    connectorName: 'service-now'
    parameterValueSet: {
      name: 'oauth2ServiceNow'
      values: {
        'token:InstanceName': { value: serviceNowInstanceName }
        'token:ClientId': { value: oauthClientId }
        'token:ClientSecret': { value: oauthClientSecret }
      }
    }
  }
}

// The namespace identity uses the connection on behalf of MCP callers.
#disable-next-line BCP081
resource connectionAcl 'Microsoft.Web/connectorGateways/connections/accessPolicies@2026-05-01-preview' = {
  parent: connection
  name: 'namespace-acl'
  location: location
  properties: {
    principal: {
      type: 'ActiveDirectory'
      identity: {
        objectId: namespace.identity.principalId
        tenantId: tenantId
      }
    }
  }
}

#disable-next-line BCP081
resource mcpServer 'Microsoft.Web/connectorGateways/mcpServerConfigs@2026-05-01-preview' = {
  parent: namespace
  name: mcpServerName
  properties: {
    description: 'ServiceNow tools for Azure SRE Agent.'
    state: 'Enabled'
    disableApiKeyAuth: !enableApiKeyAuth
    connectors: [
      {
        name: 'service-now'
        displayName: 'ServiceNow'
        connectionName: connection.name
        operations: operations
      }
    ]
  }
}

// The policy name must equal the caller object ID. The API accepts "User" or "Group" only;
// a managed identity is accepted as "User".
#disable-next-line BCP081
resource mcpAccess 'Microsoft.Web/connectorGateways/mcpServerConfigs/accessPolicies@2026-05-01-preview' = [for objectId in mcpCallerObjectIds: {
  parent: mcpServer
  name: objectId
  location: location
  properties: {
    principal: {
      type: 'ActiveDirectory'
      identity: {
        objectId: objectId
        tenantId: tenantId
      }
    }
    principalType: 'User'
  }
}]

output namespaceId string = namespace.id
output connectionId string = connection.id
output mcpEndpointUrl string = mcpServer.properties.mcpEndpointUrl
output apiVersion string = apiVersion
