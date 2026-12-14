# Tour the Mac app without installing it

Open **Daymark-Tour.html** from the [local handoff](AccountHandoff.md) in a browser with JavaScript enabled. It works as a single offline file with no sign-in or local server. English and Korean descriptions sit beside native screenshots of a disposable project. Actions shown inside a screenshot are available in the app.

- Choose a walk to plan a morning, write a diary entry, handle a delay, follow an agent, trace a decision, check a publication or prepare an event.
- Use **/** to search for a screen in either language. An exact title comes first. Try `Map`, `Tasks`, `지식 그래프` or `할 일`. Press **Return** to open the top match or **Escape** to clear the search.
- Switch between the light sidebar and dark horizontal navigation. Click a screenshot to enlarge it. Use the left and right arrows for adjacent screens. The current screen and appearance are encoded in the local address after the hash.
- In Daymark, press **⇧⌘/** for [interactive practice](Guide.md). Choose **⇧⌘U** to locate a module.

## 한국어 사용법

**Daymark-Tour.html**을 브라우저에서 열고 오른쪽 위의 **한국어**를 누르세요. 설명은 한국어로 바뀌고 실제 앱 화면은 영어로 남아 있어요. 예시 프로젝트를 사용하므로 개인 작업 내용은 보이지 않습니다.

상단의 추천 순서에서 **오늘의 일기 쓰기**를 고르세요. 하루를 돌아보고 습관과 일기를 확인한 뒤 지식 그래프를 살펴볼 수 있습니다. **/** 키를 누르면 한글이나 영어로 화면을 찾을 수 있어요. 화면을 클릭하면 확대되고 방향키로 다음 화면이나 이전 화면을 볼 수 있습니다.

## Regenerate the file

Run on a Mac in a logged-in session. Use the debug build with its matching Rust library. The [capture script](../scripts/tour-capture.sh) prints the preview folder on its first line and the exact build command on its last line.

```sh
make build
scripts/tour-capture.sh
python3 -B scripts/tour/build.py "$PREVIEW_FOLDER"
out="$(mktemp -d)"
swiftc -swift-version 5 -parse-as-library scripts/tour/Verify.swift -o "$out/verify"
"$out/verify" "$PWD/dist/Daymark-Tour.html" "$out"
```

Set `PREVIEW_FOLDER` to that first line, or run the printed command instead of the third line. Only pass screenshots from the disposable preview harness. The builder converts display profiles to standard sRGB. The invisible WebKit test checks desktop and 390-point layouts, all seven walks, title lookup, language, enlargement and both appearances. It stores test snapshots under the chosen output folder.

When adding a module, add its key to one group in [build.py](../scripts/tour/build.py) and one capture batch. Supply the Korean name, summary, both practice tips and a related screen in [guide.json](../scripts/tour/guide.json). The builder checks screen coverage against the native registry.
