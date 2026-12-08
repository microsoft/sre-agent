# Requested item (RITM)

A requested item (RITM) tracks one catalog item under a parent request (REQ), with form answers, a recipient, and fulfillment tasks.
Employees use catalog orders to request goods or services; teams track each item's delivery, such as equipment for a new employee.
Pick this to order or edit an item, inspect its tasks, or close it without fulfillment (Close Incomplete); cancellation of linked work has limits.
Use [request.md](request.md) for the parent order and [catalog-admin.md](catalog-admin.md) to define what can be ordered.

Prereq: tools `GetRecordTypes`, `GetCatalogItem`, `OrderItem`, `GetRecord`, `GetRecords`, `CreateRecord`, `UpdateRecord` must be visible. Any missing: load [setup.md](setup.md).

Use the [confirmation matrix](../SKILL.md#confirmation-matrix) for writes.

## Fields

- Recipe field lists are a subset; instances can add custom fields.
- Verify `sc_req_item`, `sc_request`, `sc_task`, and variable fields with [Field check](../SKILL.md#field-check): query `sys_dictionary` for the table, then parent tables (including `task`); use [generic-tables.md](generic-tables.md#exact-calls).
- Read a sample without `sysparm_fields` only to inspect keys; never print it; for `sys_user`, use limited lookup fields, not a full sample.
- Check fields before writing. Never select credential fields.

## Order an item

```text
GetCatalogItem {"sys_id":"<item_sys_id>"}
GetRecords {"tableType":"item_option_new","sysparm_query":"cat_item=<item_sys_id>^ORDERBYorder","sysparm_fields":"sys_id,name,question_text,type,mandatory,variable_set","sysparm_limit":50}
GetRecord {"tableType":"sys_user","sysid":"<requested_for_sys_id>","sysparm_fields":"sys_id,user_name,active"}
OrderItem {"sys_id":"<item_sys_id>","sysparm_quantity":1,"sysparm_requested_for":"<requested_for_sys_id>","variables":{"<variable_name>":"<value>"}}
```

- **Create:** Use only `OrderItem`.
- **Direct insert:** Inserting `sc_req_item` creates a RITM with no REQ, variables, or tasks; do not use it.
- **Variable keys:** Use names, not labels.
- **Item response:** `GetCatalogItem` returns `variables[]` and `variablesSchema.required[]`.
- **Mandatory values:** Omission or label keys fail with `Mandatory Variables are required`.
- **Recipient omission:** Omit optional `sysparm_requested_for` only if no recipient was requested.
- **Recipient fallback:** Omitted or unknown `sysparm_requested_for` silently becomes the integration user.
- **Quantity:** Use >=1.
- **Zero quantity:** It is stored as 1.
- **Negative quantity:** It fails with `Invalid Quantity value`.
- **Unknown keys:** Do not send them; the backend accepts and silently drops them.
- **Unknown/inactive items:** They fail with `Security constraints prevent ordering of Item`.
- **Requirements:** Direct item variables may not cover all item requirements.
- **Order result:** `sys_id` = `request_id` (REQ), `number` = `request_number`, `table` = `sc_request`.

**Atomicity**

- Use one step per call, not a batch.
- Read targets and prerequisites before writes; read back each result.
- Verify the item, all mandatory values, and recipient sys_id before ordering.
- Stop if required variables or valid values remain unknown.
- Read the returned REQ and linked RITMs; verify RITM `requested_for`.

| Step | Inputs required | Outputs produced |
|---|---|---|
| Read item | Catalog item sys_id | Item and variable requirements |
| Validate | Quantity, recipient, variables | Complete order plan |
| Plan/gate | Order values and the confirmation matrix | One order plan |
| Find items | Returned REQ sys_id | Actual linked RITM records |

```text
GetRecord {"tableType":"sc_request","sysid":"<returned_req_sys_id>","sysparm_fields":"sys_id,number"}
GetRecords {"tableType":"sc_req_item","sysparm_query":"request=<returned_req_sys_id>","sysparm_fields":"sys_id,number,request,cat_item,requested_for,quantity,state","sysparm_limit":50}
```

## Lookup and read variables

```text
GetRecords {"tableType":"sc_req_item","sysparm_query":"number=<RITM_number>","sysparm_fields":"sys_id,number,request,cat_item,state","sysparm_limit":2}
GetRecord {"tableType":"sc_req_item","sysid":"<ritm_sys_id>","sysparm_fields":"sys_id,number,request,cat_item,state,short_description"}
GetRecords {"tableType":"sc_item_option_mtom","sysparm_query":"request_item=<ritm_sys_id>","sysparm_fields":"sys_id,request_item,sc_item_option","sysparm_limit":50}
GetRecord {"tableType":"sc_item_option","sysid":"<option_sys_id>","sysparm_fields":"sys_id,item_option_new"}
GetRecord {"tableType":"item_option_new","sysid":"<definition_sys_id>","sysparm_fields":"sys_id,name,question_text,type"}
GetRecord {"tableType":"sc_item_option","sysid":"<nonsecret_option_sys_id>","sysparm_fields":"sys_id,value"}
```

- **Discovery:** Find `sc_item_option` with the [discovery call](generic-tables.md#exact-calls) (`GetRecordTypes`); require an exact `value` match. Verify its fields with [Field check](../SKILL.md#field-check) before use.
- **Value lookup:** Follow each mtom `sc_item_option` to its definition, then its non-secret value.
- **Definition:** Read it before fetching the value.
- **Masked values:** Type `25` is stored and returned in clear text; never print it.
- **Secret values:** Do not fetch them for routine inspection.

## Edit, comment, and tasks

```text
UpdateRecord {"tableType":"sc_req_item","sysid":"<ritm_sys_id>","body":{"short_description":"<summary>"}}
UpdateRecord {"tableType":"sc_req_item","sysid":"<ritm_sys_id>","body":{"comments":"<comment>"}}
GetRecords {"tableType":"sys_journal_field","sysparm_query":"element_id=<ritm_sys_id>^element=comments^ORDERBYsys_created_on","sysparm_fields":"element,value,sys_created_on","sysparm_limit":50}
GetRecords {"tableType":"sc_task","sysparm_query":"request_item=<ritm_sys_id>","sysparm_fields":"sys_id,number,request_item,state,short_description","sysparm_limit":50}
CreateRecord {"tableType":"sc_task","body":{"request_item":"<ritm_sys_id>","request":"<request_sys_id>","short_description":"<task_summary>"}}
UpdateRecord {"tableType":"sc_task","sysid":"<task_sys_id>","body":{"short_description":"<task_summary>"}}
```

- **Default tasks:** Orders can create delivery-plan tasks without a configured workflow.
- **No tasks:** An order can create no `sc_task`.
- **Task parent:** Creating a task sets `parent` to the RITM.

**Atomicity**

- Read RITM `request` for the task's request_sys_id before task creation.
- Read the task and verify `request_item` before editing it.
- List tasks before claiming they exist.

## Close Incomplete; cancellation limits

- **State:** Inherited task state `4` means Closed Incomplete.
- **Effect:** Writing `4` makes the RITM inactive.
- **Linked work:** Tasks and REQ can stay active.

```text
GetRecords {"tableType":"sys_choice","sysparm_query":"name=sc_req_item^element=state^inactive=false","sysparm_fields":"value,label","sysparm_limit":50}
GetRecords {"tableType":"sys_choice","sysparm_query":"name=task^element=state^inactive=false","sysparm_fields":"value,label","sysparm_limit":50}
UpdateRecord {"tableType":"sc_req_item","sysid":"<ritm_sys_id>","body":{"state":"4"}}
GetRecord {"tableType":"sc_req_item","sysid":"<ritm_sys_id>","sysparm_fields":"sys_id,number,state,active,request"}
GetRecords {"tableType":"sc_task","sysparm_query":"request_item=<ritm_sys_id>","sysparm_fields":"sys_id,number,state,active","sysparm_limit":50}
GetRecord {"tableType":"sc_request","sysid":"<request_sys_id>","sysparm_fields":"sys_id,number,state,request_state,active"}
```

- **Close Incomplete:** Use `4` only for this action.
- **Full cancellation:** Do not infer cascading cancellation from RITM closure.

**Atomicity**

- Read RITM, tasks, and REQ before and after closure.
- Report remaining active work, not cascading cancellation.
