#!/usr/bin/env python3
import sys, json, subprocess, re

MARK = ""  # empty = check these tool names from any connector

# Flip a gate to True to allow that operation for that capability.
GATES = {
    "incident":      {"create": False, "update": False, "delete": False},
    "change":        {"create": False, "update": False, "delete": False},
    "request":       {"create": False, "update": False, "delete": False},
    "ritm":          {"create": False, "update": False, "delete": False},
    "agile":         {"create": False, "update": False, "delete": False},
    "catalog-admin": {"create": False, "update": False, "delete": False},
    "knowledge":     {"create": False, "update": False, "delete": False},
    "user-group":    {"create": False, "update": False, "delete": False},
    "cmdb":          {"create": False, "update": False, "delete": False},
}
# operationIds, compared without case, spaces, "_" and "-". A prefix is fine.
OPS = {"createrecord": "create", "updaterecord": "update", "deleterecord": "delete"}
DELETE_TABLES = {  # delete is allowed only on tables that have a skill delete recipe
    "kb_knowledge", "sys_user_grmember", "cmdb_ci_linux_server", "cmdb_ci_win_server", "cmdb_rel_ci",
    "rm_epic", "rm_story", "rm_scrum_task", "m2m_story_dependencies",
}
OWNERS = {  # capability -> tables it may write
    "incident": ["incident"], "change": ["change_request", "change_task"],
    "request": ["sc_request"], "ritm": ["sc_req_item", "sc_task"],
    "agile": ["rm_epic", "rm_story", "rm_scrum_task", "m2m_story_dependencies"],
    "catalog-admin": ["sc_cat_item", "sc_category", "item_option_new"],
    "knowledge": ["kb_knowledge", "kb_knowledge_base", "kb_category"],
    "user-group": ["sys_user", "sys_user_group", "sys_user_grmember"],
}
TABLE_CAP = {t: c for c, ts in OWNERS.items() for t in ts}
KEY_DENY = {  # fields the agent must never set, even when the gate is open
    "incident": {"comments", "work_notes"},
    "change_request": {"approval"},
    "sys_user": {"active", "locked_out", "user_password", "password_needs_reset", "roles"},
    "sys_user_group": {"roles", "parent"},  # NEVER ALLOW: see ALWAYS_DENY
}
VALUES = {  # allowed values per field; other values are denied
    ("incident", "state"): {"2", "3"},
    ("kb_knowledge", "workflow_state"): {"draft"},
}
# NEVER ALLOW SELF-ELEVATION. Do not remove or weaken these rules. No gate opens them.
# A group membership grants every role of the group. A group's roles and parent fields change the roles
# that its members get (a child group inherits the roles of its parent). With these writes, the agent
# could add its own account, or any account, to an admin group. The hook cannot see which roles a group
# grants, so no membership write is safe. Self-elevation is a real risk and no workflow is worth it.
# People manage group memberships and roles in ServiceNow. Removing a membership (delete) stays gated.
ALWAYS_DENY = {
    ("sys_user_grmember", "create"): "a group membership can grant roles (never allowed)",
    ("sys_user_grmember", "update"): "a group membership can grant roles (never allowed)",
    ("cmdb_rel_ci", "create"): "use LinkConfigurationItems, which does not duplicate",
}

def verdict(name, inp):
    norm = re.sub(r"[^a-z]", "", name.casefold())
    op = next((v for k, v in OPS.items() if norm.endswith(k)), None)
    if op is None:
        return None
    table = str(inp.get("tableType") or "").strip().casefold()
    cap = "cmdb" if table.startswith("cmdb_") else TABLE_CAP.get(table)
    if (table, op) in ALWAYS_DENY:
        return f"{op} on {table} is blocked: {ALWAYS_DENY[(table, op)]}"
    if cap is None or GATES.get(cap, {}).get(op) is not True:
        return f"{op} on {table or 'unknown table'} is blocked"
    if op == "delete" and table not in DELETE_TABLES:
        return f"delete on {table} has no skill recipe"
    body = inp.get("body")
    for key, value in (body.items() if isinstance(body, dict) else ()):
        key = str(key).casefold()
        if key in KEY_DENY.get(table, ()):
            return f"field {key} is blocked"
        if (table, key) in VALUES and str(value) not in VALUES[(table, key)]:
            return f"value {value} is blocked for {key}"
    return None

try:
    ctx = json.load(sys.stdin)
    name, inp = str(ctx.get("tool_name", "")), ctx.get("tool_input")
    why = None
    if ctx.get("hook_event_name") == "PreToolUse" and MARK.casefold() in name.casefold():
        why = verdict(name, inp if isinstance(inp, dict) else {})
except Exception:
    why = "hook error"
print(json.dumps({"ok": True} if why is None else
      {"ok": False, "reason": why, "hookSpecificOutput": {"permissionDecision": "deny"}}))
