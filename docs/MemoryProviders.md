# Add a Memory source

A module can offer its saved records to Memory without changing the Rust engine, embedding providers, ranking code or agent transports. The adapter is compiled into DaymarkCore. The app does not load arbitrary plug-ins from disk.

The smallest working examples are [ReflectionMemory and PlaybookMemory](../Sources/DaymarkCore/Memory/MemoryModuleAdapter.swift). [GoalMemory](../Sources/DaymarkCore/Memory/GoalMemory.swift) also demonstrates multiple measurements, parent permission checks and a deliberate decision to omit some records.

## Choose the boundary

Start with the ordinary Swift `Record` that the module already owns. Write down which fields a person would expect to reach a model if they enabled this source and separately allowed a briefing or embedding destination. A single record may be unsuitable if it mixes private drafts, several projects or automatically copied text. Prefer to omit a record over exposing it with a broader permission.

| Question | Where to enforce the answer |
| --- | --- |
| Can the source be selected? | [MemoryProvider](../Sources/DaymarkCore/Memory/MemoryPolicy.swift) declares a permanent raw value, readable label, required module and record kinds. New providers stay out of previously saved opt-ins. |
| Can this revision be used? | `MemoryScope.accepts` applies module switches, individual grants and exclusions. `MemorySourceReader.allowed` checks for sensitive values before invoking a typed adapter. This screen cannot guarantee that text is safe. |
| Can the project be named? | `MemorySourceReader.contribution` resolves the approved project in the same read and records the dependency. A missing or disallowed parent blocks its linked record. |
| Which fields are evidence? | An adapter chooses fields and locations. `MemoryContribution` binds their source identity, revision, project and trust level. |
| Can this client see the result? | `MemoryService.withIndex` rechecks the workspace and index generations. `MemoryScope.selected` narrows project access. A desktop grant never enables tool or agent access by itself. |

## Implement a typed adapter

1. Add a provider case to [MemoryPolicy.swift](../Sources/DaymarkCore/Memory/MemoryPolicy.swift). Include its existing `Record.kind` in `sources`. If its module ID differs from the provider name, set `requiredModule`. Add its opt-in switch to [MemorySettingsForm.swift](../Sources/Daymark/Modules/MemorySettingsForm.swift) and an evidence label in [MemorySourcesPage.swift](../Sources/Daymark/Modules/MemorySourcesPage.swift).
2. Conform to `MemoryModuleAdapter`. The type of `Item` determines which record the adapter may decode. Return a `MemorySourceDescription` with the title, entity kind and relevant date. Use the saved date that corresponds to the event. Avoid making a record look recent just because it was reindexed.
3. Supply the optional `ProjectLink` when the record has a project. Its field string identifies the exact origin of the project ID. A missing link means that the record is genuinely unassigned. Return `nil` for an ambiguous assignment. For example, Goals requires every measure to have the same optional project ID.
4. In `emit`, use `field` to represent structured data and `passage` to record authored words. Keep the quoted field value literal, even when the display value needs units. Use a stable identifier for a target, task or person. Use the `.value` kind for a scalar such as a date or status. It can be found in a query without joining unrelated records through the same value.
5. Add a dispatch case to [MemorySourceReader.project](../Sources/DaymarkCore/Memory/MemorySources.swift). For instance, the goal case calls `try contribution(GoalMemory.self, from: raw)`. The loader checks both the record kind and the provider’s declared source list.
6. Include a direct link from the evidence sheet when the underlying page can open a specific record. Check that the module is enabled. Keep deleting the original separate from excluding it from Memory.

A single source can support several claims. For example, these statements from the Goals adapter link a goal to a named measure and that measure to its numeric target. The short extract omits unit formatting.

```swift
let name = MemoryEntity.record(.concept, target.name, target.id)
let location = "targets[\(index)]"
output.field(location + ".name", value: target.name, predicate: "measures",
             object: name, category: .prospective)
let number = String(target.target)
output.field(location + ".target", value: number, predicate: "has_target",
             object: .init(.value, number), category: .prospective, subject: name)
```

## When to use a specialized reader

Use a scoped reader inside MemoryCore when eligibility depends on linked records, a private approval, a generated summary or a cited passage. See the logic for tasks, research and selected runs in `MemorySourceReader`. An adapter must never open a new workspace connection to look up a name. Resolve the parent using the reader under the caller’s snapshot. Register dependencies even for a missing linked record so edits, deletion and restoration change its projection. Do not save a copied label as independent evidence.

For a private type, implement revision-bound consent in the desktop picker, permission factory and selection checks before enabling the source. Editing an approved record must invalidate its grant. A provider switch alone is insufficient. Model or agent proposals use reviewed entry paths instead of the structured-field writer. They must not acquire deterministic trust from their transport.

The workspace owns data, exclusions, name rules and reviews. The evidence catalog stores derived projections, aliases, embeddings and receipts. Rust indexes the active claims. A change to a projection that affects already indexed records requires invalidating the derived catalog, usually by updating the scope fingerprint. Preserve existing claim IDs and resolution semantics whenever possible. Document any intentional re-review.

## Verify the boundary

Run `make check` with the Rust toolchain active. Exercise a temporary database under at least two time zones for civil dates. [MemoryModuleAdapterTests](../Tests/DaymarkCoreTests/MemoryModuleAdapterTests.swift) covers the following checks.

- Observe zero records before opting in. Disable and re-enable the module. Verify that originals survive and that excluded items stay out.
- Change a value and verify both the new quotation and rejection of the old citation. Inspect the exact location, title, source key, method and trust.
- Rename a parent, then exclude it. Check name suggestions, global results and the same project. Another project must never receive the source.
- Check mixed assignments and sensitive fields using distinctive synthetic values. Look for leaks in the exported claims as well as visible quotes.
- Rebuild from originals and repeat the test. For new private types also check stored vector neighbors, graph traversal, older receipts, CLI, MCP and a pending agent request.

For native previews use the isolated fixtures in [MemoryFixture.swift](../Sources/Daymark/Platform/MemoryFixture.swift). Keep fixtures out of new personal workspaces. The [engine guide](MemoryEngine.md) explains the wire format. The [agent guide](AgentMemory.md) covers destination and project grants.
