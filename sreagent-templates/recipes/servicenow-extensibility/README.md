# ServiceNow extensibility for Azure SRE Agent

Connect ServiceNow to an **existing** Azure SRE Agent. This self-contained add-on recipe includes infrastructure, 25 MCP tools, a skill with 18 reference files, and a generic record-write guard.

Unlike the new-agent recipes, this recipe uses its own `Deploy.ps1`. Do **not** use `new-agent.sh`, `add-recipe.sh`, or the shared `deploy.sh` with it. It does not create an agent, configure incident ingestion, or change the agent's model, mode, or response plans.

## What You Get

| Component | Purpose |
|---|---|
| Connector Namespace | Hosts a ServiceNow OAuth2 connection and `servicenow-mcp` server. |
| Managed identity access | Grants the existing agent identity access. MCP API key authentication is off by default. |
| `ServiceNow-Extended` agent connector | Uses streamable HTTP and the agent's user-assigned managed identity. Selects all 25 tools for the default agent. |
| `servicenow-extended` skill | Covers incidents, problems, changes, requests, RITMs, catalog, CMDB, knowledge, attachments, task triage, and platform diagnostics. |
| `servicenow-write-guard` hook | Blocks `CreateRecord`, `UpdateRecord`, and `DeleteRecord` until a capability gate is opened. Installed before the connector is registered. |

`UploadAttachment` (multipart) is excluded because its file input is not supported by SRE Agent model calls. `UploadAttachmentFile` (binary) remains available.

**This is not a read-only integration.** Specialized tools such as `OrderItem`, `UploadAttachmentFile`, `DeleteAttachment`, `UpsertConfigurationItems`, and `LinkConfigurationItems` are not blocked by this hook. The skill is guidance, not an authorization control. Use a dedicated ServiceNow account with least-privilege roles and ACLs. Deny writes to approvals, roles, credentials, user state, and all tables the integration does not need.

## Quick Start

1. Install PowerShell 7+, Azure CLI 2.60+, and Bicep (`az bicep install`). Run `az login`.
2. Create an SRE Agent with a user-assigned managed identity in [SRE Agent](https://sre.azure.com), or use the [agent templates](../../).
3. Give the deployer Contributor on the subscription (the template creates a resource group), and SRE Agent Administrator on the existing agent. If `Microsoft.Web` is not registered, have a subscription administrator register it.
4. In ServiceNow, open **System OAuth > Application Registry > New > Create an OAuth API endpoint for external clients**. Keep the client ID and secret. Set the redirect URL for the Connector Namespace region:

   | Location | Redirect URL |
   |---|---|
   | `westcentralus` (default) | `https://logic-apis-westcentralus.consent.azure-apim.net/redirect` |
   | `centralus` | `https://logic-apis-centralus.consent.azure-apim.net/redirect` |
   | `northeurope` | `https://logic-apis-northeurope.consent.azure-apim.net/redirect` |
   | `eastasia` | `https://logic-apis-eastasia.consent.azure-apim.net/redirect` |

5. From this recipe directory, run:

   ```powershell
   $secret = Read-Host -AsSecureString 'ServiceNow client secret'
   .\Deploy.ps1 -ServiceNowInstanceName contoso `
       -OAuthClientId '<client-id>' -OAuthClientSecret $secret `
       -AgentName '<existing-agent>' -AgentResourceGroupName '<agent-rg>' `
       -SubscriptionId '<subscription-id>' -RunSmokeTest
   ```

6. Sign in to ServiceNow with the dedicated integration account and select **Allow**. The script waits for `Connected`. Use `-NoBrowser` to open the displayed link on another device.
7. Ask the agent: **Show me my open incidents, highest priority first.** On a non-production instance, also request a generic record write and confirm that the hook denies it.

The Connector Namespace uses preview APIs and the regions above. The agent can be in another region, but must be in the same subscription. Regional availability and ServiceNow roles or plugins can limit individual capabilities.

## Parameters

Run `.\Deploy.ps1 -Help` for full help.

| Parameter | Default / requirement |
|---|---|
| `ServiceNowInstanceName` | Required name only, such as `contoso`, not a URL. |
| `OAuthClientId` | Required ServiceNow OAuth application client ID. |
| `OAuthClientSecret` | SecureString, or `SERVICENOW_OAUTH_CLIENT_SECRET` environment variable. Do not put secrets in command history or files in this repository. |
| `AgentName`, `AgentResourceGroupName` | Existing agent. Use both, or use `AgentResourceId` instead. |
| `AgentResourceId` | Full existing agent ARM ID. Cannot be combined with the two names above. |
| `SubscriptionId` | Current Azure CLI subscription. |
| `ResourceGroupName` | `rg-servicenow-mcp`. Use a dedicated group; the template manages it. |
| `Location` | `westcentralus`. Sets the Connector Namespace region and OAuth redirect URL. |
| `AgentConnectorName` | `ServiceNow-Extended`. Starts with a letter; letters, digits, and hyphens only. |
| `ConsentTimeoutMinutes` | `10`, range 1-60. |
| `NoBrowser` | Off. Prints the sign-in link without opening a browser. |
| `EnableApiKeyAuth` | Off. A key holder can act as the connected ServiceNow account. The agent does not need keys. |
| `RunSmokeTest` | Off. Grants the signed-in Azure user MCP access, lists the tools, and reads the connected **ServiceNow** user record. This access persists until removed. |

## Structure and packaging

```text
servicenow-extensibility\
  README.md
  Deploy.ps1
  expected-config.json
  infra\
    main.bicep
    servicenow-operations.json
    modules\
  skills\
    servicenow-extended\
      SKILL.md
      references\
  hooks\
    servicenow_write_guard.py
  tools\
    New-SkillPackage.ps1
    New-McpOperations.ps1
  tests\
    Test-Recipe.ps1
    test_write_guard.py
```

The source files are the single source of truth. Deployment reads them directly; no download, blog appendix, sibling recipe, or prebuilt ZIP is needed. To build the skill ZIP for manual portal import:

```powershell
.\tools\New-SkillPackage.ps1
# Output: .\dist\servicenow-extended.zip (gitignored)
```

This ZIP contains the skill and references only. It does not deploy infrastructure or install the hook. For manual connector setup, use [setup.md](skills/servicenow-extended/references/setup.md). Paste the local [hook source](hooks/servicenow_write_guard.py) using the [hook settings](skills/servicenow-extended/references/hooks-guide.md).

`infra\servicenow-operations.json` is checked in, so deployment needs no Swagger download. Maintainers can regenerate it with `.\tools\New-McpOperations.ps1 -SwaggerPath '<local-apiDefinition.swagger.json>'`. Review schema changes and repeat the local and live checks before using a new connector definition.

## Customize and run again

Edit [the hook](hooks/servicenow_write_guard.py) in source, then deploy. Open only required `GATES`; keep `KEY_DENY`, `VALUES`, and `ALWAYS_DENY` protections. Test on a non-production instance first.

Running again updates same-named resources, uploads the skill and hook from source, reselects all 25 tools, and reuses a connected OAuth session. **Portal-only hook changes are overwritten.** The hook has a fixed name and applies to generic writes across ServiceNow connectors on the agent. A different `AgentConnectorName` avoids a connector name conflict, but does not create a separate skill or hook.

If consent fails, check the exact redirect URL and integration account access, then rerun. If an API call fails, the script stops; resources and agent items already created remain. Correct the error and rerun. Do not use the integration until the full run succeeds.

## Verify and remove

Run the local checks without Azure or ServiceNow credentials:

```powershell
pwsh -NoProfile -File .\tests\Test-Recipe.ps1
python .\tests\test_write_guard.py
az bicep build --file .\infra\main.bicep --stdout > $null
```

The first check mocks deployment APIs and builds the skill ZIP in a temporary directory. It does not deploy. `-RunSmokeTest` is the optional live check. The repository's `verify-agent.sh --expected <this-directory>` can also check the expected agent items (default connector name); it does not verify OAuth, MCP access policies, or hook decisions. Existing agent resources are allowed.

Remove any extra smoke-test caller in **Connector Namespace > MCP server > Access**. To remove the integration, delete only the dedicated Connector Namespace resource group after reviewing its contents:

```powershell
az group delete --name '<dedicated-connector-resource-group>'
```

Then remove the agent connector, `servicenow-extended` skill, and `servicenow-write-guard` hook in SRE Agent. Keep the hook if another ServiceNow connector still needs it. Revoke the ServiceNow OAuth grant if it is no longer needed. Azure resources incur charges; deleting the connector group does not delete the existing agent.
