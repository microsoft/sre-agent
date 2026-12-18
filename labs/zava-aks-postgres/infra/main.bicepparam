using './main.bicep'

var azdEnvironmentName = readEnvironmentVariable('AZURE_ENV_NAME', 'zava-aks-postgres')

param location = readEnvironmentVariable('AZURE_LOCATION', 'swedencentral')
param resourceGroupName = readEnvironmentVariable('ZAVA_RG_NAME', 'rg-${azdEnvironmentName}')
param resourceTags = json(readEnvironmentVariable('ZAVA_RESOURCE_TAGS', '{}'))

// AZD sets AZURE_ENV_NAME automatically (e.g. 'zava-oneshot-1514'). Read it
// here so the per-env SRE Agent suffix is derivable at deployment-plan time.
// When deploying without azd (raw `az deployment sub create`), this falls back
// to '' and the agent name keeps its legacy `sre-agent-${uniqueSuffix}` shape.
param environmentName = azdEnvironmentName
