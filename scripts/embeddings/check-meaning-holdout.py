#!/usr/bin/env python3
"""Evaluate Mac Quick Search Meaning in isolated English and Korean workspaces.

Requires a trusted local Daymark.app with DaymarkVector, prebuilt arm64
DaymarkCore debug objects, and the pinned local Qwen3 model. No downloads.
See docs/audits/mac-meaning.md for methodology and interpretation.
"""
import argparse
import hashlib
import json
from pathlib import Path
import platform
import runpy
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
# Share the package check's model pin and write/network restrictions.
PACKAGE = runpy.run_path(str(HERE / "check-package.py"))
CHECK = PACKAGE["check"]
MODEL = PACKAGE["MODEL"]
HOLDOUT = "77c26b8c30362feaac98ea4872e67c792468f0ccf80d7ce21dbb766c2e7b9e49"


def evaluate(app, core, weights):
    CHECK((platform.system(), platform.machine()) == ("Darwin", "arm64"), "Use an Apple silicon Mac.")
    helper = app / "Contents/Helpers/DaymarkVector"
    CHECK(helper.is_file() and not helper.is_symlink(), "Expected a package with DaymarkVector.")
    objects = sorted((core / "DaymarkCore.build").glob("*.swift.o"))
    CHECK((core / "Modules/DaymarkCore.swiftmodule").is_file() and
          (core / "DaymarkCore.build/MemoryGraphSearch.swift.o").is_file(),
          "Supply current arm64 DaymarkCore debug objects.")
    data = (HERE / "holdout.json").read_bytes()
    CHECK(hashlib.sha256(data).hexdigest() == HOLDOUT, "Unexpected change to holdout.json.")
    CHECK(weights.is_file() and not weights.is_symlink() and weights.stat().st_size == 639150592 and
          PACKAGE["digest"](weights) == PACKAGE["DIGEST"], "Supply the verified local Q8_0 weights.")

    with tempfile.TemporaryDirectory(prefix="daymark-holdout-") as directory:
        root = Path(directory).resolve()
        home, tmp = root / "home", root / "tmp"
        models = home / "Library/Application Support/Daymark/Models"
        models.mkdir(parents=True, mode=0o700)
        tmp.mkdir(mode=0o700)
        contents = root / "Study.app/Contents"
        fixture = contents / "MacOS/fixture"
        fixture.parent.mkdir(parents=True)
        env = dict(HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(tmp),
                   PATH="/usr/bin:/bin", DAYMARK_DATABASE=str(root / "unused.sqlite"))
        prefix = ["/usr/bin/sandbox-exec", "-D", f"ROOT={root}", "-p", PACKAGE["PROFILE"]]

        def run(command, payload=b""):
            name = Path(command[0]).name
            try:
                process = subprocess.run([*prefix, *command], input=payload, capture_output=True,
                                         cwd=root, env=env, timeout=300)
            except subprocess.TimeoutExpired:
                raise SystemExit(f"{name} timed out.") from None
            if process.returncode:
                message = process.stderr.decode("utf-8", errors="replace")
                for path in (root, app, core, weights, ROOT, Path.home()):
                    message = message.replace(str(path), "<local>")
                raise SystemExit(f"{name} failed. {message.strip()[:500]}")
            return process.stdout

        run(["/usr/bin/codesign", "--verify", "--strict", "--deep", app])
        for folder in ("Helpers", "Frameworks"):
            run(["/bin/cp", "-R", app / "Contents" / folder, contents])
        run(["/usr/bin/codesign", "--verify", "--strict", contents / "Helpers/DaymarkVector"])
        run(["/bin/cp", "-cn", weights.resolve(), models / MODEL])
        run(["/usr/bin/swiftc", "-parse-as-library", "-module-cache-path", root / "cache",
             "-I", core / "Modules", *objects, HERE / "MeaningHoldout.swift", "-lsqlite3", "-o", fixture])
        results = []
        for language in ("en", "ko"):
            env["DAYMARK_DATABASE"] = str(root / (language + ".sqlite"))
            results.extend(json.loads(run([fixture, language], data)))
            CHECK((root / (language + ".sqlite")).is_file() and (models / ".qwen-0.lock").is_file(),
                  "Expected an isolated workspace and a local Qwen lease.")
        return results


def report(rows):
    summary = []
    for source in ("en", "ko"):
        for target in ("en", "ko"):
            group = [row for row in rows if row["queryLanguage"] == source and row["noteLanguage"] == target]
            present = [row for row in group if not row["missing"]]
            absent = [row for row in group if row["missing"]]
            CHECK(len(present) == 24 and len(absent) == 4, "Incomplete bilingual evaluation.")
            summary.append(dict(
                direction=source + " → " + target,
                first=sum(row["target"] in row["suggestions"][:1] for row in present),
                firstFour=sum(row["target"] in row["suggestions"][:4] for row in present),
                noSuggestions=sum(not row["suggestions"] for row in present),
                missingWithSuggestions=sum(bool(row["suggestions"]) for row in absent),
                firstMisses=[row["target"] for row in present if row["target"] not in row["suggestions"][:1]],
                missingFirst={row["target"]: next(iter(row["suggestions"]), None) for row in absent},
            ))
    return summary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, default=ROOT / "dist/Daymark.app")
    parser.add_argument("--core", type=Path, default=ROOT / ".build/debug")
    parser.add_argument("--weights", type=Path, default=ROOT / ".build/embed-dev/.build/llama" / MODEL)
    parser.add_argument("--json", action="store_true", help="Include all ranked holdout IDs as JSON.")
    args = parser.parse_args()
    rows = evaluate(args.app.resolve(), args.core.resolve(), args.weights)
    summary = report(rows)
    if args.json:
        print(json.dumps(dict(holdoutSHA256=HOLDOUT, summary=summary, results=rows), ensure_ascii=False, indent=2))
        return
    print("holdout.json SHA-256", HOLDOUT)
    for result in summary:
        print(f"{result['direction']}    first {result['first']}/24    first four {result['firstFour']}/24"
              f"    no suggestions {result['noSuggestions']}/24"
              f"    suggested despite missing target {result['missingWithSuggestions']}/4")
        print("  First-place misses", ", ".join(result["firstMisses"]) or "none")
        print("  Missing target → first suggestion",
              ", ".join(f"{key} → {value or 'none'}" for key, value in result["missingFirst"].items()))


if __name__ == "__main__":
    main()
