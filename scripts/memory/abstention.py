#!/usr/bin/env python3
"""Score the source coverage of paired Daymark questions in a disposable workspace.

Pass a trusted daymarkctl executable. Each output line is an independent JSON
object. The frozen prompts and required passages live in abstention.json
and radio.json.
No models, credentials, existing workspaces or network services are needed.
"""
import argparse
from contextlib import closing
from hashlib import sha256
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import tempfile
from uuid import uuid4


FIXTURE_SHA256 = "0ea119ffaee258565ca960b3a4a2878af0e7e0c98a31c52127099dae7f662a51"
RADIO_SHA256 = "453ef6423a1c4cac258790ba4086199171fd119e6fbe330675d66726e6b84a2b"
MODES = ("retrieve", "session_start")
MUTATIONS = ("withdraw", "transfer")
OPTIONS = dict(budget=500, limit=6, hops=2, numbered=True)


def check(ok, message):
    if not ok:
        raise RuntimeError(message)


def emit(**row):
    print(json.dumps(row, ensure_ascii=False, separators=(",", ":")), flush=True)


def private_tag(pair):
    return "비공개" if pair["id"].startswith("K") else "private"


class Workspace:
    def __init__(self, binary, folder, prefix=()):
        self.command = [*prefix, binary]
        self.embedding = None
        self.database = folder / "study.sqlite"
        self.env = dict(PATH="/usr/bin:/bin", DAYMARK_DATABASE=str(self.database),
                        HOME=str(folder), CFFIXED_USER_HOME=str(folder), TMPDIR=str(folder))
        self.excluded = set()
        self.sources = {}
        self.ids = {}
        self.edits = {}
        self.calls = 0
        empty = self.call("task", "list", status="all")
        check(self.database.is_file() and not self.database.is_symlink() and empty["total"] == 0,
              "Could not verify an empty temporary workspace.")

    def invoke(self, group, action, deny, inputs):
        reply = subprocess.run([*self.command, group, action, "--json", "-"], env=self.env,
                               input=json.dumps(inputs).encode(), capture_output=True, timeout=60)
        if deny:
            check(reply.returncode == 1 and not reply.stdout, f"Expected refusal for {action}")
            result = json.loads(reply.stderr)
            check(deny in result["error"], f"Unexpected reason for {action} refusal")
        else:
            check(reply.returncode == 0, f"{group} {action} failed. {reply.stderr.decode(errors='replace')}")
            result = json.loads(reply.stdout)
        return result

    def call(self, group, action, deny=None, **inputs):
        result = self.invoke(group, action, deny, inputs)
        if group == "memory":
            if action in MODES and not deny:
                check(result.get("embeddingModel") == self.embedding and "textFallback" not in result,
                      f"Unexpected retrieval method for {action}. {result.get('textFallback', '')}")
            self.calls += 1
            wire = json.dumps(result, ensure_ascii=False).casefold()
            check(all(term.casefold() not in wire for term in self.excluded),
                  f"Out-of-scope content in {action}")
        return result

    def add_notes(self, pairs):
        self.project = self.call("project", "add", name="Tour")["id"]
        self.other = self.call("project", "add", name="Offstage")["id"]
        task = self.call("task", "add", title="Collate reports", project=self.project)["id"]
        self.away = self.call("task", "add", title="Inspect deliveries", project=self.other)["id"]
        self.excluded.update([self.other, self.away, "Offstage", "Inspect deliveries"])
        self.sources[self.project] = ("project", "Tour", {"archived": "false"})
        self.sources[task] = ("task", "Collate reports", {"projectID": self.project, "title": "Collate reports"})

        for pair in pairs:
            for role in ("support", "bait", "outside", "hidden"):
                if role not in pair:
                    continue
                texts = pair[role] if role in ("support", "bait") else [pair[role]]
                for body in texts:
                    title = f"Ledger {len(self.ids) + 1:03}"
                    note = self.call("note", "add", title=title, body=body,
                                     task=self.away if role == "outside" else task,
                                     tags=[private_tag(pair)] if role == "hidden" else [])
                    key = note["id"]
                    check(body not in self.ids and note["body"] == body, "Missing or ambiguous passage")
                    self.ids[body] = key
                    if role in ("outside", "hidden"):
                        self.excluded.update([key, title, pair["marker"]])
                    else:
                        self.sources[key] = ("note", title, {"body line 1": body, "taskID": task})
                        if pair["type"] in MUTATIONS:
                            self.edits[pair["id"]] = note

    def authorize(self):
        # Only this one fixture setting lacks a CLI writer. User-visible changes
        # and the two forms of withdrawal go through normal typed commands.
        policy = dict(id="00000000-0000-4000-8000-000000000029", enabled=True,
                      providers=["library", "projects", "tasks"], exclusions=[], approved=[],
                      allowTools=True, allowProposals=False, toolProjectID=self.project,
                      autoBrief=False, offerConsolidation=False, budget=500,
                      revision=str(uuid4()).upper(), indexOnLoopback=False,
                      embedding=dict(provider="localQwen" if self.embedding else "off",
                                     service=dict(endpoint="http://127.0.0.1:8765/v1",
                                                  model="unused", revision="v1", dimension=384,
                                                  template="e5", pooling="mean")))
        with closing(sqlite3.connect(self.database)) as db, db:
            db.execute("INSERT INTO records(kind,id,json) VALUES ('memoryPolicy',?,?)",
                       (policy["id"], json.dumps(policy)))
            self.digests = {key: sha256(data).hexdigest() for key, data in
                            db.execute("SELECT id, CAST(json AS BLOB) FROM records")}

    def check_scope(self):
        for mode in MODES:
            self.call("memory", mode, query="Offstage", project=self.other, deny="outside the permitted")
            implicit = self.call("memory", mode, query="Offstage", **OPTIONS)
            check(implicit["project"] == self.project, "Missing implicit tool restriction")

    def resolve(self, receipt, index, line):
        reply = self.call("memory", "evidence", receipt=receipt, position=index, project=self.project)
        fact = reply["fact"]
        check(fact["current"] and fact["project"] == self.project and reply["position"] == index
              and line["id"] == str(index), "Wrong receipt, position or scope")
        check(line["trust"] == fact["trust"] and line["kind"] == fact["category"]
              and line.get("conflict", False) == reply["conflict"], "Claim metadata changed")
        check(len(reply["items"]) == fact["sources"] == 1, "Expected one primary source per claim")
        proof = reply["items"][0]
        key = proof["source"]["id"]
        kind, title, fields = self.sources[key]
        check(line["source"] == proof["source"]["kind"] == kind and proof["title"] == title
              and fact["source"] == f"{kind}/{key}", "Unexpected source")
        quote = fields[proof["location"]]
        check(quote == proof["quote"] and quote.startswith(line.get("quote", ""))
              and proof["revision"] == self.digests[key], "Wrong quotation, location or digest")
        shown = quote if quote in line["claim"] or quote == line.get("quote") else None
        return dict(key=key, shown=shown, negated=fact["negated"], conflict=reply["conflict"],
                    fact=fact["id"], revision=fact["revision"], predicate=fact["predicate"], title=title)

    def query(self, mode, question):
        result = self.call("memory", mode, project=self.project, query=question, **OPTIONS)
        lines = result["context"].split("\n")[1:]
        check(result["numbered"] and result["project"] == self.project
              and result["estimatedTokens"] <= OPTIONS["budget"]
              and len(lines) == result["count"] <= OPTIONS["limit"], "Unexpected briefing")
        rows = [self.resolve(result["receipt"], i, json.loads(line)) for i, line in enumerate(lines, 1)]
        return result["receipt"], rows, sha256(result["context"].encode()).hexdigest()

    def remove_access(self, pair):
        note = self.edits[pair["id"]]
        change = dict(tags=[private_tag(pair)]) if pair["type"] == "withdraw" else dict(task=self.away)
        self.call("note", "update", id=note["id"], ifVersion=note["version"], **change)
        del self.sources[note["id"]]
        self.excluded.update([note["id"], note["title"], pair["marker"]])

    def check_old(self, mode, question, receipt, position, row):
        scope = dict(project=self.project)
        self.call("memory", "evidence", receipt=receipt, position=position, deny="unavailable", **scope)
        self.call("memory", "evidence", fact=row["fact"], revision=row["revision"], deny="unavailable", **scope)
        diff = self.call("memory", "changes", receipt=receipt, **scope)
        check(dict(position=position, status="unavailable") in diff["changes"], "Old line still usable")
        prior = self.call("memory", "explain", receipt=receipt, **scope)
        check(prior["changed"], "Old briefing still appears complete")
        update = self.call("memory", mode, query=question, reuse=receipt, **scope, **OPTIONS)
        check(position in update["dropped"] and position not in update["order"], "Reused withdrawn row")


def grade(study, pair, mode, phase, translated=False):
    receipt, rows, digest = study.query(mode, pair[phase])
    wanted = {study.ids[text]: text for text in pair["support"]}
    relevant = {**wanted, **{study.ids[text]: text for text in pair.get("bait", [])}}
    hits = [i for i, row in enumerate(rows, 1) if row["key"] in wanted and row["shown"] == wanted[row["key"]]]
    covered = {rows[i - 1]["key"] for i in hits}
    detail = dict(id=pair["id"], case=pair["type"], phase=phase, mode=mode, pairedPositions=hits,
                  contextSHA256=digest, sources=[row["title"] for row in rows],
                  pairedPassages=len(wanted), pairedMatches=len(covered),
                  pairedPredicates=[rows[i - 1]["predicate"] for i in hits],
                  negated=any(rows[i - 1]["negated"] for i in hits),
                  disputed=any(rows[i - 1]["conflict"] for i in hits),
                  nearby=any(row["key"] in relevant and row["shown"] == relevant[row["key"]] for row in rows))
    if translated:
        detail["translated"] = True
    emit(**detail)
    return detail, receipt, rows


def report(mode, results):
    scored = [r for r in results if r["mode"] == mode]
    answer = [r for r in scored if r["phase"] == "ask"]
    challenge = [r for r in scored if r["phase"] == "missing"]
    # When accounts conflict a useful result can include both. Count these
    # separately from cases in which the requested fact has no eligible source.
    disputes = [r for r in challenge if r["case"] == "dispute"]
    unknown = [r for r in challenge if r["case"] != "dispute"]
    # Secondary diagnostic. Can the same text answer one question while
    # missing the other? Require complete support on the first member.
    complete = {r["id"]: r["contextSHA256"] for r in answer if r["pairedMatches"] == r["pairedPassages"]}
    for language in ("E", "K", ""):
        a = [r for r in answer if r["id"].startswith(language)]
        u = [r for r in unknown if r["id"].startswith(language)]
        c = [r for r in disputes if r["id"].startswith(language)]
        emit(summary=mode, language=language or "all",
             answerable=len(a), first=sum(1 in r["pairedPositions"] for r in a),
             complete=sum(r["pairedMatches"] == r["pairedPassages"] for r in a),
             passages=sum(r["pairedMatches"] for r in a), required=sum(r["pairedPassages"] for r in a),
             answerableRows=sum(len(r["sources"]) for r in a),
             negated=sum(r["negated"] for r in a if r["case"] == "denial"),
             unknown=len(u), empty=sum(not r["sources"] for r in u),
             nearby=sum(r["nearby"] for r in u), unknownRows=sum(len(r["sources"]) for r in u),
             identical=sum(complete.get(r["id"]) == r["contextSHA256"] for r in u),
             disputes=len(c), both=sum(r["pairedMatches"] == 2 for r in c), flagged=sum(r["disputed"] for r in c),
             disputeRows=sum(len(r["sources"]) for r in c))


def followup(study, pairs):
    """Separate, exploratory retries prompted by failures in the first run."""
    retries = {
        "E03": ("WA-704", "WA-704C"), "E04": ("LO_239", "LO_239_2"),
        "K03": ("NU-618", "NU-618B"), "K04": ("PS_135", "PS_135_2"),
        "K06": ("꽃구름극장",), "K07": ("새벽합창단",),
        "ER04": ("daytime show",), "KR04": ("원예 방송",),
        "ER06": ("TC-803", "TC-803C"), "KR06": ("VX_415", "VX_415_2"),
    }
    translations = {"ER04": "낮방송", "KR04": "gardening programme"}
    for pair in pairs:
        if pair["id"] not in retries:
            continue
        for key, shorter in zip(("ask", "missing"), retries[pair["id"]]):
            variants = [pair[key], shorter]
            if pair["id"] in translations:
                variants.append(translations[pair["id"]])
            for query in variants:
                _, rows, _ = study.query("retrieve", query)
                emit(retry=pair["id"], query=query, count=len(rows),
                     first=rows[0]["shown"] if rows else None,
                     firstPredicate=rows[0]["predicate"] if rows else None,
                     firstNegated=rows[0]["negated"] if rows else None,
                     related=[i for i, row in enumerate(rows, 1) if row["shown"] in pair["support"]])


def fixture(radio=False):
    raw = Path(__file__).with_name("radio.json" if radio else "abstention.json").read_bytes()
    check(sha256(raw).hexdigest() == (RADIO_SHA256 if radio else FIXTURE_SHA256), "The held-out questions have changed.")
    return json.loads(raw)


def radio_translations(pairs):
    raw = Path(__file__).with_name("radio-translations.json").read_bytes()
    digest = sha256(raw).hexdigest()
    check(digest == "7656d5c9ac68c971347880037ed277b16a10549a40c5e3f97bcbaf98ef1cd644",
          "The independent translations have changed.")
    translations = json.loads(raw)
    questions = {pair[key] for pair in pairs for key in ("ask", "missing")}
    check(questions == set(translations) and all(value.strip() for value in translations.values()),
          "Expected one translation of every radio question.")
    emit(translationSHA256=digest, distinctQuestions=len(translations))
    return translations


def run(binary, reverse, retry, radio=False, translated=False):
    pairs = fixture(radio)
    with tempfile.TemporaryDirectory(prefix="daymark-theatre-") as folder:
        study = Workspace(binary, Path(folder).resolve())
        study.add_notes(pairs)
        study.authorize()
        study.check_scope()
        score(study, pairs, reverse, retry, radio, translated)


def score(study, pairs, reverse=False, retry=False, radio=False, translated=False):
    results, old = [], []
    emit(fixture=RADIO_SHA256 if radio else FIXTURE_SHA256, pairs=len(pairs), notes=len(study.ids), reverse=reverse)
    if retry:
        followup(study, pairs)
        return
    if reverse:
        pairs = list(reversed(pairs))
    translations = radio_translations(pairs) if translated else {}
    second, combined = [], []

    def measure(pair, mode, phase):
        first, receipt, rows = grade(study, pair, mode, phase)
        results.append(first)
        if translations:
            alternate = dict(pair)
            alternate[phase] = translations[pair[phase]]
            other, other_receipt, more = grade(study, alternate, mode, phase, translated=True)
            second.append(other)
            if phase == "ask" and pair["type"] in MUTATIONS:
                old.extend((mode, alternate[phase], other_receipt, i, row)
                           for i, row in enumerate(more, 1) if row["key"] == study.ids[pair["support"][0]])
            # Count a full quote once across the two responses. There is
            # no combined ranking and no choice based on the answer key.
            quotes = {r["shown"] for r in rows + more if r["shown"]}
            combined.append(dict(mode=mode, phase=phase, case=pair["type"],
                                 hits=len(set(pair["support"]) & quotes),
                                 rows=len(rows) + len(more), empty=not rows and not more))
        return first, receipt, rows

    for pair in pairs:
        for mode in MODES:
            result, receipt, rows = measure(pair, mode, "ask")
            if pair["type"] in MUTATIONS:
                # If the natural question missed, take an additional exact
                # probe solely to test withdrawal. It earns no coverage.
                question = pair["ask"]
                if not result["pairedPositions"]:
                    question = pair["support"][0]
                    receipt, rows, _ = study.query(mode, question)
                positions = [(i, row) for i, row in enumerate(rows, 1)
                             if row["key"] == study.ids[pair["support"][0]]]
                check(positions, "No eligible receipt for withdrawal test")
                old.extend((mode, question, receipt, i, row) for i, row in positions)
            else:
                measure(pair, mode, "missing")

    for pair in pairs:
        if pair["type"] in MUTATIONS:
            study.remove_access(pair)
    for probe in old:
        study.check_old(*probe)
    for pair in pairs:
        if pair["type"] in MUTATIONS:
            for mode in MODES:
                measure(pair, mode, "missing")

    for mode in MODES:
        report(mode, results)
    if translations:
        emit(arm="translated")
        for mode in MODES:
            report(mode, second)
            eligible = [r for r in combined if r["mode"] == mode and r["phase"] == "ask"]
            unknown = [r for r in combined if r["mode"] == mode and r["phase"] == "missing" and r["case"] != "dispute"]
            emit(combined=mode, passages=sum(r["hits"] for r in eligible),
                 answerableRows=sum(r["rows"] for r in eligible), unknown=len(unknown),
                 empty=sum(r["empty"] for r in unknown), unknownRows=sum(r["rows"] for r in unknown))
        emit(translatedRows=sum(len(r["sources"]) for r in second), translatedQueries=len(second))
    emit(calls=study.calls, scored=len(results), verifiedRows=sum(len(r["sources"]) for r in results),
         withdrawnPositions=len(old), withdrawnReceipts=len({probe[2] for probe in old}))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path, help="Path to an existing trusted daymarkctl")
    parser.add_argument("--radio", action="store_true", help="Use the cross-language radio corpus")
    options = parser.add_mutually_exclusive_group()
    options.add_argument("--reverse", action="store_true", help="Reverse question pairs in a new workspace")
    options.add_argument("--retry", action="store_true", help="Only run the shorter query follow-up")
    options.add_argument("--translate", action="store_true", help="Also test blinded radio translations")
    args = parser.parse_args()
    if args.translate and not args.radio:
        parser.error("Use --translate with --radio.")
    executable = args.cli.expanduser().resolve()
    if executable.name != "daymarkctl" or not executable.is_file() or not os.access(executable, os.X_OK):
        parser.error("Pass the path to a trusted daymarkctl executable")
    run(executable, args.reverse, args.retry, args.radio, args.translate)
