//! A snapshot plus immutable, independently indexed journal frames. The
//! overlay names only rows obscured by later transactions. Building it
//! requires no scan of all text or vectors in the base snapshot.
use crate::disk::{Frame, Posting, Row, Triple};
use crate::{CORRUPT, Result, Stats};
use std::collections::{HashMap, HashSet};

#[derive(Clone, Copy, Debug, Hash, PartialEq, Eq, PartialOrd, Ord)]
pub(crate) struct Pos {
    pub block: usize,
    pub ordinal: u32,
}

#[derive(Default)]
pub(crate) struct Mask {
    bits: Vec<u64>,
    dirty: HashSet<u32>,
}

impl Mask {
    #[inline]
    pub fn visible(&self, i: u32) -> bool {
        self.bits.is_empty() || self.bits[i as usize / 64] & (1 << (i % 64)) == 0
    }
    /// Never let an obsolete vector influence the choice of inverted files.
    /// Search the affected project in this frame exactly until compaction.
    pub fn exact(&self, project: u32) -> bool {
        self.dirty.contains(&project)
    }
    fn suppress(&mut self, ordinal: u32, block: &Frame<'_>) {
        if self.bits.is_empty() {
            self.bits.resize(block.edges.len().div_ceil(64), 0);
        }
        self.bits[ordinal as usize / 64] |= 1 << (ordinal % 64);
        let edge = &block.edges[ordinal as usize];
        if edge.vectors.count > 0 {
            self.dirty.insert(edge.project);
        }
    }
}

#[derive(Default, Clone, Copy)]
pub(crate) struct Counts {
    pub edges: u64,
    pub tokens: u64,
}

#[derive(Default)]
pub(crate) struct Visibility {
    pub stats: Stats,
    masks: Vec<Mask>,
    all: Counts,
    projects: HashMap<String, Counts>,
}

impl Visibility {
    pub fn derive(frames: &[Frame<'_>]) -> Result<Self> {
        let mut live = Self::default();
        let Some(base) = frames.first() else {
            return Ok(live);
        };
        live.stats.nodes = base.nodes.len() as u64;
        live.stats.segments = frames.len();
        let mut latest: HashMap<&str, Option<Pos>> = HashMap::new();
        let mut degrees = HashMap::<&str, i64>::new();
        for (block, f) in frames.iter().enumerate() {
            if f.generation <= live.stats.generation
                || live.stats.dimensions != 0 && live.stats.dimensions != f.width
            {
                return Err(CORRUPT);
            }
            live.stats.generation = f.generation;
            live.stats.dimensions = f.width;
            live.stats.vectors += f.owners.len() as u64;
            live.masks.push(Mask::default());
            for project in f.projects {
                let name = f.name(project.name);
                let counts = live.projects.entry(name.to_string()).or_default();
                counts.edges += project.edges;
                counts.tokens += project.tokens;
                live.all.edges += project.edges;
                live.all.tokens += project.tokens;
            }
            if block == 0 {
                if !f.removed.is_empty() {
                    return Err(CORRUPT);
                }
                continue;
            }
            let tombstones = f.removed.iter().map(|s| (f.name(*s), None));
            let upserts = f.edges.iter().enumerate().map(|(i, e)| {
                (
                    f.name(e.id),
                    Some(Pos {
                        block,
                        ordinal: i as u32,
                    }),
                )
            });
            for (id, replace) in tombstones.chain(upserts) {
                let prior = latest
                    .insert(id, replace)
                    .unwrap_or_else(|| base.edge(id).map(|ordinal| Pos { block: 0, ordinal }));
                if let Some(old) = prior {
                    let bytes = &frames[old.block];
                    let e = &bytes.edges[old.ordinal as usize];
                    live.masks[old.block].suppress(old.ordinal, bytes);
                    live.stats.vectors -= u64::from(e.vectors.count);
                    let project = bytes.name(bytes.projects[e.project as usize].name);
                    let counters = live.projects.get_mut(project).ok_or(CORRUPT)?;
                    counters.edges -= 1;
                    counters.tokens -= u64::from(e.terms());
                    live.all.edges -= 1;
                    live.all.tokens -= u64::from(e.terms());
                    bump(&mut degrees, bytes, e, -1);
                }
                if let Some(new) = replace {
                    bump(&mut degrees, f, &f.edges[new.ordinal as usize], 1);
                }
            }
        }
        // Only touched nodes may have appeared or disappeared. Read their
        // old degrees from the compact row headers by binary search.
        for (name, delta) in degrees {
            if delta == 0 {
                continue;
            }
            let old = base
                .node(name)
                .map_or(0, |n| i64::from(base.nodes[n as usize].items.count));
            if old + delta < 0 {
                return Err(CORRUPT);
            }
            if old == 0 {
                live.stats.nodes += 1;
            }
            if old + delta == 0 {
                live.stats.nodes -= 1;
            }
        }
        live.stats.edges = live.all.edges;
        Ok(live)
    }
}

fn bump<'a>(degrees: &mut HashMap<&'a str, i64>, bytes: &Frame<'a>, e: &Triple, delta: i64) {
    let mut add = |v: u32| {
        *degrees
            .entry(bytes.name(bytes.nodes[v as usize].name))
            .or_default() += delta
    };
    add(e.subject);
    if e.object != e.subject {
        add(e.object);
    }
}

pub(crate) struct View<'a> {
    pub frames: Vec<Frame<'a>>,
    pub live: &'a Visibility,
}

impl<'a> View<'a> {
    pub fn visible(&self, pos: Pos) -> bool {
        self.live.masks[pos.block].visible(pos.ordinal)
    }

    pub fn position(&self, id: &str) -> Option<Pos> {
        self.frames
            .iter()
            .enumerate()
            .rev()
            .find_map(|(block, frame)| {
                let ordinal = frame.edge(id)?;
                self.live.masks[block]
                    .visible(ordinal)
                    .then_some(Pos { block, ordinal })
            })
    }

    pub fn rows_from(&self, first: usize) -> Vec<Row<'a>> {
        let maximum = self.frames[first..].iter().map(|f| f.edges.len()).sum();
        let mut rows = Vec::with_capacity((self.live.stats.edges as usize).min(maximum));
        for (frame, mask) in self.frames.iter().zip(&self.live.masks).skip(first) {
            rows.extend(
                (0..frame.edges.len() as u32)
                    .filter(|&i| mask.visible(i))
                    .map(|i| frame.row(i)),
            );
        }
        rows
    }

    /// Resolve project exclusions once per request. Irrelevant frames never
    /// appear in the query object, including for graph and ANN traversal.
    pub fn scope(&self, project: &str) -> Scope<'_> {
        let counts = if project.is_empty() {
            self.live.all
        } else {
            self.live.projects.get(project).copied().unwrap_or_default()
        };
        let parts = self
            .frames
            .iter()
            .zip(&self.live.masks)
            .filter_map(|(frame, mask)| {
                let project = if project.is_empty() {
                    None
                } else {
                    Some(frame.project(project)?)
                };
                Some(Part {
                    frame,
                    mask,
                    project,
                })
            })
            .collect();
        Scope { parts, counts }
    }
}

pub(crate) struct Part<'a> {
    pub frame: &'a Frame<'a>,
    pub mask: &'a Mask,
    pub project: Option<u32>,
}

impl<'a> Part<'a> {
    /// Both adjacency rows and lexical posting lists are ordered by local
    /// project ID then edge ID. No other project's edges are scored.
    fn range<T>(&self, input: &'a [T], edge: impl Fn(&T) -> u32) -> &'a [T] {
        let Some(id) = self.project else {
            return input;
        };
        let slot = |item: &T| self.frame.edges[edge(item) as usize].project;
        let start = input.partition_point(|v| slot(v) < id);
        let end = input.partition_point(|v| slot(v) <= id);
        &input[start..end]
    }

    pub fn postings(&self, term: &str) -> &'a [Posting] {
        let values = self.frame.postings(term);
        self.range(values, |p| p.edge)
    }
}

pub(crate) struct Scope<'a> {
    pub parts: Vec<Part<'a>>,
    pub counts: Counts,
}

impl<'a> Scope<'a> {
    #[inline]
    pub fn id(&self, pos: Pos) -> &'a str {
        let bytes = self.parts[pos.block].frame;
        bytes.name(bytes.edges[pos.ordinal as usize].id)
    }

    pub fn seeds(&self, pos: Pos) -> (&'a str, Option<&'a str>) {
        let bytes = self.parts[pos.block].frame;
        let edge = &bytes.edges[pos.ordinal as usize];
        let key = |v: u32| bytes.name(bytes.nodes[v as usize].name);
        (
            key(edge.subject),
            (!edge.value_object()).then(|| key(edge.object)),
        )
    }

    pub fn find(&self, id: &str) -> Option<Pos> {
        self.parts.iter().enumerate().rev().find_map(|(block, p)| {
            let ordinal = p.frame.edge(id)?;
            let local = p
                .project
                .is_none_or(|id| id == p.frame.edges[ordinal as usize].project);
            (local && p.mask.visible(ordinal)).then_some(Pos { block, ordinal })
        })
    }

    /// Compute a bounded document frequency for an entity. A popular
    /// project name should be a weaker clue than a specific document.
    /// The visible subset, including removals, defines the degree.
    pub fn degree(&self, node: &str, cap: usize) -> usize {
        let mut degree = 0;
        for part in &self.parts {
            let f = part.frame;
            let Some(k) = f.node(node) else {
                continue;
            };
            let row = &f.adjacent[f.nodes[k as usize].items.range()];
            let local = part.range(row, |i| *i);
            degree += if part.mask.bits.is_empty() {
                local.len()
            } else {
                local
                    .iter()
                    .filter(|&&i| part.mask.visible(i))
                    .take(cap - degree)
                    .count()
            };
            if degree >= cap {
                return cap;
            }
        }
        degree
    }

    /// Visit visible edges in either direction. A false callback stops
    /// immediately, even at a very high degree hub. The third argument
    /// tells the visitor if the opposite endpoint is a literal value.
    pub fn around(&self, node: &str, mut visit: impl FnMut(Pos, &'a str, bool) -> bool) -> bool {
        for (block, part) in self.parts.iter().enumerate() {
            let f = part.frame;
            let Some(k) = f.node(node) else {
                continue;
            };
            let row = &f.adjacent[f.nodes[k as usize].items.range()];
            for &ordinal in part.range(row, |i| *i) {
                if !part.mask.visible(ordinal) {
                    continue;
                }
                let edge = &f.edges[ordinal as usize];
                let other = if edge.subject == k {
                    edge.object
                } else {
                    edge.subject
                };
                let literal = edge.subject == k && edge.value_object();
                if !visit(
                    Pos { block, ordinal },
                    f.name(f.nodes[other as usize].name),
                    literal,
                ) {
                    return false;
                }
            }
        }
        true
    }
}
