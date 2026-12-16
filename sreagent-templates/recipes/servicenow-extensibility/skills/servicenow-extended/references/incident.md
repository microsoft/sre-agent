# Incident

Incidents track service disruptions, callers, assignments, notes, and resolution.
Teams use them to restore service fast and record who did what and when.
Pick this for an active disruption; use [problem.md](problem.md) to investigate recurring causes and [cmdb.md](cmdb.md) to inspect affected services.

Prereq: tools `GetRecord`, `GetRecords`, `CreateRecord`, `UpdateRecord` must be visible. Any missing: load [setup.md](setup.md).

Use the [confirmation matrix](../SKILL.md#confirmation-matrix) for writes.

## Fields

- Treat recipe field lists as a subset, not the full incident schema; instances can add custom fields.
- Discover or verify fields with [Field check](../SKILL.md#field-check): query `sys_dictionary` for `name=incident`, then inherited fields through `task`; use [table-discovery recipes](generic-tables.md#exact-calls).
- Read a sample without `sysparm_fields` only to inspect keys; never print the record.
- Check fields before writing.

## Read

```text
GetRecords {"tableType":"incident","sysparm_query":"number=INC0010001","sysparm_limit":2,"sysparm_fields":"sys_id,number,state,short_description,caller_id,assignment_group,assigned_to"}
GetRecord {"tableType":"incident","sysid":"<incident_sys_id>","sysparm_fields":"sys_id,number,state,short_description,close_code,close_notes"}
GetRecords {"tableType":"incident","sysparm_query":"active=true^assignment_group=<group_sys_id>^ORDERBYsys_id","sysparm_limit":50,"sysparm_offset":0,"sysparm_fields":"sys_id,number,state,short_description"}
GetRecords {"tableType":"incident","sysparm_query":"short_descriptionLIKE<text>","sysparm_fields":"sys_id,number,short_description","sysparm_limit":50}
GetRecords {"tableType":"incident","sysparm_query":"caller_id=<user_sys_id>","sysparm_fields":"sys_id,number,caller_id","sysparm_limit":50}
```

Resolve caller, group, and assignee with [user-group.md](user-group.md).

## Create and edit

```text
CreateRecord {"tableType":"incident","body":{"short_description":"<summary>","description":"<details>","caller_id":"<user_sys_id>"}}
UpdateRecord {"tableType":"incident","sysid":"<incident_sys_id>","body":{"short_description":"<new_summary>"}}
GetRecords {"tableType":"sys_user_grmember","sysparm_query":"user=<user_sys_id>^group=<group_sys_id>","sysparm_fields":"sys_id,user,group","sysparm_limit":2}
UpdateRecord {"tableType":"incident","sysid":"<incident_sys_id>","body":{"assignment_group":"<group_sys_id>","assigned_to":"<user_sys_id>"}}
```

- **Create/edit:** Report any extra fields required by the instance.
- **Membership:** Stop if no membership exists.
- **Assignment:** Do not assign a nonmember.
- **Assignment error:** Expect a combined group/nonmember update to fail with `Abort changes on group`.
- **Choices:** Read impact, urgency, priority, and category choices before writing.
- **Choice values:** Do not guess choice values.

**Atomicity**

- Require exactly one membership row before the combined group/assignee update.
- Send `assignment_group` and `assigned_to` in ONE update.
- Read back both fields.
- Never split a combined update into group-only and assignee-only calls to bypass the business rule.
- Treat separate group-only and assignee-only updates as unsafe: they can store a nonmember.

## Comment or work note

- **Read-back:** Prefer `sys_journal_field` for journal text.
- **Times:** Use UTC for journal times.
- **Display order:** Read display-mode comments newest first.
- **Display values:** Expect `{display_value,value:""}` for comments in `"all"` mode.

```text
UpdateRecord {"tableType":"incident","sysid":"<incident_sys_id>","body":{"comments":"<customer_comment>"}}
UpdateRecord {"tableType":"incident","sysid":"<incident_sys_id>","body":{"work_notes":"<internal_note>"}}
GetRecords {"tableType":"sys_journal_field","sysparm_query":"element_id=<incident_sys_id>^element=comments^ORDERBYsys_created_on","sysparm_fields":"element,value,sys_created_on","sysparm_limit":50}
GetRecords {"tableType":"sys_journal_field","sysparm_query":"element_id=<incident_sys_id>^element=work_notes^ORDERBYsys_created_on","sysparm_fields":"element,value,sys_created_on","sysparm_limit":50}
```

- **Failed write:** Do not replace a failed journal call with a description edit.

## Resolve, close, or reopen

| State | Instance value |
|---|---|
| New | `1` |
| In Progress | `2` |
| On Hold | `3` |
| Resolved | `6` |
| Closed | `7` |
| Canceled | `8` |

- **Hold:** Use `3` from In Progress.
- **Hold reason:** Expect an empty `hold_reason` to be accepted.
- **Cancel:** Use `8` from On Hold.
- **Close code:** Select a `close_code` from the instance.
- **Choice value:** Send `value`, not `label`.

**Atomicity**

- Use one transition per call.
- Do not run these calls as a batch.
- Read the state before and after each transition.
- Close only after the incident is resolved and the instance permits closure.
- Send both `close_code` and `close_notes` in the same resolve call.
- Treat missing resolve values as a data-policy error.

```text
GetRecords {"tableType":"sys_choice","sysparm_query":"name=incident^element=close_code^inactive=false","sysparm_fields":"value,label","sysparm_limit":50}
# Resolve
UpdateRecord {"tableType":"incident","sysid":"<incident_sys_id>","body":{"state":"6","close_code":"<choice_value>","close_notes":"<resolution>"}}
# Close after resolve
UpdateRecord {"tableType":"incident","sysid":"<incident_sys_id>","body":{"state":"7"}}
# Reopen
UpdateRecord {"tableType":"incident","sysid":"<incident_sys_id>","body":{"state":"2"}}
# On Hold from In Progress
UpdateRecord {"tableType":"incident","sysid":"<incident_sys_id>","body":{"state":"3"}}
# Cancel from On Hold
UpdateRecord {"tableType":"incident","sysid":"<incident_sys_id>","body":{"state":"8"}}
```

- **Resolve:** Use `Resolved by caller` as an accepted close-code value.
- **Reopen:** Use `2` from Resolved or Closed.
- **Reopen check:** Verify that reopen clears `close_code`, `close_notes`, and `resolved_by`.
