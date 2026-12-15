# Ask Memory

A quote can be genuine and still answer a different question. If you ask “Who built the station clock?” and a note says “Uma checks the station clock,” Daymark should leave the maker unknown. It can use that same note to answer “Who inspects it?”

Ask Memory checks individual claims against **one to eight passages you select**. Search can run locally without a language model. A checked answer uses **two separately approved requests** to connections you choose in [Agents](Agents.md). If no claim survives the first pass, the process stops there.

## Try it

Enable **Memory** and **Agents** in **Settings → Modules**. In **Agents → Connections**, set up the connection you want to use. Search also needs access to the Library note in this example.

1. In a Library note that Memory can read, write “Min confirmed the new meeting room is the East Gallery.” Add another paragraph about the previous room.
2. In **Memory → Search**, look for “meeting room”. Choose **Ask Memory**. Change the question to “Where are we meeting?” or “회의실이 어디인가요?” The labels below the question show what Daymark thinks you are looking for.
3. Select the passages you want to use. They keep their numbers from the search. Ineligible results and short excerpts can leave gaps.
4. Choose a connection, then **Review request**. Review the model, destination, numbered passages and exact message. The API view omits credentials. For a signed-in client, inspect the arguments and standard input.
5. Select **Allow this request once** and **Send question**. Daymark checks each quote against its passage and looks for mismatches. **Preview unchecked draft** shows what survived without treating it as a final answer.
6. Choose a reviewer. You can choose a different connection or use the same model in a fresh request. A different model can catch mistakes shared by repeated calls to one model. Choose **Preview check** and review the exact question, draft claims, citations and original selected passages. This request can incur a second charge.
7. If you agree, select **Allow this request once** and **Send for check**. Opening a source closes the answer sheet and clears its temporary content. **Edit question or passages** starts a new draft. **Refine search** returns to the query without automatically submitting it.

Each approval applies once. You can stop waiting, but a delivered message cannot be recalled.

## Read the result

| Label | What happened | What you can do |
| --- | --- | --- |
| Direct support | The reviewer found direct support and the local checks found a consecutive match for the normalized claim words in the quoted text with no warning. | Open the source to check its date and accuracy. The API calls this status `verified`. |
| Inferred | The answer needed a deduction, paraphrase, translation, multiple links or an inferred source. | Check each link and the original wording. |
| Incomplete | Only part of the request is covered, or one or more proposed points were discarded. | Keep the supported part and ask for the missing detail on its own. |
| Disputed | A claim is flagged as conflicting, selected accounts disagree, or the reviewer reports a conflict. | Compare the passages and dates. The model’s wording stays collapsed. |
| Unknown | No usable conclusion survived. | Check the selected text for a missed answer. Try the exact name, reference code or a different search. |

A request error, a model guardrail or an unreadable reply is a failed attempt. That tells you nothing about whether the fact exists. Even Direct support can be wrong about what the question means. Read the original before relying on a conclusion.

![A supported meeting location remains visible while an unsupported second detail is discarded](images/memory-answer-incomplete.png)

*In this scripted example the location is supported. The draft also invented a time, so the overall result is incomplete.*

![A Korean question about the room with conflicting English passages, source links and the model’s disputed claims collapsed](images/memory-answer-disputed.png)

*The disputed view puts both selected accounts first. A reviewer can overlook a disagreement or flag compatible claims. The order gives neither passage priority.*

## How verification works

1. [Search](Memory.md) combines text, graph links and optional embeddings within the allowed scope. The [question analysis](../Sources/DaymarkCore/Memory/MemoryAnswerPrompt.swift) extracts likely names, terms and requested details in English and Korean. These hints never add a source.
2. A draft contains at most six points. Each needs one to three distinct source numbers and a continuous byte-for-byte quotation from each source. Daymark can restore a unique original when a client changes an apostrophe inside a Latin-script word, straightens paired curly quotes around a short name made of letters and spaces, or renders a spaced em dash as two hyphens. It flags the restoration and uses only the exact source bytes in the citation and review. Ambiguous matches, incomplete quotation pairs and changed numbers fail. A missing link discards the entire point. The parser accepts one redundant closing token in a draft only when it can remove that token outside a quoted string and still validate the whole object. A label records the repair. Duplicate JSON keys and truncated replies fail.
3. [Rust checks](../MemoryEngine/src/evidence.rs) compare the question, claim, quotes and their surrounding sentences. They look for mismatched references, subjects, roles, units, quantities, dates, negations and time of day. They also check for some common mistakes, such as treating a price estimate as a payment. The checks run in memory without opening the index. A hard mismatch removes the claim before review. Ambiguous wording can pass with a caution.
4. A separate reviewer gets the remaining proposals with the original selected passages. It must judge every numbered point and return the exact set of source numbers for each. It cannot write a new answer or replace evidence. A missing, duplicated or mismatched decision fails the review. Partial compound claims and unsupported claims are withheld as a whole.
5. [Coverage checks](../Sources/DaymarkCore/Memory/MemoryAnswerCoverage.swift) look for unanswered parts and parallel accounts with conflicting values. [The final decision](../Sources/DaymarkCore/Memory/MemoryAnswerAssessment.swift) combines these checks, source trust and the review. A reviewer cannot restore a locally rejected claim.

These are conservative language rules and model judgments. They can miss a change of subject, misunderstand a synonym or lose part of a multi-step answer. See the [bilingual results and false refusals](MemoryAnswerEvaluation.md) for measured limitations.

## Privacy and permissions

Each message includes the question, derived hints and selected passages with trust and conflict labels. The second also includes the surviving draft. The reviewer can see **all selected passages**, including those the draft omitted, to spot contradictions. The text itself can contain personal information. Search titles, locations, stable IDs and other results stay out unless they appear in the selected text or the question. No normal task attachments, prior conversations or automatic briefing are appended. A signed-in client can add its own context. Check its active account.

Each request is bound to the desktop workspace, access policy, search receipt and connection. Daymark rechecks the source revisions and access before dispatch and before showing results. The review also depends on the original completed run and its connection. Changes to a source, permission, run or profile can invalidate a preview. Closing the window clears the answer. Agents records the connection, generic status and reported usage separately for each call. The saved runs exclude the question, passages, draft, reviewer output and provider diagnostics. The original search has its own [receipt](Memory.md#check-an-earlier-briefing). Providers may retain messages.

The desktop prompts and approvals are unavailable to CLI and MCP callers. Agents can use a [read-only local check](MemoryCitations.md#check-a-proposed-answer) against a current citation. That check makes no model call.

## Test locally

Run `make check` and `scripts/check-memory-answers.sh`. The latter uses disposable workspaces and one-use loopback listeners. It exercises both appearances, compares each request body against the bytes shown in the preview and checks opening a citation, separate approvals, withdrawal and refinement. The [core tests](../Tests/DaymarkCoreTests/MemoryAnswerTests.swift) also cover changes during key lookup or review, cancellation, data retention, Korean and English quotes, invalid chains and malformed responses. No accounts or paid services are required for these tests.
