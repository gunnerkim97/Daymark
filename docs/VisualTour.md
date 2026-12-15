# A day with Daymark

An interview needs an edit, a proof needs a time, and a reviewer has a question. Follow the same project through Daymark, or jump to the [illustrated directory](#illustrated-directory) for all 46 screens.

The numbered frames explain controls on real Mac screenshots. The records and agent activity are examples. To practice in an empty workspace, press **⇧⌘/** for the [Daymark Guide](Guide.md).

## Find fifteen minutes for a proof

In [Tasks](Capture.md), compare **Edit the riverside interview** with **Send a proof to Mina**. Both belong to Field journal. The interview starts at 10:10. The proof has a date and an estimate, but its start time is still open.

![Tasks highlights a project and checklist beneath the interview, the proof’s 15-minute estimate and the What fits button](images/visual-tour/tasks.svg)

Press **⌘3** for [Planner](Planner.md). The interview occupies 10:10–11:00. Drag the proof from **Unscheduled** to 11:00, or click it to enter a time. The change applies to the task you just saw.

![Planner in dark mode shows booked and open time above the timeline, the interview block and the proof waiting in the tray](images/visual-tour/planner.svg)

## Answer the reviewer

Two workers are helping with the interview. One needs a spelling confirmed. The other is comparing the interview with field notes. In **Agents → Runs**, select the row marked **Needs you** to see what the reviewer asked.

![Two runs for the interview have separate states. A third run for the opening spread is complete.](images/visual-tour/agents.svg)

A real run needs a [connection](Agents.md). Use **Preview request** to check the text and destination before sending. A provider may retain the request or charge for the run. To review proposed edits before accepting them, open [Proposals](Proposals.md).

## Follow the opening spread back to a source

Open [Map](WorkspaceMap.md) and use **Find item** to locate **Sketch the opening spread**. Follow the research question on the right or the outline on the left. **One step further** shows how the outline leads to the interview highlights.

![The opening spread task connects to a note, a project, a research question and an agent run. The interview highlights are two links away.](images/visual-tour/workspaceMap.svg)

Map follows links between records. For a question about what those records say, [Memory](MemoryFirstSteps.md) can build a knowledge graph from sources you permit. In **Open atlas → Links**, select an arrow and open **Evidence** to read the original claim. The example below has one conflict to investigate.

![Memory counts 73 entities, 117 relationships and 45 sources. Open atlas and Conflicting accounts lead to individual claims.](images/visual-tour/memory.svg)

For an offline example in English or Korean, open **Try Memory** and switch off **Include the care note**. The artwork stays in the graph, but the required glass becomes unknown. For a model-assisted answer in the Mac app, [Ask Memory](MemoryAnswers.md) requests separate approval for drafting and review. Check the original text even after review.

## Check the reader scores

In [Table Lab](TableLab.md), the saved finding above the chart shows **7.55**. The selected bar shows **8.25**. The first value covers the earlier finding, while the second averages four print responses for **The river path**. Open a record number below the chart to read a response.

![Table Lab highlights the Print filter, a selected story’s mean and the source rows that contribute to it](images/visual-tour/tables.svg)

## Write about the day

In [Diary](Diary.md), **Happened** includes the completed cover choice. **Planned** still lists the interview. **Looking back** brings up an earlier entry about the ferry. Pick a moment and try a local prompt, then press **⌘S** to save your own words.

![Diary separates completed work, plans and past entries. Writing suggestions and Add to draft are separate steps.](images/visual-tour/diary.svg)

Model suggestions are optional. Review the selected excerpts before sending and compare each suggested line with its sources before adding it. Saved diary entries need individual approval to enter Memory.

## Illustrated directory

Choose a screen name for a full-size diagram. In the app, **⇧⌘U** finds an enabled module by name. [Settings](images/visual-tour/settings.svg) controls all 44 optional modules. On the [Dashboard](images/visual-tour/dashboard.svg), hold a widget title to [move a card](WidgetSizes.md) without changing which modules are on.

| What you want to do | Open a screen |
| --- | --- |
| Organize the day | [Briefing](images/visual-tour/briefing.svg), [Tasks](images/visual-tour/tasks.svg), [Planner](images/visual-tour/planner.svg), [Focus](images/visual-tour/focus.svg), [Review](images/visual-tour/review.svg), [Forecast](images/visual-tour/forecast.svg) |
| Plan a project or event | [Projects](images/visual-tour/projects.svg), [Desks](images/visual-tour/desks.svg), [Plan B](images/visual-tour/planB.svg), [Return windows](images/visual-tour/returnWindows.svg), [Dispatch](images/visual-tour/dispatch.svg), [Run of show](images/visual-tour/show.svg) |
| Keep track of people and progress | [People](images/visual-tour/people.svg), [Decision updates](images/visual-tour/updates.svg), [Days together](images/visual-tour/days.svg), [Goals](images/visual-tour/goals.svg), [Habits](images/visual-tour/habits.svg), [Diary](images/visual-tour/diary.svg) |
| Find the original evidence | [Library](images/visual-tour/library.svg), [Research](images/visual-tour/research.svg), [Listening](images/visual-tour/listening.svg), [Map](images/visual-tour/workspaceMap.svg), [Memory](images/visual-tour/memory.svg) |
| Develop and check a draft | [Canvas](images/visual-tour/canvas.svg), [Writing room](images/visual-tour/writing.svg), [Proofs](images/visual-tour/proofs.svg), [Check the brief](images/visual-tour/briefReview.svg), [Bilingual figures](images/visual-tour/figures.svg), [Watchlist](images/visual-tour/watchlist.svg) |
| Practice or repeat a process | [Rehearsal](images/visual-tour/rehearsal.svg), [Before I start](images/visual-tour/before.svg), [Routines](images/visual-tour/routines.svg), [Workshop](images/visual-tour/workshop.svg), [Paper return](images/visual-tour/paperReturn.svg) |
| Inspect and reshape data | [Table Lab](images/visual-tour/tables.svg), [Transforms](images/visual-tour/transforms.svg) |
| Delegate work and review answers | [Agents](images/visual-tour/agents.svg), [Reading packs](images/visual-tour/packs.svg), [Private drafts](images/visual-tour/drafts.svg), [Blind trials](images/visual-tour/trials.svg) |
| Coordinate handoffs | [Questions](images/visual-tour/questions.svg), [File claims](images/visual-tour/claims.svg), [Waiting on whom?](images/visual-tour/waits.svg), [Proposals](images/visual-tour/proposals.svg) |

[Installation and technical overview](../DAYMARK.md) · [Full feature guides](../README.md) · [Offline tour in English and Korean](OfflineGuide.md)

<details>
<summary>How to update the illustrations</summary>

The [annotation file](../scripts/tour/visual.py) defines each highlighted area and caption. Each SVG embeds the original unaltered native preview, a separate numbered overlay and a text description. To change a caption, edit the annotation file and run `python3 -B scripts/tour/visual.py` from the repository root. Use `--check` to verify the output against the module registry.

For new screenshots, run the [offline capture script](OfflineGuide.md#regenerate-the-file), then pass `--previews "$PREVIEW_FOLDER"` to the annotation script. Only use disposable previews. Inspect the resulting diagrams for any controls that moved.

</details>
