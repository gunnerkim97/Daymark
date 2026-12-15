//! Daymark's local derived memory index. Source material and authority
//! decisions stay with the caller. A project filter narrows an already
//! authorized index. Never combine mutually untrusted grants in one root.
#![deny(unsafe_op_in_unsafe_fn)]

mod ann;
mod disk;
mod evidence;
pub use evidence::EvidenceCheck;
mod lexical;
mod projection;
pub use projection::{Field, Projection};
mod query;
mod store;
mod view;

use serde::{Deserialize, Serialize};
use std::ffi::{CString, c_char};
use std::path::{Path, PathBuf};

/// Each sourced relationship has an identity independent of its endpoints.
#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Edge {
    pub id: String,
    pub subject: String,
    pub predicate: String,
    pub object: String,
    /// A literal value is a valid endpoint, never a bridge between records.
    #[serde(default)]
    pub object_is_value: bool,
    pub text: String,
    #[serde(default)]
    pub project: String,
    #[serde(default)]
    pub vectors: Vec<Vec<f32>>,
}

fn default_limit() -> usize {
    20
}
fn one() -> usize {
    1
}
fn path_limit() -> usize {
    8
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(tag = "op", rename_all = "snake_case", deny_unknown_fields)]
pub enum Operation {
    CheckEvidence {
        question: String,
        claim: String,
        quotes: Vec<String>,
        #[serde(default)]
        passages: Vec<String>,
    },
    Apply {
        #[serde(default)]
        upsert: Vec<Edge>,
        #[serde(default)]
        remove: Vec<String>,
    },
    Stats {},
    Compact {},
    Reset {},
    Search {
        #[serde(default)]
        query: String,
        #[serde(default)]
        vector: Vec<f32>,
        #[serde(default)]
        seeds: Vec<String>,
        #[serde(default)]
        project: String,
        #[serde(default = "one")]
        hops: usize,
        #[serde(default = "default_limit")]
        limit: usize,
    },
    Path {
        start: String,
        end: String,
        #[serde(default)]
        project: String,
        #[serde(default = "path_limit")]
        hops: usize,
        #[serde(default)]
        forward_only: bool,
        #[serde(default)]
        exclude: Vec<String>,
    },
    Project {
        fields: Vec<Field>,
        #[serde(default)]
        project: String,
    },
    Examples {
        toward: Field,
        away: Field,
        #[serde(default)]
        project: String,
    },
    Neighbors {
        id: String,
        #[serde(default)]
        project: String,
        #[serde(default = "default_limit")]
        limit: usize,
    },
}

#[derive(Debug, Deserialize, Serialize)]
struct Request {
    #[serde(default)]
    root: PathBuf,
    #[serde(flatten)]
    op: Operation,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Error(&'static str);
pub type Result<T> = std::result::Result<T, Error>;

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(self.0)
    }
}

impl std::error::Error for Error {}

impl From<std::io::Error> for Error {
    fn from(value: std::io::Error) -> Self {
        use std::io::ErrorKind::*;
        match value.kind() {
            PermissionDenied => Error("Daymark needs access to its private memory folder."),
            StorageFull => Error("There is no space to update the memory index."),
            _ => Error("Memory storage is unavailable. Check the folder and retry."),
        }
    }
}

const CORRUPT: Error =
    Error("The memory index could not be verified. Rebuild it from reviewed sources.");
const LARGE: Error =
    Error("The memory index exceeds the local size limit. Use a smaller collection.");
const DIMENSION: Error =
    Error("Embedding dimensions changed. Rebuild memory with the selected model.");
const VECTOR: Error = Error("Use a nonzero, finite embedding of 1 to 4096 dimensions.");
const TOO_MUCH: Error =
    Error("Submit at most 64 MiB, 8192 vectors and 100000 changes per request.");
const CAP: usize = 64 * 1024 * 1024;

#[derive(Debug, Clone, Default, Serialize)]
pub struct Stats {
    pub edges: u64,
    pub nodes: u64,
    pub vectors: u64,
    pub bytes: u64,
    pub generation: u64,
    pub dimensions: u32,
    pub segments: usize,
    pub journal_bytes: u64,
}

#[derive(Debug, Clone, Default, Serialize)]
pub struct Hit {
    pub id: String,
    pub score: f64,
    pub lexical: f64,
    pub semantic: f64,
    pub graph: f64,
    pub hops: u32,
}

#[derive(Debug, Serialize)]
pub struct Example {
    pub id: String,
    /// One [toward, away] pair for each indexed slot, in stored order.
    pub scores: Vec<[f32; 2]>,
}

#[derive(Debug, Serialize)]
#[serde(untagged)]
pub enum Output {
    Evidence(EvidenceCheck),
    Stats(Stats),
    Hits {
        hits: Vec<Hit>,
    },
    Path {
        path: Vec<String>,
    },
    Projection(Projection),
    Examples {
        agreement: Option<f32>,
        candidates: Vec<Example>,
    },
    Done {},
}

fn require_id(id: &str) -> Result<()> {
    if id.is_empty() || id.len() > 1024 || id.contains('\0') {
        return Err(Error("Use a nonempty ID with at most 1024 UTF-8 bytes."));
    }
    Ok(())
}

fn require_project(id: &str) -> Result<()> {
    if !id.is_empty() {
        require_id(id)?;
    }
    Ok(())
}

impl Operation {
    fn writes(&self) -> bool {
        matches!(self, Self::Apply { .. } | Self::Compact {} | Self::Reset {})
    }

    fn validate(&mut self) -> Result<()> {
        match self {
            Self::Apply { upsert, remove } => {
                if upsert.len() + remove.len() > 100_000 {
                    return Err(TOO_MUCH);
                }
                for key in remove {
                    require_id(key)?;
                }
                let mut count = 0;
                let mut dimensions = 0;
                for e in &mut *upsert {
                    for name in [&e.id, &e.subject, &e.object, &e.predicate] {
                        require_id(name)?;
                    }
                    require_project(&e.project)?;
                    if e.text.len() > 128 * 1024 {
                        return Err(Error("Keep a relationship's search text within 128 KiB."));
                    }
                    if e.vectors.len() > 5 {
                        return Err(Error("Use up to five vectors per relationship."));
                    }
                    count += e.vectors.len();
                    if count > 8192 {
                        return Err(TOO_MUCH);
                    }
                    for vector in &mut e.vectors {
                        ann::normalize(vector)?;
                        if dimensions != 0 && vector.len() != dimensions {
                            return Err(DIMENSION);
                        }
                        dimensions = vector.len();
                    }
                }
                upsert.sort_unstable_by(|a, b| a.id.cmp(&b.id));
                if upsert.windows(2).any(|w| w[0].id == w[1].id) {
                    return Err(Error(
                        "Send one final version of each relationship per batch.",
                    ));
                }
            }
            Self::Search {
                query,
                vector,
                seeds,
                project,
                hops,
                limit,
            } => {
                if query.len() > 16_384
                    || seeds.len() > 256
                    || *hops > 4
                    || !(1..=500).contains(limit)
                {
                    return Err(Error(
                        "Use up to 16 KiB of search text, 256 seeds, 0–4 hops and 1–500 results.",
                    ));
                }
                for name in seeds {
                    require_id(name)?;
                }
                require_project(project)?;
                if !vector.is_empty() {
                    ann::normalize(vector)?;
                }
            }
            Self::Project { fields, project } => {
                require_project(project)?;
                if !(1..=160).contains(&fields.len()) {
                    return Err(Error("Select between one and 160 relationships."));
                }
                for field in fields.iter() {
                    require_id(&field.id)?;
                    if field.slot >= 5 {
                        return Err(Error("Use an indexed field from 0 through 4."));
                    }
                }
                fields.sort_unstable_by(|a, b| a.id.cmp(&b.id));
                if fields.windows(2).any(|pair| pair[0].id == pair[1].id) {
                    return Err(Error("Select just one indexed field per relationship."));
                }
            }
            Self::Examples {
                toward,
                away,
                project,
            } => {
                require_project(project)?;
                require_id(&toward.id)?;
                require_id(&away.id)?;
                if toward.id == away.id || toward.slot >= 5 || away.slot >= 5 {
                    return Err(Error(
                        "Choose two distinct relationships and valid indexed fields.",
                    ));
                }
            }
            Self::Neighbors { id, limit, project } => {
                require_id(id)?;
                require_project(project)?;
                if !(1..=100).contains(limit) {
                    return Err(Error("Choose 1–100 neighbors."));
                }
            }
            Self::Path {
                start,
                end,
                project,
                hops,
                exclude,
                ..
            } => {
                if exclude.len() > 1024 {
                    return Err(Error("At most 1024 relationships can be excluded."));
                }
                for name in exclude.iter().chain([&*start, &*end]) {
                    require_id(name)?;
                }
                require_project(project)?;
                if !(1..=16).contains(hops) {
                    return Err(Error("Choose a path length from 1 to 16."));
                }
            }
            _ => {}
        }
        Ok(())
    }
}

pub fn execute(root: &Path, mut op: Operation) -> Result<Output> {
    // This operation only sees text the caller has already authorized.
    // In particular it cannot read, create or repair an index.
    if let Operation::CheckEvidence {
        question,
        claim,
        quotes,
        passages,
    } = op
    {
        return Ok(Output::Evidence(evidence::check(
            &question, &claim, &quotes, &passages,
        )?));
    }
    if root.as_os_str().is_empty() {
        return Err(Error("Expected a valid Daymark memory request."));
    }
    op.validate()?;
    store::run(root, op)
}

fn json_call(bytes: &[u8]) -> Result<String> {
    let Request { root, op } = serde_json::from_slice(bytes)
        .map_err(|_| Error("Expected a valid Daymark memory request."))?;
    #[derive(Serialize)]
    struct Success {
        ok: bool,
        #[serde(flatten)]
        output: Output,
    }
    serde_json::to_string(&Success {
        ok: true,
        output: execute(&root, op)?,
    })
    .map_err(|_| Error("Unable to encode the memory result."))
}

#[unsafe(no_mangle)]
pub extern "C" fn dm_memory_version() -> u32 {
    1
}

/// # Safety
/// Pass null or a valid NUL-terminated byte sequence that remains readable
/// and unchanged for the duration of this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_memory_call(request: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        if request.is_null() {
            return Err(Error("Expected a memory request."));
        }
        // SAFETY: the caller guarantees an unchanged C string. Bound the
        // initial scan too so oversized requests are rejected early.
        let length = unsafe { libc::strnlen(request, CAP + 1) };
        if length > CAP {
            return Err(TOO_MUCH);
        }
        // SAFETY: all length bytes were readable in the scan above.
        let bytes = unsafe { std::slice::from_raw_parts(request.cast::<u8>(), length) };
        json_call(bytes)
    })
    .unwrap_or(Err(CORRUPT));
    let body = result.unwrap_or_else(|e| serde_json::json!({"ok":false,"error":e.0}).to_string());
    CString::new(body).map_or(std::ptr::null_mut(), CString::into_raw)
}

/// # Safety
/// Pass null or an unmodified, previously unfreed pointer returned by
/// dm_memory_call from this exact dynamic library.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_memory_free(result: *mut c_char) {
    if !result.is_null() {
        // SAFETY: ownership has returned to the same Rust allocator.
        drop(unsafe { CString::from_raw(result) });
    }
}
