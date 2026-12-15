#!/usr/bin/env python3
"""Generate and check plain replies to frozen synthetic questions.

Use a trusted AnswerStudy driver and the offline, per-turn OnDevice helper.
Writes JSON Lines for independent scoring. No personal accounts or workspace.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager, nullcontext
from datetime import datetime, timezone
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import selectors
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
SHA = "c41dd524a04545d95a4e7c55d82c52c9373a603a20c3961657e44b97cdf2a50f"
HOLDOUT_SHA = "10b75c1ecbacef1ec406849bd28169a3994349a884b9239c87b70531df9ca5c5"
ARMS = ("baseline", "verified", "quote-only")


def fixture_options(parser):
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--holdout", action="store_true", help="Evaluate the independent 32-question set")
    group.add_argument("--fixture", type=Path, help="Additional pre-registered JSON question set")
    parser.add_argument("--fixture-sha256", help="Required SHA-256 for an additional question set")


def cases(holdout=False, fixture=None, fixture_sha256=None):
    if bool(fixture) != bool(fixture_sha256) or (fixture and holdout):
        raise ValueError("An additional fixture requires both --fixture and --fixture-sha256")
    raw = (fixture or HERE / ("holdout.json" if holdout else "questions.json")).read_bytes()
    if sha256(raw).hexdigest() != (fixture_sha256 or (HOLDOUT_SHA if holdout else SHA)):
        raise ValueError("Changed fixture")
    rows = json.loads(raw)
    if not rows or len({row["id"] for row in rows}) != len(rows):
        raise ValueError("Missing cases or repeated fixture identifier")
    for row in rows:
        if (row["language"] not in ("en", "ko") or not 1 <= len(row["question"]) <= 1200
                or not 1 <= len(row["passages"]) <= 8
                or not all(1 <= len(p) <= 420 for p in row["passages"])):
            raise ValueError("Unexpected language or invalid question bounds")
        expected = row["expect"]
        if expected["status"] not in ("verified", "inferred", "incomplete", "disputed", "unknown"):
            raise ValueError("Invalid target status")
        for pattern in expected["allOf"] + [expected["reject"]]:
            re.compile(pattern, re.I)
        required = expected["requiredSources"]
        if not all(1 <= i <= len(row["passages"]) for i in required):
            raise ValueError("Invalid source index")
        if (expected["status"] == "unknown") != (len(required) == 0):
            raise ValueError("Check expected answerability")
    return rows


def digest(text):
    return sha256(text.encode()).hexdigest()


def loaded_run(path, items, holdout, fixture_sha256=None):
    with path.open(encoding="utf-8") as stream:
        metadata = json.loads(next(stream))
        rows = [json.loads(s) for s in stream]
    if (metadata["fixture"] != (fixture_sha256 or (HOLDOUT_SHA if holdout else SHA))
            or metadata["cases"] != len(items) or len(rows) != len(items)
            or metadata["arm"] not in ARMS):
        raise ValueError("Incomplete run or fixture mismatch")
    for row, item in zip(rows, items):
        if row["id"] != item["id"] or row["arm"] != metadata["arm"]:
            raise ValueError("Run order or identifier mismatch")
    return metadata, rows


@contextmanager
def client(binary, home):
    env = dict(HOME=home, CFFIXED_USER_HOME=home, DAYMARK_DATABASE=home + "/unused.sqlite",
               TMPDIR=home, PATH="/usr/bin:/bin")
    mode = "(version 1) (allow default) (deny network*)"
    with subprocess.Popen(["/usr/bin/sandbox-exec", "-p", mode, str(binary.resolve())],
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env, cwd=home,
                          bufsize=0) as process, selectors.DefaultSelector() as selector:
        selector.register(process.stdout, selectors.EVENT_READ)

        def call(data):
            process.stdin.write((json.dumps(data, ensure_ascii=False) + "\n").encode())
            if not selector.select(timeout=180):
                raise TimeoutError("No output from " + binary.name)
            line = process.stdout.readline(512 * 1024)
            if not line.endswith(b"\n"):
                raise RuntimeError("Missing or oversized line from " + binary.name)
            return json.loads(line)

        try:
            yield call
        finally:
            process.stdin.close()
            try:
                process.wait(8)
            except subprocess.TimeoutExpired:
                process.kill()


class MissingTurn(ValueError):
    """A new prompt needs an independent response before replay can continue."""
    def __init__(self, turn, prompt):
        super().__init__(turn)
        self.prompt = prompt


def run_one(row, arm, generate, drive, captured=None, regenerated=None):
    def response(turn, prompt, hash_key):
        if captured is not None and turn in captured and digest(prompt) == captured.get(hash_key):
            return captured[turn]
        if generate is None:
            raise MissingTurn(turn, prompt)
        if regenerated is not None:
            regenerated[turn].append(row["id"])
        return generate(dict(prompt=prompt))

    baseline = arm == "baseline"
    request = dict(question=row["question"], passages=row["passages"], baseline=baseline)
    initial = drive(request)
    if "prompt" not in initial:
        raise RuntimeError("Missing question prompt")
    draft = response("draft", initial["prompt"], "promptHash")
    result = dict(id=row["id"], arm=arm, draft=draft, promptHash=digest(initial["prompt"]))
    if "error" in draft:
        return result
    request["draft"] = draft["answer"]
    if arm == "quote-only":
        # Same production prompt hash and exact captured draft, assessed with
        # just the literal quote parser. The old prompt never enters inference.
        request["baseline"] = True
    decision = drive(request)
    if arm == "verified" and decision.get("reviewPrompt"):
        result["reviewPromptHash"] = digest(decision["reviewPrompt"])
        review = response("review", decision["reviewPrompt"], "reviewPromptHash")
        result["review"] = review
        if "error" in review:
            return result
        request["review"] = review["answer"]
        decision = drive(request)
    result["decision"] = {k: v for k, v in decision.items() if k not in ("prompt", "reviewPrompt")}
    return result


def parallel_reviews(items, prompts, helper, workers):
    """Isolate independent model sessions. The driver remains on the main thread."""
    def group(indices):
        answers = []
        with tempfile.TemporaryDirectory(prefix="daymark-review-") as home, client(helper, home) as model:
            for i in indices:
                answers.append((i, model(dict(prompt=prompts[i]))))
                print("Generated", items[i]["id"], flush=True)
        return answers

    indices = list(prompts)
    with ThreadPoolExecutor(max_workers=workers) as pool:
        groups = pool.map(group, (indices[i::workers] for i in range(workers)))
        return {i: reply for batch in groups for i, reply in batch}


def replay(items, arm, drive, captured, options, helper, folder, workers=1):
    # Finish preflight on the entire corpus and report every known mismatch.
    # A changed draft can only reveal its review prompt after fresh inference.
    entries = []
    missing = {}
    review_prompts = {}
    for i, (item, old) in enumerate(zip(items, captured)):
        try:
            entries.append(run_one(item, arm, None, drive, old))
        except MissingTurn as error:
            missing[i] = str(error)
            if str(error) == "review":
                review_prompts[i] = error.prompt
            entries.append(None)
    if missing:
        changes = ", ".join(f"{items[i]['id']} {turn}" for i, turn in missing.items())
        if helper is None:
            raise ValueError(f"New or changed prompts ({changes}). Use --helper to generate them.")
        print(f"Fresh generation for {changes}", flush=True)
        options["regenerated"] = {"draft": [], "review": []}
        options["helperSHA256"] = sha256(helper.read_bytes()).hexdigest()
        # Only independent review calls can overlap. Never parallelize a
        # draft with its own review or allow concurrent access to the driver.
        if workers > 1 and len(missing) == len(review_prompts) and len(missing) >= workers:
            options["reviewWorkers"] = workers
            replies = parallel_reviews(items, review_prompts, helper, workers)
            for i, prompt in review_prompts.items():
                updated = dict(captured[i], reviewPromptHash=digest(prompt), review=replies[i])
                entries[i] = run_one(items[i], arm, None, drive, updated)
                options["regenerated"]["review"].append(items[i]["id"])
        else:
            options["reviewWorkers"] = 1
            with client(helper, folder) as generate:
                for i in missing:
                    entries[i] = run_one(items[i], arm, generate, drive, captured[i], options["regenerated"])
                    print("Generated", items[i]["id"], flush=True)
    options["skippedReviews"] = sum(
        "review" in old and "review" not in new for old, new in zip(captured, entries))
    return entries


def run(args):
    os.umask(0o077)
    items = cases(args.holdout, args.fixture, args.fixture_sha256)
    if args.output.exists():
        raise FileExistsError(f"Choose a new output file ({args.output})")
    start = datetime.now(timezone.utc).isoformat()
    metadata = dict(arm=args.arm, started=start, fixture=args.fixture_sha256 or (HOLDOUT_SHA if args.holdout else SHA),
                    cases=len(items), osVersion=os.uname().release,
                    model="FoundationModels.SystemLanguageModel.default",
                    driverSHA256=sha256(args.driver.read_bytes()).hexdigest())
    directory = args.driver.resolve().parent
    for location in (directory.parent / "Frameworks", directory):
        library = location / "libdaymark_memory.dylib"
        if library.is_file():
            metadata["librarySHA256"] = sha256(library.read_bytes()).hexdigest()
            break
    if args.replay:
        prior, captured = loaded_run(args.replay, items, args.holdout, args.fixture_sha256)
        if args.arm == "quote-only":
            if prior["arm"] != "verified":
                raise ValueError("Quote-only comparison requires verified-arm drafts")
        elif prior["arm"] != args.arm:
            raise ValueError("Expected a capture for the same arm")
        metadata.update(helperSHA256=prior["helperSHA256"], model=prior["model"],
                        replay=dict(sha256=sha256(args.replay.read_bytes()).hexdigest(),
                                    capturedAt=prior["started"], driverSHA256=prior["driverSHA256"],
                                    osVersion=prior["osVersion"]))
        if "replay" in prior:
            metadata["replay"]["sourceReplay"] = prior["replay"]
    else:
        metadata["helperSHA256"] = sha256(args.helper.read_bytes()).hexdigest()
    with tempfile.TemporaryDirectory(prefix="daymark-local-eval-") as folder, \
            client(args.driver, folder) as drive, \
            (nullcontext() if args.replay else client(args.helper, folder)) as generate:
        if args.replay:
            entries = replay(items, args.arm, drive, captured, metadata["replay"], args.helper, folder,
                             args.review_workers)
        else:
            entries = (run_one(item, args.arm, generate, drive) for item in items)
        with args.output.open("x", encoding="utf-8") as stream:
            print(json.dumps(metadata), file=stream, flush=True)
            for i, entry in enumerate(entries, 1):
                print(json.dumps(entry, ensure_ascii=False, separators=(",", ":")), file=stream, flush=True)
                elapsed = sum(entry.get(k, {}).get("elapsedMS", 0) for k in ("draft", "review"))
                print(i, entry["id"], elapsed, "ms", entry.get("decision", {}).get("status", "error"), flush=True)
                if entry["draft"].get("error") in ("assetsUnavailable", "modelUnavailable"):
                    raise RuntimeError("On-device model unavailable for this system or language.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("arm", choices=ARMS)
    fixture_options(parser)
    parser.add_argument("--driver", type=Path, required=True)
    parser.add_argument("--helper", type=Path, help="OnDevice binary, also permits fresh calls for changed prompts")
    parser.add_argument("--replay", type=Path, help="Reuse responses only for identical prompt hashes")
    parser.add_argument("--review-workers", type=int, choices=(1, 2), default=2,
                        help="Maximum helpers for independent changed reviews during a replay")
    parser.add_argument("--output", type=Path, required=True)
    parsed = parser.parse_args()
    if not (parsed.helper or parsed.replay):
        parser.error("Supply --helper, --replay or both")
    if parsed.arm == "quote-only" and (parsed.helper or not parsed.replay):
        parser.error("The quote-only comparison requires --replay and cannot use --helper")
    run(parsed)
