# Plan parallel work

**Would another worker finish the job sooner?** Open `Daymark-Capacity.html` from the [local transfer](AccountHandoff.md). It contains six example jobs and works offline. Select a card to change the available workers or memory. Select a job to see its prerequisites and the time it spent ready but waiting. Drag the slider or use the arrow keys to inspect the load at a particular minute.

![The example estimates 55 minutes at 12 GiB for two, three or four workers, with job bars above a memory chart](images/capacity.png)

The Mac build needs 8 GiB. Indexing needs 6 GiB. With a 12 GiB allowance these jobs cannot overlap, even if a third worker is idle. The sample starts a 4 GiB title check alongside the build. It can start indexing once the build ends.

## Work back from a finish time

For up to eight jobs, enter a number of minutes under **When do you need to finish?**. The worker count stays at your original setting. Each button shows the smallest allowance at which a faster finish becomes possible. **Show timeline** opens that schedule. Select **Your limits** to return.

| Target with three workers | Minimum memory | Earliest finish at that allowance |
| ---: | ---: | ---: |
| 55 minutes | 10 GiB | 55 minutes |
| 45 minutes | 14 GiB | 41 minutes |
| 40 minutes | 17 GiB | 40 minutes |
| 38 minutes | 18 GiB | 38 minutes |
| 37 minutes | Unreachable | The build and the two checks after it take 38 minutes in sequence |

The worker count is the number of jobs that can run at once. Include any coordinator that also takes on a job. Leave resources for macOS and other work. The [worker review skill](AgentSkills.md#see-which-workers-need-you) provides a Python 3.9+ planner. It reads no process statistics, starts no jobs and changes no client limits. A plan only describes what the supplied estimates allow.

## Make a report

From the source checkout, use a fresh path in a private directory. The command prints a JSON result. Add `--html` for the interactive report. Existing files are left untouched.

```sh
plan=Integrations/daymark-worker-review/scripts/capacity.py
python3 -B "$plan" --example --slots 3 --memory-mib 12288 --finish-by 41 --html my-plan.html
```

The main JSON schedule uses your original limits. With `--finish-by`, `target.minimum` contains the least-memory schedule that reaches the goal, even if it needs more memory than you allowed. It is null when the goal is unreachable within the supported limits. Check `target.fits` before suggesting a schedule. Times start at minute zero. A job frees its worker and memory at its end minute.

### Use your own job estimates

```sh
python3 -B "$plan" --stdin --slots 2 --memory-mib 8192 --html proof.html <<'JOBS'
[
  {"id":"art", "minutes":15, "memoryMiB":4096},
  {"id":"copy", "minutes":30, "memoryMiB":4096},
  {"id":"proof", "minutes":10, "memoryMiB":2048, "after":["art","copy"]}
]
JOBS
```

With two workers the proof can start after 30 minutes and finish at minute 40. One worker would need 55 minutes. This mode never opens a Daymark workspace.

Use a UTF-8 JSON array of 1–50 jobs, up to 256 KiB. Give each job a unique printable `id` of up to 64 characters and whole numbers for `minutes` (1–525,600) and `memoryMiB` (1–16,777,216). The planner accepts 1–32 worker slots. Each job must fit the allowance on its own. The optional `after` list contains prerequisite IDs. A cycle or a missing prerequisite stops the plan. Input IDs are visible. Choose neutral names for sensitive work.

### Use tasks from one project

With permission to read the project locally, use its [project ID](AgentSkills.md#choose-an-id-privately). The helper uses the installed Daymark CLI. Supply `--cli` with a trusted absolute path to a different copy if necessary.

```sh
python3 -B "$plan" --project "$PROJECT_ID" --each-mib 4096 --slots 2 --memory-mib 8192
```

The helper reads the active project’s open tasks, durations and prerequisites. It checks completed prerequisites within that project. It refuses jobs on hold, missing or external prerequisites, inconsistent results and projects outside the 1–50 open task range. Stored durations include defaults. Time already spent, individual deadlines, calendars and other running work are outside this estimate. Use `--stdin` for different memory allocations or remaining time.

The output uses labels such as T1 and T2. Their meaning can change when the list changes. Add `--titles` only to include task titles from the project or optional `title` fields from standard input. Output files can reveal ordering, durations and dependencies even with names hidden. Store them privately. The report contains no connection to Daymark and stays fixed when a task changes.

## How to read the result

- **Shortest verified** means the [solver](../Integrations/daymark-worker-review/scripts/solver.py) proved an optimum for these assumptions. It explores feasible job orders for up to eight jobs. For a target, the [budget search](../Integrations/daymark-worker-review/scripts/frontier.py) checks possible simultaneous memory totals and skips ranges with the same optimum.
- **Feasible estimate** means a shorter plan might exist. For 9–12 jobs the search examines at most 16,000 distinct partial schedules per configuration. Above 12 jobs it uses multiple deterministic orderings. Meeting a proven lower bound still certifies an optimum.
- The planner assumes jobs run continuously, with constant memory use, identical workers and no switching overhead. It compares neighboring settings and reuses a shorter feasible plan when available. Different runs with different limits can explore different orderings.

The [solver tests](../Tests/CLI/capacity_solver.py) compare schedules against a separate small-case search. [Budget tests](../Tests/CLI/capacity_frontier.py) check every permitted integer allowance in small fixtures. The [project](../Tests/CLI/capacity_project.py) and [report](../Tests/CLI/capacity_report.py) suites cover a separate workspace, privacy, prerequisites, crossed limits and file creation.
