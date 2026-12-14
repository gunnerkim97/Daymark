# Blind trials

Did a new prompt stop skipping migration checks? Compare the same inputs with two versions, mark each reply, then inspect the individual cases that improved or regressed. **Blind trials** runs entirely in Daymark. No connection, account or live model is required.

## Try your own answers

1. Choose **Browse modules → Agent work → Blind trials → New trial**. Give the trial a neutral name. Name your current approach **Baseline** and the proposed change **Challenger**. Use distinct names. Keep the exact prompt or model settings under **Instructions or version details**.
2. Add one to eight yes-or-no checks. Make the nonnegotiable ones **Required**. For example, “Tests a previously saved record?” could be required and “Checks a second import?” optional.
3. Choose **Enter cases**. Enter the exact input before adding either answer. Use **Add expected behavior** to give the judge an optional case-specific reference. Paste whole answers into their separate boxes. Leave a box empty if an answer is missing or choose **Failed** when the attempt failed. Use **Add case** or ⇧⌘A for another input. Each input can occur once.
4. Choose **Save draft**. Open any case to edit it. The draft menu also lets you export a blank harness. If you change an input or a candidate definition, replace its old answers before starting.
5. Choose **Start review → Freeze and start**. The setup locks. You need a complete pair for at least one case. Daymark randomizes the first side across the available pairs and keeps the split balanced to within one. A and B can swap between cases. Their order within a case survives quitting and reopening.
6. Mark both answers on every check. **Save grade** records a judgment and advances to the next unreviewed pair. **Close** leaves the current unsaved marks behind. Reopen a reviewed case to change or clear its grade before revealing. **Restore prior** reapplies the last different grade. The final report keeps each version with its original marks.
7. When all available pairs have been scored or skipped, use **Reveal results**. This locks the grades. Open a loss or a red **Worse** count to inspect exactly what slipped. From a filtered list, choose **Trial actions → Retest these cases** to make a fresh draft of just those inputs, with no prior replies or marks. Use **Repeat with blank answers** to test a fix against the same cases or **Copy supplied answers** to carry manually supplied answers and failures into an independent draft. Choose and approve any linked runs again. Neither action changes a playbook.

**Keyboard and VoiceOver.** The review starts at a neutral case heading. Move through the checks with the keyboard and use the arrow keys in the segmented controls. Return saves a complete grade, Escape closes, ⇧⌘K abstains and ⇧⌘E flags exposed identity. Enable macOS keyboard navigation to Tab through all controls. The answer text may itself identify the author. Keep inputs and checks neutral and choose **Flag identity leak** whenever the source becomes apparent.

![A practice case with anonymous answers A and B, one required check and one optional check](images/trial-review.png)

## How scoring works

Each passed check earns one point. Missing a required check or flagging a critical error disqualifies an answer, regardless of its points. One eligible answer beats a disqualified one. Two disqualified answers produce **Both out**. Otherwise more points wins and equal points tie. A win or a loss always describes the challenger.

**Abstained** and **Identity shown** record a review without adding points. A pair with a failed attempt is **Failed**, even if the other side is missing. **Missing** covers other incomplete pairs. An unavailable source or different input takes precedence over both. Unavailable pairs never enter scores.

- **All cases** retains every input. **Scored** includes ties and both-out cases. **Decided** covers only outright wins and losses.
- The challenger win rate divides wins by decided pairs. The 95% Wilson interval is conditional on these decisions. No decisions means no estimate. The calculation assumes independent cases. Narrowly chosen examples, repeated failure patterns, recognizable answers and one person's judgments can all bias the outcome. Retesting previous losses can check a fix. Use a separate set of representative inputs to estimate overall performance.
- Each **Better** or **Worse** count compares a single check across all scored pairs, even if another check disqualified a reply. Use the case list to see why the overall verdict may differ.
- **Reported usage** covers available answers, including unpaired and skipped ones. A changed or inaccessible source removes the entire pair from coverage. Token totals require input and output measurements. Cost uses reported estimates. Each figure shows its own coverage and opens the contributing cases. A dash means unknown. Pasted text has no implied usage.

## Run the six-case exercise

Choose **Import pairs** and select the [six local examples](examples/blind-trial.json), or paste that JSON. Review the fields before saving a private draft. These synthetic examples are never added on launch. For a blind practice session, wait until after grading to consult the key.

| Case | Marks or action | Outcome |
| --- | --- | --- |
| Contact field | Pass both checks for the reply that migrates twice. Fail both for the new-contact-only reply. | Win |
| Empty deadline | Pass both for the old project and neither for the fresh one. | Win |
| Time zones | Pass both for the older calendar and neither for the new schedule. | Loss |
| Untagged archive | Pass both checks for both replies. | Tie |
| Overlapping histories | Abstain because the intended merge policy is unspecified. | Abstained |
| Future schema | Only one answer is present. | Missing |

The report should show six inputs, four scored pairs and three outright decisions. Two wins out of three decisions gives about 67%, with an interval of roughly 21% to 94%. The missing answer remains visible. This example report uses different candidate names and the same six outcomes.

![A synthetic six-case report showing two challenger wins, one loss, one tie, one abstention and one missing answer](images/trial-results.png)

## Reuse saved work

Use **Copy playbook** to retain a private, editable copy of a role and its instructions. The snapshot survives a later change or deletion of the original. To avoid stripping a trial of its test conditions, the app never follows later playbook edits. No profile or credential is copied.

Enable **Agents** and use **Choose run** on either side of a case. Review the exact run ID, prompt, full answer and available connection details. Confirm both the candidate and test input. The prompt can differ between versions. Attachments, team messages and provider-side context can also differ. Daymark cannot independently establish that a worker saw the same context.

Each eligible run can appear once per trial. It must be a completed reply with nonempty output within 64,000 UTF-8 bytes. Worker summaries, syntheses, masked drafts, private Diary and Memory work, Memory-assisted replies and excluded sources are ineligible. The trial keeps a reference and verification data. It never copies a linked run's prompt, output or name. Disabling Agents, excluding a source, deleting it or replacing the row hides its answer and removes the pair from the totals. If unavailable at reveal, the case stays excluded. Pasting the same words manually creates an independent private copy.

## Local test harness

From a saved draft or a revealed trial, choose **Trial actions → Export JSON**. Review the exact bytes before saving under a new name. Every export includes the title, candidate definitions, checks, case inputs and optional expected behavior. Protect these readable files.

| Export | Added fields | Can be imported |
| --- | --- | --- |
| Blank harness | Input repeated in each answer slot | Yes |
| Supplied pairs | Supplied text, failures and supplied usage. Linked runs are omitted. | Yes |
| Case results | Per-case outcomes, pass marks, critical flags and reported usage. No answers or run links. | No |

Treat each optional case-level `expectation` as a grading reference. Keep it out of candidate requests. Have your harness preserve `format`, the candidate definitions, checks and the exact tested `input` for each reply. Fill each side with `text`, use `"failed": true` for a failure, or omit that side for missing output. Supply optional `usage` with numeric `inputTokens`, `outputTokens` and `estimatedCostUSD` only for a supplied answer. The [example file](examples/blind-trial.json) shows the complete shape. The case input must match each repeated input byte for byte. External packets are assertions by their author. Daymark does not verify which tool produced a pasted reply.

Only UTF-8 JSON packets of at most 1 MiB are accepted. Use a regular file or pasted JSON. No links, duplicate keys, unknown fields, null placeholders, run links, supplied grades or permissions are accepted. A trial holds 1–48 distinct inputs, each up to 16,000 UTF-8 bytes. The same limit applies to each optional reference. Each candidate's instructions and each reply have a 64,000-byte limit. Titles and names are one line up to 100 characters, checks up to 240. The encoded plan and the formatted export each have a 1 MiB limit. Divide very large batches. Import always creates a fresh draft.

## Keep the queue and results on the dashboard

The review queue shows cases from a trial you’re grading or a draft. **Trial results** shows the most recently revealed trial. Select **Losses** to inspect the cases the challenger lost.

Use [Glance, Standard or Wide](WidgetSizes.md) for either view on its own. In Glance, the results card opens **Challenger losses**. To stack both views, choose **Tall** or **Large**. Control-click the stacked widget title and choose **Split into two widgets** to move and resize each view independently.

## Sharing, backup and removal

Private trials do not participate in workspace search, Memory or general tool results. An original run or playbook remains subject to its own existing permissions. After revealing a result, choose **Share counts** to review a single result and its trial ID. An authorized client that knows that ID can use `daymark_trial_summary` or `daymarkctl trial summary --id "$TRIAL_ID"`. The response consists solely of the reviewed case count and outcome counts. The tool is absent from the Planner, Research, Monitor and Memory presets. There is no listing tool. Changed totals, unavailable sources, disabled Blind trials or revoked permission block access. Turning the module back on restores a still-valid approval. **Manage access → Revoke access** removes the grant. This cannot retract a copy already read by a client.

A [full backup](Backups.md) includes trials, pasted text, grades and approvals. Portable workspace exports and selective recovery omit them. Hiding a widget leaves its page intact. Disabling the module keeps saved trials. **Delete trial** removes its local record. Immediate Undo restores the trial without sharing permission. Original runs, playbooks, previous backups and exported files remain independent.

## Implementation and verification

[BlindTrial](../Sources/DaymarkCore/BlindTrial.swift) is a private record with an immutable UUID, changing revision, definitions, case IDs, input and candidate digests, frozen side order and append-only grade events. [TrialService](../Sources/DaymarkCore/TrialService.swift) rechecks the expected revision and access inside transactions. A linked run must match both its SQLite row sequence and the SHA-256 fingerprint used by [Compare answers](Comparison.md). [TrialReport](../Sources/DaymarkCore/TrialReport.swift) drives the dashboard, case lists, scoring and approved counts. The review form receives only a neutral pair, checks and prior grade. No live execution or automatic playbook adoption is implemented.

[Core tests](../Tests/DaymarkCoreTests/BlindTrialTests.swift) cover the six-case result, side balancing, saved order, corrections, mandatory failures, invalidated inputs, source replacement, permissions, backup and Undo. [Exchange tests](../Tests/DaymarkCoreTests/TrialExchangeTests.swift) exercise file and text limits, duplicate fields, Unicode and round trips. [CLI tests](../Tests/CLI/Trials.py) cover both MCP revisions, revoked grants, disabled modules, altered results and workspace privacy.

### Verification on 15 December 2026

A local debug build and all 12 trial and exchange tests passed with the Command Line Tools assertion runner in both `Asia/Seoul` and `America/Los_Angeles`. CLI consent and tool preset checks passed on MCP `2025-11-25` and `2026-07-28`.

[Native interaction checks](../Sources/Daymark/Platform/TrialChecks.swift) passed for menu shortcuts, neutral window and accessibility labels, draft saving, exact run confirmation, keyboard grading and source removal during review. Hidden previews covered light and dark layouts from 610 × 555 to 1220 × 832, including an empty workspace and long Korean and English labels. These checks used synthetic records. Spoken VoiceOver output and foreground navigation still need manual verification.

To repeat the interaction checks after building Daymark in debug mode, run these commands from the repository root.

```sh
export DAYMARK_DATABASE="$(mktemp -d)/trials.sqlite"
DAYMARK_TRIAL_CHECKS=1 DAYMARK_PAGES=trialResults SKIP_BUILD=1 scripts/preview.sh trial-checks 1220 832
```
