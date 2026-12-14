"""Compare two real session receipts in a disposable, text-only workspace."""
from contextlib import redirect_stderr, redirect_stdout
import io
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
from unittest.mock import patch

from integration import BINARY, command
from memory import new, put

SCRIPTS = Path(__file__).resolve().parents[2] / "Integrations/daymark-handoff/scripts"
sys.path.insert(0, str(SCRIPTS))
import brief
from daymark_workspace import DaymarkCLI


def check(folder):
    os.environ.update(HOME=str(folder), CFFIXED_USER_HOME=str(folder), TMPDIR=str(folder),
                      DAYMARK_DATABASE=str(folder / "한글 #1.sqlite"))
    project = command("project", "add", "--name", "본문")["id"]
    other = command("project", "add", "--name", "Foreign")["id"]
    task = command("task", "add", "--title", "Radio", "--project", project)["id"]
    hidden = command("task", "add", "--title", "Radio", "--project", other)["id"]
    note = command("note", "add", "--title", "Art", "--task", task, "--body",
                   "Gallery uses Cobalt.\nGallery depends on Printer.\n갤러리는 서울에 있습니다.")
    command("note", "add", "--title", "Art", "--task", hidden, "--body", "Gallery uses Lavender.")
    policy = dict(id="00000000-0000-4000-8000-000000000029", enabled=True,
                  providers=["projects", "library", "tasks", "statements"], toolProjectID=project,
                  exclusions=[], approved=[], allowTools=True, allowProposals=False, autoBrief=False,
                  offerConsolidation=False, budget=2000, indexOnLoopback=False,
                  embedding=dict(provider="off", service=dict(endpoint="http://127.0.0.1:8765/v1",
                                 model="intfloat/multilingual-e5-small", revision="v1", dimension=384,
                                 template="e5", pooling="mean")))

    def authorize(**changes):
        put("memoryPolicy", dict(policy, revision=new(), **changes))

    questions = ["Gallery", "갤러리는 어디에 있나요?"]
    args = [str(SCRIPTS / "brief.py"), "--cli", str(BINARY), "--paired", "--project"]

    def invoke(value, *options, scope=project, fails=False):
        data = value if isinstance(value, bytes) else json.dumps(value, ensure_ascii=False).encode()
        result = subprocess.run([sys.executable, "-B", *args, scope, *options],
                                input=data, capture_output=True, timeout=20)
        assert b"Lavender" not in result.stdout + result.stderr
        if fails:
            assert result.returncode and not result.stdout and result.stderr
            assert all(key not in result.stderr for key in (b"Traceback", b"Gallery", b"Cobalt"))
            return
        assert result.returncode == 0 and not result.stderr, result.stderr
        comparison = json.loads(result.stdout)
        assert set(comparison) == {"briefings", "sharedPositions"}
        left, right = comparison["briefings"]
        assert left["receipt"] != right["receipt"]
        identities = []
        for card in (left, right):
            assert set(card) == {"receipt", "project", "untrustedEvidence"} and card["project"] == scope
            receipt = ("--project", scope, "--receipt", card["receipt"])
            current = command("memory", "explain", *receipt)
            assert not current["changed"] and current["budget"] == 500 and current["count"] <= 6
            assert len(current["context"].encode()) <= current["bytes"] == 1450
            assert card["untrustedEvidence"] == [json.loads(row) for row in current["context"].split("\n")[1:]]
            # Independently resolve each numbered position to check the mapping.
            keys = []
            for i in range(1, current["count"] + 1):
                fact = command("memory", "evidence", *receipt, "--position", str(i))["fact"]
                assert fact["current"] and fact["project"] == scope
                assert fact["id"].encode() not in result.stdout and fact["revision"].encode() not in result.stdout
                keys.append((fact["id"], fact["revision"]))
            identities.append(keys)
        expected = [[i, j] for i, a in enumerate(identities[0], 1)
                    for j, b in enumerate(identities[1], 1) if a == b]
        assert comparison["sharedPositions"] == expected
        return comparison

    authorize()
    for bad in (b"", b"\xff", b'[["a"],"b"]', b'["a","\\ud800"]', b"[" * 2000 + b"]" * 2000,
                [], ["Gallery"], ["a", "b", "c"], "Gallery", {"a": "b"}, [False, "Gallery"],
                ["Gallery", "  "], ["Gallery", "Gallery"], [" GALLERY  plan", "gallery plan "],
                ["가", "\u1100\u1161"], ["Gallery", "가" * 1366]):
        invoke(bad, fails=True)
    for flag in (("--receipt", new()), ("--position", "1"), ("--dispute",), ("--source", "1")):
        invoke(questions, *flag, fails=True)
    invoke(questions, scope=other, fails=True)
    padded = json.dumps(questions, ensure_ascii=False).encode().ljust(4096)
    invoke(padded + b"\n", fails=True)
    both = invoke(padded)
    assert "Cobalt" in str(both["briefings"][0]) and "서울" in str(both["briefings"][1])
    assert any(i != j for i, j in both["sharedPositions"])
    assert invoke(["Gallery uses Cobalt", "Which colour does Gallery use?"])["sharedPositions"]

    for subject in ("Poppy", "Mist"):
        for n in range(8):
            command("note", "add", "--title", f"{subject}{n}", "--task", task,
                    "--body", f"{subject} depends on {subject}{n}.")
    separate = invoke(["Poppy", "Mist"])
    assert not separate["sharedPositions"] and all(row["untrustedEvidence"] for row in separate["briefings"])

    # Interleave a real edit or a revoked grant with the packaged CLI calls.
    # Nothing from the first result should be printed if a later read fails.
    original = DaymarkCLI.run

    def interrupt(change):
        calls = []

        def run(client, group, action, **kwargs):
            response = original(client, group, action, **kwargs)
            assert response.returncode == 0 or action == "explain"
            calls.append(action)
            if len(calls) == 2:
                change()
            return response

        output, errors = io.StringIO(), io.StringIO()
        data = io.TextIOWrapper(io.BytesIO(json.dumps(questions).encode()))
        with patch.object(DaymarkCLI, "run", run), patch.object(sys, "argv", [*args, project]), \
                patch.object(sys, "stdin", data), redirect_stdout(output), redirect_stderr(errors):
            try:
                brief.main()
            except SystemExit as exc:
                assert exc.code == 1
            else:
                raise AssertionError("Expected a stale or unavailable briefing to be refused")
        assert calls[:3] == ["session_start", "session_start", "explain"]
        assert not output.getvalue() and "No evidence" in errors.getvalue() and "Gallery" not in errors.getvalue()

    interrupt(lambda: command("note", "update", "--id", note["id"], "--body", "A replacement."))
    interrupt(lambda: authorize(allowTools=False))
    invoke(questions, fails=True)
    authorize(providers=[])
    empty = invoke(questions)
    assert not empty["sharedPositions"] and not any(item["untrustedEvidence"] for item in empty["briefings"])
    print("Paired handoffs passed Korean and English citations, isolation, unrelated queries, edits and revoked access.")


if __name__ == "__main__":
    with TemporaryDirectory(prefix="daymark-paired-") as folder:
        check(Path(folder).resolve())
