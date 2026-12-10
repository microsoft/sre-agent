# Change (approvals read-only)

Change management controls production changes, such as deployments, configuration changes, and patches.
Teams use change requests (CHG) to plan, assess risk, obtain approval, schedule work, implement changes, and record outcomes.
This reduces outage risk from untracked changes and keeps an audit trail.
This exposes change plans, tasks, states, and approvals (read-only).
Pick this for controlled production work; use [cmdb.md](cmdb.md) to find affected configuration items (CIs).

Prereq: tools `GetRecord`, `GetRecords`, `CreateRecord`, `UpdateRecord` must be visible. Any missing: load [setup.md](setup.md).

Use the [confirmation matrix](../SKILL.md#confirmation-matrix) for writes.

## Fields

- Recipe field lists are a subset; instances can add custom fields.
- Verify `change_request`, `change_task`, and approval fields with [Field check](../SKILL.md#field-check): query `sys_dictionary` for the table, then parent tables (including `task`); use [generic-tables.md](generic-tables.md#exact-calls).
- Read a sample without `sysparm_fields` only to inspect keys; never print it.
- Check fields before writing. Never select credential fields.

## Read and create

```text
GetRecords {"tableType":"change_request","sysparm_query":"number=<CHG_number>","sysparm_limit":2,"sysparm_fields":"sys_id,number,type,state,short_description,approval"}
GetRecord {"tableType":"change_request","sysid":"<change_sys_id>","sysparm_fields":"sys_id,number,type,state,short_description,approval"}
GetRecords {"tableType":"change_request","sysparm_query":"active=true^ORDERBYsys_id","sysparm_limit":50,"sysparm_offset":0,"sysparm_fields":"sys_id,number,state,short_description"}
GetRecords {"tableType":"change_request","sysparm_query":"short_descriptionLIKE<text>","sysparm_fields":"sys_id,number,short_description","sysparm_limit":50}
GetRecords {"tableType":"sys_choice","sysparm_query":"name=change_request^element=type^inactive=false","sysparm_fields":"value,label","sysparm_limit":50}
CreateRecord {"tableType":"change_request","body":{"short_description":"<summary>","type":"normal","state":"-5"}}
UpdateRecord {"tableType":"change_request","sysid":"<change_sys_id>","body":{"description":"<details>","implementation_plan":"<plan>","backout_plan":"<backout>","test_plan":"<tests>"}}
```

**Atomicity**

- Read the change type and its state choices before planning a transition.
- Use one step per call, not a batch.
- Read before and after each write.
- Read back the created record before using its sys_id.

## Change tasks

```text
GetRecords {"tableType":"change_task","sysparm_query":"change_request=<change_sys_id>","sysparm_fields":"sys_id,number,state,short_description,change_request","sysparm_limit":50}
CreateRecord {"tableType":"change_task","body":{"change_request":"<change_sys_id>","short_description":"<task_summary>","state":"1"}}
UpdateRecord {"tableType":"change_task","sysid":"<change_task_sys_id>","body":{"state":"2"}}
GetRecord {"tableType":"change_task","sysid":"<change_task_sys_id>","sysparm_fields":"sys_id,number,change_request,state"}
```

- **Task choices:** `1` Open; `2` In Progress; `3` Closed; `4` Canceled; `-5` Pending.

## Change states

| Value | Label |
|---|---|
| `-5` | New |
| `-4` | Assess |
| `-3` | Authorize |
| `-2` | Scheduled |
| `-1` | Implement |
| `0` | Review |
| `3` | Closed |
| `4` | Canceled |

```text
# New to Assess
UpdateRecord {"tableType":"change_request","sysid":"<change_sys_id>","body":{"state":"-4","assignment_group":"<group_sys_id>"}}
# Scheduled to Implement
UpdateRecord {"tableType":"change_request","sysid":"<change_sys_id>","body":{"state":"-1"}}
# Implement to Review
UpdateRecord {"tableType":"change_request","sysid":"<change_sys_id>","body":{"state":"0"}}
# Close a task
UpdateRecord {"tableType":"change_task","sysid":"<change_task_sys_id>","body":{"state":"3"}}
# Cancel a task instead
UpdateRecord {"tableType":"change_task","sysid":"<change_task_sys_id>","body":{"state":"4"}}
# Review to Closed
UpdateRecord {"tableType":"change_request","sysid":"<change_sys_id>","body":{"state":"3","close_code":"successful","close_notes":"<closure_notes>"}}
# Cancel from New, Assess, or Authorize
UpdateRecord {"tableType":"change_request","sysid":"<change_sys_id>","body":{"state":"4"}}
```

- **Normal path:** `-5 -> -4 -> -3 -> -2 -> -1 -> 0 -> 3`.
- **Missing group:** `Change Model: Check State Transition` aborts without naming the field.
- **Assignment:** Any `assigned_to` must be a group member.
- **Nonmember:** A combined group/nonmember update causes `Abort changes on group`.
- **Open task:** `Check open change_tasks` aborts closure.
- **Missing close code:** The error can be only `Change Model: Check State Transition`.
- **Cancel:** `4` from New, Assess, or Authorize sets `active=false`.
- **Other cancel states:** Check the current type and transition rules before cancellation.
- **Approval field:** Do not set `approval` on a change.

**Atomicity**

- Human approvals advance Assess to Authorize to Scheduled (`-4 -> -3 -> -2`); never force these transitions.
- Verify the group before assignment.
- Set `assignment_group` before or in the New-to-Assess update.
- Close or cancel all `change_task` rows (`3` or `4`) before closing the change.
- Send close code and notes with closure.
- Report business-rule failures and stop; never force a state.

## Approvals (read-only)

**Approvals are human-only**

- Never set `approval` or `sysapproval_approver.state`.
- Never create, edit, or delete approval rows, on any table.
- If asked to approve or reject, decline. Tell the user to decide in ServiceNow, even with permission.
- Show the approval number, approver, and change number. If no approval number exists, show its sys_id.
- Do not force transitions that need approvals.

```text
GetRecords {"tableType":"sysapproval_approver","sysparm_query":"sysapproval=<change_sys_id>^state=requested","sysparm_fields":"sys_id,sysapproval,approver,state","sysparm_limit":50}
GetRecords {"tableType":"sysapproval_approver","sysparm_query":"approver=<user_sys_id>","sysparm_fields":"sys_id,sysapproval,approver,state","sysparm_limit":50}
GetRecord {"tableType":"sysapproval_approver","sysid":"<approval_sys_id>","sysparm_fields":"sys_id,sysapproval,approver,state"}
```

- **Missing approvals:** Do not create approval rows.
- **Mixed Assess decisions:** One approved and one rejected row still advance to Authorize (`-3`), with approval `requested`.
- **New approvals:** New requested rows can appear.
- **CAB approval:** Approving the CAB approver advances Authorize to Scheduled.
- **Change approval:** CAB approval sets it to `approved`.
- **Sibling rows:** They can become `not_required`.
- **Both Assess rows rejected:** The change returns New (`-5`), approval `rejected`, not Canceled.

| Step | Inputs required | Outputs produced |
|---|---|---|
| Find change | CHG number | Change sys_id |
| Find approvals | Change sys_id | Read-only requested rows and approvers |
| Show status | Approval, approver, and change references | Status and details for the human decision |
| Verify | Approval and change sys_ids | Read-only approval status and current change state |
