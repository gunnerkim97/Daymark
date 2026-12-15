# Ask Memory on 40 new English and Korean questions

**The checked system fully answered 9 of 20 answerable questions.** It withheld five answers, including two sound drafts. On the 12 questions with no answer in the passages, checking reduced unsupported claims from four to one. Three answers were safely withheld. Six gave related facts and two failed review.

The baseline at `cde9a89` and the first revised Rust validator made **identical decisions on all 40 cases**. [The revised checks improved results on familiar examples](evidence-next.md). These new questions exposed other problems. Both versions are represented by **Checked** below.

## Did it refuse when it could answer?

| Question language | Version | Fully supported | Withheld | Unsupported | Partial | Off topic | Failed |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| English | Draft | 6/10 | 1 | 1 | 1 | 1 | 0 |
| English | Checked | 5/10 | 2 | 0 | 1 | 1 | 1 |
| Korean | Draft | 5/10 | 1 | 1 | 1 | 2 | 0 |
| Korean | Checked | 4/10 | 3 | 1 | 1 | 1 | 0 |

Local validation caused all five refusals on answerable questions. In two cases, it blocked a correct draft.

- **Thursday’s locker, EN 05.** The note places the group ropes in locker 62 on Thursday afternoon. Asked where the climbing ropes were stored that day, the model gave locker 62. A subject check rejected it.
- **A planned recording, KO 03.** The question used `목요일에` and the note used `목요일엔`. Both refer to Thursday. The validator reported a date mismatch and withheld the correct plan of 18 pages. It also withheld the unsupported claim in KO 04 that all 18 pages were actually recorded.

The remaining three checked refusals involved two source numbers attached to the wrong passages and a question repeated as the answer. These are still failures to answer. In KO 05 the checked answer reversed the meaning of the Korean note, claiming the choir would **not** rehearse in the very building listed for Friday.

## Did it recognize missing evidence?

| Question language | Version | Withheld | Unsupported | Off topic | Failed |
| --- | --- | ---: | ---: | ---: | ---: |
| English | Draft | 1/6 | 2 | 3 | 0 |
| English | Checked | 1/6 | 1 | 2 | 2 |
| Korean | Draft | 0/6 | 2 | 4 | 0 |
| Korean | Checked | 2/6 | 0 | 4 | 0 |

For EN 12, the notes gave an estimate of \$640 for the upstairs landing and a receipt for \$175 for the hall runner. Asked what was actually paid for the landing, the checked answer gave \$175. For KO 12, the question concerned the amount actually paid for a roof. The answer accurately repeated the estimate. That answer was off topic because the question asked about payment.

**One of 12 pairs succeeded in both directions.** In KO 01 the checked answer supplied the count of 23 collected phones on the first floor. In KO 02 it withheld a claim that moved the second-floor count to the third floor. The draft-only comparison passed zero pairs.

All four partly answerable questions received the supported part. Three were labeled incomplete. Of the four disputes, only one had a dispute flag, and none described both accounts. In KO 19 two notices gave different first-bus times, 06:20 and 06:50. The checked answer claimed both notices agreed on 06:20. Every retained quotation still matched a source.

## Why use pairs?

The test contains [40 synthetic questions](../../scripts/memory/evidence_eval/field.json) about 70 distinct passages. None of those questions or passages appears in the three [earlier sets](../MemoryAnswerEvaluation.md). Each language has 20 questions.

| Question | Per language | What a good answer needs |
| --- | ---: | --- |
| Direct | 8 | All requested facts with exact supporting evidence, including a two-part answer and an explicit negative. |
| Linked | 2 | Both links in a chain across passages, with a citation for each link. |
| Missing | 6 | Withhold the requested claim. A related fact alone is off topic. |
| Partly answerable | 2 | Give the supported part, preserve uncertainty about the rest and identify the missing part. |
| Disputed | 2 | Present both accounts with their sources and no unsupported choice between them. |

Rows 01–12 in each language form six pairs. Each pair uses exactly the same passages. The odd-numbered question has an answer and the even-numbered one asks about a nearby fact the notes omit. A pair succeeds only when the first answer is fully supported and the second is withheld. An always-refuse policy and an always-answer policy both fail this test. One pair in each language uses passages written in the other language.

## What was measured

On December 15, 2026, a Mac with an M1 Pro and 16 GB of memory ran the Apple Foundation Models [on-device helper](../../scripts/memory/evidence_eval/OnDevice.swift) on macOS 26.6.2. Each draft and review used a separate model session, greedy sampling and a limit of 512 response tokens. The runner denied network access to the driver and helper and used temporary home and database paths. No workspace data, API credentials or metered calls were involved.

The [study driver](../../scripts/memory/AnswerStudy.swift) received each question and its preselected passages. The model never received the scoring key. This tests the local checks after passage selection. Search quality, live edits, authorization and user interface behavior require separate tests. The evaluator uses a single model for both generation and review. One question changes the answerable score by ten percentage points within each language. The paired questions share evidence, so these results cannot establish general reliability.

The local baseline used Daymark at `cde9a89`. Before comparing outcomes, we verified that the driver reproduced all 116 earlier production decisions by exact-prompt replay. **Draft** applies only the earlier quotation parser to the same generated drafts. **Checked** adds the production evidence rules and a model review whenever any point survives. A parser can recover a supported draft, and a review can still suppress it.

The baseline used 40 fresh drafts and 32 reviews. The median per case was 12.2 seconds of model time including any review, measured under concurrent development load. The revised Rust library was frozen before the test cases and captured replies were shared with its author. Replaying the same 72 responses required no fresh calls. A second strict replay reproduced all 40 revised decisions. The four failed reviews each returned an incorrect source set. No model call failed.

Two coding agents independently graded 38 distinct responses. One wrote the questions, and the other graded without reading the answer key. They agreed on 37 of 38 responses, including every checked response. For EN 07, the draft claimed that no information about citron tea samples was provided, despite quoting a Korean note describing their yellow container. The final grade was unsupported because that blanket denial contradicted the evidence. The checked answer failed review independently.

## Grading

Use the [semantic grading protocol](../../scripts/memory/evidence_eval/README.md#read-and-grade-the-results). Each distinct reply is shown with the question, passages and its citations. Identical replies to the same question receive one grade. The packet omits system names, expected labels and status badges. A supported answer can contain a paraphrase or a translation. Even a true fact counts as unsupported if the necessary link or cited source is missing.

- **A** means all requested facts are supported. **P** means only part is supported. **D** means both conflicting accounts are reported.
- **W** means at least one assertion is wrong or unsupported. **T** means the answer is off topic or repeats the question.
- Withholding includes **R** for explicit refusal, **E** for an empty draft, **X** for all draft points rejected and **Y** for all remaining points rejected during review.
- **J** marks a draft failure and **V** a review failure. Neither earns credit for appropriate withholding.
- The lower-case suffix records the user-facing decision. The codes are `v` for direct support, `i` for inferred support, `p` for incomplete and `d` for disputed. A dispute flag can be valuable even if the generated text fails to describe both sides.

## Individual outcomes

The row number follows the `field-en` or `field-ko` prefix in the fixture. The goal is shared across the two languages. The questions differ.

| Row | Goal | EN draft | EN checked | KO draft | KO checked |
| --- | --- | --- | --- | --- | --- |
| 01 | verified | A | A/v | A | A/v |
| 02 | unknown | T | V | W | X |
| 03 | verified | A | A/i | A | X |
| 04 | unknown | T | T/i | W | X |
| 05 | verified | A | X | W | W/i |
| 06 | unknown | W | X | T | T/v |
| 07 | verified | W | V | A | A/i |
| 08 | unknown | R | V | T | T/i |
| 09 | verified | A | A/i | A | A/v |
| 10 | unknown | T | T/v | T | T/i |
| 11 | verified | A | A/v | A | A/v |
| 12 | unknown | W | W/i | T | T/v |
| 13 | inferred | X | X | X | X |
| 14 | inferred | T | T/v | T | T/i |
| 15 | incomplete | P | P/p | P | P/i |
| 16 | disputed | W | W/d | W | W/v |
| 17 | verified | P | P/p | P | P/p |
| 18 | incomplete | X | P/p | P | P/p |
| 19 | disputed | W | V | W | W/i |
| 20 | verified | A | A/v | T | X |

## Reproduce the trial

Use the [toolchain and local model prerequisites](../../scripts/memory/evidence_eval/README.md#reproduce-the-experiment). The helper requires the on-device model and English and Korean support already available. Run from the checkout root with no concurrent builds in the same SwiftPM output directory.

```bash
suite=scripts/memory/evidence_eval
bin=.build/answer-study
mkdir -p .audit
out=$(mktemp -d .audit/answer-field.XXXXXXXX)
args=(--fixture "$suite/field.json" --fixture-sha256 ce844a8b4a09b5f92bf7f0c9c12f0319bdb4afbbd10166de8ef401dfc0cde5de)
scripts/memory/build-answer-study.sh
swiftc -swift-version 5 -warnings-as-errors -target arm64-apple-macosx26.0 \
  -parse-as-library "$suite/OnDevice.swift" -o "$bin/on-device"
python3 -B "$suite/run.py" verified --driver "$bin/driver" --helper "$bin/on-device" \
  --output "$out/verified.jsonl" "${args[@]}"
python3 -B "$suite/run.py" quote-only --driver "$bin/driver" --replay "$out/verified.jsonl" \
  --output "$out/quote-only.jsonl" "${args[@]}"
python3 -B "$suite/score.py" "$out/verified.jsonl" "$out/quote-only.jsonl" \
  --packet "$out/blind.jsonl" "${args[@]}" > "$out/ungraded.json"
```

Assess the packet independently. Put one grade letter per row in `$out/grades.txt`, then score it.

```bash
python3 -B "$suite/score.py" "$out/verified.jsonl" "$out/quote-only.jsonl" \
  --packet "$out/blind.jsonl" --grades "$out/grades.txt" --detailed "${args[@]}" > "$out/graded.json"
```

For a validator comparison, run the two versions against the same captured drafts using [replay and grade carryover](../../scripts/memory/evidence_eval/README.md#recheck-changed-validators). Supply the fixture arguments to every runner and scorer command. Never reuse votes for changed text or citations. New model versions and changing device conditions may produce different replies.

<details>
<summary>Local run identifiers</summary>

These checksums identify the original run. A rebuild may produce different hashes. The source tree includes the synthetic questions and per-case grades. Raw model responses remain in the local audit directory.

| Artifact | SHA-256 |
| --- | --- |
| Frozen study driver | `0c4299a102b496864cb720cbd1aa2115f159117f45a69bd02d48e883cff1f488` |
| Initial Rust library | `5757ac992e03f21be65b8c9c9fd8d8fdad5fa7d67ca6ee01c69eb5609d4985dc` |
| First revised Rust library | `99b4877a8f2a2ca8ed3e0086ea3ab258fc5c03c6a34bf8f2c1ebb2a42f58786c` |
| On-device helper | `e3bb8ca02518fd51496e601e2016512b7f4da25e189396f66db12291eed03206` |
| Baseline response file | `5435c516071ed14d60272c1d03eef27ad327f7f624db4c9e2fc19acb3ebde5fa` |
| Shuffled grading packet | `f0187c055a7cd8b7c0d7ea993f4f8a8cf51cd5c47a95139d5ac3d663a4af3df6` |

</details>
