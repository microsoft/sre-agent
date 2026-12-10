# Generic table access

Generic table access provides table discovery, queries, pages, record reads, and display modes.
Teams use it to reach records not covered by another capability, including instance-specific tables.
Pick this when no dedicated file fits; use [task-triage.md](task-triage.md) for a shared task queue view.
Its paging and display rules also apply to other capabilities; access rules still apply.

Prereq: tools `GetRecordTypes`, `GetRecords`, `GetRecord` must be visible. Any missing: load [setup.md](setup.md).

Use the [field check](../SKILL.md#field-check) before selecting, querying, or writing fields.
Use the [confirmation matrix](../SKILL.md#confirmation-matrix) for writes.

## Exact calls

Calls use the MCP name followed by argument JSON. Check values before replacing placeholders.

```text
GetRecordTypes {"search":"<table>","limit":20,"offset":0}
GetRecords {"tableType":"<table>","sysparm_limit":1}
GetRecords {"tableType":"<table>","sysparm_query":"<checked_filter>^ORDERBYsys_id","sysparm_fields":"<checked_fields>","sysparm_limit":50,"sysparm_offset":0}
GetRecord {"tableType":"<table>","sysid":"<record_sys_id>","sysparm_fields":"<checked_fields>","sysparm_display_value":"all"}
GetRecords {"tableType":"sys_dictionary","sysparm_query":"name=<table>^element=<field>","sysparm_fields":"element,column_label,internal_type","sysparm_limit":2}
GetRecords {"tableType":"sys_db_object","sysparm_query":"name=<table>","sysparm_fields":"name,super_class","sysparm_limit":2}
GetRecords {"tableType":"sys_db_object","sysparm_query":"sys_id=<super_class_value>","sysparm_fields":"name,super_class","sysparm_limit":2}
GetRecords {"tableType":"incident","sysparm_query":"number=<INC_number>","sysparm_fields":"sys_id,number,state","sysparm_limit":2}
GetRecord {"tableType":"incident","sysid":"<sys_id>","sysparm_fields":"sys_id,number,state","sysparm_display_value":"all"}
GetRecords {"tableType":"incident","sysparm_query":"caller_idISNOTEMPTY^ORDERBYsys_id","sysparm_fields":"sys_id,caller_id","sysparm_limit":1,"sysparm_display_value":"false","sysparm_exclude_reference_link":true}
GetRecords {"tableType":"incident","sysparm_query":"active=true^ORDERBYsys_id","sysparm_fields":"sys_id,number,short_description","sysparm_limit":50,"sysparm_offset":0}
GetRecords {"tableType":"sys_journal_field","sysparm_query":"element_id=<record_sys_id>^element=<comments_or_work_notes>^ORDERBYsys_created_on","sysparm_fields":"element,value,sys_created_on","sysparm_limit":50}
```

## Query operators

Use these fragments in `GetRecords.sysparm_query` with the stated table.

| Table | Fragment | Meaning |
|---|---|---|
| sys_user | `nameLIKEadmin` | Name contains admin |
| sys_user | `user_nameSTARTSWITHadmin` | Login starts with admin |
| incident | `stateIN1,2` | State is 1 or 2 |
| incident | `state=1^ORstate=2` | State is 1 or 2 |
| incident | `state!=1` | State is not 1 |
| incident | `sys_created_on>2020-01-01 00:00:00` | Created after the given time |

- Match discovery `value` to the exact table name. Page while `meta.hasMore` is true.
- `tableType` is the table name. `^` joins query conditions.
- Use limits >=1. Increase offset by the limit until a page is short or empty. Keep query and order fixed.
- Use `sysparm_fields` after field verification to limit data.
- Use raw sys_ids for references, never labels or record numbers.
- A number/name lookup must return exactly one target before use.
- Display `"false"` gives raw values; `"true"` gives labels; `"all"` gives both.
- Raw references return `{link,value}`; use `.value`. `sysparm_exclude_reference_link:true` flattens them.
- Table get/update/delete use `sysid`. Catalog, attachment, and CMDB tools use `sys_id`.
- `GetRecords` returns `result:[]` for no match. `GetRecord` returns a `result` object, or `error.message:"No Record found"`.
- Create/update accept `sysparm_fields`. Successful delete returns an empty body.
- Knowledge search returns `articles` and `meta`, not a `result` array.
- `GetCatalogItems` requires `sysparm_limit` and has no offset argument.
- Order returns REQ. Find RITMs with `sc_req_item` query `request=<REQ_sys_id>`.
- Generic table access has no delete recipe. Do not delete through this file.
- Delete only with a capability file's delete recipe: [agile.md](agile.md), [cmdb.md](cmdb.md),
  [knowledge-authoring.md](knowledge-authoring.md) (draft only), [user-group.md](user-group.md) (membership only),
  and [attachments.md](attachments.md).
- Every other delete is not supported. Stop and tell the user.
