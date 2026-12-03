import copy
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import invocation_compatibility
from keydock_common import PipelineError
from workflow_compatibility import valid_workflow_record


def record():
    return {"policyVersion": 1, "definitionID": "00000000-0000-0000-0000-000000000010", "definitionVersion": 1,
            "stepIDs": ["00000000-0000-0000-0000-000000000011", "00000000-0000-0000-0000-000000000012"],
            "externalStepIndices": [0], "facts": [
                {"sequence": 0, "stepIndex": 0, "stepID": "00000000-0000-0000-0000-000000000011",
                 "childInvocationID": "00000000-0000-0000-0000-000000000013", "phase": "running",
                 "inputBytes": 1, "outputBytes": 0, "totalOutputBytes": 0}]}


class WorkflowCompatibilityTests(unittest.TestCase):
    def test_v5_and_legacy_or_null_records_preserve_bytes(self):
        with tempfile.TemporaryDirectory(prefix="keydock-synthetic-workflow-reader-") as folder:
            # CI的系统临时目录可能经过/var别名；测试同其他fixture一样固定真实目录身份。
            root = Path(folder).resolve(); target = root / "ai-invocations"; target.mkdir()
            path = target / "invocations.json"
            for version in range(1, 7):
                body = json.dumps({"version": version, "receipts": [{"workflowRun": record()}]}).encode()
                path.write_bytes(body)
                if version >= 5:
                    self.assertEqual(invocation_compatibility.probe_versions(root)["ai-invocations"], version)
                else:
                    with self.assertRaises(PipelineError): invocation_compatibility.probe_versions(root)
                self.assertEqual(path.read_bytes(), body)
            path.write_text('{"version":5,"receipts":[{"workflowRun":null}]}')
            with self.assertRaises(PipelineError): invocation_compatibility.probe_versions(root)

    def test_invalid_counts_identity_order_phase_and_shape(self):
        self.assertTrue(valid_workflow_record(record()))
        cases = []
        for key, value in [("policyVersion", True), ("definitionVersion", 0), ("stepIDs", []),
                           ("stepIDs", ["not-uuid"]), ("externalStepIndices", [1, 0]),
                           ("externalStepIndices", [True]), ("facts", [None])]:
            changed = record(); changed[key] = value; cases.append(changed)
        for key, value in [("sequence", True), ("sequence", 2), ("stepIndex", -1), ("phase", "succeeded"),
                           ("phase", []), ("reason", {}), ("inputBytes", -1), ("outputBytes", 1),
                           ("childInvocationID", None), ("stepID", "00000000-0000-0000-0000-000000000012")]:
            changed = record(); changed["facts"][0][key] = value; cases.append(changed)
        changed = record(); changed["facts"] *= 2; cases.append(changed)
        changed = record(); changed["stepsBody"] = "must never be stored"; cases.append(changed)
        for item in cases:
            with self.subTest(item=item): self.assertFalse(valid_workflow_record(item))

    def test_success_then_failure_is_ordered_and_bounded(self):
        value = record()
        value["facts"].append(dict(value["facts"][0], sequence=1, phase="succeeded", outputBytes=2, totalOutputBytes=2))
        value["facts"].append(dict(value["facts"][0], sequence=2, stepIndex=1, stepID=value["stepIDs"][1],
                                  childInvocationID=None, totalOutputBytes=2))
        value["facts"].append(dict(value["facts"][-1], sequence=3, phase="failed", reason="hostFailed"))
        self.assertTrue(valid_workflow_record(value))
        changed = copy.deepcopy(value); changed["facts"][-1]["totalOutputBytes"] = 3
        self.assertFalse(valid_workflow_record(changed))
