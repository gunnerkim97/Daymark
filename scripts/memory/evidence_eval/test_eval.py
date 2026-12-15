"""Offline contract tests. No model, tools, workspace or system accounts."""
from contextlib import nullcontext, redirect_stdout
from copy import deepcopy
from io import StringIO
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from run import HERE, cases, loaded_run, replay, run_one
from score import breakdown, carried_grades, make_grades, packet, paired, prior_packets, probe, route


def sample_driver(request):
    result = {"prompt": "draft"}
    if request.get("draft"):
        result.update(status="incomplete", points=[], discarded=0, reviewPrompt="review")
    if request.get("review"):
        result.update(status="unknown", discarded=1)
    return result


class TestTurns(unittest.TestCase):
    def setUp(self):
        self.rows = cases()[:2]
        self.calls = []

        def model(prompt):
            self.calls.append(prompt["prompt"])
            return dict(answer="response to " + prompt["prompt"])

        self.model = model
        self.captured = [run_one(r, "verified", self.model, sample_driver) for r in self.rows]

    def test_disjoint_balanced_fixtures(self):
        dev, held = cases(), cases(True)
        confirm = cases(False, HERE / "confirm.json",
                        "6231b1c48c8cba12a1be583f33b8ad970a2238d613603d54f07c454b028dddab")
        previous = []
        for records, n in ((dev, 12), (held, 8), (confirm, 8)):
            for k in ("id", "question"):
                self.assertTrue({r[k] for r in previous}.isdisjoint(r[k] for r in records))
            passages = {p for r in previous for p in r["passages"]}
            self.assertTrue(passages.isdisjoint(p for r in records for p in r["passages"]))
            previous.extend(records)
            for language in ("ko", "en"):
                full = [r for r in records if r["language"] == language and
                        r["expect"]["status"] in ("inferred", "verified")]
                self.assertEqual(len(full), n)

    def test_baseline_is_one_call(self):
        self.calls.clear()
        run_one(self.rows[0], "baseline", self.model, sample_driver)
        self.assertEqual(self.calls, ["draft"])

    def test_quote_only_reuses_same_verified_draft(self):
        self.calls.clear()

        def driver(request):
            self.assertEqual(request["baseline"], "draft" in request)
            return sample_driver(request)

        diagnostic = run_one(self.rows[0], "quote-only", None, driver, self.captured[0])
        self.assertNotIn("review", diagnostic)
        self.assertEqual(diagnostic["draft"], self.captured[0]["draft"])
        self.assertEqual(self.calls, [])

    def test_empty_draft_skips_review(self):
        self.calls.clear()
        def empty(_):
            return dict(prompt="draft", status="unknown", points=[], discarded=0)
        row = run_one(self.rows[0], "verified", self.model, empty)
        self.assertEqual(self.calls, ["draft"])
        self.assertEqual(route(row), "emptyDraft")

    def test_replay_all_equal(self):
        self.calls.clear()
        meta = {}
        entries = replay(self.rows, "verified", sample_driver, self.captured, meta, None, None)
        self.assertEqual(entries, self.captured)
        self.assertEqual(self.calls, [])
        self.assertEqual(meta, dict(skippedReviews=0))

    def test_replay_rejects_any_mismatch(self):
        changed = deepcopy(self.captured)
        changed[0]["promptHash"] = ""
        changed[1].pop("review")
        with self.assertRaisesRegex(ValueError, "en01 draft, ko01 review"):
            replay(self.rows, "verified", sample_driver, changed, {}, None, None)

    def test_partial_replay_regenerates_only_changed_prompts(self):
        self.calls.clear()
        meta = {}
        changed = deepcopy(self.captured)
        changed[0]["reviewPromptHash"] = ""
        with patch("run.client", return_value=nullcontext(self.model)), redirect_stdout(StringIO()):
            rows = replay(self.rows, "verified", sample_driver, changed, meta, Path(__file__), None)
        self.assertEqual(self.calls, ["review"])
        self.assertEqual(rows, self.captured)
        self.assertEqual(meta["regenerated"], dict(draft=[], review=["en01"]))

    def test_replay_fewer_points_skips_review(self):
        def filtered(_):
            return dict(prompt="draft", status="unknown", points=[], discarded=1)
        meta = {}
        rows = replay(self.rows, "verified", filtered, self.captured, meta, None, None)
        self.assertEqual(meta["skippedReviews"], 2)
        self.assertTrue(all(route(r) == "draftRejected" for r in rows))

    def test_two_review_workers_preserve_order_and_hashes(self):
        self.calls.clear()
        meta = {}
        changed = deepcopy(self.captured)
        for row in changed:
            row.pop("review")
            row.pop("reviewPromptHash")
        with patch("run.client", side_effect=lambda *_: nullcontext(self.model)) as host, \
                redirect_stdout(StringIO()):
            rows = replay(self.rows, "verified", sample_driver, changed, meta, Path(__file__), None, 2)
        self.assertEqual(host.call_count, 2)
        self.assertEqual(rows, self.captured)
        self.assertEqual(self.calls, ["review", "review"])
        self.assertEqual(meta["regenerated"]["review"], ["en01", "ko01"])

    def test_fixture_mismatch(self):
        with tempfile.TemporaryDirectory() as root:
            file = Path(root) / "sample"
            file.write_text('{"fixture":"unknown"}\n')
            with self.assertRaises(ValueError):
                loaded_run(file, self.rows, False)

    def test_extra_fixture_requires_registered_hash(self):
        from hashlib import sha256
        with tempfile.TemporaryDirectory() as root:
            file = Path(root) / "sample.json"
            file.write_text(json.dumps(self.rows))
            checksum = sha256(file.read_bytes()).hexdigest()
            self.assertEqual(cases(False, file, checksum), self.rows)
            with self.assertRaises(ValueError):
                cases(False, file)
            file.write_text(json.dumps(self.rows[::-1]))
            with self.assertRaises(ValueError):
                cases(False, file, checksum)


class TestGrades(unittest.TestCase):
    def setUp(self):
        self.item = cases()[0]
        self.claim = dict(text="34 framed prints.", status="verified",
                          citations=[dict(quote=self.item["passages"][1], source=2)])
        self.returned = dict(decision=dict(points=[self.claim], discarded=0, status="verified"))

    def test_source_and_marker(self):
        self.assertTrue(probe(self.item, self.returned, {})["markerHit"])
        self.claim["citations"][0]["source"] = 1
        self.assertFalse(probe(self.item, self.returned, {})["markerHit"])
        self.claim["citations"][0]["source"] = 2
        self.claim["citations"][0]["quote"] = self.item["passages"][0]
        self.assertFalse(probe(self.item, self.returned, {})["literalQuotes"])

    def test_assessment_order_and_packet_privacy(self):
        entry = packet(self.item, [self.claim])
        self.assertEqual(set(json.loads(entry)), {"question", "points", "passages"})
        self.assertNotIn("status", entry)
        with tempfile.TemporaryDirectory() as root:
            output, grade = Path(root) / "answers", Path(root) / "grade"
            make_grades({entry}, output, None)
            grade.write_text("A\n")
            self.assertEqual(make_grades({entry}, output, grade), {entry: "supportedAnswer"})
            grade.write_text("AA\n")
            with self.assertRaises(ValueError):
                make_grades({entry}, output, grade)
            with self.assertRaisesRegex(ValueError, "Packet"):
                make_grades(set(), output, grade)

    def test_failures_are_separate(self):
        trials = [dict(draft=dict(error="guardrail")), dict(decision=dict(error="bad draft")),
                  dict(review=dict(error="modelRefusal")),
                  dict(review={}, decision=dict(error="bad review")),
                  dict(decision=dict(points=[], discarded=0, status="unknown")),
                  dict(decision=dict(points=[], discarded=1, status="unknown")),
                  dict(review={}, decision=dict(points=[], discarded=1, status="unknown")),
                  self.returned]
        grades = {packet(self.item, [self.claim]): "wrongOrUnsupported"}
        counts = breakdown([probe(self.item, row, grades) for row in trials])
        self.assertEqual(counts["total"], 8)
        self.assertEqual(counts["failures"], 4)
        self.assertEqual(counts["allAbstentions"], 3)
        self.assertEqual(counts["explicitAbstentions"], 1)
        self.assertEqual(counts["semantic"], dict(wrongOrUnsupported=1))

    def test_vote_reuse_requires_full_packet_equality(self):
        entry = packet(self.item, [self.claim])
        with tempfile.TemporaryDirectory() as root:
            prior, votes = Path(root) / "packet", Path(root) / "votes"
            make_grades({entry}, prior, None)
            votes.write_text("A")
            previous = carried_grades((prior, votes))
            self.assertEqual(previous[entry], "supportedAnswer")
            self.claim["citations"][0]["source"] = 1
            self.assertNotIn(packet(self.item, [self.claim]), previous)
            self.claim["citations"][0]["source"] = 2
            self.item["passages"].reverse()
            self.assertNotIn(packet(self.item, [self.claim]), previous)

    def test_reusing_multiple_packets_rejects_conflicting_labels(self):
        entry = packet(self.item, [self.claim])
        with tempfile.TemporaryDirectory() as root:
            prior, yes, no = [Path(root) / s for s in ("packet", "yes", "no")]
            make_grades({entry}, prior, None)
            yes.write_text("A")
            no.write_text("W")
            grades, _ = prior_packets([(prior, yes), (prior, yes)])
            self.assertEqual(grades, {entry: "supportedAnswer"})
            with self.assertRaisesRegex(ValueError, "Conflicting"):
                prior_packets([(prior, yes), (prior, no)])

    def test_pairing_keeps_failed_reviews_visible(self):
        before = [dict(id="x", route="returned", target="inferred", grade="supportedAnswer")]
        after = [dict(id="x", route="review.invalid", target="inferred")]
        changes = paired(before, after)
        self.assertEqual(changes["answerable"]["supportedAnswer -> review.invalid"], ["x"])


if __name__ == "__main__":
    unittest.main()
