# Daymark 처음 쓰기

**[Mac용 Daymark 1.0.0 다운로드](https://github.com/gunnerkim97/Daymark/releases/download/v1.0.0/Daymark-1.0.0.dmg)** · [릴리스 노트와 SHA-256 확인 방법](https://github.com/gunnerkim97/Daymark/releases/tag/v1.0.0)

다운로드한 DMG 파일을 열고 **Daymark**를 **응용 프로그램** 폴더로 드래그하세요. 이 버전은 Apple의 공증을 받지 않아 macOS에서 실행을 차단할 수 있습니다. 경고가 나오면 [Apple의 안내](https://support.apple.com/ko-kr/102445)를 확인하고 출처를 신뢰할 수 있을 때만 여세요.

Daymark는 [MIT 라이선스](../LICENSE)로 공개된 오픈 소스 프로젝트입니다. [GitHub에서 소스 코드 보기](https://github.com/gunnerkim97/Daymark)

처음 열면 작업 공간이 비어 있습니다. 할 일과 메모는 각 기기에 저장됩니다. 계정이나 인터넷 연결 없이도 오늘 할 일을 정하고 기록을 남길 수 있어요. 화면의 메뉴와 버튼은 영어로 표시됩니다.

| 기기 | 시작하기 전에 |
| --- | --- |
| Mac | **macOS 14 이상**이 필요합니다. [설치와 권장 사양](../DAYMARK.md#requirements-and-recommended-setup)을 확인하세요. |
| iPhone과 iPad | **iOS 17 또는 iPadOS 17 이상**이 필요합니다. [모바일 앱](../Mobile/README.md#build-the-app)을 직접 설치하려면 Mac에서 Xcode 16 이상으로 빌드하고 기기용 앱에 서명하세요. |

저장하기 전에 연습하려면 Mac에서 **⇧⌘U**를 누르고 `Memory`를 찾아 **Try Memory → 한국어**를 선택하세요. 예제는 내 기록과 권한 설정을 그대로 둡니다. 아래에서 직접 추가하는 할 일과 메모는 저장됩니다.

## 한 줄로 입력하고 먼저 할 일 고르기

Mac에서는 **⌘N**을 누르세요. iPhone과 iPad에서는 **Today**나 **Tasks**에서 번개 모양의 **Quick add**를 누르세요.

> 교정본 검토 내일 오후 3시 45m #인쇄

미리보기에서 시작 시각이 **내일 15:00**, 예상 소요 시간이 **45분**인지 확인하고 **Add task**를 누르세요. `오후 3시 45분`이라고 쓰면 시작 시각이 15:45가 됩니다. 모바일에서 한글을 쓰려다 `dkssud`가 입력됐다면 **Wrong keyboard? → Use 안녕**을 눌러 고칠 수 있어요.

**Tasks → Shortlist**에서는 선행 작업이 남아 있지 않은 할 일 2~16개를 비교할 수 있습니다. 세 개 중 두 개를 고르려면 세 항목만 체크하세요. Mac에서는 **Places**, 모바일에서는 **Places on shortlist**를 2로 설정하고 **Compare**를 누릅니다. 두 카드 중 먼저 끝낼 일을 고르세요. 결정하기 어려우면 **Skip**으로 넘겨도 됩니다.

결과가 확정되면 Mac에서는 **Select 2 tasks**로 두 항목을 선택하고, 모바일에서는 각 항목을 눌러 내용을 확인하세요. 비교만으로 일정이나 우선순위가 바뀌지는 않습니다. [두 카드와 가능한 순위 범위 보기](images/task-shortlist.svg)

## 연결을 볼 때와 내용을 찾을 때

| 궁금한 점 | Mac에서 여는 곳 |
| --- | --- |
| 이 일에 연결한 메모가 뭐였지? | [Map → Find item](WorkspaceMap.md)에서 제목을 찾고 연결된 카드를 따라가세요. 직접 저장한 연결은 Memory가 꺼져 있어도 볼 수 있습니다. |
| 메모에 쓴 단어가 기억나지 않는데? | **⌘K**로 검색을 열고 **⌘Y**로 **Meaning**을 켜세요. 이 Mac의 모델이 색인된 글에서 뜻이 비슷한 구절을 찾습니다. |
| 이 자료로 어디까지 답할 수 있을까? | [Memory → Search → Ask Memory](MemoryAnswers.md)에서 근거로 쓸 구절을 고릅니다. 연결한 모델에 초안과 검토를 각각 요청할 수 있어요. 보낼 내용과 대상을 매번 확인하세요. 두 요청은 따로 승인이 필요하며 각각 비용이 들 수 있습니다. |

**⌘K**에서 단어나 태그를 찾을 때는 Memory가 필요 없습니다. 검색창에서 **⌘G**로 **Connections**를 선택해 관련 기록을 보려면 해당 출처를 Memory에 허용하고 색인을 마쳐야 합니다. [연결된 검색 결과 보기](images/quick-find.svg)

할 일을 뜻으로 검색할 때는 **Memory → Choose sources**에서 **Tasks**를 선택하세요. 프로젝트에 속한 할 일도 찾으려면 **Projects**를 함께 선택하세요. 이미 Memory를 켰다면 **Memory settings → Sources**에서 변경할 수 있어요. 아래 예시처럼 **Embeddings**에서 모델을 고르고 저장한 뒤 색인이 끝날 때까지 기다리세요.

## 영어로 검색해 한국어 원문 확인하기

1. Mac의 **Library → New note**에서 제목을 `Station arrival`로 정하고 아래 문장을 본문에 넣은 뒤 **⌘S**로 저장하세요.

   > 기차역에 도착한 승객은 승강장 옆 보관함에 여행 가방을 맡겼다.

2. 처음 설정한다면 **Memory → Choose sources**를 여세요. **Sources**에서 **Library notes**를 선택하세요. 같은 범주의 다른 메모도 검색 대상에 포함됩니다.
3. **Embeddings**에서 [Qwen3 on this Mac](Embeddings.md#use-qwen3-on-this-mac)을 선택하세요. 이 예제에는 Apple silicon Mac과 Qwen3 실행 도구가 포함된 Daymark가 필요합니다. **Download**로 모델을 설치할 때는 1.3GB 이상 여유 공간을 확보하세요. **Enable memory**를 누르고 색인이 끝날 때까지 기다리세요.
4. **⌘K**를 누른 다음 **⌘Y**를 누르고 `Where can I leave luggage at the train station?`을 입력하세요. **Similar** 표시가 있는 결과에서 *Station arrival*을 찾아 **Return**으로 원문을 여세요.

![영어로 짐 맡길 곳을 검색해 한국어 메모의 해당 구절을 찾고 원문을 여는 순서](images/meaning-search.svg)

원문에서 확인할 수 있는 건 **승객이 승강장 옆 보관함에 가방을 맡겼다**는 사실입니다. 역 이름이나 보관료, 지금도 쓸 수 있는지는 적혀 있지 않아요. **Ask Memory**가 답을 제시해도 필요한 정보가 원문에 실제로 있는지 확인하세요.

Qwen3가 없어도 **⌘K**에서 `승강장`을 검색해 같은 메모를 찾을 수 있습니다. iPhone과 iPad의 [Meaning](../Mobile/README.md#search-by-meaning)은 기기에 설치된 Apple 모델로 최근 기록을 최대 40개까지 살펴봅니다. 한국어와 영어는 따로 검색합니다.

## 기기끼리 동기화하기

Mac에서는 **Settings → This Mac → Sync devices…**, iPhone에서는 **More → Sync devices**, iPad에서는 사이드바 아래의 **Sync devices**를 여세요.

한 기기에서 **Create a private group → Copy invitation**을 누르세요. 초대 정보를 비공개로 전달하고 다른 기기에 붙여 넣으세요. 공유할 항목을 확인한 뒤 **Join and start syncing**을 누릅니다. [기기별 연결 방법](DeviceSync.md#pair-your-devices)

**초대 정보를 가진 사람은 공유 기록을 읽고 수정하거나 삭제할 수 있습니다.** 두 기기에서 모두 공유를 켠 항목은 기존 기록부터 이후 삭제 내역까지 동기화됩니다. `#비공개` 태그를 붙여도 공유됩니다.

같은 로컬 네트워크에서 Daymark를 열어 두세요. iPhone과 iPad에서는 앱이 백그라운드로 넘어가면 동기화가 멈추고, 다시 열면 밀린 변경 사항을 주고받습니다.

## 한국어로 더 알아보기

- [전시 도록의 인쇄 부수를 대조하고 다음 날 일정 잡기](FirstProject.md#한국어로-따라-하기)
- [두 메모의 연결을 따라가며 Memory 익히기](MemoryFirstSteps.md#처음-쓰는-memory)
- [같은 질문을 한국어와 영어로 검색한 결과 비교하기](MemoryReplay.md#한국어로-살펴보기)
- [앱을 설치하지 않고 화면 둘러보기](OfflineGuide.md#한국어-사용법)
