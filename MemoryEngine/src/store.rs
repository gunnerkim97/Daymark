//! One advisory lock per private root, held across the full operation.
//! Readers share it. Writers append to committed prefixes or create a new
//! inode and rename it. Bytes reachable by older maps never change.
use crate::disk::{self, Build, Frame, Kind, Row};
use crate::view::{View, Visibility};
use crate::{CORRUPT, DIMENSION, Edge, Error, LARGE, Operation, Output, Result, query};
use memmap2::{Mmap, MmapOptions};
use std::collections::{BTreeSet, VecDeque};
use std::fs::{self, DirBuilder, File, Metadata, OpenOptions, TryLockError};
use std::io::{BufWriter, ErrorKind, Write};
use std::ops::Range;
use std::os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

const SNAP: &str = "daymark-v1.snapshot";
const LOG: &str = "daymark-v1.log";
const WORK: &str = ".daymark-v1.partial";
const LOCK: &str = "daymark-v1.lock";
const NO_ACCESS: Error = Error("Choose a private local folder for the Daymark memory index.");
const BUSY: Error = Error("Another Daymark process is updating memory. Try again.");
const MAX_SEGMENTS: usize = 64;
const OPTIONS: i32 = libc::O_CLOEXEC | libc::O_NOFOLLOW | libc::O_NONBLOCK;

#[derive(PartialEq, Eq, Clone, Copy)]
struct Identity {
    filesystem: u64,
    inode: u64,
    size: u64,
    change: (i64, i64),
    modified: (i64, i64),
}

impl From<&Metadata> for Identity {
    fn from(m: &Metadata) -> Self {
        Self {
            filesystem: m.dev(),
            inode: m.ino(),
            size: m.len(),
            change: (m.ctime(), m.ctime_nsec()),
            modified: (m.mtime(), m.mtime_nsec()),
        }
    }
}

fn owned(meta: &Metadata) -> bool {
    // SAFETY: geteuid reads process identity and has no preconditions.
    let uid = unsafe { libc::geteuid() };
    meta.uid() == uid && meta.mode() & 0o022 == 0
}

fn check(meta: &Metadata) -> Result<()> {
    if !meta.is_file() || meta.nlink() != 1 || !owned(meta) {
        return Err(NO_ACCESS);
    }
    Ok(())
}

#[derive(Clone, Copy, PartialEq, Eq)]
struct Stamp {
    snap: Option<Identity>,
    log: Option<Identity>,
}

fn stamp(path: &Path) -> Result<Option<Identity>> {
    match fs::symlink_metadata(path) {
        Err(e) if e.kind() == ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e.into()),
        Ok(meta) => {
            check(&meta)?;
            Ok(Some(Identity::from(&meta)))
        }
    }
}

impl Stamp {
    fn read(root: &Path) -> Result<Self> {
        Ok(Self {
            snap: stamp(&root.join(SNAP))?,
            log: stamp(&root.join(LOG))?,
        })
    }
}

fn map(path: &Path, id: Option<Identity>) -> Result<Option<Arc<Mmap>>> {
    let Some(version) = id else {
        return Ok(None);
    };
    if version.size > disk::MAX_FILE {
        return Err(LARGE);
    }
    if version.size == 0 {
        return Ok(None);
    }
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(OPTIONS)
        .open(path)?;
    if Identity::from(&file.metadata()?) != version {
        return Err(BUSY);
    }
    // SAFETY: these private, read-only maps cover an immutable prefix.
    // Cooperating writers lock the root and append or replace the inode.
    // A short journal is repaired by a rename, never by truncating a map.
    let bytes = unsafe { MmapOptions::new().len(version.size as usize).map(&file)? };
    Ok(Some(Arc::new(bytes)))
}

#[derive(Default)]
struct Maps {
    base: Option<Arc<Mmap>>,
    log: Option<Arc<Mmap>>,
    segments: Vec<Range<usize>>,
    valid_log: usize,
}

impl Maps {
    fn load(root: &Path, current: Stamp, cached: Option<&Cached>) -> Result<Self> {
        let same = cached.is_some_and(|c| c.stamp.snap == current.snap);
        let base = if let Some(prior) = cached.filter(|_| same) {
            prior.state.maps.base.clone()
        } else {
            map(&root.join(SNAP), current.snap)?
        };
        if current.snap.is_some() && base.is_none() {
            return Err(CORRUPT);
        }
        let mut generation = 0;
        if let Some(bytes) = &base {
            let f = Frame::read(bytes, !same)?;
            if f.kind != Kind::Snapshot {
                return Err(CORRUPT);
            }
            generation = f.generation;
        }
        let compacted = generation;
        let log = map(&root.join(LOG), current.log)?;
        let mut segments = Vec::new();
        let mut cursor = 0;
        if let Some(bytes) = &log {
            while cursor < bytes.len() {
                let Some(n) = disk::next_size(&bytes[cursor..])? else {
                    break;
                };
                let tail = cursor + n;
                let f = Frame::read(&bytes[cursor..tail], true)?;
                if f.kind == Kind::Snapshot || (cursor != 0 && f.kind != Kind::Delta) {
                    return Err(CORRUPT);
                }
                // A crash after installing a new snapshot may leave its
                // predecessor's journal in place. Never apply it twice.
                if f.generation > compacted {
                    let prior = match f.kind {
                        Kind::Delta => f.generation - 1,
                        Kind::Folded { base } => base,
                        Kind::Snapshot => return Err(CORRUPT),
                    };
                    if prior != generation {
                        return Err(CORRUPT);
                    }
                    segments.push(cursor..tail);
                    generation = f.generation;
                } else if generation > compacted {
                    return Err(CORRUPT);
                }
                cursor = tail;
            }
        }
        Ok(Self {
            base,
            log,
            segments,
            valid_log: cursor,
        })
    }

    fn frames(&self) -> Result<Vec<Frame<'_>>> {
        let mut out = Vec::with_capacity(self.segments.len() + 1);
        if let Some(bytes) = &self.base {
            out.push(Frame::read(bytes, false)?);
        }
        if let Some(log) = &self.log {
            for r in &self.segments {
                out.push(Frame::read(&log[r.clone()], false)?);
            }
        }
        Ok(out)
    }
}

#[derive(Default)]
struct State {
    maps: Maps,
    live: Visibility,
}

impl State {
    fn view(&self) -> Result<View<'_>> {
        Ok(View {
            frames: self.maps.frames()?,
            live: &self.live,
        })
    }
}

#[derive(Clone)]
struct Cached {
    root: PathBuf,
    stamp: Stamp,
    state: Arc<State>,
}

fn cache() -> std::sync::MutexGuard<'static, VecDeque<Cached>> {
    static CACHE: OnceLock<Mutex<VecDeque<Cached>>> = OnceLock::new();
    CACHE
        .get_or_init(Default::default)
        .lock()
        .unwrap_or_else(|p| p.into_inner())
}

fn evict(root: &Path) {
    cache().retain(|c| c.root != root);
}

/// One immutable mapping per recent workspace. File identities are checked
/// under the interprocess lock before using any cache entry. The global
/// cache lock never protects I/O, scoring or graph traversal.
fn load(root: &Path) -> Result<Arc<State>> {
    let stamp = Stamp::read(root)?;
    let prior = cache().iter().find(|c| c.root == root).cloned();
    if let Some(c) = prior.as_ref().filter(|c| c.stamp == stamp) {
        return Ok(c.state.clone());
    }
    let maps = Maps::load(root, stamp, prior.as_ref())?;
    let mut live = Visibility::derive(&maps.frames()?)?;
    live.stats.journal_bytes = stamp.log.map_or(0, |s| s.size);
    live.stats.bytes = stamp.snap.map_or(0, |s| s.size) + live.stats.journal_bytes;
    let state = Arc::new(State { maps, live });
    let mut guard = cache();
    guard.retain(|c| c.root != root);
    guard.push_front(Cached {
        root: root.to_owned(),
        stamp,
        state: state.clone(),
    });
    guard.truncate(4);
    Ok(state)
}

fn lock(root: &Path, writer: bool) -> Result<File> {
    let lock = OpenOptions::new()
        .create(true)
        .read(true)
        .write(true)
        .truncate(false)
        .mode(0o600)
        .custom_flags(OPTIONS)
        .open(root.join(LOCK))?;
    check(&lock.metadata()?)?;
    let start = Instant::now();
    loop {
        let attempt = if writer {
            lock.try_lock()
        } else {
            lock.try_lock_shared()
        };
        match attempt {
            Ok(()) => return Ok(lock),
            Err(TryLockError::Error(e)) => return Err(e.into()),
            Err(TryLockError::WouldBlock) => {
                let elapsed = start.elapsed();
                if elapsed > Duration::from_secs(12) {
                    return Err(BUSY);
                }
                // Short fsync bursts often leave narrow gaps between
                // commits. A fixed poll interval can repeatedly miss them.
                // Back off for longer merges without spinning on the CPU.
                let micros = match elapsed.as_millis() {
                    0..=10 => 250,
                    11..=80 => 1_000,
                    _ => 6_000,
                };
                let jitter = u64::from(elapsed.subsec_nanos() % 173);
                std::thread::sleep(Duration::from_micros(micros + jitter));
            }
        }
    }
}

fn sync_directory(root: &Path) -> Result<()> {
    File::open(root)?.sync_all()?;
    Ok(())
}

fn remove_if_present(path: &Path) -> Result<()> {
    match fs::remove_file(path) {
        Err(e) if e.kind() == ErrorKind::NotFound => Ok(()),
        result => Ok(result?),
    }
}

fn install(
    root: &Path,
    name: &str,
    body: impl FnOnce(&mut BufWriter<File>) -> Result<()>,
) -> Result<()> {
    let temp = root.join(WORK);
    let file = OpenOptions::new()
        .create_new(true)
        .write(true)
        .mode(0o600)
        .custom_flags(OPTIONS)
        .open(&temp)?;
    let mut writer = BufWriter::with_capacity(256 * 1024, file);
    body(&mut writer)?;
    writer.flush()?;
    writer.get_ref().sync_all()?;
    drop(writer);
    fs::rename(temp, root.join(name))?;
    sync_directory(root)
}

fn install_snapshot(root: &Path, generation: u64, data: &Build) -> Result<()> {
    install(root, SNAP, |writer| {
        data.write_to(writer, generation, Kind::Snapshot)
    })?;
    evict(root);
    remove_if_present(&root.join(LOG))?;
    sync_directory(root)
}

fn apply(
    root: &Path,
    state: &State,
    generation: u64,
    changes: &[Edge],
    remove: &[String],
) -> Result<()> {
    let view = state.view()?;
    let stats = &view.live.stats;
    let width = changes
        .iter()
        .flat_map(|e| &e.vectors)
        .next()
        .map_or(stats.dimensions, |v| v.len() as u32);
    if stats.dimensions != 0 && width != stats.dimensions {
        return Err(DIMENSION);
    }
    let mut deleted = BTreeSet::new();
    for id in remove {
        if view.position(id).is_some() {
            deleted.insert(id.as_str());
        }
    }
    let mut additions = Vec::new();
    for edge in changes {
        deleted.remove(edge.id.as_str()); // final upsert wins over a removal
        if let Some(at) = view.position(&edge.id)
            && view.frames[at.block].identical(at.ordinal, edge)
        {
            continue;
        }
        additions.push(Row::from(edge));
    }
    if additions.is_empty() && deleted.is_empty() {
        return Ok(());
    }

    // Bound the number of posting lists a query must merge. A large
    // snapshot amortizes rewrites over proportionally larger journals.
    let threshold = ((stats.bytes - stats.journal_bytes) / 2).max(8 * 1024 * 1024);
    let torn = state.maps.valid_log as u64 != stats.journal_bytes;
    if stats.segments >= MAX_SEGMENTS || stats.journal_bytes >= threshold || torn {
        // Many tiny edits should not force a rewrite of a large snapshot.
        // Fold just the journal when a verified, recent base exists. The
        // new log records that base explicitly, including any tombstones
        // still needed to keep its removed rows hidden.
        let fold = stats.journal_bytes < threshold
            && state.maps.base.is_some()
            && generation - view.frames[0].generation <= u64::from(u32::MAX);
        if fold {
            let mut rows = view.rows_from(1);
            rows.retain(|old| {
                !deleted.contains(old.id)
                    && additions.binary_search_by_key(&old.id, |r| r.id).is_err()
            });
            rows.append(&mut additions);
            rows.sort_unstable_by(|a, b| a.id.cmp(b.id));
            let base = &view.frames[0];
            for frame in &view.frames[1..] {
                deleted.extend(frame.removed.iter().map(|span| frame.name(*span)));
            }
            deleted.retain(|id| {
                base.edge(id).is_some() && rows.binary_search_by_key(id, |r| r.id).is_err()
            });
            let data = Build::from_rows(width, &rows, &deleted.into_iter().collect::<Vec<_>>())?;
            let kind = Kind::Folded {
                base: base.generation,
            };
            install(root, LOG, |writer| data.write_to(writer, generation, kind))?;
        } else {
            // The new delta stays private until the whole snapshot is durable.
            let pending =
                Build::from_rows(width, &additions, &deleted.into_iter().collect::<Vec<_>>())?;
            let merged = pending.compact_with(view.frames, generation)?;
            install_snapshot(root, generation, &merged)?;
        }
    } else {
        let data = Build::from_rows(width, &additions, &deleted.into_iter().collect::<Vec<_>>())?;
        let file = OpenOptions::new()
            .create(true)
            .append(true)
            .mode(0o600)
            .custom_flags(OPTIONS)
            .open(root.join(LOG))?;
        check(&file.metadata()?)?;
        let initial = file.metadata()?.len();
        if initial != stats.journal_bytes {
            return Err(BUSY);
        }
        let mut writer = BufWriter::with_capacity(128 * 1024, file);
        data.write_to(&mut writer, generation, Kind::Delta)?;
        writer.get_ref().sync_all()?;
        if initial == 0 {
            sync_directory(root)?;
        }
    }
    Ok(())
}

pub(crate) fn run(path: &Path, op: Operation) -> Result<Output> {
    if !path.is_absolute() || path.parent().is_none() || path.as_os_str().len() > 8192 {
        return Err(NO_ACCESS);
    }
    let write = op.writes();
    match fs::symlink_metadata(path) {
        Ok(meta) if !meta.is_dir() || !owned(&meta) => return Err(NO_ACCESS),
        Ok(_) => {}
        Err(e) if e.kind() == ErrorKind::NotFound => {
            if !write {
                return query::read(&State::default().view()?, op);
            }
            DirBuilder::new().recursive(true).mode(0o700).create(path)?;
        }
        Err(e) => return Err(e.into()),
    }
    let root = path.canonicalize()?;
    let _guard = lock(&root, write)?;
    if write {
        remove_if_present(&root.join(WORK))?;
    }
    if let Operation::Reset {} = op {
        // Reset is available even after a checksum failure. Never make
        // recovery depend on successfully parsing the damaged frame.
        let generation = match load(&root) {
            Ok(state) => state.live.stats.generation.checked_add(1).ok_or(LARGE)?,
            Err(e) if e == CORRUPT || e == LARGE => std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap_or_default()
                .as_micros()
                .max(1) as u64,
            Err(e) => return Err(e),
        };
        install_snapshot(&root, generation, &Build::default())?;
        return Ok(Output::Done {});
    }
    let state = load(&root)?;
    let generation = state.live.stats.generation.checked_add(1).ok_or(LARGE)?;
    match op {
        Operation::Apply { upsert, remove } => apply(&root, &state, generation, &upsert, &remove)?,
        Operation::Compact {} => {
            let view = state.view()?;
            let data = Build::compact(&view)?;
            install_snapshot(&root, generation, &data)?;
        }
        _ => return query::read(&state.view()?, op),
    }
    Ok(Output::Done {})
}
