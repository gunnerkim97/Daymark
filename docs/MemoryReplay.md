# Memory replay

Open **Daymark-Memory-Replay.html** from the [local transfer](AccountHandoff.md) in a browser with JavaScript enabled. Explore 20 examples from a fictional radio station. The page replays 160 recorded searches offline. It needs no app, model, account or workspace connection.

![Garden show replay with original Korean and English queries, quoted sources and separate rankings](images/memory-replay.png)

## Start with the garden show

1. The page opens on **Garden show**. In the **Radio stories** sidebar, search for a topic in either language. Press **Return** to open the first match or **Esc** to clear the search. On a narrow screen, use the story menu. **English** and **한국어** switch the interface and explanations. The recorded questions and notes keep their original wording.
2. Choose **Qwen3** and **Question 1**. The Korean question asks whether the gardening show needs a live audience. In the original search, **Ledger 028** ranks first. Select that source and check the subject. The rule applies to the *cooking* show.
3. Compare the **Translation** column. **Ledger 027** comes first and says the gardening show does **not** require a live audience. The cooking show comes second. Switch to **Text** to see what the same two wordings retrieved with embeddings off.
4. Choose **Question 2**. Who hosts the gardening show? The translated search still puts Ledger 027 first. The note says nothing about a host. **Leave the name unknown.**

## Read the ranks

Under **Source rankings**, **Original** and **Translation** show the ranks from two separate calls. Rank 1 is the first result in its column. A dash means that source was absent from that call. A source can appear several times because the search returned several rows from it. Count repeated evidence once. Selecting a note shows its full synthetic body for inspection. The actual search might have shown only a fragment or a different part of the record.

| Rank marker | Meaning |
| --- | --- |
| Green | The result displayed the full reference quotation. |
| Amber | A reference quotation from Question 1 resurfaced on an unsupported follow-up. It leaves the new question unanswered. |
| Plain | The result appeared at that rank without a verified full reference quotation. |

Even two green passages can disagree. In **Sports commentary booth**, one note says the team uses a glass booth and another denies it.

Try **Orange harbour cable** with **Text**. The translated question finds the crew at rank 1. The original question finds the storage location at rank 3. Both sources are needed to trace the cable to the annex.

## What the totals mean

The first 20 questions need 24 distinct quotations. Of the 20 follow-ups, 18 have no answer in scope and two ask for certainty when sources conflict. The table counts how often an unsupported question still retrieved something.

| Searches in the saved run | Required quotations found | Unsupported questions with results |
| --- | ---: | ---: |
| Text, original | 4/24 | 9/18 |
| Text, translated | 22/24 | 17/18 |
| Text, both | 24/24 | 17/18 |
| Qwen3, original | 23/24 | 18/18 |
| Qwen3, translated | 22/24 | 18/18 |
| Qwen3, both | 24/24 | 18/18 |

The **Both calls** totals combine coverage across separate calls. Switching between **Text** and **Qwen3** updates the summary for all 20 stories. Each call could return six rows within 500 estimated tokens. The study measured retrieval only. A separate agent translated the questions without seeing the notes or answers.

The replay includes 34 synthetic notes. Four others were private or belonged to another project from the outset and are omitted. In the access-change examples, a previously visible note becomes private or moves to another project before the second search. The saved lesson retains the first view so you can compare what changed.

## 한국어로 살펴보기

**한국어**를 선택한 뒤 **원예 방송**에서 **질문 1**을 고르고 원문과 번역문의 검색 순위를 비교해 보세요. Qwen3가 한국어 질문에서 가장 먼저 찾은 기록은 요리 방송에 관한 내용이에요. 영어로 옮긴 질문에서는 원예 방송에 현장 관객이 필요 없다는 기록이 처음 나와요.

**질문 2**는 진행자가 누구인지 물어요. 같은 기록이 다시 나와도 진행자 이름은 알 수 없어요. 주황색으로 표시된 구절은 첫 질문에 필요한 근거예요. 기록을 선택하면 예시 원문 전체를 볼 수 있어요.

## Rebuild the page

From the checkout root, use Python 3.9 or later and choose a new output name. The builder leaves existing files untouched.

```sh
python3 -B scripts/memory/replay_data.py
python3 -B scripts/memory/build_replay.py Daymark-Memory-Replay.html
```

The [builder](../scripts/memory/build_replay.py) combines the [saved ranks](../scripts/memory/replay-ranks.json), [radio fixtures](../scripts/memory/radio.json), [translations](../scripts/memory/radio-translations.json) and [bilingual explanations](../scripts/memory/replay-guide.json). The [data check](../scripts/memory/replay_data.py) verifies the fixture versions, permitted titles, paired positions and aggregate counts. To repeat the underlying searches, follow the [translation study](MemoryTranslations.md#scope-and-replay). This page uses the **2026-07-28** MCP run and the **Retrieve** tool. A fresh run can produce different rankings.
