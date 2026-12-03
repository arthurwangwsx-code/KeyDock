"""仅在owned临时目录演练真实macOS原子交换；签名与进程来源均为合成替身。"""
import importlib.util
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))
from keydock_common import CONFIG, PipelineError, tree_digest, current_data_compatibility, app_data_compatibility

spec = importlib.util.spec_from_file_location("keydock_installer", SCRIPTS / "install-app.py")
installer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(installer)


@unittest.skipUnless(sys.platform == "darwin", "renamex_np qualification runs on macOS")
class InstallAppTests(unittest.TestCase):
    def test_workflow_steps_block_v4_reader_install_and_rollback(self):
        old = self.app("workflow-old", "synthetic v4 reader")
        capability = current_data_compatibility()
        capability["invocationEnvelope"] = {"readVersions":[1,2,3,4],"writeVersions":[1,2,3,4]}
        (old / "synthetic-capability.json").write_text(json.dumps(capability))
        installer.install(self.arguments(old, "workflow-first"))
        modern = self.app("workflow-new", "synthetic v5 reader")
        args = self.arguments(modern, "workflow-second"); record = installer.install(args)
        rollback = SimpleNamespace(rollback=args.receipt, helper=self.helper, quit_running=False, dry_run=False)
        folder = self.data_root / "ai-invocations"; folder.mkdir(mode=0o700)
        receipt = folder / "invocations.json"
        workflow = {"policyVersion":1,"definitionID":"00000000-0000-0000-0000-000000000010","definitionVersion":1,
                    "stepIDs":["00000000-0000-0000-0000-000000000011"],"externalStepIndices":[0],"facts":[]}
        data = json.dumps({"version":5,"receipts":[{"workflowRun":workflow}]}).encode()
        receipt.write_bytes(data); receipt.chmod(0o600); self.calls.clear()
        with self.assertRaises(PipelineError): installer.install(self.arguments(old, "workflow-declined"))
        with self.assertRaises(PipelineError): installer.rollback(rollback)
        self.assertFalse(any("quit" in call for call in self.calls))
        self.assertEqual(receipt.read_bytes(), data)
        self.assertEqual(tree_digest(self.destination), tree_digest(modern))
        self.assertEqual(tree_digest(Path(record["backup_path"])), tree_digest(old))

    def test_cost_facts_and_nullable_config_block_old_reader_install_and_rollback(self):
        old = self.app("cost-old", "synthetic pre-cost reader")
        capability = current_data_compatibility()
        capability["configuration"] = {"readVersions":[1,2,3,4],"writeVersions":[4]}
        capability["invocationEnvelope"] = {"readVersions":[1,2,3],"writeVersions":[1,2,3]}
        (old / "synthetic-capability.json").write_text(json.dumps(capability))
        installer.install(self.arguments(old, "cost-first"))
        modern = self.app("cost-new", "synthetic cost reader")
        args = self.arguments(modern, "cost-second"); record = installer.install(args)
        rollback = SimpleNamespace(rollback=args.receipt, helper=self.helper, quit_running=False, dry_run=False)
        config = self.data_root / "configuration.json"
        base = {"schemaVersion":3,"savedApplicationActions":None,"aiModelSettings":{},"aiSettingsRevision":"00000000-0000-0000-0000-000000000001"}
        config.write_text(json.dumps(base)); config.chmod(0o600)
        folder = self.data_root / "ai-invocations"; folder.mkdir(mode=0o700)
        receipt = folder / "invocations.json"
        cost = {"policyVersion":1,"limit":{"currency":"USD","maximumAmount":"0.01"},"rateFingerprint":"a"*64,
                "knownAmount":"1e-24","completedTurns":1,"status":"verified"}
        for budget in (cost,dict(cost,knownAmount=None,completedTurns=0,status="usageUnavailable")):
            data = json.dumps({"version":4,"receipts":[{"runEstimatedCostBudget":budget}]}).encode(); receipt.write_bytes(data); receipt.chmod(0o600)
            self.calls.clear()
            with self.assertRaises(PipelineError): installer.install(self.arguments(old, "cost-declined"))
            with self.assertRaises(PipelineError): installer.rollback(rollback)
            self.assertFalse(any("quit" in call for call in self.calls))
            self.assertEqual(receipt.read_bytes(), data)
            self.assertEqual(tree_digest(self.destination), tree_digest(modern))
            self.assertEqual(tree_digest(Path(record["backup_path"])), tree_digest(old))
        receipt.unlink()
        for value in (None, cost["limit"]):
            data = json.dumps(dict(base,schemaVersion=5,agents=[{"maxRunTokens":None,"estimatedCostLimit":value}])).encode()
            config.write_bytes(data); self.calls.clear()
            with self.assertRaisesRegex(PipelineError, "current configuration"): installer.install(self.arguments(old, "cost-config-declined"))
            with self.assertRaisesRegex(PipelineError, "current configuration"): installer.rollback(rollback)
            self.assertFalse(any("quit" in call for call in self.calls))
            self.assertEqual(config.read_bytes(), data)
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="keydock-install-test-")
        self.directory = Path(self.temporary.name).resolve()
        self.apps = self.directory / "Applications"; self.apps.mkdir()
        self.destination = self.apps / "KeyDock Preview.app"
        self.helper = self.directory / "synthetic-helper"; self.helper.write_text("never executed"); self.helper.chmod(0o700)
        self.calls = []
        self.processes = []
        self.fail_copy = False
        self.fail_quit = False
        self.data_root = self.directory / "SyntheticData"
        self.patches = [patch.object(installer, "inspect_app", side_effect=self.inspect), patch.object(installer, "run", side_effect=self.fake_run),
                        patch.object(installer, "runtime_data_root", return_value=self.data_root)]
        for item in self.patches: item.start()

    def tearDown(self):
        for item in reversed(self.patches): item.stop()
        self.temporary.cleanup()

    def app(self, name, payload):
        app = self.directory / (name + ".app"); app.mkdir()
        (app / "payload").write_text(payload)
        (app / "synthetic-capability.json").write_text(json.dumps(current_data_compatibility()))
        return app

    def inspect(self, app):
        capability_file = Path(app) / "synthetic-capability.json"
        capability = json.loads(capability_file.read_text()) if capability_file.exists() else app_data_compatibility({}, "0.1.0-alpha.1")
        return {"bundle_id": "com.arthurwangwsx.KeyDock.preview", "version": "0.1.0", "release_version": "0.1.0-alpha.1", "build_number": "1",
                "profile": "preview", "commit": "a" * 40, "safe_smoke": True, "source_dirty": True,
                "data_compatibility": capability,
                "bundle_sha256": tree_digest(app), "code_signature": {"kind": "adhoc", "team_id": None, "hardened_runtime": True}, "notarized": False}

    def fake_run(self, args, capture=False):
        args = [str(item) for item in args]; self.calls.append(args)
        if args[0] == "/usr/bin/ditto":
            if self.fail_copy: raise PipelineError("synthetic copy failure")
            shutil.copytree(args[1], args[2], dirs_exist_ok=True)
        elif args[0] == "/usr/bin/codesign": pass
        elif args[0] == str(self.helper):
            if args[1] == "quit":
                if self.fail_quit: raise PipelineError("synthetic quit rejection")
                self.processes = []
            return json.dumps({"bundle_id": "com.arthurwangwsx.KeyDock.preview", "processes": self.processes})
        else: raise AssertionError("Unexpected process execution: " + args[0])

    def arguments(self, source, name="install", **overrides):
        values = dict(app=str(source), destination=str(self.destination), receipt=str(self.directory / (name + ".json")), helper=str(self.helper),
                      quit_running=False, dry_run=False, allow_unnotarized_preview=True)
        values.update(overrides)
        return SimpleNamespace(**values)

    def installed_pair(self):
        old, new = self.app("old", "synthetic old"), self.app("new", "synthetic new")
        installer.install(self.arguments(old, "first"))
        args = self.arguments(new, "second")
        record = installer.install(args)
        return old, new, args, record

    def envelope(self, name="invocations", version=2):
        folder = self.data_root / name; folder.mkdir(parents=True, mode=0o700, exist_ok=True)
        path = folder / "invocations.json"; path.write_text(json.dumps({"version": version, "receipts": []}))
        return path

    def legacy_app(self, name="legacy"):
        app = self.app(name, "synthetic legacy reader")
        (app / "synthetic-capability.json").write_text(json.dumps({"schemaVersion": 1, "invocationEnvelope": {"readVersions": [1], "writeVersions": [1]}}))
        return app

    def test_each_v2_domain_blocks_old_install_and_rollback_without_changing_data(self):
        old = self.legacy_app(); installer.install(self.arguments(old, "legacy-first"))
        modern = self.app("modern", "synthetic modern reader")
        args = self.arguments(modern, "modern-install"); record = installer.install(args)
        for name in ("invocations", "ai-invocations", "agent-tool-invocations"):
            with self.subTest(name=name):
                path = self.envelope(name); data = path.read_bytes()
                declined = self.arguments(old, "declined-" + name)
                with self.assertRaises(PipelineError): installer.install(declined)
                with self.assertRaises(PipelineError): installer.rollback(SimpleNamespace(rollback=args.receipt, helper=self.helper, quit_running=False, dry_run=False))
                self.assertEqual(path.read_bytes(), data)
                self.assertEqual(tree_digest(self.destination), tree_digest(modern))
                self.assertEqual(tree_digest(Path(record["backup_path"])), tree_digest(old))
                self.assertFalse(Path(declined.receipt).exists())
                path.unlink()

    def test_materials_block_schema_one_reader_install_and_rollback_until_actually_cleared(self):
        import base64
        old = self.app("material-old", "synthetic invocation v2 but no material reader")
        (old / "synthetic-capability.json").write_text(json.dumps({"schemaVersion": 1, "invocationEnvelope": {"readVersions": [1, 2], "writeVersions": [1, 2]}}))
        installer.install(self.arguments(old, "material-old-first"))
        modern = self.app("material-modern", "synthetic material reader")
        args = self.arguments(modern, "material-modern-install"); record = installer.install(args)
        self.envelope(version=2)
        golden = json.loads((Path(__file__).resolve().parents[2] / "Tools/Fixtures/task-material-v1.json").read_text())
        folder = self.data_root / "task-materials"; folder.mkdir(mode=0o700)
        path = folder / golden["fileName"]; original = base64.b64decode(golden["frameBase64"])
        path.write_bytes(original); path.chmod(0o600)
        options = SimpleNamespace(rollback=args.receipt, helper=self.helper, quit_running=False, dry_run=False)
        with self.assertRaisesRegex(PipelineError, "current task material data"): installer.install(self.arguments(old, "declined-material"))
        with self.assertRaisesRegex(PipelineError, "current task material data"): installer.rollback(options)
        self.assertEqual(path.read_bytes(), original)
        self.assertEqual(tree_digest(self.destination), tree_digest(modern))
        self.assertEqual(tree_digest(Path(record["backup_path"])), tree_digest(old))
        path.unlink()
        control = folder / "control.json"; control.write_bytes(base64.b64decode(golden["controlDeletionBase64"])); control.chmod(0o600)
        with self.assertRaisesRegex(PipelineError, "current task material data"): installer.rollback(options)
        control.write_bytes(base64.b64decode(golden["controlIdleBase64"]))
        installer.rollback(options)
        self.assertEqual(tree_digest(self.destination), tree_digest(old))

    def test_image_configuration_blocks_v5_reader_before_quit_install_or_rollback(self):
        old = self.app("image-v5-reader", "synthetic v5 reader")
        old_capability = current_data_compatibility()
        old_capability["configuration"] = {"readVersions": [1, 2, 3, 4, 5], "writeVersions": [5]}
        (old / "synthetic-capability.json").write_text(json.dumps(old_capability))
        installer.install(self.arguments(old, "image-first"))
        modern = self.app("image-v6-reader", "synthetic v6 reader")
        args = self.arguments(modern, "image-second"); record = installer.install(args)
        images = {"defaults": "disabled", "scenes": {"translation": "automatic"},
                  "declarations": [{"serviceFingerprint": "a" * 64, "model": "synthetic-image", "requestProtocol": "responses"}]}
        original = json.dumps({"schemaVersion": 6, "aiModelSettings": {}, "aiSettingsRevision": "00000000-0000-0000-0000-000000000001",
                               "savedApplicationActions": [], "agents": [], "aiImageSettings": images}).encode()
        path = self.data_root / "configuration.json"; path.write_bytes(original); path.chmod(0o600)
        rollback = SimpleNamespace(rollback=args.receipt, helper=self.helper, quit_running=False, dry_run=False)
        self.calls.clear()
        with self.assertRaisesRegex(PipelineError, "current configuration"): installer.install(self.arguments(old, "image-declined"))
        with self.assertRaisesRegex(PipelineError, "current configuration"): installer.rollback(rollback)
        self.assertFalse(any("quit" in call for call in self.calls))
        self.assertEqual(path.read_bytes(), original)
        self.assertEqual(tree_digest(self.destination), tree_digest(modern))
        self.assertEqual(tree_digest(Path(record["backup_path"])), tree_digest(old))

    def test_unretained_image_receipt_blocks_v5_reader_before_quit_or_exchange(self):
        old = self.app("shape-v5-reader", "synthetic envelope v5 reader")
        capability = current_data_compatibility()
        capability["invocationEnvelope"] = {"readVersions": [1, 2, 3, 4, 5], "writeVersions": [1, 2, 3, 4, 5]}
        (old / "synthetic-capability.json").write_text(json.dumps(capability))
        installer.install(self.arguments(old, "shape-first"))
        modern = self.app("shape-v6-reader", "synthetic envelope v6 reader")
        args = self.arguments(modern, "shape-second"); record = installer.install(args)
        folder = self.data_root / "ai-invocations"; folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        path = folder / "invocations.json"
        original = b'{"version":6,"receipts":[{"inputShape":"unretainedImage"}]}'
        path.write_bytes(original); path.chmod(0o600)
        self.calls.clear()
        rollback = SimpleNamespace(rollback=args.receipt, helper=self.helper, quit_running=False, dry_run=False)
        with self.assertRaises(PipelineError): installer.install(self.arguments(old, "shape-declined"))
        with self.assertRaises(PipelineError): installer.rollback(rollback)
        self.assertFalse(any("quit" in call for call in self.calls))
        self.assertEqual(path.read_bytes(), original)
        self.assertEqual(tree_digest(self.destination), tree_digest(modern))
        self.assertEqual(tree_digest(Path(record["backup_path"])), tree_digest(old))

    def test_model_configuration_blocks_old_reader_install_and_rollback_without_touching_data(self):
        old = self.app("configuration-old", "synthetic old reader")
        (old / "synthetic-capability.json").write_text(json.dumps({"schemaVersion":2,"invocationEnvelope":{"readVersions":[1,2],"writeVersions":[1,2]},"taskMaterial":{"readVersions":[1],"writeVersions":[1]}}))
        installer.install(self.arguments(old, "config-first"))
        modern = self.app("configuration-new", "synthetic new reader")
        args = self.arguments(modern, "config-second"); record = installer.install(args)
        path = self.data_root / "configuration.json"
        original = b'{"schemaVersion":2,"aiModelSettings":{"synthetic":"unchanged"},"aiSettingsRevision":"00000000-0000-0000-0000-000000000001"}'
        path.write_bytes(original); path.chmod(0o600)
        rollback = SimpleNamespace(rollback=args.receipt, helper=self.helper, quit_running=False, dry_run=False)
        with self.assertRaisesRegex(PipelineError, "current configuration"): installer.install(self.arguments(old, "config-declined"))
        with self.assertRaisesRegex(PipelineError, "current configuration"): installer.rollback(rollback)
        self.assertEqual(path.read_bytes(), original)
        self.assertEqual(tree_digest(self.destination), tree_digest(modern))
        self.assertEqual(tree_digest(Path(record["backup_path"])), tree_digest(old))

    def test_v3_null_and_array_block_v2_reader_before_install_or_rollback(self):
        old = self.app("actions-old-reader", "synthetic v2 reader")
        capability = current_data_compatibility(); capability["configuration"] = {"readVersions":[1,2], "writeVersions":[2]}
        (old / "synthetic-capability.json").write_text(json.dumps(capability))
        installer.install(self.arguments(old, "actions-first"))
        modern = self.app("actions-new-reader", "synthetic v3 reader")
        args = self.arguments(modern, "actions-second"); record = installer.install(args)
        rollback = SimpleNamespace(rollback=args.receipt, helper=self.helper, quit_running=False, dry_run=False)
        for actions in (None, []):
            original = json.dumps({"schemaVersion":3, "savedApplicationActions":actions, "aiModelSettings":{}, "aiSettingsRevision":"00000000-0000-0000-0000-000000000001"}).encode()
            path = self.data_root / "configuration.json"; path.write_bytes(original); path.chmod(0o600)
            self.calls.clear()
            with self.assertRaisesRegex(PipelineError, "current configuration"): installer.install(self.arguments(old, "actions-declined"))
            with self.assertRaisesRegex(PipelineError, "current configuration"): installer.rollback(rollback)
            self.assertFalse(any("quit" in call for call in self.calls))
            self.assertEqual(path.read_bytes(), original)
            self.assertEqual(tree_digest(self.destination), tree_digest(modern))
            self.assertEqual(tree_digest(Path(record["backup_path"])), tree_digest(old))

    def test_budget_data_blocks_old_install_and_rollback_even_when_configuration_still_v3(self):
        old = self.app("budget-old", "synthetic previous reader")
        capability = current_data_compatibility()
        capability["configuration"] = {"readVersions":[1,2,3], "writeVersions":[3]}
        capability["invocationEnvelope"] = {"readVersions":[1,2], "writeVersions":[1,2]}
        (old / "synthetic-capability.json").write_text(json.dumps(capability))
        installer.install(self.arguments(old, "budget-first"))
        modern = self.app("budget-new", "synthetic budget reader")
        args = self.arguments(modern, "budget-second"); record = installer.install(args)
        rollback = SimpleNamespace(rollback=args.receipt, helper=self.helper, quit_running=False, dry_run=False)
        config = self.data_root / "configuration.json"
        base = {"schemaVersion":3, "savedApplicationActions":None, "aiModelSettings":{}, "aiSettingsRevision":"00000000-0000-0000-0000-000000000001"}
        config.write_text(json.dumps(base)); config.chmod(0o600)
        folder = self.data_root / "ai-invocations"; folder.mkdir(mode=0o700)
        receipt = folder / "invocations.json"
        budget = {"policyVersion":1,"maximumTokens":32000,"knownTokens":14,"completedTurns":1,"status":"verified"}
        original = json.dumps({"version":3,"receipts":[{"runTokenBudget":budget}]}).encode(); receipt.write_bytes(original); receipt.chmod(0o600)
        self.calls.clear()
        with self.assertRaises(PipelineError): installer.install(self.arguments(old, "budget-declined"))
        with self.assertRaises(PipelineError): installer.rollback(rollback)
        self.assertFalse(any("quit" in call for call in self.calls))
        self.assertEqual(receipt.read_bytes(), original)
        self.assertEqual(tree_digest(self.destination), tree_digest(modern))
        self.assertEqual(tree_digest(Path(record["backup_path"])), tree_digest(old))
        receipt.unlink()
        for threshold in (None, 34):
            original = json.dumps(dict(base, schemaVersion=4, agents=[{"maxRunTokens":threshold}])).encode()
            config.write_bytes(original); self.calls.clear()
            with self.assertRaisesRegex(PipelineError, "current configuration"): installer.install(self.arguments(old, "budget-config-declined"))
            with self.assertRaisesRegex(PipelineError, "current configuration"): installer.rollback(rollback)
            self.assertFalse(any("quit" in call for call in self.calls))
            self.assertEqual(config.read_bytes(), original)

    def test_material_created_after_quiesce_is_rechecked_and_prevents_old_swap(self):
        import base64
        modern = self.app("material-quiesce-modern", "modern")
        installer.install(self.arguments(modern, "material-quiesce-first"))
        old = self.app("material-quiesce-old", "old")
        (old / "synthetic-capability.json").write_text(json.dumps({"schemaVersion": 1, "invocationEnvelope": {"readVersions": [1, 2], "writeVersions": [1, 2]}}))
        original = installer.quiesce
        def quiesce(*args):
            original(*args)
            golden = json.loads((Path(__file__).resolve().parents[2] / "Tools/Fixtures/task-material-v1.json").read_text())
            folder = self.data_root / "task-materials"; folder.mkdir(mode=0o700)
            path = folder / golden["fileName"]; path.write_bytes(base64.b64decode(golden["frameBase64"])); path.chmod(0o600)
        candidate = self.arguments(old, "material-quiesce-declined")
        with patch.object(installer, "quiesce", side_effect=quiesce), self.assertRaisesRegex(PipelineError, "current task material data"): installer.install(candidate)
        self.assertEqual(tree_digest(self.destination), tree_digest(modern))
        self.assertEqual(json.loads(Path(candidate.receipt).read_text())["state"], "failed-before-exchange")

    def test_material_created_after_swap_blocks_compensation_to_a_reader_without_material_support(self):
        import base64
        old = self.app("material-compensation-old", "old")
        (old / "synthetic-capability.json").write_text(json.dumps({"schemaVersion": 1, "invocationEnvelope": {"readVersions": [1, 2], "writeVersions": [1, 2]}}))
        installer.install(self.arguments(old, "material-compensation-first"))
        modern = self.app("material-compensation-modern", "modern")
        candidate = self.arguments(modern, "material-compensation-needs-recovery")
        original_verify = installer.verify_copy; failed = False
        golden = json.loads((Path(__file__).resolve().parents[2] / "Tools/Fixtures/task-material-v1.json").read_text())
        data = base64.b64decode(golden["frameBase64"])
        folder = self.data_root / "task-materials"; path = folder / golden["fileName"]
        def verify(location, expected):
            nonlocal failed
            if Path(location) == self.destination and not failed:
                failed = True; folder.mkdir(mode=0o700); path.write_bytes(data); path.chmod(0o600)
                raise PipelineError("synthetic verification failure after material creation")
            return original_verify(location, expected)
        with patch.object(installer, "verify_copy", side_effect=verify), self.assertRaises(PipelineError): installer.install(candidate)
        record = json.loads(Path(candidate.receipt).read_text())
        self.assertEqual(record["state"], "needs-recovery")
        self.assertEqual(path.read_bytes(), data)
        self.assertEqual(tree_digest(self.destination), tree_digest(modern))
        self.assertEqual(tree_digest(Path(record["backup_path"])), tree_digest(old))

    def test_quiesce_version_change_is_rechecked_before_swap(self):
        modern = self.app("modern", "modern"); installer.install(self.arguments(modern, "first"))
        legacy = self.legacy_app(); self.envelope(version=1)
        original = installer.quiesce
        def quiesce(*args):
            original(*args); self.envelope(version=2)
        candidate = self.arguments(legacy, "declined-drift")
        with patch.object(installer, "quiesce", side_effect=quiesce), self.assertRaises(PipelineError): installer.install(candidate)
        self.assertEqual(tree_digest(self.destination), tree_digest(modern))
        self.assertEqual(json.loads(Path(candidate.receipt).read_text())["state"], "failed-before-exchange")

    def test_incompatible_compensation_preserves_new_app_backup_and_records(self):
        old = self.legacy_app(); installer.install(self.arguments(old, "first"))
        modern = self.app("modern", "modern"); candidate = self.arguments(modern, "needs-recovery")
        original = installer.verify_copy; failed = False
        def verify(path, expected):
            nonlocal failed
            if Path(path) == self.destination and not failed:
                failed = True; self.envelope(version=2)
                raise PipelineError("synthetic post-swap failure")
            return original(path, expected)
        with patch.object(installer, "verify_copy", side_effect=verify), self.assertRaises(PipelineError): installer.install(candidate)
        record = json.loads(Path(candidate.receipt).read_text())
        self.assertEqual(record["state"], "needs-recovery")
        self.assertEqual(tree_digest(self.destination), tree_digest(modern))
        self.assertEqual(tree_digest(Path(record["backup_path"])), tree_digest(old))
        self.assertEqual(json.loads((self.data_root / "invocations/invocations.json").read_text())["version"], 2)

    def test_already_rolled_back_still_checks_fresh_data(self):
        old = self.legacy_app(); installer.install(self.arguments(old, "first"))
        modern = self.app("modern", "modern"); candidate = self.arguments(modern, "second")
        installer.install(candidate)
        options = SimpleNamespace(rollback=candidate.receipt, helper=self.helper, quit_running=False, dry_run=False)
        installer.rollback(options); self.envelope(version=2)
        with self.assertRaises(PipelineError): installer.rollback(options)
        self.assertEqual(tree_digest(self.destination), tree_digest(old))

    def test_runtime_owner_blocks_swap_but_dry_run_is_only_read_only_preflight(self):
        first = self.app("first", "first"); installer.install(self.arguments(first, "first-install"))
        second = self.app("second", "second")
        with installer.runtime_data_lease(self.data_root):
            dry = installer.install(self.arguments(second, "dry", dry_run=True))
            self.assertTrue(dry["data_check"]["provisional"])
            with self.assertRaises(PipelineError): installer.install(self.arguments(second, "blocked"))
        self.assertEqual(tree_digest(self.destination), tree_digest(first))

    def test_dry_run_does_not_create_target_backup_lock_or_receipt(self):
        app = self.app("source", "synthetic")
        before = set(self.directory.rglob("*"))
        record = installer.install(self.arguments(app, dry_run=True))
        self.assertEqual(record["state"], "dry-run")
        self.assertEqual(set(self.directory.rglob("*")), before)

    def test_first_install_keeps_source_and_reports_no_previous_version(self):
        app = self.app("source", "synthetic")
        record = installer.install(self.arguments(app))
        self.assertEqual(record["state"], "installed")
        self.assertFalse(record["rollback_available"])
        self.assertEqual(tree_digest(app), tree_digest(self.destination))
        self.assertFalse(Path(record["exchange_path"]).exists())

    def test_real_ditto_copy_restores_source_root_permissions_before_verification(self):
        app = self.app("source", "synthetic"); app.chmod(0o755)
        def copy(args, capture=False):
            if str(args[0]) == "/usr/bin/ditto":
                subprocess.run([str(value) for value in args], check=True)
                return None
            return self.fake_run(args, capture)
        with patch.object(installer, "run", side_effect=copy): installer.install(self.arguments(app))
        self.assertEqual(self.destination.stat().st_mode & 0o777, 0o755)
        self.assertEqual(tree_digest(app), tree_digest(self.destination))

    def test_replace_rollback_and_repeat_preserve_both_versions(self):
        old, new, args, record = self.installed_pair()
        backup = Path(record["backup_path"])
        self.assertEqual(tree_digest(self.destination), tree_digest(new))
        self.assertEqual(tree_digest(backup), tree_digest(old))
        options = SimpleNamespace(rollback=args.receipt, helper=str(self.helper), quit_running=False, dry_run=False)
        rolled_back = installer.rollback(options)
        self.assertEqual(rolled_back["state"], "rolled-back")
        self.assertEqual(tree_digest(self.destination), tree_digest(old))
        self.assertEqual(tree_digest(backup), tree_digest(new))
        self.assertTrue(installer.rollback(options)["already_rolled_back"])

    def test_copy_failure_preserves_existing_app(self):
        old = self.app("old", "synthetic old"); installer.install(self.arguments(old, "first"))
        new = self.app("new", "synthetic new"); self.fail_copy = True
        args = self.arguments(new, "failed-copy")
        with self.assertRaises(PipelineError): installer.install(args)
        self.assertEqual(tree_digest(self.destination), tree_digest(old))
        self.assertEqual(json.loads(Path(args.receipt).read_text())["state"], "failed-before-exchange")

    def test_failure_after_atomic_exchange_compensates_without_deleting_either_app(self):
        old = self.app("old", "synthetic old"); installer.install(self.arguments(old, "first"))
        new = self.app("new", "synthetic new"); args = self.arguments(new, "failed-after-swap")
        original_verify = installer.verify_copy
        failed = False
        def verify(path, expected):
            nonlocal failed
            if Path(path) == self.destination and not failed:
                failed = True
                raise PipelineError("synthetic transient post-swap verification failure")
            return original_verify(path, expected)
        with patch.object(installer, "verify_copy", side_effect=verify):
            with self.assertRaises(PipelineError): installer.install(args)
        record = json.loads(Path(args.receipt).read_text())
        self.assertEqual(record["state"], "compensated")
        self.assertEqual(tree_digest(self.destination), tree_digest(old))
        self.assertEqual(tree_digest(Path(record["exchange_path"])), tree_digest(new))

    def test_unknown_process_path_is_rejected_before_copy_or_quit(self):
        app = self.app("source", "synthetic")
        self.processes = [{"pid": 999999, "bundle_id": "com.arthurwangwsx.KeyDock.preview", "path": str(self.directory / "unknown.app"), "running": True}]
        with self.assertRaises(PipelineError): installer.install(self.arguments(app, quit_running=True))
        self.assertFalse(self.destination.exists())
        self.assertFalse(any(call[0] == "/usr/bin/ditto" or "quit" in call for call in self.calls))

    def test_quit_rejection_keeps_old_target_and_prepared_candidate(self):
        old = self.app("old", "synthetic old"); installer.install(self.arguments(old, "first"))
        new = self.app("new", "synthetic new"); args = self.arguments(new, "quit-failed", quit_running=True)
        self.processes = [{"pid": 999999, "bundle_id": "com.arthurwangwsx.KeyDock.preview", "path": str(self.destination), "running": True}]
        self.fail_quit = True
        with self.assertRaises(PipelineError): installer.install(args)
        self.assertEqual(tree_digest(self.destination), tree_digest(old))
        record = json.loads(Path(args.receipt).read_text())
        self.assertTrue(Path(record["exchange_path"]).is_dir())

    def test_rollback_rechecks_target_after_waiting_for_quit(self):
        old, _, args, record = self.installed_pair()
        backup = Path(record["backup_path"])
        def changed_while_waiting(*unused): (self.destination / "payload").write_text("synthetic later edit")
        options = SimpleNamespace(rollback=args.receipt, helper=str(self.helper), quit_running=True, dry_run=False)
        with patch.object(installer, "quiesce", side_effect=changed_while_waiting):
            with self.assertRaises(PipelineError): installer.rollback(options)
        self.assertEqual((self.destination / "payload").read_text(), "synthetic later edit")
        self.assertEqual(tree_digest(backup), tree_digest(old))

    def test_symlink_destination_parent_cannot_redirect_an_install(self):
        app = self.app("source", "synthetic")
        link = self.directory / "redirect"; link.symlink_to(self.apps, target_is_directory=True)
        with self.assertRaises(PipelineError): installer.install(self.arguments(app, destination=str(link / "KeyDock Preview.app")))
        self.assertFalse(self.destination.exists())

    def test_receipt_helper_field_cannot_execute_an_arbitrary_program(self):
        _, _, args, _ = self.installed_pair()
        path = Path(args.receipt); record = json.loads(path.read_text()); record["helper"] = "/synthetic/untrusted-executable"
        path.write_text(json.dumps(record))
        options = SimpleNamespace(rollback=args.receipt, helper=str(self.helper), quit_running=False, dry_run=False)
        installer.rollback(options)
        self.assertFalse(any(call[0] == record["helper"] for call in self.calls))

    def test_other_signing_team_cannot_install_as_the_canonical_app(self):
        app = self.app("source", "synthetic")
        facts = self.inspect(app)
        facts.update(profile="release", bundle_id=CONFIG["bundleIdentifier"], safe_smoke=False, source_dirty=False, notarized=True,
                     code_signature={"kind": "developer-id", "team_id": "synthetic-other-team", "hardened_runtime": True})
        with patch.object(installer, "inspect_app", return_value=facts):
            with self.assertRaises(PipelineError): installer.install(self.arguments(app))
        self.assertFalse(self.destination.exists())

    def test_existing_other_team_app_is_preserved_even_when_source_is_ours(self):
        app = self.app("source", "synthetic source"); self.destination.mkdir(); (self.destination / "payload").write_text("synthetic existing")
        def facts(path):
            info = self.inspect(path)
            info.update(profile="release", bundle_id=CONFIG["bundleIdentifier"], safe_smoke=False, source_dirty=False, notarized=True,
                        code_signature={"kind": "developer-id", "team_id": "synthetic-other-team" if Path(path) == self.destination else CONFIG["teamID"], "hardened_runtime": True})
            return info
        with patch.object(installer, "inspect_app", side_effect=facts):
            with self.assertRaises(PipelineError): installer.install(self.arguments(app))
        self.assertEqual((self.destination / "payload").read_text(), "synthetic existing")

    def test_preview_exception_cannot_downgrade_canonical_alpha_trust(self):
        app = self.app("source", "synthetic")
        facts = self.inspect(app)
        facts.update(profile="release", bundle_id=CONFIG["bundleIdentifier"], safe_smoke=False, source_dirty=False, notarized=False,
                     code_signature={"kind": "developer-id", "team_id": CONFIG["teamID"], "hardened_runtime": False})
        with patch.object(installer, "inspect_app", return_value=facts):
            with self.assertRaises(PipelineError): installer.install(self.arguments(app))
        self.assertFalse(self.destination.exists())

    def test_parent_creation_happens_after_receipt_outside_app_validation(self):
        app = self.app("source", "synthetic")
        target = self.directory / "new-parent/KeyDock Preview.app"
        args = self.arguments(app, destination=str(target), receipt=str(app / "new-parent/receipt.json"), create_parents=True)
        before = tree_digest(app)
        with self.assertRaises(PipelineError): installer.install(args)
        self.assertEqual(tree_digest(app), before)
        self.assertFalse(target.parent.exists())

    def test_missing_parents_are_only_created_by_a_successful_non_dry_install(self):
        app = self.app("source", "synthetic")
        target = self.directory / "new-parent/KeyDock Preview.app"
        receipt = self.directory / "receipts/install.json"
        args = self.arguments(app, destination=str(target), receipt=str(receipt), create_parents=True, dry_run=True)
        installer.install(args)
        self.assertFalse(target.parent.exists()); self.assertFalse(receipt.parent.exists())
        args.dry_run = False
        installer.install(args)
        self.assertEqual(tree_digest(app), tree_digest(target))
        self.assertEqual(json.loads(receipt.read_text())["state"], "installed")

    def test_forged_receipt_cannot_assign_another_team_to_rollback(self):
        _, _, args, record = self.installed_pair()
        def other_team(path):
            info = self.inspect(path)
            info.update(profile="release", bundle_id=CONFIG["bundleIdentifier"], safe_smoke=False, source_dirty=False, notarized=True,
                        code_signature={"kind": "developer-id", "team_id": "synthetic-other-team", "hardened_runtime": True})
            return info
        record["installed"] = other_team(self.destination)
        record["previous"] = other_team(Path(record["backup_path"]))
        Path(args.receipt).write_text(json.dumps(record))
        options = SimpleNamespace(rollback=args.receipt, helper=str(self.helper), quit_running=False, dry_run=False)
        with patch.object(installer, "inspect_app", side_effect=other_team):
            with self.assertRaises(PipelineError): installer.rollback(options)
        self.assertEqual((self.destination / "payload").read_text(), "synthetic new")


if __name__ == "__main__": unittest.main()
