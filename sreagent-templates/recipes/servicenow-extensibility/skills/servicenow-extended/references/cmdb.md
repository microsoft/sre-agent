# CMDB

The configuration management database (CMDB) stores configuration items (CIs), such as servers and services, and their dependencies.
Teams use it to identify what exists and assess the impact of incidents or planned changes.
Pick this to inspect CIs and relations or write CI data through the identification and reconciliation engine (IRE).
Use [change.md](change.md) to plan the change and read its approval status; approvals stay with humans.

Prereq: tools `GetRecordTypes`, `GetRecord`, `GetRecords`, `DeleteRecord`, `UpsertConfigurationItems`, `LinkConfigurationItems` must be visible. Any missing: load [setup.md](setup.md).

Use the [confirmation matrix](../SKILL.md#confirmation-matrix) for writes.

## Fields

- Recipe field lists are a subset; instances can add custom fields.
- Verify `cmdb_ci`, class-table, and relation fields with [Field check](../SKILL.md#field-check): query `sys_dictionary` for the table, then inherited fields through parent tables; use [generic-tables.md](generic-tables.md#exact-calls).
- Read a sample without `sysparm_fields` only to inspect keys; never print it.
- Check fields before writing. Never select credential fields.

## Browse by class and get

```text
GetRecordTypes {"search":"cmdb_ci","limit":50,"offset":0}
GetRecords {"tableType":"cmdb_ci_linux_server","sysparm_query":"ORDERBYsys_id","sysparm_fields":"sys_id,name,sys_class_name,serial_number","sysparm_limit":50,"sysparm_offset":0}
GetRecords {"tableType":"cmdb_ci","sysparm_query":"name=<ci_name>","sysparm_fields":"sys_id,name,sys_class_name,serial_number","sysparm_limit":50}
GetRecord {"tableType":"<class_table>","sysid":"<ci_sys_id>","sysparm_fields":"sys_id,name,sys_class_name,serial_number"}
```

- **Class table:** Select an exact discovered table.
- **CI name:** Do not assume it is unique.
- **Class lookup:** Use `sys_class_name`.

## Relationships

```text
GetRecords {"tableType":"cmdb_rel_ci","sysparm_query":"parent=<ci_sys_id>^ORchild=<ci_sys_id>","sysparm_fields":"sys_id,parent,child,type","sysparm_limit":50,"sysparm_offset":0}
GetRecord {"tableType":"cmdb_rel_type","sysid":"<type_sys_id>","sysparm_fields":"sys_id,name,parent_descriptor,child_descriptor"}
GetRecords {"tableType":"cmdb_rel_type","sysparm_query":"name=Depends on::Used by","sysparm_fields":"sys_id,name,parent_descriptor,child_descriptor","sysparm_limit":2}
```

- **Output:** Report parent, type descriptors, and child.
- **Parent descriptor:** `Depends on::Used by` uses `Depends on`.
- **Child descriptor:** It uses `Used by`.
- **Type lookup:** Find its sys_id on the target instance.

## Create or update with IRE

- **CI writes:** Use IRE, not generic table inserts.
- **Plan:** Show proposed field changes before upsert.
- **Data source:** Ask the user for the approved source.
- **Source example:** Use `ImportSet` below only if it is the approved source.

```text
UpsertConfigurationItems {"sysparm_data_source":"ImportSet","items":[{"className":"cmdb_ci_linux_server","internal_id":"ci1","values":{"name":"<ci_name>","serial_number":"<serial_number>"}}]}
```

- **Identity:** Use actual identity values.
- **Payload ID:** `internal_id` identifies a payload item, not a stored CI sys_id.
- **Identification:** IRE rules decide create versus update.
- **Name:** Do not promise that name alone identifies a CI.
- **Errors:** HTTP 200 can contain IRE errors without a top-level `error`.
- **Error checks:** Check `summary.hasErrors`, `summary.failedItems`, `summary.failures`, `result.hasError`, and `result.items[].errors`.
- **Operation:** Inspect each item's `INSERT`, `UPDATE`, or `NO_CHANGE`.
- **Identical upsert:** It returns `NO_CHANGE` with the same sysId and no duplicate.
- **Classes:** Linux and Windows server tables are `cmdb_ci_linux_server` and `cmdb_ci_win_server`.

**Atomicity**

- Use one operation per call, not a batch of steps.
- Read the CI by name/serial before upsert.
- Check errors before dependent writes; stop on failure.
- Read back the returned CI sys_id from its class table.

## Add a typed relation

- **Tool:** Use only `LinkConfigurationItems`. Never use `CreateRecord` on `cmdb_rel_ci`: a table insert does not check for duplicates.
- **Identical add:** It returns the existing relation id without a duplicate (idempotent).
- **Options:** Pick one; A and B add the same link. Option C adds two separate links.
- **Fields:** Every entry needs `target` (CI sys_id) and `type` (`cmdb_rel_type` sys_id), not names.
- **Source:** `source` is required; use the approved data source, as for IRE.

**Atomicity**

- Verify both endpoints and the relation type before adding a relation.
- Re-run the exact relationship query after the add.

```text
GetRecords {"tableType":"cmdb_rel_ci","sysparm_query":"parent=<parent_sys_id>^child=<child_sys_id>^type=<type_sys_id>","sysparm_fields":"sys_id,parent,child,type","sysparm_limit":50}
# Option A: outbound from parent
LinkConfigurationItems {"className":"<parent_class>","sys_id":"<parent_sys_id>","source":"ImportSet","outbound_relations":[{"target":"<child_sys_id>","type":"<type_sys_id>"}]}
# Option B: inbound from child
LinkConfigurationItems {"className":"<child_class>","sys_id":"<child_sys_id>","source":"ImportSet","inbound_relations":[{"target":"<parent_sys_id>","type":"<type_sys_id>"}]}
# Option C: separate outbound and inbound links
LinkConfigurationItems {"className":"<ci_class>","sys_id":"<ci_sys_id>","source":"ImportSet","outbound_relations":[{"target":"<child_sys_id>","type":"<type_sys_id>"}],"inbound_relations":[{"target":"<parent_sys_id>","type":"<type_sys_id>"}]}
```

- **Arrays:** At least one relation array with at least one entry is required.
- **Result:** The response lists the CI's relations with their `cmdb_rel_ci` sys_ids.

## Remove a relation

- **Relation ID:** Find its `cmdb_rel_ci` sys_id with the exact query above.
- **Wrong ID:** Do not use a CI sys_id or a relation-type sys_id as `sysid`.
- **Type examples:** `Depends on::Used by` and `Runs on::Runs`; read the target instance's type record.
- **CI deletion:** It also removes the CI's relations.

**Atomicity**

- Read the exact relation before removal.
- Verify that the exact relation is absent after removal.

```text
GetRecord {"tableType":"cmdb_rel_ci","sysid":"<relation_sys_id>","sysparm_fields":"sys_id,parent,child,type"}
DeleteRecord {"tableType":"cmdb_rel_ci","sysid":"<relation_sys_id>"}
```

## Delete a CI

- **Allowed classes:** Use only `cmdb_ci_linux_server` or `cmdb_ci_win_server`.

**Atomicity**

- Read the CI and list its links before deletion.
- Verify that the CI and its links are absent after deletion.

```text
DeleteRecord {"tableType":"<class_table>","sysid":"<ci_sys_id>"}
```
