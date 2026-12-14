"""仅检查owned合成配置，含实际安装/回退测试使用的reader合同。"""
import os
import json
from pathlib import Path
import tempfile
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from keydock_common import PipelineError, current_data_compatibility, configuration_readers, validate_data_compatibility
import configuration_compatibility as compatibility
from invocation_compatibility import runtime_data_lease


class ConfigurationCompatibilityTests(unittest.TestCase):
    def test_v8_workflow_bindings_require_their_header_and_are_bounded(self):
        base = {"schemaVersion": 8, "aiModelSettings": {}, "aiSettingsRevision": "00000000-0000-0000-0000-000000000001",
                "savedApplicationActions": [], "aiImageSettings": {"defaults": "automatic", "scenes": {}, "declarations": []}, "agents": []}
        step = {"id": "00000000-0000-0000-0000-000000000003",
                "operation": {"savedCommand": {"_0": "00000000-0000-0000-0000-000000000002"}},
                "input": {"literal": {"_0": ""}}, "commandParameters": {"text": {"promptAtRun": {}}}}
        workflow = {"id": "00000000-0000-0000-0000-000000000004", "version": 1, "name": "Synthetic typed workflow", "steps": [step]}
        data = json.dumps(dict(base, workflows=[workflow])).encode(); path = self.write(data)
        self.assertEqual(compatibility.probe_configuration(self.root), 8)
        self.assertEqual(path.read_bytes(), data)
        for version in range(1, 8):
            old = dict(base, schemaVersion=version)
            if version < 6: old.pop("aiImageSettings")
            if version < 3: old.pop("savedApplicationActions")
            if version < 2: old.pop("aiModelSettings"); old.pop("aiSettingsRevision")
            for parameters in ({}, None, step["commandParameters"]):
                data = json.dumps(dict(old, workflows=[dict(workflow, steps=[dict(step, commandParameters=parameters)])])).encode()
                path = self.write(data)
                with self.subTest(version=version), self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
                self.assertEqual(path.read_bytes(), data)
        for parameters in (None, {"text": {"modelGenerated": {}}}, {"text": {"promptAtRun": {"value": "hidden"}}},
                           {"text": {"literal": {"_0": {"integer": {"_0": True}}}}},
                           {"text": {"literal": {"_0": {"text": {"_0": "\0"}}}}},
                           {"text": {"literal": {"_0": {"text": {"_0": "x" * 131073}}}}}):
            data = json.dumps(dict(base, workflows=[dict(workflow, steps=[dict(step, commandParameters=parameters)])])).encode()
            path = self.write(data)
            with self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
            self.assertEqual(path.read_bytes(), data)

    def test_v7_form_mode_requires_its_header_and_probe_preserves_bytes(self):
        base = {"schemaVersion": 7, "aiModelSettings": {}, "aiSettingsRevision": "00000000-0000-0000-0000-000000000001",
                "savedApplicationActions": [], "aiImageSettings": {"defaults": "automatic", "scenes": {}, "declarations": []}, "agents": []}
        command = {"id": "00000000-0000-0000-0000-000000000002", "name": "Synthetic form", "executable": "/synthetic/program",
                   "arguments": [], "workingDirectory": "/synthetic", "environment": {}, "timeout": 1, "interactive": False, "shellMode": False,
                   "parameterForm": {"fields": [{"id": "text", "label": "Synthetic text", "kind": {"text": {}}, "required": True}],
                                     "arguments": [{"value": {"field": "text"}}]}}
        data = json.dumps(dict(base, savedCommands=[command])).encode(); path = self.write(data)
        self.assertEqual(compatibility.probe_configuration(self.root), 7)
        self.assertEqual(path.read_bytes(), data)
        for version in range(1, 7):
            old = dict(base, schemaVersion=version)
            if version < 6: old.pop("aiImageSettings")
            if version < 3: old.pop("savedApplicationActions")
            if version < 2: old.pop("aiModelSettings"); old.pop("aiSettingsRevision")
            path = self.write(json.dumps(old).encode())
            self.assertEqual(compatibility.probe_configuration(self.root), version)
            for form in (command["parameterForm"], None):
                data = json.dumps(dict(old, savedCommands=[dict(command, parameterForm=form)])).encode(); path = self.write(data)
                with self.subTest(version=version, form=form), self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
                self.assertEqual(path.read_bytes(), data)
        for malformed in (dict(command, parameterForm=None), dict(command, arguments=["fixed"]),
                          dict(command, parameterForm={"fields": [None] * 33, "arguments": []})):
            data = json.dumps(dict(base, savedCommands=[malformed])).encode(); path = self.write(data)
            with self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
            self.assertEqual(path.read_bytes(), data)

    def test_v6_image_settings_are_explicit_bounded_and_cannot_hide_in_legacy_versions(self):
        base = {"schemaVersion": 6, "aiModelSettings": {}, "aiSettingsRevision": "00000000-0000-0000-0000-000000000001",
                "savedApplicationActions": [], "agents": []}
        row = {"serviceFingerprint": "a" * 64, "model": "synthetic-A", "requestProtocol": "responses"}
        images = {"defaults": "automatic", "scenes": {"translation": "disabled"}, "declarations": [row]}
        for value in (images, dict(images, declarations=[dict(row, model="caf\u00e9"), dict(row, model="cafe\u0301")])):
            data = json.dumps(dict(base, aiImageSettings=value)).encode(); path = self.write(data)
            self.assertEqual(compatibility.probe_configuration(self.root), 6)
            self.assertEqual(path.read_bytes(), data)
        invalid = [None, {}, dict(images, defaults="inherit"), dict(images, scenes={"unknown": "disabled"}),
                   dict(images, declarations=[row, row]), dict(images, declarations=[dict(row, model=str(i)) for i in range(65)]),
                   dict(images, declarations=[dict(row, serviceFingerprint="x" * 64)]),
                   dict(images, declarations=[dict(row, model="x" * 257)]), dict(images, declarations=[dict(row, requestProtocol="automatic")])]
        for value in invalid:
            data = json.dumps(dict(base, aiImageSettings=value)).encode(); path = self.write(data)
            with self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
            self.assertEqual(path.read_bytes(), data)
        for version in range(1, 6):
            old = dict(base, schemaVersion=version, aiImageSettings=images)
            if version == 1: old.pop("aiModelSettings"); old.pop("aiSettingsRevision")
            if version < 3: old.pop("savedApplicationActions")
            path = self.write(json.dumps(old).encode()); data = path.read_bytes()
            with self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
            self.assertEqual(path.read_bytes(), data)
        path = self.write(json.dumps(base).encode()); data = path.read_bytes()
        with self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
        self.assertEqual(path.read_bytes(), data)

    def test_v5_cost_limit_is_explicit_nullable_and_old_versions_reject_field(self):
        base = {"schemaVersion":5, "aiModelSettings":{}, "aiSettingsRevision":"00000000-0000-0000-0000-000000000001", "savedApplicationActions":[]}
        limit = {"currency":"USD", "maximumAmount":"0.000000000000000001"}
        for cost in (None, limit):
            data = json.dumps(dict(base, agents=[{"maxRunTokens":None, "estimatedCostLimit":cost}])).encode()
            path = self.write(data)
            self.assertEqual(compatibility.probe_configuration(self.root), 5)
            self.assertEqual(path.read_bytes(), data)
        for row in ({}, {"maxRunTokens":None}, {"maxRunTokens":None,"estimatedCostLimit":0},
                    {"maxRunTokens":None,"estimatedCostLimit":dict(limit,maximumAmount="0")}):
            data = json.dumps(dict(base, agents=[row])).encode(); path = self.write(data)
            with self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
            self.assertEqual(path.read_bytes(), data)
        for version in range(1,5):
            old = dict(base, schemaVersion=version, agents=[{"estimatedCostLimit":None}])
            if version == 1: old.pop("aiModelSettings"); old.pop("aiSettingsRevision")
            if version < 3: old.pop("savedApplicationActions")
            if version >= 4: old["agents"][0]["maxRunTokens"] = None
            path = self.write(json.dumps(old).encode()); data = path.read_bytes()
            with self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
            self.assertEqual(path.read_bytes(), data)
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="keydock-config-reader-")
        self.root = Path(self.temporary.name).resolve() / "SyntheticData"

    def tearDown(self): self.temporary.cleanup()

    def write(self, data):
        self.root.mkdir(mode=0o700, exist_ok=True)
        path = self.root / "configuration.json"; path.write_bytes(data); path.chmod(0o600)
        return path

    def test_missing_and_legacy_probe_are_read_only(self):
        self.assertIsNone(compatibility.probe_configuration(self.root))
        self.assertFalse(self.root.exists())
        for data, version in ((b'{}', 1), (b'{"schemaVersion":1,"model":"synthetic"}', 1),
                              (b'{"schemaVersion":2,"aiModelSettings":{},"aiSettingsRevision":"00000000-0000-0000-0000-000000000001"}', 2)):
            path = self.write(data)
            with runtime_data_lease(self.root) as guard:
                self.assertEqual(compatibility.probe_configuration(self.root, guard), version)
            self.assertEqual(path.read_bytes(), data)

    def test_bad_versions_duplicates_special_numbers_and_new_fields_in_legacy_fail(self):
        for data in (b'', b'bad', b'[]', b'{"schemaVersion":3}', b'{"schemaVersion":true}',
                     b'{"schemaVersion":1,"schemaVersion":2}', b'{"schemaVersion":2,"n":NaN}',
                     b'{"schemaVersion":2,"n":1e999}', b'{"schemaVersion":1,"aiModelSettings":{}}', b'{"schemaVersion":2,"aiModelSettings":null,"aiSettingsRevision":null}'):
            path = self.write(data)
            with self.subTest(data=data), self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
            self.assertEqual(path.read_bytes(), data)

    def test_links_fifo_growth_budget_and_rebind_are_refused(self):
        path = self.write(b'{"schemaVersion":2}')
        linked = self.root / "retained"; os.link(path, linked)
        with self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
        linked.unlink(); path.unlink(); os.mkfifo(path, 0o600)
        with self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
        path.unlink(); target = self.write(b'{"schemaVersion":2}'); target.rename(linked); path.symlink_to(linked)
        with self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
        path.unlink(); path = self.write(b'{"schemaVersion":2}')
        with patch.object(compatibility, "MAX_BYTES", 2), self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
        read = compatibility.os.read; changed = False
        def rebind(fd, size):
            nonlocal changed
            data = read(fd, size)
            if not changed:
                changed = True; path.rename(self.root / "old"); self.write(b'{"schemaVersion":1}')
            return data
        with patch.object(compatibility.os, "read", side_effect=rebind), self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
        self.assertEqual((self.root / "old").read_bytes(), b'{"schemaVersion":2}')

    def test_old_signed_capabilities_remain_unmodified_and_only_read_v1(self):
        for old in ({"schemaVersion":1,"invocationEnvelope":{"readVersions":[1],"writeVersions":[1]}},
                    {"schemaVersion":2,"invocationEnvelope":{"readVersions":[1,2],"writeVersions":[1,2]},"taskMaterial":{"readVersions":[1],"writeVersions":[1]}}):
            self.assertEqual(validate_data_compatibility(old), old)
            self.assertEqual(configuration_readers(old), [1])
        modern = current_data_compatibility()
        self.assertEqual(modern["schemaVersion"], 3)
        self.assertEqual(configuration_readers(modern), [1,2,3,4,5,6,7,8])
        self.assertEqual(modern["configuration"]["writeVersions"], [8])
        modern["configuration"]["writeVersions"] = [9]
        with self.assertRaises(PipelineError): validate_data_compatibility(modern)

    def test_v3_nullable_canonical_actions_and_legacy_field_rejection(self):
        base = {"schemaVersion":3, "aiModelSettings":{}, "aiSettingsRevision":"00000000-0000-0000-0000-000000000001"}
        action = {"id":"00000000-0000-0000-0000-000000000002", "version":1, "name":"Synthetic app", "applicationID":"app./Synthetic.app", "behavior":"hide"}
        for value in (None, [], [action]):
            data = json.dumps(dict(base, savedApplicationActions=value)).encode()
            path = self.write(data)
            self.assertEqual(compatibility.probe_configuration(self.root), 3)
            self.assertEqual(path.read_bytes(), data)
        for value in ({}, 1, "", [action, action], [dict(action, behavior="forceQuit")], [dict(action, name="a\nb")]):
            self.write(json.dumps(dict(base, savedApplicationActions=value)).encode())
            with self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
        for version in (1, 2):
            self.write(json.dumps(dict(base, schemaVersion=version, savedApplicationActions=None)).encode())
            with self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)

    def test_v4_requires_explicit_nullable_agent_threshold_and_preserves_bytes(self):
        base = {"schemaVersion":4, "aiModelSettings":{}, "aiSettingsRevision":"00000000-0000-0000-0000-000000000001", "savedApplicationActions":None}
        for threshold in (None, 1, 1_000_000_000):
            body = json.dumps(dict(base, agents=[{"maxRunTokens":threshold}])).encode()
            path = self.write(body)
            self.assertEqual(compatibility.probe_configuration(self.root), 4)
            self.assertEqual(path.read_bytes(), body)
        for agents in (None, {}, [{}], [{"maxRunTokens":True}], [{"maxRunTokens":0}], [{"maxRunTokens":1.5}], [{"maxRunTokens":1_000_000_001}]):
            body = json.dumps(dict(base, agents=agents)).encode(); path = self.write(body)
            with self.subTest(agents=agents), self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
            self.assertEqual(path.read_bytes(), body)
        for version in (1,2,3):
            body = dict(base, schemaVersion=version, agents=[{"maxRunTokens":None}])
            if version < 3: body.pop("savedApplicationActions")
            if version == 1: body.pop("aiModelSettings"); body.pop("aiSettingsRevision")
            self.write(json.dumps(body).encode())
            with self.assertRaises(PipelineError): compatibility.probe_configuration(self.root)
