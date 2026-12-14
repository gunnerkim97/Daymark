"""Use a nonexistent database and a fixed, hand-inspected external payload."""
import hashlib
import json
import os
from pathlib import Path
import select
import subprocess
import tempfile

from integration import BINARY, LEGACY, META, command

payload = '''{
  "entries" : [
    {
      "id" : "E1",
      "text" : "Café closes at five."
    },
    {
      "id" : "E2",
      "text" : "꽃집"
    }
  ],
  "format" : "daymark-reading-pack-1"
}'''.encode()
digest = hashlib.sha256(payload).hexdigest()


def session(modern, file, args):
    file.write_bytes(payload)
    with subprocess.Popen([BINARY, *args], text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE) as proc:
        def send(method, params, ident=1):
            if modern:
                params["_meta"] = META
            request = dict(jsonrpc="2.0", method=method, params=params)
            if ident is not None:
                request["id"] = ident
            proc.stdin.write(json.dumps(request) + "\n")
            proc.stdin.flush()
            if ident is None:
                return
            assert select.select([proc.stdout], [], [], 5)[0], "Pack MCP timeout"
            line = proc.stdout.readline()
            assert line, proc.stderr.read()
            result = json.loads(line)
            assert result["id"] == ident
            return result

        def call(name, **kwargs):
            return send("tools/call", dict(name="daymark_pack_" + name, arguments=kwargs))["result"]

        if modern:
            assert "[E1]" in send("server/discover", {})["result"]["instructions"]
        else:
            send("initialize", dict(protocolVersion=LEGACY))
            send("notifications/initialized", {}, None)
        tools = send("tools/list", {})["result"]["tools"]
        assert [t["name"] for t in tools] == ["daymark_pack_" + s for s in ["list", "search", "read"]]
        assert all(t["annotations"]["readOnlyHint"] for t in tools)
        file.write_text("PRIVATE AFTER REPLACEMENT")
        assert call("list")["structuredContent"]["count"] == 2
        assert call("search", query="cafe")["structuredContent"]["entries"] == [{"id": "E1", "characters": 20}]
        assert call("search", query="PRIVATE")["structuredContent"]["count"] == 0
        assert call("read", id="E2")["structuredContent"] == {"id": "E2", "text": "꽃집"}
        assert call("read", id="E999")["isError"]
        assert call("read", id="E1", path="/other")["isError"]
        assert call("search", query=" ")["isError"]
        for name in ["note_list", "workspace_search", "proposal_submit", "task_add", "agent_run"]:
            assert send("tools/call", {"name": "daymark_" + name})["error"]["code"] == -32602
        proc.stdin.close()
        assert proc.wait(timeout=5) == 0 and not proc.stderr.read()


with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    os.environ["DAYMARK_DATABASE"] = str(root / "never-open.sqlite")
    file = root / "example excerpt.json"
    args = ["pack-mcp", "--file", str(file), "--sha256", digest]
    for modern in [True, False]:
        session(modern, file, args)
    command(*args, fails=True)
    file.write_bytes(payload)
    for flag in ["--write", "--tools", "--allow-models", "--preset", "--propose"]:
        command(*args, flag, fails=True)
    extra = payload.replace(b'"entries"', b'"extra" : "PRIVATE", "entries"')
    file.write_bytes(extra)
    command(*args[:-1], hashlib.sha256(extra).hexdigest(), fails=True)
    assert list(root.iterdir()) == [file]
print("Reading pack MCP on both revisions, frozen file, denied grants, checksum and absent workspace passed.")
