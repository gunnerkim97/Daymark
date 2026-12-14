# Daymark visual review 7

I worked as a Mac editor moving between a storyboard, an interview, a revision and a worker decision on a laptop. I built tree `1a2a700af14ac770d66a9d58d1b0109cc0e0442b` in the isolated `.build/audit7` directory. The evidence below is relative to its `.audit` folder. All data is synthetic. Rendering used invisible native windows. I used no accounts, microphone, live playback, external resources or personal records.

## Follow-up

Dashboard now starts with eight widgets, supports themed layouts and preserves visibility in older snapshots. The module selector clears its highlight on empty results and has more room for group names. Sharing previews show selected time, full time, coverage and separate right-aligned columns. Sidebar controls line up with counts. The shortcut for protecting a selection is ⌃⌘M. Repeated links have distinct visits while preserving Back history. Active-row visibility during a live resize and assistive navigation merit a separate check.

Reproduce the persistent checks with `scripts/check-ui.sh`. The temporary probes and fixture screenshots remain in the local build folder. Use `DAYMARK_PAGES=tableShare,listeningShare,dashboard scripts/preview.sh shares 1220 980` to render the updated sheets.
