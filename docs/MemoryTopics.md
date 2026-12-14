# Compare passages in the Topics map

**Memory → Atlas → Topics** compares the wording of several current items in your project. Use it to ask which sources deserve to be read together. A workshop note about preserving dyes can turn up beside a plan to shade a gallery window even when the two have no shared project term.

## Try it with material you choose

1. In Memory settings, allow the sources you want to explore. Choose one embedding model that supports their language. Let the relevant records finish indexing. [Embedding setup](Memory.md) covers the destinations and permissions.
2. Open **Atlas → Topics**. **Passages** compares the first cited excerpt for each claim. **Claims** compares the relationship statements themselves. The count shows how many items on this page have an existing vector for the selected wording.
3. Choose a point or a row. The starting passage is **A**, and your comparison is **B**. Numbered dots mark high-scoring matches. If several texts occupy one spot, click again to cycle through them. Use **Use B as start** to explore its neighborhood.
4. Read the passages and review labels side by side. Use the document buttons to open their evidence. **Explore links** shows the relationships recorded for the subject.
5. Turn on **Different sources only** to exclude matches whose citation lists overlap A or are incomplete. Two different records can still copy the same source. Review [source origins](MemoryOrigins.md) before treating them as independent accounts.

You can zoom, pinch and drag the canvas. With the canvas focused, arrow keys follow the comparisons in score order, Shift with an arrow pans, **+** and **−** zoom, **0** fits the map and **Return** opens the selected evidence. The ranked list offers another path to each match.

To find passages that resemble A while reducing matches with B, use [Search by example](MemoryExamples.md). It can reach claims beyond the current page.

## Why do two distant points sometimes have a good score?

The score comes from a cosine calculation on the two original vectors. Its range is −1 to 1. A value near 1 means similar directions for this model. The score is neither a probability nor a measure of truth. Negative and affirmative statements can share much of their wording.

The map fits the selected vectors onto two perpendicular axes. **Variation shown in 2D** measures the share of their original spread the picture can represent. A lower percentage means more of the distinctions have been lost in the drawing. Read the scores and underlying language when choosing between nearby matches. The axes have no named topics or chronological meaning.

Changing the field, filter, project or page can change every point's position. These actions change the set used to calculate both axes. Selecting a different comparison on the same map leaves the coordinates alone. Matching passages can have exactly the same position. Daymark preserves their shared location.

**Similarity** in Atlas answers a different question. It starts from one record and uses its closest matching representation, including shared names, to search a broader set. Topics compares the same field across the visible page. A record outside that page can be a better match.

## What the map reads

The view uses up to 160 current items from the authorized project and page, then applies the search and review filters. It uses the exact stored representation for the selected field, including the model version and the indexing excerpt limit of 2,048 UTF-8 bytes. A vector for another field cannot take its place. Unsupported languages, pending work and records without the selected text count as unmapped.

The map never requests an embedding, sends text, writes a new graph edge or creates an agent receipt. Review your separate background indexing permissions before authorizing a new source. The tool catalog does not expose this desktop view.

## Implementation

[MemoryTopicMap.swift](../Sources/DaymarkCore/Memory/MemoryTopicMap.swift) re-reads the current facts in their authorized scope. It resolves each selected field to an existing representation key and slot. Rust reads the visible slot for each matching relationship from the current snapshot and journal. The engine returns IDs, plane coordinates, retained variation and the strict lower triangle of the original cosine matrix. It does not export embeddings. The application validates the returned IDs, dimensions and score ranges before showing any point. A changed workspace, index generation or permission invalidates the read.

[projection.rs](../MemoryEngine/src/projection.rs) normalizes with double-precision accumulation, centers the Gram matrix, and applies symmetric Jacobi rotations. This is classical multidimensional scaling on Euclidean distances between unit vectors. The coordinates are the leading eigenvectors weighted by the square roots of their eigenvalues. Retained variation is the sum of the two leading positive eigenvalues divided by the trace of the centered matrix. Rows are ordered by ID and axis signs use the largest loading to make repeated reads stable. Zero spread maps to one location. A near tie in the spectrum can cause a rotation after an edit.

The bounded calculation uses O(n²d + n³) work and O(n²) intermediate storage, with n at most 160 and d the model dimension. It runs off the main thread. Project-sized graphs continue using the existing [hybrid and approximate retrieval indexes](MemoryEngine.md).

## Verification

Run `scripts/check-memory-topics.sh` on a Mac with the English contextual model installed. The hidden native tests use a temporary workspace. They open the original and matched sources, compare coincident passages, step through the list with the keyboard, zoom, swap the pair and verify that withdrawing a claim blocks the old evidence button. Both light and narrow dark views run, followed by Atlas navigation and older-page checks.

`scripts/memory/study.sh topics` creates 160 distinct synthetic statements, encodes them with Apple's installed English contextual model and opens the same full page 21 times. It independently requests every passage's token vectors from the same framework. It sums those vectors in double precision, normalizes the result, and recomputes all 12,720 pair scores. The initial reference script incorrectly compared a separate sentence model. Those measurements were discarded.

On one Apple silicon Mac with the 512-dimensional contextual model, the largest absolute cosine error was 0.00000000653. All 21 layouts had identical coordinates. The first map read took 106.4 ms and the 20 warm reads had a median of 103.1 ms and a p95 of 115.4 ms. The two-dimensional map retained 43.2% of the sample's spread. This illustrates why the numerical ranking remains visible. Times include Swift, the authorization checks, catalog access, projection, decoding and preparation of the snapshot. They exclude embedding generation and screen rendering. Other builds and measurements were running concurrently.
