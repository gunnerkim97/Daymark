# Listening room checks

Use a temporary workspace, generated audio and an invisible preview window. The fixture writes its own two-minute tone. No microphone, model, remote file or real user media is needed. Keep all playback muted.

```sh
work="$(mktemp -d)"
export DAYMARK_DATABASE="$work/listening.sqlite"
make check
DAYMARK_LISTENING_CHECKS=1 DAYMARK_PAGES=dashboard scripts/preview.sh listening-checks 1220 1000
DAYMARK_PAGES=listeningClip,listeningWidget,listeningShare scripts/preview.sh listening-desktop 1220 832
DAYMARK_PAGES=listeningClip,listeningWidget DAYMARK_DARK=1 DAYMARK_LAYOUT=horizontal scripts/preview.sh listening-dark 1110 770
DAYMARK_PAGES=listeningClip,listening DAYMARK_LONG=1 DAYMARK_LAYOUT=sidebar scripts/preview.sh listening-narrow 735 565
DAYMARK_PAGES=listeningClip,listening DAYMARK_LONG=1 scripts/preview.sh listening-minimum 610 555
DAYMARK_PAGES=listening,listeningWidget DAYMARK_EMPTY=1 scripts/preview.sh listening-empty 620 620
```

## What to look for

- The selected interval runs from 00:27 to 00:36 in the fixture. The transcript, waveform and quote agree. The open count excludes the earlier reviewed marker. The sidebar keeps Dashboard visible. The compact layout shows one pane at a time and puts speed in the toolbar. Long Korean captions wrap inside the scroll view.
- The widget count opens the Open filter. Its second row jumps to 01:05. The hidden interaction checks exercise both narrow and wide cards, then use mouse events and focused keys to select a range, add a marker, undo and reopen a link. Following the same link after a five-second jump exposed a stale playhead. Each repeat now resets playback without duplicating Back history.
- Dragging a range from right to left and setting endpoints with I and O both produce ordered intervals. During muted looping a decoder sometimes reports a few milliseconds before the requested start. The playhead now keeps that preroll out of earlier captions. The transport checks two passes and natural completion. Altering the generated file blocks the next play.
- Return alone keeps the transcript private. A click on **Share with tools** enables the displayed excerpt. **Stop sharing** revokes it. The CLI and both MCP revisions check private, approved and revoked access, including on write-enabled connections. Overlapping speech extending outside the selected interval stays private.
- Core fixtures cover silent audio, peaks in the second stereo channel, missing files, matching and changed copies, malformed captions, old edits, task undo, quote provenance, portable JSON and selective recovery. The tests use recording-relative times and also run in Seoul and Los Angeles time zones.

The checks use native offscreen controls and generated WAV audio. Codec support for individual compressed files depends on macOS. Looping is for listening and has small timing variations.
