# Memory

Find a decision by what it was about, see the exact words behind it and decide what an agent may carry into the next session. Memory starts off. A new workspace has no claims or sample history.

For a first visit, try [Memory on an empty Mac in English and Korean](MemoryFirstSteps.md). The [Memory acceptance review](MemoryAcceptance.md) connects the architecture, privacy checks, measurements and limitations to a first project handoff.

For [search as you type](Mac.md#search-by-meaning), press **⌘K** in Daymark and choose **Meaning**. Choose **Connections** to follow saved links from a text match. The search panel uses the same local Memory index. Model-generated answers require a separate review in [Ask Memory](MemoryAnswers.md).

## Try a temporary example

Open **Memory → Try Memory**. You can do this before enabling the index. The example works offline in English and Korean.

![A path from the Riverside exhibition through a cyanotype to UV glass](images/memory-practice.png)

1. Turn off **Include the care note**. Daymark can still find the artwork. With the second link gone, it can no longer say which glass the exhibition needs.
2. Turn the note back on. Under **Review a suggestion**, choose **Later**, **Confirm** or **Reject** for a worker’s proposed next step.
3. Open **Next briefing**. Only a confirmed suggestion reaches the new session. Expand **Exact context** to compare the short display with the full worker input. Try changing your decision or the language.

Every choice reruns the example in a temporary database using the local graph, with embeddings disabled. A scripted worker uses the same project access, proposal and briefing code as the tools. A second, private project tests that boundary. The example does not read your work, grant access, start a model or leave records in your workspace. Run `scripts/check-memory-practice.sh` to exercise the controls in two appearances.

## Try it with your own data

1. Open **Memory → Choose sources**. Leave **Memory entries** selected. Choose **Embeddings → Off** to try text and relationship search alone. Select **Enable memory**.
2. Choose **Add memory**. Enter `Harbor portraits` for the subject, `has owner` for the relationship and `Mina` for the value. Add a short explanation. Select **Save memory**.
3. Create another entry for the same subject and relationship with a different owner. The **Conflicting accounts** count should increase. Open the comparison, read both explanations and choose which account to keep. The earlier value remains visible under **Timeline → Past or rejected**.
4. Search for `Harbor portraits`. Open a result to see its source, method, review state and validity. Choose **Why this result?** to inspect the ranking. Selecting **Exact context** shows the text assembled for a briefing.
5. Add the Memory widget in the Dashboard editor. Its smaller Glance opens conflicts first, then pending reviews, then sources. The other sizes offer separate count targets and recent relationships.

You can delete the two practice entries under **Sources**. **Forget** hides a relationship from the index even after a rebuild. An original quotation may still appear as a separate passage. In the evidence window, use **Exclude source…** beside a citation to stop indexing the entire record. If other records have the same words, check those sources separately. **Delete entry** removes an authored memory record. **Delete copy** removes a file snapshot saved in Daymark. It leaves the original on disk.

## Revisit a question

[Following](MemoryFollowing.md) compares current evidence with the results you last accepted. It flags new conflicts and changed claims, and hides passages that left the results. Start in **Following** or choose **Follow this question** from Search.

## Choose what is visible

Open the menu next to **Add memory**, then choose **Memory settings**. Changes to indexing permissions clear cached vectors and retrieval history. Disabling the Memory module in Settings hides its pages and widgets, blocks memory tools and stops its background worker. Authored records and source choices remain in the workspace.

| Source | Scope |
| --- | --- |
| Tasks, projects, Library, research, schedules, Focus, reviews and playbooks | Enable each type separately. Decisions and meetings have separate switches from ordinary Library notes. Turn off the related module to keep it out of memory. |
| Goal plans | Index titles, reasons, dates, status and target values. Check-ins and actual measurements stay private. Habit goals and goals combining different project scopes are skipped. A project assignment requires access to that project. |
| Diary | First enable selected diary entries. Under **Sources → Private choices**, approve a specific saved day. Drafts stay out. A later edit needs approval again. |
| Agent runs | Choose individual completed, cancelled or failed runs under **Private choices**. Their titles, status, output, activity summaries and permitted task links can enter Memory. A title can contain the opening words of a prompt. An agent's statement stays attributed to the agent. |
| Documents and repositories | Enable **Imported files**. Use **Sources → Import files** for individual copies or [Sources → Folders](MemoryCollections.md) to compare a folder again later. Review and approve the files to keep. |
| Memory entries | Add first-person statements, corrections and proposed claims. An agent cannot promote its own proposals to confirmed facts. |

The project selector limits browsing, history, search and export. **Private choices** and **Excluded** manage workspace-wide permissions. Use **Sources → Indexed** to exclude a record. Names are suppressed in the exclusions list. Removing an exclusion does not restore a private approval.

File inspection accepts selected UTF-8 text and source-code formats. A preview covers at most 120 eligible files or 6 MB, with a 2 MB individual limit. File-name filters, likely-secret checks and symlink rejection are safeguards. They cannot detect every private value. Review the files before importing. Daymark stores copies, so the source directory need not stay mounted.

### Inspect before granting access

Select **Sources → Private choices → Preview** beside a saved day or finished agent run. The preview shows the proposed index title, the current project for assigned work, each source passage and the available tool scope. A long entry can span several pages. A line that also yielded an inferred relationship appears once as evidence. The preview uses the source reader in a temporary permission scope. It does not write to the catalog, compute embeddings, call a service or enable access.

![Review the title, tool scope, status and quoted lines of one private run](images/memory-approval.png)

An agent’s title can include the first 90 characters of a prompt. A reply or activity summary may repeat an attachment or a private instruction. Check them before selecting **Allow**. Approval covers the whole saved version. Later changes to settings or related records can affect what is eligible. The preview covers this source, before ranking, consolidation or human corrections. If a required source is unavailable or private, the preview can be empty.

### When a task changes project

An approval for an agent run tracks both the saved version and its task’s project at approval time. A move to a different project, including a move to or from unassigned work, leaves that run out of new project briefings until you approve it for the new assignment. Replies that depend on it must pass the same checks. An existing approval can become valid again if you move the unchanged task back. Revoke the old approval to prevent that. Earlier releases recorded no project on these permissions. Review and approve those runs again if you still want them in Memory. Your original tasks and replies stay in place.

## Compare effective dates

Open a claim and choose [Compare dates](MemoryIntervals.md). Use the time strip to check when it overlaps with other claims in the same project, where they disagree and where dates are missing.

## Understand a result

A relationship has a subject, a directed predicate and an object. Its evidence includes a record ID, source-version digest, location, date, method and quoted passage. The relationship revision covers the supporting observations. Several records can support one relationship. A shared keyword or an embedding neighbor does not establish an asserted link.

| Display | Interpretation |
| --- | --- |
| Confirmed | A deterministic structured field or an explicit confirmation. Check the method for the difference. |
| Source says | A source or personal entry states this. The label does not verify it independently. |
| Inference, Proposed, Possible link | An interpretation that may need review. A model or worker can be wrong. |
| Rejected | The reviewed version was rejected. It is visible in history, outside current results. |
| Replaced | A later claim supersedes this one. Follow its replacement while the new source is authorized. |

**Review** opens pending claims. **Correct** creates a new dated personal statement. **Names** lets you merge a same-kind name within the project or separate a name for one source. Undo those changes under **Entity rules**. A correction changes how a claim is used without editing the source passage.

Use [Atlas](MemoryAtlas.md) for a neighborhood of connections, semantic neighbors or change over time. The existing **Map** and **Library** views can still navigate record links without enabling Memory. A search can rank results using words and connections while vectors are unavailable. The fallback label explains when semantic search was skipped.

## Ask about selected results

To revisit a question, choose **Follow this question** and preview what will be saved. [Following](MemoryFollowing.md) checks new and changed evidence locally, including questions with no current matches.

Choose **Ask Memory** to edit your question and select up to eight exact excerpts. Preview and approve the draft request. Daymark checks each cited point locally, then offers a separate request to review the evidence. Check the originals before relying on a conclusion. See [Ask Memory](MemoryAnswers.md) for approvals, results and privacy.

## Ask a model for suggestions

An approved note or document can contain more information than the automatic rules recognize. Open an active claim and choose **Suggest relationships…**. Select passages, inspect the destination and complete message, then approve that request. Project briefings and conversation history stay out of the extraction. Check the returned words against the quoted passage. Saving a suggestion keeps a proposal with the original citation. Confirmation is a separate decision. The [extraction guide](MemoryExtraction.md) describes the selection limit, privacy controls and failure cases.

## Check who reported a claim

A meeting note, a summary and a follow-up can all repeat a single estimate. In **Evidence**, choose [Trace sources](MemoryOrigins.md) to mark firsthand accounts or connect a copy to the passages behind it. Daymark preserves every authorized quote. Only reviewed firsthand records can earn extra ranking weight.

## Follow a connection

Choose **Find a path** from the Memory view menu, or use the path icon beside a name in **Evidence**. Pick the start and destination. A prefix matches current names and aliases. Return chooses a unique match. Use **Direct only** for a single relationship or allow up to 2, 4, 8 or 16 steps. The swap button reverses the search. Use the project selector to keep every step within one project.

Choose [Filters](MemoryRoutes.md) to follow arrows forward or require sourced or confirmed claims. **Compare paths** searches for a second chain that shares no relationships or records with the first. Separate records can still be copies.

For example, add “Mina prefers warm white” and “Harbor portraits uses cotton paper” alongside “Harbor portraits has owner Mina” in the same scope. Find the path from warm white to cotton paper. It first leads back to Mina, then to Harbor portraits, then to the paper. Each arrow preserves the original direction. **Read upward** marks steps followed in reverse.

The Rust engine follows current relationships in order of distance. It does not use text similarity to invent missing steps. A shortest path can include a disputed claim, a proposal or a denial. Check the badges and open any step to read its evidence. **Timeline** shows the history of that name. A path offers a way to explore the records. It cannot prove that the two endpoints are directly related.

## Choose project priorities

In a selected project, open **Agent history → Review priorities** to compare two versions of a possible handoff. Use [Briefing priorities](MemoryPriorities.md) to raise or lower the rank of eligible evidence in later project sessions. You can try the order before saving.

## Watch an update

[Follow indexing progress](MemoryIndexing.md) in Memory or its widget. Pausing automatic embeddings leaves text search and source withdrawal available.

## Control the cost

Choose a [local or compatible embedding model](Embeddings.md) in the **Embeddings** tab. Apple assets must be installed. For cross-language searches use one multilingual model for both languages. Daymark does not bundle the optional model weights. A server can receive passages and queries. Review the destination and exact text before sending. Automatic server indexing requires an explicitly approved loopback service with no saved credential. A server running on this Mac may still store or forward its input.

The 500, 2,000 and 8,000 token modes limit the assembled context using a UTF-8 byte estimate. Provider tokenizers differ. The estimate excludes client instructions, prompts, tool schemas, JSON response fields outside the context and generated replies. **Agent history** compares selected context with the title and distinct excerpt locations of every indexed source in the same scope for each retrieval. It reports the difference as estimated savings, floored at zero. This comparison is useful for spotting excessive context. Consult actual provider usage for billing.

History retains up to 1,000 retrieval receipts. Each stores selection IDs, versions, scores, budget, measured retrieval time and optional session information. Replay checks the current source. Changed or unavailable passages are omitted. History cannot reconstruct a revoked text. Previous exports or messages already sent to a provider are separate copies.

A separate **Briefing history** widget opens each retrieval and compares the selected context with all indexed excerpts. The display keeps claim text and the original query off this card. Add it separately from the claim widget or use a Tall or Large paired view.

## Check an earlier briefing

Use [Session review](MemoryImpact.md) to see changes across several briefings, find the original position of a particular claim, and mark the changes you reviewed on this Mac.

![A corrected paper choice, a disputed owner and one unavailable line](images/briefing-changes.png)

Open a retrieval in **Agent history** or select a row in the **Briefing history** widget. If a cited claim has changed, **Changes** opens first. Use **Briefing** to see the original evidence that can still be reproduced. Press ⌘R to check again.

Use **Compare** to ask a new question in that scope without saving it. The local preview separates current claims that were already present from lines that would need to be transmitted. The **Returning clients** panel measures new text against the full selected briefings for requests that supplied a previous receipt. These requests still count once at full selected size in **Estimated tokens**. See the [reuse protocol](MemoryTools.md#reuse-exact-lines-while-asking-a-new-question) and [100-session test](MemoryHandoffs.md).

| Change | What to do |
| --- | --- |
| Replaced | Open the new claim and check the source for the correction. |
| New conflict | Check the competing claim before acting on either value. |
| Conflict cleared | Review the surviving claim. This alone does not certify it. |
| Revised | Check the current wording, evidence and trust level. An older receipt may lack enough information to verify its exact text. |
| Unavailable | Stop using that line. Its former text stays hidden. |

Line numbers refer to the original order. Several positions can lead to the same current decision. **Show update for an agent** includes each new claim at most once. It skips claims already present in the unchanged lines and limits the update to 500 estimated tokens. Click a changed claim for its evidence. The original and update estimates count only assembled context. This check sends nothing and saves no additional history.

Checking a receipt can find a new conflict or follow an explicit correction. It cannot discover an unrelated new fact or infer a replacement from similar wording. Run a new search when you need a fresh view of the project.

## Give a worker limited access

**Agents & tools** controls automatic briefings, handoff suggestions and the separate CLI/MCP permission. Use a saved project restriction for workers with a single assignment. A UI filter alone is not a permission. Approve the intended destination before use. Keep sensitive personal writing outside the shared scope.

See [Memory tools](MemoryTools.md) for read-only setup and the two optional proposal commands. Any client with access to evidence can copy it. A general Daymark server can have additional tools that read original task or note records. Select the Memory preset and inspect the exact client configuration.

## Remove a saved copy

A correction or a model proposal can keep a private passage after its source leaves the index. When Memory is enabled, open the menu beside **Add memory** and choose **Saved copies**. When indexing is off, use **Manage saved copies** on the Memory page. You can do this without granting access to any source. If the whole module is hidden, show it in Settings first.

The list covers all projects and shows only types, dates, stored record sizes and IDs. **Check source** opens evidence only while the current settings authorize it. Choose **IDs** to compare a copy with a source, or start from the drive icon in **Sources → Excluded**. Related copies are identified through stored origin links. Older entries and manually retyped text can lack those links, so check the full list too.

**Delete…** removes one reviewed copy from the current workspace. It keeps the source record in its own module, the original file on disk, the exclusion list and prior backups intact. A changed copy must be reviewed again. Deletion cannot be undone here. This is not a secure erase procedure.

## Keep a copy or recover

**Export relationships** writes JSON Lines for the selected scope, including inactive and unverified claims and up to 12 independent supporting sources per relationship. This is readable text. The export is checked again before saving. **Rebuild index** rederives the index from the current authorized data, discarding cached vectors and retrieval history.

To [compare two exports](Changes.md), choose **Compare exports…** in **Manage memory** or on the Memory introduction. The separate Daymark Changes viewer works without an active workspace.

Use [Backup](Backups.md) for a restorable database. A backup can include private records, imported text, approval settings, saved corrections and quoted evidence attached to authored proposals. Protect it accordingly. Do not put the live database, the adjacent `.memory` directory or private exports in a source repository. The derived files contain readable text and embeddings and are disposable. Removing the app alone does not remove its workspace. Clearing an index cannot erase data from earlier backup snapshots.

The update that introduced revision-aware name rules rebuilds the derived catalog once, discarding earlier receipts and cached vectors. Records and saved source choices stay in place. Older confirmations may need review if they referred to a linked label or proposal. For migration details and limits, see the [authorization audit](audits/memory-privacy.md).

For engineering details, see [the Rust engine](MemoryEngine.md), [evaluation results](MemoryEvaluation.md) and [architecture decisions](research/memory-architecture.md).

In Agent history, [review a worker’s outcomes](MemoryOutcomes.md) against the starting points the worker chose. Save only the decisions you have made.

See [the provider guide](MemoryProviders.md) to add a new source type. The [agent briefing guide](AgentMemory.md) explains how to authorize a project, examine a request and keep an outcome after a run.
