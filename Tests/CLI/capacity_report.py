"""Exercise the actual worker-capacity command and its offline HTML output."""
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
from tempfile import TemporaryDirectory


ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "Integrations/daymark-worker-review/scripts/capacity.py"


def check(cli, folder):
    db = folder / "capacity.sqlite"
    env = dict(os.environ, HOME=str(folder), TMPDIR=str(folder), CFFIXED_USER_HOME=str(folder),
               DAYMARK_DATABASE=str(db), PYTHONDONTWRITEBYTECODE="1")
    env.pop("PYTHONPATH", None)

    def invoke(name, *options, data=b"", fails=False):
        file = folder / (name + ".html")
        previous = file.read_bytes() if file.exists() else None
        proc = subprocess.run([sys.executable, "-B", APP, "--cli", cli, "--slots", "2",
                               "--memory-mib", "12288", "--html", file, *options],
                              input=data, capture_output=True, env=env, cwd=ROOT, timeout=30)
        if fails:
            assert proc.returncode and not proc.stdout and proc.stderr and b"Traceback" not in proc.stderr
            if previous is None:
                assert not file.exists()
            else:
                assert file.read_bytes() == previous
            return proc.stderr
        assert proc.returncode == 0 and not proc.stderr, proc.stderr
        assert stat.S_IMODE(file.stat().st_mode) & 0o077 == 0
        html = file.read_text(encoding="utf-8")
        payload = re.findall(r'<script type="application/json" id="data">(.*?)</script>', html, re.S)
        assert len(payload) == 1 and not any(c in payload[0] for c in "<>&")
        report = json.loads(payload[0])
        assert report["example"] is ("--example" in options)
        result = json.loads(proc.stdout)
        if "--finish-by" in options:
            target = result.pop("target")
            assert target["minutes"] == report["finishBy"]
            match = next((row for row in report["thresholds"] if row["duration"] <= target["minutes"]), None)
            assert target["minimum"] == match and target["fastest"] == report["thresholds"][-1]["duration"]
            assert target["fits"] == bool(match and match["memoryMiB"] <= result["memoryMiB"])
        assert result == dict(jobs=report["jobs"], **report["plans"][0])
        assert str(folder) not in html and str(cli) not in html
        return report, html

    sample, _ = invoke("Sample", "--example")
    assert {job["id"] for job in sample["jobs"]} == set("ABCDEF")
    cases = {(p["slots"], p["memoryMiB"]): p["duration"] for p in sample["plans"]}
    assert cases == {(1, 12288): 75, (2, 12288): 55, (3, 12288): 55, (2, 9216): 64, (2, 18432): 41}
    assert all(plan["optimal"] and plan["duration"] == plan["lowerBound"] for plan in sample["plans"])
    assert b"existing" in invoke("Sample", "--example", fails=True).lower()

    for minute in (37, 38, 41, 55, 67, 80):
        point, _ = invoke(f"Finish {minute}", "--example", "--slots", "3", "--finish-by", str(minute))
        assert [(x["memoryMiB"] // 1024, x["duration"]) for x in point["thresholds"]] == [
            (8, 67), (9, 64), (10, 55), (14, 41), (17, 40), (18, 38)]
    invoke("Zero", "--example", "--finish-by", "0", fails=True)

    # More resources cannot invalidate an already feasible plan. Here the
    # three-worker order beats the first four-worker heuristic by a minute.
    requirements = [(1, 6), (1, 2), (10, 7), (4, 7), (7, 6), (3, 8), (14, 7),
                    (12, 6), (16, 8), (8, 1), (13, 8), (10, 2), (7, 3)]
    parents = {4: [0], 9: [1], 10: [8], 12: [0, 2, 4]}
    jobs = [dict(id=str(i), minutes=minutes, memoryMiB=memory, after=list(map(str, parents.get(i, []))))
            for i, (minutes, memory) in enumerate(requirements)]
    limits = ["--stdin", "--slots", "4", "--memory-mib", "16"]
    batch = json.dumps(jobs).encode()
    report, _ = invoke("Alternatives", *limits, data=batch)
    assert report["thresholds"] == []
    invoke("Too many jobs", *limits, "--finish-by", "100", data=batch, fails=True)
    plans = report["plans"]
    assert plans[0]["duration"] <= 43
    for candidate in plans:
        for possible in plans:
            if (possible["peakMiB"] <= candidate["memoryMiB"] and
                    max(step["lane"] for step in possible["schedule"]) <= candidate["slots"]):
                assert candidate["duration"] <= possible["duration"]
    console = subprocess.run([sys.executable, "-B", APP, *limits], input=batch, capture_output=True,
                             check=True, cwd=ROOT, env=env, timeout=30)
    assert json.loads(console.stdout) == dict(jobs=report["jobs"], **plans[0])

    title = '한글 </script><b id="private-proof-234">paper & ink</b>'
    batch = json.dumps([dict(id="Print", title=title, minutes=8, memoryMiB=1024)]).encode()
    hidden, html = invoke("Without titles", "--stdin", data=batch)
    assert "title" not in hidden["jobs"][0] and "paper & ink" not in html and "private-proof-234" not in html
    shown, html = invoke("한글 proof", "--stdin", "--titles", data=batch)
    assert shown["jobs"][0]["title"] == title
    assert title not in html and '<b id="private-proof-234">' not in html
    assert html.count("</script>") == APP.with_suffix(".html").read_text(encoding="utf-8").count("</script>")
    duplicate = b'[{"id":"A","minutes":1,"minutes":2,"memoryMiB":2048}]'
    assert b"only once" in invoke("Repeated", "--stdin", data=duplicate, fails=True)
    invoke("Oversize", "--stdin", data=batch + b" " * 262144, fails=True)
    assert not db.exists(), "Example or stdin mode opened a workspace"

    def fixture(group, command, **args):
        result = subprocess.run([cli, group, command, "--json", "-"], env=env, cwd=folder, timeout=20,
                                input=json.dumps(args).encode(), check=True, capture_output=True)
        return json.loads(result.stdout)

    project = fixture("project", "add", name="Private project")["id"]
    other = fixture("project", "add", name="Outside")["id"]
    fixture("task", "add", title="Other title", duration=7, project=other)
    first = fixture("task", "add", title="Artwork", duration=15, project=project, notes="Private note")["id"]
    second = fixture("task", "add", title="Printing", duration=30, project=project)["id"]
    third = fixture("task", "add", title="인쇄 확인", duration=10, project=project, prerequisites=[first, second])["id"]
    before = fixture("task", "list", project=project)
    options = ["--project", project.lower(), "--each-mib", "6144"]
    anonymous, unnamed = invoke("Anonymous", *options)
    named, identified = invoke("Named", *options, "--titles")
    assert all("title" not in job for job in anonymous["jobs"])
    assert {job["title"] for job in named["jobs"]} == {"Artwork", "Printing", "인쇄 확인"}
    assert "인쇄 확인" not in unnamed and "인쇄 확인" in identified
    assert anonymous["plans"] == named["plans"]
    for html in (unnamed, identified):
        for private in (project, other, first, second, third, "Private project", "Other title", "Private note"):
            assert private.lower() not in html.lower()
    base = named["plans"][0]
    assert base["duration"] == 40 and base["peakMiB"] == 12288 and base["optimal"]
    final_id = next(job["id"] for job in named["jobs"] if job["title"] == "인쇄 확인")
    assert next(row["start"] for row in base["schedule"] if row["id"] == final_id) == 30
    assert fixture("task", "list", project=project) == before
    print("Capacity reports passed examples, scoped projects, private output, escaped titles and safe file creation.")


if __name__ == "__main__":
    with TemporaryDirectory(prefix="daymark-capacity-report-") as directory:
        check(Path(sys.argv[1]).resolve(), Path(directory))
