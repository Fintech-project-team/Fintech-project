"""Regression tests for paired synthetic batches and scoring, with no inference."""

import copy
import unittest
from local_comparison import compare_scores, development


class LocalComparisonTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.inputs, cls.expected = development()

    def test_every_batch_has_ten_items_and_no_answer_fields(self):
        def check(value):
            if isinstance(value, list):
                for item in value:
                    check(item)
            if isinstance(value, dict):
                self.assertTrue({"family", "expectedReview", "inputSufficient", "labelOrigin",
                                 "difficulty", "expectedMeaningReason"}.isdisjoint(value))
                for item in value.values():
                    check(item)
        self.assertEqual([10] * 4, [len(payload["items"]) for payload in self.inputs.values()])
        check(self.inputs)
        ids = [i["itemKey"] for case in self.inputs.values() for i in case["items"]]
        self.assertEqual(len(ids), len(set(ids)))

    def test_exact_results_and_all_evidence(self):
        trials = []
        for name, group in self.expected.items():
            guesses = []
            for truth in group["items"]:
                guesses.append(dict(itemKey=truth["itemKey"], meaning=truth["meaning"],
                                     meaningStatus="candidate" if truth["meaning"] else "unknown",
                                     basicType=truth["basicType"], basicStatus="candidate" if truth["basicType"] else "unknown",
                                     meaningReason=truth["expectedMeaningReason"],
                                     evidenceTransactionIds=truth["requiredEvidenceTransactionIds"]))
            trials.append({"case": name, "profile": "full", "items": guesses})
        result = compare_scores({"cases": copy.deepcopy(trials)}, self.expected, self.inputs)["overall"]["full"]
        self.assertEqual([40, 40, 40, 30, 40, 0], [result[k] for k in ("n","meaning","review","basic","evidence","failures")])
        truth = self.expected["C201"]["items"]
        unknown = next(i for i, t in enumerate(truth) if not t["meaning"])
        trials[0]["items"][unknown].update(meaning="retail", meaningStatus="candidate", meaningReason="supported", evidenceTransactionIds=[])
        trials[1] = {"case":"C202", "profile":"full", "failure":"INVALID_MODEL_OUTPUT"}
        sub = compare_scores({"cases": trials}, self.expected, self.inputs)["overall"]["full"]
        self.assertEqual((40, 10, 1, 29, 29), (sub["n"], sub["failures"], sub["unsupported"], sub["evidence"], sub["review"]))

    def test_duplicate_returned_item_fails(self):
        key = self.expected["C201"]["items"][0]["itemKey"]
        report = {"cases":[{"case":"C201", "profile":"compact","items":[{"itemKey":key},{"itemKey":key}]}]}
        with self.assertRaisesRegex(ValueError, "duplicated"):
            compare_scores(report, self.expected, self.inputs)
