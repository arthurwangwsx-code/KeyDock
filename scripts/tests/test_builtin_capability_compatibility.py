"""仅使用owned合成配置检查builtin allowlist的版本及范围；不修改配置。"""
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from keydock_common import PipelineError
import configuration_compatibility as compatibility


class BuiltinCapabilityCompatibilityTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="keydock-builtin-reader-")
        self.root = Path(self.temporary.name).resolve() / "SyntheticData"
        self.root.mkdir(mode=0o700)

    def tearDown(self):
        self.temporary.cleanup()

    def write(self, value):
        data = json.dumps(value).encode()
        path = self.root / "configuration.json"
        path.write_bytes(data); path.chmod(0o600)
        return path, data

    def base(self, version):
        value = {"schemaVersion": version, "agents": [{}]}
        if version >= 2:
            value.update(aiModelSettings={}, aiSettingsRevision="00000000-0000-0000-0000-000000000001")
        if version >= 3: value["savedApplicationActions"] = []
        if version >= 4: value["agents"][0]["maxRunTokens"] = None
        if version >= 5: value["agents"][0]["estimatedCostLimit"] = None
        if version >= 6: value["aiImageSettings"] = {"defaults": "automatic", "scenes": {}, "declarations": []}
        if version >= 8: value["agents"][0]["allowedBuiltinCapabilities"] = []
        return value

    def test_legacy_headers_reject_even_empty_or_null_allowlists_without_changing_bytes(self):
        reference = {"toolID": "keydock.text.trim", "toolVersion": 1}
        for version in range(1, 8):
            baseline = self.base(version)
            self.write(baseline)
            self.assertEqual(compatibility.probe_configuration(self.root), version)
            for capabilities in ([], None, [reference]):
                value = self.base(version); value["agents"][0]["allowedBuiltinCapabilities"] = capabilities
                path, data = self.write(value)
                with self.subTest(version=version, value=capabilities), self.assertRaises(PipelineError):
                    compatibility.probe_configuration(self.root)
                self.assertEqual(path.read_bytes(), data)

    def test_current_header_validates_reference_shape_uniqueness_and_total_budget(self):
        reference = {"toolID": "keydock.text.trim", "toolVersion": 1}
        for capabilities in ([], [reference], [{"toolID": f"synthetic.text.{i}", "toolVersion": 1} for i in range(16)]):
            value = self.base(8); value["agents"][0]["allowedBuiltinCapabilities"] = capabilities
            path, data = self.write(value)
            self.assertEqual(compatibility.probe_configuration(self.root), 8)
            self.assertEqual(path.read_bytes(), data)
        invalid = [None, {}, [reference, reference], [dict(reference, toolVersion=True)], [dict(reference, toolVersion=0)],
                   [dict(reference, toolVersion=2**63)], [dict(reference, toolID="undotted")], [dict(reference, toolID="synthetic.bad@id")],
                   [dict(reference, extra=True)], [{"toolID": f"synthetic.text.{i}", "toolVersion": 1} for i in range(17)]]
        for capabilities in invalid:
            value = self.base(8); value["agents"][0]["allowedBuiltinCapabilities"] = capabilities
            path, data = self.write(value)
            with self.subTest(value=capabilities), self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
            self.assertEqual(path.read_bytes(), data)
        value = self.base(8); value["agents"][0].pop("allowedBuiltinCapabilities")
        self.write(value)
        with self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
        value = self.base(8)
        value["agents"][0].update(allowedBuiltinCapabilities=[reference],
            allowedCommandIDs=[f"00000000-0000-0000-0000-{i:012x}" for i in range(32)],
            allowedMCPToolNames=[f"synthetic_mcp_{i}" for i in range(30)])
        self.write(value)
        self.assertEqual(compatibility.probe_configuration(self.root), 8)
        value["agents"][0]["allowedMCPToolNames"].append("synthetic_mcp_31")
        path, data = self.write(value)
        with self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
        self.assertEqual(path.read_bytes(), data)


if __name__ == "__main__":
    unittest.main()
