//! Measure the complete replace-and-retire path on the typed Rust API.
//! All relationships are synthetic. No provider or user workspace is opened.
use daymark_memory::{Edge, Operation, Output, execute};
use serde_json::json;
use std::os::unix::fs::DirBuilderExt;
use std::path::{Path, PathBuf};
use std::time::Instant;
use std::{env, fs};

struct Scratch(PathBuf);

impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

// Use opaque fixture IDs that interleave records from different projects.
fn key(prefix: char, id: usize) -> String {
    let permuted = (id as u64).wrapping_mul(0x9E3779B97F4A7C15);
    format!("{prefix}{permuted:016x}{id:016x}")
}

fn record(i: usize) -> Edge {
    let topic = [
        "Three volunteers confirmed the new room opens on Friday.",
        "The curator asked for lighting changes before the print run.",
        "Review next week's planning notes at the studio.",
        "새 전시실의 표지판과 이동 경로를 다시 살펴볼 예정입니다.",
    ][i % 4];
    let project = i / 500;
    Edge {
        id: key('f', i),
        subject: key('n', i / 2),
        predicate: if i.is_multiple_of(2) {
            "mentions"
        } else {
            "uses_storage"
        }
        .into(),
        object: key('n', if i % 5 == 4 { project * 500 } else { i + 1 }),
        object_is_value: i % 8 == 2,
        project: key('p', project),
        text: format!("Archive report WK-{i} for project {project}. {topic}"),
        vectors: vec![],
    }
}

fn found(root: &Path, token: &str) -> usize {
    let result = execute(
        root,
        Operation::Search {
            query: token.to_string(),
            project: String::new(),
            hops: 0,
            seeds: vec![],
            vector: vec![],
            limit: 4,
        },
    )
    .unwrap();
    let Output::Hits { hits } = result else {
        panic!()
    };
    hits.len()
}

fn measure(root: &Path, count: usize) -> Result<(), Box<dyn std::error::Error>> {
    let start = Instant::now();
    for first in (0..count).step_by(8192) {
        execute(
            root,
            Operation::Apply {
                upsert: (first..count.min(first + 8192)).map(record).collect(),
                remove: vec![],
            },
        )?;
    }
    execute(root, Operation::Compact {})?;
    let Output::Stats(stats) = execute(root, Operation::Stats {})? else {
        panic!()
    };
    let build = start.elapsed().as_secs_f64();
    let mut apply = Vec::new();
    let mut compact = Vec::new();
    let mut reopen = Vec::new();
    let mut elapsed = Vec::new();
    for pass in 0..7 {
        let i = (pass * 17011 + 37) % count;
        let old = format!("WK-{i}");
        assert_eq!(found(root, &old), 1);
        let mut changed = record(i);
        let new = format!("REV-{pass}");
        changed.text = format!("Revised accessibility checklist {new}. 안내문 내용 수정.");
        changed.object = format!("approval-{pass}");
        let mut extra = record(count + pass);
        extra.project.clone_from(&changed.project);
        let start = Instant::now();
        execute(
            root,
            Operation::Apply {
                upsert: vec![changed, extra],
                remove: vec![key('f', i + 1)],
            },
        )?;
        let applied = Instant::now();
        execute(root, Operation::Compact {})?;
        let packed = Instant::now();
        let Output::Stats(next) = execute(root, Operation::Stats {})? else {
            panic!()
        };
        let opened = Instant::now();
        assert_eq!(next.edges, count as u64);
        assert_eq!(next.journal_bytes, 0);
        assert_eq!(found(root, &old), 0);
        assert_eq!(found(root, &new), 1);
        apply.push((applied - start).as_micros());
        compact.push((packed - applied).as_micros());
        reopen.push((opened - packed).as_micros());
        elapsed.push((opened - start).as_micros());
    }
    let mut sorted = elapsed.clone();
    sorted.sort_unstable();
    println!(
        "{}",
        json!({
            "initial_stats": stats,
            "build_s": build,
            "apply_us": apply,
            "compact_us": compact,
            "reopen_us": reopen,
            "total_us": elapsed,
            "median_total_us": sorted[sorted.len()/2]
        })
    );
    Ok(())
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let n = env::args()
        .nth(1)
        .ok_or("Choose 10000, 100000 or 200000.")?
        .parse::<usize>()?;
    if ![10_000, 100_000, 200_000].contains(&n) {
        return Err("Unsupported fixture size.".into());
    }
    let root = env::temp_dir().join(format!("daymark-edits-{}", std::process::id()));
    fs::DirBuilder::new().mode(0o700).create(&root)?;
    let directory = Scratch(root);
    measure(&directory.0, n)
}
