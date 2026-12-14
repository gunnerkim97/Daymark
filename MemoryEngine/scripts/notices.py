"""Regenerate the dependency notices after a locked Cargo build."""
import json
import pathlib
import subprocess

base = pathlib.Path(__file__).resolve().parents[1]
packages = json.loads(subprocess.check_output(
    ["cargo", "metadata", "--locked", "--offline", "--format-version=1"],
    cwd=base, text=True,
))["packages"]

result = [
    "Third-party notices for the Daymark memory engine",
    "Includes build-only dependencies. For each crate with an MIT option,",
    "this distribution uses the MIT grant. Unicode data terms also appear",
    "where applicable. These grants cover the named dependencies.",
    "For the Rust standard library, see RustLibraryNotices.html in the app.",
]
for p in sorted(packages, key=lambda entry: entry["id"]):
    if p["name"] == "daymark-memory":
        continue
    path = pathlib.Path(p["manifest_path"]).parent
    if p["license"] not in {
        "MIT", "Unlicense OR MIT", "Zlib OR Apache-2.0 OR MIT",
        "MIT OR Apache-2.0", "(MIT OR Apache-2.0) AND Unicode-3.0",
    }:
        raise RuntimeError("Review changed license terms for " + p["name"])
    result += ["", "=" * 72, p["name"] + " " + p["version"], p["license"], ""]
    files = sorted(path.glob("LICENSE-MIT*"))
    if len(files) != 1:
        raise RuntimeError("Locate the MIT notice for " + p["name"])
    if "Unicode-3.0" in p["license"]:
        files.append(path / "LICENSE-UNICODE")
    for file in files:
        result += [line.rstrip() for line in file.read_text().strip().splitlines()]
        result.append("")

(base / "THIRD_PARTY.txt").write_text("\n".join(result).rstrip() + "\n")
