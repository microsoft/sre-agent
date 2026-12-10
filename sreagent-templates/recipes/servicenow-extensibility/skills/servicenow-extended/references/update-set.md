# Update set inspection

An update set groups configuration changes as XML records for transfer between instances.
Teams use update sets to move configuration and review what a developer changed before a release.
Pick this read-only capability to inspect set metadata and XML, not import or commit changes; use [change.md](change.md) to track the production change and its approval status.

Prereq: tools `GetRecord`, `GetRecords` must be visible. Any missing: load [setup.md](setup.md).

## Fields

- **Scope:** Recipe fields are a subset; instances can add custom fields to `sys_update_set` and `sys_update_xml`. Verify with [Field check](../SKILL.md#field-check) and [generic-tables.md](generic-tables.md).
- **Safety:** Read a sample without `sysparm_fields` only to inspect keys; never print it or select credential fields.

## Read

- **Read only:** Do not publish, complete, import, or commit an update set.
- **Name limit:** `Default` can match three sets.
- **Match limit:** A limit of 2 shows only two, not the total.
- **Ambiguity:** Resolve it before reading linked XML.
- **XML count:** Rows can exceed 100.
- **Paging:** Page until short/empty; page size is not a total count.

```text
GetRecords {"tableType":"sys_update_set","sysparm_query":"ORDERBYsys_id","sysparm_fields":"sys_id,name,state,description,application","sysparm_limit":50,"sysparm_offset":0}
GetRecords {"tableType":"sys_update_set","sysparm_query":"name=<set_name>","sysparm_fields":"sys_id,name,state,description","sysparm_limit":2}
GetRecord {"tableType":"sys_update_set","sysid":"<set_sys_id>","sysparm_fields":"sys_id,name,state,description,application"}
GetRecords {"tableType":"sys_update_xml","sysparm_query":"update_set=<set_sys_id>^ORDERBYsys_id","sysparm_fields":"sys_id,name,type,action,target_name,update_set","sysparm_limit":50,"sysparm_offset":0}
```

- **Payload read:** Read only when the user needs it.
- **Payload safety:** Do not execute XML content.
- **Secrets:** Do not print secrets found in payloads.

```text
GetRecord {"tableType":"sys_update_xml","sysid":"<update_xml_sys_id>","sysparm_fields":"sys_id,name,type,action,update_set,payload"}
```
