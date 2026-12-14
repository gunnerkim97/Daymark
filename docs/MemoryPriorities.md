# Choose what an agent sees first

A print workshop often uses three kinds of paper. Most briefings should lead with the stock that the team normally orders. A request that names a different material should still cover that job. You can try both requests on your Mac and see the effect before saving an ordering choice.

## Try a request

1. In **Memory**, include Projects and the sources for your work. Choose the project, open **Agent history**, then choose **Review priorities**. You can also open an earlier project receipt and choose **Review priorities for this project**.
2. Type a likely request or leave it blank for a general handoff. Pick 500, 2,000 or 8,000 estimated tokens and choose **Preview**. This rehearses a session without an attached task. Sources, your actual request, task context and model availability can change a later session.
3. Compare the **Standard** and **With choices** columns. A dash means a claim falls outside that briefing. The row stays put as its number changes. **Prefer** raises the claim’s score. **Less often** lowers it. **Normal** removes your adjustment. None of these choices guarantees inclusion or exclusion.
4. Use **Compare exact text** to read the outgoing evidence in each version. Check the status, quote and original record under **Evidence**. The two versions use the same candidate list and token budget.
5. **Save priorities** applies the changes to future project briefings. **Undo edits** restores the version you opened. **Reset project** changes the preview first. Save the empty selection to remove the choices.

When you start from a previous receipt, **From this receipt** shows only the lines that are still usable exactly as prepared. The original request is never recovered. **All candidates** includes other claims in the current selection pool. **My choices** can include claims outside this request. A choice cannot force an unrelated claim into the pool.

## What can change

| Action | Effect |
| --- | --- |
| Preview a request | Reads the permitted project and uses text, links and eligible on-device embeddings. The preview skips server queries, saves no receipt and starts no agent. |
| Save | Updates up to 64 explicit choices for a project. Each refers to an exact claim version. It does not confirm a claim or change its evidence. |
| Start a project session | A matching claim receives a score adjustment before diversity and budget selection. An authorized agent or tool can see the ranking reason in the receipt. |
| Search, browse or follow a question | Ordinary retrieval keeps its original ranking. Other projects and unscoped sessions receive no adjustment. |
| Change a source or its permissions | A choice no longer matching scope or evidence is ignored. A blocked, disputed, denied or unreviewed suggestion cannot receive a boost. Save a revised selection to drop stale choices. |
| Remove a project | Its old choices cannot grant access. Use **Memory settings → Agents & tools → Briefing priorities** to remove the record even if the project is gone or indexing is off. Removing it here takes effect after confirmation, independently of saving the settings form. |

Use **Exclude source** to withdraw material. Lowering a rank leaves an authorized client free to request it directly. The editor cannot change an already sent message.

## Storage and verification

The workspace keeps a private `memoryPriorities` row keyed by project UUID. Each choice stores a claim ID, a direction and a digest of the claim including its evidence. The row also contains a scope fingerprint and a random write version. It contains no request, source excerpt or prior answer. Full local workspace backups can carry the record. There is no CLI or MCP command for reading the list or editing it. Agents never set preferences by repetition.

The score changes are +0.22 and −0.18. Other ranking signals can override either. Saving checks that the current index, scope, source snapshot, expiration time and saved preferences still match. Existing embeddings stay available. Rebuilding the index by itself does not delete the workspace choices.

Run `scripts/check-memory-priorities.sh` for hidden native checks. The Swift suite includes changed claims, permissions, project boundaries, the assistant path, conflicting claims, stale writes and removal after deletion. The separate release study runs with `scripts/memory/study.sh priorities`.

## Checking the effect

The release study on an M1 Pro created 20 small synthetic projects, half in each language. Each team had four alternatives with the same timestamp. We preferred a different material in rotation. The study compared three broad questions with two questions that named a different material. It used local text and relationship ranking without an embedding or generative model.

| Request | Questions | Target first, standard | Target first, with priority | Median preview |
| --- | ---: | ---: | ---: | ---: |
| Broad request for the project | 60 | 24 | 60 | 15.875 ms |
| Names another material | 40 | 40 | 40 | 15.948 ms |

The preferred material was already present in all 60 broad answers. The change made it easier to find at the top. All 40 explicit requests kept their named alternative first. Combined estimates for the paired evidence stayed at 39,850 tokens per version. A separate tool connection reproduced each of the 100 adjusted previews exactly using the same question, project and budget. After removing the preferred record, all 20 choices went stale and no longer affected ranking.

UUIDs break some ties in the standard order. Repeating this experiment can change that column. The study measures an explicit preference among close candidates. It cannot tell whether a personal preference is helpful, whether a different query will override one, or how a model will use a particular ordering.
