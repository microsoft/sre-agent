# Agile Development 2.0

Agile Development 2.0 groups product work into epics, stories, and scrum tasks.
Teams use estimates, dependencies, and sprint/release assignments to plan and track backlog and sprint work.
Pick this for product delivery planning; use [change.md](change.md) to control a production release.

Prereq: tools `GetRecordTypes`, `GetRecord`, `GetRecords`, `CreateRecord`, `UpdateRecord`, `DeleteRecord` must be visible. Any missing: load [setup.md](setup.md).

Use the [confirmation matrix](../SKILL.md#confirmation-matrix) for writes.

## Fields

- **Scope:** Recipe fields are a subset; instances can add custom fields to Agile tables.
- **Discovery:** Use [Field check](../SKILL.md#field-check) and [generic-tables.md](generic-tables.md); `number` and `short_description` are inherited, so check `name=task` in `sys_dictionary`.
- **Sample:** Read without `sysparm_fields` only to inspect keys; never print the record.
- **Safety:** Check fields before writing. Never select credential fields.

## Find and list

- **Tools:** Use generic record tools; check plugin tables before use.
- **Tables:** `rm_epic`, `rm_story`, `rm_scrum_task`, `rm_sprint`, `rm_release_scrum`, `rm_enhancement`, `rm_defect`, and `m2m_story_dependencies` are readable.
- **Release table:** Use `rm_release_scrum`, not `rm_scrum_release`.

```text
GetRecords {"tableType":"rm_epic","sysparm_query":"number=<EPIC_number>","sysparm_fields":"sys_id,number,short_description,state","sysparm_limit":2}
GetRecords {"tableType":"rm_story","sysparm_query":"number=<STRY_number>","sysparm_fields":"sys_id,number,short_description,state,epic,story_points","sysparm_limit":2,"sysparm_exclude_reference_link":true}
GetRecords {"tableType":"rm_scrum_task","sysparm_query":"number=<STSK_number>","sysparm_fields":"sys_id,number,short_description,state,story,planned_hours,remaining_hours,hours","sysparm_limit":2,"sysparm_exclude_reference_link":true}
GetRecords {"tableType":"rm_epic","sysparm_query":"ORDERBYsys_id","sysparm_fields":"sys_id,number,short_description,state","sysparm_limit":50,"sysparm_offset":0}
GetRecords {"tableType":"rm_story","sysparm_query":"epic=<epic_sys_id>^ORDERBYsys_id","sysparm_fields":"sys_id,number,epic,state,story_points","sysparm_limit":50,"sysparm_offset":0,"sysparm_exclude_reference_link":true}
GetRecords {"tableType":"rm_scrum_task","sysparm_query":"story=<story_sys_id>^ORDERBYsys_id","sysparm_fields":"sys_id,number,story,state,planned_hours,remaining_hours,hours","sysparm_limit":50,"sysparm_offset":0,"sysparm_exclude_reference_link":true}
```

- **Match:** Require exactly one number match.
- **References:** Use its sys_id, not its number.
- **Numbers:** Use `EPIC0010001`, `STRYxxxxxxx`, and `STSKxxxxxxx` forms.
- **Paging:** Keep query and order fixed; increase offset until a short or empty page.
- **Raw references:** Use `.value` from `{link,value}`, or `sysparm_exclude_reference_link:true` for flat output.

## Create and link

**Atomicity**
- Run one write at a time.
- Discover each reference's target table and read the target before its write.
- Use each returned sys_id for read-back; compare every written field and reference.

```text
CreateRecord {"tableType":"rm_epic","body":{"short_description":"<epic_summary>"}}
GetRecord {"tableType":"rm_epic","sysid":"<epic_sys_id>","sysparm_fields":"sys_id,number,short_description,state"}
CreateRecord {"tableType":"rm_story","body":{"short_description":"<story_summary>","epic":"<epic_sys_id>","story_points":3}}
GetRecord {"tableType":"rm_story","sysid":"<story_sys_id>","sysparm_fields":"sys_id,number,short_description,epic,story_points,state","sysparm_exclude_reference_link":true}
CreateRecord {"tableType":"rm_scrum_task","body":{"short_description":"<task_summary>","story":"<story_sys_id>","planned_hours":4}}
GetRecord {"tableType":"rm_scrum_task","sysid":"<task_sys_id>","sysparm_fields":"sys_id,number,short_description,story,planned_hours,state","sysparm_exclude_reference_link":true}
```

- **Create state:** These creates return `-6` (Draft).
- **Story:** Set task `story`; it is dictionary-mandatory, but the API accepts omission.
- **Missing story:** HTTP 200 and a full record can still have an empty `story`.
- **Invalid story:** An unknown sys_id is stored as a dangling reference; an unlinked task is an orphan.
- **Link check:** HTTP 200 does not prove a valid link.

## Edit and state

- **Edits:** Update epic summaries, story epic/points, and task hours.
- **Invalid estimates:** `story_points:"abc"` and `hours:"abc"` are ignored with HTTP 200.
- **Transitions:** Read class-specific choices and current state before each state change.
- **Invalid states:** `999`, and task states `-5` and `0`, are ignored with HTTP 200.
- **Instance rules:** Workflow rules can differ on other instances.

**Atomicity**
- Read the target first; read the new epic before linking an existing story.
- Choose one edit; these calls are not a batch.
- Read back every written field with the Get calls above.

```text
UpdateRecord {"tableType":"rm_epic","sysid":"<epic_sys_id>","body":{"short_description":"<new_summary>"}}
UpdateRecord {"tableType":"rm_story","sysid":"<story_sys_id>","body":{"epic":"<epic_sys_id>","story_points":5}}
UpdateRecord {"tableType":"rm_story","sysid":"<draft_story_sys_id>","body":{"state":"2"}}
UpdateRecord {"tableType":"rm_scrum_task","sysid":"<task_sys_id>","body":{"planned_hours":4,"remaining_hours":2,"hours":2}}
GetRecords {"tableType":"sys_choice","sysparm_query":"name=rm_scrum_task^element=state^inactive=false","sysparm_fields":"value,label","sysparm_limit":50}
UpdateRecord {"tableType":"rm_scrum_task","sysid":"<task_sys_id>","body":{"state":"<choice_value>"}}
```

- **Task choices:** Use `rm_scrum_task` choices, not parent `task` or story choices; stop if none are listed.
- **Task states:** `1` Ready, `2` WIP, `3` Complete, `4` Cancelled, `-6` Draft.
- **Story states:** `-6` Draft, `1` Ready, `2` Work in progress, `-7` Ready for testing, `-8` Testing, `3` Complete, `4` Cancelled.
- **Transition limit:** Choice existence does not prove a transition will work.

## Other fields and limits
| Table | Other fields |
|---|---|
| rm_story | sprint, enhancement, defect, release, product, theme, split_from, rank, type, classification, blocked_reason |
| rm_epic | product, parent_epic, theme, color, total_story_count, completed_count, total_estimate, completed_estimate, missing_estimates |
| rm_scrum_task | blocked_reason, test_result |

- **Links:** Read defect, enhancement, and parent epic records before linking them.
- **Rollups:** Epic `total_story_count` and `total_estimate` are computed from child stories and ignore writes; do not write calculated rollups.
- **Assignment:** Read sprint and release references before assignment.
- **Sprint create:** Report "Check sprint fields correctly filled in" and stop; do not force values.
- **Invalid references:** Unknown sprint or epic sys_ids are stored as dangling references.

## Story dependencies
- **Table check:** If `rm_story_dependency` returns `Invalid table`, stop that route and discover the dependency table.
- **Dependency table:** Use `m2m_story_dependencies`; `prerequisite_story` and `dependent_story` reference `rm_story` and are dictionary-mandatory.

```text
GetRecordTypes {"search":"depend","limit":20,"offset":0}
CreateRecord {"tableType":"m2m_story_dependencies","body":{"prerequisite_story":"<blocker_sys_id>","dependent_story":"<waiting_sys_id>"}}
GetRecord {"tableType":"m2m_story_dependencies","sysid":"<dependency_sys_id>","sysparm_fields":"sys_id,prerequisite_story,dependent_story","sysparm_exclude_reference_link":true}
GetRecords {"tableType":"m2m_story_dependencies","sysparm_query":"dependent_story=<waiting_sys_id>^ORDERBYsys_id","sysparm_limit":50,"sysparm_offset":0}
```

- **Paging:** Page discovery while `meta.hasMore` is true.
- **Validation limit:** Missing `dependent_story` and self-dependency are accepted.
- **Direction:** Use prerequisite and dependent references; do not infer runtime effects from field names.
- **Story field:** Read dependency rows; do not rely on the story `dependency` field.

**Atomicity**
- Read both stories before the confirmed create; require valid, different story ids.
- Read back both story sys_ids.
- Delete the `m2m_story_dependencies` row per the matrix; confirm absence as below.

## Delete and cleanup
- **Delete scope:** These recipes delete scrum tasks, stories, epics, and dependency rows.
  - **Epic delete:** Stories can remain with `epic:""`.
  - **Story delete:** Tasks can remain with `story:""`.
  - **Parent delete:** Deleting a parent epic can clear child `parent_epic`.
- **Recipe rule:** Delete only the tables in these recipes; see the [delete rule](../SKILL.md#confirmation-matrix) in the confirmation matrix.

**Atomicity**
- Apply the matrix to each delete; these are separate gates, not a batch.
- Read targets and list linked tasks/stories first.
- Delete task, then story, then epic; do not rely on cascade.
- Require `result:[]` after each delete; an empty body alone is not proof.

```text
DeleteRecord {"tableType":"m2m_story_dependencies","sysid":"<dependency_sys_id>"}
GetRecords {"tableType":"m2m_story_dependencies","sysparm_query":"sys_id=<dependency_sys_id>","sysparm_fields":"sys_id","sysparm_limit":1}
DeleteRecord {"tableType":"rm_scrum_task","sysid":"<task_sys_id>"}
GetRecords {"tableType":"rm_scrum_task","sysparm_query":"sys_id=<task_sys_id>","sysparm_fields":"sys_id","sysparm_limit":1}
DeleteRecord {"tableType":"rm_story","sysid":"<story_sys_id>"}
GetRecords {"tableType":"rm_story","sysparm_query":"sys_id=<story_sys_id>","sysparm_fields":"sys_id","sysparm_limit":1}
DeleteRecord {"tableType":"rm_epic","sysid":"<epic_sys_id>"}
GetRecords {"tableType":"rm_epic","sysparm_query":"sys_id=<epic_sys_id>","sysparm_fields":"sys_id","sysparm_limit":1}
```
- **Missing id:** Deleting a nonexistent id returns `No Record found` with HTTP 200.
