"""合成系统拒绝、重试和身份漂移；不挂载镜像或操作系统服务。"""
from contextlib import contextmanager
from pathlib import Path
import json
import os
import plistlib
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import dmg_verification as subject
import keydock
from keydock_common import PipelineError


class DeferredDMGTests(unittest.TestCase):
    @contextmanager
    def fixture(self, cleanup="known", mismatch=False, gatekeeper=False):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            image = root / "release.dmg"; image.write_bytes(b"owned synthetic image")
            state = {"attached": False, "mount": None, "image": None, "attachCount": 0,
                     "inspectCount": 0, "gatekeeperCount": 0, "metadata": {}, "detachCount": 0,
                     "readonly": True, "afterInspect": None, "afterDetach": None}
            expected = {"commit": "synthetic-source", "bundle_sha256": "synthetic-bundle"}
            def run(args, capture=False):
                self.assertTrue(capture)
                if args[1] == "attach":
                    self.assertIn("-readonly", args); self.assertIn("-nobrowse", args)
                    state.update(attached=True, mount=Path(args[args.index("-mountpoint") + 1]),
                                 image=str(args[-1]), attachCount=state["attachCount"] + 1)
                    return ""
                if args[1] == "info":
                    info = {"image-path": state["image"], "owner-uid": os.getuid(), "writeable": False,
                            "system-entities": [{"mount-point": str(state["mount"]), "dev-entry": "/dev/disk999s1"}]}
                    info.update(state["metadata"])
                    return plistlib.dumps({"images": [info] if state["attached"] else []}).decode()
                self.assertEqual(str(args[0]), "/usr/sbin/spctl")
                state["gatekeeperCount"] += 1
                if gatekeeper: raise PipelineError("synthetic Gatekeeper failure")
                return ""
            def inspect(path):
                state["inspectCount"] += 1
                if state["afterInspect"]: state["afterInspect"]()
                return {**expected, "commit": "mismatch"} if mismatch else expected
            def compare(actual, wanted):
                if actual != wanted: raise PipelineError("synthetic payload mismatch")
            def detach(args, **kwargs):
                self.assertEqual(args, ["/usr/bin/hdiutil", "detach", state["mount"]])
                self.assertEqual(kwargs["timeout"], 60)
                state["detachCount"] += 1
                if state["afterDetach"]: state["afterDetach"]()
                if cleanup == "timeout": raise subprocess.TimeoutExpired(args, 60)
                if cleanup == "complete": state["attached"] = False
                reason = "Simulators are still shutting down. CoreDeviceService" if cleanup == "known" else "unknown system rejection"
                return subprocess.CompletedProcess(args, 0 if cleanup == "complete" else 2, stdout="", stderr=reason)
            def verify():
                return subject.verify(image, expected, root / "cache", root / "receipts", inspect, compare, run)
            with patch.object(Path, "is_mount", lambda p: state["attached"] and p == state["mount"]), \
                 patch.object(subject.os, "statvfs", side_effect=lambda p: SimpleNamespace(f_flag=os.ST_RDONLY if state["readonly"] else 0)), \
                 patch.object(subject.subprocess, "run", side_effect=detach):
                yield SimpleNamespace(root=root, image=image, state=state, verify=verify)

    def test_known_dissent_retains_copy_and_rechecks_same_mount_without_another_attach(self):
        with self.fixture() as f:
            first = f.verify(); second = f.verify()
            self.assertEqual(first["verification"], "PASS")
            self.assertEqual(second["cleanup"]["state"], "pending-os-dissent")
            self.assertEqual(f.state["attachCount"], 1)
            self.assertEqual(f.state["inspectCount"], 2)
            self.assertEqual(f.state["gatekeeperCount"], 2)
            self.assertEqual(len(list((f.root / "receipts").glob("*.json"))), 2)
            self.assertEqual(Path(second["image"]["path"]).read_bytes(), f.image.read_bytes())

    def test_normal_cleanup_is_complete_and_does_not_remove_original_or_cached_input(self):
        with self.fixture(cleanup="complete") as f:
            r = f.verify()
            self.assertEqual(r["cleanup"]["state"], "complete")
            self.assertFalse(f.state["attached"])
            self.assertTrue(f.image.exists()); self.assertTrue(Path(r["image"]["path"]).exists())

    def test_payload_failure_is_preserved_with_system_dissent(self):
        with self.fixture(mismatch=True) as f:
            with self.assertRaisesRegex(PipelineError, "payload mismatch.*CoreDeviceService"): f.verify()
            receipt = json.loads(next((f.root / "receipts").glob("*.json")).read_text())
            self.assertEqual(receipt["verification"], "FAIL")
            self.assertEqual(receipt["cleanup"]["state"], "pending-os-dissent")
            self.assertEqual(f.state["gatekeeperCount"], 0)

    def test_gatekeeper_failure_never_becomes_verified(self):
        with self.fixture(gatekeeper=True) as f:
            with self.assertRaisesRegex(PipelineError, "Gatekeeper failure"): f.verify()

    def test_unknown_dissent_and_timeout_still_stop(self):
        for cleanup in ("unknown", "timeout"):
            with self.subTest(cleanup=cleanup), self.fixture(cleanup=cleanup) as f:
                with self.assertRaises(PipelineError): f.verify()
                receipt = json.loads(next((f.root / "receipts").glob("*.json")).read_text())
                self.assertEqual(receipt["cleanup"]["state"], "failed")

    def test_source_mutation_during_validation_or_cleanup_stops(self):
        for phase in ("afterInspect", "afterDetach"):
            with self.subTest(phase=phase), self.fixture() as f:
                f.state[phase] = lambda: f.image.write_bytes(b"changed source")
                with self.assertRaisesRegex(PipelineError, "image changed"): f.verify()

    def test_cached_inode_rebinding_or_symlink_stops_before_reuse(self):
        for link in (False, True):
            with self.subTest(link=link), self.fixture() as f:
                r = f.verify(); cached = Path(r["image"]["path"])
                cached.rename(cached.with_suffix(".retained"))
                if link: cached.symlink_to(f.image)
                else: cached.write_bytes(f.image.read_bytes())
                with self.assertRaises(PipelineError): f.verify()
                self.assertEqual(f.state["attachCount"], 1)
                self.assertEqual(f.state["inspectCount"], 1)

    def test_foreign_owner_writable_or_rebound_mount_and_ambiguous_devices_stop(self):
        cases = [{"owner-uid": os.getuid() + 1}, {"writeable": True},
                 {"system-entities": [{"mount-point": "/unrelated", "dev-entry": "/dev/disk999s1"}]},
                 {"system-entities": [{"mount-point": "/other-a", "dev-entry": "/dev/disk999s1"},
                                      {"mount-point": "/other-b", "dev-entry": "/dev/disk999s2"}]}]
        for value in cases:
            with self.subTest(value=value), self.fixture() as f:
                f.verify(); f.state["metadata"] = value
                with self.assertRaises(PipelineError): f.verify()
                self.assertEqual(f.state["inspectCount"], 1)
                self.assertEqual(f.state["detachCount"], 1)

    def test_filesystem_readonly_flag_is_required(self):
        with self.fixture() as f:
            f.verify(); f.state["readonly"] = False
            with self.assertRaises(PipelineError): f.verify()
            self.assertEqual(f.state["inspectCount"], 1)

    def test_future_receipt_and_missing_registered_input_stop(self):
        for missing in (False, True):
            with self.subTest(missing=missing), self.fixture() as f:
                r = f.verify(); cached = Path(r["image"]["path"])
                if missing: cached.unlink()
                else: (cached.parent / "input.json").write_text('{"schemaVersion":999}')
                with self.assertRaises(PipelineError): f.verify()
                self.assertEqual(f.state["inspectCount"], 1)

    def test_cache_directory_symlink_is_rejected(self):
        with self.fixture() as f:
            (f.root / "cache").symlink_to(f.root, target_is_directory=True)
            with self.assertRaises(OSError): f.verify()
            self.assertEqual(f.state["attachCount"], 0)

    def test_deferred_publication_requires_exact_manifest_before_any_os_checks(self):
        manifest = {"assets": [{"name": "synthetic.dmg", "sha256": "expected", "bytes": 9}]}
        with patch.object(subject.delivery, "file_record", return_value={"sha256": "other", "bytes": 9}), \
             patch.object(keydock, "run") as command:
            with self.assertRaisesRegex(PipelineError, "exact release manifest"):
                keydock.verify_dmg(Path("/synthetic"), manifest, expected_app={}, defer_cleanup=True)
            command.assert_not_called()

    def test_publication_rejects_source_change_after_crypto_checks_and_install_defaults_strict(self):
        manifest = {"assets": [{"name": "synthetic.dmg", "sha256": "expected", "bytes": 9}]}
        details = subprocess.CompletedProcess([], 0, stderr="Authority=Developer ID Application: Synthetic\nTeamIdentifier=" + keydock.CONFIG["teamID"] + "\n")
        with patch.object(subject.delivery, "file_record", side_effect=[{"sha256": "expected", "bytes": 9}, {"sha256": "changed", "bytes": 9}]), \
             patch.object(keydock, "run"), patch.object(keydock.subprocess, "run", return_value=details), \
             patch.object(keydock, "verify_dmg_contents") as contents:
            with self.assertRaisesRegex(PipelineError, "changed during signature"):
                keydock.verify_dmg(Path("/synthetic"), manifest, expected_app={}, defer_cleanup=True)
            contents.assert_called_once_with(Path("/synthetic/synthetic.dmg"), {}, defer_cleanup=True)
        with patch.object(keydock, "run"), patch.object(keydock.subprocess, "run", return_value=details), \
             patch.object(keydock, "verify_dmg_contents") as contents:
            keydock.verify_dmg(Path("/synthetic"), manifest, expected_app={})
            contents.assert_called_once_with(Path("/synthetic/synthetic.dmg"), {}, defer_cleanup=False)


if __name__ == "__main__": unittest.main()
