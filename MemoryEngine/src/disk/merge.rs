//! Build a replacement snapshot directly from the sorted, verified columns.
//! No source arena is copied wholesale. Only strings referenced by a live
//! edge or posting enter the new file, including dictionary entries.
#[cfg(test)]
mod tests;

use super::{Build, Cell, Embeddings, Frame, Posting, Project, Slot, Span, Triple, intern, narrow};
use crate::ann::Matrix;
use crate::disk::Kind;
use crate::view::{Pos, View, Visibility};
use crate::{CORRUPT, LARGE, Result, lexical};
use std::cmp::Reverse;
use std::collections::BinaryHeap;

// A frame has fewer than 2^31 edges and at most two nodes per edge.
const OMIT: u32 = u32::MAX;

/// Each source array is sorted and unique by name. Emit equal keys together
/// with their source ordinals. Keep at most one cursor per input frame.
fn groups<'a, T: 'a>(
    frames: &[Frame<'a>],
    items: impl Fn(&Frame<'a>) -> &'a [T],
    key: impl Fn(&T) -> Span,
    mut emit: impl FnMut(&'a str, &[Pos]) -> Result<()>,
) -> Result<()> {
    let mut pending = BinaryHeap::with_capacity(frames.len());
    let mut group = Vec::with_capacity(frames.len());
    for (block, frame) in frames.iter().enumerate() {
        if let Some(first) = items(frame).first() {
            pending.push(Reverse((frame.name(key(first)), Pos { block, ordinal: 0 })));
        }
    }
    while let Some(Reverse((name, pos))) = pending.pop() {
        group.push(pos);
        let frame = &frames[pos.block];
        let ordinal = pos.ordinal.checked_add(1).ok_or(LARGE)?;
        if let Some(next) = items(frame).get(ordinal as usize) {
            pending.push(Reverse((frame.name(key(next)), Pos { ordinal, ..pos })));
        }
        if pending
            .peek()
            .is_none_or(|Reverse((next, _))| *next != name)
        {
            emit(name, &group)?;
            group.clear();
        }
    }
    Ok(())
}

/// Dictionaries are marked during the live-row scan. The second pass
/// translates marked entries to their ordinals in the replacement frame.
struct Remap {
    nodes: Vec<u32>,
    predicates: Vec<u32>,
    projects: Vec<u32>,
    edges: Vec<u32>,
}

impl Remap {
    fn mark(view: &View<'_>, block: usize) -> Self {
        let frame = &view.frames[block];
        let mut map = Self {
            nodes: vec![OMIT; frame.nodes.len()],
            predicates: vec![OMIT; frame.predicates.len()],
            projects: vec![OMIT; frame.projects.len()],
            edges: vec![OMIT; frame.edges.len()],
        };
        for (index, edge) in frame.edges.iter().enumerate() {
            if view.visible(Pos {
                block,
                ordinal: index as u32,
            }) {
                map.edges[index] = 0;
                map.nodes[edge.subject as usize] = 0;
                map.nodes[edge.object as usize] = 0;
                map.predicates[edge.predicate as usize] = 0;
                map.projects[edge.project as usize] = 0;
            }
        }
        map
    }
}

fn assign(
    maps: &mut [Remap],
    group: &[Pos],
    table: impl Fn(&mut Remap) -> &mut [u32],
    index: usize,
) -> Result<bool> {
    let id = narrow(index)?;
    let mut used = false;
    for pos in group {
        let entry = &mut table(&mut maps[pos.block])[pos.ordinal as usize];
        if *entry != OMIT {
            *entry = id;
            used = true;
        }
    }
    Ok(used)
}

impl Build {
    /// Automatic compaction during apply also folds in this uncommitted
    /// delta. Treat it as one more input under the same visibility rules.
    /// No temporary journal record or intermediate generation is installed.
    pub(crate) fn compact_with<'a>(
        &'a self,
        mut frames: Vec<Frame<'a>>,
        generation: u64,
    ) -> Result<Self> {
        let width = self.width as usize;
        frames.push(Frame {
            generation,
            width: self.width,
            kind: Kind::Delta,
            blob: &self.blob,
            edges: &self.edges,
            nodes: &self.nodes,
            adjacent: &self.adjacent,
            predicates: &self.predicates,
            projects: &self.projects,
            terms: &self.terms,
            postings: &self.postings,
            vectors: Matrix {
                values: &self.vectors,
                width,
            },
            owners: &self.owners,
            centers: Matrix {
                values: &self.ann.centers,
                width,
            },
            cells: &self.ann.cells,
            members: &self.ann.members,
            removed: &self.removed,
        });
        let live = Visibility::derive(&frames)?;
        Self::compact(&View {
            frames,
            live: &live,
        })
    }

    pub(crate) fn compact(view: &View<'_>) -> Result<Self> {
        let stats = &view.live.stats;
        let frames = &view.frames;
        if frames
            .iter()
            .any(|f| !f.edges.is_empty() && !f.blob.starts_with(lexical::TAG))
        {
            // Earlier analyzers can have a different term set and length.
            // Never combine their postings with those of the current engine.
            let mut rows = view.rows_from(0);
            rows.sort_unstable_by(|a, b| a.id.cmp(b.id));
            return Self::from_rows(stats.dimensions, &rows, &[]);
        }
        let count = stats.edges as usize;
        if count > u32::MAX as usize / 2 {
            return Err(LARGE);
        }
        let physical: usize = frames.iter().map(|f| f.edges.len()).sum();
        let omitted = physical.checked_sub(count).ok_or(CORRUPT)?;
        if stats.nodes > 2 * stats.edges
            || stats.vectors > frames.iter().map(|f| f.owners.len() as u64).sum::<u64>()
        {
            return Err(CORRUPT);
        }
        let mut data = Self::new(stats.dimensions, count);
        if count == 0 {
            return Ok(data);
        }
        data.nodes
            .try_reserve_exact(stats.nodes as usize)
            .map_err(|_| LARGE)?;
        let vectors = stats.vectors as usize;
        data.owners.try_reserve_exact(vectors).map_err(|_| LARGE)?;
        data.vectors
            .try_reserve_exact(
                vectors
                    .checked_mul(stats.dimensions as usize)
                    .ok_or(LARGE)?,
            )
            .map_err(|_| LARGE)?;
        // Small edits leave an almost full snapshot. Avoid reallocating
        // these large contiguous columns while copying their live entries.
        if omitted <= count / 8 {
            data.blob
                .try_reserve_exact(frames.iter().map(|f| f.blob.len()).sum())
                .map_err(|_| LARGE)?;
            data.postings
                .try_reserve_exact(frames.iter().map(|f| f.postings.len()).sum())
                .map_err(|_| LARGE)?;
            data.terms
                .try_reserve_exact(frames.iter().map(|f| f.terms.len()).sum())
                .map_err(|_| LARGE)?;
        }
        let mut maps: Vec<_> = (0..frames.len()).map(|i| Remap::mark(view, i)).collect();
        groups(
            frames,
            |f| f.nodes,
            |n| n.name,
            |name, group| {
                if assign(&mut maps, group, |m| &mut m.nodes, data.nodes.len())? {
                    data.nodes.push(Slot {
                        name: intern(&mut data.blob, name)?,
                        ..Slot::default()
                    });
                }
                Ok(())
            },
        )?;
        groups(
            frames,
            |f| f.predicates,
            |p| *p,
            |name, group| {
                if assign(
                    &mut maps,
                    group,
                    |m| &mut m.predicates,
                    data.predicates.len(),
                )? {
                    data.predicates.push(intern(&mut data.blob, name)?);
                }
                Ok(())
            },
        )?;
        groups(
            frames,
            |f| f.projects,
            |p| p.name,
            |name, group| {
                if assign(&mut maps, group, |m| &mut m.projects, data.projects.len())? {
                    data.projects.push(Project {
                        name: intern(&mut data.blob, name)?,
                        ..Project::default()
                    });
                }
                Ok(())
            },
        )?;

        let mut project_vectors = vec![Vec::new(); data.projects.len()];
        groups(
            frames,
            |f| f.edges,
            |e| e.id,
            |id, group| {
                let mut live = group
                    .iter()
                    .filter(|p| maps[p.block].edges[p.ordinal as usize] != OMIT);
                let Some(pos) = live.next() else {
                    return Ok(());
                };
                if live.next().is_some() {
                    return Err(CORRUPT);
                }
                let frame = &frames[pos.block];
                let map = &mut maps[pos.block];
                let previous = frame.edges[pos.ordinal as usize];
                map.edges[pos.ordinal as usize] = narrow(data.edges.len())?;
                let edge = Triple {
                    subject: map.nodes[previous.subject as usize],
                    object: map.nodes[previous.object as usize],
                    project: map.projects[previous.project as usize],
                    predicate: map.predicates[previous.predicate as usize],
                    ..previous
                };
                let fields = previous.vectors.range();
                let width = frame.width as usize;
                let values = &frame.vectors.values[fields.start * width..fields.end * width];
                data.push_edge(
                    edge,
                    id,
                    frame.name(previous.text),
                    Embeddings::Mapped(values),
                    &mut project_vectors,
                )
            },
        )?;
        if data.edges.len() != count
            || data.owners.len() as u64 != stats.vectors
            || data.nodes.len() as u64 != stats.nodes
        {
            return Err(CORRUPT);
        }
        data.connect()?;
        data.merge_postings(frames, &maps)?;
        // Build cells from the new owners. A retired vector must never
        // influence the search through a copied centroid.
        data.partition(project_vectors);
        Ok(data)
    }

    fn merge_postings(&mut self, frames: &[Frame<'_>], maps: &[Remap]) -> Result<()> {
        let mut tail = Vec::new();
        groups(
            frames,
            |f| f.terms,
            |t| t.name,
            |term, group| {
                let start = self.postings.len();
                let mut first = 0;
                for pos in group {
                    let frame = &frames[pos.block];
                    let items = frame.terms[pos.ordinal as usize].items.range();
                    let ids = &maps[pos.block].edges;
                    let previous = self.postings.len();
                    for p in &frame.postings[items] {
                        let id = ids[p.edge as usize];
                        if id != OMIT {
                            self.postings.push(Posting {
                                edge: id,
                                frequency: p.frequency,
                            });
                        }
                    }
                    if previous == start {
                        first = self.postings.len() - start;
                    }
                }
                // A term whose last occurrence disappeared must also lose
                // its dictionary key. Never retain old text in a zero-hit row.
                if first == 0 {
                    return Ok(());
                }
                narrow(self.postings.len())?;
                let entries = &mut self.postings[start..];
                // Translation is monotone for both project and edge ordinals.
                // Only terms with surviving rows in several frames can interleave.
                if first < entries.len() {
                    let key = |p: &Posting| (self.edges[p.edge as usize].project, p.edge);
                    if entries.len() - first <= first / 16 {
                        // A few edits can change postings for common words in
                        // every record. Locate each insertion in the untouched
                        // sorted prefix and shift each affected range once.
                        tail.clear();
                        tail.extend_from_slice(&entries[first..]);
                        tail.sort_unstable_by_key(key);
                        for (i, item) in tail.iter().enumerate().rev() {
                            let target = key(item);
                            let at = entries[..first].partition_point(|p| key(p) < target);
                            entries.copy_within(at..first, at + i + 1);
                            entries[at + i] = *item;
                            first = at;
                        }
                    } else {
                        entries.sort_by_key(key);
                    }
                }
                self.terms.push(Slot {
                    name: intern(&mut self.blob, term)?,
                    items: Cell {
                        begin: narrow(start)?,
                        count: narrow(entries.len())?,
                    },
                });
                Ok(())
            },
        )
    }
}
