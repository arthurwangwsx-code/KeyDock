"""用独立合成Git历史验证默认master和显式临时分支；不复制工程或创建worktree。"""
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "check-branch-policy.sh"


class BranchPolicyTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="keydock-branch-policy-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.git("init", "--initial-branch=master")
        self.commit("synthetic initial")

    def git(self, *args):
        return subprocess.run(["git", *args], cwd=self.root, check=True, text=True, capture_output=True).stdout

    def commit(self, message):
        self.git("-c", "user.name=KeyDock Synthetic", "-c", "user.email=synthetic@example.invalid",
                 "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null",
                 "commit", "--allow-empty", "-m", message)

    def check(self, *args):
        return subprocess.run([str(SCRIPT), *args], cwd=self.root, text=True, capture_output=True)

    def test_master_is_the_default_and_old_allow_flag_remains_compatible(self):
        for args in [(), ("--allow-master",)]:
            with self.subTest(args=args):
                result = self.check(*args)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("master (default development branch)", result.stdout)

    def test_explicit_named_branch_containing_master_is_accepted(self):
        self.git("switch", "-c", "fix/synthetic-explicit-request")
        self.assertEqual(self.check().returncode, 0)

    def test_invalid_and_detached_branches_are_rejected(self):
        self.git("switch", "-c", "unapproved-name")
        self.assertNotEqual(self.check().returncode, 0)
        self.git("switch", "--detach")
        self.assertNotEqual(self.check().returncode, 0)

    def test_named_branch_that_does_not_contain_master_is_rejected(self):
        self.git("switch", "-c", "feature/synthetic-old-base")
        self.git("switch", "master")
        self.commit("synthetic master advance")
        self.git("switch", "feature/synthetic-old-base")
        result = self.check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("HEAD does not contain master", result.stderr)

    def test_unknown_arguments_are_rejected(self):
        self.assertNotEqual(self.check("--unknown").returncode, 0)
