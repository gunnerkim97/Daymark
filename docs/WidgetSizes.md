# Arrange and resize Dashboard widgets

Use a small Focus timer beside your plan, or keep Today and the Task board in a single tall card. The widgets live inside Daymark’s Dashboard.

![Daymark Dashboard showing Today and the Task board together, a compact timer and a week of activity](images/widget-sizes.png)

## Place a widget

Press and hold a widget title, Control-click the title and choose **Arrange widgets**, or click **Edit widgets** in the toolbar. In jiggle mode the size and hide buttons stay live. Drag the rest of the card to a dashed cell. You can also select a widget and click an empty cell.

- The outline shows the landing place. A drop can leave a gap or swap cards. When a group cannot fit in the space you left, Daymark moves the displaced cards to nearby openings. Hold near either vertical edge to scroll.
- Press **Return** to select a card. Use **[** and **]** to cycle through cards and the **arrow keys** to move one grid step. One row is half a Standard card. VoiceOver offers directional actions. Reduce Motion keeps the selection and destination outlines still.
- Drop outside the board or press **Esc** while dragging to cancel. Each completed move saves immediately with an Undo offer. Choose **Done** or press **Esc** again to finish.
- Daymark remembers different positions for each column count. **Auto-fit** closes gaps at this column count. **Move earlier**, **Move later** and reordering the **Choose widgets** list reset manual positions at every width. Save a named layout first if you want to keep both arrangements.

![The Today widget moved to half a row below Recent notes, leaving an open cell above it](images/widget-placement.png)

## Pick a size

Control-click a widget title and choose **Size** for a quick change. To try several options, choose **Preview sizes…**. You can also open **Edit widgets** from the toolbar and select the current size on a card.

![The Tasks widget editor with five sizes, a choice of two views and an inert preview](images/widget-size-choices.png)

The preview uses your local records. You can click inside it without starting a timer or completing a task. Choose **Zoom in** to inspect a tall preview. Press Return to apply the change or Escape to keep the current layout.

| Size | How much space it asks for | A way to use it |
|---|---|---|
| Glance | One column, half height | Pause Focus, open a particular day, or check off the next task. |
| Standard | One column | See a list or chart and its controls. |
| Wide | Two columns | Read longer titles, browse additional records or compare more time columns. |
| Tall | One column, double height | Use both views from a module, one above the other. |
| Large | Two columns, double height | Keep the two views together with room for more detail. |

The grid fits one to four columns. A pair of Glance cards can sit beside one Standard card. When your window is narrow, Wide and Large fit into one column. In automatic layouts a card can grow across spare space at the end of a row. Daymark keeps the order you chose.

## Find a widget

Open **Choose widgets** at the bottom of Dashboard. In the editor, press **⌘F** and type a module, a view such as **Habit history**, or a pinned title. Use the arrow keys and Return to preview an available match. A preview of a different view leaves the current choice in place until you apply it. Use **Locate** to return to that row in the full list before moving it.

Use **Visible**, **Hidden** or **Pins** to narrow the list. A hidden widget may need another module. In **Settings → Modules**, choose **Off** to find modules you can turn back on.

## Use both views separately

When a module offers [two views](WidgetStyles.md), you can place them together or separately. For example, put a Glance timer at the top of the dashboard and keep **Session notes** beside the work you’re writing about.

1. In **Choose widgets**, select the plus button on the Focus row. You can also Control-click the Focus title and choose **Add Session notes widget**. On a Tall or Large card, choose **Split into two widgets**.
2. Move either widget with the arrows or by dragging it. Set each size and visibility separately. If you want to hide the timer but keep session notes, turn off only the timer’s switch.
3. To combine the views again, Control-click either title and choose **Combine both views** followed by **Tall** or **Large**. The main widget keeps its place. To keep only the main view, use the minus button on the second row.

The second view shares the original records. Removing it leaves the records intact. Disabling a module hides all its views and pins. Reading list also needs Library, and Estimates needs both Tasks and Focus. Daymark remembers the layout while a dependency is off.

## Save your arrangement

Choose **Dashboard layouts → Preview layouts…**, or **Layouts…** in the widget editor. Select a starting point or one of your saved arrangements. Change the preview column count and click a tile to see its size and purpose. **Use layout** applies your choice. The actual grid still follows the window width.

![Read and write preview in three columns, with Writing room selected](images/visual-9-layouts.png)

**Read and write** starts with Writing room and Focus. Try **At a glance** for a small set of controls, **Plan and focus** for a combined task card or **Weekly check-in** for habit history, measures and openings.

Use **Save layout as…** to keep a named arrangement, including your positions at other widths, before switching. If a pin leaves the board, its original record stays in your workspace. To restore the earlier layout, use **Undo** while the offer is visible.

A [pinned card](Pins.md) has its own size and position. A saved task view can show additional matches, a project can show milestones, a note can show connections and a research question can show highlights. A single task uses Glance, Standard or Wide.

## How the design works

The [WidgetKit foundations example](https://developer.apple.com/videos/play/wwdc2026/277/) uses one data source to show a longer reading schedule as space grows. Daymark uses the same idea for a habit’s seven-day history and a forecast’s daily openings. The [responsive layouts guide](https://developer.android.com/develop/ui/views/appwidgets/layouts) informed the small set of named sizes. [Things’ configurable list widgets](https://culturedcode.com/things/support/articles/2803567) informed the ability to keep separate task views together.

For contributors, [the platform guide](Platform.md) describes the grid and capability checks. Use the offscreen renderer with disposable data to review a change.

~~~sh
DAYMARK_SIZES=mixed DAYMARK_STYLES=1 DAYMARK_RUNS=1 DAYMARK_PAGES=dashboard,habits,goals,people scripts/preview.sh sizes 1220 1000
DAYMARK_SIZES=detail DAYMARK_DARK=1 DAYMARK_LAYOUT=horizontal DAYMARK_PAGES=dashboard,habits,goals scripts/preview.sh details 1110 1300
DAYMARK_SIZES=glance DAYMARK_EMPTY=1 DAYMARK_PAGES=dashboard scripts/preview.sh glance 610 555
DAYMARK_SIZES=split DAYMARK_STYLES=1 DAYMARK_LONG=1 DAYMARK_PAGES=dashboard,widgets scripts/preview.sh split 1220 1000
DAYMARK_SIZE_CHECKS=1 DAYMARK_RUNS=1 DAYMARK_PAGES=dashboard scripts/preview.sh size-checks 1220 1000
~~~
