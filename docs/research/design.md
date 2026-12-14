# A dashboard that helps someone start work

These findings inform the product and give reviewers criteria to test. The proposed dimensions and interactions are design choices. The checklist is intended for future audits.

## Why people return

[Apple](https://developer.apple.com/articles/things) records two design awards for Things, in 2009 and 2017. The latter coincided with Things 3. [Cultured Code](https://culturedcode.com/things/features/) describes keeping a task simple until someone needs details, separating start dates from deadlines, and showing events alongside tasks. [MacStories’ independent review](https://www.macstories.net/reviews/things-3-beauty-and-delight-in-a-task-manager/) praises the space, typography, tactile feedback on everyday actions and Mac-specific keyboard navigation. The practical lesson is to spend the most care on actions repeated ten times a day. This is our interpretation of the reception, separate from the award record.

| Reference | What to bring into a Mac workspace |
| --- | --- |
| [Todoist Quick Add](https://www.todoist.com/help/todoist/features/use-task-quick-add-in-todoist-va4Lhpzz) | Accept a title immediately. Show any dates or labels parsed from text so a person can correct them before saving. Keep the keyboard in the flow for the next entry. |
| [Sunsama’s daily planning](https://help.sunsama.com/docs/getting-started/basics/daily-planning-the-basics/) | Show the cost of adding work in minutes. Make it easy to defer an item when the day is full. Offer a short review of what was completed and what remains. |
| [Obsidian’s local graph](https://obsidian.md/help/plugins/graph) | Start with links around the selected item. Each visible neighbor opens a real record. Offer the same links in a readable list. |
| [Linear’s redesign](https://linear.app/now/how-we-redesigned-the-linear-ui) | Treat navigation, panel headers and shared spacing as one system. Stress-test that system with dense data and different appearances before polishing individual screens. |
| [Nielsen Norman Group on disclosure](https://www.nngroup.com/articles/progressive-disclosure/) and [status and recovery](https://www.nngroup.com/articles/ten-usability-heuristics/) | Show the agent’s task, latest concrete action, state and any decision needed. Reveal model, events and usage in details. Keep cancellation and error recovery within reach. |

An effective first session takes someone from a thought to a scheduled task to a visible checkmark, even offline. The next visit should bring back unfinished work and any agent results to review. Let a clear day feel finished. A missed day should carry no penalty.

## Visual direction for implementers

[Meta’s Astryx](https://github.com/meta/astryx) puts people and agents on a shared component reference. [Taste Skill](https://github.com/leonxlnx/taste-skill) emphasizes intentional composition and inspection of rendered work. [Vercel’s guidelines](https://vercel.com/design/guidelines) cover optical alignment, keyboard focus and recovery. Apply those ideas with [native Mac controls and commands](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos). Keep web dependencies and marketing art out of the work surface.

- **Hierarchy.** Give the day’s plan the most space. A column of aligned times beside checkable rows is a clear visual signature. Keep the other widgets quieter. Reserve panel outlines for actual groups and use spacing within them. Keep record lists flat.
- **Rhythm.** Suggested starting sizes are 24–32 pt page margins, 14–16 pt gutters, 16–20 pt widget insets and 32–38 pt task rows. Use consistent icon slots and text baselines. Use the system face and tabular digits for changing times and counts. Adjust shared components first.
- **Color and movement.** Choose one accent for the current action or selection. Pair status color with a word or symbol. Use semantic surfaces and text that adapt to [Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode). A brief checkmark and an updated total give completion enough emphasis. Respect Reduce Motion.
- **Layout.** Measure usable width after navigation and outer padding. With a 284 pt minimum tile and 16 pt gaps, two columns fit at 584 pt and three at 884 pt. A two-column lead widget can collapse to one. Keep reading order and saved arrangement stable. Horizontal navigation should preserve the selected module when switching layouts.
- **Widgets.** Follow [Apple’s widget guidance](https://developer.apple.com/design/human-interface-guidelines/widgets) on focused content. Make a heading open its page with the corresponding filter. Make a row open its record. Keep inline actions like completion independent of navigation. Disabled modules should leave no dead destinations. An empty widget should explain the next useful action.
- **Charts.** Use [labeled marks with context](https://developer.apple.com/design/human-interface-guidelines/charts). Show a week of completed tasks as dated bars starting at zero, with a text total and accessible daily values. Distinguish zero from missing observations. Treat unreported tokens or cost as unknown. Keep the same time zone, interval and inclusion rules on the linked page.

## Independent review prompts

1. **First morning.** Start with an empty store. Capture a Korean title using an input method, add a long English title, schedule one, and complete and reopen it from the dashboard. Check that committing a character never submits the task. Verify counts and state after relaunch.
2. **Keyboard user.** Without a pointer, find an existing item, reschedule, cancel an edit and return to the previous selection. Test visible focus, icon names, VoiceOver values, and alternatives to drag and hover. Follow [Apple’s accessibility guidance](https://developer.apple.com/design/human-interface-guidelines/accessibility) with 13 pt default body text, 28 pt default Mac control targets and at least 4.5∶1 contrast for ordinary text.
3. **Visual reviewer.** Inspect actual windows in both appearances at the smallest supported size, a laptop width and a wide display. Resize across each column threshold. Compare left and right edges, header baselines, symbol centering, scrollbar clearance, focus rings and clipped labels. Repeat with long names, large totals, no data, a disabled module and a failed run.
4. **Skeptical operator.** Trace every chart and counter to its records. Change one record from the page, then from the widget or API. Verify both surfaces update. Turn a module off and on and confirm its records survive. Verify a failed run offers an honest explanation and next step.

For each finding, save the window size, appearance, reproducible steps and observed result. After fixing it, compare the same scene and check another page that shares the component.
