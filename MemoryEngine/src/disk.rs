//! Snapshot and journal use the same indexed frame. Every committed batch
//! is immediately searchable. Query-time data borrows from the mapped file.
//! All fields are little endian. Strings use byte lengths, never terminators.
#[cfg(not(target_endian = "little"))]
compile_error!("Daymark memory v1 requires a little-endian target.");

use crate::{
    CORRUPT, Edge, LARGE, Result,
    ann::{self, Cell, Matrix},
    lexical,
};
use bytemuck::{Pod, Zeroable, bytes_of, cast_slice};
use std::collections::HashMap;
use std::io::Write;

mod merge;

const MAGIC: [u8; 8] = *b"DMFRAME1";
const COMMIT: [u8; 8] = *b"DMDONE01";
const COLUMNS: usize = 14;
pub(crate) const MAX_FILE: u64 = 16 * 1024 * 1024 * 1024;

/// A folded log contains only changes newer than its base snapshot.
/// Store the distance from that generation with the header CRC, so
/// accepting a folded prefix never implies accepting arbitrary gaps.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Kind {
    Delta,
    Snapshot,
    Folded { base: u64 },
}

#[derive(Debug, Clone, Copy, Default, Pod, Zeroable)]
#[repr(C)]
struct Section {
    offset: u64,
    bytes: u64,
}

#[derive(Debug, Clone, Copy, Pod, Zeroable)]
#[repr(C)]
struct Header {
    magic: [u8; 8],
    size: u64,
    generation: u64,
    width: u32,
    kind: u32,
    columns: [Section; COLUMNS],
    distance: u32,
    crc: u32,
}

#[derive(Debug, Clone, Copy, Pod, Zeroable)]
#[repr(C)]
struct Footer {
    magic: [u8; 8],
    size: u64,
    generation: u64,
    crc: u32,
    reserved: u32,
}

#[derive(Debug, Clone, Copy, Default, Pod, Zeroable)]
#[repr(C)]
pub(crate) struct Span {
    offset: u32,
    length: u32,
}

#[derive(Debug, Clone, Copy, Default, Pod, Zeroable)]
#[repr(C)]
pub(crate) struct Slot {
    pub name: Span,
    pub items: Cell,
}

#[derive(Debug, Clone, Copy, Default, Pod, Zeroable)]
#[repr(C)]
pub(crate) struct Project {
    pub name: Span,
    pub cells: Cell,
    pub edges: u64,
    pub tokens: u64,
}

#[derive(Debug, Clone, Copy, Default, Pod, Zeroable)]
#[repr(C)]
pub(crate) struct Posting {
    pub edge: u32,
    pub frequency: u32,
}

#[derive(Debug, Clone, Copy, Default, Pod, Zeroable)]
#[repr(C)]
pub(crate) struct Triple {
    pub id: Span,
    pub subject: u32,
    pub predicate: u32,
    pub object: u32,
    pub project: u32,
    pub text: Span,
    length_and_flags: u32,
    pub vectors: Cell,
}

// The lexical analyzer accepts at most 128 KiB of text per edge.
// The high bit was always zero in earlier v1 frames. Preserve the existing
// 44-byte layout so a merge never needs to rewrite old snapshots first.
const VALUE_OBJECT: u32 = 1 << 31;

impl Triple {
    pub fn terms(&self) -> u32 {
        self.length_and_flags & !VALUE_OBJECT
    }
    pub fn value_object(&self) -> bool {
        self.length_and_flags & VALUE_OBJECT != 0
    }
}

// Byte size and offsets are independent of process address or pointer width.
const _: () = assert!(size_of::<Triple>() == 44);
const _: () = assert!(size_of::<Slot>() == 16);
const _: () = assert!(size_of::<Header>() == 264);

#[derive(Clone, Copy)]
pub(crate) enum Embeddings<'a> {
    Input(&'a [Vec<f32>]),
    Mapped(&'a [f32]),
}

/// Borrow text and existing normalized vectors during merges. Existing
/// relationships never make a round trip through application JSON.
pub(crate) struct Row<'a> {
    pub id: &'a str,
    pub subject: &'a str,
    pub predicate: &'a str,
    pub object: &'a str,
    pub object_is_value: bool,
    pub text: &'a str,
    pub project: &'a str,
    pub vectors: Embeddings<'a>,
}

impl<'a> From<&'a Edge> for Row<'a> {
    fn from(e: &'a Edge) -> Self {
        Self {
            id: &e.id,
            subject: &e.subject,
            predicate: &e.predicate,
            object: &e.object,
            object_is_value: e.object_is_value,
            text: &e.text,
            project: &e.project,
            vectors: Embeddings::Input(&e.vectors),
        }
    }
}

pub(crate) struct Frame<'a> {
    pub generation: u64,
    pub width: u32,
    pub kind: Kind,
    blob: &'a [u8],
    pub edges: &'a [Triple],
    pub nodes: &'a [Slot],
    pub adjacent: &'a [u32],
    predicates: &'a [Span],
    pub projects: &'a [Project],
    terms: &'a [Slot],
    postings: &'a [Posting],
    pub vectors: Matrix<'a>,
    pub owners: &'a [u32],
    pub centers: Matrix<'a>,
    pub cells: &'a [Cell],
    pub members: &'a [u32],
    pub removed: &'a [Span],
}

fn align(n: u64) -> u64 {
    (n + 7) & !7
}
fn header_crc(header: &Header) -> u32 {
    crc32fast::hash(&bytes_of(header)[..size_of::<Header>() - 4])
}

fn read_header(bytes: &[u8]) -> Result<&Header> {
    let header =
        bytemuck::try_from_bytes::<Header>(bytes.get(..size_of::<Header>()).ok_or(CORRUPT)?)
            .map_err(|_| CORRUPT)?;
    let min = (size_of::<Header>() + size_of::<Footer>()) as u64;
    if header.magic != MAGIC
        || header.width > 4096
        || header.kind > 2
        || (header.kind == 2) != (header.distance > 0)
        || u64::from(header.distance) >= header.generation
        || !(min..=MAX_FILE).contains(&header.size)
        || header.size % 8 != 0
        || header.generation == 0
        || header_crc(header) != header.crc
    {
        return Err(CORRUPT);
    }
    Ok(header)
}

/// A short suffix is an uncommitted write. A complete damaged transaction
/// must fail closed rather than rolling a removal back silently.
pub(crate) fn next_size(bytes: &[u8]) -> Result<Option<usize>> {
    if bytes.len() < size_of::<Header>() {
        return Ok(None);
    }
    let n = read_header(bytes)?.size as usize;
    Ok((n <= bytes.len()).then_some(n))
}

fn typed<T: Pod>(bytes: &[u8]) -> Result<&[T]> {
    bytemuck::try_cast_slice(bytes).map_err(|_| CORRUPT)
}

impl<'a> Frame<'a> {
    /// Full CRC on first mapping of a file version. Subsequent accesses use
    /// the verified mapping and borrow typed slices after checking bounds.
    pub fn read(data: &'a [u8], verify: bool) -> Result<Self> {
        let h = read_header(data)?;
        if h.size != data.len() as u64 {
            return Err(CORRUPT);
        }
        let payload_end = data.len() - size_of::<Footer>();
        let trailer =
            bytemuck::try_from_bytes::<Footer>(&data[payload_end..]).map_err(|_| CORRUPT)?;
        if trailer.magic != COMMIT
            || trailer.size != h.size
            || trailer.generation != h.generation
            || (verify && crc32fast::hash(&data[..payload_end]) != trailer.crc)
        {
            return Err(CORRUPT);
        }
        let mut next = size_of::<Header>() as u64;
        let mut sections: [&[u8]; COLUMNS] = [&[]; COLUMNS];
        for (target, column) in sections.iter_mut().zip(h.columns) {
            let end = next.checked_add(column.bytes).ok_or(CORRUPT)?;
            if column.offset != next || end > payload_end as u64 {
                return Err(CORRUPT);
            }
            *target = &data[next as usize..end as usize];
            next = align(end);
        }
        if next != payload_end as u64 {
            return Err(CORRUPT);
        }
        let [
            blob,
            edges,
            nodes,
            adjacent,
            predicates,
            projects,
            terms,
            postings,
            values,
            owners,
            centers,
            cells,
            members,
            removed,
        ] = sections;
        let width = h.width as usize;
        let frame = Self {
            generation: h.generation,
            width: h.width,
            kind: match h.kind {
                0 => Kind::Delta,
                1 => Kind::Snapshot,
                2 => Kind::Folded {
                    base: h.generation - u64::from(h.distance),
                },
                _ => return Err(CORRUPT),
            },
            blob,
            edges: typed(edges)?,
            nodes: typed(nodes)?,
            adjacent: typed(adjacent)?,
            predicates: typed(predicates)?,
            projects: typed(projects)?,
            terms: typed(terms)?,
            postings: typed(postings)?,
            vectors: Matrix {
                values: typed(values)?,
                width,
            },
            owners: typed(owners)?,
            centers: Matrix {
                values: typed(centers)?,
                width,
            },
            cells: typed(cells)?,
            members: typed(members)?,
            removed: typed(removed)?,
        };
        if frame.vectors.values.len() != frame.owners.len() * width
            || frame.centers.values.len() != frame.cells.len() * width
            || frame.members.len() != frame.owners.len()
            || (width == 0 && !frame.owners.is_empty())
            || (frame.kind == Kind::Snapshot && !frame.removed.is_empty())
        {
            return Err(CORRUPT);
        }
        Ok(frame)
    }

    #[inline]
    pub fn name(&self, span: Span) -> &'a str {
        let i = span.offset as usize;
        std::str::from_utf8(&self.blob[i..i + span.length as usize]).expect("verified Daymark text")
    }

    pub fn edge(&self, id: &str) -> Option<u32> {
        self.edges
            .binary_search_by(|e| self.name(e.id).cmp(id))
            .ok()
            .map(|v| v as u32)
    }
    pub fn node(&self, id: &str) -> Option<u32> {
        self.nodes
            .binary_search_by(|n| self.name(n.name).cmp(id))
            .ok()
            .map(|v| v as u32)
    }
    pub fn project(&self, id: &str) -> Option<u32> {
        self.projects
            .binary_search_by(|p| self.name(p.name).cmp(id))
            .ok()
            .map(|v| v as u32)
    }
    pub fn postings(&self, term: &str) -> &'a [Posting] {
        let Ok(i) = self.terms.binary_search_by(|t| self.name(t.name).cmp(term)) else {
            return &[];
        };
        &self.postings[self.terms[i].items.range()]
    }

    #[inline]
    pub fn row(&self, i: u32) -> Row<'a> {
        let edge = &self.edges[i as usize];
        let vectors = edge.vectors.range();
        let width = self.width as usize;
        Row {
            id: self.name(edge.id),
            subject: self.name(self.nodes[edge.subject as usize].name),
            predicate: self.name(self.predicates[edge.predicate as usize]),
            object: self.name(self.nodes[edge.object as usize].name),
            object_is_value: edge.value_object(),
            text: self.name(edge.text),
            project: self.name(self.projects[edge.project as usize].name),
            vectors: Embeddings::Mapped(
                &self.vectors.values[vectors.start * width..vectors.end * width],
            ),
        }
    }

    pub fn identical(&self, ordinal: u32, item: &Edge) -> bool {
        let row = self.row(ordinal);
        let Embeddings::Mapped(values) = row.vectors else {
            return false;
        };
        item.subject == row.subject
            && item.object == row.object
            && item.object_is_value == row.object_is_value
            && item.predicate == row.predicate
            && item.text == row.text
            && item.project == row.project
            && item.vectors.iter().flatten().eq(values.iter())
    }
}

#[derive(Default)]
pub(crate) struct Build {
    width: u32,
    blob: Vec<u8>,
    edges: Vec<Triple>,
    nodes: Vec<Slot>,
    adjacent: Vec<u32>,
    predicates: Vec<Span>,
    projects: Vec<Project>,
    terms: Vec<Slot>,
    postings: Vec<Posting>,
    vectors: Vec<f32>,
    owners: Vec<u32>,
    ann: ann::Builder,
    removed: Vec<Span>,
}

fn narrow(n: usize) -> Result<u32> {
    u32::try_from(n).map_err(|_| LARGE)
}
fn intern(blob: &mut Vec<u8>, value: &str) -> Result<Span> {
    let offset = narrow(blob.len())?;
    let length = narrow(value.len())?;
    offset.checked_add(length).ok_or(LARGE)?;
    blob.extend_from_slice(value.as_bytes());
    Ok(Span { offset, length })
}
fn dictionary<'a>(
    names: impl Iterator<Item = &'a str>,
    mut put: impl FnMut(&'a str) -> Result<()>,
) -> Result<HashMap<&'a str, u32>> {
    let mut keys: Vec<_> = names.collect();
    keys.sort_unstable();
    keys.dedup();
    let mut ids = HashMap::with_capacity(keys.len());
    for (i, name) in keys.into_iter().enumerate() {
        put(name)?;
        ids.insert(name, narrow(i)?);
    }
    Ok(ids)
}

impl Build {
    fn new(width: u32, count: usize) -> Self {
        // Every prior nonempty v1 arena starts with a nonempty node ID.
        // A zero-prefixed version thus cannot occur there. Existing readers
        // follow string offsets and safely ignore these unreferenced bytes.
        let blob = if count > 0 {
            lexical::TAG.to_vec()
        } else {
            Vec::new()
        };
        Self {
            width,
            blob,
            edges: Vec::with_capacity(count),
            ..Self::default()
        }
    }

    pub fn from_rows(width: u32, rows: &[Row<'_>], removed: &[&str]) -> Result<Self> {
        if rows.len() > u32::MAX as usize / 2 || rows.windows(2).any(|w| w[0].id >= w[1].id) {
            return Err(LARGE);
        }
        let mut data = Self::new(width, rows.len());
        let node_ids = dictionary(rows.iter().flat_map(|r| [r.subject, r.object]), |name| {
            data.nodes.push(Slot {
                name: intern(&mut data.blob, name)?,
                ..Slot::default()
            });
            Ok(())
        })?;
        let predicates = dictionary(rows.iter().map(|r| r.predicate), |name| {
            data.predicates.push(intern(&mut data.blob, name)?);
            Ok(())
        })?;
        let projects = dictionary(rows.iter().map(|r| r.project), |name| {
            data.projects.push(Project {
                name: intern(&mut data.blob, name)?,
                ..Project::default()
            });
            Ok(())
        })?;
        let mut project_vectors = vec![Vec::new(); data.projects.len()];
        let mut terms: HashMap<String, Vec<Posting>> = HashMap::new();

        for (ordinal, row) in rows.iter().enumerate() {
            let (bag, length) = lexical::frequencies([row.text, row.predicate]);
            if length >= VALUE_OBJECT {
                return Err(LARGE);
            }
            for (word, frequency) in bag {
                terms.entry(word).or_default().push(Posting {
                    edge: ordinal as u32,
                    frequency,
                });
            }
            let triple = Triple {
                subject: node_ids[row.subject],
                object: node_ids[row.object],
                predicate: predicates[row.predicate],
                project: projects[row.project],
                length_and_flags: length | if row.object_is_value { VALUE_OBJECT } else { 0 },
                ..Triple::default()
            };
            data.push_edge(triple, row.id, row.text, row.vectors, &mut project_vectors)?;
        }
        drop((node_ids, projects, predicates));
        for id in removed {
            data.removed.push(intern(&mut data.blob, id)?);
        }
        data.connect()?;
        data.invert(terms)?;
        data.partition(project_vectors);
        Ok(data)
    }

    // Both a freshly analyzed row and a verified posting-list merge use
    // these exact same routines to derive counts, vector IDs and cells.
    fn push_edge(
        &mut self,
        mut triple: Triple,
        id: &str,
        text: &str,
        fields: Embeddings<'_>,
        project_vectors: &mut [Vec<u32>],
    ) -> Result<()> {
        let project = triple.project as usize;
        self.projects[project].edges += 1;
        self.projects[project].tokens += u64::from(triple.terms());
        let begin = narrow(self.owners.len())?;
        let width = self.width as usize;
        let count = match fields {
            Embeddings::Input(vectors) => {
                for values in vectors {
                    if values.len() != width {
                        return Err(crate::DIMENSION);
                    }
                    self.vectors.extend_from_slice(values);
                }
                narrow(vectors.len())?
            }
            Embeddings::Mapped(values) => {
                self.vectors.extend_from_slice(values);
                if values.is_empty() {
                    0
                } else {
                    narrow(values.len().checked_div(width).ok_or(crate::DIMENSION)?)?
                }
            }
        };
        project_vectors[project].extend(begin..begin.checked_add(count).ok_or(LARGE)?);
        self.owners.extend(std::iter::repeat_n(
            narrow(self.edges.len())?,
            count as usize,
        ));
        self.nodes[triple.subject as usize].items.count += 1;
        if triple.subject != triple.object {
            self.nodes[triple.object as usize].items.count += 1;
        }
        triple.id = intern(&mut self.blob, id)?;
        triple.text = intern(&mut self.blob, text)?;
        triple.vectors = Cell { begin, count };
        self.edges.push(triple);
        Ok(())
    }

    fn partition(&mut self, project_vectors: Vec<Vec<u32>>) {
        let mat = Matrix {
            values: &self.vectors,
            width: self.width as usize,
        };
        for (project, ids) in self.projects.iter_mut().zip(project_vectors) {
            project.cells = self.ann.add(mat, &ids);
        }
    }

    // Compressed sparse rows. A self-loop occurs only once. Grouping each
    // row by project permits logarithmic range selection before traversal.
    fn connect(&mut self) -> Result<()> {
        let mut cursor = 0u32;
        for node in &mut self.nodes {
            let count = node.items.count;
            node.items = Cell {
                begin: cursor,
                count: 0,
            };
            cursor = cursor.checked_add(count).ok_or(LARGE)?;
        }
        self.adjacent.resize(cursor as usize, 0);
        for (i, edge) in self.edges.iter().enumerate() {
            let mut add = |node: u32| {
                let list = &mut self.nodes[node as usize].items;
                self.adjacent[(list.begin + list.count) as usize] = i as u32;
                list.count += 1;
            };
            add(edge.subject);
            if edge.subject != edge.object {
                add(edge.object);
            }
        }
        if self.projects.len() > 1 {
            for node in &self.nodes {
                self.adjacent[node.items.range()]
                    .sort_unstable_by_key(|&id| (self.edges[id as usize].project, id));
            }
        }
        Ok(())
    }

    fn invert(&mut self, terms: HashMap<String, Vec<Posting>>) -> Result<()> {
        let mut sorted: Vec<_> = terms.into_iter().collect();
        sorted.sort_unstable_by(|a, b| a.0.cmp(&b.0));
        self.terms.reserve(sorted.len());
        let total: usize = sorted.iter().map(|(_, v)| v.len()).sum();
        narrow(total)?;
        self.postings.reserve(total);
        for (word, mut list) in sorted {
            if self.projects.len() > 1 {
                list.sort_unstable_by_key(|p| (self.edges[p.edge as usize].project, p.edge));
            }
            self.terms.push(Slot {
                name: intern(&mut self.blob, &word)?,
                items: Cell {
                    begin: narrow(self.postings.len())?,
                    count: narrow(list.len())?,
                },
            });
            self.postings.extend(list);
        }
        Ok(())
    }

    fn columns(&self) -> [&[u8]; COLUMNS] {
        [
            &self.blob,
            cast_slice(&self.edges),
            cast_slice(&self.nodes),
            cast_slice(&self.adjacent),
            cast_slice(&self.predicates),
            cast_slice(&self.projects),
            cast_slice(&self.terms),
            cast_slice(&self.postings),
            cast_slice(&self.vectors),
            cast_slice(&self.owners),
            cast_slice(&self.ann.centers),
            cast_slice(&self.ann.cells),
            cast_slice(&self.ann.members),
            cast_slice(&self.removed),
        ]
    }

    pub fn write_to(&self, w: &mut impl Write, generation: u64, kind: Kind) -> Result<()> {
        let (tag, distance) = match kind {
            Kind::Delta => (0, 0),
            Kind::Snapshot => (1, 0),
            Kind::Folded { base } => (
                2,
                u32::try_from(generation.checked_sub(base).ok_or(CORRUPT)?).map_err(|_| LARGE)?,
            ),
        };
        let mut h = Header {
            magic: MAGIC,
            size: size_of::<Header>() as u64,
            generation,
            width: self.width,
            kind: tag,
            distance,
            ..Header::zeroed()
        };
        let columns = self.columns();
        for (dest, src) in h.columns.iter_mut().zip(columns) {
            *dest = Section {
                offset: h.size,
                bytes: src.len() as u64,
            };
            h.size = align(h.size + dest.bytes);
        }
        h.size += size_of::<Footer>() as u64;
        if h.size > MAX_FILE {
            return Err(LARGE);
        }
        h.crc = header_crc(&h);
        let mut crc = crc32fast::Hasher::new();
        let mut append = |bytes: &[u8]| -> std::io::Result<()> {
            crc.update(bytes);
            w.write_all(bytes)
        };
        append(bytes_of(&h))?;
        for column in columns {
            append(column)?;
            let n = column.len();
            append(&[0u8; 8][..align(n as u64) as usize - n])?;
        }
        let committed = Footer {
            magic: COMMIT,
            size: h.size,
            generation,
            crc: crc.finalize(),
            reserved: 0,
        };
        w.write_all(bytes_of(&committed))?;
        w.flush()?;
        Ok(())
    }
}
