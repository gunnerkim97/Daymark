# Explore the Memory atlas

Open **Memory** and choose **Atlas**. The project selection and Memory source permissions apply to every view. If there are no links yet, choose the sources Memory can read, let the local index finish and refresh the map. An empty workspace stays empty.

## See several topics at once

Choose **Topics** to compare passages or claims using the same embedding model. A and B identify the pair you are reading. Numbers correspond to the closest matches in the table. Distances in the drawing are approximate. Scores use the full vectors. The [Topics guide](MemoryTopics.md) explains the geometry, source filter and keyboard controls.

## Follow a relationship

1. Start in **Links**. The arrow runs from a subject through a named relationship to its object. Select a row to bring both ends into view. Select a node repeatedly to step through its visible relationships. Its context menu acts on the highlighted relationship when the node belongs to it.
2. Read the selected claim and its citation beside the drawing. The details move below the drawing in a narrow window. **Evidence** or the arrow at the end of a row opens that exact assertion in Memory.
3. Select a name in the details to focus on that entity. Switch between **1 step** and **2 steps** to include the next neighborhood. **Explore** offers both ends of the link, including their histories.
4. If several groups are available, open the group count to see their centers, sizes and link counts. Choose a group to expand it. Each assertion appears in one group's list. A destination can be shared across groups.
5. **Back** inside the atlas returns to the previous focus and selection. **All links** returns to the project overview.

| Mark | Meaning |
| --- | --- |
| Solid green | A structured field supplied the claim directly or a person confirmed it. See the method in **Evidence**. |
| Solid teal | A permitted source states the relationship. |
| Dashed amber | A proposal, inference or tentative connection still needs review. |
| Red line with a slash | The source negates the assertion. Its review status is shown separately. |
| Purple numbered circles | A comparison of indexed text in **Similarity**. Check the source before drawing a conclusion. |

Drag the background to pan. Pinch or use the zoom buttons to see more detail. The percentage and fit buttons reset the view. With the map focused, use arrow keys to pan, **+** or **−** to zoom and **0** to fit. Focus a row and use **Up** and **Down** to move through assertions, including parallel links between the same entities. Press **Return** to open the focused evidence.

## Find related passages

Select a current relationship, then choose **Similarity**. Its text appears above the map. Numbered matches correspond to the rows below. Shorter distances from the central target indicate a larger cosine score. Angles keep labels apart. Distance between two outer marks has no meaning.

A repeated name can produce a score of 1.000 because Daymark uses the closest pair of indexed fields. Choose **New entities** to exclude matches that share either endpoint with the starting relationship. **Different sources only** in the filter menu checks for disjoint citation lists and omits comparisons with incomplete citation previews.

Choose a numbered mark to read its evidence. Select the central target to return to the starting claim, or use **Compare by meaning** in a match's context menu to start a new comparison.

The atlas reads existing embeddings. It never generates them, contacts a model or saves a relationship. A starting point without comparable indexed passages shows an empty state. Choose another link or review the embedding settings in Memory.

## See what changed

**History** groups source records and validity boundaries by local calendar day. Select a column to see every event for that day in the current set. Arrows page through older and newer dates. Gaps between dates are compressed, so the bars show event counts per active day. An undated source gets a separate group.

**Trace** narrows history to one entity. When a correction and its earlier claim are both in the set, follow **Replacement** or **Previous** to compare their wording. The chart can show a future start, an ended interval, a replaced claim or rejected evidence. A source update alone cannot establish when a claim became true or reconstruct deleted text.

## Find an older match

**Find in these items** filters the current set. If the result is empty, the map shows the range it checked. Choose **Find older matches** to check up to ten more sets locally. It stops at the first matching set and keeps your words, review filter, category and project. Choose **Back** to return to the previous set. A focused link neighborhood and a similarity comparison have their own bounds.

To search the wider index, choose **Search this project** or **Open full search**. The words, project and category carry over. Restrictions specific to the drawing, such as a two-step focus, stay behind. Review the query in Search before running it. This transition does not invoke a model.

The isolated check runs with `DAYMARK_ATLAS_FIND_CHECKS=1 DAYMARK_EMPTY=1 DAYMARK_PAGES=dashboard scripts/preview.sh atlas-search 1080 840`. It types a search, tests the handoff and opens evidence past the first 160 records.

## Scope and storage

**Links** and **History** read sets of up to 160 relationships, newest source updates first. Use the controls beneath a set to read another. The type filter applies before paging on those timelines. Text search and review filters apply inside the current set. A focused neighborhood is bounded to 160 nearby links. Choosing a neighbor lets you explore beyond it. The drawing shows up to nine entities at a time, and the list preserves the other relationships.

**Similarity** checks up to 60 candidates returned by the [local index](MemoryEngine.md) and displays positive scores. Candidate discovery can be approximate. The displayed scores compare actual indexed text. A score measures closeness of text, independently of the claim's trust or likelihood.

The atlas has no separate database, export or backup. Selections, map positions and browsing history last only in the view. Changing project or receiving a new workspace revision clears them. The evidence button checks the current authorized version again before handing a record to the inspector.

See the [design, experiments and extension notes](research/memory-atlas.md).
