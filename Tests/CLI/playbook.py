"""Named input checks, guarded model preview and MCP access in a private fixture."""
import os
import pathlib
import tempfile
from integration import command, mcp


def check():
    starters = command("playbook", "list")
    assert len(starters["items"]) == 5 and all(t["starter"] and "body" not in t for t in starters["items"])
    custom = dict(title="교정 전달", role="writer", body="Send {{작업}} to {{팀}} by {{Due:date}}. Start {{작업}} today.")
    saved = command("playbook", "add", "--json", "-", stdin=custom)
    assert [x["name"] for x in saved["inputs"]] == ["작업", "팀", "Due"]
    assert command("playbook", "list", "--query", "전달")["total"] == 1
    original = dict(id=saved["id"], ifVersion=saved["version"])
    edit = dict(original, **custom)
    command("playbook", "update", "--json", "-", stdin=dict(edit, id=starters["items"][0]["id"],
                                                             ifVersion=starters["items"][0]["version"]), fails=True)
    book = command("playbook", "update", "--json", "-", stdin=dict(edit, title="전달"))
    command("playbook", "update", "--json", "-", stdin=edit, fails=True)
    values = ["작업=revise {{팀}}", "팀=a,b=c", "Due=2032-02-29"]
    command("playbook", "preview", "--json", "-", stdin=dict(original, values=values), fails=True)
    request = dict(original, ifVersion=book["version"], values=values)
    for bad in [values[:-1], values + ["팀=unexpected"], values + ["Other=test"], values[:-1] + ["Due=2031-02-29"]]:
        command("playbook", "preview", "--json", "-", stdin=dict(request, values=bad), fails=True)
    result = command("playbook", "preview", "--json", "-", stdin=request)
    assert "revise {{팀}} to a,b=c by 2032-02-29" in result["message"]
    assert "digest" not in result
    assert command("agent", "preview", "--json", "-", stdin=result["request"])["message"] == result["message"]
    task = command("task", "add", "--title", "Artwork")
    profile = command("agent", "connect", "--provider", "llama.cpp", "--endpoint", "http://127.0.0.1:1/v1", "--model", "fixture")
    with_profile = dict(request, task=task["id"], profile=profile["id"])
    preview = command("playbook", "preview", "--json", "-", stdin=with_profile)
    assert "Artwork" in preview["message"] and preview["request"]["digest"] == preview["digest"]
    assert "Artwork" not in command("playbook", "show", "--id", saved["id"])["body"]
    command("agent", "run", "--json", "-", stdin=preview["request"], fails=True)
    command("agent", "run", "--allow-models", "--json", "-", stdin=dict(preview["request"], prompt="edited"), fails=True)
    command("task", "update", "--id", task["id"], "--title", "Changed")
    command("agent", "run", "--allow-models", "--json", "-", stdin=preview["request"], fails=True)
    assert command("agent", "list")["total"] == 0
    for write in [False, True]:
        with mcp(*(["--write"] if write else [])) as pipe:
            catalog = {row["name"]: row for row in pipe.ask("tools/list")["result"]["tools"]}
            assert catalog["daymark_playbook_preview"]["annotations"]["readOnlyHint"]
            assert ("daymark_playbook_add" in catalog) == ("daymark_playbook_update" in catalog) == write
            viewed = pipe.ask("tools/call", {"name": "daymark_playbook_preview", "arguments": request})
            assert viewed["result"]["structuredContent"]["message"] == result["message"]
    print("Playbook substitutions, protected examples, preview receipts, stale context and MCP scopes passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-playbooks-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
