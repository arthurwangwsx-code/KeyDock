"""只读校验卷的合成故障；不挂载镜像，也不接触系统服务。"""
from contextlib import contextmanager
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import keydock
from keydock_common import PipelineError


class DMGVerificationCleanupTests(unittest.TestCase):
    @contextmanager
    def verification(self, detach_code=0, mismatch=False):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            directory = root / "owned"; directory.mkdir()
            sentinel = root / "unrelated"; sentinel.write_text("preserve")
            mount = directory / "volume"
            expected = {name: "synthetic" for name in (
                "bundle_id", "profile", "safe_smoke", "source_dirty", "commit", "release_version",
                "build_number", "architecture", "qualification_sha256", "bundle_sha256",
                "binary_sha256", "code_signature", "notarized", "data_compatibility")}
            actual = {**expected, "commit": "different"} if mismatch else expected
            attached = plistlib.dumps({"system-entities": [
                {"mount-point": str(mount), "dev-entry": "/dev/disk999s1"}]}).decode()
            detached = subprocess.CompletedProcess([], detach_code, stdout="", stderr=(
                "Unmount dissented by CoreDeviceService: Simulators are still shutting down."
                if detach_code else ""))
            # 模拟系统挂载状态；失败时卷继续存在，成功时正常卸载。
            mounted = [True, True] if detach_code else [True, True, False]
            with patch.object(keydock.tempfile, "mkdtemp", return_value=str(directory)), \
                 patch.object(Path, "is_mount", side_effect=mounted), \
                 patch.object(keydock, "run", side_effect=[attached, ""]) as command, \
                 patch.object(keydock, "inspect_app", return_value=actual), \
                 patch.object(keydock.subprocess, "run", return_value=detached) as detach:
                yield directory, mount, sentinel, expected, command, detach

    def test_system_dissent_is_visible_and_owned_volume_is_retained(self):
        with self.verification(detach_code=2) as (directory, mount, sentinel, expected, command, detach):
            with self.assertRaisesRegex(PipelineError, "CoreDeviceService"):
                keydock.verify_dmg_contents(Path("synthetic.dmg"), expected)
            self.assertTrue(mount.is_dir())
            self.assertEqual(sentinel.read_text(), "preserve")
            self.assertEqual(detach.call_args.args[0], ["/usr/bin/hdiutil", "detach", mount])
            self.assertEqual(command.call_count, 2)

    def test_cleanup_failure_preserves_payload_mismatch_as_well_as_system_reason(self):
        with self.verification(detach_code=2, mismatch=True) as (_, mount, _, expected, _, _):
            with self.assertRaises(PipelineError) as caught:
                keydock.verify_dmg_contents(Path("synthetic.dmg"), expected)
            self.assertIn("DMG App differs", str(caught.exception))
            self.assertIn("CoreDeviceService", str(caught.exception))
            self.assertTrue(mount.is_dir())

    def test_normal_detach_cleans_only_owned_directory(self):
        with self.verification() as (directory, _, sentinel, expected, _, detach):
            keydock.verify_dmg_contents(Path("synthetic.dmg"), expected)
            self.assertFalse(directory.exists())
            self.assertEqual(sentinel.read_text(), "preserve")
            self.assertEqual(detach.call_count, 1)

    def test_normal_cleanup_does_not_replace_verification_error(self):
        with self.verification(mismatch=True) as (directory, _, _, expected, _, _):
            with self.assertRaisesRegex(PipelineError, "DMG App differs"):
                keydock.verify_dmg_contents(Path("synthetic.dmg"), expected)
            self.assertFalse(directory.exists())


if __name__ == "__main__": unittest.main()
