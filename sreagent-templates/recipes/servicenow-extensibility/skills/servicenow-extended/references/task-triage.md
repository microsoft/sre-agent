# Task triage and SLA

Task triage gives a read-only view across task types, assignees, team queues, priorities, and due dates.
Teams use it to decide what needs their attention next and assess service-level agreement (SLA) breach risk.
Pick this to review personal/team work and SLA evidence; use [incident.md](incident.md) to act on an incident.

Prereq: tools `GetRecordTypes`, `GetRecord`, `GetRecords` must be visible. Any missing: load [setup.md](setup.md).

## Fields

- **Scope:** Recipe fields are a subset; instances can add custom fields to `task`, `task_sla`, and `contract_sla`.
- **Discovery:** Use [Field check](../SKILL.md#field-check) and [generic-tables.md](generic-tables.md); require an exact `element` match, following `sys_db_object.super_class` for inherited fields.
- **Sample:** Read without `sysparm_fields` only to inspect keys; never print the record or fetch a full `sys_user` sample.
- **Safety:** Selected fields alone are not proof; stop and ask if unknown. Never select credential fields.

## Identity and scope

- **Identity:** MCP runs as a service account (non-person identity).
- **Access:** It can read tasks for named users or groups within its permissions.
- **Person lookup:** Resolve each person through `sys_user` first; require exactly one match.
- **My work:** Use the requester's tasks, not the service account's; ask for user name or email.
- **Empty result:** Report no visible matches, not proof of no work; access can limit results.
- **Read only:** Do not create, update, delete, run, or activate anything.
- **Tables:** Read `task`, `task_sla`, and `contract_sla`.

## My work and group queue

- **Me:** Resolve to a user login or email, not the MCP identity.
- **User fields:** Use limited fields.
- **User match:** Require exactly one match before using the raw sys_id.
- **Group:** Resolve by exact name.
- **Ambiguity:** Limit 2 detects ambiguity, not a total count; stop on 2 rows.

```text
GetRecords {"tableType":"sys_user","sysparm_query":"user_name=<login>","sysparm_fields":"sys_id,user_name,name","sysparm_limit":2}
GetRecords {"tableType":"sys_user","sysparm_query":"email=<email>","sysparm_fields":"sys_id,user_name,name,email","sysparm_limit":2}
GetRecords {"tableType":"sys_user_group","sysparm_query":"name=<group_name>","sysparm_fields":"sys_id,name","sysparm_limit":2}
GetRecords {"tableType":"sys_choice","sysparm_query":"name=task^element=priority^inactive=false^ORDERBYsys_id","sysparm_fields":"value,label","sysparm_limit":50,"sysparm_offset":0}
GetRecords {"tableType":"task","sysparm_query":"assigned_to=<user_sys_id>^active=true^ORDERBYpriority^ORDERBYsys_id","sysparm_fields":"sys_id,number,sys_class_name,short_description,state,priority,assigned_to,assignment_group,active,sla_due","sysparm_limit":50,"sysparm_offset":0,"sysparm_display_value":"all"}
GetRecords {"tableType":"task","sysparm_query":"assignment_group=<group_sys_id>^active=true^ORDERBYpriority^ORDERBYsys_id","sysparm_fields":"sys_id,number,sys_class_name,short_description,state,priority,assigned_to,assignment_group,active,sla_due","sysparm_limit":50,"sysparm_offset":0}
GetRecords {"tableType":"task","sysparm_query":"active=true^priority=<priority_value>^ORDERBYpriority^ORDERBYsys_id","sysparm_fields":"sys_id,number,sys_class_name,short_description,state,priority,assigned_to,assignment_group,active,sla_due","sysparm_limit":50,"sysparm_offset":0}
```

- **Active work:** `active=true` does not mean a shared state code across task classes.
- **Priority:** Verify choices.
- **Classes:** Do not infer labels or state meanings across classes.

## Due and overdue

- **Due fields:** Check `sla_due` (SLA due) and `due_date` (task due date) separately.
- **SLA instance:** Neither field is `task_sla.planned_end_time`.
- **Blank due:** It means unknown, not overdue.
- **Boundaries:** Use explicit UTC timestamps; convert a user-timezone range first.
- **Task due:** These recipes use SLA due; use `due_date` only after Field check if requested.

```text
GetRecords {"tableType":"task","sysparm_query":"active=true^sla_dueISNOTEMPTY^sla_due>=<range_start_UTC>^sla_due<=<range_end_UTC>^ORDERBYsla_due^ORDERBYsys_id","sysparm_fields":"sys_id,number,sys_class_name,short_description,state,priority,sla_due","sysparm_limit":50,"sysparm_offset":0,"sysparm_display_value":"false"}
GetRecords {"tableType":"task","sysparm_query":"active=true^sla_dueISNOTEMPTY^sla_due<<now_UTC>^ORDERBYsla_due^ORDERBYsys_id","sysparm_fields":"sys_id,number,sys_class_name,short_description,state,priority,sla_due","sysparm_limit":50,"sysparm_offset":0,"sysparm_display_value":"false"}
```

- **Format:** Use `YYYY-MM-DD HH:mm:ss` for UTC placeholders.
- **Operator:** The extra `<` is the comparison operator.
- **Invalid date:** It returns an empty result with no error; check the format.
- **Report:** Include the cutoff and timezone.
- **Display times:** These use the MCP connection identity's timezone, not the requester's.
- **Raw times:** Values are UTC.
- **User timezone:** Ask the user if the timezone is unclear.

## Resolve any task number

- **Prefixes:** INC/CHG/RITM/SCTASK/PRB/REQ/CTASK are hints, not table proof.
- **STRY:** Treat this prefix as a hint only; read the actual class.
- **TASK:** It can be another class.
- **Number lookup:** Query `task` by the full number; require exactly one result.
- **Discovery:** Use raw `sys_class_name`; require an exact discovery `value` match.
- **Get id:** Do not put the number in `sysid`.
- **Class read:** Read the same sys_id on the discovered class.

```text
GetRecords {"tableType":"task","sysparm_query":"number=<task_number>","sysparm_fields":"sys_id,number,sys_class_name","sysparm_limit":2,"sysparm_display_value":"false"}
GetRecordTypes {"search":"<sys_class_name>","limit":20,"offset":0}
GetRecord {"tableType":"<verified_sys_class_name>","sysid":"<task_sys_id>","sysparm_fields":"sys_id,number,short_description,state","sysparm_display_value":"all"}
```

## SLA instances and definitions

- **SLA instance fields:** `task,sla,stage,has_breached,percentage,business_percentage,planned_end_time,start_time` are `task_sla` candidates.
- **Definition fields:** `name,duration,target,active` are `contract_sla` candidates.
- **Field check:** Verify all fields before these calls.
- **Stages:** Read choices, such as `in_progress` and `paused`.
- **Active field:** `task_sla.active` exists; check it before use.
- **Breach:** `in_progress` can still have `has_breached=true`.

```text
GetRecords {"tableType":"task_sla","sysparm_query":"task=<task_sys_id>^ORDERBYsys_id","sysparm_fields":"sys_id,task,sla,stage,has_breached,percentage,business_percentage,planned_end_time,start_time","sysparm_limit":50,"sysparm_offset":0,"sysparm_display_value":"all"}
GetRecords {"tableType":"task_sla","sysparm_query":"task=<task_sys_id>^has_breached=true^ORDERBYsys_id","sysparm_fields":"sys_id,task,sla,stage,has_breached,percentage,planned_end_time","sysparm_limit":50,"sysparm_offset":0}
GetRecords {"tableType":"sys_choice","sysparm_query":"name=task_sla^element=stage^inactive=false^ORDERBYsys_id","sysparm_fields":"value,label","sysparm_limit":50,"sysparm_offset":0}
GetRecords {"tableType":"task_sla","sysparm_query":"task=<task_sys_id>^stage=<active_stage_value>^has_breached=false^ORDERBYDESCpercentage^ORDERBYsys_id","sysparm_fields":"sys_id,task,sla,stage,has_breached,percentage,business_percentage,planned_end_time","sysparm_limit":50,"sysparm_offset":0}
GetRecord {"tableType":"contract_sla","sysid":"<sla_reference_sys_id>","sysparm_fields":"sys_id,name,duration,target,active","sysparm_display_value":"all"}
```

- **SLA reference:** Read its raw sys_id; do not use its display name as an id.
- **Percentages:** Elapsed and business percentages differ.
- **Breach evidence:** Do not infer breach from percentage alone.
- **Percentage limit:** It is not capped at 100.
- **Active stages:** Without `has_breached=false`, these include breached rows.

## Paging and output

- **Paging:** Keep query and order fixed; increase `sysparm_offset` by 50 until a short or empty page.
- **Discovery pages:** Continue while `meta.hasMore` is true.
- **Totals:** Do not report a page size as a total.
- **Display:** `"false"` gives raw values; `"true"` gives labels; `"all"` gives both.
- **Reference shape:** Raw is `{link,value}`; `"all"` adds `display_value`; `"true"` gives `{display_value,link}` without `value`.
- **Reference ids:** Use `.value` from raw or `"all"`, not labels.
- **Output:** Report class, number, sys_id, priority, assignee/group, due time, and SLA evidence.
- **Coverage:** Empty or ACL-limited results do not prove that no work or SLA exists.
