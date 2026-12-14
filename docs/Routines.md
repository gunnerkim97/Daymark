# Routines

By default, Daymark checks for work once a minute while running, even with the main window closed. Quitting the app or sleeping the Mac suspends checks. On return, each overdue schedule gets one run with current data. Background checks for non-model work are optional.

## Set up a routine

Choose **Routines → New routine**. Pick an action and a schedule, then check the next run in the selected time zone. Turn **Run automatically** off to save a manual routine. In the list, the play button runs once. The switch pauses or resumes future runs. A paused routine stays paused after a manual run. The menu offers editing, history and deletion.

| Action | Inputs and result |
| --- | --- |
| Morning plan | Reads today’s open tasks and other outstanding deadlines. Saves a local Library note with planned minutes and times. |
| Daily wrap-up | Records tasks completed today, work still open today and tomorrow’s scheduled tasks in a Library note. Each section includes up to 100 titles. |
| RSS or Atom | Takes a public HTTPS feed URL. Saves a note with new headlines, short descriptions and links. |
| GitHub stars | Takes a GitHub username. Checks the latest 100 publicly visible starred repositories, ordered by when the user starred them. A private profile can appear empty. |
| Agent prompt | Uses an explicitly selected connection, prompt and optional task. The Agents page holds the result, usage and cancellation controls. |

The first nonempty feed or stars check saves at most 20 recent items. Every check examines up to 100 entries and remembers up to 1,500 recent identifiers per routine. Changes to a feed item with the same ID are skipped. Empty checks record a result in History and create no note. Fast-moving feeds can roll entries out of the window between checks. Choose a shorter interval if needed. URLs are stored in the database and can appear in exported notes. Use public addresses without secrets. The feed reader accepts XML responses up to 3 MB and rejects DTD and entity declarations. It sends no GitHub credentials.

The desktop agent template starts paused. Enable it deliberately. Every invocation can consume API credits or a subscription allowance. Runs pin the saved connection’s ID, provider, address and model. If those change, review and save the routine before sending another request. When Agents is disabled, the app records a failed run without sending a prompt. Hiding Library leaves local digest creation active. Enable Library again to view the results.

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

## Design references

[OpenClaw’s showcase](https://openclaw.ai/showcase) describes morning briefings and review workflows. These community examples inspired the two local task reports. [Hermes Agent scheduling](https://hermesagent.com/docs/user-guide/features/cron) informed the pinned time zone, independent run identity, manual checks and pause controls. The source readers follow the [RSS 2.0 specification](https://www.rssboard.org/rss-specification), [Atom format](https://www.rfc-editor.org/rfc/rfc4287.html) and [GitHub’s list of repositories starred by a user](https://docs.github.com/en/rest/activity/starring#list-repositories-starred-by-a-user). Unit tests use XML and JSON fixtures and a simulated agent transport.

## Optional checks while closed

After installing the application, open **Settings › Appearance › Background routines**. macOS may request approval for the login item. The optional [SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice) launch agent asks the bundled CLI to run `routine tick` at roughly one-minute intervals while you are logged in. It honors the Routines switch. It skips all model jobs, which still need the app open. The workspace does not have to be visible.

The OS can delay checks or skip them while asleep. Due work is coalesced on the next pass. A foreground check and background check use the same database claim. Disable the background setting before removing the app. Signing and local device policy can affect registration. The default setting is off.
