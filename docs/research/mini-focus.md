# Keeping the clock near the work

[Apple’s Clock](https://support.apple.com/guide/clock-mac/set-timers-apdw3d5aebf9/mac) lets the timer stay accessible during other work. [Focusmo](https://focusmo.app/docs/focus-sessions/floating-timer) also offers an always-visible timer. For Daymark the useful question is what to do after reading the time.

Mini Focus gives a task with a checklist one immediate action. It shows the next open step with a count, then gives Undo a place in the same row. A person preparing for a screen share can switch to just the clock and its pause control. The compact view omits the task title and next step.

The panel is opt-in and uses AppKit’s [nonactivating panel](https://developer.apple.com/documentation/appkit/nswindow/stylemask-swift.struct/nonactivatingpanel), [floating level](https://developer.apple.com/documentation/appkit/nspanel/isfloatingpanel) and [key window behavior](https://developer.apple.com/documentation/appkit/nspanel/becomeskeyonlyifneeded). It follows Daymark’s one shared session. Closing a view must leave the timer alone. The full workspace returns only when requested. A separate clock would make it possible to double-count the same work.
