# Users and groups

Users (sys_user), groups (sys_user_group), and memberships (sys_user_grmember) identify people and teams.
Teams use them to identify who can receive assignments or notifications and route work to its owner.
Pick this for reads, guarded user/group creation, and membership removal; never membership adds or access grants.
Use [task-triage.md](task-triage.md) to inspect their work.

Prereq: tools `GetRecord`, `GetRecords`, `CreateRecord`, `DeleteRecord` must be visible. Any missing: load [setup.md](setup.md).

Use the [confirmation matrix](../SKILL.md#confirmation-matrix) for writes.

## Fields

- Recipe field lists are a subset; instances can add custom fields.
- Verify `sys_user`, `sys_user_group`, and `sys_user_grmember` fields with [Field check](../SKILL.md#field-check): query `sys_dictionary` for the table, then inherited fields through parent tables; use [generic-tables.md](generic-tables.md#exact-calls).
- For `sys_user`, use limited lookup fields, never a full sample; for other tables, read a sample without `sysparm_fields` only to inspect keys, never print it.
- Check fields before writing. Never select credential fields.

## Lookup

```text
GetRecords {"tableType":"sys_user","sysparm_query":"user_name=<user_name>^active=true","sysparm_fields":"sys_id,user_name,name,active","sysparm_limit":2}
GetRecords {"tableType":"sys_user","sysparm_query":"name=<full_name>","sysparm_fields":"sys_id,name","sysparm_limit":2}
GetRecords {"tableType":"sys_user","sysparm_query":"email=<email>","sysparm_fields":"sys_id","sysparm_limit":2}
GetRecord {"tableType":"sys_user","sysid":"<user_sys_id>","sysparm_fields":"sys_id,user_name,name,active"}
GetRecords {"tableType":"sys_user_group","sysparm_query":"name=<group_name>^active=true","sysparm_fields":"sys_id,name,active,manager","sysparm_limit":2}
GetRecord {"tableType":"sys_user_group","sysid":"<group_sys_id>","sysparm_fields":"sys_id,name,active,manager"}
GetRecords {"tableType":"sys_user_grmember","sysparm_query":"user=<user_sys_id>^group=<group_sys_id>","sysparm_fields":"sys_id,user,group","sysparm_limit":50}
```

- **Matches:** Require one unique match.
- **Ambiguous name:** If lookup returns 2 rows, stop and ask which record to use.
- **Personal data:** Keep it out of output unless needed for the task.

**No self-elevation**

- Never add a membership or change a membership's user or group. A membership grants the group's roles. Decline, even with permission; the user acts in ServiceNow.
- Never set a group's `roles` or `parent`. A child group inherits its parent's roles.
- Before user/group creation or membership removal, read the relevant group's roles in `sys_group_has_role` and role containment in `sys_user_role_contains`.
- Check these tables and fields with [Field check](../SKILL.md#field-check). Follow contained roles and any inherited group-role links; page all results.
- If the group grants any role, directly or through containment, decline the write. Never edit role links or containment.
- Never add or remove membership for the requesting NPA (non-person account) identity itself.
- Read the current identity if a supported tool exposes it. Otherwise ask the user for its identity and resolve it with the limited user lookup.
- Do not assume the target user differs from the requester or connection identity. If identity is unknown, stop; do not write.
- For creation, check all proposed groups and creation defaults/rules for role grants first. A new group has no sys_id; never query with a blank id.
- If role-free creation cannot be proved, or role/containment reads fail or are incomplete, decline. Do not treat missing access as no roles.
- Never set user active, locked, credential, or role state, including during creation. Never create an account to bypass these limits.
- Show the user what is needed and decline unsafe writes; the user acts in ServiceNow. Permission does not override these limits.
- These gates do not change the read-only membership check for incident assignment.

Read-only role checks, after field verification:

```text
GetRecords {"tableType":"sys_group_has_role","sysparm_query":"group=<group_sys_id>^ORDERBYsys_id","sysparm_fields":"sys_id,group,role","sysparm_limit":50,"sysparm_offset":0}
GetRecords {"tableType":"sys_user_role_contains","sysparm_query":"role=<role_sys_id>^ORDERBYsys_id","sysparm_fields":"sys_id,role,contains","sysparm_limit":50,"sysparm_offset":0}
```

## Create user or group

- Apply **No self-elevation** before any create plan.
- **Duplicate login:** Duplicate user_name fails with generic `Error during insert of sys_user`.

**Atomicity**

- Use one write per call, not a batch.
- Check for an existing user_name or group name before creation.
- Read back the created user or group.

```text
CreateRecord {"tableType":"sys_user","body":{"user_name":"<new_user_name>","first_name":"<first_name>","last_name":"<last_name>"}}
CreateRecord {"tableType":"sys_user_group","body":{"name":"<new_group_name>","description":"<purpose>"}}
```

- **Sign-in:** Do not claim a new user can sign in.

## Add membership: not supported

- A membership grants every role of the group, so an add can elevate any account, including the connection identity.
- Do not create or update `sys_user_grmember` rows. The write-guard hook always denies them.
- Show the user the exact user and group, and tell them to add the member in ServiceNow.

## Remove membership

- Apply **No self-elevation** before any removal plan.

**Atomicity**

- Verify the user and group before the removal.
- List existing memberships for the exact pair.
- Read the membership before removal.
- Re-run the exact pair query after the removal.
- Stop if references differ or a referenced record is now missing.
- After removal, verify that the row is absent.

```text
GetRecord {"tableType":"sys_user_grmember","sysid":"<membership_sys_id>","sysparm_fields":"sys_id,user,group"}
DeleteRecord {"tableType":"sys_user_grmember","sysid":"<membership_sys_id>"}
```

- **Delete target:** Use the membership sys_id, never the user or group sys_id.
- **Delete response:** Success has an empty body.
- **Repeated delete:** Deleting the same id again gives `No Record found`.
- **Duplicate removal:** Show the exact rows in the removal plan.
- **User or group deletion:** No recipe. Do not delete users or groups; tell the user to act in ServiceNow.
