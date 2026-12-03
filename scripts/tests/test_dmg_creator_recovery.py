"""恢复入口的拒绝和预算合同；不挂载、修复设备或使用签名凭据。"""
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import recover_dmg_creator as recovery
import dmg_metadata_builder as builder
from keydock_common import PipelineError
import release_delivery as delivery

class CreatorRecoveryTests(unittest.TestCase):
    def context(self,root,source=None):
        identity={"commit":"a"*40,"dirty":False}
        config={"version":"0.1.0-alpha.99","buildNumber":"99","teamID":"SYNTHETIC"}
        work=root/".local/pipeline/synthetic/package";delivery.mkdir_durable(work)
        index=root/".local/release-delivery/candidates"/(config["version"]+".json")
        delivery.durable_json(index,{"schemaVersion":1,"source":source or identity,"work":str(work)})
        delivery.durable_json(work/"candidate.json",{"schemaVersion":1,"source":identity,**config})
        return identity,config,work

    def test_registry_source_mismatch_and_override_are_refused_before_app_inspection(self):
        for mismatch in (True,False):
            with self.subTest(mismatch=mismatch),tempfile.TemporaryDirectory() as temp:
                root=Path(temp).resolve();identity,config,work=self.context(root,{"commit":"b"*40,"dirty":False} if mismatch else None)
                with patch.object(recovery.keydock,"ROOT",root),patch.object(recovery.keydock,"CONFIG",config),patch.object(recovery,"source_identity",return_value=identity),patch.object(recovery.keydock,"inspect_app") as inspect:
                    with self.assertRaises(PipelineError):recovery.load_context(None if mismatch else root/"unrelated")
                    inspect.assert_not_called()

    def test_submitted_or_checkpointed_creator_is_never_regenerated(self):
        for marker in ("inputs/notary-dmg.json","creator-file.json"):
            with self.subTest(marker=marker),tempfile.TemporaryDirectory() as temp:
                root=Path(temp).resolve();identity,config,work=self.context(root);p=work/marker;p.parent.mkdir(parents=True,exist_ok=True);p.write_text("preserve")
                with patch.object(recovery.keydock,"ROOT",root),patch.object(recovery.keydock,"CONFIG",config),patch.object(recovery,"source_identity",return_value=identity),patch.object(recovery.keydock.quality,"require_local") as qualify:
                    with self.assertRaises(PipelineError):recovery.load_context()
                    qualify.assert_not_called();self.assertEqual(p.read_text(),"preserve")

    def test_builder_rejects_traversal_bad_digest_or_outside_source_before_native_commands(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp).resolve();source=root/".local/pipeline/run/package/image";delivery.mkdir_durable(source);output=root/".local/pipeline/run/package/recovery"
            with patch.object(builder,"ROOT",root),patch.object(builder.subprocess,"run") as command:
                for name,digest in (("../Other.app","a"*64),("KeyDock.app","bad")):
                    with self.assertRaises(PipelineError):builder.build(source,output,name,digest)
                with self.assertRaises(PipelineError):builder.build(root/"unrelated",output,"KeyDock.app","a"*64)
                command.assert_not_called()

    def test_cli_uses_existing_package4gib_profile_without_compiler_entrypoints(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp).resolve();tool=root/"gate.py";tool.write_text("synthetic")
            command=recovery.gate_command(["--resume-work","synthetic"],tool=tool)
            self.assertEqual(command[command.index("--expected-gib")+1],"4")
            self.assertEqual(command[command.index("--cpu-slots")+1],"2")
            self.assertIn("from recover_dmg_creator import main",command[-3])
            self.assertNotIn("build",command)

if __name__=="__main__":unittest.main()
