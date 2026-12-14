# Routines

Open the [Reading list](ReadingQueue.md) to search the articles and repositories that your routines have collected, save sources or review several at once.

By default, Daymark checks for work once a minute while running, even with the main window closed. Quitting the app or sleeping the Mac suspends checks. On return, each overdue schedule gets one run with current data. Background checks for non-model work are optional.

## Set up a routine

Choose **Routines → New routine**. Pick an action and a schedule, then check the next run in the selected time zone. Turn **Run automatically** off to save a manual routine. In the list, the play button runs once. The switch pauses or resumes future runs. A paused routine stays paused after a manual run. The menu offers editing, history and deletion.

| Action | Inputs and result |
| --- | --- |
| Morning plan | Reads today’s open tasks and other outstanding deadlines. Saves a local Library note with planned minutes and times. |
| Daily wrap-up | Records tasks completed today, work still open today and tomorrow’s scheduled tasks in a Library note. Each section includes up to 100 titles. |
| RSS or Atom | Combines public HTTPS feeds in a note with new headlines, excerpts and links. |
| GitHub stars | Collects recent public stars from one or more profiles, optionally filtered by language or topic. |
| Agent prompt | Uses an explicitly selected connection, prompt and optional task. The Agents page holds the result, usage and cancellation controls. |

The desktop agent template starts paused. Enable it deliberately. Every invocation can consume API credits or a subscription allowance. Runs pin the saved connection’s ID, provider, address and model. If those change, review and save the routine before sending another request. When Agents is disabled, the app records a failed run without sending a prompt. Hiding Library leaves local digest creation active. Enable Library again to view the results.

## Make a reading list

Suppose you want to see which writing tools two people bookmarked. Choose **GitHub stars**. Give the routine a name and add each public username without the @ sign. For a news or research digest, choose **RSS or Atom** and enter public HTTPS feed addresses. Each routine follows up to five sources of one type.

1. Use **Filters** to keep phrases such as `Markdown` and `번역`. Press Return or type a comma after each phrase. **Any phrase** accepts either. **All phrases** requires both in the same item. Remove a token with its ×. The last phrase counts even if you press ⌘S before Return.
2. **Exclude** wins over a matching phrase. For example, exclude `sponsored`. Matching is literal and ignores case, accents and character width. A short term can match part of a longer word. Feeds use the headline and excerpt. Repositories use the full name, description and topics. A **Language** filter matches any listed main programming language exactly, ignoring case. Repositories with no listed language drop out when this filter is active.
3. Set the number to keep per check from 1 to 100. The first check with eligible items takes up to 20 across the whole list. An additional source contributes up to 20 on its own first check. Daymark alternates among the sources in the order you entered them. Eligible items beyond the limit are skipped and marked as seen.
4. Review **Preview → Check sources**. This contacts the listed public feeds or GitHub. After a sample arrives, change the filters and return to Preview. **Keep** and **Skip** update from that sample on this Mac. **Skip** explains exclusions, duplicates, seen items and the size limit. **Refresh** contacts the sources again. Changing the source list clears the sample. Preview never creates a note, advances the schedule or marks items as seen.
5. Check the time zone and next run in **Schedule**. Turn off **Run automatically** if you prefer to check manually. Save with ⌘S. A run reads the sources again, so new items and changes to the feed can alter the result.

Open **History → Source details** for counts and individual errors. Each source’s count excludes repeated identifiers within the same response. A **Partial** result means one or more sources failed while others succeeded. Daymark keeps the successful results and retains earlier identifiers for the missing feeds. **Needs attention** includes partial and failed runs. Empty checks record an outcome without creating a note.

### What counts as new

Each check reads up to 100 entries per source in the source’s order. GitHub sorts by the time a repository was starred. A private profile can appear empty. A fast-moving feed can push entries out of view between checks. Consider a shorter interval within the publisher’s usage limits.

Daymark remembers up to 1,500 eligible entry identifiers per source and 1,500 destination hashes across the routine. Two feeds can reuse an ID for unrelated stories. Shared article links still collapse into one entry, ignoring common campaign fields such as `utm_source` and ordinary page fragments. A site’s home page alone does not identify a story. A shared repository uses its GitHub ID, even after a rename. Reordering sources keeps their history. Removing every original source begins a fresh list. Widening a filter can recover still-visible items that never passed the earlier rules. Separate routines track their own reading histories.

### Data and network use

Addresses and usernames are saved locally. A request sends the selected username to GitHub or contacts a public feed and its HTTPS redirects. Each source receives only its own request. Phrase and language matching stays local. Use addresses without secrets, since source URLs and links can appear in notes or exports. Responses are limited to 3 MB each. XML must omit DTD and entity declarations. Daymark uses an ephemeral session without saved credentials, cookies or a GitHub token.

A full workspace backup includes schedules, filters, identifier history and run reports. Portable workspace JSON preserves generated Library notes, including their article cards. A Markdown export preserves the reading list as text. Deleting a routine clears its schedule and history and leaves saved notes in place.

## Schedules and recovery

Daily and weekday schedules use the selected wall-clock time. Weekdays are Monday through Friday. Pick another time zone in the editor to keep a routine tied to that location when traveling. The schedule list shows next starts in the Mac’s local zone. Intervals accept 1 to 43,200 minutes. A late check keeps the original interval cadence.

Cron uses five fields in order, from minute through weekday. Lists, inclusive ranges, steps, three-letter month and weekday names, and Sunday as 0 or 7 are supported. For example, `0 9 * * MON-FRI` fires at 09:00 on weekdays. A clock change skips a nonexistent time and uses the first occurrence of a repeated time. If day-of-month and day-of-week both have explicit restrictions, either can match, following [crontab field semantics](https://man7.org/linux/man-pages/man5/crontab.5.html).

The History tab shows manual and scheduled runs, with links to surviving results. The recent status icons read oldest to newest. Select them to filter history to one routine. Each job is claimed and its next time advanced in a database transaction before external work starts. Another timer or CLI invocation cannot claim it simultaneously. A failed or interrupted occurrence receives a history entry. Check existing output before retrying manually. Pausing does not cancel an active request. Deleting a routine removes its history and retains any notes or agent results.

## Local integration

```sh
daymarkctl routine add --title "Morning plan" --action dayPlan --weekdays 09:00 --zone Asia/Seoul
daymarkctl routine list
daymarkctl routine history
```

Use `routine run`, `routine disable` or `routine enable` with `--id` and a saved UUID. The CLI requires `--allow-models` for agent creation, enabling and execution. The app schedules its own checks through `RoutineService.tick()`. Use the same service for another client to preserve claims, deduplication and history.

To start a manual digest and test the next check, replace the two example usernames and paste the returned ID into `ROUTINE_ID`.

```sh
daymarkctl routine add --title "Writing tools" --action githubStars \
  --source first-user --moreSources second-user --weekdays 08:30 --enabled false \
  --include "editor,markdown,번역" --exclude archived --languages "Swift,Rust" --maximum 8
daymarkctl routine preview --id "$ROUTINE_ID" --fetch true
```

The CLI-only `routine preview` requires `--fetch true`. It makes public requests without saving anything. Give it a saved routine ID or a new action and sources. Override filters for one preview. To require every included phrase, add `--matchAll true`. For addresses containing commas, use JSON and supply `moreSources` as an array.

`routine sample` and the read-only MCP tool `daymark_routine_sample` process supplied XML or GitHub JSON offline. Supply one string per source, up to 4,000 characters each. The server never fetches a missing sample. For example, the following uses a reserved example domain.

```sh
daymarkctl routine sample --json - <<'JSON'
{
  "action": "feed",
  "source": "https://example.org/feed.xml",
  "include": ["서울"],
  "samples": ["<rss><channel><item><title>서울 news</title></item></channel></rss>"]
}
JSON
```

The result includes the accepted items and per-source counts. Use `routine history --id "$ROUTINE_ID"` to inspect saved runs, including any failed sources and the ID of a surviving note.

## Design references

[OpenClaw’s showcase](https://openclaw.ai/showcase) describes morning briefings and review workflows. These community examples inspired the two local task reports. [Hermes Agent scheduling](https://hermesagent.com/docs/user-guide/features/cron) informed the pinned time zone, independent run identity, manual checks and pause controls. The source readers follow the [RSS 2.0 specification](https://www.rssboard.org/rss-specification), [Atom format](https://www.rfc-editor.org/rfc/rfc4287.html) and [GitHub’s list of repositories starred by a user](https://docs.github.com/en/rest/activity/starring#list-repositories-starred-by-a-user). Unit tests use XML and JSON fixtures and a simulated agent transport.

[Inoreader’s filters](https://www.inoreader.com/features/filters) informed the choice to distinguish matching an article from detecting a duplicate. [Feedly’s mute review](https://docs.feedly.com/docs/mute-filters) inspired the option to inspect excluded stories. Daymark uses local phrase matching and keeps rejected titles only in the temporary preview. The [GitHub stars response](https://docs.github.com/en/rest/activity/starring?apiVersion=2026-03-10#list-repositories-starred-by-a-user) includes language and topic fields for repository filtering.

## Optional checks while closed

After installing the application, open **Settings › This Mac › Background routines**. macOS may request approval for the login item. The optional [SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice) launch agent asks the bundled CLI to run `routine tick` at roughly one-minute intervals while you are logged in. It honors the Routines switch. It skips all model jobs, which still need the app open. The workspace does not have to be visible.

The OS can delay checks or skip them while asleep. Due work is coalesced on the next pass. A foreground check and background check use the same database claim. Disable the background setting before removing the app. Signing and local device policy can affect registration. The default setting is off.
