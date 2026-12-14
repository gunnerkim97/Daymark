# Canvas design notes

The [Obsidian Canvas guide](https://obsidian.md/help/plugins/canvas) shows how free text and existing notes can share a spatial board. Daymark extends that pattern to tasks, projects and research. Each live card follows a typed record ID. The board owns the sticky notes and the explanation on each arrow. The separate Workspace Map remains useful for exploring relationships already present in local records.

[Apple’s Freeform guide](https://support.apple.com/guide/freeform/add-a-shape-line-or-arrow-frfm8479c716/mac) describes connections between objects and editable line appearance. Daymark uses one arrow per pair and attaches the endpoints to card bounds, so that moving a card preserves its connections. A second path through the searchable Cards and Arrows lists supports people who prefer keyboard navigation or a quieter presentation.

The [JSON Canvas 1.0 specification](https://jsoncanvas.org/spec/1.0/) defines positioned nodes, colored text and directed edges. Daymark writes a text-only subset with fresh file-local identifiers. Import converts unsupported visual features into simpler, reviewable cards and lines. File and web references remain inert text throughout review. The portable Daymark archive preserves live references and saved arrangements for recovery.

See the [Canvas guide](../Canvas.md) for workflows, privacy boundaries and transfer limits.
