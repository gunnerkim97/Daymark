# Diary verification

The fixtures are local examples. No personal workspace, live calendar, model account or user clipboard was involved.

## Writing and recovery

The core tests run under Asia/Seoul and America/New_York. They cover leap day and daylight-saving dates, stable daily identity, competing drafts, a second change during comparison, deletion, exact UTF-8 round trips, source changes, distinct task and Focus dates, earlier project work, and opt-in archive transfer. A competing draft can survive a current entry change. Saving checks both revisions.

The invisible Mac tests open the first, third and last day on 234, 300, 530 and 950 pt widgets. They activate the search and suggestion buttons separately. The editor receives Korean text and a joined emoji through its native text view. A second database connection confirms that typing checkpoints only a draft. The checks edit the title, save with ⌘S, reopen a matching entry with Return, exercise the example and disable Tasks and Diary. They edit a local suggestion in place and confirm it stays in the draft until a separate save. Bulk archive selection excludes Diary. Choosing Diary individually includes the saved entries.

## Agent boundary

A one-request HTTP server bound to 127.0.0.1 computes the SHA-256 of the received user message. The test compares that value with the hash of the exact preview and checks the recorded token counts. A separate transport injects a private streamed line, reply, provider model string and failure that echoes the prompt. The persisted run is checked for their absence. Changed sources, a changed destination, cancellation and attempts to replay a ticket are rejected.

These tests establish what Daymark sent to an isolated fixture and what entered its run history. An external provider has separate retention rules. No live API key, OAuth account, coding CLI session, actual model quality or provider billing was tested.

## Native previews

Reproduce from the package root with a debug build.

~~~sh
swift build -j 3
SKIP_BUILD=1 DAYMARK_PAGES=diary,diaryModel,diaryRequest,diaryReply,diaryEdit,diaryFind,diaryMini scripts/preview.sh diary 1220 832
SKIP_BUILD=1 DAYMARK_LONG=1 DAYMARK_LAYOUT=sidebar DAYMARK_PAGES=diary scripts/preview.sh diary-narrow 735 655
SKIP_BUILD=1 DAYMARK_LONG=1 DAYMARK_LAYOUT=horizontal DAYMARK_DARK=1 DAYMARK_PAGES=diary,diaryModel,diaryRequest scripts/preview.sh diary-dark 1110 770
SKIP_BUILD=1 DAYMARK_LAYOUT=horizontal DAYMARK_PAGES=diary scripts/preview.sh diary-small 610 555
SKIP_BUILD=1 DAYMARK_EMPTY=1 DAYMARK_PAGES=diary,diaryChoose scripts/preview.sh diary-empty 1220 832
SKIP_BUILD=1 DAYMARK_DIARY_CHECKS=1 DAYMARK_PAGES=dashboard scripts/preview.sh diary-interactions 1220 1000
~~~

The first pass put clocks after variable-width metadata and clipped a long Korean title. A fixed column now aligns evidence dates and clocks across the lists. The title wraps and truncates at whole characters when idle. The full title remains editable. A separate material tab in Preview exposes selected excerpts alongside the full request. Long model identifiers and addresses have a details view.
