"""Offline regression checks with invented device data, no Xcode or USB required."""
from contextlib import redirect_stderr, redirect_stdout
from copy import deepcopy
import importlib.util
from io import StringIO
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "tools/check-skydive-device.py"
spec = importlib.util.spec_from_file_location("diagnose", SCRIPT)
diag = importlib.util.module_from_spec(spec)
spec.loader.exec_module(diag)


class Checks(unittest.TestCase):
    def setUp(self):
        self.phone = {
            "identifier": "fixture-private-id", "name": "fixture-private-name",
            "hardwareProperties": {"deviceType": "iPhone", "reality": "physical"},
            "connectionProperties": {"transportType": "wired", "pairingState": "paired", "tunnelState": "connected"},
            "deviceProperties": {"developerModeStatus": "enabled", "ddiServicesAvailable": True},
            "properties": {"state": {"developerModeStatus": {"enabled": {"mode": 1}}}}
        }
        self.meta = {"contentIsCompatible": True, "isUsable": True}
        self.rows = [self.phone]
        self.fail_at = ""
        self.calls = []
        self.replies = {}
        self.commands = []
        self.outcome = "success"

    def fake(self, args, **kwargs):
        key = args[1] if "xcodebuild" in args[0] else args[3] if args[2] == "list" else args[4]
        self.calls.append(key)
        self.commands.append(args)
        if self.fail_at in ("timeout", "timeout-" + key):
            raise subprocess.TimeoutExpired(args, 45, output=b"fixture-private-data")
        if self.fail_at == "os-error":
            raise OSError("fixture-private-error")
        results = {
            "-checkFirstLaunchStatus": {},
            "preferredDDI": {"platforms": {"iOS": [{"ddiMetadata": self.meta}]}},
            "devices": {"devices": self.rows}, "details": self.phone,
            "ddiServices": {"ddiMetadata": {"platform": "iOS"}}
        }
        result = self.replies.get(key, results[key])
        output = json.dumps({"result": result, "info": {"outcome": self.outcome}}).encode()
        if self.fail_at == "bad-json":
            output = b"fixture-private-data"
        return subprocess.CompletedProcess(args, 69 if key == self.fail_at else 0, output, b"fixture-private-error")

    def check(self, expected=1, host=False):
        capture = StringIO()
        with patch.object(diag, "toolchain", return_value={}), \
             patch.object(diag.subprocess, "run", side_effect=self.fake), \
             redirect_stdout(capture), redirect_stderr(capture):
            rc = diag.main(host)
        self.assertEqual(rc, expected, capture.getvalue())
        self.assertNotIn("fixture-private", capture.getvalue())
        if expected:
            self.assertIn("待确认", capture.getvalue())
        return capture.getvalue()

    def test_mixed_schema(self):
        self.check(0)
        self.assertEqual(self.calls[-1], "ddiServices")

    def test_legacy(self):
        self.phone.pop("properties")
        self.check(0)

    def test_new_only_known_keys(self):
        p = self.phone["properties"]
        p["connection"] = self.phone.pop("connectionProperties")
        p["hardware"] = self.phone.pop("hardwareProperties")
        p["state"]["ddiServicesAvailable"] = True
        self.phone.pop("deviceProperties")
        self.check(0)

    def test_conflict(self):
        self.phone["properties"]["state"]["developerModeStatus"] = {"disabled": {}}
        self.check()
        self.assertNotIn("ddiServices", self.calls)

    def test_host_only(self):
        self.check(0, host=True)
        self.assertNotIn("devices", self.calls)

    def test_missing(self):
        self.rows = []
        self.check()

    def test_duplicate(self):
        self.rows.append(dict(self.phone, identifier="fixture-private-other"))
        self.assertIn("多台", self.check())
        self.assertNotIn("details", self.calls)

    def test_wireless(self):
        self.phone["connectionProperties"]["transportType"] = "localNetwork"
        self.check()

    def test_missing_field(self):
        del self.phone["connectionProperties"]["tunnelState"]
        self.check()

    def test_incompatible(self):
        self.meta["contentIsCompatible"] = False
        self.check()
        self.assertNotIn("devices", self.calls)

    def test_unavailable(self):
        self.phone["deviceProperties"]["ddiServicesAvailable"] = False
        self.check()
        self.assertNotIn("ddiServices", self.calls)

    def test_failed_query(self):
        self.fail_at = "ddiServices"
        self.check()

    def test_init(self):
        self.fail_at = "-checkFirstLaunchStatus"
        self.assertIn("69", self.check())
        self.assertEqual(len(self.calls), 1)

    def test_timeout(self):
        self.fail_at = "timeout"
        self.check()

    def test_malformed(self):
        self.fail_at = "bad-json"
        self.check()

    def test_unsupported_platform(self):
        with patch.object(diag.sys, "platform", "linux"), patch.object(diag.subprocess, "run") as run:
            with self.assertRaises(diag.Pending):
                diag.toolchain()
            run.assert_not_called()

    def test_disabled_is_consistent_but_not_ready(self):
        self.phone["deviceProperties"]["developerModeStatus"] = "disabled"
        self.phone["properties"]["state"]["developerModeStatus"] = {"disabled": {}}
        self.assertEqual(diag.field(self.phone, "developerModeStatus"), "disabled")
        self.assertIn("待确认  开发者模式", self.check())
        self.assertNotIn("ddiServices", self.calls)

    def test_ambiguous_developer_tag(self):
        self.phone["properties"]["state"]["developerModeStatus"] = {"enabled": {}, "disabled": {}}
        self.check()
        self.assertNotIn("ddiServices", self.calls)

    def test_boolean_cannot_be_substituted_by_integer(self):
        self.phone["properties"]["state"]["ddiServicesAvailable"] = 1
        self.check()
        self.assertNotIn("ddiServices", self.calls)

    def test_one_compatible_and_another_usable_is_insufficient(self):
        self.replies["preferredDDI"] = {"platforms": {"iOS": [
            {"ddiMetadata": dict(self.meta, isUsable=False)},
            {"ddiMetadata": dict(self.meta, contentIsCompatible=False)}
        ]}}
        self.check()
        self.assertNotIn("devices", self.calls)

    def test_host_accepts_single_valid_record_only_queries_host(self):
        self.replies["preferredDDI"] = {"platforms": {"iOS": self.meta}}
        self.check(0, host=True)
        self.assertEqual(self.calls, ["-checkFirstLaunchStatus", "preferredDDI"])

    def test_missing_ios_image(self):
        self.replies["preferredDDI"] = {"platforms": {"macOS": self.meta}}
        self.check()
        self.assertNotIn("devices", self.calls)

    def test_invalid_ios_metadata(self):
        self.replies["preferredDDI"] = {"platforms": {"iOS": [{"ddiMetadata": None}]}}
        self.check()
        self.assertNotIn("devices", self.calls)

    def test_wireless_only_never_queries_details(self):
        self.phone["connectionProperties"]["transportType"] = "wireless"
        self.assertIn("无线", self.check())
        self.assertNotIn("details", self.calls)

    def test_unknown_candidate_among_known_devices(self):
        self.rows.append({"identifier": "fixture-private-unknown"})
        self.check()
        self.assertNotIn("details", self.calls)

    def test_simulator_and_wireless_do_not_preempt_wired(self):
        wireless = deepcopy(self.phone)
        wireless["identifier"] = "fixture-private-other"
        wireless["connectionProperties"]["transportType"] = "localNetwork"
        self.rows[:0] = [wireless, {"hardwareProperties": {"reality": "simulator"}}]
        self.check(0)
        self.assertEqual(self.calls, ["-checkFirstLaunchStatus", "preferredDDI", "devices", "details", "ddiServices"])
        for command in self.commands[-2:]:
            self.assertEqual(command[5:7], ["--device", self.phone["identifier"]])
        for command in self.commands[1:]:
            self.assertEqual(command[-4:], ["--timeout", "30", "--json-output", "-"])

    def test_unknown_tag_payload_is_pending(self):
        self.phone["properties"]["state"]["developerModeStatus"] = {"enabled": False}
        self.check()
        self.assertNotIn("ddiServices", self.calls)

    def test_invalid_device_list(self):
        self.replies["devices"] = {"devices": [None]}
        self.check()
        self.assertNotIn("details", self.calls)

    def test_device_changed_after_enumeration(self):
        self.replies["details"] = dict(self.phone, identifier="fixture-private-other")
        self.check()
        self.assertNotIn("ddiServices", self.calls)

    def test_invalid_identifier(self):
        self.phone["identifier"] = "--fixture-private"
        self.check()
        self.assertNotIn("details", self.calls)

    def test_unpaired_or_tunnel_not_ready(self):
        self.phone["connectionProperties"].update(pairingState="unpaired", tunnelState="disconnected")
        output = self.check()
        self.assertIn("待确认  Mac 信任与配对", output)
        self.assertIn("待确认  Xcode 设备隧道", output)
        self.assertNotIn("ddiServices", self.calls)

    def test_non_object_service_result(self):
        self.replies["ddiServices"] = {"ddiMetadata": "fixture-private-data"}
        self.check()

    def test_phone_metadata_contradicts_availability_flag(self):
        self.replies["ddiServices"] = {"ddiMetadata": {"isUsable": False}}
        self.check()

    def test_failed_outcome_despite_zero_exit(self):
        self.outcome = "fixture-private-failure"
        self.check()
        self.assertNotIn("devices", self.calls)

    def test_details_timeout_hides_command(self):
        self.fail_at = "timeout-details"
        self.assertIn("超时", self.check())
        self.assertNotIn("ddiServices", self.calls)

    def test_execution_error(self):
        self.fail_at = "os-error"
        self.check()
        self.assertEqual(len(self.calls), 1)

    def test_missing_tool(self):
        capture = StringIO()
        selector = subprocess.CompletedProcess([], 0, b"/Library/Developer/CommandLineTools\n", b"")
        with patch.object(diag.sys, "platform", "darwin"), patch.dict(os.environ, {}, clear=True), \
             patch.object(diag.Path, "is_file", return_value=False), \
             patch.object(diag.subprocess, "run", return_value=selector) as run, \
             redirect_stdout(capture):
            self.assertEqual(diag.main(), 1)
            run.assert_called_once_with(["/usr/bin/xcode-select", "-p"], stdin=subprocess.DEVNULL,
                                        capture_output=True, env={}, timeout=45)
        self.assertIn("待确认", capture.getvalue())
        self.assertIn("devicectl", capture.getvalue())

    def test_process_only_xcode_when_clt_selected(self):
        selector = subprocess.CompletedProcess([], 0, b"/Library/Developer/CommandLineTools\n", b"")
        with patch.object(diag.sys, "platform", "darwin"), patch.dict(os.environ, {}, clear=True), \
             patch.object(diag.Path, "is_file", lambda p: str(p).startswith("/Applications/Xcode.app/")), \
             patch.object(diag.subprocess, "run", return_value=selector) as run, redirect_stdout(StringIO()):
            self.assertEqual(diag.toolchain()["DEVELOPER_DIR"], "/Applications/Xcode.app/Contents/Developer")
            self.assertNotIn("DEVELOPER_DIR", os.environ)
            self.assertEqual(run.call_count, 1)
            self.assertEqual(run.call_args.args[0], ["/usr/bin/xcode-select", "-p"])

    def test_explicit_xcode_honored_without_changing_parent(self):
        chosen = "/fixture-private-dir/Other Xcode.app"
        with patch.object(diag.sys, "platform", "darwin"), \
             patch.dict(os.environ, {"DEVELOPER_DIR": chosen}), \
             patch.object(diag.Path, "is_file", return_value=True), \
             patch.object(diag.subprocess, "run") as run, redirect_stdout(StringIO()):
            self.assertEqual(diag.toolchain()["DEVELOPER_DIR"], chosen + "/Contents/Developer")
            self.assertEqual(os.environ["DEVELOPER_DIR"], chosen)
            run.assert_not_called()

    def test_invalid_cli_does_not_echo_arguments(self):
        capture = StringIO()
        with patch.object(diag, "main") as main, redirect_stderr(capture), redirect_stdout(capture):
            with self.assertRaises(SystemExit) as error:
                diag.cli(["--fixture-private"])
            self.assertEqual(error.exception.code, 2)
            main.assert_not_called()
        self.assertNotIn("fixture-private", capture.getvalue())

    def test_agent_and_guide_commands_dispatch_without_device_access(self):
        root = SCRIPT.parents[1]
        for name in ("AGENTS.md", "docs/install.md", "docs/troubleshooting.md", "Start.html"):
            guide = (root / name).read_text(encoding="utf-8")
            commands = re.findall(r"python3 [\w./-]+\.py(?: --[\w-]+)?", guide)
            modes = []
            for command in commands:
                _, script, *args = shlex.split(command)
                self.assertEqual((root / script).resolve(), SCRIPT, name)
                # Parse real commands, never execute text from the documentation.
                with patch.object(diag, "main", return_value=0) as main:
                    self.assertEqual(diag.cli(args), 0)
                    modes.append(main.call_args.args[0])
            self.assertEqual(modes, [True, False], name)

    def test_deployment_files_are_covered_by_manifest(self):
        root = SCRIPT.parents[1]
        files = (root / "SHA256SUMS").read_text(encoding="utf-8").splitlines()
        paths = {line.split("  ", 1)[1] for line in files}
        for path in (SCRIPT, Path(__file__).resolve(), root / "AGENTS.md", root / "Start.html"):
            self.assertIn(path.relative_to(root).as_posix(), paths)


if __name__ == "__main__":
    unittest.main()
