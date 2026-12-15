#!/usr/bin/env python3
"""Run the native search interaction checks against an installed copy of the
trusted package helper and a separately supplied local Qwen weight file.

Use a DEBUG build from swift build --product Daymark. Requires a Mac login
session. The synthetic workspace and model copy live in a disposable home.
"""
import argparse
import hashlib
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

MODEL = "Qwen3-Embedding-0.6B-Q8_0.gguf"
DIGEST = "06507c7b42688469c4e7298b0a1e16deff06caf291cf0a5b278c308249c3e439"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=Path)
    parser.add_argument("weights", type=Path)
    parser.add_argument("--debug", type=Path, default=Path(".build/debug"))
    parser.add_argument("--output", type=Path, default=Path(".audit/meaning-native"))
    args = parser.parse_args()
    digest = hashlib.sha256()
    with args.weights.open("rb") as source:
        for block in iter(lambda: source.read(1 << 20), b""):
            digest.update(block)
    if digest.hexdigest() != DIGEST:
        raise SystemExit("Expected the pinned Qwen3 embedding weights.")
    binary = args.debug / "Daymark"
    if b"DAYMARK_CHECK_MEANING_HOME" not in binary.read_bytes():
        raise SystemExit("Build the current DEBUG Daymark executable first.")
    with tempfile.TemporaryDirectory(prefix="daymark-meaning-") as scratch:
        root = Path(scratch).resolve()
        home = root / "home"
        models = home / "Library/Application Support/Daymark/Models"
        models.mkdir(parents=True)
        shutil.copyfile(args.weights, models / MODEL)
        bundle = root / "Preview.app/Contents"
        program = bundle / "MacOS/Daymark"
        program.parent.mkdir(parents=True)
        shutil.copy2(binary, program)
        for part in ("Helpers", "Frameworks", "Resources"):
            shutil.copytree(args.package / "Contents" / part, bundle / part)
        shutil.copy2(args.debug / "libdaymark_memory.dylib", bundle / "Frameworks")
        info = dict(CFBundleExecutable="Daymark", CFBundleIdentifier="app.daymark.preview.meaning",
                    CFBundlePackageType="APPL", CFBundleName="Daymark Search Checks", LSUIElement=True)
        (bundle / "Info.plist").write_bytes(plistlib.dumps(info))
        subprocess.run(["codesign", "--force", "--sign", "-", "--timestamp=none", bundle.parent], check=True)
        captures = root / "captures"
        captures.mkdir()
        env = dict(PATH="/usr/bin:/bin:/usr/sbin:/sbin", HOME=str(home), CFFIXED_USER_HOME=str(home),
                   TMPDIR=str(root), DAYMARK_DATABASE=str(root / "unused.sqlite"),
                   DAYMARK_PREVIEW=str(captures), DAYMARK_WIDTH="1220", DAYMARK_HEIGHT="832",
                   DAYMARK_PAGES="dashboard", DAYMARK_EMPTY="0", DAYMARK_QUICK_SEARCH_CHECKS="1",
                   DAYMARK_CHECK_MEANING_HOME=str(home))
        run = subprocess.run([program], cwd=root, env=env, stdout=subprocess.PIPE, text=True, timeout=180)
        print(run.stdout, end="")
        run.check_returncode()
        if "Quick search interaction checks passed." not in run.stdout:
            raise SystemExit("The quick-search checks did not run.")
        args.output.mkdir(parents=True, exist_ok=True)
        for lang in ("english", "korean", "task-english", "task-korean"):
            shutil.copy2(captures / ("meaning-" + lang + ".png"), args.output)


if __name__ == "__main__":
    main()
