#!/usr/bin/env python3
"""Create and restore-test a local account handoff from committed source and reviewed release files."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import ZIP_STORED, ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parents[1]
DIST = ROOT / "dist"


def require(value, message):
    if not value:
        raise ValueError(message)


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT).decode("utf-8").strip()


def digest(path):
    result = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            result.update(chunk)
    return result.hexdigest()


def ordinary(file):
    require(file.is_file() and not file.is_symlink(), f"Expected an ordinary file named {file.name}")
    return file


def include(source, folder, checksum=False):
    copy = folder / source.name
    shutil.copyfile(ordinary(source), copy)
    if checksum:
        side = source.with_name(source.name + ".sha256")
        recorded = ordinary(side).read_text().split()
        require(recorded == [digest(copy), copy.name], f"Check the sidecar for {source.name}")
        shutil.copyfile(side, folder / side.name)


def sources(folder, head, ideas):
    git("bundle", "create", folder / "Daymark.bundle", "refs/heads/main", "HEAD")
    for name, prefix, ref in (("source", "Daymark/", head), ("skills", "Daymark-skills/", head + ":Integrations")):
        git("archive", "--format=zip", "--prefix=" + prefix, "-o", folder / f"Daymark-{name}.zip", ref)
    require(git("rev-parse", head + ":LICENSE") == git("rev-parse", head + ":Integrations/LICENSE"),
            "The standalone skills archive must carry the project license.")
    # Only the explicitly reviewed Markdown files. The working audit log,
    # screenshots, build directories and other ignored files remain private.
    index = ordinary(ideas / "Ideas.md")
    names = set(re.findall(r"\]\((ideation-[0-9]+\.md)\)", index.read_text(encoding="utf-8")))
    notes = [index, *(ordinary(ideas / name) for name in sorted(names))]
    with ZipFile(folder / "Daymark-ideas.zip", "x", compression=ZIP_DEFLATED) as archive:
        for note in notes:
            require(b"/Users/" not in ordinary(note).read_bytes(), f"Check local paths in {note.name}")
            archive.write(note, note.name)


def readme(head, image):
    return f"""# Keep Daymark

This local copy includes the Mac software, iPhone and iPad project and development history through `{head}`. It contains example data. Your own workspace, passwords, sign-ins and optional model weights stay separate.

[Daymark on GitHub](https://github.com/gunnerkim97/Daymark) is public under the MIT License. Keep this transfer private because it also contains the development queue.

## Start here

1. Open `Delivery/Daymark-Tour.html` for an offline Mac guide in English and Korean. Use the top menu to choose a walk. Search for a screen by name and press Return.
2. On macOS 14 or newer, open `Delivery/{image}` and drag Daymark to Applications. You can use it without an account. This personal build uses ad hoc signing and has no Apple notarization. If macOS blocks it, review and build the source.
3. Press **⇧⌘/** in the app to practice. To try a question with evidence before adding records, open **Memory → Try Memory**. Sharing indexed information with agents requires separate approval.

Press **⌘K** on Mac to find a title or phrase. To search tasks by meaning, open **Memory → Choose sources**. Select **Tasks** and include **Projects** for assigned tasks. Pick a local model in **Embeddings** and enable Memory. Once indexing finishes, use **⌘K** then **⌘Y** for similar wording or **⌘G** for saved links.

For English and Korean together, use an Apple silicon Mac with the optional Daymark embedding helper. Install the **Qwen3 on this Mac** model separately. To narrow the day’s priorities, try **Tasks → Shortlist**.

On iPhone and iPad, try **Quick add**, **Planner → Find time** and **Search → Meaning**. A reminder time can travel with a task. Enable alerts separately on each device.

Start with **DAYMARK.md** in the source archive for requirements, a first project and a technical overview. **Memory → Search → Ask Memory** checks selected passages with separately approved draft and review requests. See **docs/MemoryAnswerEvaluation.md** for measured limitations and **docs/AccountHandoff.md** for build details.

## Check the transfer

From this directory, `shasum -a 256 -c SHA256SUMS` checks the fifteen other files. A match detects accidental damage. Only open programs from a trusted source.

To check the **Delivery** folder visually, unpack **Daymark-Delivery.zip** outside that folder. In Daymark Delivery choose **Open manifest…** and select **Daymark manifest.json**. Click **Check folder…** and choose **Delivery** before unpacking anything inside it. Its eleven visible files should match.

Open **Delivery/Daymark-Memory-Replay.html** to compare recorded search rankings for 20 synthetic cases in English and Korean without running a model.

Open **Delivery/Daymark-Capacity.html** to try planning a batch of six example jobs. Choose a finish time to see the minimum memory allowance. The example runs offline and never starts a job.

The optional **Daymark-Changes.zip** viewer compares two Memory exports without opening your database. **Daymark-skills.zip** holds three agent workflows. Read the instructions before installing any of them. None is installed automatically.

## Continue development locally

Run these commands from this directory to make a new checkout. Choose a different destination if a folder named Daymark already exists.

~~~sh
git clone --branch main Delivery/Daymark.bundle Daymark
cd Daymark
git fsck --full --no-dangling
unzip -n ../Delivery/Daymark-ideas.zip -d .audit
git status -sb
~~~

For iPhone and iPad, open **Mobile/Daymark.xcodeproj** from the full checkout. **Mobile/README.md** covers signing and testing. **docs/DeviceSync.md** explains how to pair devices on your local network. Keep group invitations private. See **DAYMARK.md** and **docs/VisualTour.md** for the illustrated introduction.

Start with **README.md**, **docs/Development.md** and **AGENTS.md**. See **docs/AgentStart.md** for the first coding session with a new account. The queue is in **.audit/Ideas.md**. A clone restored from this bundle uses a local file as its origin. Check `git remote -v` before pushing changes. To read the source without Git, unzip **Delivery/Daymark-source.zip** into a separate folder.

## 한국어 안내

**Delivery/Daymark-Tour.html**을 열고 오른쪽 위에서 **한국어**를 선택하세요. 앱 화면은 영어로 표시되고 각 화면의 설명과 연습 순서는 한국어로 읽을 수 있어요.

**Delivery/{image}**를 열어 Daymark를 응용 프로그램 폴더에 복사하세요. 계정 없이 시작할 수 있어요. 처음에는 빈 작업 공간이 열립니다. **Memory → Try Memory**에서 개인 기록과 분리된 예제로 지식 그래프를 살펴보세요. 이 빌드는 로컬용이며 Apple 공증을 받지 않았습니다.

**Delivery/Daymark-Memory-Replay.html**에서는 모델을 실행하지 않고도 가상 사례 20개로 실제 측정한 한국어와 영어 검색 순위를 비교할 수 있어요.

**Delivery/Daymark-Capacity.html**에서는 여섯 가지 예시 작업으로 병렬 작업 계획을 비교할 수 있어요. 원하는 완료 시간을 입력하면 필요한 최소 메모리 용량이 표시됩니다. 실제 작업은 실행하지 않아요.

Mac에서 **⌘K**를 누르면 제목이나 문구를 검색할 수 있어요. 할 일을 뜻으로 찾으려면 **Memory → Choose sources**에서 **Tasks**를 선택하세요. 프로젝트에 속한 할 일도 찾으려면 **Projects**를 함께 선택하세요. **Embeddings**에서 기기에 설치한 모델을 고르고 Memory를 켜세요. 색인이 끝나면 **⌘K**로 검색창을 열고 **⌘Y**로 뜻이 비슷한 기록을, **⌘G**로 연결된 기록을 찾으세요.

영어와 한국어를 함께 검색하려면 Apple silicon Mac에서 임베딩 도구가 포함된 Daymark를 쓰고 **Qwen3 on this Mac** 모델을 따로 설치하세요. **Tasks → Shortlist**에서는 할 일을 두 개씩 비교해 우선순위를 정할 수 있어요.

iPhone과 iPad에서는 **Quick add**, **Planner → Find time**, **Search → Meaning**을 사용해 보세요. 알림 시각은 작업과 함께 동기화되고, 알림을 받을 기기는 따로 정할 수 있어요.

소스 압축 파일의 **docs/StartHere.ko.md**에서 검색과 일정 관리 방법을 한국어로 살펴보세요. **DAYMARK.md**에 권장 사양과 첫 프로젝트 예제가 있습니다. **Memory → Search → Ask Memory**에서는 선택한 자료로 답변을 작성한 뒤 근거를 검토할 수 있어요. 초안 작성과 검토는 별도로 승인합니다. 한국어와 영어 평가 결과는 **docs/MemoryAnswerEvaluation.md**에 있습니다.

iPhone 및 iPad용 앱은 Mac에서 빌드하세요. 전체 소스 폴더의 **Mobile/Daymark.xcodeproj**를 Xcode로 여세요. **Mobile/README.md**에 서명과 설치 방법이 있습니다. 같은 로컬 네트워크에서 기기를 연결하는 방법은 **docs/DeviceSync.md**를 참고하세요. 초대 코드는 다른 사람과 공유하지 마세요.

새 계정에서 개발을 이어 갈 때는 폴더 전체를 보관하세요. **Daymark.bundle**에는 Git 기록이, **Daymark-ideas.zip**에는 다음 개발 후보가 들어 있습니다. 개인 작업 공간과 모델 파일은 포함되지 않습니다.
"""


def build(staging, ideas):
    require(git("branch", "--show-current") == "main", "Check out main before capturing its history.")
    require(not git("status", "--porcelain"), "Commit or set aside outstanding work before a handoff.")
    head = git("rev-parse", "HEAD")
    version = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())["CFBundleShortVersionString"]
    require(re.fullmatch(r"\d+(?:\.\d+)*", version), "Unexpected release version.")
    image = "Daymark-" + version + ".dmg"
    parent = staging / "Daymark-Transfer"
    files = parent / "Delivery"
    files.mkdir(parents=True)
    include(DIST / image, files, checksum=True)
    include(DIST / "Daymark-Changes.zip", files, checksum=True)
    include(DIST / "Daymark-Tour.html", files)
    subprocess.run([sys.executable, "-B", ROOT / "scripts/memory/build_replay.py",
                    files / "Daymark-Memory-Replay.html"], check=True)
    # A fresh six-job example only. A previous local report may hold private task names.
    subprocess.run([sys.executable, "-B", ROOT / "Integrations/daymark-worker-review/scripts/capacity.py",
                    "--example", "--slots", "3", "--memory-mib", "12288",
                    "--html", files / "Daymark-Capacity.html"], stdout=subprocess.DEVNULL, check=True)
    include(DIST / "Daymark-Delivery.zip", parent, checksum=True)
    sources(files, head, ideas)
    (parent / "Start Here.md").write_text(readme(head, image), encoding="utf-8")
    entries = [dict(path=f.name, size=f.stat().st_size, sha256=digest(f)) for f in sorted(files.iterdir())]
    (parent / "Daymark manifest.json").write_text(json.dumps({"version": 1, "files": entries}, indent=2) + "\n")
    items = sorted(path for path in parent.rglob("*") if path.is_file())
    (parent / "SHA256SUMS").write_text("".join(f"{digest(path)}  {path.relative_to(parent)}\n" for path in items))
    output = staging / "Daymark-Transfer.zip"
    with ZipFile(output, "x") as archive:
        for path in sorted(parent.rglob("*")):
            if path.is_file():
                encoding = ZIP_STORED if path.suffix in (".bundle", ".zip", ".dmg") else ZIP_DEFLATED
                archive.write(path, path.relative_to(staging), compress_type=encoding)
    side = output.with_name(output.name + ".sha256")
    side.write_text(f"{digest(output)}  {output.name}\n")
    subprocess.run([sys.executable, "-B", ROOT / "scripts/verify-transfer.py", output, "--commit", head], check=True)
    require(head == git("rev-parse", "HEAD") and not git("status", "--porcelain"), "Checkout changed while packing.")
    for name in ("Daymark.bundle", "Daymark-source.zip", "Daymark-skills.zip", "Daymark-ideas.zip"):
        os.replace(files / name, DIST / name)
    os.replace(output, DIST / output.name)
    os.replace(side, DIST / side.name)
    print(f"Restored and verified {output.name} at {head}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ideas", type=Path, required=True,
                        help="Folder containing reviewed Ideas.md and ideation-NN.md. Local project owners use .audit.")
    args = parser.parse_args()
    os.umask(0o077)
    DIST.mkdir(exist_ok=True)
    with TemporaryDirectory(dir=DIST, prefix=".transfer-") as folder:
        build(Path(folder), args.ideas.resolve())


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        raise SystemExit(f"Local handoff stopped. {error}")
