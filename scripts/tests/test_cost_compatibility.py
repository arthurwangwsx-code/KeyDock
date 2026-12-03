"""与Swift共用金额边界，验证只读reader不会把极小费用或未知值改成零。"""
import json
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from cost_compatibility import computed_amount, threshold_amount, valid_cost_budget, valid_cost_limit


class CostCompatibilityTests(unittest.TestCase):
    def test_exact_amount_golden_vectors(self):
        path = Path(__file__).resolve().parents[2] / "Tests/Fixtures/estimated-cost-amounts.json"
        for vector in json.loads(path.read_text()):
            with self.subTest(text=vector["text"]):
                self.assertEqual(computed_amount(vector["text"]) is not None, vector["computed"])
                self.assertEqual(threshold_amount(vector["text"]) is not None, vector["threshold"])

    def test_cost_snapshot_preserves_unknown_and_rejects_type_confusion_or_wrong_states(self):
        limit = {"currency": "USD", "maximumAmount": "0.01"}
        base = {"policyVersion": 1, "limit": limit, "rateFingerprint": "a" * 64,
                "knownAmount": "1e-24", "completedTurns": 1, "status": "verified"}
        self.assertTrue(valid_cost_budget(base))
        self.assertTrue(valid_cost_budget(dict(base, knownAmount=None, completedTurns=0, status="usageUnavailable")))
        for change in ({"knownAmount": 0}, {"knownAmount": True}, {"knownAmount": "1e-129"},
                       {"knownAmount": None}, {"completedTurns": True}, {"completedTurns": 17},
                       {"completedTurns": 0}, {"policyVersion": True}, {"rateFingerprint": "A" * 64},
                       {"status": "thresholdReached"}, {"limit": dict(limit, maximumAmount="0")}):
            self.assertFalse(valid_cost_budget(dict(base, **change)), change)
        for value in (None, 0, {}, dict(limit, currency="usd"), dict(limit, maximumAmount=1),
                      dict(limit, maximumAmount="1e-3"), dict(limit, maximumAmount="0")):
            self.assertFalse(valid_cost_limit(value))
