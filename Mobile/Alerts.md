# Task alerts on iPhone and iPad

Choose which devices should notify you. A reminder time belongs to the task. Permission to send alerts stays on each device.

1. Open **Settings → Task alerts** in Daymark. On iPhone, start in **More → Settings**.
2. Select **Enable task alerts**. Allow notifications when prompted. You can also leave alerts off and still edit reminder times for your Mac.
3. Open a task. Under **Schedule**, choose **Plan for a day**, turn on **Start time**, then choose **Remind**. For a 14:00 appointment with **15 min before**, the reminder is due at 13:45.
4. Save. Settings shows the number of scheduled alerts and the next alert time on this device.

Notifications use a generic message. Tap a notification, then tap the task in the strip above the workspace to open it. Finish any open editor first. If the task has been deleted, completed or moved since the notification was scheduled, its old alert may no longer have a destination.

## Change a reminder

| To do this | Choose |
| --- | --- |
| Stop reminders for one task | Set **Remind** to **None** and save. This change can sync. |
| Pause a task without losing its reminder | Remove the start time or planned day. The saved reminder stays dormant until you schedule the task again. |
| Silence this phone or tablet | Choose **Turn off on this device**. Daymark clears pending and delivered task notifications here. Saved times and other devices are unchanged. |
| Restore system permission | Use **Open notification settings**. Return to Daymark and choose **Enable task alerts** if it is still off. |

Alerts can come from any scheduled task, including [synced tasks](../docs/DeviceSync.md). Notification text omits task names, notes, tags and project names. A task can alert on multiple devices if each has alerts enabled. Changes made elsewhere can only update this device’s alerts once the app receives those changes. For example, completing a task on the Mac while the phone is offline can leave an earlier phone alert scheduled.

## Timing and verification

Daymark schedules up to the next 60 eligible alerts and refills the queue while active. Open Daymark periodically if you have more. Already scheduled local notifications can appear while the app is closed. System settings can silence or delay them. A reminder time that has already passed is skipped. The Mac and mobile apps use the [same timing rule](../Sources/DaymarkCore/TaskActions.swift), including custom offsets from zero to 10,080 minutes.

The [preview checks](Tests.md#check-the-mobile-store) use a disposable workspace and a [simulated queue](Daymark/Alerts/PocketAlertChecks.swift). Previews never request permission or change real notifications. To check actual delivery on a signed test device, use a disposable task a few minutes in the future. Check both foreground delivery and notification taps after closing the app. Then reschedule the task and verify that the original time stays silent. Complete a later task before its reminder, check that the pending count falls, and turn off alerts on that device.
