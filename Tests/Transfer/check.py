"""Offline transfer regressions. Run with Python 3.9+ and Git from a checkout.

All files, including the tiny Git history, are synthetic. No applications,
archive members, network services or existing release files are used as code.
"""
from contextlib import redirect_stdout
from hashlib import sha256
import importlib.util
from io import StringIO
import json
import os
from pathlib import Path
import stat
import subprocess
from tempfile import TemporaryDirectory
import unittest
import warnings
from zipfile import ZipFile, ZipInfo


SCRIPT = Path(__file__).resolve().parents[2] / "scripts/verify-transfer.py"
SPEC = importlib.util.spec_from_file_location("verify_transfer", SCRIPT)
verify = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(verify)

PREFIX = "Daymark-Transfer/"
CAPACITY = "Delivery/Daymark-Capacity.html"
REPLAY = "Delivery/Daymark-Memory-Replay.html"
MANIFEST = "Daymark manifest.json"
SUMS = "SHA256SUMS"
IMAGE = "Delivery/Daymark-1.0.0.dmg"


def line(name, data):
    return f"{sha256(data).hexdigest()}  {name}\n".encode()


def transfer():
    files = {
        "Start Here.md": b"Start here",
        CAPACITY: b"Six jobs",
        REPLAY: b"Twenty bilingual examples",
        "Delivery/Daymark-Tour.html": b"Guide",
        "Delivery/Daymark.bundle": b"Fixture bundle",
        "Delivery/Daymark-source.zip": b"Source",
        "Delivery/Daymark-skills.zip": b"Skills",
        "Delivery/Daymark-ideas.zip": b"Queue",
    }
    for key in (IMAGE, "Daymark-Delivery.zip", "Delivery/Daymark-Changes.zip"):
        files[key] = key.encode()
        files[key + ".sha256"] = line(Path(key).name, files[key])
    rows = [dict(path=Path(key).name, size=len(data), sha256=sha256(data).hexdigest())
            for key, data in files.items() if key.startswith("Delivery/")]
    files[MANIFEST] = json.dumps(dict(version=1, files=rows)).encode()
    files[SUMS] = b"".join(line(key, data) for key, data in files.items())
    return files


class Envelope(unittest.TestCase):
    def check(self, files):
        with TemporaryDirectory() as temporary:
            root = Path(temporary)
            archive = root / "test.zip"
            target = root / "checked"
            target.mkdir()
            with ZipFile(archive, "x") as z:
                for name, data in files.items():
                    z.writestr(PREFIX + name, data)
            with redirect_stdout(StringIO()):
                verify.read_outer(archive, target)
            return {file.name: file.read_bytes() for file in target.iterdir()}

    def test_valid(self):
        files = transfer()
        self.assertEqual(len(files[SUMS].splitlines()), 15)
        self.assertEqual(len(json.loads(files[MANIFEST])["files"]), 11)
        expected = {name: files["Delivery/" + name] for name in
                    ("Daymark.bundle", "Daymark-source.zip", "Daymark-skills.zip", "Daymark-ideas.zip")}
        self.assertEqual(self.check(files), expected)

    def test_required_members(self):
        for name in (CAPACITY, REPLAY, "Delivery/extra.md"):
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, "missing or extra"):
                files = transfer()
                if name in files:
                    del files[name]
                else:
                    files[name] = b"Extra"
                self.check(files)

    def test_damaged_payload(self):
        files = transfer()
        files[CAPACITY] += b"!"
        with self.assertRaisesRegex(ValueError, "Checksum mismatch"):
            self.check(files)

    def test_incomplete_or_duplicate_checksums(self):
        files = transfer()
        first, rest = files[SUMS].split(b"\n", 1)
        for new_table, reason in ((rest, "Incomplete"), (first + b"\n" + files[SUMS], "duplicate")):
            with self.subTest(reason=reason), self.assertRaisesRegex(ValueError, reason):
                self.check({**files, SUMS: new_table})

    def test_rehashed_metadata(self):
        # Recompute the outer table so each inner consistency check must run.
        for key, reason in ((MANIFEST, "manifest mismatch"), (IMAGE + ".sha256", "Nested checksum mismatch")):
            files = transfer()
            if key == MANIFEST:
                manifest = json.loads(files[key])
                manifest["files"][0]["size"] += 1
                files[key] = json.dumps(manifest).encode()
            else:
                files[key] = line(Path(IMAGE).name, b"different bytes")
            del files[SUMS]
            files[SUMS] = b"".join(line(name, value) for name, value in files.items())
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, reason):
                self.check(files)

    def test_names_and_types(self):
        for name in ("../outside", "/absolute", "a/../b", "a//b", "a/./b", "a\\b"):
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, "ZIP member path"):
                self.check({name: b"Invalid"})
        with TemporaryDirectory() as temporary:
            archive = Path(temporary) / "bad.zip"
            link = ZipInfo("link")
            link.create_system = 3
            link.external_attr = (stat.S_IFLNK | 0o777) << 16
            with ZipFile(archive, "x") as z:
                z.writestr(link, b"outside")
            with ZipFile(archive) as z, self.assertRaisesRegex(ValueError, "ordinary ZIP members"):
                verify.entries(z)
            with ZipFile(archive, "w") as z, warnings.catch_warnings():
                warnings.filterwarnings("ignore", message="Duplicate name")
                z.writestr("same", b"a")
                z.writestr("same", b"b")
            with ZipFile(archive) as z, self.assertRaisesRegex(ValueError, "Duplicate ZIP member"):
                verify.entries(z)


class Queue(unittest.TestCase):
    def test_only_linked_notes(self):
        # Exercise restore() with a real local bundle containing two text files.
        with TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            repo = root / "seed"
            repo.mkdir()
            env = dict(PATH=os.environ["PATH"], HOME=str(root), TMPDIR=str(root),
                       GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
                       GIT_ALLOW_PROTOCOL="file", GIT_TERMINAL_PROMPT="0")

            def git(*args):
                return subprocess.check_output(["git", *args], cwd=repo, env=env, timeout=20)

            git("init", "--quiet", "--template=", "--initial-branch=main")
            (repo / "Integrations").mkdir()
            (repo / "Integrations/Example.md").write_text("Example")
            (repo / "Readme.md").write_text("Readme")
            git("add", "Integrations", "Readme.md")
            git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                "commit", "--quiet", "-m", "Two fixture documents")
            head = git("rev-parse", "HEAD").decode().strip()
            git("bundle", "create", root / "Daymark.bundle", "refs/heads/main", "HEAD")
            git("archive", "--format=zip", "--prefix=Daymark/", "-o", root / "Daymark-source.zip", head)
            git("archive", "--format=zip", "--prefix=Daymark-skills/", "-o", root / "Daymark-skills.zip",
                head + ":Integrations")

            def restore(notes):
                with TemporaryDirectory(dir=root) as scratch:
                    target = Path(scratch)
                    for name in ("Daymark.bundle", "Daymark-source.zip", "Daymark-skills.zip"):
                        (target / name).write_bytes((root / name).read_bytes())
                    with ZipFile(target / "Daymark-ideas.zip", "x") as z:
                        for name, data in notes.items():
                            z.writestr(name, data)
                    with redirect_stdout(StringIO()):
                        verify.restore(target, head)

            index = {"Ideas.md": b"[Review](ideation-01.md)"}
            good = {**index, "ideation-01.md": b"Review"}
            restore(good)
            for notes in (index, {**good, "ideation-02.md": b"Unlisted draft"}):
                with self.subTest(names=list(notes)), self.assertRaisesRegex(ValueError, "Missing or unlisted"):
                    restore(notes)


if __name__ == "__main__":
    unittest.main()
