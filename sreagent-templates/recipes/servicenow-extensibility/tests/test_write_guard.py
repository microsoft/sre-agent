import contextlib
import io
import json
from pathlib import Path
import runpy
import subprocess
import sys
import unittest
from unittest.mock import patch


HOOK = Path(__file__).resolve().parents[1] / "hooks" / "servicenow_write_guard.py"


class WriteGuardTests(unittest.TestCase):
    def call_hook(self, value):
        result = subprocess.run(
            [sys.executable, str(HOOK)],
            input=value,
            text=True,
            capture_output=True,
            check=True,
        )
        return json.loads(result.stdout)

    def test_generic_writes_are_denied_by_default(self):
        for operation in ("CreateRecord", "UpdateRecord", "DeleteRecord"):
            for table in ("incident", "cmdb_ci_linux_server", "sys_user", "unknown"):
                with self.subTest(operation=operation, table=table):
                    result = self.call_hook(json.dumps({
                        "hook_event_name": "PreToolUse",
                        "tool_name": f"ServiceNow-Extended_service_now_{operation}",
                        "tool_input": {"tableType": table, "body": {"state": "2"}},
                    }))
                    self.assertFalse(result["ok"])
                    self.assertEqual(
                        result["hookSpecificOutput"]["permissionDecision"], "deny"
                    )

    def test_read_is_not_blocked(self):
        self.assertTrue(self.call_hook(json.dumps({
            "hook_event_name": "PreToolUse",
            "tool_name": "ServiceNow-Extended_service_now_GetRecords",
            "tool_input": {"tableType": "incident"},
        }))["ok"])

    def test_malformed_input_fails_closed(self):
        for value in ("not json", "null", "[]"):
            with self.subTest(value=value):
                self.assertFalse(self.call_hook(value)["ok"])

    def test_open_gate_keeps_field_and_privilege_protections(self):
        with patch("sys.stdin", io.StringIO("{}")), contextlib.redirect_stdout(io.StringIO()):
            module = runpy.run_path(str(HOOK))
        module["GATES"]["incident"]["update"] = True
        module["GATES"]["user-group"]["create"] = True
        module["GATES"]["user-group"]["update"] = True
        verdict = module["verdict"]
        self.assertIsNone(verdict("UpdateRecord", {"tableType": "incident", "body": {"state": "2"}}))
        for body in ({"state": "6"}, {"work_notes": "blocked"}, {"COMMENTS": "blocked"}):
            with self.subTest(body=body):
                self.assertIsNotNone(verdict("UpdateRecord", {"tableType": "incident", "body": body}))
        for operation in ("CreateRecord", "UpdateRecord"):
            self.assertIsNotNone(verdict(operation, {"tableType": "sys_user_grmember", "body": {}}))
        self.assertIsNotNone(verdict("UpdateRecord", {"tableType": "sys_user", "body": {"roles": "admin"}}))


if __name__ == "__main__":
    unittest.main()
