#!/usr/bin/env python3
"""Verify a trusted, local Daymark transfer and restore its Git history.

Python 3.9+, Git. Does not launch Daymark, run code from the archive or
authenticate a publisher. Supply the complete expected commit when available.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import subprocess
import tempfile
from zipfile import BadZipFile, ZipFile


def require(ok, why):
    if not ok:
        raise ValueError(why)


def entries(archive, prefix=""):
    files = {}
    for entry in archive.infolist():
        path = entry.filename
        require(path.startswith(prefix) and path == entry.orig_filename, "Unexpected ZIP prefix or name")
        local = path[len(prefix):]
        if entry.is_dir() and local == "":
            continue
        parts = PurePosixPath(local)
        require(local and not parts.is_absolute() and ".." not in parts.parts and
                str(parts) == local.rstrip("/") and "\\" not in local,
                "Unexpected ZIP member path")
        if entry.is_dir():
            continue
        mode = entry.external_attr >> 16
        require(not entry.flag_bits & 1 and stat.S_IFMT(mode) in (0, stat.S_IFREG),
                "Expected ordinary ZIP members")
        require(local not in files, "Duplicate ZIP member")
        files[local] = entry
    return files


def checksums(raw):
    found = {}
    for row in raw.decode("utf-8").splitlines():
        match = re.fullmatch(r"([a-f0-9]{64}) [ *](.+)", row)
        require(match and match[2] not in found, "Malformed or duplicate checksum line")
        found[match[2]] = match[1]
    return found


def read_outer(path, tmp):
    with ZipFile(path) as z:
        files = entries(z, "Daymark-Transfer/")
        disk = [name for name in files if re.fullmatch(r"Delivery/Daymark-[0-9]+(?:\.[0-9]+)*\.dmg", name)]
        require(len(disk) == 1, "Expected one versioned disk image")
        image = disk[0]
        companion = "Daymark-Delivery.zip"
        changes = "Delivery/Daymark-Changes.zip"
        recorded = "Daymark manifest.json"
        sums = "SHA256SUMS"
        essentials = {"Start Here.md", recorded, sums, companion, companion + ".sha256",
                      image, image + ".sha256", changes, changes + ".sha256",
                      "Delivery/Daymark.bundle", "Delivery/Daymark-Tour.html", "Delivery/Daymark-Capacity.html",
                      "Delivery/Daymark-Memory-Replay.html",
                      "Delivery/Daymark-source.zip", "Delivery/Daymark-skills.zip", "Delivery/Daymark-ideas.zip"}
        require(files.keys() == essentials, "Transfer contains missing or extra files")
        require(all(0 < entry.file_size < 2**30 for entry in files.values()), "Invalid member size")
        require(files[sums].file_size < 65536 and files[recorded].file_size < 65536, "Metadata too large")
        expected = checksums(z.read(files[sums]))
        require(expected.keys() == essentials - {sums}, "Incomplete checksum table")
        manifest_rows = {}
        for name in sorted(expected):
            hasher = hashlib.sha256()
            with z.open(files[name]) as stream:
                for block in iter(lambda: stream.read(1024 * 1024), b""):
                    hasher.update(block)
            require(hasher.hexdigest() == expected[name], f"Checksum mismatch in {name}")
            if name.startswith("Delivery/"):
                leaf = PurePosixPath(name).name
                manifest_rows[leaf] = dict(path=leaf, size=files[name].file_size, sha256=expected[name])
                if name.endswith((".bundle", "-source.zip", "-skills.zip", "-ideas.zip")):
                    with z.open(files[name]) as f, (tmp / leaf).open("xb") as out:
                        shutil.copyfileobj(f, out)
        for name in (image, companion, changes):
            require(checksums(z.read(files[name + ".sha256"])) == {PurePosixPath(name).name: expected[name]},
                    f"Nested checksum mismatch in {name}")
        manifest = json.loads(z.read(files[recorded]))
        require(manifest.keys() == {"version", "files"} and manifest["version"] == 1 and
                isinstance(manifest["files"], list) and
                sorted(manifest["files"], key=lambda row: row["path"]) ==
                [manifest_rows[k] for k in sorted(manifest_rows)], "Delivery manifest mismatch")
        print(f"Verified {len(files)} files, {len(expected)} checksums, 3 sidecars and {len(manifest_rows)} Delivery entries")


def restore(tmp, expected):
    # Files come only from the local bundle. No remote, account, global
    # filters, credential helper or package dependencies are needed.
    env = dict(PATH=os.environ["PATH"], HOME=str(tmp), TMPDIR=str(tmp),
               GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull,
               GIT_ALLOW_PROTOCOL="file", GIT_TERMINAL_PROMPT="0")
    tree = tmp / "Daymark"
    bundle = tmp / "Daymark.bundle"

    def git(*args):
        return subprocess.check_output(["git", *args], cwd=tmp, env=env,
                                       stderr=subprocess.PIPE, timeout=120)

    git("clone", "--quiet", "--branch", "main", str(bundle), str(tree))
    git("-C", str(tree), "fsck", "--full", "--no-dangling")
    git("-C", str(tree), "bundle", "verify", str(bundle))
    head = git("-C", str(tree), "rev-parse", "HEAD").decode().strip()
    require(not expected or expected == head, "Unexpected Git revision")
    require(not git("-C", str(tree), "status", "--porcelain"), "Unclean restored checkout")
    tracked = set(git("-C", str(tree), "ls-files", "-z").decode().split("\0")[:-1])
    count = git("-C", str(tree), "rev-list", "--count", "HEAD").decode().strip()
    print(f"Recovered main at {head}, {count} commits, full Git integrity check passed")

    for archive, prefix, subdirectory in [("source", "Daymark/", ""), ("skills", "Daymark-skills/", "Integrations/")]:
        with ZipFile(tmp / f"Daymark-{archive}.zip") as z:
            records = entries(z, prefix)
            wanted = {name[len(subdirectory):] for name in tracked if name.startswith(subdirectory)}
            require(records and records.keys() == wanted, f"Unexpected {archive} file list")
            executables = 0
            for name, entry in records.items():
                target = tree / subdirectory / name
                require(target.is_file() and not target.is_symlink(), "Non-file in checkout")
                require(not set(PurePosixPath(name).parts).intersection({".audit", ".git", ".build", "dist"}) and
                        not name.endswith((".gguf", ".sqlite", ".sqlite-wal", ".sqlite-shm", ".dmg", ".bundle")),
                        "Unexpected private artifact")
                require(target.stat().st_size == entry.file_size and target.read_bytes() == z.read(entry),
                        f"Content mismatch in {name}")
                mode = (entry.external_attr >> 16) & 0o111
                require(mode == target.stat().st_mode & 0o111, f"Executable bits differ in {name}")
                executables += bool(mode)
            print(f"Verified {len(records)} {archive} files against checkout, including {executables} executables")
    with ZipFile(tmp / "Daymark-ideas.zip") as z:
        records = entries(z)
        require("Ideas.md" in records and
                all(re.fullmatch(r"(Ideas|ideation-\d+)\.md", n) for n in records), "Unexpected ideas archive")
        for entry in records.values():
            require(entry.file_size < 2**22 and b"/Users/" not in z.read(entry), "Check private paths in ideas")
        linked = set(re.findall(r"\]\((ideation-[0-9]+\.md)\)", z.read("Ideas.md").decode("utf-8")))
        require(records.keys() == linked | {"Ideas.md"}, "Missing or unlisted development queue document")
        print(f"Verified {len(records)} development queue documents")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("transfer", type=Path)
    parser.add_argument("--commit", help="Expected full Git commit ID")
    args = parser.parse_args()
    # Clone inside a private temporary directory. Compare the same permission
    # bits Git would set for a fresh checkout with a conventional umask.
    os.umask(0o022)
    with tempfile.TemporaryDirectory(prefix="daymark-restore-") as directory:
        root = Path(directory).resolve()
        read_outer(args.transfer, root)
        restore(root, args.commit)


if __name__ == "__main__":
    try:
        main()
    except (BadZipFile, ValueError, KeyError, TypeError, OSError, subprocess.SubprocessError) as error:
        raise SystemExit(f"Transfer verification failed. {error}")
