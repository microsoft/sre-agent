# Request (REQ)

A request (REQ) groups requested items (RITMs) and their fulfillment work, tracked in catalog tasks (SCTASK).
Employees request goods or services through the catalog; teams use these records to track delivery, including onboarding needs.
Pick this to read or comment on the parent order and trace its items/tasks; use [ritm.md](ritm.md) to order or inspect one item.

Prereq: tools `GetRecord`, `GetRecords`, `UpdateRecord` must be visible. Any missing: load [setup.md](setup.md).

Use the [confirmation matrix](../SKILL.md#confirmation-matrix) for writes.

## Fields

- Recipe field lists are a subset; instances can add custom fields.
- Verify `sc_request`, `sc_req_item`, and `sc_task` fields with [Field check](../SKILL.md#field-check): query `sys_dictionary` for the table, then parent tables (including `task`); use [generic-tables.md](generic-tables.md#exact-calls).
- Read a sample without `sysparm_fields` only to inspect keys; never print it.
- Check fields before writing. Never select credential fields.

## Get and list

- **REQ table:** Use `sc_request`.
- **RITM table:** Use `sc_req_item`.
- **Identifiers:** Never use REQ and RITM sys_ids as substitutes for each other.

```text
GetRecords {"tableType":"sc_request","sysparm_query":"number=<REQ_number>","sysparm_limit":2,"sysparm_fields":"sys_id,number,requested_for,state,request_state,short_description"}
GetRecord {"tableType":"sc_request","sysid":"<request_sys_id>","sysparm_fields":"sys_id,number,requested_for,state,request_state,short_description"}
GetRecords {"tableType":"sc_request","sysparm_query":"requested_for=<user_sys_id>^ORDERBYsys_id","sysparm_fields":"sys_id,number,state,request_state,short_description","sysparm_limit":50,"sysparm_offset":0}
```

## Comment

- **Read-back:** Prefer `sys_journal_field` for text.
- **Times:** Use UTC for journal times.
- **Display order:** Display-mode comments are newest first.
- **Display values:** `"all"` returns `{display_value,value:""}` for comments.

**Atomicity**

- Read the request before the comment write.
- Use one comment write per call, not a batch.
- Read back the journal text after the write.

```text
UpdateRecord {"tableType":"sc_request","sysid":"<request_sys_id>","body":{"comments":"<comment>"}}
GetRecords {"tableType":"sys_journal_field","sysparm_query":"element_id=<request_sys_id>^element=comments^ORDERBYsys_created_on","sysparm_fields":"element,value,sys_created_on","sysparm_limit":50}
```

## Find items and tasks

```text
GetRecords {"tableType":"sc_req_item","sysparm_query":"request=<request_sys_id>^ORDERBYsys_id","sysparm_fields":"sys_id,number,request,cat_item,state","sysparm_limit":50,"sysparm_offset":0}
GetRecords {"tableType":"sc_task","sysparm_query":"request_item=<ritm_sys_id>^ORDERBYsys_id","sysparm_fields":"sys_id,number,request_item,state,short_description","sysparm_limit":50,"sysparm_offset":0}
```

- **Task lookup:** Run the task query for each selected RITM.
- **Cardinality:** Do not assume one request has one item or one task.
- **No tasks:** An order can create no `sc_task`.
- **Item work:** Use [ritm.md](ritm.md).
