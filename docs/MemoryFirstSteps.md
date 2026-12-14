# Your first look at Memory

[한국어로 읽기](#처음-쓰는-memory)

**An empty workspace is ready to use.** You have nothing to migrate. Memory starts off. As you add work, [Map](WorkspaceMap.md) can follow links you save, and [Recall](Recall.md) can find passages in Library. Both work with Memory off.

## Try a decision without saving anything

In the sidebar, open **Reading & notes → Memory → Try Memory**. Or press **⇧⌘U**, find **Memory**, then choose **Try Memory**. The exercise runs offline with temporary records and a scripted worker. It leaves your workspace and permissions untouched.

1. In **Follow the links**, choose **English** or **한국어**. The installation note says “The Riverside exhibition features a cyanotype.” The care note says “Protect the cyanotype behind UV glass.” Together they tell you which glass to order. You still don’t know what it costs.
2. Switch off **Include the care note**. The artwork remains, but the glass becomes **Unknown**. The exhibition, the print and the glass form a small knowledge graph. Each arrow has its own evidence.
3. Switch the note back on. In **Review a suggestion**, choose **Confirm**. In **Next briefing**, look for the suggestion to write the installation date on the frame. Go **Back**, choose **Later** and check again. The suggestion stays out.

A citation can be accurate and still leave your question open. A [bilingual search study](MemoryAbstention.md) paired 32 unanswerable questions with similar ones the sources could answer. With embeddings off, both questions brought back identical text in 14–16 pairs per run. Check which detail the quote actually establishes.

## Why keep SQLite and Rust?

**SQLite saves your work.** It keeps the original notes, tasks and permissions on your Mac. A separate SQLite catalog tracks the supporting passages and their versions.

**Rust powers the search engine.** The [engine](MemoryEngine.md) builds an index so it can follow links and match words without rereading every note. An optional [embedding model](Embeddings.md) also lets it compare meanings. Daymark rechecks access before showing evidence. You can rebuild the index from the records you allow. Rebuilding clears search history and cached embeddings while keeping your originals.

## When you have your own material

- For a small first step, open **Memory → Choose sources**. Select only **Memory entries**, choose **Embeddings → Off**, then **Enable memory**. Use **Add memory** to record a decision and its reason. You can leave automatic briefings and tool access off under **Agents & tools**.
- On the Memory overview, choose [**Open atlas**](MemoryAtlas.md) to explore the connections. Open a search result and choose **Exclude source…** next to its citation to remove that record from Memory. The original stays in place.
- Diary entries and agent runs need individual approval. To withdraw one, open **Sources → Private choices** and choose **Revoke** beside the approved item. [Changing access](Memory.md#choose-what-is-visible) cannot recall copies already exported or sent.

---

# 처음 쓰는 Memory

**아직 입력한 내용이 없다면 옮길 기록도 없습니다.** 처음에는 Memory가 꺼져 있어요. 할 일이나 메모를 추가한 뒤에는 Memory를 켜지 않아도 [Map](WorkspaceMap.md)에서 직접 연결한 기록을 따라가거나 [Recall](Recall.md)로 Library의 문장을 찾을 수 있어요.

## 저장하지 않고 전시 준비를 연습해 보세요

사이드바에서 **Reading & notes → Memory → Try Memory**를 엽니다. **⇧⌘U**로 **Memory**를 찾아 **Try Memory**를 눌러도 됩니다. 인터넷이나 모델 없이 임시 기록과 미리 정해진 제안으로 연습합니다. 내 작업 공간과 권한 설정은 그대로예요.

1. **Follow the links**에서 **한국어**를 고릅니다. 설치 메모에는 “강변 전시에 청사진을 설치합니다.”라고 적혀 있어요. 작품 보관 메모에는 “청사진은 자외선 차단 유리로 보호하세요.”라고 쓰여 있습니다. 두 문장을 연결하면 어떤 유리를 주문해야 할지 알 수 있어요. 가격은 어느 쪽에도 나오지 않습니다.
2. **Include the care note**를 끕니다. 작품은 여전히 청사진이지만 필요한 유리는 **Unknown**으로 바뀝니다. 이렇게 전시와 작품, 작품과 유리 사이의 관계를 각각의 근거와 함께 연결한 것이 지식 그래프예요.
3. 작품 보관 메모를 다시 켜고 **Review a suggestion**에서 **Confirm**을 선택합니다. **Next briefing**에 “액자 뒷면에 설치일을 적어 두기”가 들어가는지 보세요. **Back**을 눌러 **Later**로 바꾸면 다음 브리핑에서 이 제안이 빠집니다.

출처가 정확해도 질문의 답은 없을 수 있어요. [한국어와 영어로 진행한 검색 실험](MemoryAbstention.md)에서는 자료에 답이 있는 질문과 없는 질문을 한 쌍씩 묶었습니다. 임베딩을 끄고 검색을 반복하자 매번 32쌍 중 14~16쌍에서 두 질문의 검색 결과가 똑같았어요. 인용문이 내가 물어본 내용까지 뒷받침하는지 확인해 보세요.

## SQLite와 Rust를 왜 같이 쓰나요?

**SQLite는 기록을 보관합니다.** 메모와 할 일의 원본, 접근 권한을 내 Mac에 저장합니다. 어떤 문장이 어느 버전의 기록에서 나왔는지도 별도의 SQLite 데이터베이스에 남깁니다.

**검색 엔진은 Rust로 만들었습니다.** [검색 엔진](MemoryEngine.md)이 미리 색인을 만들어 두면 매번 메모를 전부 읽지 않고도 단어를 찾고 관계를 따라갈 수 있어요. [임베딩 모델](Embeddings.md)을 선택하면 뜻이 비슷한 표현도 비교할 수 있어요. Daymark는 근거를 보여 주기 전에 접근 권한을 다시 확인합니다. 허용된 기록으로 색인을 다시 만들면 검색 이력과 임시 저장한 임베딩은 사라지고 원본은 그대로 남습니다.

## 내 기록으로 시작하려면

- **Memory → Choose sources**에서 **Memory entries**만 선택하고 **Embeddings → Off**로 설정한 뒤 **Enable memory**를 누릅니다. **Add memory**에서 결정한 내용과 이유를 함께 적어 보세요. **Agents & tools**의 자동 브리핑과 도구 접근 권한은 꺼 둬도 됩니다.
- Memory 첫 화면의 [**Open atlas**](MemoryAtlas.md)를 누르면 기록 사이의 관계를 볼 수 있어요. 검색 결과를 열고 인용문 옆의 **Exclude source…**를 누르면 해당 기록을 Memory에서 제외할 수 있어요. 원본은 남습니다.
- 일기와 에이전트 실행 기록은 건별로 승인이 필요합니다. 승인을 거두려면 **Sources → Private choices**에서 해당 항목의 **Revoke**를 누르세요. [권한을 변경](Memory.md#choose-what-is-visible)해도 이미 내보내거나 전송한 사본까지 회수할 수는 없습니다.
