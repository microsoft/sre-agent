# Hooks guide: servicenow-write-guard

Load this file when you need to present instructions to the user to set up or change the ServiceNow write guard. The setup step in [setup.md](setup.md) links here.

The hook blocks ServiceNow generic writes (`CreateRecord`, `UpdateRecord`, `DeleteRecord`) unless a gate is open. It is a safety layer, not a security control. Pair it with a least-privilege ServiceNow account and ACLs.

## Hook settings

| Setting | Value |
|---|---|
| Hook name | `servicenow-write-guard` |
| Description | Blocks ServiceNow generic writes (CreateRecord, UpdateRecord, DeleteRecord) unless a gate is open. |
| Activation mode | Always |
| Hook type | Command (PreToolUse) |
| Tool matcher | `.*_service_now_(CreateRecord\|UpdateRecord\|DeleteRecord).*` |
| Fallback mode | Block |

The recipe's `Deploy.ps1` installs the hook from `hooks/servicenow_write_guard.py` before registering the connector. For manual setup, create the hook in Azure SRE Agent under **Build + configure > Hooks** and paste that local file. The skill ZIP alone does not install a hook. Obtain the hook source from the recipe administrator if you have only the skill ZIP.

The hook does not cover specialized write tools such as `OrderItem`, `UploadAttachmentFile`, `DeleteAttachment`, `UpsertConfigurationItems`, or `LinkConfigurationItems`. Restrict those operations through ServiceNow roles and ACLs.

## How the hook decides

1. It reads the tool name and maps `CreateRecord`, `UpdateRecord`, or `DeleteRecord` to an operation.
2. It reads `tableType` from the tool input and maps the table to a capability (for example `incident` or `cmdb_*`).
3. It denies the call if the capability gate for that operation is not `True`. Tables that no capability owns are always denied.
4. For `delete`, it denies the call unless the table is in `DELETE_TABLES`.
5. It checks the `body` fields against `KEY_DENY` and `VALUES`. It denies the call if a field or value is not allowed.
6. Any hook error results in a deny.

The hook sees only the tool input. It cannot read the current record. Rules such as "edit only open incidents" must be set in ServiceNow.

## Gates

`GATES` controls each capability. Set a value to `True` only for the writes you need. Everything defaults to `False`.

| Gate key | Tables it may write (`OWNERS`) |
|---|---|
| `incident` | `incident` |
| `change` | `change_request`, `change_task` |
| `request` | `sc_request` |
| `ritm` | `sc_req_item`, `sc_task` |
| `agile` | `rm_epic`, `rm_story`, `rm_scrum_task`, `m2m_story_dependencies` |
| `catalog-admin` | `sc_cat_item`, `sc_category`, `item_option_new` |
| `knowledge` | `kb_knowledge`, `kb_knowledge_base`, `kb_category` |
| `user-group` | `sys_user`, `sys_user_group`, `sys_user_grmember` |
| `cmdb` | Any table that starts with `cmdb_` |

Example: `"incident": {"create": False, "update": True, "delete": False}` allows updates to `incident` only.

## Fixed rules

Do not remove or weaken these rules. No gate opens them.

- **No membership writes.** `sys_user_grmember` create and update are always denied. A group membership can grant roles, so the agent must not add users to groups.
- **No `cmdb_rel_ci` create.** Use `LinkConfigurationItems` instead.
- **Protected fields.** `KEY_DENY` blocks fields the agent must never set, such as `comments` and `work_notes` on incidents, `approval` on change requests, and `roles`, `parent`, `active`, `locked_out`, and password fields on users and groups.

## Customizing

| Change | Where |
|---|---|
| Allow a write | `GATES`, for the capability and operation |
| Allow a delete | Add the table to `DELETE_TABLES`, and only if the skill has a delete recipe for it |
| Restrict a field value | `VALUES`. Example: `("incident", "state"): {"2", "3"}` |
| Block a field | `KEY_DENY` |

Before you open a gate:

1. Confirm the ServiceNow account has only the roles for that write.
2. Confirm the ServiceNow ACLs match your policy.
3. Test the change on a non-production instance.

Keep changes in the recipe's hook source. Deploying again overwrites portal-only hook changes.

## Testing

Ask the agent to make a read first: "Show me my open incidents, highest priority first." Then test one blocked write. The agent should report that the hook denied it. If the hook denies a write you expected to allow, check the gate, the table name in `OWNERS`, and any `KEY_DENY` or `VALUES` rules.
