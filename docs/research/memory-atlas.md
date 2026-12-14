# How the Memory atlas chooses a view

The atlas answers three local questions. Which source connects these items? Which indexed passages resemble this one? When did these statements or their validity change? Each needs a different visual rule. The [usage guide](../MemoryAtlas.md) explains the controls.

## Similarity around one selected relationship

[UMAP](https://arxiv.org/abs/1802.03426) learns a low-dimensional representation from many neighborhoods. Its authors describe [seed and execution effects](https://umap-learn.readthedocs.io/en/latest/reproducibility.html) and [care needed when interpreting clusters and density](https://umap-learn.readthedocs.io/en/latest/faq.html). A whole-library projection would need enough source vectors or pairwise neighborhood data to support that interpretation. The authorized Swift interface provides scores from a selected relationship to its neighbors. A layout that suggests distances between every pair would imply measurements we did not make.

[MemoryAtlasSnapshot](../../Sources/DaymarkCore/Memory/MemoryAtlasSnapshot.swift) calls `MemoryService.similar(to:project:limit:)` with a limit of 60. When no starting link was supplied, it checks up to six recent active claims for a comparison. It rechecks the starting version and accepts finite, positive cosine scores. The [Rust index](../MemoryEngine.md) can shortlist approximately. It verifies the best cosine between indexed fields of a shortlisted pair. Equal scores of 1 are common when the two assertions contain identical fields. The **New entities** control excludes shared endpoints. The separate source filter requires complete, disjoint citation previews.

[MemoryAtlasPoint](../../Sources/DaymarkCore/Memory/MemoryAtlasGeometry.swift) converts score `s` to radius `0.55 + 0.45 × sqrt(1 − clamp(s, 0, 1))`. For unit vectors the square root term is proportional to Euclidean distance. The inner gutter keeps perfect matches visible. An isotropic camera preserves the ordering and equal distances on narrow and wide screens. Angles only distribute four or six ranked labels on two sides. Comparing two outer marks requires selecting one as the new origin. No connection is drawn or persisted.

This is a radial comparison. Daymark does not fit UMAP or claim a global projection. The [UMAP implementation](https://github.com/lmcinnes/umap) uses BSD-3-Clause. The atlas contains no code or runtime dependency from that project.

## Grouping and laying out the relationship graph

[Blondel and colleagues](https://arxiv.org/abs/0803.0476) describe optimizing modularity by moving vertices and aggregating communities. [Traag and colleagues](https://arxiv.org/abs/1810.08473) show how community assignments can become disconnected. The [grouping code](../../Sources/DaymarkCore/Memory/MemoryAtlasGroup.swift) implements a bounded local move pass followed by an explicit connected-component split. It omits hierarchical aggregation and Leiden refinement. The [Leiden reference package](https://github.com/vtraag/leidenalg) is GPL-3.0. No package code is included.

1. Take up to 160 current, authorized relationships. Ignore self-loops and generic value endpoints for clustering, so a common status like “Open” cannot merge unrelated projects. Keep all the claims in their lists.
2. Use undirected weights only to choose groups. The base weights for confirmed, stated, inferred, proposed, speculative and rejected claims are 8, 6, 4, 3, 2 and 1. Support adds at most three. A value object reduces its layout weight by four, with a lower bound of one. These are layout preferences. They do not change stored confidence, retrieval ranking or review state.
3. Visit vertices by decreasing weighted degree with a stable ID tie break. Remove a vertex from its current volume before comparing communities. For vertex degree `d`, total weighted degree `D` and candidate volume `V`, compare `incidentWeight × D − d × V`. Accept a strict increase, stop when unchanged or after 12 sweeps, then split disconnected assignments. Place a crossing assertion in its subject's group once, preserving the real destination.
4. Start the viewport with the selected edge and favor short paths from the hub. Draw at most five, seven or nine entities according to available width. The selected edge wins its endpoint pair. A spanning set and at most a few other links keep direction legible. The list keeps individual links, including parallel or reversed assertions.
5. Place the hub at the center, with a special two-endpoint arrangement for a single pair. Swap peripheral slots to shorten paths, then run 18 damped spring steps. Repulsion, attraction and a pull toward each slot keep labels separated. An axis can drift by at most 0.09 normalized units from its slot. The diagram holds still after placement.

The [D3 force simulation](https://d3js.org/d3-force/simulation) and [collision force](https://d3js.org/d3-force/collide) illustrate iterative force integration and collision handling. Daymark uses its own deterministic Swift code with fixed slots to avoid requiring a moving simulation during selection. [d3-force](https://github.com/d3/d3-force) uses the ISC license. No JavaScript or D3 code ships in this view.

## Time and evidence

The timeline reads the permitted ledger, including rejected, ended and future records. It groups source update times and explicit validity boundaries by `Calendar.startOfDay`. An update exactly equal to a boundary is counted once. A missing date gets its own bucket. A replacement link appears only when both records are in the authorized window. **Trace** repeats the timeline query for one exact entity ID, including either end of a relationship. The selected date opens the corresponding list, with zero as the bars' baseline.

Source changes can remove earlier text. The chart makes no inference about the wording of a deleted record. A source update and a validity boundary describe different events. Daymark keeps the [inspector handoff](../../Sources/Daymark/Modules/MemoryAtlas.swift) separate from selection. Every handoff checks the current authorized claim for equality, including revision and citations.

## Native rendering and integration

[Canvas](https://developer.apple.com/documentation/swiftui/canvas) and [GraphicsContext](https://developer.apple.com/documentation/swiftui/graphicscontext) provide the immediate-mode drawing surface for arrows, contours and group miniatures. Native SwiftUI buttons provide labels, hit targets and contextual menus. The same camera computes the points for paths and buttons. The app avoids a continuous render loop. With at most nine interactive graph marks, a custom [MTKView](https://developer.apple.com/documentation/metalkit/mtkview) and a second hit-testing pipeline would add coordination work without solving a measured bottleneck. No Metal comparison was run.

The [viewport](../../Sources/Daymark/Modules/MemoryAtlasPlot.swift) supports [magnification](https://developer.apple.com/documentation/swiftui/magnifygesture), drag, keyboard navigation and explicit zoom controls. Reduced Motion disables camera interpolation. Increased contrast strengthens paths. [Accessibility modifiers](https://developer.apple.com/documentation/SwiftUI/View-Accessibility) expose native controls and selection while excluding decorative drawing. The list preserves all assertions at any zoom.

The parent supplies a service, project, revision and inspector callback. Update the revision whenever authorized records or permissions change. The view uses workspace identity, project and revision to destroy stale labels. Ordinary redraws preserve the camera. Reads run in cancellable background tasks. Late results are ignored. Search matches the current set. Active claims with an explicit future boundary schedule a refresh. The parent remains responsible for invalidating on new evidence or a newly relevant record outside the displayed set.

Extensions should keep `MemoryService` as the only source of assertions. Add any new view to the same project and revision boundary, keep an equivalent keyboard list, and test the revoked, empty and long-title cases. Additional projections must document exactly which distances are meaningful and how revoked inputs are removed.

## Local benchmark

On an Apple M1 Pro running macOS 26.6.2 with Swift 6.3.2, [AtlasStudy](../../scripts/memory/AtlasStudy.swift) created a separate temporary SQLite workspace for each size. Both DaymarkCore and the native Rust library were optimized. The fixture used manually entered relationships with embeddings off. The latest 160 source records always contained eight six-node cliques, each with four leaves and one bridge to the next family. Earlier records formed a disjoint archive. Each measurement used one warm-up and 101 timed calls. The median and nearest-rank 95th percentile are shown in milliseconds.

| Operation | 160 records p50 / p95 | 10,000 records p50 / p95 | 100,000 records p50 / p95 |
| --- | ---: | ---: | ---: |
| Connected components | 0.124 / 0.134 | 0.123 / 0.128 | 0.124 / 0.468 |
| Group the same 160 assertions | 1.447 / 1.572 | 1.435 / 1.564 | 1.474 / 1.842 |
| Choose, position and connect nine marks | 0.101 / 0.141 | 0.100 / 0.102 | 0.102 / 0.269 |
| Read a current authorized timeline | 5.072 / 7.577 | 6.836 / 7.704 | 14.658 / 17.195 |
| Prepare Links including authorization | 7.219 / 10.320 | 8.560 / 9.646 | 17.206 / 21.097 |
| Prepare History including authorization | 5.628 / 7.676 | 7.572 / 13.643 | 17.701 / 30.244 |
| Read and prepare a two-step focus | 2.519 / 3.019 | 3.865 / 4.476 | 14.266 / 59.940 |

The simple component count found one connected graph. The local move pass found eight groups in all three runs. Each group contained subjects from exactly one planted family. Reversing input order gave identical groups. This checks a known ring of connected clusters. It gives no accuracy estimate for arbitrary personal data.

| Records | Initial indexing in seconds | Rust index bytes | Maximum resident bytes |
| ---: | ---: | ---: | ---: |
| 160 | 0.096 | 33,336 | 18,808,832 |
| 10,000 | 2.592 | 2,543,224 | 70,729,728 |
| 100,000 | 39.868 | 26,002,416 | 250,839,040 |

Indexing begins after fixture creation. Resident size covers the full study process including fixture creation and synchronization. The window timers exclude rendering, first indexing, embedding generation and search-field debounce. Background reads matter most at the larger sizes. In particular, two-step reads had a long tail. These wall-clock samples came from a shared development Mac. No frame-rate, million-record or model retrieval claim follows from them.

From the repository root, use a native release build with the first-party library in a private Frameworks folder. The driver creates and removes its own workspace for each invocation.

```sh
set -e
study="$(mktemp -d)"
mkdir -p "$study/bin" "$study/Frameworks"
scripts/memory-library.sh "$(uname -m)" "$study/Frameworks/libdaymark_memory.dylib"
swift build -c release --target DaymarkCore -j 3
bin="$(swift build -c release --show-bin-path)"
swiftc -O -parse-as-library -I "$bin/Modules" "$bin"/DaymarkCore.build/*.swift.o \
  scripts/memory/AtlasStudy.swift -lsqlite3 -o "$study/bin/atlas-study"
for rows in 160 10000 100000
do
  /usr/bin/time -l "$study/bin/atlas-study" "$rows"
done
```

## Verification

[Core tests](../../Tests/DaymarkCoreTests/MemoryAtlasTests.swift) cover direction, parallel and self-links, repeated status values, crowded neighborhoods, stable positions, paging, entity timelines, corrected claims, project boundaries, revoked sources and local date bucketing in Seoul and Los Angeles. The semantic test uses actual local Apple vectors when available. No generated coordinates substitute for missing assets.

[Debug interaction checks](../../Sources/Daymark/Platform/MemoryAtlasChecks.swift) use a separate temporary database and an invisible native window. They exercise an evidence click, keyboard panning, zoomed hit targets, arrow-key list navigation, Return to inspect, two-step focus, Back, a timeline day, a stale click and revision changes. Other offscreen checks during development covered a mouse drag, text entry and Escape, dark appearance, long Korean and English names, a graph with 22 groups, empty and disabled workspaces, and comparison of locally embedded passages. The inspected widths ranged from 360 to 1,236 points of atlas content. Native pinch and a live VoiceOver session still require manual device testing.
