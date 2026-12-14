# Canvas

Arrange live work and sticky notes on one board. A project, an interview note, a research question and the tasks they inform can all sit side by side. Use labeled arrows to say why they belong together.

![A photo essay with two linked tasks, a Library note, a question and two colored sticky notes](images/canvas.png)

## Make a board

Choose **New canvas** for a blank board or **From a project** to start with a project and up to six open tasks in planning order. The project preview can include a related research question or Library note for each task. A question takes priority when both exist. Check the suggested cards before saving. You can always add more from **Add cards**.

1. Choose **Sticky note** or double-click empty space. Pick a color and enter up to 640 characters.
2. Choose **Add cards** to search enabled sources by title. Pick up to 12 items at once, even across different sources. Review the selection, then choose **Add cards**. The search field supports Up, Down and Return. Command-Return adds the selection.
3. Drag a card to move it. Select one to reveal an arrow handle on its right edge. Drag the handle onto another card, or choose **Connect** and then the destination. Review the direction and enter an optional label of up to 40 characters.
4. Click an arrow label or use **Arrows** to edit, reverse or remove it. Each pair of cards can have one arrow. Your drawing leaves task dependencies, dates and Library backlinks unchanged.

Click a card’s open icon or double-click the card to visit the original record. Linked titles and status follow the source. Turning a source off hides its titles on Canvas. A missing source leaves a placeholder that can be moved or removed. Removing a card also removes the arrows attached to it. The original record stays in its own module.

## Navigate and recover

Drag blank space to pan. Pinch or Command-scroll to zoom around the pointer. Click the zoom percentage for actual size or **Fit all cards** to see the whole board. With a selected card, use the arrow keys to move by 8 points or Shift-Arrow to move by 32. Return opens the selection. Escape clears it. For precise placement, choose **Move card** from the card menu.

The **Cards** and **Arrows** lists provide a searchable alternative to the diagram. If cards overlap, **Arrange cards** lays them out using the order of your arrows. A board holds 96 cards and 192 arrows.

Use Command-Z while the undo notice is available. Daymark checks that the board still matches your last change. **Saved versions** keeps up to five named arrangements, including sticky text and arrows. Restoring a version leaves linked source records at their current values. Deleting the whole canvas removes its saved versions too.

## Dashboard

![A compact widget linking to the Field journal board](images/canvas-widget.png)

Choose **Use on Dashboard** to keep one board in view, or follow recent work. Click a miniature card to open the original record or select its sticky note. The title opens the pictured board. The two counts open its card and arrow lists.

Disabling Canvas removes its page, widget and search entries while keeping the records. Hiding the widget leaves the page available. Desktop module choices are independent of MCP access.

## Local files and backups

**Import .canvas** previews a JSON Canvas file up to 2 MB. Import always creates a new board. Text, file paths and URLs become plain sticky notes. Daymark leaves referenced files and websites closed. Group labels become cards, and the review explains simplified arrows and any repositioning. Cards use one size and five colors. If the file has oversized text or ambiguous connections, fix those in a copy and try again.

**Export .canvas** writes a readable snapshot of the current arrangement, sticky text and arrow labels. Linked records appear as type labels unless you choose to include visible titles. Missing and disabled sources always keep generic labels. The file omits Daymark record IDs, source bodies and saved versions. Keep it in a private location.

For full recovery, use a SQLite backup. A portable workspace archive can also include **Canvases**, including their saved versions. Include linked categories to bring the original records along. When sources are absent on the receiving Mac, their cards remain placeholders. See the [design notes](research/canvas.md) and [dark appearance](images/canvas-dark.png).

## CLI and MCP

Use `daymarkctl canvas list` and `daymarkctl canvas show --id BOARD` to read boards. Show includes sticky text and live titles. After `daymarkctl canvas add --title "Field journal"`, use the returned `id` and fresh `version` for each write.

```sh
daymarkctl canvas place --id BOARD --ifVersion VERSION --kind sticky --text "Try the wide shot" --ink mint
daymarkctl canvas place --id BOARD --ifVersion VERSION --kind task --record TASK
daymarkctl canvas move --id BOARD --ifVersion VERSION --card CARD --x 320 --y 192
daymarkctl canvas connect --id BOARD --ifVersion VERSION --from CARD --to OTHER_CARD --label "Try"
daymarkctl canvas remember --id BOARD --ifVersion VERSION --name "First arrangement"
```

Replace the capitalized values with UUIDs. A card has its own ID, separate from a linked record. The center coordinates are whole points between −12,000 and 12,000. X grows to the right and Y grows downward. Use `canvas edit` for board names or sticky text and colors, and `canvas remove` for a single card or arrow. A stale version fails without modifying the board. MCP exposes reads by default and requires write mode for edits.

For native previews, run `DAYMARK_PAGES=canvas,canvasWidget,canvasVersions,canvasPicker,canvasReview scripts/preview.sh canvas 1220 832`. The previews use illustrative records in a separate database.
