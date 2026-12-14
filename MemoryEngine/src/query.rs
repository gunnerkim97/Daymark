//! Project-scoped query operations over the visible subset of mmap rows.
//! The Rust result is a candidate list. Temporal validity, source reliability,
//! review state and the final context budget are policy decisions in Swift.
use crate::view::{Pos, Scope, View};
use crate::{CORRUPT, DIMENSION, Error, Hit, Operation, Output, Result, ann, lexical};
use std::collections::{HashMap, HashSet, VecDeque};

pub(crate) fn read(view: &View<'_>, op: Operation) -> Result<Output> {
    match op {
        Operation::Stats {} => Ok(Output::Stats(view.live.stats.clone())),
        Operation::Search {
            query,
            vector,
            seeds,
            project,
            hops,
            limit,
        } => {
            let scope = view.scope(&project);
            let width = view.live.stats.dimensions as usize;
            if !vector.is_empty() && width != 0 && width != vector.len() {
                return Err(DIMENSION);
            }
            let hits = hybrid(&scope, &query, &vector, &seeds, hops, limit);
            Ok(Output::Hits { hits })
        }
        Operation::Project { fields, project } => Ok(Output::Projection(crate::projection::build(
            &view.scope(&project),
            fields,
        ))),
        Operation::Examples {
            toward,
            away,
            project,
        } => examples(&view.scope(&project), toward, away),
        Operation::Neighbors { id, limit, project } => {
            let scope = view.scope(&project);
            Ok(Output::Hits {
                hits: neighbors(&scope, &id, limit),
            })
        }
        Operation::Path {
            start,
            end,
            hops,
            project,
            forward_only,
            exclude,
        } => {
            let scope = view.scope(&project);
            let skip = exclude.iter().map(String::as_str).collect();
            Ok(Output::Path {
                path: path(&scope, &start, &end, hops, forward_only, &skip)?,
            })
        }
        _ => Err(CORRUPT),
    }
}

type Ranked = Vec<(Pos, f64)>;
const SCORE_BATCH: usize = 8192;

/// Break ties by stable relationship ID, independent of segment boundaries.
fn top(scope: &Scope<'_>, mut items: Ranked, limit: usize) -> Ranked {
    let compare = |a: &(Pos, f64), b: &(Pos, f64)| {
        b.1.total_cmp(&a.1).then_with(|| {
            if a.0.block == b.0.block {
                // Within a frame rows are sorted by stable ID.
                a.0.ordinal.cmp(&b.0.ordinal)
            } else {
                scope.id(a.0).cmp(scope.id(b.0))
            }
        })
    };
    if items.len() > limit {
        items.select_nth_unstable_by(limit, compare);
        items.truncate(limit);
    }
    items.sort_unstable_by(compare);
    items
}

fn lexical_search(scope: &Scope<'_>, query: &str, limit: usize) -> Ranked {
    if scope.counts.edges == 0 {
        return Vec::new();
    }
    let words = lexical::query_terms(query);
    // Resolve postings once. Statistics must include only live, matching
    // project rows. A deletion must not continue to influence IDF.
    let mut lists = Vec::new();
    for term in &words {
        let blocks: Vec<_> = scope.parts.iter().map(|part| part.postings(term)).collect();
        let df = scope
            .parts
            .iter()
            .zip(&blocks)
            .map(|(part, postings)| {
                postings
                    .iter()
                    .filter(|p| part.mask.visible(p.edge))
                    .count()
            })
            .sum::<usize>();
        if df == 0 {
            continue;
        }
        let weight = lexical::Weight::new(scope.counts.edges, scope.counts.tokens, df);
        lists.push((blocks, weight));
    }
    let mut found = Vec::new();
    for (block, part) in scope.parts.iter().enumerate() {
        let n: usize = lists.iter().map(|(blocks, _)| blocks[block].len()).sum();
        if n == 0 {
            continue;
        }
        let total = part.frame.edges.len();
        // A rare phrase should not initialize a million score slots. For
        // dense queries a contiguous accumulator is considerably cheaper.
        let dense = n > total / 16;
        let mut scores = if dense { vec![0.0; total] } else { Vec::new() };
        let mut sparse = HashMap::new();
        for (slices, weight) in &lists {
            for p in slices[block] {
                if !part.mask.visible(p.edge) {
                    continue;
                }
                let i = p.edge as usize;
                let value = weight.score(p.frequency, part.frame.edges[i].terms());
                if dense {
                    scores[i] += value;
                } else {
                    *sparse.entry(p.edge).or_insert(0.0) += value;
                }
            }
        }
        // Each visible (frame,ordinal) now has its final score. Bound
        // ranking scratch space even for a word present in every document.
        let mut save = |ordinal, score| {
            found.push((Pos { block, ordinal }, score));
            if found.len() >= SCORE_BATCH {
                found = top(scope, std::mem::take(&mut found), limit);
            }
        };
        if dense {
            for (i, score) in scores.into_iter().enumerate() {
                if score > 0. {
                    save(i as u32, score);
                }
            }
        } else {
            for (ordinal, score) in sparse {
                save(ordinal, score);
            }
        }
    }
    top(scope, found, limit)
}

fn semantic_search(
    scope: &Scope<'_>,
    queries: &[&[f32]],
    exclude: Option<Pos>,
    limit: usize,
) -> Ranked {
    if queries.is_empty() {
        return Vec::new();
    }
    let reserve = limit * 2;
    let mut best: HashMap<Pos, f32> = HashMap::new();
    for (block, part) in scope.parts.iter().enumerate() {
        let f = part.frame;
        if f.owners.is_empty() {
            continue;
        }
        let projects = part
            .project
            .map_or(0..f.projects.len(), |p| p as usize..p as usize + 1);
        for index in projects {
            let partition = f.projects[index].cells;
            if partition.count == 0 {
                continue;
            }
            for &query in queries {
                let probes = ann::candidates(
                    partition,
                    f.centers,
                    query,
                    limit,
                    part.mask.exact(index as u32),
                );
                for cell in probes {
                    for &vector in &f.members[f.cells[cell as usize].range()] {
                        let ordinal = f.owners[vector as usize];
                        let pos = Pos { block, ordinal };
                        if Some(pos) == exclude || !part.mask.visible(ordinal) {
                            continue;
                        }
                        let s = ann::cosine(query, f.vectors.at(vector));
                        if exclude.is_none() && s <= 0.0 {
                            continue;
                        }
                        best.entry(pos).and_modify(|v| *v = v.max(s)).or_insert(s);
                        if best.len() >= SCORE_BATCH {
                            // Later vectors can raise a relationship's
                            // maximum, never lower it. A discarded item
                            // can therefore reenter if a later field wins.
                            let block = best.drain().map(|(p, v)| (p, f64::from(v))).collect();
                            best.extend(
                                top(scope, block, reserve)
                                    .into_iter()
                                    .map(|(p, v)| (p, v as f32)),
                            );
                        }
                    }
                }
            }
        }
    }
    let found = best.into_iter().map(|(p, v)| (p, f64::from(v))).collect();
    // Candidate discovery is approximate. A shortlisted relationship may
    // have a better supporting field in a cell we never probed. Verify all
    // pairs before exposing an individual cosine or ranking a neighbor.
    let mut shortlist = top(scope, found, reserve);
    let mut changed = false;
    for (p, value) in &mut shortlist {
        let f = scope.parts[p.block].frame;
        let fields = f.edges[p.ordinal as usize].vectors;
        if queries.len() == 1 && fields.count == 1 {
            continue;
        }
        for q in queries {
            for i in fields.range() {
                let score = f64::from(ann::cosine(q, f.vectors.at(i as u32)));
                if score > *value {
                    *value = score;
                    changed = true;
                }
            }
        }
    }
    if changed {
        top(scope, shortlist, limit)
    } else {
        shortlist.truncate(limit);
        shortlist
    }
}

/// Discover comparable fields across the selected project. Include neighbors
/// of A and of the normalized direction A - 0.5 B. Candidate generation can
/// be approximate, but scores are direct comparisons against each field.
/// The caller resolves the exact phrase slot through its authorized catalog.
fn examples(scope: &Scope<'_>, toward: crate::Field, away: crate::Field) -> Result<Output> {
    let fetch = |field: &crate::Field| {
        let pos = scope.find(&field.id)?;
        let frame = scope.parts[pos.block].frame;
        let edge = &frame.edges[pos.ordinal as usize];
        let index = edge.vectors.range().nth(field.slot)?;
        Some((pos, frame.vectors.at(index as u32)))
    };
    let (Some((origin, a)), Some((other, b))) = (fetch(&toward), fetch(&away)) else {
        return Ok(Output::Examples {
            agreement: None,
            candidates: Vec::new(),
        });
    };
    if a.len() != b.len() || a.is_empty() {
        return Err(DIMENSION);
    }
    let mut direction: Vec<f32> = a.iter().zip(b).map(|(x, y)| x - 0.5 * y).collect();
    ann::normalize(&mut direction)?;
    let mut selected = Vec::new();
    let mut visited = HashSet::from([origin, other]);
    for q in [a, direction.as_slice()] {
        for (pos, _) in semantic_search(scope, &[q], Some(origin), 101) {
            if visited.insert(pos) {
                let frame = scope.parts[pos.block].frame;
                let edge = &frame.edges[pos.ordinal as usize];
                let scores = edge
                    .vectors
                    .range()
                    .map(|i| {
                        let x = frame.vectors.at(i as u32);
                        [ann::cosine(a, x), ann::cosine(b, x)]
                    })
                    .collect();
                selected.push(crate::Example {
                    id: scope.id(pos).to_owned(),
                    scores,
                });
            }
        }
    }
    Ok(Output::Examples {
        agreement: Some(ann::cosine(a, b)),
        candidates: selected,
    })
}

fn neighbors(scope: &Scope<'_>, id: &str, limit: usize) -> Vec<Hit> {
    let Some(origin) = scope.find(id) else {
        return Vec::new();
    };
    let f = scope.parts[origin.block].frame;
    let list = f.edges[origin.ordinal as usize].vectors;
    let queries: Vec<_> = list.range().map(|i| f.vectors.at(i as u32)).collect();
    semantic_search(scope, &queries, Some(origin), limit)
        .into_iter()
        .map(|(p, score)| Hit {
            id: scope.id(p).to_owned(),
            score,
            semantic: score,
            ..Hit::default()
        })
        .collect()
}

/// Ranks start at one. Scaling to [0,1] permits addition of bounded
/// activation without tying its units to raw BM25 or the collection size.
fn reciprocal(index: usize) -> f64 {
    21. / (21. + index as f64)
}

fn hybrid<'a>(
    scope: &Scope<'a>,
    query: &str,
    vector: &[f32],
    seeds: &'a [String],
    hops: usize,
    limit: usize,
) -> Vec<Hit> {
    let pool = (limit * 2).clamp(32, 512);
    let mut hits: HashMap<Pos, Hit> = HashMap::new();
    for (i, (p, value)) in lexical_search(scope, query, pool).into_iter().enumerate() {
        let hit = hits.entry(p).or_default();
        hit.lexical = value;
        hit.score += reciprocal(i);
    }
    if !vector.is_empty() {
        for (i, (p, value)) in semantic_search(scope, &[vector], None, pool)
            .into_iter()
            .enumerate()
        {
            let hit = hits.entry(p).or_default();
            hit.semantic = value;
            // Positive cosine gates the signal. A weak match at the front
            // of an empty semantic neighborhood cannot outvote a strong
            // literal match merely by winning its own list.
            hit.score += reciprocal(i) * (0.45 + 0.55 * value);
        }
    }
    if hops > 0 {
        let mut frontier: HashMap<&str, Signal> = seeds
            .iter()
            .map(|s| {
                (
                    s.as_str(),
                    Signal {
                        mass: 1.,
                        ..Signal::default()
                    },
                )
            })
            .collect();
        let direct = top(scope, hits.iter().map(|(p, h)| (*p, h.score)).collect(), 12);
        for (rank, (pos, score)) in direct.iter().enumerate() {
            let weight = 0.72 * score.min(1.) / (1. + rank as f64 * 0.18);
            let (s, o) = scope.seeds(*pos);
            for id in std::iter::once(s).chain(o) {
                frontier.entry(id).or_default().add(*pos, weight);
            }
        }
        let graph_only = query.trim().is_empty() && vector.is_empty();
        activate(scope, frontier, &mut hits, hops, limit, graph_only);
    }
    let positions = top(
        scope,
        hits.iter().map(|(p, h)| (*p, h.score)).collect(),
        limit,
    );
    positions
        .into_iter()
        .map(|(pos, _)| {
            let mut hit = hits.remove(&pos).unwrap();
            hit.id = scope.id(pos).to_owned();
            hit
        })
        .collect()
}

fn combine(dest: &mut f64, value: f64) {
    // Bounded additive support. Reaching a relationship from both ends
    // should help, but repeated cycles must not amplify it indefinitely.
    *dest += (1. - *dest) * value.clamp(0., 1.);
}

/// Track the strongest two independent sources at a frontier node so a
/// relationship is never its own corroborating neighbor. Explicit seeds
/// carry no source relationship and apply to every incident edge.
#[derive(Default, Copy, Clone)]
struct Signal {
    mass: f64,
    source: Option<Pos>,
    alternate: f64,
}

impl Signal {
    fn add(&mut self, pos: Pos, weight: f64) {
        if self.source == Some(pos) {
            return;
        }
        if weight > self.mass {
            self.alternate = self.mass;
            self.mass = weight;
            self.source = Some(pos);
        } else {
            self.alternate = self.alternate.max(weight);
        }
    }
    fn for_edge(self, pos: Pos) -> f64 {
        if self.source == Some(pos) {
            self.alternate
        } else {
            self.mass
        }
    }
}

fn activate<'a>(
    scope: &Scope<'a>,
    mut frontier: HashMap<&'a str, Signal>,
    hits: &mut HashMap<Pos, Hit>,
    hops: usize,
    limit: usize,
    graph_only: bool,
) {
    let mut seen = HashSet::new();
    let mut degrees = HashMap::new();
    let mut remaining = (limit * 160).max(24_000);
    let degree_cap = (limit * 4).max(1024);
    for depth in 1..=hops {
        if frontier.is_empty() || remaining == 0 {
            break;
        }
        let mut ranked: Vec<_> = frontier.drain().collect();
        ranked.sort_unstable_by(|a, b| b.1.mass.total_cmp(&a.1.mass).then(a.0.cmp(b.0)));
        ranked.truncate(512);
        seen.extend(ranked.iter().map(|v| v.0));
        for (source, signal) in ranked {
            if remaining == 0 {
                break;
            }
            let mut adj = Vec::new();
            scope.around(source, |p, other, literal| {
                adj.push((p, other, literal));
                remaining -= 1;
                remaining > 0 && adj.len() < degree_cap
            });
            if adj.is_empty() {
                continue;
            }
            let degree = adj.len() as f64;
            let attenuation = 1. / (1. + degree.log2() * 0.26);
            for (pos, other, literal) in adj {
                let strength = signal.for_edge(pos) * attenuation;
                if strength == 0. {
                    continue;
                }
                let hit = hits.entry(pos).or_insert_with(|| Hit {
                    hops: depth as u32,
                    ..Hit::default()
                });
                let rarity = if graph_only || literal {
                    1.
                } else {
                    *degrees.entry(other).or_insert_with(|| {
                        // A very common neighbor is a weaker clue. Degree
                        // is project-local. A deleted or excluded edge
                        // must not influence even this normalization.
                        let degree = scope.degree(other, 128).max(1) as f64;
                        1. / degree
                    })
                };
                if hit.hops == 0 || hit.hops == depth as u32 {
                    combine(&mut hit.graph, strength * rarity);
                }
                if !literal && depth < hops && !seen.contains(other) {
                    combine(
                        &mut frontier.entry(other).or_default().mass,
                        strength * 0.82 * rarity.sqrt(),
                    );
                }
            }
        }
    }
    for value in hits.values_mut() {
        if graph_only {
            // Preserve breadth-first ordering even at a popular hub.
            value.score = 1. / f64::from(value.hops.max(1)) + 0.05 * value.graph;
        } else {
            value.score += 0.72 * value.graph;
        }
    }
}

fn path<'a>(
    scope: &Scope<'a>,
    start: &'a str,
    end: &'a str,
    hops: usize,
    forward_only: bool,
    exclude: &HashSet<&str>,
) -> Result<Vec<String>> {
    if start == end {
        return Ok(vec![]);
    }
    let mut queue = VecDeque::from([(start, 0)]);
    let mut visited: HashMap<&str, (&str, Pos)> = HashMap::new();
    let mut work = 0usize;
    while let Some((node, depth)) = queue.pop_front() {
        if depth >= hops {
            break;
        }
        let mut found = false;
        scope.around(node, |edge, other, literal| {
            work += 1;
            if work > 2_000_000 {
                return false;
            }
            if (literal && other != end) || other == start || visited.contains_key(other) {
                return true;
            }
            // Filter before marking the endpoint. A parallel edge with the
            // right direction or a later, longer path may still be usable.
            if (forward_only && scope.seeds(edge).0 != node)
                || (!exclude.is_empty() && exclude.contains(scope.id(edge)))
            {
                return true;
            }
            visited.insert(other, (node, edge));
            if other == end {
                found = true;
                return false;
            }
            if depth + 1 < hops {
                queue.push_back((other, depth + 1));
            }
            true
        });
        if work > 2_000_000 {
            return Err(Error(
                "The route search reached its work limit. Choose a narrower project.",
            ));
        }
        if found {
            let mut at = end;
            let mut route = Vec::new();
            while at != start {
                let (parent, edge) = visited.get(at).ok_or(CORRUPT)?;
                route.push(scope.id(*edge).to_owned());
                at = parent;
            }
            route.reverse();
            return Ok(route);
        }
    }
    Ok(vec![])
}
