# Listening room

Open **Listening** and choose **Add recording** or press **⌘O**. Pick local WAV, AIFF, M4A, MP3, CAF or FLAC audio supported by macOS, up to 256 MB and six hours long. Review the title, which starts with the filename. You can attach a UTF-8 WebVTT file now or later under **Recording → Add captions**. The app never records or transcribes audio.

![A caption, a quote and an interval selected on the same recording](images/listening.png)

## Revisit a passage

Use **Recording → Playback shortcuts** to see the controls while you listen.

- Click the waveform to seek. Drag in either direction to select a range, or press **⌘R** to enter exact times. Use `03:42.500` for three minutes and 42½ seconds. Enter hours for longer recordings. Leave End blank to jump to one point.
- Press **⌘⌥P** to play or pause. **⌘⌥←** and **⌘⌥→** move five seconds. Speed ranges from 0.75× to 2×. **⌘L** toggles looping for a selection at least 0.2 seconds long. Looping is intended for listening, with small timing variations at playback boundaries.
- Click the waveform to give it keyboard focus. Use **Space** to play, **←** or **→** to step by a second and **Shift** with an arrow to step by a tenth of a second. **I** marks a start, **O** selects through the current time and **L** toggles looping. **Escape** clears the range. These keys leave typing in other controls alone.
- **⌘B** or **M** on the focused waveform saves a point marker without stopping playback. Use **Clip** or **⌘E** to title a range or add a note. Click a flag above the waveform to revisit it. Close flags share a menu.
- Search the transcript and click a caption to play from that time. **Follow** keeps the current caption visible. Choose its quotation mark to save the displayed words and their exact interval. Replacing captions preserves existing quotes.

Caption times must be in order, within the audio and use three decimal places. Overlaps are allowed. Captions display as plain text, including voice names. Presentation settings and embedded styling are ignored. Import up to 20,000 cues and 2 MB per file, with a 16 KB limit per cue. A failed replacement leaves the existing transcript intact.

## Act on what you heard

Open a clip to link or create a task. A task carries a link back to the interval. Reviewing a clip leaves that task’s completion unchanged. Each recording holds up to 500 clips.

For a saved quote choose **Save source** to copy just the title of the recording, time and quote into Library. Select a Research question to attach the source there too. Short passages get a highlight. Open the source in Library or Research to return to the clip. These copies become ordinary notes, available to note tools, exports and searches. A changed source shows a notice beside the link back to the original quote.

Choose **Prepare agent request** in a quote’s menu to review a draft containing its time and caption. The draft excludes the recording title, file, other captions, notes and tasks. Opening the composer makes no request. Check the final text, provider and cost before sending.

## Return from the dashboard

![The Listening room widget shows a waveform and three clips ready to review](images/listening-widget.png)

The **Listening room** widget shows the most recently edited recording with open clips. Its count opens that recording’s **Open** filter. The waveform opens the next clip and each row opens its exact time. **⌘K** finds recording and clip titles. **Copy clip link** produces a link in the form `daymark://clip/RECORDING_UUID/CLIP_UUID`. Links never play audio. Disabling Listening hides its routes, backlinks, search results and widget. Hiding the widget alone keeps the page available.

## CLI and MCP

Use integer milliseconds from the beginning of the recording. Starts are inclusive and ends exclusive. The first two reads omit clip titles, notes and saved quotations.

**Captions are private by default.** In Listening choose **Recording → Caption access for tools**. Set a range up to two minutes. Review the complete captions inside it, up to 100 captions and 64 KB. Choose **Share with tools** to allow every client with the caption tool to read that excerpt. This replaces any previous excerpt for that recording. The **Shared** button lets you change it or **Stop sharing**. Replacing captions clears the grant. Revoking access does not erase copies another client already read.

![The desktop preview lists the exact captions before sharing](images/listening-sharing.png)

Copy the current `sharedExcerpt.grant` value from `listen clips` and use it with `--includeText true`. A stale grant fails after any change to sharing.

```sh
daymarkctl listen list
daymarkctl listen clips --id "$AUDIO" --state open
daymarkctl listen cues --id "$AUDIO" --grant "$GRANT" --includeText true
daymarkctl listen mark --id "$AUDIO" --ifVersion "$VERSION" \
  --start 65000 --end 73000 --title "Check the timetable"
```

Read `id` and `version` from the list. Reads support `--offset` and `--limit`. Mark accepts an optional `--task` UUID and `--notes`. Omitting `--end` saves a point.

The full MCP catalog exposes list, clips and cues as read tools. Read-only clients can request a shared excerpt. Exclude `daymark_listen_cues` to deny this capability. Saved Library sources can still be accessed by note tools. Mark requires write access and the current version. The focused presets omit Listening. Desktop switches leave tool permissions unchanged. Listening tools cannot play audio, read file paths or modify media.

## Local files, backup and removal

Audio stays in the original file. Play verifies the full SHA-256 fingerprint and uses the verified bytes. If the original goes missing or changes, clips and captions remain readable. Choose **Recording → Relink audio** to match an identical local copy. Add edited audio as a separate recording.

**Workspace JSON** leaves Listening unchecked initially. Including it copies recording titles, durations, clips, saved quotes, link IDs and a file match code bound to the recording ID. Someone with a candidate file can check for a match. Select Tasks and Notes too to preserve destinations. Selective **Recover** uses the same scope. Keep original audio and WebVTT files separately. After transfer relink audio and add captions again.

A full unencrypted SQLite backup also includes file paths, raw file fingerprints, waveform peaks, full captions and any active caption grants. Selective recovery leaves those local records out. Audio bytes stay outside both formats. Removing captions leaves saved quotes in place. Deleting a recording removes its local reference, waveform, captions and clips from the workspace. Original files, tasks, saved sources and prior backups remain. Keep backups private.
