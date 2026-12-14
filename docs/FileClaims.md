# File claims

Use **File claims** to coordinate exact files across runs in [Agents](Agents.md). Each repository has one local board. Give every branch, worktree and cooperating client for that repository the same board ID. Keep unrelated repositories separate. No repository needs to be on this Mac.

A claim is an agreement among workers. Daymark never opens, reads, watches or locks these paths. Workers that ignore the board can still overwrite files. Confirm that the previous owner has stopped editing before you transfer or release a path.

## Coordinate three workers

1. In **File claims**, choose **Add repository**. Enter a short name and keep count sharing off unless you want read clients to receive totals.
2. Choose **Claim files** and select an active run. Provide the intended change and every file the worker needs, one path per line. **Review plan** shows the result before you submit. Command-Return advances or confirms a review. Escape cancels.
3. Submit each plan. You can also open claims from [Agents → Status](WorkerStatus.md) when a worker is linked to a board or joining a teammate on the same task.

| Run | Full plan | What happens |
| --- | --- | --- |
| Atlas | `Views/Panel.swift`, `Views/Shell.swift` | Holds both files |
| Oak | `Views/Shell.swift`, `Tests/NavTests.swift` | Waits for Atlas, holds neither |
| Wren | `Tests/NavTests.swift` | Holds the test file |

Open Oak to compare each disputed file, the current owner and both intended changes. Oak now needs both Atlas and Wren to finish. A blocked request reserves nothing. A worker correcting an existing plan keeps its previous holdings until the entire replacement succeeds. Once the new plan succeeds it releases any prior files left out.

- **Edit plan** corrects paths and intent. Submitting replaces any older waiting request.
- **Withdraw** cancels the waiting request. Files already held stay with their owner.
- **Release** removes that worker’s claims and waiting request. CLI access stays active.
- **Ready to retry** means the whole request is free right now. Check the plan and retry. Nothing starts or moves automatically.
- **Hand off** transfers every exact overlap to the selected requester, then gives that run the entire requested plan. Check each source and destination before confirming. Unrelated files stay with their current owners. An ambiguous spelling or file-versus-folder conflict requires correction first.
- **Review** includes claims held for 12 hours, old waiting requests, and unavailable workers. A completed, cancelled or missing run keeps its claims. Contact the worker first. Confirm continued use for an active run, or choose an explicit release or transfer.
- **Remove worker** in the row menu clears that run’s requests, holdings and CLI access for this repository. The run stays in Agents. Once all workers are removed, repository settings allow renaming or deletion.

Each count opens its matching view, even when it is zero. **Files held** counts files. **Blocked** and **Ready to retry** count requests. **Review** counts worker entries. A worker on two boards counts once in each repository and may need review while blocked.

## Names and matching

Use up to 64 workers per board and 1–64 relative file paths per plan. Keep the one-line intent to 180 characters and each path to 512 UTF-8 bytes. Use forward slashes between nonempty components. Internal spaces and commas are literal. Leave out absolute paths, home shortcuts, dot or parent components, leading or trailing spaces, backslashes, colons, `*`, `?`, control characters and invisible formatting. A final newline after the last filename is fine.

Daymark keeps the original spelling. Comparison folds case and compatible Unicode forms conservatively across clients. Two spellings that look identical can differ in their Unicode values. Expand **Compare Unicode values** before correcting one. In **Edit plan → Review plan**, choose **Preview exact owner spellings** to see a corrected proposal without moving files. A path also conflicts if another worker holds its parent as a file. Case-sensitive repositories can encounter extra warnings. The board does not resolve symlinks, determine filesystem rules, compare branch contents or detect aliases with unrelated names.

## Dashboard

Add **File claims** from the widget chooser or the Team layout. The main view shows blocked requests, retries and reviews. Choose a disputed file to open the competing requests for that exact path and owner. **File owners** lists workers and their file counts. Each row opens the corresponding run on its repository. Glance shows a priority count. Standard and Wide show rows. Tall and Large combine the two views. Hiding a widget preserves the page.

## Allow one cooperating client

1. Register an external run with `daymarkctl agent begin`. Confirm the run and repository in Daymark. Run names and reports are self-reported. [Activity hooks](AgentHooks.md) grant no claim access.
2. Choose **Claim files**, select that external worker, then **Grant CLI access**. The row menu also lets you grant or replace a pass. An ordinary desktop plan needs no pass.
3. Review the scope and choose **Issue pass**. Daymark displays the repository ID, run ID and a random pass once. Supply the pass privately as `DAYMARK_CLAIM_PASS` in that worker’s environment. Keep it out of command arguments, prompts, source control, client configuration, shared profiles and logs. Daymark does not configure clients or copy a pass for you.

Anyone with the pass and both IDs can see and change that run’s plans on that board, including desktop-entered paths and intent. They can test for overlaps by submitting paths. They receive only the disputed spellings they submitted and the collision reasons. They cannot inspect other plans, hand files off, authorize workers or change sharing through these commands. Use trusted local processes. A process with direct access to your database can bypass the CLI.

### Example session

Assume the worker has its private pass and the two displayed IDs in its environment. Read the current plan first.

```sh
daymarkctl claim status --board "$BOARD_ID" --run "$RUN_ID"
```

After reviewing the response, pass its current `revision` as `$REVISION`. Send the full plan. Newlines separate paths. A comma is part of a filename.

```sh
daymarkctl claim submit --board "$BOARD_ID" --run "$RUN_ID" \
  --revision "$REVISION" --purpose "Add keyboard navigation" \
  --paths 'Views/Shell.swift
Tests/NavTests.swift'
```

For sensitive names prefer `daymarkctl claim submit --json -` and provide a JSON object through standard input with `board`, `run`, `revision`, `purpose` and one newline-delimited `paths` string.

A successful command can return a waiting request. Edit only files in `held.paths`. Missing `held` means the worker holds nothing. Check `waiting`, `conflicts` and `ready` before deciding what to do next. Every change returns a new revision. With the latest reviewed revision, use one of the following commands.

```sh
daymarkctl claim retry    --board "$BOARD_ID" --run "$RUN_ID" --revision "$REVISION"
daymarkctl claim withdraw --board "$BOARD_ID" --run "$RUN_ID" --revision "$REVISION"
daymarkctl claim release  --board "$BOARD_ID" --run "$RUN_ID" --revision "$REVISION"
```

Each edit uses a short SQLite transaction. Independent workers may start at the same time. The first successful transaction gets the entire plan. Every later transaction rechecks holdings. A stale desktop board, old worker revision or delayed release is rejected. Read status, check what changed and make a new decision. For an open desktop draft, **Review latest** keeps your text and loads the changed claims for a fresh preview. Never blindly retry a release.

**Replace CLI pass** invalidates the old pass immediately. **Revoke CLI access** leaves existing claims intact. Ended or missing runs cannot use their pass. Disabling Agents or File claims suspends access while preserving records. Revoke the pass to end access permanently.

## Counts and storage

`daymarkctl claim counts` and the read-only MCP tool `daymark_claim_counts` return six aggregate numbers across repositories that have **Include in CLI and MCP counts** on. The keys are `repositories`, `owners`, `files`, `blocked`, `ready` and `review`. With no sharing all six are zero. A small total can reveal activity. Turn sharing off to exclude a repository. Both MCP revisions omit every worker command, including when writes are enabled.

Repository names, worker references, path spellings, intent, timestamps, revisions and pass verifiers live in the local SQLite workspace and full backups. Plaintext passes are never saved by Daymark. The backup inventory groups these boards under other local records. Workspace JSON and selective recovery exclude boards. Removing a board leaves existing backups and client copies unchanged. A restored full database can contain older claims and verifiers. Before connecting clients to a restored copy, revoke old passes, review current owners and issue fresh passes as needed.
