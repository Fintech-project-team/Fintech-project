"""Regression tests for paired synthetic batches and scoring, with no inference."""

import copy
import unittest

from local_comparison import compare_scores, development


class LocalComparisonTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.inputs, cls.expected = development()

    def test_every_batch_has_ten_items_and_no_answer_fields(self):
        answer_fields = {
            "family", "expectedReview", "inputSufficient", "labelOrigin",
            "difficulty", "expectedMeaningReason",
        }

        def check_input(value):
            if isinstance(value, list):
                for item in value:
                    check_input(item)
            elif isinstance(value, dict):
                self.assertTrue(answer_fields.isdisjoint(value))
                for item in value.values():
                    check_input(item)

        batch_sizes = [len(payload["items"]) for payload in self.inputs.values()]
        self.assertEqual([10] * 4, batch_sizes)
        check_input(self.inputs)
        item_keys = [item["itemKey"] for case in self.inputs.values() for item in case["items"]]
        self.assertEqual(len(item_keys), len(set(item_keys)))

    def test_exact_results_and_all_evidence(self):
        batches = []
        for case_name, group in self.expected.items():
            predictions = []
            for expected_item in group["items"]:
                meaning = expected_item["meaning"]
                basic_type = expected_item["basicType"]
                predictions.append({
                    "itemKey": expected_item["itemKey"],
                    "meaning": meaning,
                    "meaningStatus": "candidate" if meaning else "unknown",
                    "basicType": basic_type,
                    "basicStatus": "candidate" if basic_type else "unknown",
                    "meaningReason": expected_item["expectedMeaningReason"],
                    "evidenceTransactionIds": expected_item["requiredEvidenceTransactionIds"],
                })
            batches.append({"case": case_name, "profile": "full", "items": predictions})

        # The scorer consumes raw items. Keep a separate copy for the mixed-result case.
        exact = compare_scores({"cases": copy.deepcopy(batches)}, self.expected, self.inputs)
        exact_counts = {"n": 40, "meaning": 40, "review": 40, "basic": 30, "evidence": 40, "failures": 0}
        for metric, expected_count in exact_counts.items():
            with self.subTest(scenario="exact", metric=metric):
                self.assertEqual(expected_count, exact["overall"]["full"][metric])

        first_labels = self.expected["C201"]["items"]
        unknown_index = next(index for index, item in enumerate(first_labels) if not item["meaning"])
        batches[0]["items"][unknown_index].update(
            meaning="retail",
            meaningStatus="candidate",
            meaningReason="supported",
            evidenceTransactionIds=[],
        )
        batches[1] = {"case": "C202", "profile": "full", "failure": "INVALID_MODEL_OUTPUT"}
        mixed = compare_scores({"cases": batches}, self.expected, self.inputs)
        mixed_counts = {"n": 40, "failures": 10, "unsupported": 1, "evidence": 29, "review": 29}
        for metric, expected_count in mixed_counts.items():
            with self.subTest(scenario="mixed", metric=metric):
                self.assertEqual(expected_count, mixed["overall"]["full"][metric])

    def test_review_routes_and_missing_prediction(self):
        inputs = {"sample": {"semanticTaskKind": "recurringMeaning"}}
        expected_items = []
        predictions = []
        for key, meaning, reason, review in (
            ("known", "rent", "supported", "candidate_confirmation"),
            ("unlisted", None, "outside_taxonomy", "taxonomy_review"),
            ("unclear", None, "insufficient_evidence", "ask_user_for_missing_information"),
            ("missing", None, "insufficient_evidence", "ask_user_for_missing_information"),
        ):
            expected_items.append({
                "itemKey": key, "family": key, "meaning": meaning,
                "expectedReview": review, "requiredEvidenceTransactionIds": [key],
            })
            if key != "missing":
                predictions.append({
                    "itemKey": key,
                    "meaning": meaning,
                    "meaningStatus": "candidate" if meaning else "unknown",
                    "meaningReason": reason,
                    "evidenceTransactionIds": [key],
                })

        report = {"cases": [{"case": "sample", "profile": "full", "items": predictions}]}
        scores = compare_scores(report, {"sample": {"items": expected_items}}, inputs)
        self.assertNotIn("items", report["cases"][0])
        for family, expected_matches in {"known": 1, "unlisted": 1, "unclear": 1, "missing": 0}.items():
            with self.subTest(family=family):
                self.assertEqual(expected_matches, scores["families"]["full"][family]["review"])
        self.assertEqual(4, scores["overall"]["full"]["n"])
        self.assertEqual(1, scores["overall"]["full"]["failures"])

    def test_duplicate_returned_item_fails(self):
        key = self.expected["C201"]["items"][0]["itemKey"]
        batch = {"case": "C201", "profile": "compact", "items": [{"itemKey": key}, {"itemKey": key}]}
        with self.assertRaisesRegex(ValueError, "duplicated"):
            compare_scores({"cases": [batch]}, self.expected, self.inputs)
