"""Top-level and grouped command names must stay complete and aligned."""
import os
import pathlib
import re
import subprocess
import tempfile

from integration import BINARY, command

with tempfile.TemporaryDirectory() as tmp:
    database = pathlib.Path(tmp) / "not-opened.sqlite"
    os.environ["DAYMARK_DATABASE"] = str(database)

    def rows(*group):
        help_text = subprocess.check_output([BINARY, *group, "--help"], text=True, timeout=10)
        section = help_text.split("--write permits drafts and edits. --write --allow-models also permits model calls.\n\n")[1]
        table = section.split("\n\nExamples\n")[0]
        result = {}
        columns = set()
        for line in table.splitlines():
            match = re.fullmatch(r"  ([\w]+ [\w]+)  +(\S.*)", line)
            assert match and match[1] not in result, line
            columns.add(match.start(2))
            result[match[1]] = match[2]
        assert len(columns) == 1
        return result

    lines = rows()
    assert rows("memory") == {k: v for k, v in lines.items() if k.startswith("memory ")}
    expected = command("mcp", "--write", "--allow-models", "--list-tools")["tools"]
    labels = {"read": "", "write": " [write]", "model": " [model]", "proposal": " [draft]"}
    shown = {"daymark_" + k.replace(" ", "_"): v for k, v in lines.items() if not v.endswith(" [CLI only]")}
    assert shown == {row["name"]: row["description"] + labels[row["access"]] for row in expected}
    assert "memory contradictions" in lines and "memory session_start" in lines
    assert not database.exists()
    print(f"Verified {len(lines)} full command names, aligned descriptions and permission labels.")
