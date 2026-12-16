# Workflow inspection

Legacy Workflow Editor definitions describe automation behind a process; they are not Flow Designer flows.
Teams inspect definitions, versions, target tables, and publication flags to understand how legacy processes are configured.
Pick this read-only capability to review that automation, not run or activate it; use [platform-debug.md](platform-debug.md) for execution evidence.

Prereq: tools `GetRecordTypes`, `GetRecord`, `GetRecords` must be visible. Any missing: load [setup.md](setup.md).

## Fields

- **Scope:** Recipe fields are a subset; instances can add custom fields to `wf_workflow` and `wf_workflow_version`. Verify with [Field check](../SKILL.md#field-check) and [generic-tables.md](generic-tables.md).
- **Safety:** Read a sample without `sysparm_fields` only to inspect keys; never print it or select credential fields.

## Read

- **Read only:** Do not create, edit, activate, or execute workflows.

```text
GetRecordTypes {"search":"wf_workflow","limit":20,"offset":0}
GetRecords {"tableType":"wf_workflow","sysparm_fields":"sys_id,name,table","sysparm_limit":50,"sysparm_offset":0,"sysparm_query":"ORDERBYsys_id"}
GetRecords {"tableType":"wf_workflow","sysparm_query":"name=<workflow_name>","sysparm_fields":"sys_id,name,table","sysparm_limit":2}
GetRecord {"tableType":"wf_workflow","sysid":"<workflow_sys_id>","sysparm_fields":"sys_id,name,table"}
```

- **Identifier:** Use a unique sys_id if names are not unique.
- **Empty list:** It does not mean the table is missing.

## Versions, if available

- **Discovery:** Require an exact `wf_workflow_version` match.
- **List result:** It can be empty.
- **Unknown id:** Get returns `No Record found`.
### Version calls

```text
GetRecords {"tableType":"wf_workflow_version","sysparm_query":"workflow=<workflow_sys_id>^ORDERBYsys_id","sysparm_fields":"sys_id,name,workflow,published,table","sysparm_limit":50,"sysparm_offset":0}
GetRecord {"tableType":"wf_workflow_version","sysid":"<version_sys_id>","sysparm_fields":"sys_id,name,workflow,published,table"}
```

- **Version field:** Do not assume a numeric `version` field.
- **Runtime state:** Do not infer it from `published`.
