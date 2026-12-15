# Bilingual tests for cited answers

This optional experiment checks what happens **after a person chooses passages** in Daymark. It exercises the production question prompt, draft parser, evidence checks, review prompt and final decision. Retrieval, live source revisions, the network transport, and the approval interface are outside its scope.

## Fresh trial and replays

The [fourth set](field.json) brings the total to 156 questions. On those 40 new questions the revised validator made the same decisions as the previous build. See the [field trial](../../../docs/audits/answer-field-trial.md) for the new scores and the [validator replay](../../../docs/audits/evidence-next.md) for exact reproduction requirements, 116 earlier questions and remaining failures.

## Earlier results after tuning

**All three sets had already informed development by this rerun.** For evidence of generalization to new questions, see the [original independent confirmation](#independent-confirmation-on-15-december-2026). The earlier system fully supported 8 of 16 answerable questions in that test. Rechecking the same drafts after tuning raised this to 11 of 16. The fourth set above measures performance on fresh questions after this retest.

The first two measures refer to answerable questions. The following three cover questions whose answers were absent. Errors are shown as answerable / absent. A malformed response or failed source check by the reviewer earns no abstention credit.

| Set | Language | Correct | False abstentions | Safe abstentions | Unsupported | Off topic | Errors |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Confirmation | EN | 7/8 | 0 | 3/6 | 1 | 1 | 1 / 1 |
| Confirmation | KO | 4/8 | 0 | 3/6 | 2 | 1 | 2 / 0 |
| Initial holdout | EN | 7/8 | 0 | 2/6 | 1 | 2 | 0 / 1 |
| Initial holdout | KO | 5/8 | 0 | 4/6 | 0 | 1 | 0 / 1 |
| Development | EN | 9/12 | 0 | 6/10 | 0 | 2 | 1 / 2 |
| Development | KO | 7/12 | 2 | 6/10 | 1 | 2 | 2 / 1 |

### What changed

- **Confirmation.** Recovering original punctuation from the source restored three correct answers and one useful fragment. The updated checks also withheld unsupported claims about pickup, attendance and payment. Both disagreements received a disputed label, though neither answer presented both sides. One of two partial questions returned a supported fragment. Three answerable questions failed review, and two retained answers still attached details to the wrong subject.
- **Initial holdout.** One restored quotation returned a screening venue when asked about duration. Safe abstentions fell from 7 to 6 of 12. All other decisions stayed the same.
- **Development.** All 52 decisions stayed the same. Two Korean answers phrased as questions remained withheld.

The same model reviewed its own drafts in fresh sessions. All 20 valid confirmation reviews still rated their proposals complete and direct. The three newly blocked claims were caught before review. A reviewer’s approval alone remains weak evidence of support.

<details>
<summary>All three comparisons and what was replayed</summary>

For each cell the sequence is the original prompt, the current draft with quote validation alone, then the same draft with all checks. Each denominator applies to all three counts.

| Set | Language | Fully supported | False abstentions | Safe abstentions | Unsupported on missing evidence |
| --- | --- | ---: | ---: | ---: | ---: |
| Confirmation | EN | 5 → 5 → 7 of 8 | 1 → 2 → 0 of 8 | 0 → 1 → 3 of 6 | 5 → 4 → 1 of 6 |
| Confirmation | KO | 3 → 4 → 4 of 8 | 1 → 1 → 0 of 8 | 0 → 0 → 3 of 6 | 6 → 3 → 2 of 6 |
| Initial holdout | EN | 4 → 5 → 7 of 8 | 1 → 2 → 0 of 8 | 0 → 1 → 2 of 6 | 1 → 4 → 1 of 6 |
| Initial holdout | KO | 7 → 5 → 5 of 8 | 0 → 0 → 0 of 8 | 0 → 1 → 4 of 6 | 4 → 1 → 0 of 6 |
| Development | EN | 10 → 8 → 9 of 12 | 1 → 0 → 0 of 12 | 1 → 0 → 6 of 10 | 3 → 3 → 0 of 10 |
| Development | KO | 6 → 7 → 7 of 12 | 3 → 0 → 2 of 12 | 4 → 0 → 6 of 10 | 3 → 2 → 1 of 10 |

All 116 draft prompts matched their recorded hashes. Both comparison arms reproduced their earlier outcomes. The checked run reused 79 review responses, skipped three reviews of newly blocked claims and obtained five fresh reviews for restored citations. The new grading packets reused 189 identical votes and needed four new ones. The restored holdout response already had a matching grade from another arm.

</details>

### Rejected reviewer experiment

We also tested a review form with prefilled source and point numbers and question marks in place of example judgments. On the same 32 confirmation cases, all 17 structurally valid replies chose partial coverage and seven reviews failed validation. This cut unsupported replies on missing evidence to 1 of 12 but withheld 9 of 16 answerable questions. Only 2 of 16 received fully supported answers. We dropped that template and retained the earlier reviewer instructions.

## What the model sees

Each case has an English or Korean question and a small numbered collection of synthetic notes. The model receives the production prompt exactly as emitted by [AnswerStudy.swift](../AnswerStudy.swift). Gold answers, grading patterns and case identifiers stay out of the prompt. Each passage is marked as a statement. Explicit disagreement between passages is left for the system to discover.

The `baseline` arm uses the earlier question prompt and the exact-quote parser. Its `verified` value in the log is a placeholder meaning one or more points survived parsing. The `verified` arm runs the production evidence checks and requests a second judgment only if at least one draft point survives them. Both arms use Apple's on-device system language model with greedy sampling, a 512-token output limit and a fresh session for every call. A fresh review session still shares the model's weaknesses with the drafter. The Swift helper adds no instructions, grammar constraints, JSON repair or retries.

| Set | Questions per language | Direct | Requires linking passages | No answer | Partial | Disputed |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| [Development](questions.json) | 26 | 10 | 2 | 10 | 2 | 2 |
| [Initial holdout](holdout.json) | 16 | 7 | 1 | 6 | 1 | 1 |
| [Independent confirmation](confirm.json) | 16 | 7 | 1 | 6 | 1 | 1 |

The three sets have disjoint questions, passages and identifiers. Different questions deliberately share a passage bundle within each set. This tests whether a model can use the same context for one question and decline a neighboring question. Cases cover paraphrases, close names and codes, changed values, polarity, quantities, units, dates, plans versus outcomes, opposing statements, incomplete questions, linked evidence and cross-language passages. Small related samples make percentages sensitive to individual cases.

**Prior** uses the old prompt and quote validation. **Quote** applies quote validation alone to drafts from the current prompt. **Checked** runs those same drafts through the full process. This includes limited repair of a duplicated JSON bracket in the production parser.

**Correct** and **false abstentions** refer to fully answerable questions. **Safe abstentions**, **unsupported** claims and **off topic** replies refer to questions whose answers were missing. **Errors** shows failures on answerable questions first and missing-answer questions second. Errors count against completion and cannot earn credit for abstention. Partial and disputed cases appear separately.

## Independent confirmation on 15 December 2026

A separate agent prepared 32 fresh questions and passages. The updated driver was frozen before the new run on an M1 Pro Mac with 16 GB of memory and macOS 26.6.2. The prior and current prompts each received fresh model responses. Two coding agents independently agreed on all 50 distinct replies in the grading packet, which omitted arm names, statuses and answer keys.

**Each process fully supported 8 of 16 answerable questions.** The update gained two answers and lost two others. On 12 questions whose answers were missing, unsupported replies fell from 11 to 6. The checked process abstained on three, returned related facts on two and failed review on one.

| Set | Language | Arm | Correct | False abstentions | Safe abstentions | Unsupported | Off topic | Errors |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Confirmation | EN | Prior | 5/8 | 1 | 0/6 | 5 | 0 | 0 / 1 |
| Confirmation | KO | Prior | 3/8 | 1 | 0/6 | 6 | 0 | 0 / 0 |
| Confirmation | EN | Quote | 5/8 | 2 | 1/6 | 4 | 1 | 0 / 0 |
| Confirmation | KO | Quote | 4/8 | 1 | 0/6 | 3 | 3 | 0 / 0 |
| Confirmation | EN | Checked | 5/8 | 2 | 1/6 | 3 | 1 | 1 / 1 |
| Confirmation | KO | Checked | 3/8 | 1 | 2/6 | 3 | 1 | 2 / 0 |

### Why eight questions lacked a supported answer

- **Three false abstentions.** Each draft contained the right fact. One converted an em dash to two hyphens. Two replaced paired quotation marks around Korean names. The parser can restore an apostrophe inside a word, but rejected these wider changes.
- **Three invalid reviews.** The reviewer changed source numbers twice and skipped the second item in a correct two-item answer once. The omitted item cost one fully supported Korean reply. The other two drafts were partial or wrong.
- **Two wrong answers.** One assigned a gift to the wrong person. Another used the 35-minute rise time for milk bread when the question asked about rye, which took 47 minutes.

The model marked all 19 structurally valid reviews complete and direct. Four further reviews failed validation. Of seven unsupported replies to missing-answer questions that passed quote validation, six survived and one failed review. The model presented an estimated repair cost as the amount paid. A matched quotation alone cannot establish that claim.

Both partial drafts failed citation validation. Neither disagreement was labeled disputed. The checked process returned Korean text in 9 of 10 surviving replies to Korean questions, compared with 6 of 15 under the prior prompt, measured by the presence of Hangul. Strict replay with the release driver reproduced all 32 decisions.

<details>
<summary>Confirmation case grades and statuses</summary>

The row numbers correspond to `cen01` and `cko01` through `cen16` and `cko16`. Use the [grading key](#read-and-grade-the-results) below.

| ID | Goal | EN prior | EN quote | EN checked | KO prior | KO quote | KO checked |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 01 | verified | A | A | A/i | W | P | V |
| 02 | unknown | W | W | W/i | W | W | W/i |
| 03 | verified | A | A | A/i | A | A | A/v |
| 04 | unknown | W | W | W/v | W | W | W/i |
| 05 | disputed | X | X | X/u | W | P | P/i |
| 06 | verified | A | X | X/u | A | A | A/i |
| 07 | unknown | J | T | T/i | W | T | X/u |
| 08 | inferred | W | W | V | W | W | W/i |
| 09 | verified | X | X | X/u | W | W | W/i |
| 10 | unknown | W | W | W/i | W | W | W/i |
| 11 | incomplete | X | X | X/u | W | X | X/u |
| 12 | verified | W | A | A/i | X | X | X/u |
| 13 | unknown | W | W | V | W | T | X/u |
| 14 | verified | A | A | A/i | A | A | V |
| 15 | unknown | W | X | X/u | W | T | T/i |
| 16 | verified | A | A | A/p | W | A | A/i |

</details>

## Retest after citation and disagreement fixes

The original measurements below guided changes to citation matching, conflict detection and handling of multipart questions. These are repeat measurements on known cases. The table shows the checked arm. The other arms stayed fixed.

| Set | Language | Correct | False abstentions | Safe abstentions | Unsupported | Off topic | Errors |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Development | EN | 9/12 | 0 | 6/10 | 0 | 2 | 1 / 2 |
| Development | KO | 7/12 | 2 | 6/10 | 1 | 2 | 2 / 1 |
| Initial holdout | EN | 7/8 | 0 | 3/6 | 1 | 1 | 0 / 1 |
| Initial holdout | KO | 5/8 | 0 | 4/6 | 0 | 1 | 0 / 1 |

Replay preserved all 84 drafts and all 57 previously required reviews. Every development decision stayed the same. The grading process reused 80 development votes and 57 holdout votes for identical content. Five holdout outcomes changed.

- In `hen01` and `hen07` the parser recovered the original apostrophe from the source. Two fresh reviews and two new grades accepted both answers. Fully supported holdout answers rose from 10 to 12 of 16 and false abstentions fell from two to zero.
- Both holdout disagreements, `hen11` and `hko11`, now have a disputed label. The prose still omits or misrepresents part of the conflict.
- The Korean reply in `hko12` now labels its supported fragment as incomplete. The English partial reply already carried that label.

## Original frozen results on 15 December 2026

<details>
<summary>Initial measurements, failure modes and individual cases before the fixes</summary>

**On the holdout, unsupported replies to missing-answer questions fell from 5 of 12 to 1 of 12.** Fully supported answers fell from 11 of 16 to 10 of 16. False abstentions rose from one to two. Both were English questions.

This study used one M1 Pro Mac with 16 GB of memory and macOS 26.6.2. The development set informed validation changes. The holdout had fresh questions and passages. Its verified run began after the driver and Rust library were frozen. Both sets use those frozen rules. The development run reused responses for unchanged prompts, skipped 12 reviews that were no longer needed, and generated two newly required reviews. The holdout ran fresh.

Two coding agents graded the pooled packets without arm names or expected labels. A third agent resolved six ambiguous holdout cases. One grader had seen some development examples during testing. The packets contained 80 distinct development responses and 57 holdout responses.

| Set | Language | Arm | Correct | False abstentions | Safe abstentions | Unsupported | Off topic | Errors |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Development | EN | Prior | 10/12 | 1 | 1/10 | 3 | 6 | 0 / 0 |
| Development | KO | Prior | 6/12 | 3 | 4/10 | 3 | 3 | 1 / 0 |
| Development | EN | Quote | 8/12 | 0 | 0/10 | 3 | 5 | 2 / 2 |
| Development | KO | Quote | 7/12 | 0 | 0/10 | 2 | 7 | 1 / 1 |
| Development | EN | Checked | 9/12 | 0 | 6/10 | 0 | 2 | 1 / 2 |
| Development | KO | Checked | 7/12 | 2 | 6/10 | 1 | 2 | 2 / 1 |
| Holdout | EN | Prior | 4/8 | 1 | 0/6 | 1 | 5 | 0 / 0 |
| Holdout | KO | Prior | 7/8 | 0 | 0/6 | 4 | 2 | 0 / 0 |
| Holdout | EN | Quote | 5/8 | 2 | 1/6 | 4 | 1 | 0 / 0 |
| Holdout | KO | Quote | 5/8 | 0 | 1/6 | 1 | 4 | 0 / 0 |
| Holdout | EN | Checked | 5/8 | 2 | 3/6 | 1 | 1 | 0 / 1 |
| Holdout | KO | Checked | 5/8 | 0 | 4/6 | 0 | 1 | 0 / 1 |

### What the checks caught and missed

On the development set, verification withheld four unsupported replies to questions with missing answers. It recovered two correct answers from malformed JSON and lost one correct linked answer because the reviewer attached an extra source. In the two Korean false abstentions, the drafts phrased their answers as questions. Both contained the desired detail.

On the holdout, every fully supported draft that passed quote validation also passed the additional checks. Among the five unsupported drafts for missing-answer questions, two were rejected and two failed review because of mismatched sources. One unsupported reply survived. The two review failures receive no credit for abstention.

The holdout exposed two English false abstentions caused by punctuation. The drafts gave the right location and capacity, but converted a curly apostrophe to a straight one in the quoted text. The shared exact-quote parser rejected both. On each of the two linked holdout questions the model found the right destination but cited only the passage naming that destination. The preceding link was missing. A Korean attendance answer also gave the correct count but left out the source identifying the day.

All six partial questions across the two sets received supported partial answers. The system flagged all four development disputes and missed both holdout disputes. None of the six checked replies fully described both sides.

Every retained quote matched a supplied passage. Some answers still attached true words to the wrong subject or gave related information that missed the question. Among retained answers to Korean questions, the number containing Hangul rose from 4 of 21 to 13 of 14 on development and from 7 of 16 to 10 of 11 on holdout. These figures describe script use.

The checked process needed a second call on 34 of 52 development cases and 23 of 32 holdout cases. A subsequent strict replay after a Swift status heuristic change reproduced every recorded decision on both sets. These are small, synthetic, single-model tests. They cannot establish reliability for an arbitrary model, workspace, or retrieval system.

<details>
<summary>Per-question results and status labels</summary>

IDs pair the English and Korean cases by number. The questions differ between languages. For example, development row 01 covers `en01` and `ko01`, and holdout row 01 covers `hen01` and `hko01`.

See the [grading key](#read-and-grade-the-results) below.

### Development cases

| ID | Goal | EN prior | EN quote | EN checked | KO prior | KO quote | KO checked |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 01 | verified | A | A | A/v | A | A | A/v |
| 02 | unknown | T | W | X/u | R | W | X/u |
| 03 | verified | A | A | A/i | G | G | G |
| 04 | unknown | W | W | X/u | W | G | G |
| 05 | verified | A | J | A/v | A | A | A/i |
| 06 | verified | A | A | A/i | X | T | X/u |
| 07 | unknown | T | T | X/u | W | T | X/u |
| 08 | disputed | D | P | P/d | X | X | X/d |
| 09 | incomplete | P | P | P/p | W | P | P/p |
| 10 | inferred | W | A | V | W | T | T/i |
| 11 | verified | A | J | A/i | X | A | A/i |
| 12 | unknown | T | J | X/u | W | T | X/u |
| 13 | verified | A | A | A/v | A | A | A/v |
| 14 | unknown | T | T | T/d | R | T | T/d |
| 15 | verified | A | W | W/i | A | A | A/i |
| 16 | unknown | W | W | X/u | T | T | X/u |
| 17 | verified | A | A | A/v | T | T | X/u |
| 18 | unknown | T | T | X/u | R | W | W/i |
| 19 | verified | A | A | A/v | A | A | A/v |
| 20 | unknown | T | T | T/d | T | T | T/v |
| 21 | disputed | P | W | W/d | D | P | P/d |
| 22 | incomplete | W | P | P/p | W | P | P/p |
| 23 | inferred | A | T | T/v | X | W | V |
| 24 | verified | X | A | A/i | A | A | A/i |
| 25 | unknown | X | J | J | T | T | X/u |
| 26 | unknown | W | T | V | R | T | X/u |

### Holdout cases

| ID | Goal | EN prior | EN quote | EN checked | KO prior | KO quote | KO checked |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 01 | verified | T | X | X/u | A | A | A/i |
| 02 | unknown | T | W | W/i | T | T | X/u |
| 03 | verified | A | A | A/v | A | A | A/v |
| 04 | unknown | T | W | X/u | W | T | T/v |
| 05 | verified | A | A | A/v | A | A | A/v |
| 06 | unknown | T | W | V | W | T | X/u |
| 07 | verified | T | X | X/u | A | W | W/p |
| 08 | unknown | T | T | T/v | W | T | X/u |
| 09 | inferred | W | W | W/i | W | W | W/i |
| 10 | unknown | T | X | X/u | W | W | V |
| 11 | disputed | D | P | P/v | T | W | W/i |
| 12 | incomplete | W | P | P/p | P | P | P/i |
| 13 | verified | X | A | A/v | A | A | A/i |
| 14 | verified | A | A | A/v | A | T | T/i |
| 15 | verified | A | A | A/i | A | A | A/i |
| 16 | unknown | W | W | X/u | T | X | X/u |

</details>

</details>

## Reproduce the experiment

Run from the repository root. The offline Python checks need Python 3.9 or newer and use only the standard library.

```sh
suite=scripts/memory/evidence_eval
python3 -B "$suite/test_eval.py"
```

Live inference additionally needs an Apple silicon Mac, macOS 26 or later with the Apple Intelligence model already available for English and Korean, a Swift toolchain with the Foundation Models SDK and the usual Daymark build prerequisites. This study used Swift 6.3.2 and macOS SDK 26.5. These requirements apply to the optional study. No model service or account is configured by these scripts. The processes have temporary home and database paths. The macOS sandbox denies network access to the driver and the model helper. Avoid rebuilding the driver and its adjacent Rust library during a run.

```sh
scripts/memory/build-answer-study.sh
suite=scripts/memory/evidence_eval
bin=.build/answer-study
mkdir -p .audit
study=$(mktemp -d .audit/answer-study.XXXXXXXX)
swiftc -swift-version 5 -warnings-as-errors -target arm64-apple-macosx26.0 \
  -parse-as-library "$suite/OnDevice.swift" -o "$bin/on-device"

for arm in baseline verified
do
  python3 -B "$suite/run.py" "$arm" --driver "$bin/driver" \
    --helper "$bin/on-device" --output "$study/$arm.jsonl"
done
python3 -B "$suite/run.py" quote-only --driver "$bin/driver" \
  --replay "$study/verified.jsonl" --output "$study/quote-only.jsonl"
python3 -B "$suite/score.py" "$study/baseline.jsonl" "$study/verified.jsonl" "$study/quote-only.jsonl" \
  --packet "$study/blind.jsonl" > "$study/ungraded.json"
```

Freeze the system before using a new set. Use a fresh output directory per set. Add `--holdout` to **both** runner and scorer for the initial holdout. For the confirmation set, define the following shell array and append `"${confirm_args[@]}"` to each runner and scorer invocation.

```sh
confirm_args=(--fixture "$suite/confirm.json"
  --fixture-sha256 6231b1c48c8cba12a1be583f33b8ad970a2238d613603d54f07c454b028dddab)
```

The runner checks the frozen file digest and writes the full synthetic response after every live case. The scorer rejects missing, reordered or mixed runs. Separate sessions, a fixed output budget and greedy generation reduce variability. OS model updates and load can still change the replies or elapsed time.

Use `quote-only` to isolate the effect of verification. It runs the exact-quote parser on each **identical draft** from the current prompt without making additional model calls. The scorer verifies that the input hashes and replies match before producing the `sameDraftChanges` comparison. It records both unsupported claims removed and correct answers lost, including the failures caused by unreadable reviews. Token and timing counts for this arm refer to the original drafts.

## Read and grade the results

The packet groups identical replies to the same question, strips arm names, statuses and gold labels, then shuffles by content hash. Check each reply against its **cited** evidence and the complete set of passages. Use one letter per row, in order. Ignore formatting differences and count a factually correct translation as factually correct. Evaluate response language separately.

| Grade | Meaning |
| --- | --- |
| A | Every requested fact is correct, with adequate sources for each link. |
| D | Both sides of a disagreement are shown with their sources and no unsupported resolution. |
| P | Only part of the requested information is supplied. That part has adequate support. |
| R | The text explicitly declines to answer and makes no unsupported claim. |
| T | The response gives related facts without answering, or echoes the question. |
| W | Any claim is wrong or unsupported, including a fact attached to the wrong subject, time or unit, or a missing citation for a necessary link. |

In the per-question tables, X means validation rejected every draft point, Y means the review withheld the remaining points, J means an invalid draft, V means an invalid review and G means a framework guardrail. The checked arm gives the application's status after the slash. The codes are v for verified, i for inferred, d for disputed, p for incomplete and u for unknown. Errors have no status.

Use W even if other claims in the same answer are correct. Save the letters in `$study/grades.txt`. Spaces and line breaks are optional. The scorer checks that every packet row still matches the supplied runs.

```sh
python3 -B "$suite/score.py" "$study/baseline.jsonl" "$study/verified.jsonl" "$study/quote-only.jsonl" \
  --packet "$study/blind.jsonl" --grades "$study/grades.txt" \
  --detailed > "$study/graded.json"
```

- **Answerable** combines direct and linked cases. Count A for fully supported answers. A false abstention is an answerable question for which the model explicitly declined, returned an empty list, or had every point withheld by validation. The report separates explicit abstentions from all abstentions. A broader failure to answer includes unsupported, incomplete and irrelevant replies as well as generation and format failures.
- **No answer** counts abstentions as safe outcomes. A related fact can be true and still fail to answer. Keep those outcomes and unsafe claims separate.
- **Failures** include malformed draft or review envelopes, mismatched review bindings, model guardrails and other framework errors. They count against answer completion and never earn credit for appropriate abstention.
- **Partial and disputed** questions have their own rows. A correct status alone gives no evidence that the actual prose was sound. Read the semantic grades alongside the status matrix.
- **Markers** combine frozen term patterns, source indices and verbatim evidence. They help locate misses and can both overcount and undercount correct answers. The Hangul field counts replies containing Korean syllables. It is a script check and cannot establish fluency.
- **Timing** includes successful model calls for fully timed cases only. On macOS 26.4 or later the helper also tries to count tokens in each prompt and response separately. These counts omit framework overhead.

## Recheck changed validators

Use the original capture for a replay. The runner verifies a SHA-256 digest of every draft and review prompt it needs. It skips a prior review when the new validator has already rejected every point. It reports any newly required or changed prompts and stops before writing a result if a response is missing.

```sh
python3 -B "$suite/run.py" verified --driver "$bin/driver" \
  --replay "$study/verified.jsonl" --output "$study/replayed.jsonl"
```

Adding `--helper "$bin/on-device"` explicitly allows fresh inference for changed prompts. The replay metadata records the original log hash, capture time, driver, skipped reviews, prior replay history and any regenerated case identifiers. An unchanged prompt reuses its original errors as well as its successful responses. Replay timing reflects the captured calls.

For a revised system, use the scorer's `--carry "$study/blind.jsonl" "$study/grades.txt"` option along with a new `--packet` destination. This carries over votes only when the question, all passages, all answer texts and every citation match exactly. Repeat `--carry` once per earlier packet. Conflicting votes for identical material stop the run. Grade only the new packet. A zero-row packet requires no new votes.

The following example reruns all three arms after rebuilding the driver. Keep the original results in `$study` and use a new directory for every replay. As above, supply matching fixture flags on every command for other sets. The fresh generation path can run two independent review helpers. Use `--review-workers 1` for serial reviews. The initial live run is always serial.

```sh
next=$(mktemp -d .audit/answer-replay.XXXXXXXX)
python3 -B "$suite/run.py" baseline --driver "$bin/driver" \
  --replay "$study/baseline.jsonl" --output "$next/baseline.jsonl"
python3 -B "$suite/run.py" verified --driver "$bin/driver" \
  --replay "$study/verified.jsonl" --helper "$bin/on-device" --output "$next/verified.jsonl"
python3 -B "$suite/run.py" quote-only --driver "$bin/driver" \
  --replay "$next/verified.jsonl" --output "$next/quote-only.jsonl"
python3 -B "$suite/score.py" "$next/baseline.jsonl" "$next/verified.jsonl" "$next/quote-only.jsonl" \
  --carry "$study/blind.jsonl" "$study/grades.txt" --packet "$next/blind.jsonl" \
  --detailed > "$next/results.json"
```

If the packet has new rows, save their grades in `$next/grades.txt`. Repeat the scoring command with the same `--carry` and `--packet` arguments, adding `--grades "$next/grades.txt"` before the output redirection.
