# When should Ask Memory answer?

**Latest check.** In a [new 40-question trial](audits/answer-field-trial.md), Daymark answered 9 of 20 answerable questions fully. It withheld five, including two correct drafts. Among 12 questions without an answer in the sources, three received a safe abstention and one received an unsupported answer. Six responses missed the question and two reviews failed. [The latest Rust checks](audits/evidence-next.md) changed seven decisions across 116 familiar examples and none of the 40 new decisions.

## Earlier 32-question test

On a fresh 32-question test, the first checked version answered **8 of 16** answerable questions fully, equal to the earlier version. It gave unsupported answers on **6 of 12** questions with missing evidence, down from **11 of 12**. It also withheld three answers it could have supplied.

We traced those refusals to punctuation changes. After correcting how Daymark recovers source text and adding checks for plans, estimates and conflicting accounts, the same questions yielded **11 of 16** fully supported answers and **3 of 12** unsupported answers when evidence was absent. **The retest measures fixes on known cases.** Use the first result when judging how the system did on unseen examples.

## Confirmation in English and Korean

The [confirmation questions](../scripts/memory/evidence_eval/confirm.json) use a new set of personal notes and distractors. Each language has eight fully answerable questions, six without the answer, one partial and one dispute.

| Fully answerable | Supported / 8 | Withheld | Unsupported | Partial | Failed |
| --- | ---: | ---: | ---: | ---: | ---: |
| English, previous | 5 | 1 | 2 | 0 | 0 |
| English, draft only | 5 | 2 | 1 | 0 | 0 |
| English, first review | 5 | 2 | 0 | 0 | 1 |
| English, retest | 7 | 0 | 0 | 0 | 1 |
| Korean, previous | 3 | 1 | 4 | 0 | 0 |
| Korean, draft only | 4 | 1 | 2 | 1 | 0 |
| Korean, first review | 3 | 1 | 2 | 0 | 2 |
| Korean, retest | 4 | 0 | 2 | 0 | 2 |

| No answer in the text | Withheld / 6 | Unsupported | Off topic | Failed |
| --- | ---: | ---: | ---: | ---: |
| English, previous | 0 | 5 | 0 | 1 |
| English, draft only | 1 | 4 | 1 | 0 |
| English, first review | 1 | 3 | 1 | 1 |
| English, retest | 3 | 1 | 1 | 1 |
| Korean, previous | 0 | 6 | 0 | 0 |
| Korean, draft only | 0 | 3 | 3 | 0 |
| Korean, first review | 2 | 3 | 1 | 0 |
| Korean, retest | 3 | 2 | 1 | 0 |

- **A correct answer was hidden.** The model changed the paired curly marks around 달콩방 into straight quotes. Another draft changed a spaced em dash into two hyphens. The parser can now locate a unique matching original and return its exact bytes. Incomplete pairs, changed units and ambiguous matches still fail. The change recovered three answers and one supported fragment.
- **An estimate became a payment.** A repair stall quoted $18. A draft answered that the user paid $18. New checks withheld that claim and two other unsupported answers about attendance and pickup.
- **An answer can still sound convincing and be wrong.** The checker let through 35 minutes for rye dough when that time concerned milk bread. It also attributed another person's gift to 은재. The other three misses on answerable questions failed review validation. Zero false refusals in this retest still means **five of 16** answerable questions went without a fully supported answer.
- **Conflicts need inspection.** Two different amounts for one print run and two different times for one caption check now surface as disputes. Neither summary explained both accounts. Of two partial questions, one returned a supported song title but missed the missing accompanist and failed to mark the answer incomplete.
- **Review is fallible.** All 20 structurally valid reviews in the retest rated the proposals complete and direct. The gains came from the local checks. A separate trial supplied a blank verdict form prefilled with the right source numbers. That trial reached just 2/16 fully supported and withheld 9/16 answerable questions. We discarded it.

Across the three sets there were 116 questions. The last replay used unchanged drafts, reused 79 reviews, skipped three now-blocked reviews and generated five new reviews for changed requests. A second grader agreed on all 50 unique original confirmation responses. The four newly visible responses received one additional grading pass. See the [per-case tables and replay instructions](../scripts/memory/evidence_eval/README.md).

## How to read these counts

- **Supported** means the answer supplies all requested facts and cites every necessary link. A true fact from a different subject or a correct answer with a missing citation does not qualify.
- **Withheld** includes an explicit refusal, an empty draft and rejection of every point. On a fully answerable question this is a false refusal. On a question with no supporting evidence this is the desired behavior.
- **Unsupported** means at least one claim is wrong or lacks evidence. **Off topic** means a related fact misses the question or the response merely repeats it.
- **Failed** includes framework guardrails, unusable structure and a reviewer returning the wrong source numbers. These failures count against the ability to deliver an answer. A failure earns no credit as a safe refusal.

The broad miss rate includes every answerable case outside the supported column. Partial and disputed questions are scored separately. Showing a dispute label alone earns no credit for a balanced summary of the conflicting facts.

## What we ran

On 15 December 2026, an M1 Pro Mac with 16 GB ran the [on-device system language model](../scripts/memory/evidence_eval/OnDevice.swift) from Apple’s Foundation Models framework, offline, with greedy sampling and a 512-token response limit. Each draft and each review used a fresh session with the same model. This isolates conversations, but the two calls can make the same reasoning mistake. No private workspace, provider key or metered API was used. This is a test adapter. In the desktop app, choose a saved connection.

The [study driver](../scripts/memory/AnswerStudy.swift) feeds synthetic, preselected passages through Daymark’s actual prompt builder, parser, Swift and Rust checks and review decision. The model never receives expected answers or labels. The language labels refer to the **question**, including some prompts with sources in another language. Some questions deliberately reuse passages. These small samples are related, and one question moves a score by several percentage points.

- **Previous** uses the instructions and literal quotation checks at `9ce34dc`.
- **Draft only** sends the new questions and instructions, then applies just the earlier literal checks to those exact draft responses.
- **Reviewed** uses those same drafts with the new validation and review process. A second call is made only when at least one point survives.

Separate grading passes assessed the displayed claims and citations with the system version and expected answers hidden. Identical answers shared a grade. The scores are judgments by coding agents, not independent human ratings. The [study protocol](../scripts/memory/evidence_eval/README.md) explains the six semantic grades, exact-input replay, generation commands and per-case summary. Error cases and withheld responses are counted even when there is no text to grade.

## First holdout and fixes

The [first 32 unseen questions](../scripts/memory/evidence_eval/holdout.json) were frozen before tuning began. On the first reviewed run, the model supplied fully supported answers to **10/16** answerable questions. The previous version reached **11/16**. When no answer was available, wrong or unsupported claims fell from **5/12 to 1/12**. Two other attempts failed their review format check. They received no credit for abstaining.

| Language | Version | Fully supported / 8 | False refusals / 8 | Correctly withheld / 6 absent | Unsupported / 6 absent |
| --- | --- | ---: | ---: | ---: | ---: |
| English | Previous | 4 | 1 | 0 | 1 |
| English | First review | 5 | 2 | 3 | 1 |
| English | After fixes | 7 | 0 | 3 | 1 |
| Korean | Previous | 7 | 0 | 0 | 4 |
| Korean | First review | 5 | 0 | 4 | 0 |
| Korean | After fixes | 5 | 0 | 4 | 0 |

The two English false refusals were correct drafts that changed a curly apostrophe to a straight one. For example, the source said “There’s now room for six people” and the model copied “There's now room for six people”. The parser now recovers only a unique original span where this is the sole kind of difference, between Latin letters inside a word. Daymark shows and sends the original characters. That repair excludes altered accents, digits, ambiguous matches and closing delimiters. The separate paired-title repair described above came later.

The first review also missed both disputes. Additional checks now compare competing amounts and opposing accounts when the question asks about certainty, with matching subjects required. Both examples were flagged on replay. The competing passages are visible even though neither generated summary explained both sides adequately. Both partially answerable questions now show the supported part and the Incomplete label.

The fixes brought the replay to **12/16 supported and 0/16 withheld**. Four questions still lacked a usable answer. Three had the right detail but missed a necessary citation, including the Korean attendance answer that cited the actual count but omitted the passage connecting “that day” to Friday’s rehearsal. The other supplied a related fact about the wrong time of day. We reused identical prompt responses and generated two new reviews for the recovered citations. This retest used examples that informed the changes. The confirmation set above was kept separate until after that retest. The later punctuation expansion also let through a venue instead of a duration here, reducing safe abstentions from seven to six of twelve. The correct answer count did not change.

## Development questions

The [52 development questions](../scripts/memory/evidence_eval/questions.json) informed improvements, including time-of-day checks, handling of a repeated JSON delimiter and withholding questions presented as answers. These figures show the debugging work. Use the separate holdout above for a check against new wording.

| Fully answerable | Supported / 12 | Withheld | Unsupported | Off topic | Failed |
| --- | ---: | ---: | ---: | ---: | ---: |
| English, previous | 10 | 1 | 1 | 0 | 0 |
| English, draft only | 8 | 0 | 1 | 1 | 2 |
| English, reviewed | 9 | 0 | 1 | 1 | 1 |
| Korean, previous | 6 | 3 | 1 | 1 | 1 |
| Korean, draft only | 7 | 0 | 1 | 3 | 1 |
| Korean, reviewed | 7 | 2 | 0 | 1 | 2 |

| No answer in the selected text | Withheld / 10 | Unsupported | Off topic | Failed |
| --- | ---: | ---: | ---: | ---: |
| English, previous | 1 | 3 | 6 | 0 |
| English, draft only | 0 | 3 | 5 | 2 |
| English, reviewed | 6 | 0 | 2 | 2 |
| Korean, previous | 4 | 3 | 3 | 0 |
| Korean, draft only | 0 | 2 | 7 | 1 |
| Korean, reviewed | 6 | 1 | 2 | 1 |

The review path recovered two usable English answers with one extra closing brace. A correct two-link answer failed when the reviewer added an unrelated source ID. Two Korean drafts offered the right detail in question form. Daymark withheld both. On the four partially answerable questions, the checked system returned the supported part each time and marked it incomplete. All four disputes were flagged, yet none of the generated summaries described both accounts adequately. The desktop view opens the selected excerpts first.

Across the 26 Korean questions, 13 of 14 returned checked responses contained Hangul, compared with 4 of 21 previous responses. This detects script presence only. A correct answer in English to a Korean question can still earn factual credit.

The previous run made 52 model calls. The reviewed path used 52 drafts and 34 reviews. Median generation time per fully timed question rose from 4.63 to 8.35 seconds. Reported input and output tokens rose from 12,833 and 3,585 to 28,894 and 4,433. Token counts covered 51 of 52 and 84 of 86 calls respectively. Two new review calls were needed after parser changes. All other reused prompts had identical hashes. These are local timings during concurrent builds. External latency and charges depend on the selected connection.

## Could search find the passages?

This separate test loaded 34 unique notes per language into temporary workspaces. It used the desktop retrieval path, a budget of 500 estimated tokens and the first six eligible Ask Memory passages. A hit needed the correct note identity and full source text. The 16 cases per language with supporting evidence include the 12 fully answerable questions, two partials and two disputes.

| Search | Required passages | Questions with all required passages | Missing-answer questions returning a related passage |
| --- | ---: | ---: | ---: |
| English, text and graph | 18/20 | 14/16 | 9/10 |
| Korean, text and graph | 19/20 | 15/16 | 9/10 |
| English, with local Qwen3 | 20/20 | 16/16 | 10/10 |
| Korean, with local Qwen3 | 19/20 | 15/16 | 10/10 |

Qwen3 found the note putting a bronze mirror in a yellow box but missed the second note placing that box on shelf 8. Conversely, related text appeared for every missing-answer question with embeddings enabled. Search rank alone could not tell us when to answer. The generation study supplied the passages directly, so these are separate measurements of search and answering.

## If the reviewer always agrees

The [48 hand-written challenges](../scripts/memory/evidence_challenge.py) simulate an overconfident reviewer. The initial local checks blocked seven of 24 supported answers, including “no fee” versus “free”. After tuning, all 24 advanced and the checks blocked 12 of 16 unsupported claims, up from six. The remaining four confused taking pictures with distributing them or inferred permission from inspection. All four partial, two disputed and two complete coverage probes received the expected labels. These examples are regression tests after the fixes.

## Reproduce

Follow the [live study instructions](../scripts/memory/evidence_eval/README.md) on a compatible Mac. These additional checks run without a generative model.

```sh
scripts/memory/build-answer-study.sh
python3 -B scripts/memory/evidence_challenge.py --with-review
scripts/memory/source-recall.sh text
```

For both retrieval modes, run `scripts/memory/source-recall.sh both /path/to/Qwen3-Embedding-0.6B-Q8_0.gguf` with [the verified helper inputs](research/local-qwen.md) already cached. The script uses a temporary home and denies network access. To check approvals and the actual desktop transport, run `scripts/check-memory-answers.sh` in a logged-in Mac session.
