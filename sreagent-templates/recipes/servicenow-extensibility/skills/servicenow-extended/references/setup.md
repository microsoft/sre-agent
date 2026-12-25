# Setup: install the connector as an MCP server

Load this file when a reference's tools are not visible to the LLM.
Do not run any ServiceNow call until the tools are visible.
If you do not have access, request the user to configure the connector manually and retry.
If in-built tools achieve the same functionality, prefer them over MCP tools.

## Before you use this (governance)

- The connector exposes generic create, read, update and delete tools on any ServiceNow table.
- The skill reduces risk. An LLM that follows it is not deterministic and is NOT a security control.
- Before use, the admin MUST configure granular ServiceNow ACLs and roles for the integration account.
  Use a dedicated service account with least privilege.
  Deny writes to approvals, roles, ACLs, credentials and user state.
  Deny writes to tables that are not needed.
  Review the account's audit trail.
- The LLM must not attempt to change these controls or bypass ACL errors.
  Report missing ACLs and access errors.
- Require an explicit confirmation from the user that governance recommendations were followed and least privilege access controls are exercised.

## Check

1. List the visible MCP tools. Tool names carry a server prefix (`<connectorName>__<server>__<Toolname>`).
2. Match each name in the reference's `Prereq` line.
3. All visible: return to the reference. Any missing: continue below.

## Install

Platform: Azure SRE Agent with a Connector Namespace resource.

| Step | Action |
|---|---|
| 1. Connector resource | Create a Connector resource in a Connector Namespace (https://connectors.azure.com). |
| 2. ServiceNow MCP | In the connector resource, create a ServiceNow MCP. Set the connection as shown in [Connection settings](#connection-settings). |
| 3. Tools | Select all tools except one: you MUST NOT select **Upload a multipart file attachment** (`UploadAttachment`). If it is selected, every agent call fails. This tool is not supported at the moment. Keep **Upload a binary file as an attachment** (`UploadAttachmentFile`) selected. |
| 4. Access | Grant the SRE Agent managed identity (user-assigned) access to the MCP. Search for the identity by name. |
| 5. MCP server | In SRE Agent, open add connectors. Add a new streamable HTTP MCP server, name it `ServiceNow-Extended`. |
| 6. Auth | Select the identity from step 4. Set the OAuth scope to `https://apihub.azure.com/.default`. |
| 7. Tools | Add all tools. You MUST NOT add **Upload a multipart file attachment** (`UploadAttachment`). If it is visible, clear it. |
| 8. Finish | Complete the setup. |
| 9. Hook and ACLs | Before use, create the hook and configure it so that it fits your requirements ([hooks-guide.md](hooks-guide.md)). The ServiceNow admin must set the correct ACLs for the ServiceNow account that the connection uses (see governance above). |

`UploadAttachment` is not visible by design. Do not report it as missing.

### Connection settings

#### OAuth2

Instance name: the name only, not the URL. Example: `contoso-sno`.

If the sign-in popup shows `Invalid redirect_uri`:

1. Copy the full URL from the error popup. Find the `redirect_uri` parameter.
2. Decode it: replace `%3a` with `:` and `%2f` with `/`.
   The value has the form `https://logic-apis-<region>.consent.azure-apim.net/redirect`.
   Example for Australia East: `https://logic-apis-australiaeast.consent.azure-apim.net/redirect`.
3. In the ServiceNow instance, open the OAuth application registry entry for this connection. Set **Redirect URL** to the decoded value. See [Known issues and limitations](https://learn.microsoft.com/en-us/connectors/service-now/#known-issues-and-limitations).
4. Create the connection again.

#### Microsoft Entra ID user login

Needs more configuration. Follow [Steps to create Microsoft Entra ID OAuth User login](https://learn.microsoft.com/en-us/connectors/service-now/#steps-to-create-microsoft-entra-id-oauth-user-login).

## Verify

1. List the tools again. Every `Prereq` tool must be visible.
2. Run one read: `GetRecords {"tableType":"incident","sysparm_limit":1}`.
3. Still missing: report the missing tool names. Do not fall back to another API.
4. Never print or store secrets (keys, tokens, passwords) while you set up.
