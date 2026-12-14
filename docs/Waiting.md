# Waiting on whom?

An editor needs a cover to finish the proof. The designer needs a title to finish the cover. The author is waiting for the proof before choosing the title. Asking all three people to hurry will leave the book exactly where it started.

Open **Agent work → Waiting on whom?** and choose **Add print team example** to save these three deliveries as a private board. You can also choose **New board** and paste one delivery name per line.

![The editor, designer and author each need something from another person](images/waiting.png)

## Try a way out

1. Select **Cover** and choose **Try an alternative**. The preview shows who could start immediately and who could follow. It leaves the board alone.
2. Suppose the designer can work from a previously approved title sketch. Enter a name, check the approval box and choose **Add approved sample** only if the sketch is actually available. The original route stays available.
3. **Cover** becomes ready. The editor still needs the actual cover. When it arrives, select **Record delivery** on the option the designer used and review what changes.
4. Repeat with **Proof**, then **Title**. Select **Record new version** on the sketch to see which receipts need checking again. The board follows the exact inputs used for each delivery.

![In a larger board, an approved sketch frees one delivery immediately and three later](images/waiting-choice.png)

The board menu lets you rename or permanently remove the example. It never contacts anyone or starts a run.

## Read the board

| State | What it means |
| --- | --- |
| Ready now | No dependency remains for at least one option. Check for delivery before recording it. |
| Possible later | Some required work has yet to finish. The round in details assumes each earlier delivery succeeds. |
| Outside report | A delivery depends on a reply or material outside this team. |
| Needs a report | There is a route if the outside items arrive. Their arrival time is unknown. |
| In a loop | Every option needs something in the same closed group, even if all outside items arrive. |
| Behind a loop | A closed group prevents this work from starting. Look upstream for the loop itself. |
| Received | A receipt and the input versions it used are current. |

Use **Edit → Needs inputs** to choose several items that must **all** arrive together. **Add option** creates another way to start. Only **one** complete option is necessary. If two options are ready, record the one you used. An optional link can open a visible agent run. Its completion never marks an item received.

A board can contain 48 deliveries. Each supports six options of up to 12 inputs apiece. An approved sample needs a free delivery and option. Editing a requirement clears that item's receipt, report and ticket. Replacing or withdrawing a receipt marks dependent receipts stale. A different available option does not certify work already delivered.

Use the regular widget to find blocked or ready deliveries. The **Delivery reports** style opens new reports, stale receipts and open tickets separately. The title opens the board. Both styles support Glance, Standard, Wide, Tall and Large.

## Let one worker report progress

Select **Issue ticket…** on a delivery. Daymark shows the invitation once and retains only a fingerprint. Anyone with the invitation and access to the corresponding tool can query that delivery until the ticket is used, revoked or replaced. Share it privately. A copied ticket can remain in clipboard history, shell history or model logs.

* Send the invitation fields `board`, `delivery` and `ticket` to `daymark_waits_status` or use `daymarkctl waits status --json -` with the JSON on standard input. The result has a revision, a state and `canReportDelivery`. It omits names, other delivery IDs, linked runs and conversations.
* With write access, return the same three fields, the current `revision` and a `state` of `waiting` or `delivered` to `daymark_waits_report` or `daymarkctl waits report --json -`. A delivered signal needs exactly one ready option. For multiple ready options, record the actual choice yourself on the Mac.
* A successful report consumes the ticket. Under **Reports**, review or dismiss it. A changed prerequisite prevents acceptance of the old report. A stale revision requires a new status check.

A full database backup contains the boards, ticket fingerprints and receipts. Restoring an older copy may bring back a previously active ticket. Review or revoke these before reconnecting tools. Workspace JSON and ordinary tool search omit the boards. Switching the module off preserves its records and blocks new status queries and reports until you turn it back on.

## How the result is checked

[WaitAnalysis](../Sources/DaymarkCore/WaitAnalysis.swift) expands valid receipts into successive rounds, repeats the calculation assuming outside replies arrive and checks the remaining strongly connected groups. It prunes members that have an option outside their group before testing the smaller groups again. The display uses a ring only for a single verified cycle. More complex groups link to the exact options.

[The tests](../Tests/DaymarkCoreTests/WaitTests.swift) enumerate complete legal delivery orders for all 216 three-item boards with six kinds of requirement. They compare the resulting sets with the board, including each possible sample. A separate 48-item case replaces the first receipt, reopens the database and checks all 47 downstream receipts. Run `scripts/check-waits.sh` for native controls and `scripts/check-cli.sh` for the tool boundary.

### Comparing alternatives

The app evaluates all possible choices of a single extra sample together. One bit represents one scenario. A jointly required set keeps only scenarios that can supply **every** member. A separate option adds scenarios that can supply **any** complete set. A delivery with an outside dependency stays unknown unless a valid route exists without that dependency. The summary counts newly possible deliveries in each scenario. It does not estimate minutes or predict completion.

On one Apple silicon Mac with concurrent builds, a debug fixture with 47 deliveries in a ring and five routes per item took 356 ms at the median when comparing every sample separately. Propagating the choices together took 4.44 ms on the same ring. The [repeatable study](../scripts/WaitStudy.swift) checks the results against separate calculations, then reports medians over 13 passes. A rerun measured 4.78 ms. These are in-memory calculations. Run `scripts/benchmark-waits.sh` for the 8, 24 and 47 delivery cases.
