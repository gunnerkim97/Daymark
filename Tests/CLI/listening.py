"""App-owned listening records. Callers receive text only on explicit requests."""
import hashlib
import hmac
import json
import os
import pathlib
import sqlite3
import tempfile
import uuid

from integration import command, mcp
from mcp_presets import handshake


def check():
    assert command("listen", "list")["total"] == 0
    audio = str(uuid.uuid4()).upper()
    version = str(uuid.uuid4()).upper()
    digest = hashlib.sha256(b"never transferred").hexdigest()
    code = hmac.new(digest.encode(), ("daymark.listening.v1/" + audio).encode(), hashlib.sha256).hexdigest()
    rows = [
        ("listeningRecording", dict(id=audio, title="Field recording", duration=300000, matchCode=code, clips=[])),
        ("listeningMedia", dict(id=audio, path="Private location", peaks="AAAA", sha256=digest)),
        ("listeningCaptions", dict(id=audio, revision=version, cues=[
            dict(id=0, start=20, end=3000, text="Private transcript"), dict(id=1, start=501, end=720, text="대답"),
            dict(id=2, start=801, end=999, text="An answer")]))
    ]
    with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
        for kind, row in rows:
            db.execute("INSERT INTO records(kind,id,json) VALUES(?,?,?)", (kind, audio, json.dumps(row)))
    ref = ("--id", audio)
    before = command("listen", "list")["items"][0]
    assert before["open"] == 0 and before["durationMs"] == 300000
    assert "Private" not in str(before) and digest not in str(before)
    mark = ("listen", "mark", *ref, "--ifVersion", before["version"], "--title", "Private title",
            "--notes", "Private annotation", "--start", "500")
    command(*mark, "--end", "400", fails=True)
    command(*mark, "--end", "300001", fails=True)
    command(*mark, "--task", str(uuid.uuid4()), fails=True)
    after = command(*mark, "--end", "800")
    command(*mark, fails=True)
    assert after["open"] == 1
    clips = command("listen", "clips", *ref)
    assert clips["items"] == [dict(id=after["marker"], startMs=500, endMs=800, state="open", link=after["link"])]
    assert "Private" not in str(clips) and digest not in str(clips)
    command("listen", "clips", *ref, "--details", "true", fails=True)
    assert command("listen", "clips", *ref, "--state", "reviewed")["total"] == 0
    grant = str(uuid.uuid4()).upper()
    cue = ("listen", "cues", *ref, "--grant", grant)
    command(*cue, "--includeText", "true", fails=True)
    assert "sharedExcerpt" not in clips
    with mcp() as pipe:
        handshake(pipe, True)
        denied = pipe.ask("tools/call", {"name": "daymark_listen_cues", "arguments":
                                         dict(id=audio, grant=grant, includeText=True)})
        assert denied["result"]["isError"] and "Private transcript" not in str(denied)

    def save_captions(shared):
        captions = dict(rows[-1][1], shared=shared, revision=str(uuid.uuid4()).upper())
        with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
            db.execute("INSERT OR REPLACE INTO records(kind,id,json) VALUES(?,?,?)",
                       ("listeningCaptions", audio, json.dumps(captions)))

    save_captions(dict(id=grant, span=dict(start=500, end=1000)))
    exposed = command("listen", "clips", *ref)
    assert exposed["sharedExcerpt"] == dict(grant=grant, startMs=500, endMs=1000)
    command(*cue, fails=True)
    command(*cue, "--includeText", "false", fails=True)
    command("listen", "cues", *ref, "--grant", version, "--includeText", "true", fails=True)
    excerpt = command(*cue, "--includeText", "true")
    assert excerpt["total"] == 2 and "대답" in str(excerpt)
    assert "Private" not in str(excerpt) and digest not in str(excerpt) and code not in str(excerpt)
    assert command(*cue, "--includeText", "true", "--limit", "1")["nextOffset"] == 1
    for modern in [True, False]:
        for flags in [[], ["--write"]]:
            with mcp(*flags) as pipe:
                handshake(pipe, modern)
                names = {x["name"] for x in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
                expected = {"daymark_listen_list", "daymark_listen_clips", "daymark_listen_cues"}
                if flags:
                    expected.add("daymark_listen_mark")
                assert {x for x in names if x.startswith("daymark_listen_")} == expected

                def call(op, **kw):
                    return pipe.ask("tools/call", {"name": "daymark_listen_" + op,
                                                   "arguments": dict(id=audio, **kw)}, modern=modern)

                assert call("cues", grant=grant, includeText=True)["result"]["structuredContent"]["items"] == excerpt["items"]
                denied = call("cues", grant=grant, includeText=False)
                assert "Private transcript" not in str(denied)
                payload = call("clips")["result"]["structuredContent"]
                assert "Private" not in str(payload)
                response = call("mark", ifVersion=payload["version"], start=2000, title="Follow up")
                if flags:
                    assert response["result"]["structuredContent"]["open"] == payload["open"] + 1
                else:
                    assert response["error"]["code"] == -32602
    save_captions(None)
    command(*cue, "--includeText", "true", fails=True)
    for modern in [True, False]:
        with mcp("--write") as pipe:
            handshake(pipe, modern)
            revoked = pipe.ask("tools/call", {"name": "daymark_listen_cues", "arguments":
                                             dict(id=audio, grant=grant, includeText=True)}, modern=modern)
            assert revoked["result"]["isError"] and "Private transcript" not in str(revoked)
            assert "대답" not in str(revoked) and "An answer" not in str(revoked)
    print("Listening timestamps, stale edits, explicit transcript reads and MCP grants passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-listening-") as folder:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(folder) / "work.sqlite")
        check()
