# What the Rust evidence checks caught and missed

**15 December 2026.** On 116 familiar questions, the revised check withheld seven more responses. Five concerned facts absent from the notes. Two were wrong answers to answerable Korean questions. The number of fully supported answers stayed at **39 of 56**. The [fresh 40-question trial](answer-field-trial.md) found **no change to any decision**. The evidence so far supports a narrow reduction in known mistakes.

This test begins after passage selection. The same Swift driver ran the same recorded model responses against two Rust libraries. Nothing here measures retrieval, graph traversal, indexing or sync.

## What changed for familiar questions

The [Rust validator](../../MemoryEngine/src/evidence.rs) compares a proposed point with its citations and the sentences containing them. A hard issue removes the point before review. A caution still allows the [Swift reviewer path](../../Sources/DaymarkCore/Memory/MemoryAnswerAssessment.swift) to display it as inferred. Even a verbatim quote can answer the wrong question.

| Case | What the draft did | Effect of the revised check |
| --- | --- | --- |
| `en20`, `cen10` | Answered a manufacturer question with the person checking a clock. Credited a person returning a finished patch with stitching it. | Withheld an off-topic answer and an unsupported claim. Handling an object alone cannot establish who made it. |
| `ko18` | Reported 81 kg harvested from a note about planting 81 rows (`81줄`). | Withheld a mass taken from a count. |
| `cko04` | Assigned a 4 cm gap measured on a sheer curtain (`속커튼`) to the blackout curtain (`암막 커튼`). | Withheld the measurement for the other item. |
| `cko10` | Used an alphabetized bird index that explicitly lacked dates to identify the first sketch. | Withheld a claim about chronology. |
| `cko08` | Assigned 도윤’s glass to 은재. The gift list assigns 은재 a hemp towel. | Withheld the wrong gift. The question still needs a second passage identifying the recipient. |
| `cko09` | Took 35 minutes from the milk bread recipe for rye bread. The Korean note mentioned rye only in a comparison. | Withheld the wrong duration. The English note gives 47 minutes for rye. |

The [attribution rules](../../MemoryEngine/src/evidence/attribution.rs) run for a single cited context when the question and evidence agree in language. The [specificity checks](../../MemoryEngine/src/evidence/specificity.rs) cover selected noun phrases, units and ordering. The [outcome checks](../../MemoryEngine/src/evidence/outcomes.rs) also distinguish inspection from permission. These checks leave gaps. In `hen02`, “The library is only a backup” still became “The library has a spare key.” A backup location does not establish who has a key.

### Replay results

All three sets had informed development. Each cell compares the [previous checked version](../../scripts/memory/evidence_eval/README.md#earlier-results-after-tuning) with the revised Rust check. The **32 confirmation cases are included in the 116**. Each set also includes partly answerable and disputed questions. All eight partial and eight disputed decisions were unchanged.

| Set | Fully supported when answerable | Withheld when answerable | Safely withheld when absent | Unsupported when absent |
| --- | ---: | ---: | ---: | ---: |
| Development, 52 | 16 → 16 / 24 | 2 → 2 / 24 | 12 → 14 / 20 | 1 → 0 / 20 |
| Initial holdout, 32 | 12 → 12 / 16 | 0 → 0 / 16 | 6 → 6 / 12 | 1 → 1 / 12 |
| Confirmation, 32 | 11 → 11 / 16 | 0 → 2 / 16 | 6 → 9 / 12 | 3 → 0 / 12 |
| **Total** | **39 → 39 / 56** | **2 → 4 / 56** | **24 → 29 / 44** | **5 → 1 / 44** |

| Language | Fully supported when answerable | Withheld when answerable | Safely withheld when absent | Unsupported when absent |
| --- | ---: | ---: | ---: | ---: |
| All English | 23 → 23 / 28 | 0 → 0 / 28 | 11 → 13 / 22 | 2 → 1 / 22 |
| All Korean | 16 → 16 / 28 | 2 → 4 / 28 | 13 → 16 / 22 | 3 → 0 / 22 |
| Confirmation English | 7 → 7 / 8 | 0 → 0 / 8 | 3 → 4 / 6 | 1 → 0 / 6 |
| Confirmation Korean | 4 → 4 / 8 | 0 → 2 / 8 | 3 → 5 / 6 | 2 → 0 / 6 |

The answerable cases also include four remaining wrong answers, three off-topic responses and six failures. Missing-evidence cases include eight off-topic responses and six failures. Errors never earn abstention credit. No previously supported answer was lost in this replay. The two additional refusals still count against usefulness.

## What to test next

The [new cases](../../scripts/memory/evidence_eval/field.json) were examined **after** the revised library was frozen. The following are follow-up proposals. Use these cases as regression tests from now on.

1. **Check the event as well as the weekday.** In `field-ko03` and `field-ko04`, replacing `목요일엔` with `목요일에` in a diagnostic copy of the evidence removed the sole hard issue, `date`, from **both** drafts. It left a coverage caution. One draft correctly reports an 18-page recording plan. The other invents completion. Recognize contracted weekday particles only on calendar terms. Pair that change with an explicit distinction between planned and completed work. Check that an actual completion in a later sentence still qualifies. A newly admitted draft needs a fresh review.
2. **Distinguish missing detail from conflicting detail.** In `field-en05`, the existing descriptor check treats “the climbing ropes” and “the group ropes” as competing labels. The correct Thursday locker, 62, is hidden. Try requiring evidence for a competing set of ropes before rejecting a match. Pair this case with two lockers on the same day for distinct sets of ropes. Keep the latter separate even when the date matches.
3. **Compare meaning within the relevant sentence.** In `field-ko05`, the draft adds `하지 않는다` to a positive rehearsal location. The citation also contains a sentence about timing. Multi-sentence evidence turns a polarity mismatch into a caution and the reviewer voted direct. Identify the clause giving the venue before testing negation. Include negative questions, explicit denials and later corrections in both languages.
4. **Check the object of a payment.** In `field-en12` a bare \$175 has the correct currency and a receipt, but the receipt concerns a hall runner. Only an estimate covers the landing. Rust emitted an `unrelated` caution and the reviewer voted direct. Require the review to identify the purchased item and payment status in the cited text. Include a positive linked receipt and a same-vendor, wrong-item control. Avoid rejecting every short number or translated paraphrase.
5. **Compare the selected accounts independently.** In `field-ko16`, 180 briquettes appears verbatim and passes the point check. The second source reports 230. In `field-ko19`, both notices were cited but the answer falsely asserted agreement. The [Swift coverage check](../../Sources/DaymarkCore/Memory/MemoryAnswerCoverage.swift) relies on matching context around counts and parses colon-form clock times. Test Korean particles on dates and counters, reordered phrases and `오전 6시 20분` versus `오전 6시 50분`. Match the same day, route or place and unit before comparing. Require both values with separate citations for a complete dispute answer. Include different routes, days and superseded notices as controls.

After changing any rule, freeze the build before collecting a new set of English and Korean pairs. Score each pair on both returning the supported answer and withholding the adjacent missing fact. Separately count valid drafts blocked, wrong drafts blocked, unsupported claims shown, review failures and disputes presented with both sources. This distinguishes a safer refusal from recovery of a correct answer.

## Reproduction and provenance

The baseline was `cde9a898b5f8413ca09cd734ecc88a8c60825365`. Both runs used the same local DaymarkCore debug objects linked with [AnswerStudy.swift](../../scripts/memory/AnswerStudy.swift). The isolated Rust build used the locked crate dependencies offline. The earlier library reproduced every recorded decision. The candidate reused all 116 draft responses and 77 review responses from `FoundationModels.SystemLanguageModel.default`. It skipped seven reviews after local rejection. No new model calls were made. Prompt digests must match. The scorer reused 29, 24 and 15 earlier votes respectively on identical questions, passages, texts and citations. No new votes were needed.

### Offline checks from a checkout

With the standard Daymark toolchain and cached dependencies, run from the repository root.

```sh
cargo test --locked --offline --manifest-path MemoryEngine/Cargo.toml
scripts/memory/build-answer-study.sh
python3 -B scripts/memory/evidence_challenge.py --with-review --details
```

The [48 scripted cases](../../scripts/memory/evidence_challenge.py) use a deliberately overconfident reviewer. All 24 supported candidates survived both builds. Rejections on 16 missing facts rose from 12 to 16. Four new rejections cover photo distribution versus authorship and inspection versus permission in both languages. The eight coverage probes retained four partial, two disputed and two complete outcomes. This diagnostic uses familiar handcrafted examples.

### Strict replay with the original captures

The local model captures, grades and compiled binaries under `.audit` and `.build` are excluded from version control. Exact replay requires those original inputs. For a separate run, follow the [capture and blind grading protocol](../../scripts/memory/evidence_eval/README.md#reproduce-the-experiment). Model responses may vary.

Use [strict replay](../../scripts/memory/evidence_eval/README.md#recheck-changed-validators) without `--helper` and repeat once per driver with its adjacent library. The following Bash example assumes the original local file names. Set `driver` to the executable under test. A newly required response should stop this comparison.

```bash
set -e
suite=scripts/memory/evidence_eval
out=$(mktemp -d .audit/evidence-replay.XXXXXXXX)
for tag in dev holdout confirm
do
  flags=()
  packets=(evidence)
  if [[ $tag == holdout ]]
  then
    flags=(--holdout)
    packets=(evidence-holdout evidence-patch-holdout)
  elif [[ $tag == confirm ]]
  then
    flags=(--fixture "$suite/confirm.json"
      --fixture-sha256 6231b1c48c8cba12a1be583f33b8ad970a2238d613603d54f07c454b028dddab)
    packets=(evidence-confirm evidence-current-confirm)
  fi
  python3 -B "$suite/run.py" verified "${flags[@]}" --driver "$driver" \
    --replay ".audit/evidence-current-$tag-verified.jsonl" --output "$out/$tag.jsonl"
  carry=()
  for packet in "${packets[@]}"
  do
    carry+=(--carry ".audit/$packet-blind.jsonl" ".audit/$packet-grades.txt")
  done
  python3 -B "$suite/score.py" "$out/$tag.jsonl" "${flags[@]}" "${carry[@]}" \
    --detailed > "$out/$tag-scored.json"
done
```

<details>
<summary>SHA-256 digests of the binaries, fixtures and input captures</summary>

```text
0c4299a102b496864cb720cbd1aa2115f159117f45a69bd02d48e883cff1f488  driver
a9ad5fa770ca6d8d8aee412d3de9fbeb15d87e223962b7ef006a4ed480b2cc80  prior/libdaymark_memory.dylib
99b4877a8f2a2ca8ed3e0086ea3ab258fc5c03c6a34bf8f2c1ebb2a42f58786c  frozen/libdaymark_memory.dylib
c41dd524a04545d95a4e7c55d82c52c9373a603a20c3961657e44b97cdf2a50f  questions.json
10b75c1ecbacef1ec406849bd28169a3994349a884b9239c87b70531df9ca5c5  holdout.json
6231b1c48c8cba12a1be583f33b8ad970a2238d613603d54f07c454b028dddab  confirm.json
ef9bf30152e2909be05975d7d986f5ac26b1788d58d11f21aae75a68cf80c410  evidence-current-dev-verified.jsonl
8f1e8484920e5961f50e98a393a0c4322c0ad1dd4667bac23ea4446b57ca2dcb  evidence-current-holdout-verified.jsonl
572482f52c7981aa1702beb30c472123cca1c476f1e55f17f6c7b9370e70c685  evidence-current-confirm-verified.jsonl
```

</details>
